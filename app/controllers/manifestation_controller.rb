# frozen_string_literal: true

require 'pandoc-ruby'

class ManifestationController < ApplicationController
  include FilteringAndPaginationConcern
  include RememberedFiltersConcern
  include Tracking
  include BybeUtils
  include KwicConcordanceConcern
  include PaperTrailHelpers

  before_action only: %i(list remove_link edit_metadata add_aboutnesses versions version_diff
                         restore_version preview_link_expression link_expression add_images
                         remove_image) do |c|
    c.require_editor('edit_catalog')
  end
  # Soft-deleting a text, and undoing that, are gated on their own bit rather than on edit_catalog:
  # they take a text out of (and back into) public view, which is a heavier act than cataloguing.
  before_action only: %i(soft_delete undo_soft_delete) do |c|
    c.require_editor('deletions')
  end
  # #show also admits the deletions bit, because it is where both of the above land afterwards and
  # the only page on which a soft-deleted text is reachable at all -- #read forwards even an editor
  # to the replacement. The individual editing actions the page links to keep their own checks.
  # Splitting a text into a collection creates and rewrites catalogue records wholesale, so it is
  # gated on the same bit as the other mass edits.
  before_action only: %i(convert_to_collection) do |c|
    c.require_editor('batch_editing')
  end
  before_action only: %i(show) do |c|
    c.require_editor(%w(edit_catalog deletions))
  end
  before_action only: %i(edit update) do |c|
    c.require_editor(%w(edit_catalog conversion_verification handle_proofs))
  end
  before_action only: %i(all genre period by_tag), &:refuse_unreasonable_page
  before_action :restore_filters, only: %i(browse all)
  before_action :set_manifestation,
                only: %i(print read readmode dict dict_print dict_entry_print fetch_originating_task
                         add_images remove_image)
  before_action only: %i(fetch_originating_task) do |c|
    c.require_editor('edit_catalog')
  end

  autocomplete :manifestation, :title, limit: 20, display_value: :title_and_authors, full: true

  # layout false, only: [:print]

  DATE_FIELD = { 'uploaded' => 'manifestations.created_at', 'created' => 'works.normalized_creation_date',
                 'published' => 'expressions.normalized_pub_date' }.freeze

  # #snippets serves one screenful of the flat list at a time; the cap keeps a
  # hand-crafted request from asking for an author's entire corpus at once.
  SNIPPET_BATCH_LIMIT = 30
  # Lines of text per snippet: the card clamps to 3 rendered lines, so this is
  # merely enough to fill it for any reasonable line length.
  SNIPPET_LINES = 10
  # Everything the snippet card touches, so that a batch of them costs a fixed number of queries
  # rather than a handful per work: the work (genre, original language), the authorities it names
  # along with their gender (which lives on the Person behind the Authority), and the collections
  # containing it. The containment goes one level up, which covers a work sitting in a series
  # inside a volume; deeper nestings still cost Collection#parent_volume_or_isssue a query per
  # level, its walk up the tree being of no fixed depth.
  SNIPPET_INCLUDES = [
    { collection_items: { collection: { parent_collection_items: :collection } } },
    { expression: [{ involved_authorities: { authority: :person } },
                   { work: { involved_authorities: { authority: :person } } }] }
  ].freeze

  #############################################
  # public actions
  #############################################
  def all
    @page_title = t(:all_works) + ' ' + t(:project_ben_yehuda)
    @pagetype = :works
    @works_list_title = t(:works_list)
    # update the total works count cache if stale, because specifically in "all works" view, the discrepancy is painful
    fresh_count = Manifestation.all_published.count
    if fresh_count != Manifestation.cached_count
      Rails.cache.write('m_count', Manifestation.all_published.count, expires_in: 24.hours)
    end
    browse
  end

  # This method can be called either from other action like `all` with html view and in this case it renders single page
  # or directly with with js format, and then it updates existing html view with a new data after filters refresh or
  # page switch
  def browse
    @pagetype = :works
    @works_list_title = t(:works_list) if @works_list_title.blank? # TODO: adjust by query
    if valid_query?
      es_prep_collection
      remember_filters(:works_filters)
      @maxdate = Time.zone.today.strftime('%Y-%m')
      @header_partial = 'manifestation/browse_top'

      prep_user_content(:manifestation)
      render :browse
    else
      head :bad_request
    end
  end

  def translations
    @page_title = t(:translations) + ' ' + t(:project_ben_yehuda)
    params['ckb_languages'] = ['xlat']
    browse
  end

  def remove_bookmark
    if base_user
      base_user.bookmarks.where(manifestation_id: params[:id]).first&.destroy
    end
    head :ok
  end

  def set_bookmark
    manifestation_id = params[:id]
    BaseUser.transaction do
      base_user(true).lock!
      b = base_user.bookmarks.where(manifestation_id: manifestation_id).first
      if b.nil?
        base_user.bookmarks.create!(manifestation_id: manifestation_id, bookmark_p: params[:bookmark_path])
      else
        b.update!(bookmark_p: params[:bookmark_path])
      end
      respond_to do |format|
        format.js do
          render partial: 'set_bookmark'
        end
      end
    end
  end

  def by_tag
    @page_title = t(:works_by_tag) + ' ' + t(:project_ben_yehuda)
    @pagetype = :works
    @tag_ids = params[:id]
    tag = Tag.find_by(id: params[:id])
    if tag.present?
      @works_list_title = t(:works_by_tag) + ': ' + tag.name
      browse
    else
      flash[:error] = t(:no_such_item)
      redirect_to '/'
    end
  end

  # Endpoint used to select authority in search filters (can be used by not authenticated visitors)
  # It differs from admin#autocomplete_authority_name_and_aliases by:
  #   - does not require editor access rights
  #   - only shows published authors
  def autocomplete_authority_name
    items = ElasticsearchAutocomplete.call(
      params[:term],
      AuthoritiesAutocompleteIndex,
      %i(name other_designation),
      filter: { term: { published: true } }
    )

    render json: json_for_autocomplete(items, :name)
  end

  def autocomplete_works_by_author
    term = params[:term]
    author = params[:author]
    items = if term && author && term.present? && author.present?
              Authority.find(author.to_i).all_works_by_title(term)
            else
              {}
            end

    render json: json_for_autocomplete(items, :title_and_authors, {}), root: false
  end

  # /periods dashboard
  def periods
    @tabclass = set_tab('periods')
    @page_title = t(:periods) + ' - ' + t(:project_ben_yehuda)
    @pagetype = :periods
  end

  # Summary cards (work metadata plus a text excerpt) for a batch of works, as JSON keyed by
  # manifestation id. The author page's flat-list summaries view fetches these lazily as the reader
  # scrolls, because an author can have hundreds of works and rendering every card with the page
  # would be prohibitively slow.
  #
  # authority_id is the authority whose page the cards are shown on: it decides which involved
  # authorities the card can leave unsaid, so it is part of the cache key. The key does not cover
  # the work's collections or authorities, which change far more rarely than the text; the 24-hour
  # expiry is what bounds staleness there.
  def snippets
    ids = params[:ids].to_s.split(',').map(&:to_i).reject(&:zero?).first(SNIPPET_BATCH_LIMIT)
    authority_id = params[:authority_id].to_i
    scope = Manifestation.where(id: ids).includes(SNIPPET_INCLUDES)
    scope = scope.all_published unless current_user&.editor?
    result = scope.each_with_object({}) do |m, acc|
      # bump the version whenever the partial's markup changes, or cached cards outlive the JS they fit
      key = "m_snippet_card_v2_#{m.id}_#{authority_id}_#{m.updated_at.to_i}"
      acc[m.id] = Rails.cache.fetch(key, expires_in: 24.hours) do
        render_to_string(partial: 'manifestation/snippet_card', formats: [:html],
                         locals: { m: m, authority_id: authority_id })
      end
    end
    render json: result
  end

  # This code was used for 'secondary portal', but not used anymore. We may need to reimplement it at some point
  # def works # /works dashboard
  #   @tabclass = set_tab('works')
  #   @page_title = t(:works)+' - '+t(:project_ben_yehuda)
  #   @pagetype = :works
  #   @work_stats = {total: Manifestation.cached_count, pd: Manifestation.cached_pd_count, translated: Manifestation.cached_translated_count}
  #   @work_stats[:permission] = @work_stats[:total] - @work_stats[:pd]
  #   @work_counts_by_genre = Manifestation.cached_work_counts_by_genre
  #   @pop_by_genre = Manifestation.cached_popular_works_by_genre # get popular works by genre + most popular translated
  #   @rand_by_genre = {}
  #   @surprise_by_genre = {}
  #   get_genres.each do |g|
  #     @rand_by_genre[g] = Manifestation.randomize_in_genre_except(@pop_by_genre[g][:orig], g) # get random works by genre
  #     @surprise_by_genre[g] = @rand_by_genre[g].pop # make one of the random works the surprise work
  #   end
  #   @works_abc = Manifestation.first_25 # get cached first 25 manifestations
  #   @new_works_by_genre = Manifestation.cached_last_month_works
  #   @featured_content = featured_content
  #   (@fc_snippet, @fc_rest) = @featured_content.nil? ? ['',''] : snippet(@featured_content.body, 500) # prepare snippet for collapsible
  #   @popular_tags = cached_popular_tags
  # end

  def whatsnew
    @tabclass = set_tab('works')
    @page_title = t(:whatsnew)
    @sort_order = params[:sort] || 'alpha' # 'alpha' or 'recent'

    # Cache data at controller level for performance
    cache_key = ['whatsnew_data', @sort_order, I18n.locale]
    cached_data = Rails.cache.fetch(cache_key, expires_in: 2.hours) do
      since = 1.month.ago

      new_authors = fetch_new_authors(since)
      new_texts = fetch_new_texts(since)
      new_collections = fetch_new_collections(since)
      new_tags = fetch_new_tags(since)

      # Apply sorting before caching
      sort_whatsnew_data(new_authors, new_texts, new_collections, new_tags, @sort_order)

      {
        authors: new_authors,
        texts: new_texts,
        collections: new_collections,
        tags: new_tags
      }
    end

    @new_authors = cached_data[:authors]
    @new_texts = cached_data[:texts]
    @new_collections = cached_data[:collections]
    @new_tags = cached_data[:tags]
  end

  def versions
    @m = Manifestation.find(params[:id])
    @page_title = "#{t(:version_history_for)} #{@m.title}"
    @versions = @m.versions.reorder('versions.id DESC').page(params[:page]).per(50)

    # Pre-calculate which versions have markdown changes
    @markdown_changes = {}
    @versions.each do |version|
      # Check if markdown was changed by comparing object_changes
      @markdown_changes[version.id] = markdown_changed_in_version?(version)
    end

    # Lookup user names
    whodunnit_ids = @versions.map(&:whodunnit).compact.uniq
    @users = whodunnit_ids.any? ? User.where(id: whodunnit_ids).index_by(&:id) : {}
  end

  def version_diff
    @m = Manifestation.find(params[:id])
    version = @m.versions.find(params[:version_id])

    # Get the version before this change (stored in version.object)
    if version.object.present?
      old_attrs = deserialize_version_object(version.object)
      @previous_markdown = old_attrs['markdown'] || ''
    else
      # This is the create event, no previous version
      @previous_markdown = ''
    end

    # Get the version after this change by finding the next version by ID
    # Using ID is more reliable than created_at (avoids timestamp precision issues)
    next_version = @m.versions.where('id > ?', version.id).order(id: :asc).first
    if next_version && next_version.object.present?
      new_attrs = deserialize_version_object(next_version.object)
      @current_markdown = new_attrs['markdown'] || ''
    else
      # This is the last version, use current state
      @current_markdown = @m.markdown || ''
    end

    # Generate the diff HTML
    require 'diffy'
    @diff_html = Diffy::Diff.new(@previous_markdown, @current_markdown,
                                 include_plus_and_minus_in_html: true,
                                 include_diff_info: true).to_s(:html)

    render layout: false
  end

  def restore_version
    @m = Manifestation.find(params[:id])
    version = @m.versions.find(params[:version_id])

    # Get the old version's attributes from the stored object
    if version.object.present?
      old_attrs = deserialize_version_object(version.object)
      old_markdown = old_attrs['markdown']

      # Update the manifestation with old content, which creates a new version
      PaperTrail.request.whodunnit = current_user.id.to_s
      @m.update!(markdown: old_markdown)

      flash[:notice] = t(:version_restored)
    else
      flash[:error] = t(:version_restore_failed)
    end

    redirect_to manifestation_versions_path(@m)
  end

  private

  def fetch_new_authors(since)
    # Authorities created recently with published manifestations
    # Note: Complex queries for "newly digitized authors" are deferred
    # to future enhancement due to association complexity
    Authority.new_since(since).to_a.select { |a| a.published_manifestations(:author).any? }
  end

  def fetch_new_texts(since)
    Manifestation.all_published.new_since(since)
                 .joins(expression: :work).where(works: { primary: true })
                 .includes(expression: { involved_authorities: :authority, work: { involved_authorities: :authority } })
                 .to_a
  end

  def fetch_new_collections(since)
    Collection.where('created_at > ?', since)
              .where.not(
                collection_type: [
                  Collection.collection_types[:series],
                  Collection.collection_types[:uncollected]
                ]
              )
              .includes(:involved_authorities, collection_items: :item)
              .to_a
              .select { |c| published_manifestations?(c) && new_manifestations?(c, since) }
              .group_by(&:collection_type)
  end

  def fetch_new_tags(since)
    Tag.where('updated_at > ? AND status = ?', since, Tag.statuses[:approved])
       .includes(:taggings)
       .to_a
  end

  # Helper method to check if a collection has any published manifestations
  # (including in nested collections)
  def published_manifestations?(collection)
    # Check direct manifestation items
    return true if collection.manifestation_items.any?(&:published?)

    # Check nested collections recursively
    collection.coll_items.any? { |nested_coll| published_manifestations?(nested_coll) }
  end

  # Helper method to check if a collection has any new manifestations
  # (created after 'since', including in nested collections)
  def new_manifestations?(collection, since)
    # Check direct manifestation items
    return true if collection.manifestation_items.any? { |m| m.created_at > since }

    # Check nested collections recursively
    collection.coll_items.any? { |nested_coll| new_manifestations?(nested_coll, since) }
  end

  def sort_whatsnew_data(authors, texts, collections, tags, order)
    if order == 'recent'
      authors.sort_by! { |a| -a.created_at.to_i }
      texts.sort_by! { |m| -m.created_at.to_i }
      tags.sort_by! { |t| -t.updated_at.to_i }
      # Collections already grouped, sort within each group
      collections.each_value { |cols| cols.sort_by! { |c| -c.created_at.to_i } }
    else # 'alpha'
      authors.sort_by! { |a| a.name.to_s }
      texts.sort_by! { |m| m.title_and_authors.to_s }
      tags.sort_by! { |t| t.name.to_s }
      collections.each_value { |cols| cols.sort_by! { |c| c.title.to_s } }
    end
  end

  public

  def like
    unless current_user.nil?
      @m = Manifestation.find(params[:id])
      @m.likers << current_user unless @m.likers.include?(current_user)
    end
    head :ok
  end

  def unlike
    unless current_user.nil?
      @m = Manifestation.find(params[:id])
      @m.likers.delete(current_user) # safely fails if already deleted
    end
    head :ok
  end

  def dict
    if @m.expression.work.genre == 'lexicon'

      begin
        @page = params[:page] || 1
        @page = 1 if ['0', ''].include?(@page) # slider sets page to zero or '', awkwardly
        @page = @page.to_i
      rescue StandardError
        # sometimes web crawlers can send a page with a rubbish value so we fail on converting it to int
        @page = 1
      end

      @dict_list_mode = params[:dict_list_mode] || 'list'
      @emit_filters = true if params[:load_filters] == 'true' || params[:emit_filters] == 'true'
      @e = @m.expression
      @header_partial = 'manifestation/dict_top'
      @pagetype = :manifestation
      @page_title = "#{@m.title_and_authors} - #{t(:default_page_title)}"
      @entity = @m
      @print_url = dict_print_path(@m)
      @all_headwords = DictionaryEntry.where(manifestation_id: @m.id)
      if params[:page].present?
        params[:to_letter] = nil # if page was specified, forget the to_letter directive
      end
      oldpage = @page
      nonnil_headwords = DictionaryEntry.select(:sequential_number, :sort_defhead).where("manifestation_id = #{@m.id} and defhead is not null").order(sequential_number: :asc) # use paging to calculate first/last in sequence, to allow pleasing lists of 100 items each, no matter how many skipped headwords there are
      @total_headwords = nonnil_headwords.length
      @headwords_page = nonnil_headwords.page(@page)
      @total_pages = @headwords_page.total_pages
      if params[:to_letter].present? # for A-Z navigation, we need to adjust the page
        adjust_page_by_letter(nonnil_headwords, params[:to_letter], :sort_defhead, nil, false)
        @headwords_page = nonnil_headwords.page(@page) if oldpage != @page # re-get page X of manifestations if adjustment was made
      end

      @total = @total_headwords # needed?
      @filters = []
      if @headwords_page.none?
        first_seqno = 9
        last_seqno = 1 # safely generate zero results in following query
      else
        first_seqno = @headwords_page.first.sequential_number
        last_seqno = @headwords_page.last.sequential_number
      end
      @headwords = DictionaryEntry.where("manifestation_id = #{@m.id} and sequential_number >= #{first_seqno} and sequential_number <= #{last_seqno}").order(sequential_number: :asc)
      @ab = prep_ab(@all_headwords, @headwords_page, :sort_defhead)
    else
      redirect_to action: 'read', id: @m.id
    end
  end

  def dict_entry
    @entry = DictionaryEntry.find(params[:entry])
    @m = Manifestation.find(params[:id])
    if @entry.nil? || @m.nil? || @entry.manifestation_id != @m.id
      head :not_found
      return
    end

    # Check if manifestation is published or user is an editor
    unless @m.published? || current_user&.editor?
      flash.notice = t(:work_not_available)
      redirect_to '/'
    else
      @header_partial = 'manifestation/dict_entry_top'
      @pagetype = :manifestation
      @page_title = "#{@entry.defhead} – #{@m.title_and_authors} – #{t(:default_page_title)}"
      @entity = @m
      @e = @m.expression
      @print_url = dict_entry_print_path(@m, @entry)
      @prev_entries = @entry.get_prev_defs(5)
      @next_entries = @entry.get_next_defs(5)
      @prev_entry = @prev_entries[0] # may be nil if at beginning of dictionary
      @next_entry = @next_entries[0] # may be nil if at [temporary] end of dictionary
      @skipped_to_prev = @prev_entry.nil? ? 0 : @entry.sequential_number - @prev_entry.sequential_number - 1
      @skipped_to_next = @next_entry.nil? ? 0 : @next_entry.sequential_number - @entry.sequential_number - 1
      @incoming_links = @entry.incoming_links.includes(:incoming_links)
      @outgoing_links = @entry.outgoing_links.includes(:outgoing_links)
    end
  end

  def read
    if @m.deprecated?
      handle_deprecated_read
    elsif @m.expression.work.genre == 'lexicon' && DictionaryEntry.exists?(manifestation: @m)
      redirect_to action: 'dict', id: @m.id
    else
      prep_for_read
      if @title_footnote.present?
        @title_footnote = "\u200F#{@title_footnote}"
      end
      @proof = Proof.new
      @new_recommendation = Recommendation.new
      @tagging = Tagging.new
      @tagging.taggable = @m
      @taggings = @m.taggings

      recommendations = @m.recommendations.preload(:user)
      @my_pending_recs = recommendations.select { |r| r.pending? && r.user == current_user }
      @app_recs = recommendations.select(&:approved?)
      @total_recs = @my_pending_recs.size + @app_recs.size

      @links = @m.external_links.group_by(&:linktype)
      # A volume holding only this text redirects here (CollectionsController#show), so surface the
      # volume's own data -- its lexicon citations and cover image -- on this page. Only the parent
      # volume chosen by select_parent_containment (@volumes) counts, so the cover always matches
      # the volume in the breadcrumbs.
      @sole_volume = @m.sole_containing_volume(@volumes)
      @lex_citations = @sole_volume&.lex_citations&.includes(:authors, :manifestation) || []

      @header_partial = 'manifestation/work_top'
      @works_about = @w.works_about
      @scrollspy_target = 'chapternav'
      prep_user_content(:manifestation)
    end
  end

  def readmode
    @readmode = true
    prep_for_read
  end

  def print
    @print = true
    prep_for_print

    @html = MakeHeadingIdsUnique.call(@m.to_html)
    @footer_url = manifestation_url(@m)
  end

  def dict_print
    @print = true
    @e = @m.expression

    if @m.expression.work.genre == 'lexicon'
      # Get all dictionary entries for printing (no pagination)
      @headwords = DictionaryEntry.where(manifestation_id: @m.id).where.not(defhead: nil).order(sequential_number: :asc)
      @footer_url = dict_browse_url(@m)
    else
      redirect_to action: 'print', id: @m.id
    end
  end

  def dict_entry_print
    @print = true
    @entry = DictionaryEntry.find(params[:entry])

    if @entry.manifestation_id != @m.id
      head :not_found
      return
    end

    @e = @m.expression
    @footer_url = dict_entry_url(@m, @entry)
  end

  def download
    format = params[:format]
    unless Downloadable.doctypes.include?(format)
      flash[:error] = t(:unrecognized_format)
      redirect_to manifestation_path(params[:id])
      return
    end

    # NOTE: Asaf disabled this transaction because it caused a failure to attach the downloadable
    #  in dev and testing environments. There is now a check for attachment inside the FreshDownloadable
    #  logic so the transaction is less needed. If you re-enable it, please test thoroughly.
    # Wrapping download code into transaction to make it atomic
    # Without this we had situation when Downloadable object was created but attachmnt creation failed
    # Downloadable.transaction do
    m = Manifestation.find(params[:id])
    dl = GetFreshManifestationDownloadable.call(m, format)
    track_download(m, format)
    redirect_to rails_blob_url(dl.stored_file, disposition: :attachment)
    # end
  end

  def render_html
    @m = Manifestation.find(params[:id])
    @html = MultiMarkdown.new(@m.markdown).to_html.force_encoding('UTF-8').gsub(%r{<figcaption>.*?</figcaption>}, '') # remove MMD's automatic figcaptions
  end

  def period
    @pagetype = :works
    @works_list_title = t(:works_by_period) + ': ' + t(params[:period])
    @periods = [params[:period]]
    browse
  end

  def genre
    @pagetype = :works
    @works_list_title = t(:works_by_genre) + ': ' + helpers.textify_genre(params[:genre])
    if params[:genre].present?
      @genres = [params[:genre]]
      browse
    else
      flash[:error] = t(:no_such_item)
      redirect_to '/'
    end
  end

  # this one is called via AJAX
  def get_random
    work = if params[:genre].present?
             randomize_works_by_genre(params[:genre], 1)[0]
           else
             randomize_works(1)[0]
           end
    render partial: 'shared/surprise_work',
           locals: { passed_mode: params[:mode], manifestation: work, id_frag: params[:id_frag], passed_genre: params[:genre],
                     side: params[:side] }
  end

  def surprise_work
    work = Manifestation.all_published.order(Arel.sql('RAND()')).limit(1)[0]
    render partial: 'surprise_work', locals: { work: work }
  end

  # temporary action to map to the first manifestation of the work;
  # # TODO: in the future, show something intelligent about multiple expressions per work
  def workshow
    e = Expression.find_by(work_id: params[:id])
    if e.nil? || e.manifestations.empty?
      flash[:error] = t(:no_such_item)
      redirect_to '/'
    else
      m = e.manifestations.first
      redirect_to manifestation_path(m)
    end
  end

  def autocomplete_dict_entry
    term = params[:term]
    # we search *aliases*, to find headwords even without diacritics, or with spelling variants
    items = if term.present?
              DictionaryAlias.joins(:dictionary_entry).where(dictionary_entry: { manifestation_id: params[:manifestation_id] }).where(
                'alias like ?', "#{term}%"
              ).limit(15)
            else
              {}
            end
    results = items.map do |item|
      val = item.dictionary_entry.defhead
      { id: item.dictionary_entry_id, label: val, value: val }
    end
    render json: results, root: false
  end
  #############################################
  # editor actions

  def remove_image
    attachment = @m.images.find_by(id: params[:image_id])
    unless attachment.nil?
      attachment.purge
      @m.clear_redirect_urls_cache
      @img_id = params[:image_id]
      respond_to do |format|
        format.js
      end
    else
      head :ok
    end
  end

  def remove_link
    @m = Manifestation.find(params[:id])
    l = @m.external_links.where(id: params[:link_id])
    unless l.empty?
      l[0].destroy
      flash[:notice] = t(:deleted_successfully)
    else
      flash[:error] = t(:no_such_item)
    end
    redirect_to action: :show, id: params[:id]
  end

  def list
    # calculations
    @page_title = t(:catalog_title)
    @total = Manifestation.count
    # form input
    session[:mft_q_params] = if params[:commit].present?
                               params.permit(%i(title author status page)).to_h # make prev. params accessible to view
                             else
                               { title: '', author: '', status: '' }
                             end
    @urlbase = url_for(action: :show, id: 1)[0..-2]
    # DB
    @manifestations = Manifestation.includes(expression: :work)

    # Apply filters
    @manifestations = @manifestations.where('title like ?', "%#{params[:title]}%") if params[:title].present?
    @manifestations = @manifestations.where('cached_people like ?', "%#{params[:author]}%") if params[:author].present?
    @manifestations = @manifestations.where(status: params[:status]) if params[:status].present?

    # Calculate filtered count before pagination
    @filtered_count = @manifestations.count

    # Apply ordering and pagination
    @manifestations = if params[:title].blank? && params[:author].blank? && params[:status].blank?
                        @manifestations.page(params[:page]).order(updated_at: :desc)
                      else
                        @manifestations.page(params[:page]).order(:sort_title)
                      end
  end

  def show
    @m = Manifestation.find(params[:id])
    @page_title = t(:show) + ': ' + @m.title_and_authors
    @e = @m.expression
    @w = @e.work
    @html = MultiMarkdown.new(@m.markdown).to_html.force_encoding('UTF-8').gsub(%r{<figcaption>.*?</figcaption>}, '') # remove MMD's automatic figcaptions
    @html = highlight_suspicious_markdown(@html) # highlight suspicious markdown in backend
    h = @m.legacy_htmlfile
    return if h.nil? || h.url.nil? || h.url.empty?

    @legacy_url = 'https://old.benyehuda.org' + h.url
  end

  def edit
    @m = Manifestation.find(params[:id])
    @page_title = t(:edit_markdown) + ': ' + @m.title_and_authors
    @html = MultiMarkdown.new(@m.markdown).to_html.force_encoding('UTF-8').gsub(%r{<figcaption>.*?</figcaption>}, '') # remove MMD's automatic figcaptions
    @html = highlight_suspicious_markdown(@html) # highlight suspicious markdown in backend
    @markdown = @m.markdown
    @footnote_discrepancies = DetectFootnoteDiscrepancies.call(@markdown)
    h = @m.legacy_htmlfile
    return if h.nil? || h.url.nil? || h.url.empty?

    @legacy_url = 'https://old.benyehuda.org' + h.url
  end

  def edit_metadata
    @m = Manifestation.find(params[:id])
    @page_title = t(:edit_metadata) + ': ' + @m.title_and_authors
    @e = @m.expression
    @w = @e.work
  end

  def preview_link_expression
    @m = Manifestation.find(params[:id])
    other_m = Manifestation.find_by(id: params[:other_manifestation_id])
    if other_m.nil?
      render partial: 'manifestation/link_expression_preview',
             locals: { error: t(:manifestation_not_found), other_m: nil, other_w: nil, other_e: nil,
                       ia_warning: nil, manifestation_id: @m.id }
      return
    end
    @other_m = other_m
    @other_e = other_m.expression
    @other_w = @other_e.work
    @w = @m.expression.work
    ia_warning = ia_mismatch_warning(@w, @other_w)
    render partial: 'manifestation/link_expression_preview',
           locals: { error: nil, other_m: @other_m, other_e: @other_e, other_w: @other_w,
                     ia_warning: ia_warning, manifestation_id: @m.id }
  end

  def link_expression
    @m = Manifestation.find(params[:id])
    @e = @m.expression
    @w = @e.work
    other_m = Manifestation.find_by(id: params[:other_manifestation_id])
    if other_m.nil?
      flash[:alert] = t(:manifestation_not_found)
      redirect_to manifestation_edit_metadata_path(id: @m.id)
      return
    end
    other_w = other_m.expression.work
    if other_w == @w
      flash[:notice] = t(:expressions_already_linked)
      redirect_to manifestation_edit_metadata_path(id: @m.id)
      return
    end
    result = MergeWorks.call(@w, other_w)
    if result[:success]
      flash[:notice] = t(:expressions_linked_successfully)
    else
      flash[:alert] = t(:expressions_link_failed, error: result[:error])
    end
    redirect_to manifestation_edit_metadata_path(id: @m.id)
  end

  # Soft-deletes this Manifestation, redirecting future requests for it to another one, identified
  # either by a literal id or by the autocomplete field. A literal id, when given, wins.
  def soft_delete
    @m = Manifestation.find(params[:id])
    target_id = params[:soft_redirect_id].presence || params[:soft_redirect_autocomplete_id].presence
    result = SoftDeleteManifestation.call(@m, Manifestation.find_by(id: target_id))
    if result[:success]
      flash[:notice] = t(:soft_delete_succeeded, id: target_id)
    else
      flash[:alert] = t(:soft_delete_failed, error: result[:error])
    end
    redirect_to manifestation_show_path(@m.id)
  end

  # Splits this Manifestation into a new Collection of texts, one per '## ' heading. See
  # ConvertManifestationToCollection for the details.
  def convert_to_collection
    @m = Manifestation.find(params[:id])
    result = ConvertManifestationToCollection.call(@m, params[:collection_type])
    if result[:success]
      flash[:notice] = t(:convert_to_collection_succeeded)
      redirect_to collection_path(result[:collection])
    else
      flash[:alert] = t(:convert_to_collection_failed, error: result[:error])
      redirect_to manifestation_show_path(@m.id)
    end
  end

  # Undoes a soft-deletion by returning the text to public view. Only the status is restored: the
  # collection items, anthology texts, taggings, recommendations and external links moved to the
  # redirect target are indistinguishable from the ones that were already there, so they stay put,
  # and the text does not rejoin any collection it was removed from.
  def undo_soft_delete
    @m = Manifestation.find(params[:id])
    if @m.deprecated?
      @m.update!(status: :published)
      flash[:notice] = t(:undo_soft_delete_succeeded)
    else
      flash[:alert] = t(:undo_soft_delete_not_deprecated)
    end
    redirect_to manifestation_show_path(@m.id)
  end

  def chomp_period
    @m = Manifestation.find(params[:id])
    @e = @m.expression
    @w = @e.work
    [@m, @e, @w].each do |rec|
      if rec.title[-1] == '.'
        rec.title = rec.title[0..-2]
        rec.save!
      end
    end
    redirect_to admin_suspicious_titles_path
  end

  def add_aboutnesses
    @m = Manifestation.find(params[:id])
    @e = @m.expression
    @w = @e.work
    @page_title = t(:add_aboutnesses) + ': ' + @m.title_and_authors
    @aboutness = Aboutness.new
  end

  def add_images
    prev_count = @m.images.count
    @m.images.attach(params.permit(images: [])[:images])
    @m.clear_redirect_urls_cache
    new_count = @m.images.count
    flash[:notice] = I18n.t(:uploaded_images, images_added: new_count - prev_count, total: new_count)
    redirect_to action: :show, id: @m.id
  end

  def update
    @m = Manifestation.find(params[:id])
    # update attributes
    if params[:commit] == t(:save)
      Chewy.strategy(:atomic) do
        if params[:markdown].nil? # metadata edit
          @e = @m.expression
          @w = @e.work
          @w.title = params[:wtitle]
          @w.genre = params[:genre]
          @w.orig_lang = params[:wlang]
          @w.origlang_title = params[:origlang_title]
          @w.date = params[:wdate]
          @w.comment = params[:wcomment]
          @w.primary = params[:primary] == 'true'
          @e.language = params[:elang]
          @e.mediating_language = params[:mediating_language].presence
          @e.title = params[:etitle]
          @e.date = params[:edate]
          @e.comment = params[:ecomment]
          @e.intellectual_property = params[:intellectual_property]
          @e.source_edition = params[:source_edition]
          @e.first_publication_date = params[:first_publication_date]
          @e.period = params[:period]
          @m.title = params[:mtitle]
          @m.sort_title = params[:sort_title]
          @m.alternate_titles = params[:alternate_titles]
          @m.responsibility_statement = params[:mresponsibility]
          @m.comment = params[:mcomment]
          @m.status = params[:mstatus].to_i
          @m.sefaria_linker = params[:sefaria_linker]
          @m.exclude_from_index = params[:exclude_from_index].present?
          if params[:add_url].present?
            @m.external_links.create!(url: params[:add_url], linktype: params[:link_type].to_i,
                                      description: params[:link_description], status: :approved)
          end
          @w.save!
          @e.save!
        else # markdown edit and save
          if params[:newtitle].present?
            @e = @m.expression
            @w = @e.work
            @m.title = params[:newtitle]
            @e.title = params[:newtitle]
            @w.title = params[:newtitle] if @w.orig_lang == @e.language # update work title if work in Hebrew
            @e.save!
            @w.save!
          end
          @m.markdown = params[:markdown]
          @m.conversion_verified = params[:conversion_verified]
        end
        @m.recalc_cached_people
        @m.recalc_heading_lines
        @m.save!
        if current_user.has_bit?('edit_catalog')
          redirect_to action: :show, id: @m.id
        else
          redirect_to controller: :admin, action: :index
        end
        flash[:notice] = I18n.t(:updated_successfully)
      end
    elsif params[:commit] == t(:preview)
      @m = Manifestation.find(params[:id])
      @page_title = t(:edit_markdown) + ': ' + @m.title_and_authors
      @html = MultiMarkdown.new(params[:markdown]).to_html.force_encoding('UTF-8').gsub(%r{<figcaption>.*?</figcaption>}, '') # remove MMD's automatic figcaptions
      @html = highlight_suspicious_markdown(@html) # highlight suspicious markdown in backend
      @markdown = params[:markdown]
      @footnote_discrepancies = DetectFootnoteDiscrepancies.call(@markdown)
      @newtitle = params[:newtitle]

      h = @m.legacy_htmlfile
      unless h.nil? || h.url.nil?
        @legacy_url = 'https://old.benyehuda.org' + h.url
      end
      render action: :edit
    end
  end

  # Display KWIC concordance browser for a manifestation
  def kwic
    @m = Manifestation.find(params[:id])
    if @m.nil?
      head :not_found
      return
    end

    @page_title = "#{t(:kwic_concordance)} - #{@m.title} - #{t(:default_page_title)}"
    @pagetype = :manifestation
    @entity = @m
    @entity_type = 'Manifestation'

    # Use fresh downloadable mechanism to ensure KWIC downloadable exists
    dl = ensure_kwic_downloadable_exists(@m)

    # Parse concordance data from the stored downloadable
    if dl&.stored_file&.attached?
      kwic_text = dl.stored_file.download.force_encoding('UTF-8')
      @concordance_data = ParseKwicConcordance.call(kwic_text)

      # Enrich instances with manifestation ID for context fetching
      @concordance_data.each do |entry|
        entry[:instances].each do |instance|
          instance[:manifestation_id] = @m.id
        end
      end
    else
      # Fallback: generate if downloadable is missing (shouldn't happen after ensure_kwic_downloadable_exists)
      labelled_texts = [{
        label: @m.title,
        buffer: @m.to_plaintext,
        item_id: @m.id,
        item_type: 'Manifestation'
      }]
      @concordance_data = kwic_concordance(labelled_texts)
    end

    # Pagination setup
    @per_page = (params[:per_page] || 10).to_i
    @per_page = 10 unless [10, 25, 50].include?(@per_page)

    # Filtering
    @filter_text = params[:filter].to_s.strip
    if @filter_text.present?
      @concordance_data = @concordance_data.select do |entry|
        entry[:token].include?(@filter_text)
      end
    end

    # Sorting
    @sort_by = params[:sort].to_s.strip
    @sort_by = 'alphabetical' unless %w(alphabetical frequency).include?(@sort_by)
    @concordance_data = sort_concordance_data(@concordance_data, 'frequency') if @sort_by == 'frequency' # data is already alphabetical by default

    @total_entries = @concordance_data.length
    @page = (params[:page] || 1).to_i
    @total_pages = (@total_entries.to_f / @per_page).ceil
    @page = [@page, @total_pages].min if @total_pages > 0
    @page = 1 if @page < 1

    offset = (@page - 1) * @per_page
    @concordance_entries = @concordance_data[offset, @per_page] || []
  end

  # Get extended context for a paragraph (AJAX endpoint)
  def kwic_context
    @m = Manifestation.find(params[:id])
    paragraph_num = params[:paragraph].to_i

    context = get_extended_context(@m, paragraph_num)

    render json: {
      prev: context[:prev],
      current: context[:current],
      next: context[:next]
    }
  end

  # Download filtered or full KWIC concordance
  def kwic_download
    @m = Manifestation.find(params[:id])
    if @m.nil?
      head :not_found
      return
    end

    # Generate concordance data
    labelled_texts = [{
      label: @m.title,
      buffer: @m.to_plaintext
    }]
    concordance_data = kwic_concordance(labelled_texts)

    # Apply filter if present
    filter_text = params[:filter].to_s.strip
    if filter_text.present?
      concordance_data = concordance_data.select do |entry|
        entry[:token].include?(filter_text)
      end
    end

    # Generate text file
    kwic_text = format_concordance_as_text(concordance_data)

    filename = DownloadFilename.call(@m.title, 'kwic')

    track_download(@m, 'kwic')
    send_data kwic_text,
              filename: filename,
              type: 'text/plain; charset=utf-8',
              disposition: 'attachment'
  end

  def fetch_originating_task
    # Find an Ingestible that contains this manifestation's ID in its ingested_changes texts array
    # First use the database to filter to records that might contain this ID,
    # then parse only those to ensure it's in the texts array (not collections)
    ingestible = Ingestible.where('ingested_changes LIKE ?', "%#{@m.id}%")
                           .where.not(ingested_changes: nil)
                           .where.not(originating_task: [nil, ''])
                           .find do |ing|
      changes = JSON.parse(ing.ingested_changes)
      texts = changes['texts'] || []
      texts.any? { |text_array| text_array[0] == @m.id }
    rescue JSON::ParserError
      false
    end

    originating_task_url = ingestible&.originating_task

    respond_to do |format|
      format.js do
        render partial: 'originating_task_result', locals: { originating_task_url: originating_task_url }
      end
    end
  end

  protected

  def restore_filters
    filters = filters_to_restore(:works_filters)
    redirect_to works_path(filters.symbolize_keys) if filters.present?
  end

  def valid_query?
    return true unless params[:to_letter].present? && (params[:to_letter].any_hebrew? == false)
  end

  # binary-search function for ab_pagination
  def bfunc(coll, page, l, field, direction)
    recs = coll.order(field).page(page)
    rec = recs.first
    return true if rec.nil?

    c = nil
    i = 0
    reccount = recs.count
    while c.nil? && i < reccount
      c = rec[field][0] unless rec[field].nil? # unready dictionary definitions will have their sort_defhead (and defhead) nil, so move on
      i += 1
      rec = recs[i]
    end
    c = '' if c.nil?
    if [:desc, 'desc'].include?(direction)
      return true if c == l || c < l # already too high a page

    elsif c == l || c > l
      return true # already too high a page

    end
    return false
  end

  def adjust_page_by_letter(coll, l, field, direction, is_es)
    # binary search to find page where letter begins
    ret = (1..@total_pages).bsearch do |page|
      if is_es
        es_bfunc(coll, page, l, field, direction)
      else
        bfunc(coll, page, l, field, direction)
      end
    end
    unless ret.nil?
      ret -= 1 unless ret == 1
      @page = ret
    else # bsearch returns nil if last page's bfunc returns false
      @page = @total_pages
    end
  end

  # rubocop:disable Metrics/MethodLength
  def build_es_filter_from_filters
    ret = {}
    @filters = []
    # periods
    @periods = params['ckb_periods'] if @periods.blank?
    if @periods.present?
      ret['periods'] = @periods
      @filters += @periods.map { |x| [I18n.t(x), "period_#{x}", :checkbox] }
    end

    # genres
    @genres = params['ckb_genres'] if @genres.blank?
    if @genres.present?
      ret['genres'] = @genres
      @filters += @genres.map { |x| [helpers.textify_genre(x), "genre_#{x}", :checkbox] }
    end

    # tags by tag_id
    # Use @tag_ids if already set (from by_tag action), otherwise use params
    tag_ids_source = @tag_ids.present? ? @tag_ids.to_s : params['tag_ids']
    tag_ids_array = tag_ids_source.split(',').map(&:to_i) if tag_ids_source.present?
    if tag_ids_array.present?
      tag_data = Tag.where(id: tag_ids_array).pluck(:id, :name)
      ret['tags'] = tag_data.map(&:last)
      @filters += tag_data.map { |x| [x.last, "tag_#{x.first}", :checkbox] }
      @tag_ids = tag_ids_array.join(',') # Keep as comma-separated string for the form
    end

    # copyright
    @intellectual_property_types = params['ckb_intellectual_property']
    if @intellectual_property_types.present?
      ret['intellectual_property_types'] = @intellectual_property_types
      @filters += @intellectual_property_types.map do |x|
        [helpers.textify_intellectual_property(x), "intellectual_property_#{x}", :checkbox]
      end
    end

    # authors genders
    @genders = params['ckb_genders']
    if @genders.present?
      ret['author_genders'] = @genders
      @filters += @genders.map { |x| [I18n.t(:author) + ': ' + I18n.t(x), "gender_#{x}", :checkbox] }
    end

    # translator genders
    @tgenders = params['ckb_tgenders']
    if @tgenders.present?
      ret['translator_genders'] = @tgenders
      @filters += @tgenders.map { |x| [I18n.t(:translator) + ': ' + I18n.t(x), "tgender_#{x}", :checkbox] }
    end

    # languages
    @languages = params['ckb_languages']
    @languages = [@languages] if @languages.is_a?(String) # if only one language was selected, it will come as a string instead of an array, so convert to array for consistent processing
    if @languages.present?
      if @languages == ['xlat']
        @languages = get_langs.reject { |x| x == 'he' }
      else
        @languages.delete('xlat')
      end
      ret['original_languages'] = @languages
      @filters += @languages.map { |x| ["#{I18n.t(:orig_lang)}: #{helpers.textify_lang(x)}", "lang_#{x}", :checkbox] }
    end

    # collection types (in_volume, in_periodical, uncollected)
    @collection_types = params['ckb_collection_types']
    # Only apply filter if not all three are selected (which would mean "show everything")
    if @collection_types.present? && @collection_types.sort != %w(in_periodical in_volume uncollected).sort
      ret['collection_types'] = @collection_types
      @filters += @collection_types.map do |x|
        [I18n.t("collection_type_#{x}"), "collection_type_#{x}", :checkbox]
      end
    end

    # dates
    @fromdate = params['fromdate'].to_i if params['fromdate'].present?
    @todate = params['todate'].to_i if params['todate'].present?
    @datetype = params['date_type']
    range_expr = {}

    if @fromdate.present?
      range_expr['from'] = @fromdate
      @filters << ["#{I18n.t('d' + @datetype)} #{I18n.t(:fromdate)}: #{@fromdate}", :fromdate, :text]
    end

    if @todate.present?
      range_expr['to'] = @todate
      @filters << ["#{I18n.t('d' + @datetype)} #{I18n.t(:todate)}: #{@todate}", :todate, :text]
    end

    unless range_expr.empty?
      raise "Wrong datetype: #{@datetype}" unless %w(uploaded created published first_published).include?(@datetype)

      datefield = "#{@datetype}_between"
      ret[datefield] = range_expr
    end

    # author ids - multi-select authors
    if params['authors'].present?
      author_ids = params['authors'].split(',').map(&:to_i)
      ret['author_ids'] = author_ids
      @authors = author_ids # .join(',')
      @authors_names = params['authors_names']
      @filters << [I18n.t(:authors_xx, xx: @authors_names), 'authors', :authorlist]
    end

    # in browse UI we can search by author name or by title
    @search_type = params['search_type'].presence || 'authorname'
    if @search_type == 'authorname'
      @authorstr = params['authorstr']
      @search_input = ''
      if @authorstr.present?
        ret['author'] = @authorstr
        @filters << [I18n.t(:author_x, x: @authorstr), :authors, :text]
      end
    else
      @authorstr = ''
      @search_input = params['search_input']
      if @search_input.present?
        ret['title'] = @search_input
        @filters << [I18n.t(:title_x, x: @search_input), :search_input, :text]
      end
    end

    # fulltext search is a separate filter
    @fulltext_input = params['fulltext_input']
    if @fulltext_input.present?
      ret['fulltext'] = @fulltext_input
      @filters << [I18n.t(:text_contains_x, x: @fulltext_input), :fulltext_input, :text]
    end

    return ret
  end
  # rubocop:enable Metrics/MethodLength

  def prepare_totals(collection)
    standard_aggregations = {
      periods: { terms: { field: 'period' } },
      genres: { terms: { field: 'genre' } },
      languages: { terms: { field: 'orig_lang', size: get_langs.count + 1 } },
      intellectual_property_types: { terms: { field: 'intellectual_property' } },
      author_genders: { terms: { field: 'author_gender' } },
      translator_genders: { terms: { field: 'translator_gender' } },
      # We may need to increase `size` threshold in future if number of authors exceeds 2000
      author_ids: { terms: { field: 'author_ids', size: 2000 } },
      in_volume: { terms: { field: 'in_volume' } },
      in_periodical: { terms: { field: 'in_periodical' } }
    }

    collection = collection.aggregations(standard_aggregations)

    @gender_facet = buckets_to_totals_hash(collection.aggs['author_genders']['buckets'])
    @tgender_facet = buckets_to_totals_hash(collection.aggs['translator_genders']['buckets'])
    @period_facet = buckets_to_totals_hash(collection.aggs['periods']['buckets'])
    @genre_facet = buckets_to_totals_hash(collection.aggs['genres']['buckets'])
    @intellectual_property_facet = buckets_to_totals_hash(collection.aggs['intellectual_property_types']['buckets'])

    @language_facet = buckets_to_totals_hash(collection.aggs['languages']['buckets'])
    @language_facet[:xlat] = @language_facet.except('he').values.sum

    # Build collection type facet from in_volume and in_periodical aggregations
    in_volume_aggs = buckets_to_totals_hash(collection.aggs['in_volume']['buckets'])
    in_periodical_aggs = buckets_to_totals_hash(collection.aggs['in_periodical']['buckets'])

    @collection_type_facet = {
      'in_volume' => in_volume_aggs[1] || 0,
      'in_periodical' => in_periodical_aggs[1] || 0,
      'uncollected' => if in_volume_aggs[0] && in_periodical_aggs[0]
                         [in_volume_aggs[0], in_periodical_aggs[0]].min
                       else
                         0
                       end
    }

    # Preparing list of authors to show in multiselect modal on works browse page
    if collection.filter.present?
      author_ids = collection.aggs['author_ids']['buckets'].pluck('key')
      @authors_list = Authority.where(id: author_ids)
    else
      @authors_list = Authority.all
    end
    @authors_list = @authors_list.select(:id, :name).sort_by(&:name)
  end

  def get_sort_column(sort_by)
    SearchManifestations::SORTING_PROPERTIES[sort_by][:column]
  end

  def es_prep_collection
    @sort_dir = 'default'
    if params[:sort_by].present?
      @sort = params[:sort_by].dup
      @sort_by = params[:sort_by].sub(/_(a|de)sc$/, '')
      @sort_dir = ::Regexp.last_match(0)[1..] unless ::Regexp.last_match(0).nil?
    else
      # use alphabetical sorting by default
      @sort = 'alphabetical_asc'
      @sort_by = 'alphabetical'
      @sort_dir = 'asc'
    end

    filter = build_es_filter_from_filters

    # This param means that we're getting previous page
    # so we should revert sort ordering while quering ElasticSearch index
    @reverse = params[:reverse] == 'true'
    sort_dir_to_use = if @reverse
                        @sort_dir == 'asc' ? 'desc' : 'asc'
                      else
                        @sort_dir
                      end

    @collection = SearchManifestations.call(@sort_by, sort_dir_to_use, filter)

    # Adding filtering by first letter
    @to_letter = params['to_letter']
    if @to_letter.present?
      @collection = @collection.filter({ prefix: { sort_title: @to_letter } })
      @filters << [I18n.t(:title_starts_with_x, x: @to_letter), :to_letter, :text]
    end

    @works = paginate(@collection)
  end

  def prep_ab(whole, subset, fieldname)
    ret = []
    abc_present = whole.pluck(fieldname).map { |t| t.blank? ? '' : t[0] }.uniq.sort
    subset[0] # bizarrely, unless we force this query, the pluck below returns *a wrong set* (off by one page or so)
    abc_active = subset.pluck(fieldname).map { |t| t.blank? ? '' : t[0] }.uniq.sort
    LETTERS.each do |l|
      status = ''
      unless abc_present.include?(l)
        status = abc_active.empty? || l >= abc_active.last ? :disabled : :in_range_disabled
      end
      status = :active if abc_active.include?(l)
      ret << [l, status]
    end
    return ret
  end

  def refuse_unreasonable_page
    return true if params[:page].blank?

    p = params[:page].to_i
    return true unless p.nil? || p > 2000

    head(:forbidden)
  end

  def prep_for_print
    @e = @m.expression
    @w = @e.work

    # We track view event for text itself and for all authors and translators
    track_view(@m)
    @m.authors.each { |author| track_view(author) }
    @m.translators.each { |translator| track_view(translator) }

    @author = @w.authors[0] # TODO: handle multiple authors
    if @author.nil?
      @author = Authority.new(name: '?')
    end
    @translators = @m.translators
    @illustrators = @m.involved_authorities_by_role(:illustrator)
    @photographers = @m.involved_authorities_by_role(:photographer)
    @annotators = @m.involved_authorities_by_role(:annotator)
    @designers = @m.involved_authorities_by_role(:designer)
    @editors = @m.involved_authorities_by_role(:editor)
    @contributors = @m.involved_authorities_by_role(:contributor)
    @others = @m.involved_authorities_by_role(:other)
    @page_title = "#{@m.title_and_authors} - #{t(:default_page_title)}"
  end

  def prep_for_read
    prep_for_print

    # The HTML includes translated permalink buttons, so it is cached per locale. Change the key's suffix whenever
    # the generated markup changes, to avoid serving stale HTML.
    cache_key = "#{@m.cache_key_with_version}_with_chapters_and_permalink_buttons_#{I18n.locale}"
    chapters_data = Rails.cache.fetch(cache_key, expires_in: 24.hours) do
      ManifestationHtmlWithChapters.call(@m)
    end

    @html = chapters_data[:html]
    @chapters = chapters_data[:chapters]
    @title_footnote = chapters_data[:title_footnote]

    @tabclass = set_tab('works')
    @entity = @m
    @pagetype = :manifestation
    @liked = (current_user.nil? ? false : @m.likers.include?(current_user))
    if @e.work.expressions.many? # one is the one we're looking at...
      @additional_translations = []
      @e.work.expressions.joins(:manifestations).includes(manifestations: { collection_items: :collection }).find_each do |ex|
        @additional_translations << ex unless ex == @e
      end
    end
    @containments = @m.collection_items.preload(collection: :collection_items).to_a
    @volumes = @m.volumes
    if !@volumes.empty? && @containments.any? { |ci| ci.collection.uncollected? }
      # if the text is in a volume, its inclusion in an uncollected collection is stale
      uncollected_collection_ids = @m.collection_items.select { |ci| ci.collection.uncollected? }.map(&:collection_id)
      # async update the uncollected collection this text was still in
      RefreshUncollectedWorksCollectionJob.perform_later(uncollected_collection_ids)
      @containments.reject! { |ci| ci.collection.uncollected? }
    end
    select_parent_containment
    # Computed after select_parent_containment so it reflects the finally-chosen containment. A work
    # with several parents is never treated as a single-text volume: we still want to show the chosen
    # parent's "inside X" line and navigation alongside the other-parents sidebar.
    @single_text_volume = !@multiple_parents && @containments.size == 1 &&
                          @containments.first.collection.collection_type == 'volume' &&
                          !@containments.first.collection.has_multiple_manifestations?
    # Ancestor collection chain (root-first) for the breadcrumbs of the chosen containment.
    @breadcrumb_collections = breadcrumb_collection_chain(@containments.first)
  end

  private

  # When a manifestation belongs to more than one collection, navigating within one collection can
  # inadvertently land the user on a work that is also in a second collection, whose next/prev
  # controls would then lead them astray. To prevent this we surface only a single parent collection
  # -- both in the "inside X" volume list (@volumes) and in the in-collection navigation
  # (@containments) -- choosing it from (in order of preference):
  #   1. an explicit parent_collection_id param (carried by sibling next/prev links), or
  #   2. the Collection#show page the user arrived from (via the referer header), or
  #   3. the parent with the earliest publication year (fallback for direct/external arrivals).
  # The remaining parent collections are exposed via @other_parent_collections for a sidebar pane.
  def select_parent_containment
    @other_parent_collections = []
    return if @containments.size <= 1

    @multiple_parents = true
    chosen = containment_for_hint(parent_collection_hint) ||
             @containments.min_by { |ci| parent_pub_year(ci) }
    chosen_volume = parent_volume_for(chosen)
    @other_parent_collections = (@containments - [chosen])
                                .map { |ci| parent_volume_for(ci) || ci.collection }
                                .uniq
                                .reject { |c| c == chosen_volume }
                                .sort_by { |c| [c.normalized_pub_year || Float::INFINITY, c.id] }
    @containments = [chosen]
    @volumes = [chosen_volume].compact
  end

  # Builds the ancestor collection chain (root-first) for a chosen containment, used by the
  # Manifestation breadcrumbs. Starting from the immediate parent collection, it walks up to
  # the outermost root, so a text in series A in series B in volume C yields [C, B, A]. The
  # system 'uncollected' collection is not a real container and yields no breadcrumbs. When a
  # collection has several parents we follow the lowest-id one (a deterministic pick for the
  # rare multi-parent case); a visited set guards against cycles.
  def breadcrumb_collection_chain(containment)
    return [] if containment.nil?

    collection = containment.collection
    return [] if collection.nil? || collection.uncollected?

    chain = []
    visited = Set.new
    current = collection
    while current && visited.exclude?(current.id)
      visited.add(current.id)
      chain << current
      current = first_parent_collection(current)
    end
    chain.reverse
  end

  # Deterministically returns a single parent collection of the given collection (or nil), the
  # one with the lowest parent collection_id, eager-loading it to avoid an N+1 while walking the
  # breadcrumb chain. Ordering directly on parent_collection_items (which is otherwise unordered)
  # keeps the chosen ancestor stable across DB/query plans.
  def first_parent_collection(collection)
    collection.parent_collection_items
              .includes(:collection)
              .order(:collection_id)
              .first&.collection
  end

  # Returns the containment matching the given collection id, either directly or via its
  # volume/issue-level ancestor (a Collection#show referer points at the volume, not the sub-series).
  def containment_for_hint(collection_id)
    return nil if collection_id.nil?

    @containments.find { |ci| ci.collection_id == collection_id || parent_volume_for(ci)&.id == collection_id }
  end

  # The volume/issue-level collection a containment ultimately belongs to (itself if it is one, its
  # volume/issue ancestor otherwise, or nil for collections with no such ancestor). Mirrors the
  # per-collection logic in Manifestation#volumes so @volumes stays consistent with the chosen parent.
  def parent_volume_for(containment)
    collection = containment.collection
    return collection if collection.volume? || collection.periodical_issue?

    collection.parent_volume_or_isssue
  end

  # Publication year used to pick the default parent: the volume/issue's year (falling back to the
  # containing collection's own), with unknowns sorting last.
  def parent_pub_year(containment)
    (parent_volume_for(containment) || containment.collection).normalized_pub_year || Float::INFINITY
  end

  # Extracts a hint about the "current" parent collection from the request: an explicit
  # parent_collection_id param takes precedence, otherwise a referer pointing at a Collection#show
  # page (/collections/:id) is used. Returns an Integer id or nil.
  def parent_collection_hint
    id = params[:parent_collection_id].presence
    return id.to_i if id

    ref = request.referer
    return nil if ref.blank?

    path = URI(ref).path
    match = path.match(%r{\A/collections/(\d+)})
    match && match[1].to_i
  rescue URI::InvalidURIError
    nil
  end

  # A soft-deleted text sends every reader -- editors included -- on to its replacement. If the
  # chain leads nowhere (no target, or a cycle), there is nothing to show, so fall back to the
  # same treatment any other unavailable text gets.
  def handle_deprecated_read
    destination = @m.soft_redirect_destination
    if destination.nil?
      flash.notice = t(:work_not_available)
      redirect_to '/'
    else
      redirect_to url_for(action: :read, id: destination.id)
    end
  end

  def set_manifestation
    @m = Manifestation.find(params[:id])

    # #read forwards a soft-deleted text to its replacement, so it has to be reached rather than
    # turned away here by the not-published check below.
    return if @m.deprecated? && action_name == 'read'

    return if @m.published? || current_user&.editor?

    flash.notice = t(:work_not_available)
    redirect_to '/'
  end

  def ia_mismatch_warning(work_a, work_b)
    fingerprint = ->(work) { work.involved_authorities.map { |ia| [ia.authority_id, ia.role] }.sort }
    return nil if fingerprint.call(work_a) == fingerprint.call(work_b)

    t(:expressions_link_ia_mismatch)
  end
end

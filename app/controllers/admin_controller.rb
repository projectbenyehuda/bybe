# frozen_string_literal: true

require 'csv'

# TEST_ENV_NUMBER is only set when running specs in parallel (see bin/parallel_rspec)
TAGGING_LOCK = "/tmp/tagging#{ENV.fetch('TEST_ENV_NUMBER', nil)}.lock".freeze
TAGGING_LOCK_TIMEOUT = 15 # 15 minutes
PROGRESS_SERIES = [5, 10, 25, 50, 75, 100, 150, 200, 300, 400, 500, 750, 1000, 1250, 1500, 2000, 3000, 4000, 5000,
                   10_000].freeze

class AdminController < ApplicationController
  include PaperTrailHelpers

  # #similar_titles considers two works similar when they share a cached_people and the leading
  # SIMILAR_TITLE_PREFIX_LENGTH characters of their title.
  SIMILAR_TITLE_PREFIX_LENGTH = 9
  SIMILAR_TITLES_PER_PAGE = 50
  MISSING_IMAGES_PER_PAGE = 50

  before_action :require_editor
  before_action :obtain_tagging_lock,
                only: %i(approve_tag approve_tag_and_next reject_tag escalate_tag reject_tag_and_next merge_tag
                         merge_tagging approve_tagging reject_tagging escalate_tagging tag_moderation tag_review
                         undo_reject_tag undo_approve_tagging undo_reject_tagging)
  before_action :require_admin, only: %i(manifestation_batch_tools destroy_manifestation unpublish_manifestation)
  # before_action :require_admin, only: [:missing_languages, :missing_genres, :incongruous_copyright, :missing_copyright, :similar_titles]
  autocomplete :collection, :title, full: true, display_value: :title_and_authors
  autocomplete :publication, :title

  layout false, only: %i(merge_tag merge_tagging confirm_with_comment) # popups
  layout 'backend', only: %i(tag_moderation tag_review tagging_review edit_tag) # eventually change to except: [<popups>]

  def index
    return unless current_user&.editor?

    if current_user.has_bit?('handle_proofs')
      @open_proofs = Proof.where(status: 'new').count.to_s
      @escalated_proofs = Proof.where(status: 'escalated').count.to_s
    end
    if current_user.has_bit?('edit_catalog')
      @current_uploads = HtmlFile.where(assignee: current_user, status: 'Uploaded')
    end
    if current_user.has_bit?('edit_people')
      @ingestibles_pending = Ingestible.where(status: 'awaiting_authorities')
    end
    if current_user.has_bit?('moderate_tags')
      @pending_tags = Tag.where(status: :pending).with_taggings.count
      @pending_taggings = Tagging.where(status: :pending).count
    end
    if current_user.has_bit?('link_moderation')
      @pending_links = ExternalLink.where(status: :submitted).count
    end
    @open_recommendations = LegacyRecommendation.where(status: 'new').count.to_s
    @conv_todo = Manifestation.where(conversion_verified: false, status: Manifestation.statuses[:published]).count
    @manifestation_count = Manifestation.published.count
    @conv_percent_done = (@manifestation_count - @conv_todo) / @manifestation_count.to_f * 100
    @page_title = t(:dashboard)
    @search = SiteWideSearch.new(query: '')
  end

  def autocomplete_authority_name_and_aliases
    items = ElasticsearchAutocomplete.call(
      params[:term],
      AuthoritiesAutocompleteIndex,
      %i(name other_designation)
    )

    render json: json_for_autocomplete(items, :name)
  end

  def autocomplete_manifestation_title
    items = ElasticsearchAutocomplete.call(
      params[:term],
      ManifestationsAutocompleteIndex,
      %i(title alternate_titles)
    )

    render json: json_for_autocomplete(items, :title_and_authors, [:expression_id])
  end

  def autocomplete_person_name
    term = params[:term].to_s.strip

    if term.blank?
      render json: []
      return
    end

    authorities = Authority.where.not(person_id: nil)
                           .where('name LIKE ?', "%#{term}%")
                           .order(:name)
                           .limit(10)

    # Build autocomplete response matching expected format
    items = authorities.map do |authority|
      {
        id: authority.person_id,
        label: authority.name,
        value: authority.name
      }
    end

    render json: items
  end

  ##############################################
  ## Reports
  def raw_tocs
    scope = Authority.joins(:toc).merge(Toc.raw)
    @authors = scope.page(params[:page]).per(15)
    @total = @authors.total_count
    @page_title = t(:raw_tocs)
    Rails.cache.write('report_raw_tocs', @total)
  end

  def messy_tocs
    @authors = []
    Authority.has_toc.includes(:toc).find_each do |p|
      unless p.toc.structure_okay?
        @authors << p
      end
    end
    Rails.cache.write('report_messy_tocs', @authors.count)
  end

  def missing_languages
    mans = Manifestation
           .joins(expression: %i(work involved_authorities))
           .where(works: { orig_lang: :he })
           .merge(InvolvedAuthority.role_translator)
           .distinct
    @total = mans.count
    @mans = mans.preload(expression: { work: { involved_authorities: :authority },
                                       involved_authorities: :authority })
                .page(params[:page]).per(50)
    @page_title = t(:missing_language_report)
    Rails.cache.write('report_missing_languages', @total)
  end

  def missing_genres
    missing_genres = Manifestation.genre(nil)
    @mans = missing_genres.page(params[:page]).per(50)
    @total = missing_genres.count
    @page_title = t(:missing_genre_report)
    Rails.cache.write('report_missing_genres', @total)
  end

  # By default lists authorities without a profile image; with params[:with_images] lists those that have one.
  def missing_images
    @with_images = params[:with_images].present?
    authorities = if @with_images
                    Authority.where.not(profile_image_file_name: nil)
                  else
                    Authority.where(profile_image_file_name: nil)
                  end
    @total = authorities.count
    @authors = authorities.select(:id, :name).order(:name)
    @page_title = t(@with_images ? :authorities_with_images : :missing_images)
    Rails.cache.write('report_missing_images', @total) unless @with_images

    respond_to do |format|
      format.html { @authors = @authors.page(params[:page]).per(MISSING_IMAGES_PER_PAGE) }
      format.csv do
        send_data(missing_images_csv, type: 'text/csv; charset=utf-8',
                                      filename: "#{@with_images ? 'authorities_with_images' : 'missing_images'}.csv")
      end
    end
  end

  def missing_copyright
    @authors = Authority.intellectual_property_unknown.includes(:person)
    records = Manifestation.joins(:expression).merge(Expression.intellectual_property_unknown)
    @total = records.count
    @mans = records.page(params[:page]).per(50)
    @page_title = t(:missing_copyright_report)
    Rails.cache.write('report_missing_copyright', @total)
  end

  def similar_titles
    whitelisted_ids = ListItem.where(listkey: 'similar_title_whitelist', item_type: 'Manifestation').pluck(:item_id)
    # The grouping is done by the database rather than by scanning every manifestation into a Ruby
    # hash, so that only the groups on the requested page have to be materialized.
    people_sql, prefix_sql = similar_title_group_sql
    group_keys = Manifestation.where.not(id: whitelisted_ids)
                              .where.not(title: nil)
                              .group(people_sql, prefix_sql)
                              .having('COUNT(*) > 1')
                              .order(people_sql, prefix_sql)
                              .pluck(people_sql, prefix_sql)
    @total = group_keys.length
    @groups = Kaminari.paginate_array(group_keys).page(params[:page]).per(SIMILAR_TITLES_PER_PAGE)
    @similarities = works_in_similar_title_groups(@groups, whitelisted_ids)
    @containment_chains = containment_chains_by_manifestation_id(@similarities.values.flatten.map(&:id))
    Rails.cache.write('report_similar_titles', @total)
  end

  def mark_similar_as_valid
    m = Manifestation.find(params[:id])
    unless m.nil?
      li = ListItem.new(listkey: 'similar_title_whitelist', item: m)
      li.save!
    end
    head :ok
  end

  # Find works where the author is also a translator -- this *may* be okay, in the case of self-translation,
  # but probably is a mistake
  def suspicious_translations
    records = Manifestation.joins(expression: { work: :involved_authorities })
                           .merge(InvolvedAuthority.role_author)
                           .where(
                             <<~SQL.squish,
                               exists (
                                 select 1 from
                                   involved_authorities iat
                                 where
                                   iat.item_id = expressions.id
                                   and iat.item_type = 'Expression'
                                   and iat.authority_id = involved_authorities.authority_id
                                   and iat.role = ?
                               )
                             SQL
                             InvolvedAuthority.roles[:translator]
                           )
    @total = records.count
    @mans = records.preload(expression: { work: { involved_authorities: :authority },
                                          involved_authorities: :authority })
                   .page(params[:page])
    @page_title = t(:suspicious_translations_report)
    Rails.cache.write('report_suspicious_translations', @total)
  end

  # Find Expressions by different translators with the same title, whose Works are by the same author
  # These likely represent different translations that should be merged under a single Work record
  def duplicate_works
    # Find expressions grouped by work author and expression title
    # where there are multiple expressions with different translators
    duplicate_clusters = {}

    # Get all expressions that are translations
    # We need to include involved_authorities for translators
    # Using .find_each for efficient batch processing with preloaded associations
    Expression.includes(:work, :involved_authorities, work: [:involved_authorities])
              .where(translation: true)
              .find_each do |expr|
      # Skip if work has no author or expression has no translators
      next if expr.work.authors.empty? || expr.translators.empty?

      # Create a key from work's first author and expression title
      key = [expr.work.authors.first.id, expr.title]

      duplicate_clusters[key] ||= []
      duplicate_clusters[key] << expr
    end

    # Filter to only include clusters with multiple expressions by different translators
    # and DIFFERENT Works (not already merged)
    @duplicate_clusters = duplicate_clusters.select do |_key, expressions|
      next false if expressions.length < 2

      # Check that expressions belong to DIFFERENT Works (not already merged)
      work_ids = expressions.map(&:work_id).uniq
      next false if work_ids.length < 2

      # Check that at least two distinct translator sets exist across expressions
      translator_sets = expressions.map { |e| e.translators.map(&:id).sort }.uniq
      translator_sets.length > 1
    end

    # Sort by author name for consistent display - batch load names to avoid N+1
    author_ids = @duplicate_clusters.keys.map(&:first).uniq
    author_names = Authority.where(id: author_ids).pluck(:id, :name).to_h

    @duplicate_clusters = @duplicate_clusters.sort_by do |key, _expressions|
      author_names[key[0]]
    end.to_h

    @total = @duplicate_clusters.keys.length
    @page_title = t(:duplicate_works_report)
    Rails.cache.write('report_duplicate_works', @total)
  end

  def merge_works
    @source_work_id = params[:source_work_id]
    @target_work_id = params[:target_work_id]

    source_work = Work.find(@source_work_id)
    Work.find(@target_work_id)

    # Use a transaction to ensure atomicity
    ActiveRecord::Base.transaction do
      # Reassociate expressions from source to target BEFORE destroying
      source_work.expressions.update_all(work_id: @target_work_id)

      # Reassociate aboutnesses where this work is ABOUT something (topics)
      # These are Aboutness records where work_id = source_work_id
      Aboutness.where(work_id: @source_work_id).update_all(work_id: @target_work_id)

      # Reassociate aboutnesses where OTHER works are ABOUT this work
      # These are Aboutness records where aboutable_id = source_work_id and aboutable_type = 'Work'
      Aboutness.where(aboutable_type: 'Work', aboutable_id: @source_work_id)
               .update_all(aboutable_id: @target_work_id)

      # Reload source work to get updated associations, then destroy
      source_work.reload
      source_work.destroy!
    end

    @success = true
    @message = t(:works_merged_successfully)

    respond_to do |format|
      format.html { redirect_to action: :duplicate_works, notice: @message }
      format.js
    end
  rescue ActiveRecord::RecordNotFound
    @success = false
    @message = t(:work_not_found)
    respond_to do |format|
      format.html { redirect_to action: :duplicate_works, alert: @message }
      format.js
    end
  rescue StandardError => e
    @success = false
    @message = t(:merge_failed, error: e.message)
    respond_to do |format|
      format.html { redirect_to action: :duplicate_works, alert: @message }
      format.js
    end
  end

  def assign_proofs
    p = Proof.where(status: 'new').order(created_at: :asc).first
    if p.nil?
      flash[:notice] = t(:no_more_items)
    else
      proofs_by_item = Proof.where(status: 'new', item: p.item)
      proofs_by_item.each do |proof|
        proof.status = 'assigned'
        proof.save!
        ListItem.create!(listkey: 'proofs_by_user', user: current_user, item: proof)
      end
    end
    redirect_to url_for(action: :index)
  end

  def assign_conversion_verification
    @m = Manifestation.where(conversion_verified: false,
                             status: Manifestation.statuses[:published]).order('RAND()').first
    if @m.conv_counter.nil?
      @m.conv_counter = 1
    else
      @m.conv_counter += 1
    end
    @m.save!
    li = ListItem.new(listkey: 'convs_by_user', user: current_user, item: @m)
    li.save!

    redirect_to url_for(controller: :manifestation, action: :edit, id: @m.id)
  end

  def conversion_verification
    @manifestations = Manifestation.where(conversion_verified: false).order(:title).page(params[:page])
    @total = Manifestation.where(conversion_verified: false).count
    @page_title = t(:conversion_verification_report)
    Rails.cache.write('report_conversion_verification', @total)
  end

  def my_convs
    @u = User.find(params[:id])
    if @u.nil?
      flash[:error] = t(:no_such_user)
      redirect_to action: :index
    else
      @items = ListItem.where(listkey: 'convs_by_user', user: @u)
    end
    render layout: false
  end

  def periodless
    @authors = Authority
               .joins(:person)
               .where(people: { period: nil })
               .where(
                 <<~SQL.squish,
                   EXISTS (
                     SELECT 1 FROM manifestations m
                     JOIN expressions e ON m.expression_id = e.id
                     JOIN works w ON e.work_id = w.id
                     JOIN involved_authorities ia ON ia.item_id = w.id AND ia.item_type = 'Work'
                     WHERE ia.authority_id = authorities.id
                       AND ia.role = ?
                       AND m.status = ?
                       AND w.orig_lang = 'he'
                   )
                   OR EXISTS (
                     SELECT 1 FROM manifestations m
                     JOIN expressions e ON m.expression_id = e.id
                     JOIN involved_authorities ia ON ia.item_id = e.id AND ia.item_type = 'Expression'
                     WHERE ia.authority_id = authorities.id
                       AND ia.role = ?
                       AND m.status = ?
                       AND e.language = 'he'
                   )
                 SQL
                 InvolvedAuthority.roles[:author],
                 Manifestation.statuses[:published],
                 InvolvedAuthority.roles[:translator],
                 Manifestation.statuses[:published]
               )
               .includes(:person)
    Rails.cache.write('report_periodless', @authors.length)
  end

  def authors_without_works
    @authors = Authority.where(
      'not exists (select 1 from involved_authorities ia where ia.authority_id = authorities.id)'
    ).includes(:publications).order(:name)
    Rails.cache.write('report_authors_without_works', @authors.length)
  end

  # this is a massive report that takes a long time to run!
  def tocs_missing_links
    @author_keys = []
    @tocs_missing_links = {}
    @tocs_linking_to_missing_items = {}
    Authority.has_toc.each do |p|
      # it may already exist because of being translated by an author we've already processed
      @tocs_missing_links[p.id] = { orig: [], xlat: [] } if @tocs_missing_links[p.id].nil?
      toc_items = []
      begin
        toc_items = p.toc.linked_items
      rescue ActiveRecord::RecordNotFound
        @tocs_linking_to_missing_items[p.id] = []
        found_item_ids = []
        p.toc.linked_item_ids.each do |mid|
          if Manifestation.exists?(mid)
            found_item_ids << mid
          else
            @tocs_linking_to_missing_items[p.id] << mid
          end
        end
        toc_items = Manifestation.find(found_item_ids)
      end
      p.original_works.each do |m|
        @tocs_missing_links[p.id][:orig] << m unless toc_items.include?(m)
      end
      p.translations.includes(expression: :work).find_each do |m|
        @tocs_missing_links[p.id][:xlat] << m unless toc_items.include?(m)
        # additionally, make sure they appear in the original author's ToC, if it's a manual one (relevant for translated authors who *also* wrote in Hebrew, e.g. Y. L. Perets)
        m.expression.work.authors.each do |au|
          if !au.toc.nil? && au.toc.linked_item_ids.exclude?(m.id)
            @tocs_missing_links[au.id] = { orig: [], xlat: [] } if @tocs_missing_links[au.id].nil?
            @tocs_missing_links[au.id][:orig] << m
          end
        end
      end
      unless @tocs_missing_links[p.id][:orig] == [] && @tocs_missing_links[p.id][:xlat] == []
        @author_keys << p.id
      end
    end
    Rails.cache.write('report_tocs_missing_links', @author_keys.length)
  end

  def translated_from_multiple_languages
    @authors = []

    # Getting list of authors, who wrote works in more than one language
    translatees = Authority.joins(:involved_authorities)
                           .joins(
                             'join works on involved_authorities.item_id = works.id ' \
                             "and involved_authorities.item_type = 'Work'"
                           )
                           .merge(InvolvedAuthority.role_author)
                           .group('authorities.id')
                           .select('authorities.id, authorities.name')
                           .having('min(works.orig_lang) <> max(works.orig_lang)')
                           .sort_by(&:name)

    translatees.each do |t|
      manifestations = Manifestation.joins(expression: { work: :involved_authorities })
                                    .merge(InvolvedAuthority.role_author.where(authority_id: t.id))
                                    .preload(expression: :work)
                                    .sort_by { |m| [m.expression.work.orig_lang, m.sort_title] }
                                    .group_by { |m| m.expression.work.orig_lang }
      @authors << [t, manifestations.keys, manifestations]
    end
    Rails.cache.write('report_translated_from_multiple_languages', @authors.length)
  end

  PUBLIC_DOMAIN_TYPE = Authority.intellectual_properties['public_domain']

  HAS_NON_PUBLIC_DOMAIN_AUTHORITY = <<~SQL.squish
    (
      exists (
        select 1 from
          authorities a
          join involved_authorities ia on a.id = ia.authority_id
        where
          ia.item_id = works.id
          and ia.item_type = 'Work'
          and a.intellectual_property <> #{PUBLIC_DOMAIN_TYPE}
      )
      or exists (
        select 1 from
          authorities a
          join involved_authorities ia on a.id = ia.authority_id
        where
          ia.item_id = expressions.id
          and ia.item_type = 'Expression'
          and a.intellectual_property <> #{PUBLIC_DOMAIN_TYPE}
      )
    )
  SQL

  def incongruous_copyright
    @incong = Manifestation.joins(expression: :work)
                           .with_involved_authorities
                           .select('expressions.id as expression_id, expressions.intellectual_property')
                           .select('manifestations.title, manifestations.id as id')
                           .select(Arel.sql("#{HAS_NON_PUBLIC_DOMAIN_AUTHORITY} as has_non_pd_authority"))
                           .where(
                             <<~SQL.squish
                               (
                                 expressions.intellectual_property <> #{PUBLIC_DOMAIN_TYPE}
                                 and not #{HAS_NON_PUBLIC_DOMAIN_AUTHORITY}
                               ) or (
                                 expressions.intellectual_property = #{PUBLIC_DOMAIN_TYPE}
                                 and #{HAS_NON_PUBLIC_DOMAIN_AUTHORITY}
                               )
                             SQL
                           )
    Rails.cache.write('report_incongruous_copyright', @incong.length)
  end

  def suspicious_intellectual_property
    # Category 1: Wrongly PD (died < 71 years ago)
    wrongly_pd_authorities = Authority.joins(:person)
                                      .where(intellectual_property: :public_domain)
                                      .preload(:person)
                                      .to_a
                                      .select { |au| au.person.died_years_ago > 0 && au.person.died_years_ago < 71 }

    # Category 2: Wrongly NOT PD (died >= 71 years ago)
    wrongly_not_pd_authorities = Authority.joins(:person)
                                          .where.not(intellectual_property: :public_domain)
                                          .where.not(intellectual_property: :unknown)
                                          .preload(:person)
                                          .to_a
                                          .select { |au| au.person.died_years_ago >= 71 }

    @wrongly_pd = Kaminari.paginate_array(wrongly_pd_authorities).page(params[:wrongly_pd_page]).per(50)
    @wrongly_not_pd = Kaminari.paginate_array(wrongly_not_pd_authorities).page(params[:wrongly_not_pd_page]).per(50)
    @total = wrongly_pd_authorities.count + wrongly_not_pd_authorities.count
    @page_title = t(:suspicious_intellectual_property_report)

    Rails.cache.write('report_suspicious_intellectual_property', @total)
  end

  def doubly_contained_works
    uncollected_type = Collection.collection_types[:uncollected]

    # Build relation for qualifying manifestations
    # CRITICAL: Explicit polymorphic filter to avoid wrong matches
    qualifying_manifestations = Manifestation
                                .joins('INNER JOIN collection_items ON collection_items.item_id = manifestations.id
              AND collection_items.item_type = \'Manifestation\'')
                                .joins('INNER JOIN collections ON collections.id = collection_items.collection_id')
                                .group('manifestations.id')
                                .having('COUNT(DISTINCT collection_items.collection_id) > 1')
                                .having('SUM(CASE WHEN collections.collection_type = ? THEN 1 ELSE 0 END) > 0', uncollected_type)

    @total = qualifying_manifestations.count.size

    # Paginate at database level with preloading (avoids loading all IDs into memory)
    @manifestations = qualifying_manifestations
                      .page(params[:page])
                      .per(50)
                      .preload(collection_items: :collection)

    # Preload authorities for uncollected collections (prevent N+1)
    # CRITICAL: Authority doesn't belong_to Collection, it's the reverse!
    # Authority.uncollected_works_collection_id points to Collection
    uncollected_collection_ids = @manifestations
                                 .flat_map(&:collection_items)
                                 .map(&:collection)
                                 .compact
                                 .select(&:uncollected?)
                                 .map(&:id)
                                 .uniq

    @authorities_by_collection = Authority
                                 .where(uncollected_works_collection_id: uncollected_collection_ids)
                                 .index_by(&:uncollected_works_collection_id)

    @page_title = t(:doubly_contained_works_report)
    Rails.cache.write('report_doubly_contained_works', @total)
  end

  def update_authority_intellectual_property
    authority = Authority.find_by(id: params[:id])

    unless authority
      render json: { success: false, message: t(:record_not_found) }, status: :not_found
      return
    end

    new_value = params[:intellectual_property]

    if Authority.intellectual_properties.keys.include?(new_value)
      if authority.update(intellectual_property: new_value)
        render json: { success: true, message: t(:updated_successfully) }
      else
        render json: { success: false, message: authority.errors.full_messages.to_sentence },
               status: :unprocessable_content
      end
    else
      render json: { success: false, message: t(:invalid_value) }, status: :unprocessable_content
    end
  end

  def texts_between_dates
    return unless params[:from].present? && params[:to].present?

    @texts = Manifestation.published.where('created_at > ? and created_at < ?', Date.parse(params[:from]),
                                           Date.parse(params[:to])).order(:created_at)
    @total = @texts.count
  end

  def authority_records_between_dates
    return unless params[:from].present? && params[:to].present?

    @records = Authority.where('created_at > ? and created_at < ?', Date.parse(params[:from]),
                               Date.parse(params[:to])).order(:created_at)
    @total = @records.count
  end

  def first_manifestations_between_dates
    return unless params[:from].present? && params[:to].present?

    from_date = Date.parse(params[:from])
    to_date = Date.parse(params[:to])

    # Single GROUP BY query: find authority_id => first_published_date pairs
    # where the authority's all-time first published manifestation falls in the date range.
    # Avoids loading all manifestations in range into memory.
    authority_first_dates = Manifestation
                            .joins(expression: { work: :involved_authorities })
                            .all_published
                            .group('involved_authorities.authority_id')
                            .having(
                              'MIN(manifestations.created_at) > ? AND MIN(manifestations.created_at) < ?',
                              from_date, to_date
                            )
                            .pluck(Arel.sql('involved_authorities.authority_id, MIN(manifestations.created_at)'))

    authority_ids = authority_first_dates.map(&:first)
    authorities_by_id = Authority.where(id: authority_ids).index_by(&:id)

    # Bounded N+1: number of qualifying authorities is small (new authors in a date range)
    @authorities = authority_first_dates.filter_map do |authority_id, _|
      authority = authorities_by_id[authority_id]
      next unless authority

      manifestation = Manifestation
                      .joins(expression: { work: :involved_authorities })
                      .all_published
                      .where(involved_authorities: { authority_id: authority_id })
                      .select(:id, :title, :created_at)
                      .order('manifestations.created_at')
                      .first
      next unless manifestation

      [authority, manifestation]
    end.sort_by { |_, m| m.created_at }

    @total = @authorities.count
  end

  def suspicious_titles
    @suspicious = Manifestation
                  .where('(title like ?) OR (title like ?)', '%קבוצה %', '%.')
                  .where('title NOT LIKE ?', '%...%')
                  .preload(expression: { work: { involved_authorities: :authority } })
    Rails.cache.write('report_suspicious_titles', @suspicious.length)
  end

  def suspicious_headings
    mm = Manifestation
         .where('length(cached_heading_lines)>3')
         .preload(expression: { work: { involved_authorities: :authority } })
    @suspicious = []
    mm.each do |m|
      suspicious = false
      prev = -10
      m.cached_heading_lines.split('|').each do |l|
        line_no = l.to_i
        if line_no - prev < 5
          lines = m.markdown.split("\n")
          if lines[prev..line_no].join.length < 500 # probably too short for separate chapter/section
            suspicious = true
          end
        end
        prev = line_no
      end
      @suspicious << m if suspicious
    end
    Rails.cache.write('report_suspicious_headings', @suspicious.length)
  end

  # Texts queued by Manifestation.update_suspected_typos_list. The queue holds only a tally
  # per text, so the individual findings are recomputed for the page being displayed - a
  # page's worth of markdown, not the whole corpus - rather than stored.
  def suspected_typos
    queue = ListItem.where(listkey: Manifestation::SUSPECTED_TYPOS_LISTKEY, item_type: 'Manifestation')
    @total = queue.count
    @list_items = queue.order(:item_id).page(params[:page]).per(25)
    by_id = Manifestation.where(id: @list_items.map(&:item_id))
                         .preload(expression: { work: { involved_authorities: :authority } })
                         .index_by(&:id)
    # filter_map, because a queued text may have been destroyed since the queue was built
    @manifestations = @list_items.filter_map { |li| by_id[li.item_id] }
    @findings = @manifestations.index_with { |m| DetectSuspectedTypos.call(m.markdown, m.genre) }
    Rails.cache.write('report_suspected_typos', @total)
  end

  # Records the editor's verdict that a flagged text is fine, and drops it from the queue so
  # the report reflects the decision without waiting for the weekly rebuild.
  def mark_typos_as_okay
    m = Manifestation.find_by(id: params[:id])
    if m.present?
      ListItem.find_or_create_by!(listkey: Manifestation::SUSPECTED_TYPOS_OKAY_LISTKEY, item: m) do |li|
        li.user = current_user
      end
      ListItem.where(listkey: Manifestation::SUSPECTED_TYPOS_LISTKEY, item: m).destroy_all
    end
    head :ok
  end

  def slash_in_titles
    whitelisted_ids = ListItem.where(listkey: 'title_slashes_okay').pluck(:item_id, :item_type)
    whitelisted_collections = whitelisted_ids.select { |_, type| type == 'Collection' }.map(&:first)
    whitelisted_works = whitelisted_ids.select { |_, type| type == 'Work' }.map(&:first)
    whitelisted_expressions = whitelisted_ids.select { |_, type| type == 'Expression' }.map(&:first)
    whitelisted_manifestations = whitelisted_ids.select { |_, type| type == 'Manifestation' }.map(&:first)

    @collections = Collection.where('title like ? OR title like ?', '%/%', '%\\\\%')
                             .where.not(id: whitelisted_collections)
                             .limit(25)
    @works = Work.where('title like ? OR title like ?', '%/%', '%\\\\%')
                 .where.not(id: whitelisted_works)
                 .limit(25)
    @expressions = Expression.where('title like ? OR title like ?', '%/%', '%\\\\%')
                             .where.not(id: whitelisted_expressions)
                             .limit(25)
    @manifestations = Manifestation.where('title like ? OR title like ?', '%/%', '%\\\\%')
                                   .where.not(id: whitelisted_manifestations)
                                   .limit(25)
    @total = @collections.count + @works.count + @expressions.count + @manifestations.count
    Rails.cache.write('report_slash_in_titles', @total)
  end

  def mark_slash_title_as_okay
    item_type = params[:item_type]
    item_id = params[:id]

    item = case item_type
           when 'Collection'
             Collection.find_by(id: item_id)
           when 'Work'
             Work.find_by(id: item_id)
           when 'Expression'
             Expression.find_by(id: item_id)
           when 'Manifestation'
             Manifestation.find_by(id: item_id)
           end

    unless item.nil?
      li = ListItem.new(listkey: 'title_slashes_okay', item: item)
      li.save!
    end
    head :ok
  end

  #######################################
  ## Static pages management
  def static_pages_list
    @vps = StaticPage.page(params[:page])
  end

  def static_page_new
    @vp = StaticPage.new
    respond_to do |format|
      format.html
      format.json { render json: @vp }
    end
  end

  def static_page_create
    @vp = StaticPage.new(sp_params)
    respond_to do |format|
      if @vp.save
        @vp.images.attach(params[:static_page][:images]) if params[:static_page][:images].present?
        format.html { redirect_to url_for(action: :static_page_show, id: @vp.id), notice: t(:updated_successfully) }
        format.json { render json: @vp, status: :created, location: @vp }
      else
        format.html { render action: 'static_page_new' }
        format.json { render json: @vp.errors, status: :unprocessable_content }
      end
    end
  end

  def static_page_show
    @vp = StaticPage.find(params[:id])
    if @vp.nil?
      flash[:error] = I18n.t(:no_such_item)
      redirect_to url_for(action: :index)
    end
    @markdown = @vp.prepare_markdown
  end

  def static_page_edit
    @vp = StaticPage.find(params[:id])
  end

  def static_page_update
    @vp = StaticPage.find(params[:id])
    if @vp.nil?
      flash[:error] = I18n.t(:no_such_item)
      redirect_to url_for(action: :index)
    elsif @vp.update(sp_params)
      if params[:static_page][:images].present?
        @vp.images.attach(params[:static_page][:images])
        @vp.clear_redirect_urls_cache
      end
      flash[:notice] = I18n.t(:updated_successfully)
      redirect_to action: :static_page_show, id: @vp.id
    else
      format.html { render action: 'static_page_edit' }
      format.json { render json: @vp.errors, status: :unprocessable_content }
    end
  end

  #######################################
  ## Volunteer profiles management
  def volunteer_profiles_list
    @vps = VolunteerProfile.page(params[:page])
  end

  def volunteer_profile_new
    @vp = VolunteerProfile.new
    respond_to do |format|
      format.html
      format.json { render json: @vp }
    end
  end

  def volunteer_profile_create
    @vp = VolunteerProfile.new(vp_params)
    respond_to do |format|
      if @vp.save
        format.html do
          redirect_to url_for(action: :volunteer_profile_show, id: @vp.id), notice: t(:updated_successfully)
        end
        format.json { render json: @vp, status: :created, location: @vp }
      else
        format.html { render action: 'volunteer_profile_new' }
        format.json { render json: @vp.errors, status: :unprocessable_content }
      end
    end
  end

  def volunteer_profile_show
    @vp = VolunteerProfile.find(params[:id])
    return unless @vp.nil?

    flash[:error] = I18n.t(:no_such_item)
    redirect_to url_for(action: :index)
  end

  def volunteer_profile_edit
    @vp = VolunteerProfile.find(params[:id])
  end

  def volunteer_profile_update
    @vp = VolunteerProfile.find(params[:id])
    if @vp.nil?
      flash[:error] = I18n.t(:no_such_item)
      redirect_to url_for(action: :index)
    elsif @vp.update(vp_params)
      flash[:notice] = I18n.t(:updated_successfully)
      redirect_to action: :volunteer_profile_show, id: @vp.id
    else
      format.html { render action: 'volunteer_profile_edit' }
      format.json { render json: @vp.errors, status: :unprocessable_content }
    end
  end

  def volunteer_profile_add_feature
    return if params[:fromdate].nil? || params[:todate].nil?

    vp = VolunteerProfile.find(params[:vpid])
    unless vp.nil?
      vpf = VolunteerProfileFeature.new(fromdate: Date.new(params[:fromdate][:year].to_i, params[:fromdate][:month].to_i, params[:fromdate][:day].to_i),
                                        todate: Date.new(params[:todate][:year].to_i,
                                                         params[:todate][:month].to_i, params[:todate][:day].to_i))
      vpf.volunteer_profile = vp
      vpf.save!

      flash[:notice] = I18n.t(:created_successfully)
      redirect_to url_for(action: :volunteer_profile_show, id: params[:vpid].to_i)
    else
      flash[:error] = I18n.t(:no_such_item)
      redirect_to url_for(action: :index)
    end
  end

  def volunteer_profile_delete_feature
    vpf = VolunteerProfileFeature.find(params[:id])
    unless vpf.nil?
      vpid = vpf.volunteer_profile_id
      vpf.destroy!
      flash[:notice] = I18n.t(:deleted_successfully)
      redirect_to url_for(action: :volunteer_profile_show, id: vpid)
    else
      flash[:error] = I18n.t(:no_such_item)
      redirect_to url_for(action: :index)
    end
  end

  def volunteer_profile_destroy
    @vp = VolunteerProfile.find(params[:id])
    @vp&.destroy
    flash[:notice] = I18n.t(:deleted_successfully)
    redirect_to action: :volunteer_profile_list
  end

  ## sitenotices
  def sitenotice_list
    @sns = Sitenotice.page(params[:page])
  end

  def sitenotice_new
    @sn = Sitenotice.new
    respond_to do |format|
      format.html
      format.json { render json: @sn }
    end
  end

  def sitenotice_create
    @sn = Sitenotice.new(body: sn_params[:body], status: (sn_params[:status] == '1' ? :enabled : :disabled))
    @sn.fromdate = Date.new(params[:fromdate][:year].to_i, params[:fromdate][:month].to_i, params[:fromdate][:day].to_i)
    @sn.todate = Date.new(params[:todate][:year].to_i, params[:todate][:month].to_i, params[:todate][:day].to_i)
    respond_to do |format|
      if @sn.save
        Sitenotice.clear_cache
        format.html { redirect_to url_for(action: :sitenotice_show, id: @sn.id), notice: t(:updated_successfully) }
        format.json { render json: @sn, status: :created, location: @sn }
      else
        format.html { render action: 'sitenotice_new' }
        format.json { render json: @sn.errors, status: :unprocessable_content }
      end
    end
  end

  def sitenotice_show
    @sn = Sitenotice.find(params[:id])
    return unless @sn.nil?

    flash[:error] = I18n.t(:no_such_item)
    redirect_to url_for(action: :index)
  end

  def sitenotice_edit
    @sn = Sitenotice.find(params[:id])
  end

  def sitenotice_update
    @sn = Sitenotice.find(params[:id])
    @sn.body = sn_params[:body]
    @sn.status = (sn_params[:status] == '1' ? :enabled : :disabled)
    @sn.fromdate = Date.new(params[:fromdate][:year].to_i, params[:fromdate][:month].to_i, params[:fromdate][:day].to_i)
    @sn.todate = Date.new(params[:todate][:year].to_i, params[:todate][:month].to_i, params[:todate][:day].to_i)
    respond_to do |format|
      if @sn.save
        Sitenotice.clear_cache
        format.html { redirect_to url_for(action: :sitenotice_show, id: @sn.id), notice: t(:updated_successfully) }
        format.json { render json: @sn, status: :ok, location: @sn }
      else
        format.html { render action: 'sitenotice_edit' }
        format.json { render json: @sn.errors, status: :unprocessable_content }
      end
    end
  end

  def sitenotice_destroy
    @sn = Sitenotice.find(params[:id])
    unless @sn.nil?
      @sn.destroy
      Sitenotice.clear_cache
    end
    flash[:notice] = I18n.t(:deleted_successfully)
    redirect_to action: :sitenotice_list
  end

  ########################################################
  # user content moderation
  # whitelisted sort keys => Arel columns for the tag moderation lists
  TAG_MODERATION_TAG_SORTS = { 'name' => Tag.arel_table[:name], 'count' => Tag.arel_table[:taggings_count],
                               'waiting' => Tag.arel_table[:created_at] }.freeze
  # NB: in the taggings query the joined tags table is aliased as `tag` (see the `where(tag: ...)` filters)
  TAG_MODERATION_TAGGING_SORTS = { 'tag' => Arel::Table.new(:tag)[:name],
                                   'waiting' => Tagging.arel_table[:created_at] }.freeze

  def tag_moderation
    require_editor('moderate_tags')
    @header_partial = 'tagmod_top'
    status_to_query = if current_user.admin?
                        %i(pending escalated)
                      else
                        :pending
                      end
    tags_order = tag_moderation_order(TAG_MODERATION_TAG_SORTS, :tags_sort, :tags_dir)
    taggings_order = tag_moderation_order(TAG_MODERATION_TAGGING_SORTS, :taggings_sort, :taggings_dir)
    @pending_tags = Tag.includes(:taggings).where(status: status_to_query)
                       .where('COALESCE(taggings_count, 0) > 0').distinct.order(tags_order)
    if params[:tag_id].present?
      @tag_id = params[:tag_id].to_i
      @tag = Tag.find(@tag_id)
      @pending_taggings = Tagging.joins(:tag).where(status: status_to_query, tag_id: @tag_id)
                                 .where(tag: { status: :approved }).order(taggings_order)
    else
      @pending_taggings = Tagging.joins(:tag).where(status: status_to_query)
                                 .where(tag: { status: :approved }).order(taggings_order)
    end
    @page_title = t(:moderate_tags)
    @similar_tags = ListItem.where(listkey: 'tag_similarity').pluck(:item_id, :extra).to_h
    calculate_editor_tagging_stats
    @dashboards = true
  end

  def tag_review
    require_editor('moderate_tags')
    @header_partial = 'tagmod_top'
    @tag = Tag.find(params[:id])
    if @tag.nil?
      flash[:error] = I18n.t(:no_such_item)
      redirect_to url_for(action: :tag_moderation)
    else
      stags = ListItem.where(listkey: 'tag_similarity', item: @tag).pluck(:extra).map do |x|
                x.split(':')
              end.sort_by { |score, _tag| score }.reverse
      @similar_tags = Tag.where(id: stags.pluck(1))
      calculate_editor_tagging_stats
      @next_tag_id = Tag.where(status: :pending).where('COALESCE(taggings_count, 0) > 0').where('created_at > ?',
                                                                                                @tag.created_at).order(:created_at).limit(1).pick(:id)
      @prev_tag_id = Tag.where(status: :pending).where('COALESCE(taggings_count, 0) > 0').where(created_at: ...@tag.created_at).order(created_at: :desc).limit(1).pick(:id)
    end
  end

  def tagging_review
    require_editor('moderate_tags')
    @header_partial = 'tagmod_top'
    @tagging = Tagging.find(params[:id])
    if @tagging.nil?
      flash[:error] = I18n.t(:no_such_item)
      redirect_to url_for(action: :tag_moderation)
    else
      if @tagging.suggester.present?
        @suggester_taggings_count = @tagging.suggester.taggings.count
        @suggester_acceptance_rate = @tagging.suggester.taggings.where(status: :approved).count.to_f / @suggester_taggings_count
      else
        @suggester_taggings_count = 0
        @suggester_acceptance_rate = nil
      end
      calculate_editor_tagging_stats
      @next_tagging_id = Tagging.joins(:tag).where(status: :pending, tag: { status: :approved }).where(
        'taggings.created_at > ?', @tagging.created_at
      ).order('taggings.created_at').limit(1).pick(:id)
      @prev_tagging_id = Tagging.joins(:tag).where(status: :pending,
                                                   tag: { status: :approved }).where(taggings: { created_at: ...@tagging.created_at }).order('taggings.created_at desc').limit(1).pick(:id)
      if @tagging.taggable_type == 'Authority'
        @author = @tagging.taggable
        unless @author.toc.nil?
          prep_toc
        else
          generate_toc
        end
      elsif @tagging.taggable_type == 'Manifestation'
        @m = @tagging.taggable
        @html = MultiMarkdown.new(@m.markdown).to_html.force_encoding('UTF-8').gsub(%r{<figcaption>.*?</figcaption>}, '') # remove MMD's automatic figcaptions
      end
    end
  end

  def merge_tag
    require_editor('moderate_tags')
    if session[:tagging_lock]
      t = Tag.find(params[:id])
      if t.present?
        @tag = t
        if params[:with_tag].present?
          @with_tag = Tag.find(params[:with_tag].to_i)
        end
        render layout: false
      else
        head :not_found
      end
    else
      head :forbidden
    end
  end

  def do_merge_tag
    require_editor('moderate_tags')
    if session[:tagging_lock]
      t = Tag.find(params[:id])
      if t.present?
        if params[:with_tag].present?
          with_tag = Tag.find(params[:with_tag].to_i)
          if with_tag.present?
            t.merge_into(with_tag)
            Notifications.send_or_queue(:tag_merged, t.creator.email, t.name, t.creator, with_tag.name) if t.creator.present? && !t.creator.blocked? # don't send email if user is blocked or deleted
            flash[:notice] = t(:tag_merged)
          end
        elsif params[:tag].present?
          t.update(name: params[:tag], status: :approved)
          tn = t.tag_names.first
          tn.update(name: params[:tag]) # also change the TagName that was created for the proposed tag
          # Notifications.tag_renamed_and_approved(t.name, t.creator, params[:tag]).deliver if t.creator.present? && !t.creator.blocked? # don't send email if user is blocked or deleted
          Notifications.send_or_queue(:tag_rejected, t.creator.email, t, params[:reason], params[:orig_tag_name]) if t.creator.present? && !t.creator.blocked? # don't send email if user is blocked or deleted
          flash[:notice] = t(:tag_approved_with_different_name)
        else
          flash[:error] = t(:no_such_item)
        end
      else
        flash[:error] = t(:no_such_item)
      end
    else
      flash[:error] = t(:tagging_system_locked)
    end
    redirect_to url_for(action: :tag_moderation)
  end

  def edit_tag
    require_editor('moderate_tags')
    @tag = Tag.find(params[:id]) # Raises ActiveRecord::RecordNotFound if not found
    @tag_names = @tag.tag_names.order(:name)
  end

  def update_tag
    require_editor('moderate_tags')
    if params[:id].blank?
      flash[:error] = t(:no_such_item)
      redirect_to tag_moderation_path
      return
    end

    @tag = Tag.find_by(id: params[:id])
    unless @tag
      flash[:error] = t(:no_such_item)
      redirect_to tag_moderation_path
      return
    end

    update_successful = true
    primary_tag_name = nil

    # Update tag name if changed
    if params[:tag_name].present? && params[:tag_name] != @tag.name
      update_successful &&= @tag.update(name: params[:tag_name])
      # Update the primary TagName as well (the preferred name)
      # Use .order(:id) to ensure we get the first-created TagName
      primary_tag_name = @tag.tag_names.order(:id).first
      if primary_tag_name
        update_successful &&= primary_tag_name.update(name: params[:tag_name])
      end
    end

    # Update status if changed
    if params[:status].present? && params[:status] != @tag.status
      update_successful &&= @tag.update(status: params[:status])
    end

    if update_successful
      flash[:notice] = t(:tag_updated)
      redirect_to edit_tag_path(@tag)
    else
      # Collect validation errors from Tag and primary TagName (if present)
      error_messages = @tag.errors.full_messages
      if primary_tag_name&.errors&.any?
        error_messages.concat(primary_tag_name.errors.full_messages)
      end
      flash.now[:error] = error_messages.uniq.to_sentence
      @tag_names = @tag.tag_names.order(:name)
      render :edit_tag
    end
  end

  def add_tag_name
    require_editor('moderate_tags')
    if params[:id].blank?
      flash[:error] = t(:no_such_item)
      redirect_to tag_moderation_path
      return
    end

    @tag = Tag.find_by(id: params[:id])
    unless @tag
      flash[:error] = t(:no_such_item)
      redirect_to tag_moderation_path
      return
    end

    if params[:tag_name].present?
      # Check if tag name already exists
      existing_tag_name = TagName.find_by(name: params[:tag_name])
      if existing_tag_name
        flash[:error] = t(:tag_name_already_exists)
      else
        tag_name = @tag.tag_names.build(name: params[:tag_name])
        if tag_name.save
          flash[:notice] = t(:tag_name_added)
        else
          flash[:error] = tag_name.errors.full_messages.to_sentence
        end
      end
    else
      flash[:error] = t(:tag_name_cannot_be_blank)
    end
    redirect_to edit_tag_path(@tag)
  end

  def remove_tag_name
    require_editor('moderate_tags')
    tag_name = TagName.find(params[:id]) # Raises ActiveRecord::RecordNotFound if not found
    # Don't allow removing the last TagName
    tag = tag_name.tag
    if tag.tag_names.count <= 1
      flash[:error] = t(:cannot_remove_last_tag_name)
    else
      tag_name.destroy
      flash[:notice] = t(:tag_name_removed)
    end
    redirect_to edit_tag_path(tag)
  end

  def merge_tagging
    require_editor('moderate_tags')
    if session[:tagging_lock]
      t = Tagging.find(params[:id])
      if t.present?
        @tagging = t
        render layout: false
      else
        head :not_found
      end
    else
      head :forbidden
    end
  end

  def do_merge_tagging
    require_editor('moderate_tags')
    if session[:tagging_lock]
      t = Tagging.find(params[:id])
      if t.present?
        orig_name = t.tag.name
        with_tag = Tag.find(params[:with_tag].to_i)
        if with_tag.present?
          t.update(tag_id: with_tag.id, status: :approved)
          Notifications.send_or_queue(:tag_merged, t.suggester.email, t, orig_name, t.suggester) if t.suggester.present? && !t.suggester.blocked? # don't send email if user is blocked or deleted
          flash[:notice] = t(:tagging_merged)
        else
          flash[:error] = t(:no_such_item)
        end
      else
        flash[:error] = t(:no_such_item)
      end
    else
      flash[:error] = t(:tagging_system_locked)
    end
    redirect_to url_for(action: :tag_moderation)
  end

  # approve tag and proceed to review taggings
  def approve_tag
    require_editor('moderate_tags')
    if session[:tagging_lock]
      t = Tag.find(params[:id])
      if t.present?
        t.approve!(current_user)
        # Invalidate whatsnew page cache when a tag is approved
        invalidate_whatsnew_cache
        Notifications.send_or_queue(:tag_approved, t.creator.email, t) if t.creator.present? && !t.creator.blocked? # don't send email if user is blocked or deleted
        flash[:notice] = t(:tag_approved)
        redirect_to url_for(action: :tag_moderation, tag_id: t.id)
      else
        head :not_found
      end
    else
      head :forbidden
    end
  end

  # to be called from tag review page (non-AJAX)
  def approve_tag_and_next
    require_editor('moderate_tags')
    if session[:tagging_lock]
      t = Tag.find(params[:id])
      if t.present?
        t.approve!(current_user)
        # Invalidate whatsnew page cache when a tag is approved
        invalidate_whatsnew_cache
        Notifications.send_or_queue(:tag_approved, t.creator.email, t) if t.creator.present? && !t.creator.blocked? # don't send email if user is blocked or deleted
        next_items = Tag.where(status: :pending).where('COALESCE(taggings_count, 0) > 0').where('created_at > ?',
                                                                                                t.created_at).order(:created_at).limit(1)
        if next_items.first.present?
          redirect_to url_for(action: :tag_review, id: next_items.first.id)
        else
          flash[:notice] = t(:no_more_to_review)
          redirect_to url_for(action: :tag_moderation)
        end
      else
        head :not_found
      end
    else
      head :forbidden
    end
  end

  def reject_tag_and_next
    require_editor('moderate_tags')
    if session[:tagging_lock]
      t = Tag.find(params[:id])
      if t.present?
        t.reject!(current_user)
        # if params[:reason].present?
        Notifications.send_or_queue(:tag_rejected, t.creator.email, t, params[:reason]) if t.creator.present? && !t.creator.blocked? # don't send email if user is already blocked or deleted
        # end
        next_items = Tag.where(status: :pending).where('COALESCE(taggings_count, 0) > 0').where('created_at > ?',
                                                                                                t.created_at).order(:created_at).limit(1)
        if next_items.first.present?
          flash[:notice] = t(:tag_rejected)
          redirect_to url_for(action: :tag_review, id: next_items.first.id)
        else
          flash[:notice] = t(:no_more_to_review)
          redirect_to url_for(action: :tag_moderation)
        end
      else
        head :not_found
      end
    else
      head :forbidden
    end
  end

  def reject_tag
    require_editor('moderate_tags')
    if session[:tagging_lock]
      t = Tag.find(params[:id])
      if t.present?
        t.reject!(current_user)
        # if params[:reason].present?
        Notifications.send_or_queue(:tag_rejected, t.creator.email, t, params[:reason]) if t.creator.present? && !t.creator.blocked? # don't send email if user is already blocked or deleted
        # end
        return render json: { tag_id: t.id, tag_name: t.name }
      else
        head :not_found
      end
    else
      head :forbidden
    end
  end

  def escalate_tag
    require_editor('moderate_tags')
    if session[:tagging_lock]
      @tag = Tag.find(params[:id])
      if @tag.present?
        @tag.escalate!(current_user)
        respond_to do |format|
          format.html do
            next_items = Tag.where(status: :pending).where('COALESCE(taggings_count, 0) > 0').where('created_at > ?',
                                                                                                    @tag.created_at).order(:created_at).limit(1)
            if next_items.first.present?
              flash[:notice] = t(:tag_escalated)
              redirect_to url_for(action: :tag_review, id: next_items.first.id)
            else
              flash[:notice] = t(:no_more_to_review)
              redirect_to url_for(action: :tag_moderation)
            end
          end
          format.js
        end
      else
        head :not_found
      end
    else
      head :forbidden
    end
  end

  def escalate_tagging
    require_editor('moderate_tags')
    if session[:tagging_lock]
      @tagging = Tagging.find(params[:id])
      if @tagging.present?
        @tagging.escalate!(current_user)
        respond_to do |format|
          format.html { redirect_to_next_tagging(@tagging, I18n.t(:tagging_escalated)) }
          format.js
          format.json { head :ok }
        end
      else
        head :not_found
      end
    else
      head :forbidden
    end
  end

  def approve_tagging
    require_editor('moderate_tags')
    if session[:tagging_lock]
      t = Tagging.find(params[:id])
      if t.present?
        t.approve!(current_user)
        Notifications.send_or_queue(:tagging_approved, t.suggester.email, t) if t.suggester.present? && !t.suggester.blocked? # don't send email if user is blocked or deleted
        respond_to do |format|
          format.html { redirect_to_next_tagging(t, I18n.t(:tagging_approved)) }
          format.json { head :ok }
        end
      else
        head :not_found
      end
    else
      head :forbidden
    end
  end

  def reject_tagging
    require_editor('moderate_tags')
    if session[:tagging_lock]
      t = Tagging.find(params[:id])
      if t.present?
        t.reject!(current_user)
        Notifications.send_or_queue(:tagging_rejected, t.suggester.email, t, params[:explanation]) if t.suggester.present? && !t.suggester.blocked? # don't send email if user is blocked or deleted
        respond_to do |format|
          format.html { redirect_to_next_tagging(t, I18n.t(:tagging_rejected)) }
          format.json { head :ok }
        end
      else
        head :not_found
      end
    else
      head :forbidden
    end
  end

  def undo_reject_tag
    require_editor('moderate_tags')
    if session[:tagging_lock]
      t = Tag.find(params[:id])
      if t.present?
        t.unreject!
        render json: { tag_id: t.id, tag_name: t.name }
      else
        head :not_found
      end
    else
      head :forbidden
    end
  end

  def undo_approve_tagging
    require_editor('moderate_tags')
    if session[:tagging_lock]
      t = Tagging.find(params[:id])
      if t.present?
        t.update(status: :pending, approved_by: nil)
        render json: { tagging_id: t.id }
      else
        head :not_found
      end
    else
      head :forbidden
    end
  end

  def undo_reject_tagging
    require_editor('moderate_tags')
    if session[:tagging_lock]
      t = Tagging.find(params[:id])
      if t.present?
        t.update(status: :pending, approved_by: nil)
        render json: { tagging_id: t.id }
      else
        head :not_found
      end
    else
      head :forbidden
    end
  end

  def warn_user
    require_editor('moderate_tags') # TODO: update to a more generic editor bit
    u = User.find(params[:id])
    if u.present?
      u.warn!(params[:reason])
      flash[:notice] = t(:user_warned)
      url = params[:return_url] || url_for(action: :tag_moderation)
      redirect_to url
    else
      head :not_found
    end
  end

  def block_user
    require_editor('moderate_tags') # TODO: update to a more generic editor bit
    u = User.find(params[:id])
    if u.present?
      u.block!('tags', current_user, params[:reason])

      flash[:notice] = t(:user_blocked)
      url = params[:return_url] || url_for(action: :tag_moderation)
      redirect_to url
    else
      head :not_found
    end
  end

  def confirm_with_comment
    render partial: 'shared/confirm_with_comment',
           locals: { p1: params['p1'], with_comment: params['with_comment'], title: params['title'],
                     element_id: params['element_id'] }
  end

  def manifestation_batch_tools
    return if params[:ids].blank?

    ids = parse_manifestation_ids(params[:ids])
    @manifestations = Manifestation.where(id: ids)
  end

  def destroy_manifestation
    m = Manifestation.find(params[:id])
    m.destroy
    respond_to do |format|
      format.html do
        redirect_to manifestation_batch_tools_admin_index_path(ids: params[:ids]), notice: t(:deleted_successfully)
      end
      format.json { render json: { success: true, message: t(:deleted_successfully), id: params[:id] } }
    end
  end

  def unpublish_manifestation
    m = Manifestation.find(params[:id])
    m.update(status: 'unpublished')
    respond_to do |format|
      format.html do
        redirect_to manifestation_batch_tools_admin_index_path(ids: params[:ids]), notice: t(:updated_successfully)
      end
      format.json { render json: { success: true, message: t(:updated_successfully), id: params[:id] } }
    end
  end

  def recent_manifestation_changes
    require_editor('edit_catalog')
    @page_title = t(:recent_manifestation_changes)

    # Get all versions for Manifestation items, ordered by created_at descending
    # Suppress changes made on the same day as the Manifestation was created (noise)
    @versions = PaperTrail::Version
                .joins('INNER JOIN manifestations ON manifestations.id = versions.item_id')
                .where(item_type: 'Manifestation')
                .where(
                  'versions.created_at < DATE(manifestations.created_at) ' \
                  'OR versions.created_at >= DATE(manifestations.created_at) + INTERVAL 1 DAY'
                )
                .order(created_at: :desc)

    # Filter by editor if requested
    if params[:editor].present?
      @versions = @versions.where(whodunnit: params[:editor])
      @filtered_editor = params[:editor]
    end

    # Apply pagination
    @versions = @versions.page(params[:page]).per(50)

    # Pre-load manifestations
    manifestation_ids = @versions.map(&:item_id).compact.uniq
    @manifestations = manifestation_ids.any? ? Manifestation.where(id: manifestation_ids).index_by(&:id) : {}

    # Pre-calculate which versions have markdown changes
    @markdown_changes = {}
    @versions.each do |version|
      @markdown_changes[version.id] = markdown_changed_in_version?(version)
    end

    # Lookup user names
    whodunnit_ids = @versions.map(&:whodunnit).compact.uniq
    @users = whodunnit_ids.any? ? User.where(id: whodunnit_ids).index_by(&:id) : {}
  end

  # Reports how many downloads were served per file format, broken down by the type of the downloaded object,
  # so we can tell which formats are actually being used.
  def downloads_by_format
    @from = parse_report_date(params[:from], 1.year.ago.to_date)
    @to = parse_report_date(params[:to], Date.current)

    @counts = Ahoy::Event.download_counts_by_format(@from.beginning_of_day, @to.end_of_day)
    @item_types = @counts.keys.map(&:last).compact.uniq.sort
    @formats = @counts.keys.map(&:first).uniq.sort_by(&:to_s)
    @format_totals = @formats.index_with do |format|
      @item_types.sum { |item_type| @counts.fetch([format, item_type], 0) }
    end
    @grand_total = @format_totals.values.sum
  end

  private

  def tag_moderation_order(allowed, sort_param, dir_param)
    column = allowed[params[sort_param]]
    return allowed['waiting'].asc if column.nil? # unknown key: always the default, oldest first

    params[dir_param] == 'desc' ? column.desc : column.asc
  end

  # Prefixed with a UTF-8 BOM so that Excel displays the Hebrew names correctly
  def missing_images_csv
    "\uFEFF" + CSV.generate do |csv|
      csv << [t(:name), t(:url)]
      @authors.each { |au| csv << [au.name, authority_url(au)] }
    end
  end

  # The [people, title prefix] pair that #similar_titles groups on, as SQL.  MySQL's LEFT() counts
  # characters, like String#[].  The RTRIMs matter: manifestations is utf8mb4_bin, a PAD SPACE
  # collation, so the database already ignores trailing spaces when grouping -- trimming makes the
  # values it hands back canonical, so #similar_title_key can reproduce them in Ruby.
  def similar_title_group_sql
    [Arel.sql('RTRIM(cached_people)'), Arel.sql("RTRIM(LEFT(title, #{SIMILAR_TITLE_PREFIX_LENGTH}))")]
  end

  # The same pair, computed in Ruby.  Must agree with #similar_title_group_sql, or a group's works
  # would end up split across two keys below.
  def similar_title_key(manifestation)
    [rtrim_spaces(manifestation.cached_people), rtrim_spaces(manifestation.title[0, SIMILAR_TITLE_PREFIX_LENGTH])]
  end

  def rtrim_spaces(str)
    str&.sub(/ +\z/, '')
  end

  # Loads the manifestations belonging to the given [people, title prefix] groups, regrouped under
  # the same keys.  The people are compared with MySQL's NULL-safe `<=>`, since works with no
  # involved authorities share a NULL that GROUP BY treats as a group of its own.
  def works_in_similar_title_groups(group_keys, whitelisted_ids)
    return {} if group_keys.empty?

    people_sql, prefix_sql = similar_title_group_sql
    condition = group_keys.map { "(#{people_sql} <=> ? AND #{prefix_sql} = ?)" }.join(' OR ')
    Manifestation.select(:id, :title, :cached_people, :created_at)
                 .where.not(id: whitelisted_ids)
                 .where(condition, *group_keys.flatten(1))
                 .to_a
                 .group_by { |m| similar_title_key(m) }
                 .transform_values { |works| works.sort_by(&:title) }
  end

  # Maps manifestation id => containment chains of the collections containing it, innermost first:
  # ['B', 'A'] for a work in collection B which is itself inside collection A.  The system-managed
  # 'uncollected' collections are skipped: belonging only to one of those means the work is in no
  # real collection, which the report renders as such.  The chains are sorted, so that a work in
  # several collections -- or a collection reachable by several paths -- reads the same on every run
  # rather than in whatever order the rows came back in.
  def containment_chains_by_manifestation_id(manifestation_ids)
    direct = CollectionItem.joins(:collection)
                           .where(item_type: 'Manifestation', item_id: manifestation_ids)
                           .where.not(collections: { collection_type: Collection.collection_types[:uncollected] })
                           .pluck(:item_id, :collection_id)
    parents = collection_parents_map(direct.map(&:last).uniq)
    titles = Collection.where(id: parents.keys).pluck(:id, :title).to_h
    direct.each_with_object({}) do |(manifestation_id, collection_id), chains|
      (chains[manifestation_id] ||= []).concat(containment_chains(collection_id, parents, titles))
    end.transform_values { |chains| chains.uniq.sort }
  end

  # Bulk-loads the collection => parent collection ids edges for the given collections and everything
  # above them, one query per level of the tree rather than one per node.
  def collection_parents_map(collection_ids)
    parents = {}
    frontier = collection_ids
    until frontier.empty?
      frontier.each { |id| parents[id] = [] }
      edges = CollectionItem.where(item_type: 'Collection', item_id: frontier).pluck(:item_id, :collection_id)
      edges.each { |child_id, parent_id| parents[child_id] << parent_id }
      frontier = edges.map(&:last).uniq - parents.keys
    end
    parents.transform_values(&:uniq)
  end

  # Every root-ward title path from the given collection, innermost first.  A collection included in
  # several parents yields one chain per path; `seen` guards against a cycle looping forever.
  def containment_chains(collection_id, parents, titles, seen = [])
    return [] if seen.include?(collection_id)

    title = titles[collection_id].presence || "##{collection_id}"
    ancestors = parents[collection_id].to_a.flat_map do |parent_id|
      containment_chains(parent_id, parents, titles, seen + [collection_id])
    end
    return [[title]] if ancestors.empty?

    ancestors.map { |chain| [title] + chain }
  end

  # Both report dates are optional, and a malformed one should fall back to the default rather than blow up
  def parse_report_date(value, default)
    value.present? ? Date.parse(value) : default
  rescue Date::Error
    default
  end

  def parse_manifestation_ids(input)
    ids = []
    # Split by whitespace
    input.split(/\s+/).each do |token|
      # Check if token contains a range separator (- or –)
      if token =~ /^(\d+)[-–](\d+)$/
        start_id = ::Regexp.last_match(1).to_i
        end_id = ::Regexp.last_match(2).to_i
        # Ensure start_id <= end_id; swap if necessary
        if start_id > end_id
          start_id, end_id = end_id, start_id
        end
        ids.concat((start_id..end_id).to_a)
      elsif token =~ /^\d+$/
        # Single ID
        ids << token.to_i
      end
    end
    ids.uniq
  end

  def vp_params
    params[:volunteer_profile].permit(:name, :bio, :about, :profile_image)
  end

  def sp_params
    params[:static_page].permit(:tag, :title, :body, :status, :mode, :ltr)
  end

  def sn_params
    params[:sitenotice].permit(:body, :status)
  end

  def obtain_tagging_lock
    if File.exist?(TAGGING_LOCK)
      mtime = File.mtime(TAGGING_LOCK)
      if mtime.to_i < TAGGING_LOCK_TIMEOUT.minutes.ago.to_i
        File.write(TAGGING_LOCK, current_user.id.to_s)
        session[:tagging_lock] = true
      else
        lock_owner = File.read(TAGGING_LOCK).to_i
        if lock_owner == current_user.id
          FileUtils.touch(TAGGING_LOCK) # refresh the lock
          session[:tagging_lock] = true
        else
          lock_owner_user = User.find_by(id: lock_owner)
          @tagging_lock_owner = lock_owner_user&.name || I18n.t('admin.tags.unknown_creator')
          @tagging_lock_refreshed = ((Time.current - mtime) / 60).floor
          session[:tagging_lock] = false
        end
      end
    else
      File.write(TAGGING_LOCK, current_user.id.to_s)
      session[:tagging_lock] = true
    end
    return true
  end

  def calculate_editor_tagging_stats
    @tags_done = Tag.where(approver_id: current_user.id).where.not(status: :pending).count
    @next_tags_milestone = PROGRESS_SERIES.find { |element| element > @tags_done }
    @tags_progress = @tags_done * 100 / @next_tags_milestone
    @taggings_done = Tagging.where(approved_by: current_user.id).where.not(status: :pending).count
    @next_taggings_milestone = PROGRESS_SERIES.find { |element| element > @taggings_done }
    @taggings_progress = @taggings_done * 100 / @next_taggings_milestone
  end

  def redirect_to_next_tagging(t, msg)
    @next_tagging_id = Tagging.where(status: :pending).where('created_at > ?',
                                                             t.created_at).order(:created_at).limit(1).pick(:id)
    redirect_to(
      @next_tagging_id.present? ? url_for(tagging_review_path(@next_tagging_id)) : url_for(action: :tag_moderation), notice: msg
    )
  end

  def prepare_similar_tags
    ListItem.where(listkey: 'tag_similarity').pluck(:item_id, :extra).to_h
  end

  def invalidate_whatsnew_cache
    # Delete cache for all sort orders and locales
    %w(alpha recent).each do |sort_order|
      I18n.available_locales.each do |locale|
        Rails.cache.delete(%w(whatsnew_data) + [sort_order, locale.to_s])
      end
    end
  end
end

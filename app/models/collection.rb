# frozen_string_literal: true

# Heterogeneous collection
class Collection < ApplicationRecord
  include SortedTitle
  include TrackingEvents

  SYSTEM_TYPES = %w(uncollected).freeze

  # Condition matching every collection that contains, at any depth, an item of the type bound to the first `?`
  # ('Manifestation' or 'Collection') whose id is among those bound to the second `?` (an array of ids, or a
  # relation selecting them, which Rails inlines as a subquery). Starts from the collections holding those items
  # directly and walks up through their containing collections. UNION (rather than UNION ALL) drops already-seen
  # ids, so a shared sub-collection or a cycle can't make the recursion run away. A constant with bound values
  # rather than an interpolated string, so nothing outside it can be spliced into the SQL.
  CONTAINING_ITEMS_CONDITION = <<~SQL.squish.freeze
    collections.id IN (
      WITH RECURSIVE containing_collections (id) AS (
        SELECT ci.collection_id FROM collection_items ci
          WHERE ci.item_type = ? AND ci.item_id IN (?)
        UNION
        SELECT ci.collection_id FROM collection_items ci
          JOIN containing_collections cc ON ci.item_type = 'Collection' AND ci.item_id = cc.id
      )
      SELECT id FROM containing_collections
    )
  SQL

  include RecordWithInvolvedAuthorities

  update_index('collections') { self }

  before_save :norm_dates
  before_save :prevent_uncollected_type_change
  before_save :update_alternate_titles, if: :title_changed?
  before_save :clear_cached_credits, if: :credits_changed?

  # A collection contained in other collections is not simply deleted out from under them: its items are first
  # promoted into each containing collection, in their original order, starting at the position the deleted
  # collection occupied there. `prepend: true` is essential -- this has to run before the `dependent: :destroy`
  # on :collection_items (registered when that association is declared, below) destroys those items.
  before_destroy :promote_items_to_parent_collections, prepend: true

  validates :collection_type, presence: true

  belongs_to :publication, optional: true
  belongs_to :toc, optional: true
  has_many :collection_items, -> { order(:seqno) }, inverse_of: :collection, dependent: :destroy
  has_many :parent_collection_items, class_name: 'CollectionItem', as: :item, inverse_of: :item, dependent: :destroy

  has_many :inclusions, class_name: 'CollectionItem', as: :item, dependent: :destroy # inclusions of this collection in other collections
  has_many :aboutnesses, as: :aboutable, dependent: :destroy # works that are ABOUT this collection
  # has_many :topics, class_name: 'Aboutness', dependent: :destroy # topics that this work is ABOUT
  has_many :downloadables, as: :object, dependent: :destroy
  has_many :external_links, as: :linkable, dependent: :destroy

  has_many :taggings, as: :taggable, dependent: :destroy
  has_many :tags, through: :taggings, class_name: 'Tag'

  # Lexicon works whose edition this collection is; :nullify because a FK constraint would otherwise
  # block destroying the collection, and the lexicon work itself outlives the BYP edition of it.
  has_many :lex_person_works, dependent: :nullify
  # Citations *about* the lexicon work(s) this collection realizes -- shown in a sidebar card on show
  has_many :lex_citations, through: :lex_person_works, source: :citations_about
  # TODO: implement
  #  has_many :likings, as: :likeable, dependent: :destroy
  #  has_many :likers, through: :likings, class_name: 'User'

  has_one_attached :logo_image # for periodicals
  has_one_attached :cover_image # for periodical_issue or volumes
  has_one_attached :back_cover_image # shown as the last card on Collection#show

  # convenience methods
  has_many :manifestation_items, through: :collection_items, source: :item, source_type: 'Manifestation'
  has_many :person_items, through: :collection_items, source: :item, source_type: 'Person'
  has_many :work_items, through: :collection_items, source: :item, source_type: 'Work'
  has_many :coll_items, through: :collection_items, source: :item, source_type: 'Collection'

  # enum :status, { published: 0, nonpd: 1, unpublished: 2, deprecated: 3 }

  # series express things like a cycle of poems or a series of essays or any other sub-volume grouping
  # volume_series is for multi-volume works or a series of novels;
  # anthologies are collections of texts by multiple authors, such as festschrifts, almanacs,
  #   or collective anthologies;
  # periodicals are journals, magazines, newspapers, etc., where there is a known sequence of issues;
  # periodical issues are individual issues of a periodical; individual items in a series, such as a single volume in
  #   a multi-volume work, are their appropriate type -- a manifestation if a single text, a collection of type volume
  #   if a book, etc.;
  # other is a catch-all for anything else
  # uncollected is used to group authority's works not belonging to any other collections. Each authority can have one.
  enum :collection_type, {
    volume: 0,
    periodical: 1,
    periodical_issue: 2,
    series: 3,
    volume_series: 4,
    other: 5,
    uncollected: 100
  }
  enum :toc_strategy, { default: 0, custom_markdown: 1 } # placeholder for future custom ToC-generation strategies

  # Collection types surfaced in the public /collections browse listing. `series` and `other` are deliberately
  # excluded (they are not meaningful as standalone browsable collections), as are `uncollected` collections.
  # `periodical_issue` is listed for completeness, but note it is also excluded from CollectionsIndex, so it never
  # actually appears in the browse list (issues are shown nested under their parent periodical).
  BROWSABLE_COLLECTION_TYPES = %w(volume periodical periodical_issue volume_series).freeze

  # scope :published, -> { where(status: Collection.statuses[:published]) }
  scope :by_type, ->(thetype) { where(collection_type: thetype) }
  scope :by_tag, ->(tag_id) { joins(:taggings).where(taggings: { tag_id: tag_id }) }
  # Collections whose item tree contains, at any depth, at least one Manifestation in status 'published'
  # (the relation counterpart of #any_published_manifestations?).
  scope :with_published_manifestations, lambda {
    where(CONTAINING_ITEMS_CONDITION, 'Manifestation', Manifestation.all_published.select(:id))
  }
  # Collections containing the given Manifestation, directly or through any depth of sub-collections.
  scope :containing_manifestation, lambda { |manifestation|
    where(CONTAINING_ITEMS_CONDITION, 'Manifestation', [manifestation.id])
  }
  # Collections containing any of the given collections, directly or through any depth of sub-collections.
  scope :ancestors_of, lambda { |collection_ids|
    where(CONTAINING_ITEMS_CONDITION, 'Collection', Array(collection_ids))
  }
  scope :by_authority, lambda { |authority|
                         joins(:involved_authorities).where(involved_authorities: { authority: authority })
                       }
  scope :pby_volumes, lambda {
                        joins(:involved_authorities)
                          .where(collection_type: 'volume', involved_authorities: { authority_id: Authority::PBY_AUTHORITY_ID })
                          .distinct
                      }

  validates :title, presence: true
  validates :suppress_download_and_print, inclusion: { in: [true, false] }

  def self.cached_volume_and_issue_count
    Rails.cache.fetch('volume_and_issue_count', expires_in: 24.hours) do
      Collection.where(collection_type: %i(volume periodical_issue)).count
    end
  end

  # Checks if collection is a system-managed collection. We cannot change type of system collection (maybe some
  # other limitations will be added in future)
  def system?
    SYSTEM_TYPES.include?(collection_type)
  end

  # A series contained in another collection (e.g. a cycle of poems in an anthology, or a column in a
  # periodical issue). Being credited on such a series does not make the enclosing title one's own, so the
  # author TOC does not treat it as collection-level involvement.
  def nested_series?
    series? && parent_collection_items.any?
  end

  # Allow system operations (like RefreshUncollectedWorksCollection) to bypass type protection
  def allow_system_type_change!
    @allow_system_type_change = true
  end

  # Returns objects (via their polymorphic association) that appear in more than one Collection of type 'uncollected'
  def self.uncollected_more_than_once
    CollectionItem
      .joins(:collection)
      .where(collections: { collection_type: Collection.collection_types[:uncollected] })
      .where.not(item_type: nil, item_id: nil) # exclude placeholders
      .group(:item_type, :item_id)
      .having('COUNT(*) > 1')
      .pluck(:item_type, :item_id)
      .map { |item_type, item_id| item_type.constantize.find(item_id) }
  end

  def collection_items_by_type(item_type)
    collection_items.where(item_type: item_type)
  end

  def items_by_type(item_type)
    collection_items_by_type(item_type).map(&:item)
  end

  def placeholders
    collection_items.where(item: nil, markdown: nil)
  end

  def title_and_authors
    if authors.present?
      return "#{title} / #{authors_string}"
    elsif editors.present?
      return "#{title} / #{I18n.t(:edited_by)} #{editors_string}"
    else
      return title
    end
  end

  def title_and_authors_html
    ret = "<h1>#{title}</h1>"
    if authors.present?
      as = authors_string
      ret += "#{I18n.t(:by)}<h2>#{as}</h2>" if as.present?
    elsif editors.present?
      es = editors_string
      ret += "#{I18n.t(:edited_by)}<h2>#{es}</h2>" if es.present?
    end
    ret
  end

  def has_multiple_manifestations?
    stack = collection_items.to_a
    manifestation_count = 0

    while stack.any?
      current_item = stack.pop
      if current_item.item_type == 'Manifestation'
        manifestation_count += 1
        return true if manifestation_count > 1
      elsif current_item.item_type == 'Collection' && current_item.item.present?
        stack.concat(current_item.item.collection_items.to_a)
      end
    end

    false
  end

  # produce HTML for a table of contents of the collection - used for periodicals and volume series,
  # and skips paratexts. Sub-collections are rendered as nested <ul>s (indented), preserving the
  # collection hierarchy instead of flattening it; leaf items (typically Manifestations) are linked.
  # url_builder: optional callable (e.g. method(:url_for)) to generate links for each item
  def toc_html(url_builder: nil)
    "<div class=\"collection_toc\">#{toc_html_list(url_builder)}</div>"
  end

  # renders this collection's items as a <ul>, recursing into sub-collections as nested <ul>s;
  # returns '' if there is nothing to show (so empty sub-collections don't produce an empty <ul>)
  def toc_html_list(url_builder)
    items_html = collection_items.filter_map { |coll_item| toc_html_item(coll_item, url_builder) }
    return '' if items_html.empty?

    "<ul>#{items_html.join}</ul>"
  end

  def toc_html_item(coll_item, url_builder)
    return nil if coll_item.paratext # Skip items of type paratext in periodical/volume-series toc display

    if coll_item.item.present? && coll_item.item.instance_of?(Collection)
      # the containing volume's/issue's editor is not repeated on each of its sub-collections
      label = ERB::Util.html_escape(coll_item.title_and_authors(inherit_editors: false))
      return nil if label.blank?

      # series sub-collections are groupings (not standalone browsable pages), so render their
      # row as bold plain text rather than a link; their nested items below remain linked as usual
      if url_builder && !coll_item.item.series?
        url = ERB::Util.html_escape(url_builder.call(coll_item.item))
        label = "<a href=\"#{url}\">#{label}</a>"
      else
        label = "<strong>#{label}</strong>"
      end
      "<li>#{label}#{coll_item.item.toc_html_list(url_builder)}</li>"
    else
      return nil if coll_item.item.nil? && coll_item.markdown.blank? && coll_item.alt_title.blank?

      item_text = if coll_item.item.present?
                    ERB::Util.html_escape(coll_item.title_and_authors)
                  elsif coll_item.alt_title.present?
                    ERB::Util.html_escape(coll_item.alt_title)
                  elsif coll_item.markdown.present?
                    ERB::Util.html_escape(coll_item.first_contentful_markdown.to_s)
                  end
      return nil if item_text.blank?

      genre_glyph = ''
      if coll_item.item_type == 'Manifestation'
        genre_glyph = "#{toc_html_genre_glyph(coll_item.genre)}&nbsp;"
        item_text = "‏#{item_text}" # RLM character to help with LTR elements in title. Fixes #664
      end

      if url_builder && coll_item.item.present?
        url = ERB::Util.html_escape(url_builder.call(coll_item.item))
        "<li>#{genre_glyph}<a href=\"#{url}\">#{item_text}</a></li>"
      else
        "<li>#{genre_glyph}#{item_text}</li>"
      end
    end
  end

  # A collection whose entire table of contents is a single text is displayed *collapsed*: the
  # containing view shows one heading, linking straight to that text, instead of repeating the
  # very same title as both the collection's heading and its one-item ToC. Returns that lone
  # Manifestation, or nil when the ToC has anything else to show. Sub-collections holding nothing
  # but that one text (e.g. volume -> series -> text) are collapsed away as well.
  def sole_toc_manifestation
    # mirror the items toc_html_item would actually render: paratexts and empty placeholders are skipped
    items = collection_items.reject do |ci|
      ci.paratext || (ci.item.nil? && ci.markdown.blank? && ci.alt_title.blank?)
    end
    return nil unless items.one?

    ci = items.first
    return nil if ci.item.nil? || !ci.public?
    return ci.item.sole_toc_manifestation if ci.item.is_a?(Collection)
    return nil unless ci.item_type == 'Manifestation'

    ci.item
  end

  # same genre-glyph markup used elsewhere in Collection#show for non-periodical/volume_series items
  def toc_html_genre_glyph(genre)
    helpers = ApplicationController.helpers
    title_attr = ERB::Util.html_escape(helpers.textify_genre(genre))
    "<span class=\"by-icon-v02\" title=\"#{title_attr}\">#{helpers.glyph_for_genre(genre)}</span>"
  end

  def flatten_items
    ret = []
    collection_items.each do |ci|
      ret << ci
      if ci.item.present? && ci.item.instance_of?(Collection)
        ret += ci.item.flatten_items
      end
    end
    return ret
  end

  # this will return the downloadable entity for the Collection *if* it is fresh
  def fresh_downloadable_for(doctype)
    dl = downloadables.where(doctype: doctype).first
    return nil if dl.nil?

    return nil unless dl.stored_file.attached? # invalid downloadable without file

    return nil if updated_at - dl.updated_at > 1.minute # needs to be re-generated - buffer needed to pass tests

    # also ensure none of the collection items (including sub-collections) is fresher than the saved downloadable
    flatten_items.each do |ci|
      return nil if dl.updated_at < ci.updated_at
      return nil if ci.item.present? && (ci.item.updated_at > dl.updated_at)
    end
    return dl
  end

  def to_html(nonce = '')
    return '' if collection_items.count == 0

    html = title_and_authors_html
    i = 0
    collection_items.each do |ci|
      next if ci.item.nil? && ci.markdown.blank?

      html += '<hr/><p/>' + ci.title_and_authors_html
      inner_nonce = "#{nonce}_#{i}"

      # Wrap Manifestation content with a marker div for proof submission
      if ci.item_type == 'Manifestation' && ci.item.present?
        html += "<div class='nested-manifestation-marker' data-item-id='#{ci.item_id}' data-item-type='Manifestation'>"
        html += footnotes_noncer(ci.to_html, inner_nonce)
        html += '</div>'
      else
        html += footnotes_noncer(ci.to_html, inner_nonce)
      end
      i += 1
    end
    return html
  end

  def authors
    auths = involved_authorities_by_role('author')
    return auths if auths.count > 0

    seen_colls = []
    parent_collections.each do |pc| # iterate until we find authorship
      next if seen_colls.include?(pc.id)

      auths = pc.authors
      return auths if auths.present?

      seen_colls << pc.id
    end

    return []
  end

  def translators
    auths = involved_authorities_by_role('translator')
    return auths if auths.count > 0

    seen_colls = []
    parent_collections.each do |pc| # iterate until we find authorship
      next if seen_colls.include?(pc.id)

      auths = pc.translators
      return auths if auths.present?

      seen_colls << pc.id
    end

    return []
  end

  def editors(immediate_only = false)
    eds = involved_authorities_by_role('editor')
    return eds if eds.count > 0
    return [] if immediate_only

    seen_colls = []
    parent_collections.each do |pc| # iterate until we find editors
      next if seen_colls.include?(pc.id)

      eds = pc.editors
      return eds if eds.present?

      seen_colls << pc.id
    end

    return []
  end

  def illustrators
    ills = involved_authorities_by_role(:illustrator)
    return ills if ills.count > 0

    seen_colls = []
    parent_collections.each do |pc| # iterate until we find illustrators
      next if seen_colls.include?(pc.id)

      ills = pc.illustrators
      return ills if ills.present?

      seen_colls << pc.id
    end

    return []
  end

  # return true if any of the collection items are original works.
  # This does not traverse sub-collections because it is intended to be used with
  # uncollected works collections, which are expected to be flat, by definition.
  def any_original_works?
    collection_items.each do |ci|
      return true if ci.item.present? && ci.item_type == 'Manifestation' && ci.item.expression.translation == false
    end
    return false
  end

  # return true if any of the collection items are translations
  def any_translations?
    collection_items.each do |ci|
      return true if ci.item.present? && ci.item_type == 'Manifestation' && ci.item.expression.translation
    end
    return false
  end

  # return list of genres in included items
  def included_genres
    genres = []
    collection_items.each do |ci|
      genres += ci.included_genres
    end
    return genres.uniq
  end

  # return list of copyright statuses in included items
  def intellectual_property_statuses
    ips = []
    collection_items.each do |ci|
      ips += ci.intellectual_property_statuses
    end
    return ips.uniq
  end

  # return a list of Recommendations for any included items
  def included_recommendations
    recs = []
    collection_items.each do |ci|
      recs += ci.included_recommendations
    end
    return recs.flatten
  end

  # return true if there are any manifestations that are in status 'published' in this collection or any of its sub-collections, searching breadth-first.
  def any_published_manifestations?
    stack = collection_items.to_a

    while stack.any?
      current_item = stack.pop
      if current_item.item_type == 'Manifestation' && current_item.item.status == 'published'
        return true
      elsif current_item.item_type == 'Collection' && current_item.item.present?
        stack.concat(current_item.item.collection_items.to_a)
      end
    end

    return false
  end

  # Bulk equivalent of #any_published_manifestations? for a set of collections: returns the ids of those
  # whose item tree contains, at any depth, at least one Manifestation in status 'published'.
  # Traverses the trees one level at a time, so the whole set costs a couple of queries per level of
  # nesting rather than a query per item. Each (collection, ancestor) pair is visited at most once, so a
  # sub-collection shared by several ancestors is still attributed to each of them, without rework.
  def self.ids_with_published_manifestations(collection_ids)
    roots = collection_ids.to_a.uniq
    return [] if roots.empty?

    found = Set.new
    ancestors_by_collection = roots.index_with { |id| Set[id] } # collection being visited => roots it belongs to
    seen = roots.index_with { |id| Set[id] } # (collection, root) pairs already queued, to avoid rework/cycles

    until ancestors_by_collection.empty? || found.size == roots.size
      items = CollectionItem.where(collection_id: ancestors_by_collection.keys)
                            .pluck(:collection_id, :item_type, :item_id)
      manifestation_ids = items.filter_map { |_, type, item_id| item_id if type == 'Manifestation' }.uniq
      published = if manifestation_ids.empty?
                    Set.new
                  else
                    Manifestation.all_published.where(id: manifestation_ids).pluck(:id).to_set
                  end
      next_level = {}
      items.each do |parent_id, item_type, item_id|
        ancestors = ancestors_by_collection[parent_id] - found # roots still looking for a published work
        next if ancestors.empty?

        if item_type == 'Manifestation'
          found.merge(ancestors) if published.include?(item_id)
        elsif item_type == 'Collection'
          fresh = ancestors - (seen[item_id] ||= Set.new)
          next if fresh.empty?

          seen[item_id].merge(fresh)
          (next_level[item_id] ||= Set.new).merge(fresh)
        end
      end
      ancestors_by_collection = next_level
    end

    found.to_a
  end

  def like_count
    return 0
    # TODO: enable after implementing the likings table
    # return likers.count
  end

  # TODO: replace with activerecord association
  def recommendations
    return []
  end

  # return nearest ancestor volume or periodical_issue, traversing the full parent tree (BFS)
  def parent_volume_or_isssue
    queue = parent_collections.dup
    visited = Set.new([id])
    until queue.empty?
      pc = queue.shift
      next if pc.nil? || visited.include?(pc.id)

      visited.add(pc.id)
      return pc if pc.volume? || pc.periodical_issue?

      queue.concat(pc.parent_collections)
    end
    nil
  end

  def authorities
    auths = involved_authorities
    return auths if auths.count > 0

    seen_colls = []
    parent_collections.each do |pc| # iterate until we find authorship
      next if seen_colls.include?(pc.id)

      auths = pc.authorities
      return auths if auths.present?

      seen_colls << pc.id
    end

    return []
  end

  def authors_string
    ret = authors.map(&:name).join(', ')

    return ret.presence || I18n.t(:nil)
  end

  # Flag to temporarily skip manifestations_count updates (for bulk operations)
  attr_accessor :skip_manifestations_count_update

  # Recalculate manifestations_count from scratch by traversing the entire tree
  def recalculate_manifestations_count!
    count = 0
    stack = collection_items.to_a

    while stack.any?
      current_item = stack.pop
      if current_item.item_type == 'Manifestation' && current_item.item.present?
        count += 1
      elsif current_item.item_type == 'Collection' && current_item.item.present?
        stack.concat(current_item.item.collection_items.to_a)
      end
    end

    update_column(:manifestations_count, count)
    count
  end

  # Update manifestations_count and propagate up the parent tree
  def update_manifestations_count!
    recalculate_manifestations_count!
    propagate_count_update_to_parents
  end

  # Propagate count changes up to all parent collections without recursive updates
  def propagate_count_update_to_parents
    collections_to_update = []
    visited_ids = []
    stack = parent_collections.to_a

    until stack.empty?
      current = stack.pop
      next if current.nil? || visited_ids.include?(current.id)

      visited_ids << current.id
      collections_to_update << current
      current.parent_collections.each do |parent|
        stack << parent
      end
    end

    collections_to_update.each do |collection|
      collection.recalculate_manifestations_count!
    end
  end

  def collection_items_by_role(role, authority_id)
    collection_items.select do |ci|
      ci.item.present? && ci.item.involved_authorities_by_role(role).any? do |a|
        a.id == authority_id
      end
    end
  end

  def editors_string(immediate_only = false)
    auths = involved_authorities_by_role('editor')
    return auths.map(&:name).join(', ') unless auths.empty?
    return nil if immediate_only

    parent_collections.each do |pc| # iterate until we find editors
      s = pc.editors_string
      return s if s.present?
    end

    return nil
  end

  def publisher_link
    link = external_links.detect(&:linktype_publisher_site?)
    return link if link.present?

    seen_colls = []
    parent_collections.each do |pc| # iterate until we find publisher link
      next if seen_colls.include?(pc.id)

      link = pc.publisher_link
      return link if link.present?

      seen_colls << pc.id
    end

    return nil
  end

  def move_item_up(item_id)
    ci = CollectionItem.find(item_id)
    return false if ci.nil?

    prev = collection_items.where('seqno < ?', ci.seqno).last
    return if prev.nil?

    prev.seqno, ci.seqno = ci.seqno, prev.seqno
    prev.save!
    ci.save!
  end

  def move_item_down(item_id)
    ci = CollectionItem.find(item_id)
    return false if ci.nil?

    nxt = collection_items.where('seqno > ?', ci.seqno).first
    return if nxt.nil?

    nxt.seqno, ci.seqno = ci.seqno, nxt.seqno
    nxt.save!
    ci.save!
  end

  def append_item(item)
    ci = collection_item_from_anything(item)
    ci.seqno = collection_items.maximum(:seqno).to_i + 1
    ci.save!
    return ci.id
  end

  def append_collection_item(item, seqno = nil)
    item.collection = self
    item.seqno = seqno || (collection_items.maximum(:seqno).to_i + 1)
    item.save!
  end

  def fetch_credits
    return cached_credits if cached_credits.present?

    ret = []
    ret += credits.lines if credits.present?
    collection_items.each do |ci|
      next if ci.item.nil?

      ret += ci.item.credits.lines if ci.item.credits.present?
    end
    ret = ret.map(&:strip).uniq.reject(&:empty?)
    self.cached_credits = ret.join("\n")
    save!
    return cached_credits
  end

  def invalidate_cached_credits!
    self.cached_credits = nil
    save!

    involved_authorities.includes(:authority)
                        .map(&:authority)
                        .compact
                        .uniq(&:id)
                        .each(&:invalidate_cached_credits!)

    parent_collections.each(&:invalidate_cached_credits!)
  end

  def parent_collections
    parent_collection_items.map(&:collection)
  end

  # update status of ALL manifestations included in this collection, including in nested collections
  def change_all_manifestations_status(new_status)
    flatten_items.each do |ci|
      next if ci.item.nil? || ci.item_type != 'Manifestation'

      ci.item.status = new_status
      ci.item.save!
    end
  end

  def update_alternate_titles
    existingstr = alternate_titles || ''
    existing = existingstr.split(';').map(&:strip)
    newforms = AlternateHebrewForms.call(title)
    combined = (existing + newforms).uniq
    self.alternate_titles = combined.join('; ')
  end

  protected

  # see the `before_destroy :promote_items_to_parent_collections` declaration at the top of this class
  def promote_items_to_parent_collections
    items = collection_items.to_a
    return if items.empty?

    links = parent_collection_items.includes(:collection).to_a
    return if links.empty?

    # this collection may be included in several collections; the original items are moved into the first of
    # those, and each of the others gets copies, so every containing collection goes on showing them
    links.drop(1).each do |link|
      parent = link.collection
      make_room_for_promoted_items(link, items.size)
      items.each_with_index do |ci, i|
        parent.append_collection_item(parent.collection_item_from_anything(ci), link.seqno + i)
      end
    end

    first_link = links.first
    make_room_for_promoted_items(first_link, items.size)
    items.each_with_index { |ci, i| ci.update!(collection: first_link.collection, seqno: first_link.seqno + i) }
    collection_items.reset # they are no longer ours, so the `dependent: :destroy` below must not find them
  end

  # the promoted items take over the single slot the deleted collection occupied in the containing collection,
  # so whatever followed that slot moves down to make room for the rest of them
  def make_room_for_promoted_items(link, count)
    return if count < 2

    CollectionItem.where(collection_id: link.collection_id)
                  .where(seqno: (link.seqno + 1)..)
                  .update_all(['seqno = seqno + ?', count - 1])
  end

  def collection_item_from_anything(item)
    # if a string, just create a wrapper item with the string as the alt_title
    if item.instance_of?(String)
      CollectionItem.new(collection: self, alt_title: item)
    elsif item.instance_of?(CollectionItem)
      CollectionItem.new(collection: self, item: item.item, alt_title: item.alt_title, context: item.context,
                         markdown: item.markdown, paratext: item.paratext)
    else
      CollectionItem.new(collection: self, item: item)
    end
  end

  def clear_cached_credits
    self.cached_credits = nil
    parent_collections.each { |pc| pc.update_column(:cached_credits, nil) }
  end

  def norm_dates
    nd = normalize_date(pub_year)
    self.normalized_pub_year = nd.year unless nd.nil?
  end

  def prevent_uncollected_type_change
    return true unless collection_type_changed?
    return true if @allow_system_type_change # Allow bypass for system operations

    # Prevent creating new collections with uncollected type (should only be done by RefreshUncollectedWorksCollection)
    if new_record? && uncollected?
      errors.add(:collection_type, :cannot_manually_create_uncollected)
      throw :abort
    end

    # Prevent changing from uncollected to any other type
    if collection_type_was == 'uncollected' && !uncollected?
      errors.add(:collection_type, :cannot_change_from_uncollected)
      throw :abort
    end

    # Prevent changing to uncollected from any other type
    if collection_type_was != 'uncollected' && uncollected?
      errors.add(:collection_type, :cannot_change_to_uncollected)
      throw :abort
    end

    true
  end
end

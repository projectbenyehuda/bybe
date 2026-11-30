module AuthorsHelper
  def authors_label_by_gender_filter(gender_filter, total)
    if gender_filter.blank?
      return t(:x_authors_mixed_gender, x: total)
    elsif gender_filter == ['female']
      return t(:x_authors_female, x: total)
    elsif gender_filter == ['male']
      return t(:x_authors_male, x: total)
    else
      return t(:x_authors_mixed_gender, x: total)
    end # TODO: support more genders
  end

  def browse_item_decorator_by_sort_type(sort_type)
    case sort_type
    when /publ/
      return method(:browse_pub_date)
    when /cre/
      return method(:browse_creation_date)
    when /upl/
      return method(:browse_upload_date)
    else
      return method(:browse_null_decorator)
    end
  end

  # Options for the Authority TOC sort dropdown, for grouped_options_for_select. Two headed groups
  # (issue #1872): sorts that keep the one-card-per-collection layout ("titles"; values start
  # with 'colls', which the TOC scripts rely on to tell them apart), and sorts that flatten the
  # list into individual works.
  def toc_sort_options
    [
      [t('toc_sort.titles'), [
        [t('toc_sort.pubdate_asc'), 'colls'],
        [t('toc_sort.pubdate_desc'), 'colls_desc'],
        [t('toc_sort.alefbet_asc'), 'colls_abc']
      ]],
      [t('toc_sort.works'),
       [%w(alefbet_asc title), %w(popularity_desc popularity_desc), %w(popularity_asc popularity_asc),
        %w(pubdate_asc pubdate_asc), %w(pubdate_desc pubdate_desc),
        %w(creation_date_asc creation_date_asc), %w(creation_date_desc creation_date_desc),
        %w(uploaddate_asc upload_date_asc), %w(uploaddate_desc upload_date_desc)]
         .map { |key, value| [t("toc_sort.#{key}"), value] }]
    ]
  end

  def browse_pub_date(item)
    thedate = item.orig_publication_date
    return " (#{thedate.nil? ? t(:unknown) : thedate.to_date.strftime('%d-%m-%Y')})"
  end
  def browse_creation_date(item)
    thedate = item.creation_date
    return " (#{thedate.nil? ? t(:unknown) : thedate.to_date.strftime('%d-%m-%Y')})"
  end
  def browse_upload_date(item)
    return " (#{item.pby_publication_date.strftime('%d-%m-%Y')})"
  end
  def browse_null_decorator(item)
    return ''
  end

  def manifestation_label(manifestation, role, authority_id)
    label = manifestation.title
    case role.to_s
    when 'author'
      if manifestation.authors.size > 1 || manifestation.authors.pluck(:id) != [authority_id]
        # when the author is not the only author or not the author in a volume he is generally the author of
        # (e.g. someone else's preface to this author's book)
        label += " / #{authorities_string(manifestation, :author)}"
      end
      unless manifestation.translators.empty?
        label += " #{t(:translated_by)} #{authorities_string(manifestation, :translator)}"
      end
    when 'translator'
      label += " / #{authorities_string(manifestation, :author)}"
      if manifestation.translators.size > 1
        label += " / #{authorities_string(manifestation, :translator)}"
      end
    else # editors, illustrators, etc.
      label += " / #{manifestation.author_string}"
      if manifestation.involved_authorities_by_role(role).size > 1
        label += " #{I18n.t("toc_by_role.made_by.#{role}")} #{authorities_string(manifestation, role)}"
      end
    end

    label
  end

  # Returns string, containing comma-separated list of names of authorities linked to given text with given role
  # @param manifestation
  # @param role
  # @param exclude_authority_id - if provided given authority will be excluded from the list
  def authorities_string(manifestation, role, exclude_authority_id: nil)
    manifestation.involved_authorities_by_role(role)
                 .reject { |au| au.id == exclude_authority_id }
                 .map(&:name)
                 .sort
                 .join(', ')
  end

  # Single-line list of the authorities involved in a work, for the works list's summary cards:
  # "name (role), name (role)", roles in the usual presentation order.
  #
  # A role whose only holder is the authority whose page this is contributes nothing the page
  # doesn't already say, so it is dropped. That is the same omission #manifestation_label makes in
  # each of its branches: the sole author on their own page, the sole translator on theirs, and so
  # on.
  # @param manifestation
  # @param authority_id - the authority whose page the list is shown on
  def compact_authorities_line(manifestation, authority_id)
    by_role = manifestation.involved_authorities.group_by(&:role)
    by_named_role = InvolvedAuthority::ROLES_PRESENTATION_ORDER.filter_map do |role|
      authorities = by_role[role].to_a.map(&:authority).uniq.sort_by(&:name)
      next if authorities.empty? || authorities.map(&:id) == [authority_id]

      authorities.map { |au| "#{au.name} (#{textify_role(role, au.gender)})" }.join(', ')
    end
    by_named_role.join(', ')
  end

  def preloaded_author_aboutnesses(author)
    author.aboutnesses.preload(
      work: {
        involved_authorities: :authority,
        expressions: [:manifestations, { involved_authorities: :authority }]
      }
    )
  end

  # Count total manifestations across multiple TOC nodes
  def count_toc_nodes_manifestations(nodes, role, authority_id, involved_on_collection_level)
    nodes.sum { |node| node.count_manifestations(role, authority_id, involved_on_collection_level) }
  end

  # Involved authorities to list on a collection's TOC card. A periodical issue rendered under its
  # periodical lists none if it credits exactly the same authorities in the same roles as the
  # periodical, since those are already listed on the periodical card right above it.
  def toc_collection_involved_authorities(collection, parent_collection)
    ias = collection.involved_authorities
    return ias unless collection.periodical_issue? && parent_collection&.periodical?

    credits = ->(coll_ias) { coll_ias.to_set { |ia| [ia.role, ia.authority_id] } }
    credits.call(ias) == credits.call(parent_collection.involved_authorities) ? [] : ias
  end

  # Splits an authority's top-level TOC nodes into the three sections a role's TOC block is made
  # of. Single source of truth for "which sections does this role have", shared by the TOC body
  # (authors/_toc_by_role), the in-page navbar (shared/_newtoc_navbar) and the controller's count
  # calculation, so the three cannot drift apart on which roles they show.
  #
  # Note this is deliberately about node PRESENCE, not manifestation counts: an unpublished
  # manifestation is still rendered (unlinked) in the TOC while counting as 0, so a role can
  # legitimately have sections to show and a total count of zero.
  def toc_role_sections(top_nodes, role, authority_id)
    collection_level = top_nodes.select { |node| node.visible?(role, authority_id, true) }
                                .sort_by(&:sort_term)
    work_level = top_nodes.select { |node| node.visible?(role, authority_id, false) }
                          .sort_by(&:sort_term)
    uncollected = work_level.detect { |node| node.collection.uncollected? }
    work_level -= [uncollected] if uncollected.present?

    { collection_level: collection_level, work_level: work_level, uncollected: uncollected }
  end

  # Genre => count of the authority's works listed in its TOC, for the author card's genre chips.
  # Counted off the same TOC tree, by the same rules (TocTree nodes' #counted_manifestations), as
  # the role headings and the flat list's filters, so the chips agree with both. A work listed
  # under several roles or collections counts once. Genres are in the systemwide order (Work::GENRES).
  def toc_genre_counts(top_nodes, authority_id)
    manifestations = InvolvedAuthority::ROLES_PRESENTATION_ORDER.flat_map do |role|
      sections = toc_role_sections(top_nodes, role, authority_id)
      [
        *sections[:collection_level].map { |node| node.counted_manifestations(role, authority_id, true) },
        *sections[:work_level].map { |node| node.counted_manifestations(role, authority_id, false) },
        sections[:uncollected]&.counted_manifestations(role, authority_id, false)
      ].compact.flatten
    end
    manifestations.uniq(&:id).map { |m| m.expression.work.genre }.tally
                  .sort_by { |genre, _count| Work::GENRES.index(genre) || Work::GENRES.size }
  end

  # Heading of a role's work-level TOC section. That section lists the authority's works within others' titles,
  # but also their works in periodicals they themselves edit, so the heading depends on which kind it holds.
  def toc_work_level_label(work_level_nodes, role, authority)
    edited_count = work_level_nodes.count { |node| node.edited_periodical?(role, authority.id) }
    key = if edited_count.zero?
            'involved_on_work_level'
          elsif edited_count == work_level_nodes.size
            'edited_periodicals'
          else
            'involved_on_work_level_and_periodicals'
          end
    t("toc_by_role.#{key}", gender_letter: authority.gender_letter)
  end

  # Whether a role has any TOC content at all, i.e. whether its heading should be rendered
  def toc_role_present?(sections)
    sections[:collection_level].present? || sections[:work_level].present? ||
      sections[:uncollected].present?
  end

  # DOM id of a collection's wrapper in the author TOC. The same collection can be rendered
  # more than once on a page (e.g. as both author and editor of it, or at both collection and
  # work level), so the id is scoped by role and section to stay unique; the navbar links and
  # the main TOC both build it here so that they always agree.
  def toc_collection_dom_id(collection, role, involved_on_collection_level)
    "cwrapper_#{role}_#{involved_on_collection_level ? 'collection' : 'work'}_#{collection.id}"
  end
end

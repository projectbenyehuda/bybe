# frozen_string_literal: true

# Helpers for the pages of the offline (ZIM) edition
module ZimExportHelper
  def zim_genre_icon(genre)
    tag.span(glyph_for_genre(genre), class: 'icon', title: textify_genre(genre))
  end

  # Name of an authority, linked if it has a page of its own
  def zim_authority_link(catalog, id, root)
    name = catalog.authority(id).name
    catalog.authority_page?(id) ? link_to(name, "#{root}author/#{id}.html") : name
  end

  # Linked names of everyone credited in the given role
  def zim_credited(catalog, credits, role, root)
    links = credits.select { |credit| credit.role == role }
                   .map { |credit| zim_authority_link(catalog, credit.authority_id, root) }
    safe_join(links, ', ')
  end

  # All the credits of a collection or a text, e.g. "X, Y (editor)"
  def zim_all_credits(catalog, credits, root)
    links = InvolvedAuthority::ROLES_PRESENTATION_ORDER.flat_map do |role|
      credits.select { |credit| credit.role == role }.map do |credit|
        link = zim_authority_link(catalog, credit.authority_id, root)
        next link if role == 'author'

        safe_join([link, " (#{textify_role(role, catalog.authority(credit.authority_id).gender)})"])
      end
    end
    safe_join(links, ', ')
  end

  # Plain-text authors and translators of a text, for lists of texts
  def zim_byline(catalog, text)
    names = %w(author translator).index_with do |role|
      text.credits.select { |credit| credit.role == role }.map { |credit| catalog.authority(credit.authority_id).name }
    end
    translators = names['translator'].join(', ')
    [names['author'].join(', '), (t('zim_export.translated_by', names: translators) if translators.present?)]
      .compact_blank.join(' · ')
  end

  def zim_life_years(authority)
    years = [authority.person&.birth_year, authority.person&.death_year]
    "(#{years.map { |year| year.presence || '?' }.join("\u200F-")})" if years.any?(&:present?)
  end

  def zim_period(period)
    t(period || 'zim_export.home.unknown_period')
  end

  def zim_letter(letter)
    letter == ZimExport::Catalog::OTHER_LETTER ? t('zim_export.letter.other') : letter
  end

  def zim_letter_path(letter, root)
    "#{root}letter/#{ZimExport::Catalog::LETTERS.index(letter)}.html"
  end

  # The texts an authority page lists in one role: those in collections, by collection (in order of
  # publication), and then the rest, by genre
  def zim_group_texts(catalog, texts)
    by_collection = texts.group_by { |text| catalog.collections_of(text.id).first }
    uncollected = by_collection.delete(nil) || []
    collected = by_collection.sort_by do |id, _texts|
      year = catalog.collection(id).pub_year.to_s[/\d{4}/]
      [year ? year.to_i : Float::INFINITY, id]
    end
    [collected, uncollected.group_by(&:genre)]
  end

  # Title shown for a paratext that has none: its opening words
  def zim_paratext_title(item, html)
    item.alt_title.presence || strip_tags(html).squish.truncate(60)
  end
end

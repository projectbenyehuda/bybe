require 'addressable/uri'

module ApplicationHelper
  include BybeUtils

  GITHUB_REPO_URL = 'https://github.com/projectbenyehuda/bybe'.freeze

  # Renders a link to an authority's TOC page -- except for 'pageless' authorities (e.g. 'anonymous',
  # 'various authors'), whose name is rendered as plain text, because a TOC page for them would falsely
  # suggest hundreds of works by a single author.
  #
  # @param authority [Authority, Integer] an Authority or its id
  # @param text [String, nil] the link text; defaults to the authority's name
  # @return [String] html_safe anchor, or the escaped name for pageless authorities
  def authority_link(authority, text = nil, **html_options)
    id = authority.is_a?(Authority) ? authority.id : authority.to_i
    text ||= authority.is_a?(Authority) ? authority.name : Authority.find(id).name
    return ERB::Util.html_escape(text) if Authority.pageless_id?(id)

    link_to(text, authority_path(id), **html_options)
  end

  # Block form of {#authority_link}, for the cases (author cards, popups) where the link wraps markup
  # rather than a plain name. Emits a span instead of an anchor for pageless authorities, so the
  # surrounding layout is preserved but nothing is clickable.
  #
  # @param authority [Authority, Integer] an Authority or its id
  def link_to_authority(authority, html_options = {}, &)
    id = authority.is_a?(Authority) ? authority.id : authority.to_i
    return link_to(authority_path(id), html_options, &) unless Authority.pageless_id?(id)

    content_tag(:span, html_options.except(:target, :rel), &)
  end

  # The one and only design for permalinks across the site. Clicking copies the URL to the clipboard
  # (see the .permalink-btn handler in application.js).
  #
  # @param url [String] the absolute URL to share
  def permalink_button(url)
    link_to(t(:permalink), url, class: 'by-button-v02 permalink-btn', data: { copied_label: t(:permalink_copied) })
  end

  def staging?
    (ENV['cache_nonce'] || ENV['CACHE_NONCE']) == 'staging'
  end

  # The version indicator names the running build, which is only useful (and only meant to be
  # visible) to the people who deploy it.
  def show_deployment_version?
    current_user.present? && (current_user.editor? || current_user.admin?)
  end

  # The git SHA of the deployed commit. Container builds bake it in as GIT_SHA (see the Dockerfile);
  # Capistrano writes it into a REVISION file in the release directory. Neither exists in
  # development/test, where this is nil.
  def deployment_sha
    ENV.fetch('GIT_SHA', nil).presence || revision_file_contents
  end

  # The deployed SHA as recorded by Capistrano in the release directory's REVISION file, or nil.
  def revision_file_contents
    revision_file = Rails.root.join('REVISION')
    revision_file.exist? ? revision_file.read.strip.presence : nil
  end

  # Timestamp of the deployed commit, as a Time, or nil when it cannot be determined. Container
  # builds bake in the commit's own ISO-8601 timestamp; under Capistrano we fall back to the release
  # directory name (YYYYMMDDHHMMSS, UTC), and then to the mtime of the REVISION file, both of which
  # describe the deployment rather than the commit.
  def deployment_time
    committed_at = ENV.fetch('GIT_COMMITTED_AT', nil).presence
    return Time.zone.parse(committed_at) if committed_at

    dir = Rails.root.basename.to_s
    return Time.find_zone('UTC').strptime(dir, '%Y%m%d%H%M%S') if dir.match?(/\A\d{14}\z/)

    revision_file_contents.present? ? Rails.root.join('REVISION').mtime : nil
  rescue ArgumentError
    # a malformed stamp must not take down every page it appears on
    nil
  end

  # Link to the deployed commit on GitHub, or nil when the SHA is unknown.
  def deployment_commit_url
    sha = deployment_sha
    sha.blank? ? nil : "#{GITHUB_REPO_URL}/commit/#{sha}"
  end

  # Best-effort one-line description of the running deployment: timestamp plus short SHA.
  def deployment_version
    time = deployment_time
    sha = deployment_sha
    label = time.nil? ? t(:version_unknown) : time.in_time_zone.strftime('%Y-%m-%d %H:%M')
    sha.blank? ? label : "#{label} (#{sha[0, 8]})"
  end

  def u8(s)
    return s if s.nil?

    s.force_encoding('UTF-8')
  end

  def get_intro(markdown)
    lines = markdown[0..2000].lines[1..-2]
    if lines.empty?
      lines = markdown[0..[5000, markdown.length].min].lines[0..-2]
    end
    lines.join + '...'
  end

  def about_the_author(au)
    ret = I18n.t(:about_the_author)
    return au&.gender == 'female' ? ret + 'ת' : ret
  end

  def to_the_author_page(au)
    return au&.gender == 'female' ? I18n.t(:to_the_authoress_page) : I18n.t(:to_the_author_page)
  end

  def lineclamp(s, max)
    s.length > max ? s[0..max - 3] + '...' : s
  end

  def url_tag(u)
    return '' if u.blank?
    return 'ויקיפדיה' if u =~ %r{https?://he.wikipedia.org}
    return 'לקסיקון' if u =~ %r{https?://library.osu.edu/projects/hebrew-lexicon}
    return 'VIAF' if u =~ %r{https?://viaf.org/viaf/}

    'אחר'
  end

  def safe_options_for_select(container, selected = nil)
    ret = ''
    container.each_pair do |heading, lineno|
      ret += "<option value='#{lineno}' #{'selected=\'selected\'' if selected == heading}>#{heading}</option>"
    end
    return ret.html_safe
  end

  def viaf_json_to_html(json)
    ret = '<ul>'
    json.each do |j|
      ret += "<li>#{j[0]} (VIAF: #{j[1]})\n"
    end
    ret += '</ul>'
  end

  def textify_external_link_type(linktype)
    return I18n.t(linktype)
  end

  def options_for_shelves
    # TODO: once user system is in place, add user's custom shelves
    return '<option>' + t(:want_to_read) + '</option><option>' + t(:currently_reading) + '</option><option>' + t(:have_read) + '</option>'
  end

  def textify_genre(genre)
    return I18n.t(:unknown) if genre.nil? or genre.empty?

    return I18n.t("genre_values.#{genre}")
  end

  def textify_intellectual_property(value)
    t(value, scope: 'intellectual_property')
  end

  def textify_boolean(bool)
    bool ? t(:yes) : t(:no)
  end

  def textify_nikkud(nik)
    return I18n.t(:unknown) if nik.nil? or nik.empty?

    return I18n.t(nik)
  end

  def favorite_glyph(value)
    return value ? '6' : '5' # per /BY icons font/ben-yehuda/icons-reference.html
  end

  def textify_role(role, gender)
    case role.to_s
    when 'author'
      return gender == 'female' ? t(:author_f) : t(:author)
    when 'translator'
      return gender == 'female' ? t(:translator_f) : t(:translator)
    when 'editor'
      return gender == 'female' ? t(:editor_f) : t(:editor)
    when 'illustrator'
      return gender == 'female' ? t(:illustrator_f) : t(:illustrator)
    when 'photographer'
      return gender == 'female' ? t(:photographer_f) : t(:photographer)
    when 'annotator'
      return gender == 'female' ? t(:annotator_f) : t(:annotator)
    when 'publisher'
      return t(:mlbhd)
    when 'contributor'
      return gender == 'female' ? t(:contributor_f) : t(:contributor)
    else
      return t(:unknown)
    end
  end

  # Plural label for several authorities sharing a role: feminine only when every one of them is
  # known to be female (corporate bodies and unknown genders take the default masculine plural).
  def textify_plural_role(role, authorities)
    all_female = authorities.all? { |authority| authority.gender == 'female' }
    t("involved_authority.#{all_female ? 'plural_roles_f' : 'plural_roles'}.#{role}")
  end

  def textify_htmlfile_status(st)
    return I18n.t(:unknown) if st.nil? or st.empty?

    case st
    when 'Unknown'
      return t(:unknown)
    when 'BadUTF8'
      return t(:bad_enc)
    when 'FileError'
      return t(:file_err)
    when 'Parsed'
      return t(:parsed)
    when 'Accepted'
      return t(:accepted)
    when 'Analyzed'
      return t(:analyzed)
    when 'Published'
      return t(:published)
    when 'Manual'
      return t(:manual)
    when 'Uploaded'
      return t(:uploaded_directly)
    when 'Superseded'
      return t(:superseded)
    else
      return t(:unknown)
    end
  end

  def textify_toc_status(st)
    return I18n.t(:unknown) if st.nil? or st.empty?

    return I18n.t(st)
  end

  # HTML of the notices currently in effect, minus the ones this session has already dismissed.
  # Memoized because the layouts ask for it twice: once to decide whether to show the banner, once to fill it.
  def sitenotice
    @sitenotice ||= begin
      dismissed = session[:dismissed_sitenotices] || []
      Sitenotice.in_effect_notices.filter_map { |id, body| body unless dismissed.include?(id) }.join('<br />')
    end
  end

  def linkify_people(people)
    return '' if people.nil? or people.empty?

    ret = ''
    i = 0
    people.each do |p|
      ret += ', ' if i > 0
      ret += link_to p.name, authors_show_path(id: p.id)
      i += 1
    end
    return ret
  end

  def pub_linkify_people(people)
    return '' if people.nil? or people.empty?

    ret = ''
    i = 0
    people.each do |p|
      ret += ', ' if i > 0
      ret += authority_link(p)
      i += 1
    end
    return ret
  end

  def authors_linked_string(m)
    m.expression.work.authors.map { |x| authority_link(x) }.join(', ')
  end

  def translators_linked_string(m)
    m.expression.translators.map { |x| authority_link(x) }.join(', ')
  end

  def intellectual_property_glyph(intellectual_property)
    # per /BY icons font/ben-yehuda/icons-reference.html
    case intellectual_property
    when 'public_domain'
      return 'm'
    when 'copyrighted', 'by_permission', 'permission_for_all', 'permission_for_selected', 'orphan', 'mixed'
      return 'x'
    end
  end

  def newsitem_glyph(item)
    # per icons-reference.html
    case
    when item.publication?
      return nil
    when item.youtube?
      return 'W'
    when item.facebook?
      return 's'
    when item.announcement?
      return 'O'
    when item.audio?
      return content_tag(:span, '', class: 'icon-sound')
    end
  end

  def anthology_select_options
    ret = [
      [t(:general),
       [[t(:rename_this_anthology), -1], [t(:create_new_anthology), 0]]]
    ]
    anths = []
    if current_user.present?
      current_user.anthologies.each do |a|
        anths << [a.title, a.id]
        @selected_anthology = a.id if @anthology == a
      end
    end
    ret << [t(:anthologies), anths] unless anths.empty?
    return ret
  end

  def update_param(uri, key, value)
    u = Addressable::URI.parse(uri.to_s)
    pp = u.query_values || {}
    pp[key] = value
    u.query_values = pp
    u.to_s
  end

  def taggee_from_taggable(taggable)
    case taggable.class.to_s
    when 'Manifestation'
      t(:this_work)
    when 'Person'
      taggable.gender == 'female' ? t(:this_author_f) : t(:this_author_m)
    else
      t(:this_item)
    end
  end

  def collection_item_string(collection_item)
    return '' if collection_item.nil?
    return collection_item.alt_title if collection_item.alt_title.present?

    s = collection_item.item.try(:title) if collection_item.item.present?
    return s if s.present?

    s = collection_item.item.try(:name) if collection_item.item.present?
    return s if s.present?

    return ''
  end

  def download_url_by_entity(entity)
    return '#' if entity.blank?

    case entity.class.to_s
    when 'Manifestation'
      return "/download/#{entity.id}"
    # when 'Authority'
    #  return download_author_path(entity)
    when 'Collection'
      return collection_download_path(entity.id)
    when 'Anthology'
      return anthology_download_path(entity.id)
    end
  end

  def print_url_by_entity(entity)
    return '#' if entity.blank?

    case entity.class.to_s
    when 'Manifestation'
      return "/print/#{entity.id}"
    when 'Collection'
      return collection_print_path(entity.id)
    when 'Anthology'
      return anthology_print_path(entity.id)
    end
  end

  def download_dialog_id(entity)
    return '' if entity.blank?

    case entity.class.to_s
    when 'Manifestation', 'Collection'
      return 'downloadDlg'
    when 'Anthology'
      return 'downloadAnthologyDlg'
    end
  end

  def download_form_id(entity)
    return '' if entity.blank?

    case entity.class.to_s
    when 'Manifestation', 'Collection'
      return 'download_form'
    when 'Anthology'
      return 'anth_download_form'
    end
  end

  def default_link_by_class(klass, id)
    case klass.to_s
    when 'Manifestation'
      manifestation_path(id)
    when 'Authority'
      authority_path(id)
    when 'Anthology'
      anthology_path(id)
    when 'Work'
      work_show_path(id: id)
    when 'Collection'
      collection_path(id)
    end
  end

  def textify_collection_type(ctype)
    t("collection.type.#{ctype}")
  end

  def textify_collection_up_link(coll)
    "#{t("collection.up_link.#{coll.collection_type}")} - #{coll.title.truncate(35)}"
  end

  def collection_types_options
    Collection.collection_types.reject { |x| x == 'uncollected' }
              .map { |k, _v| [textify_collection_type(k), k] }
  end

  def collection_item_types_options
    Collection.collection_types.reject { |x| x == 'uncollected' }
              .map { |k, _v| [textify_collection_type(k), k] } +
      [
        [t(:work), 'Manifestation'],
        [t(:paratext), 'paratext'],
        [t(:placeholder_item), 'placeholder_item']
      ]
  end

  # Options for a role select, always in the usual presentation order.
  # @param roles - the roles to offer, e.g. InvolvedAuthority::WORK_ROLES; defaults to all of them
  def role_options(roles = InvolvedAuthority::ROLES_PRESENTATION_ORDER)
    roles = roles.map(&:to_s)
    InvolvedAuthority::ROLES_PRESENTATION_ORDER.select { |role| roles.include?(role) }
                                               .map { |role| [textify_authority_role(role), role] }
  end

  # One line of the footnote-discrepancy report, e.g. '[^1] (lines 4, 17)' with the
  # containing '&&&' section appended when the markdown holds several works. The identifier
  # is wrapped in a bdi so its brackets aren't mirrored by the surrounding RTL page.
  def footnote_discrepancy_label(entry)
    label = t('footnote_discrepancies.entry_html',
              count: entry[:lines].size,
              id: tag.bdi("[^#{entry[:id]}]", dir: 'ltr'),
              lines: footnote_discrepancy_line_links(entry[:lines]))
    return label if entry[:section].blank?

    safe_join([label, ' ', t('footnote_discrepancies.in_section', section: entry[:section])])
  end

  # Line numbers as links; shared/_markdown_utils turns a click into a caret jump to the
  # start of that line in the markdown textarea it is scoped to.
  def footnote_discrepancy_line_links(lines)
    safe_join(
      lines.map do |line|
        link_to(line, '#', class: 'js-goto-markdown-line', data: { line: line },
                           title: t('footnote_discrepancies.goto_line'))
      end,
      ', '
    )
  end
end

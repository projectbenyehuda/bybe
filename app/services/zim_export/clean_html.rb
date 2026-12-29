# frozen_string_literal: true

module ZimExport
  # Turns markdown into HTML fit for an offline page: links lead to pages of the export where there
  # are such, or else to the live site; images are replaced by exported ones; and whatever cannot
  # work offline is dropped (scripts, footnote popovers, and the dead links found in old texts).
  class CleanHtml
    Result = Struct.new(:html, :headings)
    Heading = Struct.new(:id, :title)

    SITE_URL = 'https://benyehuda.org'
    # Paths on the site that have a counterpart in the export
    TEXT_PATH = %r{\A/read/(\d+)}
    AUTHORITY_PATH = %r{\A/author/(\d+)\z}
    COLLECTION_PATH = %r{\A/collections/(\d+)\z}
    ACTIVE_ELEMENTS = 'script, style, iframe, object, embed, form, link, meta'
    FOOTNOTE_POPOVER_ATTRIBUTES = %w(tabindex data-toggle data-trigger data-html data-content).freeze

    # @param root [String] path from the page the HTML is for to the root of the export
    def initialize(catalog, images, root: '../')
      @catalog = catalog
      @images = images
      @root = root
    end

    # @param id_prefix [String, nil] prepended to all ids, and to the links to them. Needed wherever several
    #   pieces of HTML share a page, as the ids of footnotes and headings start over in each.
    def call(markdown, id_prefix: nil)
      html = MakeHeadingIdsUnique.call(MarkdownToHtml.call(markdown))
      fragment = Nokogiri::HTML::DocumentFragment.parse(html)
      fragment.css(ACTIVE_ELEMENTS).remove
      fragment.xpath('.//@*[starts-with(name(), "on")]').remove
      fragment.css('img').each { |img| clean_image(img) }
      fragment.css('a').each { |link| clean_link(link) }
      prefix_ids(fragment, id_prefix) if id_prefix
      Result.new(fragment.to_html(encoding: 'UTF-8'), headings(fragment))
    end

    private

    def headings(fragment)
      fragment.css('h2[id]').filter_map do |heading|
        heading = heading.dup
        heading.css('.footnote').remove
        title = heading.text.squish
        Heading.new(heading['id'], title) if title.present?
      end
    end

    def prefix_ids(fragment, prefix)
      fragment.xpath('.//@id | .//a/@name').each { |attribute| attribute.value = "#{prefix}#{attribute.value}" }
      fragment.css('a[href^="#"]').each { |link| link['href'] = "##{prefix}#{link['href'].delete_prefix('#')}" }
    end

    def clean_image(img)
      path = @images.path_for_src(img['src'])
      if path
        img['src'] = "#{@root}#{path}"
        img.remove_attribute('srcset')
      else
        note = img.document.create_element('span', I18n.t('zim_export.missing_image'), class: 'missing-image')
        img.replace(note)
      end
    end

    def clean_link(link)
      FOOTNOTE_POPOVER_ATTRIBUTES.each { |name| link.remove_attribute(name) }
      link.remove_attribute('target')
      return unless link.key?('href')

      target = target_for(link['href'].strip)
      if target
        link['href'] = target
      else
        link.replace(link.children)
      end
    end

    # @return [String, nil] nil if the link leads nowhere
    def target_for(href)
      return href if href.match?(/\A#./) || href.match?(/\Amailto:/i)

      path = href.sub(%r{\A(?:https?:)?//(?:www\.)?benyehuda\.org(?=/|\z)}i, '')
      if path.start_with?('/') && !path.start_with?('//')
        exported_path(path) || "#{SITE_URL}#{path}"
      elsif path.empty? && href.present?
        "#{@root}#{Writer::MAIN_PATH}"
      elsif href.match?(%r{\A(?:https?:)?//[^/\s]}i)
        href.sub(%r{\A//}, 'https://')
      end
    end

    # Anchors are kept, as the ids of headings and footnotes in texts are the same as on the site
    def exported_path(path)
      path, anchor = path.split('#', 2)
      page = exported_page(path.sub(/\?.*\z/m, ''))
      return page if page.nil? || anchor.blank?

      "#{page}##{anchor}"
    end

    def exported_page(path)
      if (id = path[TEXT_PATH, 1]&.to_i) && @catalog.text_page?(id)
        "#{@root}text/#{id}.html"
      elsif (id = path[AUTHORITY_PATH, 1]&.to_i) && @catalog.authority_page?(id)
        "#{@root}author/#{id}.html"
      elsif (id = path[COLLECTION_PATH, 1]&.to_i) && @catalog.collection_page?(id)
        "#{@root}collection/#{id}.html"
      end
    end
  end
end

# frozen_string_literal: true

module ZimExport
  # Renders the pages of the export, from the templates in app/views/zim_export
  class Pages
    # front: whether the page is worth offering in title search; pages that are mere lists are not
    Page = Struct.new(:path, :title, :html, :front, keyword_init: true)

    BATCH_SIZE = 100

    def initialize(catalog, images)
      @catalog = catalog
      @images = images
      @clean_html = CleanHtml.new(catalog, images)
      @date = Time.zone.today
      @renderer = ApplicationController.renderer
    end

    # @yield [Page] for every page of the export
    def each(&)
      yield home
      Catalog::LETTERS.each_index { |index| yield letter(index) }
      @catalog.authority_ids.each { |id| yield authority(id) }
      @catalog.collection_ids.each { |id| yield collection(id) }
      each_text(&)
    end

    def home
      page('home', path: Writer::MAIN_PATH, title: I18n.t('zim_export.title'), root: '', front: false)
    end

    # @param index [Integer] position of the letter in Catalog::LETTERS, which also names its page
    def letter(index)
      letter = Catalog::LETTERS[index]
      page('letter', path: "letter/#{index}.html", title: I18n.t('zim_export.letter.title', letter: label_for(letter)),
                     front: false, letter: letter, texts: @catalog.texts_by_letter[letter])
    end

    def authority(id)
      authority = @catalog.authority(id)
      page('authority', path: "author/#{id}.html", title: authority.name, authority: authority,
                        portrait: @images.path_for_portrait(authority))
    end

    def collection(id)
      collection = @catalog.collection(id)
      page('collection', path: "collection/#{id}.html", title: collection.title, collection: collection)
    end

    def text(id, markdown)
      text = @catalog.text(id)
      authors = text.credits.select { |credit| credit.role == 'author' }
                    .map { |credit| @catalog.authority(credit.authority_id).name }
      collection_id = @catalog.collections_of(id).first
      previous_text, next_text = @catalog.neighbours(id, collection_id)
      content = @clean_html.call(markdown)
      page('text', path: "text/#{id}.html", title: [text.title, authors.join(', ')].compact_blank.join(' / '),
                   text: text, content: content, collection: collection_id && @catalog.collection(collection_id),
                   previous_text: previous_text, next_text: next_text)
    end

    private

    def each_text
      @catalog.texts.each_key.each_slice(BATCH_SIZE) do |ids|
        Manifestation.where(id: ids).pluck(:id, :markdown).each { |id, markdown| yield text(id, markdown) }
      end
    end

    def label_for(letter)
      letter == Catalog::OTHER_LETTER ? I18n.t('zim_export.letter.other') : letter
    end

    def page(template, path:, title:, root: '../', front: true, **locals) # rubocop:disable Metrics/ParameterLists
      html = @renderer.render(
        template: "zim_export/#{template}",
        layout: 'zim_export',
        locals: { catalog: @catalog, clean_html: @clean_html, page_title: title, root: root, front: front,
                  date: @date, **locals }
      )
      Page.new(path: path, title: title, html: html, front: front)
    end
  end
end

# frozen_string_literal: true

require 'rails_helper'

describe ZimExport::Builder do
  subject(:build) { described_class.call(output_path) }

  # Collects what would go into the ZIM file
  let(:writer_class) do
    Class.new do
      attr_reader :entries

      def initialize(path)
        @path = path
        @entries = {}
      end

      def add(path, _mimetype, content, **options)
        @entries[path] = options.merge(content: content)
      end

      def finish
        File.write(@path, 'new')
      end

      def discard; end
    end
  end

  let(:directory) { Dir.mktmpdir }
  let(:output_path) { File.join(directory, 'export.zim') }
  let(:writers) { [] }
  let(:entries) { writers.last.entries }

  let(:author) { create(:authority, name: 'מנדלי', sort_name: 'מנדלי') }
  let(:copyrighted_authority) { create(:authority, intellectual_property: :copyrighted, name: 'סופרת מוגנת') }
  let!(:text) { create_text(title: 'מסעות <בנימין>', markdown: "## א\n\nגוף חופשי\n\n## ב\n\nסוף") }
  let!(:next_text) { create_text(title: 'סוסתי') }
  let!(:copyrighted_text) do
    create_text(title: 'יצירה מוגנת', intellectual_property: :copyrighted, markdown: 'גוף מוגן')
  end
  let!(:held_back_text) { create_text(title: 'יצירה בספק', author: copyrighted_authority, markdown: 'גוף מפוקפק') }
  let!(:volume) do
    create(:collection, title: 'כל הכתבים', collection_type: :volume, authors: [author],
                        manifestations: [text, copyrighted_text, held_back_text, next_text],
                        markdown_placeholders: ['הקדמה בספק'])
  end

  def create_text(**)
    create(:manifestation, author: author, orig_lang: 'he', genre: 'prose', **)
  end

  def document(path)
    Nokogiri::HTML(entries.fetch(path)[:content])
  end

  before do
    allow(ZimExport::Writer).to receive(:open) { |path, **| writer_class.new(path).tap { |writer| writers << writer } }
    allow(Open3).to receive(:capture2e).with('zimcheck', any_args)
                                       .and_return(['', instance_double(Process::Status, success?: true)])
  end

  after { FileUtils.remove_entry(directory) }

  it 'exports the texts and reports the ones held back' do
    result = build
    expect(result.text_count).to eq 2
    expect(result.held_back.map { |held_back| held_back.text.id }).to eq [held_back_text.id]
    expect(File.read(output_path)).to eq 'new'
    expect(entries.keys.grep(%r{\Atext/})).to contain_exactly("text/#{text.id}.html", "text/#{next_text.id}.html")
  end

  it 'includes nothing of the other texts but their titles, unlinked, in collections' do
    build
    everything = entries.values.map { |entry| entry[:content].dup.force_encoding('UTF-8').scrub }.join
    expect(everything).not_to match(/גוף מוגן|גוף מפוקפק|הקדמה בספק/)

    page = document("collection/#{volume.id}.html")
    expect(page.css('li.omitted').map(&:text)).to match [/יצירה מוגנת/, /יצירה בספק/]
    expect(page.css('li.omitted a')).to be_empty
  end

  it 'links the pages to each other' do
    build
    expect(document('home.html').css('#authors a').pluck(:href)).to eq ["author/#{author.id}.html"]
    expect(document('home.html').css('#periods a').pluck(:href)).to eq ["author/#{author.id}.html"]
    expect(document('home.html').css('#titles a').size).to eq 23

    text_page = document("text/#{text.id}.html")
    expect(text_page.at_css('h1').text).to eq 'מסעות <בנימין>'
    expect(text_page.css('.breadcrumbs a').pluck(:href))
      .to eq ['../home.html', "../author/#{author.id}.html", "../collection/#{volume.id}.html"]
    expect(text_page.css('.neighbours a').pluck(:href)).to eq ["../text/#{next_text.id}.html"]
    expect(text_page.css('details li').map(&:text).map(&:strip)).to eq %w(א ב)

    letter_page = document("letter/#{ZimExport::Catalog::LETTERS.index('מ')}.html")
    expect(letter_page.css('ul a').pluck(:href)).to eq ["../text/#{text.id}.html"]
    expect(document("author/#{author.id}.html").css('details li a').pluck(:href))
      .to eq ["../text/#{text.id}.html", "../text/#{next_text.id}.html"]
  end

  it 'lists titles with a final second letter along with those having its ordinary form' do
    nest = create(:manifestation, title: 'קן צפור', orig_lang: 'he', author: author)
    envy = create(:manifestation, title: 'קנאה', orig_lang: 'he', author: author)
    build
    page = document("letter/#{ZimExport::Catalog::LETTERS.index('ק')}.html")
    expect(page.css('h2').map(&:text)).to eq ['קנ']
    expect(page.css('ul a').pluck(:href)).to eq ["../text/#{envy.id}.html", "../text/#{nest.id}.html"]
  end

  it 'keeps footnotes of different paratexts in a collection apart' do
    collection = create(:collection, collection_type: :volume, manifestations: [text],
                                     markdown_placeholders: ["א[^1]\n\n[^1]: הערה א", "ב[^1]\n\n[^1]: הערה ב"])
    build
    page = document("collection/#{collection.id}.html")
    ids = page.css('[id]').pluck(:id)
    expect(ids).to eq ids.uniq

    notes = page.css('a.footnote').map { |link| page.at_xpath("//*[@id='#{link[:href].delete_prefix('#')}']").text }
    expect(notes).to match [/הערה א/, /הערה ב/]
  end

  it 'is in Hebrew, free of scripts, and offers only content pages in title search' do
    I18n.with_locale(:en) { build }
    pages = entries.select { |path, _| path.end_with?('.html') }
    expect(pages.values.pluck(:content)).to all(include('מהדורה לא־מקוונת'))
    expect(pages.values.pluck(:content).grep(/<script/)).to be_empty
    expect(pages.reject { |_, page| page[:front] }.keys).to all(match(%r{\Ahome|\Aletter/}))
  end

  context 'when something is wrong' do
    before { File.write(output_path, 'old') }

    after { expect(Dir.children(directory)).to eq ['export.zim'] } # rubocop:disable RSpec/ExpectInHook

    it 'keeps the previous file if zimcheck finds problems' do
      allow(Open3).to receive(:capture2e).and_return(['bad', instance_double(Process::Status, success?: false)])
      expect { build }.to raise_error(ZimExport::Error, /zimcheck/)
      expect(File.read(output_path)).to eq 'old'
    end

    it 'refuses to export a text that is not public domain, even if the catalog lets it through' do
      allow_any_instance_of(ZimExport::Catalog) # rubocop:disable RSpec/AnyInstance
        .to receive(:non_public_domain).and_return([])
      expect { build }.to raise_error(ZimExport::Error, /not public domain/)
      expect(File.read(output_path)).to eq 'old'
    end

    it 'refuses to export broken links' do
      allow_any_instance_of(ZimExport::CleanHtml) # rubocop:disable RSpec/AnyInstance
        .to receive(:call).and_return(ZimExport::CleanHtml::Result.new('<a href="nowhere.html">x</a>', []))
      expect { build }.to raise_error(ZimExport::Error, %r{broken links.*text/nowhere})
      expect(File.read(output_path)).to eq 'old'
    end
  end
end

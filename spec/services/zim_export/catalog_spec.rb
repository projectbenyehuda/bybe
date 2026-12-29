# frozen_string_literal: true

require 'rails_helper'

describe ZimExport::Catalog do
  subject(:catalog) { described_class.new }

  let(:author) { create(:authority, name: 'אברהם מאפו', sort_name: 'מאפו אברהם') }
  let(:copyrighted_authority) { create(:authority, intellectual_property: :permission_for_selected) }

  def create_text(**attributes)
    create(:manifestation, orig_lang: 'he', author: author, **attributes)
  end

  describe 'rights rule' do
    let!(:free_text) { create_text }
    let!(:by_permission) { create_text(intellectual_property: :by_permission) }
    let!(:unpublished) { create_text(status: :unpublished) }
    let!(:copyrighted_author) { create_text(author: copyrighted_authority) }
    let!(:copyrighted_translator) { create_text(orig_lang: 'ru', translator: copyrighted_authority) }
    let!(:copyrighted_illustrator) { create_text(illustrator: copyrighted_authority) }

    it 'exports only published public domain texts credited to public domain authorities alone' do
      expect(catalog.texts.keys).to eq [free_text.id]
    end

    it 'lists texts marked public domain in spite of their authorities as held back' do
      expect(catalog.held_back.map { |held_back| held_back.text.id })
        .to contain_exactly(copyrighted_author.id, copyrighted_translator.id, copyrighted_illustrator.id)
      expect(catalog.held_back.flat_map(&:authorities).uniq).to eq [copyrighted_authority]
    end

    it 'gives pages only to authorities of exported texts' do
      expect(catalog.authority_ids).to eq [author.id]
    end
  end

  it 'gives no page to pageless authorities' do
    author.update!(pageless: true)
    create_text
    expect(catalog.authority_ids).to be_empty
  end

  describe 'collections' do
    let(:texts) { Array.new(3) { create_text } }
    let(:copyrighted_text) { create_text(intellectual_property: :copyrighted, title: 'מוגן') }
    let(:deprecated_text) { create_text(status: :deprecated) }
    let(:series) { create(:collection, collection_type: :series, manifestations: [texts[1], copyrighted_text]) }
    let!(:volume) do
      create(:collection, collection_type: :volume, included_collections: [series],
                          manifestations: [texts[0], texts[2], deprecated_text],
                          markdown_placeholders: ['הקדמה'])
    end
    let!(:copyrighted_volume) { create(:collection, collection_type: :volume, manifestations: [copyrighted_text]) }

    it 'gives pages to collections with exported texts, other than nested series' do
      expect(catalog.collection_ids).to eq [volume.id]
      expect(catalog.collection_page?(copyrighted_volume.id)).to be false
      expect(catalog.collection_page?(series.id)).to be false
    end

    it 'collects texts at any depth, in order, and counts the omitted ones the site lists' do
      expect(catalog.text_ids(volume.id)).to eq [texts[1].id, texts[0].id, texts[2].id]
      expect(catalog.omitted_count(volume.id)).to eq 1
      expect(catalog.omitted_title(copyrighted_text.id)).to eq 'מוגן'
      expect(catalog.omitted_title(deprecated_text.id)).to be_nil
    end

    it 'places texts of a nested series in the enclosing volume' do
      expect(catalog.collections_of(texts[1].id)).to eq [volume.id]
      expect(catalog.neighbours(texts[1].id, volume.id).map { |text| text&.id }).to eq [nil, texts[0].id]
      expect(catalog.neighbours(texts[2].id, volume.id).map { |text| text&.id }).to eq [texts[0].id, nil]
    end

    it 'does not export paratexts of collections with omitted texts' do
      expect(catalog.paratexts_exported?(volume.id)).to be false
    end
  end

  describe '#paratexts_exported?' do
    it 'depends on the authorities of the collection' do
      free = create(:collection, manifestations: [create_text], editors: [author])
      edited = create(:collection, manifestations: [create_text], editors: [copyrighted_authority])
      expect(catalog.paratexts_exported?(free.id)).to be true
      expect(catalog.paratexts_exported?(edited.id)).to be false
    end
  end

  it 'groups texts by letter, ignoring nikkud and punctuation, and sorts them' do
    titles = ['"בָּרָק"', 'באר', 'אביב', 'Zion', '1948']
    titles.each { |title| create_text(title: title).update_column(:sort_title, title) }
    by_letter = catalog.texts_by_letter.transform_values { |texts| texts.map(&:title) }
    expect(by_letter.compact_blank).to eq('א' => ['אביב'], 'ב' => ['באר', '"בָּרָק"'], other: %w(1948 Zion))
    expect(by_letter.keys).to eq described_class::LETTERS
  end

  it 'treats final letters as their ordinary forms when grouping and sorting' do
    titles = ['קנקן', 'קן צפור', 'קנאה', 'ןל']
    titles.each { |title| create_text(title: title).update_column(:sort_title, title) }
    by_letter = catalog.texts_by_letter.transform_values { |texts| texts.map(&:title) }
    expect(by_letter.compact_blank).to eq('נ' => ['ןל'], 'ק' => ['קנאה', 'קן צפור', 'קנקן'])
    expect(described_class.sort_key('ךםןףץ')).to eq 'כמנפצ'
  end

  it 'files an authority without a sort name under its name' do
    author.update_column(:sort_name, nil)
    create_text
    expect(catalog.authorities_by_letter['א']).to eq [author]
  end

  it 'groups authorities by letter and by period, those of an unknown period last' do
    author.person.update!(period: :enlightenment)
    ancient = create(:authority, sort_name: 'יוסי בן יוסי', period: 'ancient')
    unknown = create(:authority, sort_name: 'אלמוני', period: nil)
    [author, unknown, ancient].each { |authority| create_text(author: authority) }

    expect(catalog.authorities_by_period).to eq('ancient' => [ancient], 'enlightenment' => [author], nil => [unknown])
    expect(catalog.authorities_by_letter.compact_blank).to eq('א' => [unknown], 'י' => [ancient], 'מ' => [author])
  end
end

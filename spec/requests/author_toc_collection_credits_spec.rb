# frozen_string_literal: true

require 'rails_helper'

# A collection card in an authority's TOC lists the collection's other involved authorities.
# Several people in the same role share a single line under a plural role label (#1744), rather
# than one "Name (role)" line each.
RSpec.describe 'Authority TOC collection card credits', type: :request do
  let(:author) { create(:authority, :published, uncollected_works_collection: create(:collection, :uncollected)) }
  let(:translator_a) { create(:authority, name: 'Moshe Levi') }
  let(:translator_b) { create(:authority, name: 'Yaakov Cohen') }
  let(:sole_editor) { create(:authority, name: 'Rina Editor') }
  let(:illustrator_a) { create(:authority, name: 'Leah Gold', gender: 'female') }
  let(:illustrator_b) { create(:authority, name: 'Dina Silver', gender: 'female') }
  let(:volume) do
    create(:collection, title: 'Translated Volume', collection_type: :volume, authors: [author],
                        translators: [translator_a, translator_b], editors: [sole_editor])
  end
  let(:card_lines) do
    Nokogiri::HTML(response.body).css("#cwrapper_author_collection_#{volume.id} p").map { |p| p.text.strip }
  end

  before do
    [illustrator_a, illustrator_b].each do |illustrator|
      create(:involved_authority, authority: illustrator, item: volume, role: :illustrator)
    end
    create(:manifestation, title: 'A Text', author: author, collections: [volume])
    get authority_path(author)
  end

  it 'lists several authorities in the same role on one line, under a plural label' do
    expected = "#{I18n.t('involved_authority.plural_roles.translator')}: Moshe Levi, Yaakov Cohen"
    expect(card_lines).to include(expected)
    expect(card_lines.grep(/Moshe Levi|Yaakov Cohen/).size).to eq(1)
  end

  it 'uses the feminine plural label when all the authorities in a role are female' do
    names = card_lines.grep(/Leah Gold/).first
    expect(names).to start_with("#{I18n.t('involved_authority.plural_roles_f.illustrator')}: ")
    expect(names).to include('Leah Gold', 'Dina Silver')
  end

  it 'still lists a sole authority in a role as "name (role)"' do
    expect(card_lines).to include("Rina Editor (#{I18n.t(:editor)})")
  end
end

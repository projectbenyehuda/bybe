# frozen_string_literal: true

require 'rails_helper'

describe 'Ingestible visual art without author', :js, type: :system do
  let(:photographer) { create(:authority) }
  let!(:ingestible) do
    ias = [{ seqno: 1, authority_id: photographer.id, authority_name: photographer.name, role: 'photographer' }]
    create(:ingestible,
           markdown: "&&& Sunset\n\nA photo.",
           works_buffer: [{ title: 'Sunset', content: 'A photo.' }].to_json,
           works_buffer_updated_at: 1.minute.from_now,
           toc_buffer: "yes || Sunset || #{ias.to_json} || prose || he || ")
  end

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
    login_as_catalog_editor
  end

  it 'drops the missing-author warning once the text with a photographer is marked as visual art' do
    visit edit_ingestible_path(ingestible, tab: 'toc')
    expect(page).to have_css('#toc_div .lredbg', text: I18n.t('ingestible.author_missing'), wait: 5)

    within('#toc_div') { find('.toc-genre').select(I18n.t('genre_values.visual_art')) }

    # the selected *attribute* only appears once the TOC is re-rendered from the server, i.e. after the save
    expect(page).to have_css('#toc_div .toc-genre option[selected][value="visual_art"]', wait: 5)
    expect(page).to have_no_css('#toc_div .lredbg', text: I18n.t('ingestible.author_missing'))
    expect(ingestible.reload.decode_toc.first[3]).to eq 'visual_art'
  end
end

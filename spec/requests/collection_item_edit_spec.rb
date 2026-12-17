# frozen_string_literal: true

require 'rails_helper'

# The edit form for a collection item is loaded on demand into the #generalDlg dialog from the
# manage view. Only two kinds of items have such a form: a paratext (title + markdown) and a
# placeholder (title only); any other collection item must be refused.
#
# A collection item can be rendered more than once on a page (a collection the author is credited
# on in several roles is listed in each role's TOC section), so the update response targets the
# shared data-ci-id of the copies instead of a single element id.
RSpec.describe 'Collection item edit dialog', type: :request do
  before { login_as_catalog_editor }

  let(:collection) { create(:collection, title: 'Edited Collection', collection_type: :volume) }
  let!(:paratext) do
    create(:collection_item, collection: collection, paratext: true, markdown: 'original note',
                             alt_title: 'Original title', seqno: 1)
  end
  let!(:placeholder) do
    create(:collection_item, collection: collection, alt_title: 'Placeholder title', seqno: 2)
  end
  let(:page_html) { Nokogiri::HTML(response.body) }

  describe 'the manage view' do
    before { get collection_manage_path(collection) }

    it 'puts an Edit link before the Remove link of a paratext' do
      links = page_html.css("[data-ci-id='#{paratext.id}'] .editable a")

      expect(links.map(&:text)).to eq([I18n.t(:edit), I18n.t(:remove)])
      expect(links.first['href']).to eq(edit_collection_item_path(paratext))
      expect(links.first['onclick']).to include('openModal')
    end

    it 'puts an Edit link before the Remove link of a placeholder' do
      links = page_html.css("[data-ci-id='#{placeholder.id}'] .editable a")

      expect(links.map(&:text)).to eq([I18n.t(:edit), I18n.t(:remove)])
      expect(links.first['href']).to eq(edit_collection_item_path(placeholder))
    end
  end

  describe 'GET /collection_items/:id/edit' do
    it 'renders the title and the markdown field for a paratext' do
      get edit_collection_item_path(paratext)

      expect(response).to have_http_status(:ok)
      expect(page_html.at_css('input[name="collection_item[alt_title]"]')['value']).to eq('Original title')
      expect(page_html.at_css('textarea[name="collection_item[markdown]"]').text.strip).to eq('original note')
    end

    it 'renders only the title field for a placeholder' do
      get edit_collection_item_path(placeholder)

      expect(response).to have_http_status(:ok)
      expect(page_html.at_css('input[name="collection_item[alt_title]"]')['value']).to eq('Placeholder title')
      expect(page_html.at_css('textarea[name="collection_item[markdown]"]')).to be_nil
    end

    it 'rejects an item that is neither a paratext nor a placeholder' do
      item = create(:collection_item, collection: collection, item: create(:manifestation), seqno: 2)

      get edit_collection_item_path(item)

      expect(response).to have_http_status(:bad_request)
    end
  end

  describe 'PATCH /collection_items/:id' do
    it 'updates the paratext and returns a script that refreshes every copy of the item' do
      patch collection_item_path(paratext, format: :js),
            params: { collection_item: { alt_title: 'Updated title', markdown: 'updated note' } }

      expect(response).to have_http_status(:ok)
      expect(paratext.reload.alt_title).to eq('Updated title')
      expect(paratext.markdown).to eq('updated note')
      expect(response.body).to include(%($('[data-ci-id="#{paratext.id}"]')))
      expect(response.body).to include('Updated title', 'updated note')
    end

    it 'updates the title of a placeholder' do
      patch collection_item_path(placeholder, format: :js),
            params: { collection_item: { alt_title: 'Renamed placeholder' } }

      expect(response).to have_http_status(:ok)
      expect(placeholder.reload.alt_title).to eq('Renamed placeholder')
      expect(response.body).to include(%($('[data-ci-id="#{placeholder.id}"]')))
      expect(response.body).to include('Renamed placeholder')
    end
  end
end

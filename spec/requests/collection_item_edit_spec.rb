# frozen_string_literal: true

require 'rails_helper'

# Only a paratext and a placeholder have an edit form, and the manage view renders no Edit link for
# any other collection item, so the refusal is only reachable at the HTTP level.
RSpec.describe 'Collection item edit form', type: :request do
  before { login_as_catalog_editor }

  it 'refuses to render the form of an item that is neither a paratext nor a placeholder' do
    collection = create(:collection, title: 'Edited Collection', collection_type: :volume)
    item = create(:collection_item, collection: collection, item: create(:manifestation), seqno: 1)

    get edit_collection_item_path(item)

    expect(response).to have_http_status(:bad_request)
  end
end

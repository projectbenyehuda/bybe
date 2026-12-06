# frozen_string_literal: true

require 'rails_helper'

describe CollectionsIndex do
  describe 'index scope' do
    let(:with_published) { create(:collection, collection_type: :volume) }
    let(:with_unpublished_only) { create(:collection, collection_type: :volume) }
    let(:empty) { create(:collection, collection_type: :volume) }

    before do
      create(:collection_item, collection: with_published, item: create(:manifestation, status: :published))
      create(:collection_item, collection: with_unpublished_only,
                               item: create(:manifestation, status: :unpublished))
    end

    it 'indexes only collections holding at least one published manifestation' do
      expect { described_class.import(with_published, with_unpublished_only, empty) }
        .to update_index(described_class)
        .and_reindex(with_published)
        .and_delete(with_unpublished_only, empty)
    end
  end
end

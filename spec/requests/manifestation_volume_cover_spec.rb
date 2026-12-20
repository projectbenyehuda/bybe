# frozen_string_literal: true

require 'rails_helper'

# CollectionsController#show redirects a volume holding a single text to that text's page, so the
# volume's cover image (and caption) must be shown there, or it would be shown nowhere.
RSpec.describe 'Manifestation volume cover image', type: :request do
  let(:manifestation) { create(:manifestation) }
  let(:volume) { create(:collection, collection_type: :volume, cover_text: 'Cover by **Nahum Gutman**') }

  def attach_cover(collection)
    collection.cover_image.attach(io: Rails.root.join('spec/fixtures/files/test_image.jpg').open,
                                  filename: 'cover.jpg', content_type: 'image/jpeg')
  end

  describe 'GET /read/:id' do
    context 'when the manifestation is the only text of a volume with a cover image' do
      before do
        attach_cover(volume)
        create(:collection_item, collection: volume, item: manifestation)
      end

      it 'shows the cover image and its caption' do
        get manifestation_path(manifestation)

        expect(response).to be_successful
        expect(rendered).to have_css('.collection-cover-image-card img.collection-cover-image', visible: :all)
        expect(rendered).to have_css('.collection-cover-text strong', text: 'Nahum Gutman', visible: :all)
      end
    end

    context 'when the volume holds the manifestation through a series' do
      before do
        attach_cover(volume)
        series = create(:collection, collection_type: :series)
        create(:collection_item, collection: volume, item: series)
        create(:collection_item, collection: series, item: manifestation)
      end

      it 'shows the cover image' do
        get manifestation_path(manifestation)

        expect(rendered).to have_css('img.collection-cover-image', visible: :all)
      end
    end

    context 'when the volume has a cover image but no caption' do
      let(:volume) { create(:collection, collection_type: :volume, cover_text: nil) }

      before do
        attach_cover(volume)
        create(:collection_item, collection: volume, item: manifestation)
      end

      it 'shows the image without a caption' do
        get manifestation_path(manifestation)

        expect(rendered).to have_css('img.collection-cover-image', visible: :all)
        expect(rendered).to have_no_css('.collection-cover-text', visible: :all)
      end
    end

    context 'when the volume holds other texts as well' do
      before do
        attach_cover(volume)
        create(:collection_item, collection: volume, item: manifestation)
        create(:collection_item, collection: volume, item: create(:manifestation))
      end

      it 'does not show the cover, which belongs to the volume, not to one text' do
        get manifestation_path(manifestation)

        expect(response).to be_successful
        expect(rendered).to have_no_css('.collection-cover-image-card', visible: :all)
      end
    end

    context 'when the sole containing volume has no cover image' do
      before { create(:collection_item, collection: volume, item: manifestation) }

      it 'does not show a cover card' do
        get manifestation_path(manifestation)

        expect(response).to be_successful
        expect(rendered).to have_no_css('.collection-cover-image-card', visible: :all)
      end
    end
  end
end

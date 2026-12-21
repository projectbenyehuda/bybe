# frozen_string_literal: true

require 'rails_helper'

# Visiting a volume that holds a single text redirects to that text's page (CollectionsController#show),
# which must still show the volume's cover image and caption, as the volume page itself would.
RSpec.describe 'Cover image of a single-text volume', :js, type: :system do
  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
  end

  let!(:manifestation) do
    Chewy.strategy(:atomic) { create(:manifestation, status: :published, markdown: 'Some text body') }
  end

  let!(:volume) do
    Chewy.strategy(:atomic) do
      create(:collection, collection_type: :volume, cover_text: 'Cover by **Nahum Gutman**',
                          manifestations: [manifestation]).tap do |v|
        v.cover_image.attach(io: Rails.root.join('spec/fixtures/files/test_image.jpg').open,
                             filename: 'cover.jpg', content_type: 'image/jpeg')
        v.back_cover_image.attach(io: Rails.root.join('spec/fixtures/files/test_image.jpg').open,
                                  filename: 'back.jpg', content_type: 'image/jpeg')
      end
    end
  end

  it 'shows the volume cover and caption on the text page the volume redirects to' do
    visit collection_path(volume)

    expect(page).to have_current_path(manifestation_path(manifestation, parent_collection_id: volume.id))
    within('.collection-cover-image-card') do
      expect(page).to have_css('img.collection-cover-image[alt="' + volume.title + '"]', visible: :visible)
      expect(page).to have_css('.collection-cover-text strong', text: 'Nahum Gutman')
    end
  end

  it 'shows the volume back cover after the text on the page the volume redirects to' do
    visit collection_path(volume)

    expect(page).to have_current_path(manifestation_path(manifestation, parent_collection_id: volume.id))
    expect(page).to have_css('.proofable ~ .collection-back-cover-image-card img.collection-back-cover-image',
                             visible: :visible)
  end
end

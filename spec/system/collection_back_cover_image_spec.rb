# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Collection back cover image', :js, type: :system do
  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
  end

  let!(:collection) do
    Chewy.strategy(:atomic) do
      create(:collection, title: 'Back Cover Volume', collection_type: 'volume',
                          manifestations: create_list(:manifestation, 2))
    end
  end

  after do
    Chewy.massacre
  end

  it 'lets an editor upload a back cover, shows it on the collection page, and removes it' do
    login_as_catalog_editor
    visit collection_manage_path(collection)
    find('.editcolbutton').click

    within('#back_cover_image_section') do
      expect(page).to have_no_css('img')
      attach_file "back_cover_#{collection.id}_collection_back_cover_image",
                  Rails.root.join('spec/fixtures/files/test_image.jpg')
      click_button I18n.t(:upload_back_cover_image)
    end

    # the upload redirects back to the manage page, where the edit section starts hidden again
    expect(page).to have_css('#back_cover_image_section img', visible: :all)
    expect(collection.reload.back_cover_image).to be_attached
    expect(collection.cover_image).not_to be_attached

    visit collection_path(collection)
    expect(page).to have_css('.collection-back-cover-image-card img.collection-back-cover-image')
    expect(page).to have_no_css('.collection-cover-image-card')

    visit collection_manage_path(collection)
    find('.editcolbutton').click
    accept_confirm do
      within('#back_cover_image_section') { click_button I18n.t(:remove_back_cover_image) }
    end
    expect(page).to have_no_css('#back_cover_image_section img', visible: :all)
    expect(collection.reload.back_cover_image).not_to be_attached
  end
end

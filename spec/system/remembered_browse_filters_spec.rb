# frozen_string_literal: true

require 'rails_helper'

# GH #48: /works and /authors remember the filters and sort order last applied by each user / visitor
RSpec.describe 'Remembered browse filters', :js, type: :system do
  let(:tag) { create(:tag, name: 'sometag') }

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?

    Chewy.strategy(:atomic) do
      female = create(:authority, name: 'Tagged Author', gender: 'female')
      create(:tagging, tag: tag, taggable: female, status: :approved)
      create(:manifestation, title: 'Some Prose', genre: 'prose', author: female)
      create(:manifestation, title: 'Some Poem', genre: 'poetry', author: create(:authority, gender: 'male'))
    end
  end

  after do
    Chewy.massacre
  end

  it 'restores works filters on the next visit, until they are reset' do
    visit works_path
    find_by_id('genre_prose').click
    expect(page).to have_css('.filters .tag', count: 1)

    visit root_path
    visit works_path
    expect(page).to have_css('.filters .tag', count: 1)
    expect(page).to have_css('#genre_prose:checked')
    expect(page).to have_no_css('#browse_mainlist li', text: 'Some Poem')

    find('.reset').click
    expect(page).to have_no_css('.filters .tag')
    expect(page).to have_css('#browse_mainlist li', text: 'Some Poem')

    visit works_path
    expect(page).to have_css('#browse_mainlist li', text: 'Some Poem')
    expect(page).to have_no_css('.filters .tag')
  end

  it 'restores the sort order, also after resetting the filters' do
    visit works_path
    find_by_id('sort_by_dd').find('option[value=popularity_desc]').select_option
    expect(page).to have_css('#works_filters input[name=sort_by][value=popularity_desc]', visible: :all)
    find_by_id('genre_prose').click
    expect(page).to have_css('.filters .tag', count: 1)
    find('.reset').click
    expect(page).to have_no_css('.filters .tag')

    visit works_path
    expect(page).to have_css('#browse_mainlist li', count: 2)
    expect(find_by_id('sort_by_dd').value).to eq('popularity_desc')
  end

  # Otherwise, once remembered, a tag filter could never be got rid of
  describe 'authors tag filter' do
    before do
      visit authors_path(tag_ids: tag.id)
      find_by_id('gender_female').click
      page.assert_selector('.filters .tag', count: 2)

      visit authors_path
      page.assert_selector('.filters .tag', count: 2)
    end

    it 'can be removed by itself' do
      find('.filters .tag', text: 'sometag').find('.tag-x').click
      expect(page).to have_css('.filters .tag', count: 1)

      visit authors_path
      expect(page).to have_css('.filters .tag', count: 1)
      expect(page).to have_css('#gender_female:checked')
    end

    it 'is cleared by resetting the filters' do
      find('.reset').click
      expect(page).to have_no_css('.filters .tag')

      visit authors_path
      expect(page).to have_css('#browse_mainlist li')
      expect(page).to have_no_css('.filters .tag')
    end
  end
end

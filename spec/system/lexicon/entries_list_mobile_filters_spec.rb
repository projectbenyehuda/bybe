# frozen_string_literal: true

require 'rails_helper'

# Regression spec for GitHub issue #1679: below 992px the filters are collapsed behind a toggle
# above the list, but the toggle used to open them *below* the list, off screen.
describe 'Lexicon entries list filters on narrow screens', :js, :narrow_viewport, type: :system do
  let(:toggle) { find_by_id('lex-mobile-filter-toggle') }
  let(:show_label) { I18n.t('lexicon.entries.list.filters.show_filters') }
  let(:hide_label) { I18n.t('lexicon.entries.list.filters.hide_filters') }

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?

    create_list(:lex_entry, 15, :person, status: :published)
    resize_window(width, 844)
    visit lexicon_entries_list_path
  end

  def rect(id)
    page.evaluate_script("document.getElementById('#{id}').getBoundingClientRect().toJSON()")
  end

  # 390: phone; 900: the columns are stacked, but isMobile() is false
  [390, 900].each do |viewport_width|
    context "when the viewport is #{viewport_width}px wide" do
      let(:width) { viewport_width }

      it 'opens the filters between the toggle and the list, and closes them again' do
        expect(page).to have_css('#lex-filter-card', visible: :hidden)

        toggle.click
        expect(page).to have_css('#lex-mobile-filter-toggle[aria-expanded="true"]', text: hide_label)
        expect(page).to have_css('#lex-filter-card', visible: :visible)

        card = rect('lex-filter-card')
        expect(card['top']).to be >= rect('lex-mobile-filter-toggle')['bottom']
        expect(card['top']).to be < page.evaluate_script('window.innerHeight')
        expect(card['top']).to be < rect('list_results')['top']

        # Wait for the opening animation to end, so that the next click closes the panel
        expect(page).to have_no_css('#lex-filter-card[style*="overflow"]')
        expect(rect('lex-filter-card')['bottom']).to be <= rect('list_results')['top']

        toggle.click
        expect(page).to have_css('#lex-filter-card', visible: :hidden)
        expect(page).to have_css('#lex-mobile-filter-toggle[aria-expanded="false"]', text: show_label)
      end
    end
  end

  # Below 767px (isMobile() in application.js) the filters are not submitted as they change, so
  # without a submit button there was no way to apply them (by-6bwo).
  describe 'applying the filters' do
    let(:width) { 390 }
    let(:title) { 'Zebulun the Unique' }

    before do
      create(:lex_entry, :person, status: :published, title: title)
      visit lexicon_entries_list_path
    end

    def open_filters
      toggle.click
      expect(page).to have_css('#lex-filter-card', visible: :visible)
      expect(page).to have_no_css('#lex-filter-card[style*="overflow"]') # the animation has ended
    end

    def expect_filtered_list
      expect(page).to have_css('#browse_mainlist li', count: 1)
      expect(page).to have_css('#browse_mainlist li', text: title)
      expect(page).to have_css('#lex-filter-card', visible: :hidden)
      expect(page).to have_css('#lex-mobile-filter-toggle[aria-expanded="false"]', text: show_label)
      expect(page).to have_no_css('#PopupMask')
    end

    it 'applies them with the apply button, and brings the list back into view' do
      open_filters
      fill_in 'name_filter', with: title
      click_button I18n.t(:apply_mobile_filters)

      expect_filtered_list
      expect(rect('list_results')['top']).to be_between(0, page.evaluate_script('window.innerHeight'))

      # With a single result the page is barely scrollable, so the header stays in its tall form
      wait_for_scroll_to_settle
      expect_clear_of_header('#lex-mobile-filter-toggle')
    end

    it 'applies them when Enter is pressed in a field' do
      open_filters
      find_by_id('name_filter').send_keys(title, :enter)

      expect_filtered_list
    end

    it 'can apply them again after the filter panel was re-rendered' do
      open_filters
      fill_in 'name_filter', with: 'no such entry'
      click_button I18n.t(:apply_mobile_filters)
      expect(page).to have_no_css('#browse_mainlist li')
      expect(page).to have_css('#lex-filter-card', visible: :hidden)

      open_filters
      fill_in 'name_filter', with: title
      click_button I18n.t(:apply_mobile_filters)

      expect_filtered_list
    end

    it 'keeps the panel open when a field is invalid' do
      open_filters
      fill_in 'birth_year_from', with: '1850.5'
      click_button I18n.t(:apply_mobile_filters)

      expect(page).to have_css('#birth_year_from:invalid')
      expect(page).to have_css('#lex-mobile-filter-toggle[aria-expanded="true"]')
      expect(page).to have_no_css('#PopupMask')
    end
  end

  context 'when the columns are stacked but the filters apply by themselves' do
    let(:width) { 900 }

    it 'has no apply button, and still applies them as they change' do
      title = LexEntry.first.title
      toggle.click
      expect(page).to have_css('#name_filter', visible: :visible)
      expect(page).to have_css('#lex-apply-filters', visible: :hidden)

      fill_in 'name_filter', with: title

      expect(page).to have_css('.filters .tag', text: title)
    end
  end

  context 'when the viewport is wide' do
    let(:width) { 1400 }

    it 'shows the filters beside the list, without the toggle' do
      expect(page).to have_css('#lex-filter-card', visible: :visible)
      expect(page).to have_css('#lex-mobile-filter-toggle', visible: :hidden)

      # RTL: the filters are the right-hand column
      expect(rect('lex-filter-card')['left']).to be >= rect('list_results')['right'] - 1
    end
  end
end

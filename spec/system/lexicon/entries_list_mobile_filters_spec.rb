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

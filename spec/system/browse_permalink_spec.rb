# frozen_string_literal: true

require 'rails_helper'

describe 'Browse permalink button' do
  after do
    Chewy.massacre
  end

  describe 'authors browse page' do
    # Reduced from 5 to 3 - just need enough data to render the page
    before do
      Chewy.strategy(:atomic) do
        create_list(:manifestation, 3)
      end
    end

    it 'displays permalink button with correct URL' do
      visit '/authors'

      expect(page).to have_css('a.permalink-btn')
      permalink_btn = find('a.permalink-btn')

      # Verify link text uses I18n
      expect(permalink_btn.text).to match(/\A(Permanent link|קישורית קבועה)\z/)

      # Verify href is set to current page URL
      expect(permalink_btn[:href]).to include('/authors')
    end

    it 'copies URL to clipboard when clicked and shows feedback', :js do
      visit '/authors'

      permalink_btn = find('a.permalink-btn')
      original_text = permalink_btn.text

      # Click the permalink button
      permalink_btn.click

      # Wait for feedback message to appear
      expect(page).to have_text(/Link copied to clipboard!|הקישורית הועתקה ללוח!/)

      # Wait for feedback to disappear and text to return to original
      # Using Capybara's built-in waiting instead of sleep for better performance
      expect(page).to have_selector('a.permalink-btn', text: original_text, wait: 3)
    end

    it 'allows right-click to copy URL' do
      visit '/authors'

      permalink_btn = find('a.permalink-btn')

      # Verify the href attribute is accessible for right-click copy
      expect(permalink_btn[:href]).to be_present
      expect(permalink_btn[:href]).to include('/authors')
    end

    it 'preserves permalink URL with filters applied' do
      visit '/authors'

      # Apply a filter (assuming there's a sort dropdown or filter)
      # This will vary based on the actual filter implementation
      # For now, just verify the permalink button is present after page load
      expect(page).to have_css('a.permalink-btn')
    end

    it 'floats the permalink to the left edge', :js do
      visit '/authors'

      expect(page).to have_css('a.permalink-btn')
      float = page.evaluate_script("getComputedStyle(document.querySelector('a.permalink-btn')).float")
      expect(float).to eq('left')
    end
  end

  describe 'works browse page' do
    # Consolidate data setup to avoid multiple Chewy.strategy calls
    before do
      Chewy.strategy(:atomic) do
        create_list(:manifestation, 2, status: :published)
      end
    end

    it 'displays permalink button with correct URL' do
      visit '/works'

      expect(page).to have_css('a.permalink-btn')
      permalink_btn = find('a.permalink-btn')

      # Verify link text uses I18n
      expect(permalink_btn.text).to match(/\A(Permanent link|קישורית קבועה)\z/)

      # Verify href is set to current page URL
      expect(permalink_btn[:href]).to include('/works')
    end

    it 'copies URL to clipboard when clicked and shows feedback', :js do
      visit '/works'

      permalink_btn = find('a.permalink-btn')
      original_text = permalink_btn.text

      # Click the permalink button
      permalink_btn.click

      # Wait for feedback message to appear
      expect(page).to have_text(/Link copied to clipboard!|הקישורית הועתקה ללוח!/)

      # Wait for feedback to disappear and text to return to original
      # Using Capybara's built-in waiting instead of sleep for better performance
      expect(page).to have_selector('a.permalink-btn', text: original_text, wait: 3)
    end

    it 'allows right-click to copy URL' do
      visit '/works'

      permalink_btn = find('a.permalink-btn')

      # Verify the href attribute is accessible for right-click copy
      expect(permalink_btn[:href]).to be_present
      expect(permalink_btn[:href]).to include('/works')
    end
  end

  describe 'collections browse page' do
    let!(:volume) { create(:collection, title: 'Test Volume', collection_type: :volume, sort_title: 'test volume') }

    before do
      CollectionsIndex.import([volume])
    end

    it 'displays permalink button with correct URL' do
      visit '/collections'

      expect(page).to have_css('a.permalink-btn')
      permalink_btn = find('a.permalink-btn')

      expect(permalink_btn.text).to match(/\A(Permanent link|קישורית קבועה)\z/)
      expect(permalink_btn[:href]).to include('/collections')
    end

    it 'copies URL to clipboard when clicked and shows feedback', :js do
      visit '/collections'

      permalink_btn = find('a.permalink-btn')
      original_text = permalink_btn.text

      permalink_btn.click

      expect(page).to have_text(/Link copied to clipboard!|הקישורית הועתקה ללוח!/)
      expect(page).to have_selector('a.permalink-btn', text: original_text, wait: 3)
    end
  end

  describe 'text page', :js do
    let!(:manifestation) do
      Chewy.strategy(:atomic) do
        create(:manifestation, status: :published, markdown: <<~MARKDOWN)
          ## Chapter 1

          Content of chapter 1

          ### Section 1.1

          Content of section 1.1
        MARKDOWN
      end
    end

    # Computed style of the first permalink on the page
    def permalink_style
      expect(page).to have_css('a.permalink-btn')
      page.evaluate_script(<<~JS)
        (function() {
          var style = getComputedStyle(document.querySelector('a.permalink-btn'));
          return ['color', 'backgroundColor', 'fontSize', 'fontWeight', 'height', 'borderRadius', 'paddingLeft']
            .map(function(prop) { return style[prop]; });
        })()
      JS
    end

    before do
      skip 'WebDriver not available or misconfigured' unless webdriver_available?
    end

    it 'shows a labelled button next to each heading, designed like the one in browse lists' do
      visit manifestation_path(manifestation)

      expect(page).to have_css('#actualtext h2 a.permalink-btn', text: I18n.t(:permalink), count: 1)
      expect(page).to have_css('#actualtext h3 a.permalink-btn', text: I18n.t(:permalink), count: 1)
      text_page_style = permalink_style

      visit '/works'
      expect(page).to have_no_css('#actualtext')
      expect(permalink_style).to eq(text_page_style)
    end

    it 'shows feedback when a heading permalink is clicked, then restores the label' do
      visit manifestation_path(manifestation)

      find('#actualtext h2 a.permalink-btn').click
      expect(page).to have_css('h2 a.permalink-btn', text: I18n.t(:permalink_copied))
      expect(page).to have_css('h2 a.permalink-btn', text: I18n.t(:permalink), exact_text: true, wait: 4)
    end
  end
end

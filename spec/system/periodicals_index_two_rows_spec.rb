# frozen_string_literal: true

require 'rails_helper'

# The periodicals index shows only two rows of covers (however many fit per row at the current
# width), with a button that expands the grid to show all periodicals.
describe 'Periodicals index two-row cover grid', :js, type: :system do
  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
  end

  def create_periodicals(count)
    count.times do |n|
      periodical = create(:collection, collection_type: :periodical, title: format('Periodical %02d', n))
      issue = create(:collection, collection_type: :periodical_issue)
      create(:collection_item, collection: issue, seqno: 1, item: create(:manifestation, status: :published))
      create(:collection_item, collection: periodical, item: issue, seqno: 1)
    end
  end

  def visible_row_count
    page.evaluate_script(<<~JS)
      (function() {
        var tops = Array.from(document.querySelectorAll('#periodicals-covers .slide'))
          .filter(function(s) { return s.offsetParent !== null; })
          .map(function(s) { return s.offsetTop; });
        return new Set(tops).size;
      })()
    JS
  end

  context 'with more periodicals than fit in two rows' do
    before { create_periodicals(25) }

    it 'shows two rows and expands to all of them on desktop' do
      resize_window(1400, 900)
      visit periodicals_index_path
      expect(page).to have_css('#periodicals-view-all', visible: :visible)
      expect(page).to have_css('#periodicals-covers .slide', visible: :hidden, minimum: 1)
      expect(visible_row_count).to eq(2)

      find_by_id('periodicals-view-all').click
      expect(page).to have_css('#periodicals-covers .slide', visible: :visible, count: 25)
      expect(page).to have_no_css('#periodicals-view-all', visible: :visible)
      expect(visible_row_count).to be > 2
    end

    it 'shows two rows on a narrow viewport', :narrow_viewport do
      resize_window(390, 844)
      visit periodicals_index_path
      expect(page).to have_css('#periodicals-view-all', visible: :visible)
      expect(page).to have_css('#periodicals-covers .slide', visible: :hidden, minimum: 1)
      expect(visible_row_count).to eq(2)
    end

    it 'recomputes the two rows when the window is resized' do
      resize_window(1400, 900)
      visit periodicals_index_path
      expect(page).to have_css('#periodicals-view-all', visible: :visible)
      wide_count = all('#periodicals-covers .slide', visible: :visible).size

      resize_window(800, 900)
      expect(page).to have_no_css('#periodicals-covers .slide', visible: :visible, count: wide_count)
      expect(visible_row_count).to eq(2)
    end
  end

  context 'when all periodicals fit in two rows' do
    before { create_periodicals(2) }

    it 'shows all of them without an expand button' do
      resize_window(1400, 900)
      visit periodicals_index_path
      expect(page).to have_css('#periodicals-covers .slide', visible: :visible, count: 2)
      expect(page).to have_no_css('#periodicals-view-all', visible: :visible)
    end
  end
end

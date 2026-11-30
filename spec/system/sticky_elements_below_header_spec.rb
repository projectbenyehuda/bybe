# frozen_string_literal: true

require 'rails_helper'

# Page elements that stick to the top of the window as the page scrolls (or are pinned there) must
# do so just below the site header, not behind it. Each currently derives its offset from the
# header on its own (a hardcoded top, or a CSS variable measured by its own script); epic by-8uc4
# replaces that with a single, shared header-height variable and must keep all of them in place.
RSpec.describe 'Sticky page elements stay below the site header', :js, :narrow_viewport, type: :system do
  # How far below the header a stuck element may sit (the designs leave a small gap).
  let(:max_sticky_gap) { 40 }

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
  end

  after do
    resize_window(1400, 900)
    Chewy.massacre
  end

  def scroll_down
    page.execute_script("document.body.style.paddingBottom = window.innerHeight + 'px'")
    scroll_and_settle(600)
    expect(page).to have_css('header.scrolled')
  end

  describe 'on an author page' do
    let(:author) { create(:authority, name: 'Sticky Author') }

    before do
      Chewy.strategy(:atomic) do
        volume = create(:collection, title: 'Sticky Volume', collection_type: :volume)
        create_list(:manifestation, 10, status: :published).each_with_index do |manifestation, i|
          create(:collection_item, collection: volume, item: manifestation, seqno: i + 1)
        end
        create(:involved_authority, authority: author, item: volume, role: 'author')
      end
    end

    [[1400, 900, 'desktop'], [400, 800, 'phone']].each do |width, height, label|
      it "keeps the TOC action bar and the navbar column just below the header (#{label})" do
        resize_window(width, height)
        visit authority_path(author)
        expect(page).to have_css('.sticky-fold', visible: :visible)
        scroll_down

        aggregate_failures do
          expect_clear_of_header('.sticky-fold', max_gap: max_sticky_gap)
          expect_clear_of_header('.author-side-nav-col', max_gap: max_sticky_gap)
        end
      end
    end

    it 'opens the mobile filter sheet just below the header' do
      resize_window(375, 812)
      visit authority_path(author)
      find('#mobile_filter_btn').click
      expect(page).to have_css('#toc_filters_pane.pane-visible', visible: :visible)

      expect_clear_of_header('#toc_filters_pane', max_gap: max_sticky_gap)
    end

    it 'opens the mobile filter sheet just below the header when the page was scrolled' do
      pending 'by-8uc4.3: the sheet keeps the compact header height after opening it scrolls back to the top'
      resize_window(375, 812)
      visit authority_path(author)
      scroll_down
      find('#mobile_filter_btn').click
      expect(page).to have_css('#toc_filters_pane.pane-visible', visible: :visible)
      wait_for_scroll_to_settle

      expect_clear_of_header('#toc_filters_pane', max_gap: max_sticky_gap)
    end
  end

  describe 'on the whatsnew page' do
    before do
      Chewy.strategy(:atomic) do
        manifestation = create(:manifestation, status: :published, created_at: 1.week.ago)
        create(:involved_authority, authority: create(:authority, created_at: 2.weeks.ago),
                                    item: manifestation.expression.work, role: 'author')
      end
    end

    [[1400, 900, 'desktop'], [400, 800, 'phone']].each do |width, height, label|
      it "keeps the section navbar just below the header (#{label})" do
        pending 'by-8uc4.3: below 768px the navbar sticks at top: 0, behind the header' if label == 'phone'
        resize_window(width, height)
        visit whatsnew_path
        expect(page).to have_css('.whatsnew-sticky-nav', visible: :visible)
        # A sticky element only sticks within its container: make the navbar's column outlast the scroll.
        page.execute_script("document.querySelector('.whatsnew-nav').parentElement.style.minHeight = '3000px'")
        scroll_down

        expect_clear_of_header('.whatsnew-sticky-nav', max_gap: max_sticky_gap)
      end
    end
  end
end

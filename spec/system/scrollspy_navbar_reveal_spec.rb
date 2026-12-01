# frozen_string_literal: true

require 'rails_helper'

# A navbar that highlights the section being read (scrollspy) can be taller -- or, on phones, wider --
# than the box it scrolls in. As the reader scrolls the page, the highlighted item must be scrolled
# into view within that box (navbar_reveal.js); it used to move out of sight. (The author page's own
# navbar is covered by author_navbar_scrollspy_spec; whatsnew's navbar fits its box even on phones.)
RSpec.describe 'Scrollspy navbars keep the highlighted item in view', :js, :narrow_viewport, type: :system do
  let(:paragraph) { (['פסקה ארוכה דיה כדי שאפשר יהיה לגלול את העמוד הרבה מטה.'] * 6).join(' ') }

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
  end

  after do
    resize_window(1400, 900)
    Chewy.massacre
  end

  # Whether the active link lies within the part of its scrolling box that is on screen.
  def active_link_in_view?(nav_selector)
    page.evaluate_script(<<~JS, nav_selector)
      (function(nav) {
        var link = document.querySelector(nav + ' .nav-link.active');
        if (!link) { return 'no active link'; }
        var box = link.parentElement;
        while (box && box !== document.body) {
          var style = getComputedStyle(box);
          if (/(auto|scroll)/.test(style.overflowY + style.overflowX) &&
              (box.scrollHeight > box.clientHeight + 1 || box.scrollWidth > box.clientWidth + 1)) { break; }
          box = box.parentElement;
        }
        var b = box.getBoundingClientRect(), l = link.getBoundingClientRect();
        var top = Math.max(b.top, 0), bottom = Math.min(b.bottom, innerHeight);
        return l.top >= top - 1 && l.bottom <= bottom + 1 && l.left >= b.left - 1 && l.right <= b.right + 1;
      })(arguments[0])
    JS
  end

  def navbar_overflows?(box_selector)
    page.evaluate_script(<<~JS, box_selector)
      (function(el) { return el.scrollHeight > el.clientHeight + 1 || el.scrollWidth > el.clientWidth + 1; })(document.querySelector(arguments[0]))
    JS
  end

  # Scrolls the page to the element with the id, the way a navbar click does, and waits for the
  # scrollspy to highlight its link.
  def read(nav_selector, target_id)
    page.execute_script('document.getElementById(arguments[0]).scrollIntoView()', target_id)
    wait_for_scroll_to_settle
    expect(page).to have_css("#{nav_selector} .nav-link.active[href='##{target_id}']")
  end

  shared_examples 'a navbar following the scroll' do |nav_selector, box_selector|
    it 'scrolls the highlighted item into view, down the page and back up' do
      visit path
      page.execute_script("document.body.style.paddingBottom = window.innerHeight + 'px'")
      expect(navbar_overflows?(box_selector)).to be(true), 'the navbar must overflow its box for this test'
      hrefs = all("#{nav_selector} .nav-link", visible: :all).map { |link| link[:href].split('#').last }

      [hrefs.last, hrefs[hrefs.size / 2], hrefs.first].each do |target_id|
        read(nav_selector, target_id)
        expect(active_link_in_view?(nav_selector)).to be(true), "the link to ##{target_id} is out of view"
      end
    end
  end

  describe 'on a collection page with a long table of contents' do
    let(:path) do
      collection = Chewy.strategy(:atomic) do
        create(:collection, collection_type: :volume, title: 'Long Volume').tap do |coll|
          30.times do |n|
            item = create(:manifestation, status: :published, title: "Item #{n + 1}", markdown: paragraph)
            coll.collection_items.create!(item: item, seqno: n + 1)
          end
        end
      end
      collection_path(collection)
    end

    it_behaves_like 'a navbar following the scroll', '#chapternav', '#chapter-nav'
  end

  describe 'on a work page with many chapters' do
    let(:path) do
      markdown = (1..30).map { |n| "## Chapter #{n}\n\n#{paragraph}" }.join("\n\n")
      manifestation = Chewy.strategy(:atomic) do
        create(:manifestation, status: :published, title: 'Long Work', markdown: markdown).tap do |m|
          m.recalc_heading_lines
          m.save!
        end
      end
      manifestation_path(manifestation)
    end

    it_behaves_like 'a navbar following the scroll', '#chapternav', '#chapter-nav'
  end
end

# frozen_string_literal: true

require 'rails_helper'

# Issue #1783: scrolling the author page must move the in-page navbar's highlight
# (.selected) to the section being read, not only clicking a navbar item.
describe 'Author navbar scrollspy', :js, type: :system do
  # One volume per role, each involving the author on the collection level, so the
  # navbar gets one scrollable section per role, each in its own role group. Roles
  # are chosen to avoid 'editor', whose volumes render collapsed (and so are short).
  let(:roles) { %w(author illustrator translator) }
  let(:author) { create(:authority, name: 'Scrollspy Author') }
  # The author role also gets a series of two volumes, listed (nested) in the
  # navbar under the author section, to exercise tracking inside a section.
  let(:series) { create(:collection, title: 'Scrollspy Series', collection_type: :volume_series) }
  let(:series_volumes) do
    Array.new(2) do |n|
      create_volume("Series volume #{n + 1}").tap do |volume|
        create(:collection_item, collection: series, item: volume, seqno: n + 1)
      end
    end
  end

  # A volume holding enough works to be taller than the (short) window.
  def create_volume(title)
    volume = create(:collection, title: title, collection_type: :volume)
    create_list(:manifestation, 10, status: :published).each_with_index do |manifestation, i|
      create(:collection_item, collection: volume, item: manifestation, seqno: i + 1)
    end
    volume
  end

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?

    Chewy.strategy(:atomic) do
      roles.each do |role|
        create(:involved_authority, authority: author, item: create_volume("Volume #{role}"), role: role)
      end
      create(:involved_authority, authority: author, item: series, role: 'author')
      series_volumes
    end

    # A short window, so every section is taller than the viewport and can be
    # scrolled up to where a navbar click would leave it.
    resize_window(1400, 600)
    visit authority_path(author)
    # wait for the page (and with it the navbar's script) to be in place
    find('.book-nav-full', visible: :visible)
    find('#browse_mainlist')
  end

  after { Chewy.massacre }

  # Scrolls the page so the given section sits where clicking its navbar item
  # leaves it (120px below the author header). Done twice, a couple of frames
  # apart, since the header shrinks once the page scrolls. Returns whether the
  # page could actually scroll that far (sections near the bottom may not).
  def scroll_section_to_reading_position(selector)
    page.evaluate_async_script(<<~JS, selector)
      var selector = arguments[0], done = arguments[arguments.length - 1];
      function desired() {
        return Math.round($(selector).offset().top - ($('#header-author').outerHeight() || 0) - 120);
      }
      window.scrollTo(0, desired());
      requestAnimationFrame(function() {
        requestAnimationFrame(function() {
          window.scrollTo(0, desired());
          requestAnimationFrame(function() {
            done(Math.abs(Math.round(window.pageYOffset) - desired()) <= 1);
          });
        });
      });
    JS
  end

  def selected_item_selector(scroll_target)
    ".book-nav-full .book-type.selected .truncate[data-scroll-target='#{scroll_target}']"
  end

  def spy_targets
    all('.book-nav-full .book-type .truncate[data-scroll-target]', visible: :all).pluck('data-scroll-target')
  end

  it 'renders one navbar section per role, each with a scroll target in the TOC' do
    expect(spy_targets).to eq(roles.map { |role| "#works-#{role}-collection-level" })
    spy_targets.each { |target| expect(page).to have_css(target) }
  end

  it 'highlights the first section on load' do
    expect(page).to have_css(selected_item_selector(spy_targets.first))
    expect(page).to have_css('.book-nav-full .book-type.selected', count: 1)
  end

  it 'moves the highlight to each section as the page is scrolled down and back up' do
    targets = spy_targets
    reachable = targets.select { |target| scroll_section_to_reading_position(target) }
    expect(reachable.size).to be >= 2, "only #{reachable.inspect} of #{targets.inspect} could be scrolled into place"

    (reachable + reachable.reverse).each do |target|
      scroll_section_to_reading_position(target)

      expect(page).to have_css(selected_item_selector(target))
      expect(page).to have_css('.book-nav-full .book-type.selected', count: 1)
      # the role group containing the section is highlighted too, and only it
      group = find(selected_item_selector(target)).ancestor('.nav-book-group')
      expect(group).to match_css('.selected')
      expect(page).to have_css('.book-nav-full .nav-book-group.selected', count: 1)
    end
  end

  it 'highlights the last section once the page is scrolled to the bottom' do
    page.scroll_to(:bottom)

    expect(page).to have_css(selected_item_selector(spy_targets.last))
    expect(page).to have_css('.book-nav-full .book-type.selected', count: 1)
  end

  it 'returns the highlight to the first section when scrolled back to the top' do
    page.scroll_to(:bottom)
    expect(page).to have_css(selected_item_selector(spy_targets.last))

    page.scroll_to(:top)

    expect(page).to have_css(selected_item_selector(spy_targets.first))
    expect(page).to have_css('.book-nav-full .book-type.selected', count: 1)
  end

  it 'keeps following the scroll after a navbar item was clicked' do
    # Triggered through jQuery: what matters here is the navbar's own click handler,
    # and at this window height the sticky navbar may not fit for a native click.
    page.execute_script('$(arguments[0]).click()',
                        ".book-nav-full .truncate[data-scroll-target='#{spy_targets.last}']")
    # The click scrolls (animated, after the navbar collapse animation) down to the
    # section; let that finish so it does not fight the scroll back up below.
    wait_until_scrolled
    page.document.synchronize(Capybara.default_max_wait_time, errors: [Capybara::ExpectationNotMet]) do
      raise Capybara::ExpectationNotMet, 'scroll animation still running' if page.evaluate_script(
        "$('html, body').is(':animated')"
      )
    end
    expect(page).to have_css(selected_item_selector(spy_targets.last))

    page.scroll_to(:top)

    expect(page).to have_css(selected_item_selector(spy_targets.first))
    expect(page).to have_css('.book-nav-full .book-type.selected', count: 1)
  end

  # Below 992px only the thin navbar shows; the full one is hidden (so not synced on
  # scroll) until the reader expands it, at which point it must catch up.
  it 'highlights the current section when the mobile navbar is expanded' do
    resize_window(800, 600)
    find('.book-nav-thin', visible: :visible)
    expect(page).to have_css('.book-nav-full', visible: :hidden)

    targets = spy_targets
    target = targets.drop(1).find { |t| scroll_section_to_reading_position(t) }
    expect(target).not_to be_nil, "none of #{targets.drop(1).inspect} could be scrolled into place"
    scroll_section_to_reading_position(target)

    page.execute_script("$('.book-nav-thin .horizontal-collapse-expand').click()")

    expect(page).to have_css('.book-nav-full.mobile-expanded', visible: :visible)
    expect(page).to have_css(selected_item_selector(target))
    expect(page).to have_css('.book-nav-full .book-type.selected', count: 1)
  end

  describe 'collections inside an expanded section' do
    def selected_chapter_selector(collection)
      ".book-nav-full .nav-link-chapter.selected[data-scroll-target='#cwrapper_author_collection_#{collection.id}']"
    end

    it 'highlights the innermost collection being read, within its section' do
      series_volumes.each do |volume|
        expect(scroll_section_to_reading_position("#cwrapper_author_collection_#{volume.id}")).to be(true)

        # the volume, not the series containing it
        expect(page).to have_css(selected_chapter_selector(volume))
        expect(page).to have_css('.book-nav-full .nav-link-chapter.selected', count: 1)
        expect(page).to have_css(selected_item_selector('#works-author-collection-level'))
      end
    end

    # Issue #1866: in the gap between two collections' TOC blocks, the one above
    # stays highlighted until the next one crosses the line.
    it 'keeps the previous collection highlighted in the gap before the next one' do
      first, second = series_volumes.map { |volume| "#cwrapper_author_collection_#{volume.id}" }
      gap = page.evaluate_async_script(<<~JS, first, second)
        var first = arguments[0], second = arguments[1], done = arguments[arguments.length - 1];
        // Puts the middle of the gap on the scrollspy line (see syncNavWithScroll),
        // twice, as the header shrinks once the page scrolls.
        function place() {
          var bottom = document.querySelector(first).getBoundingClientRect().bottom;
          var top = document.querySelector(second).getBoundingClientRect().top;
          var line = ($('#header-author').outerHeight() || 0) + 180;
          window.scrollBy(0, (bottom + top) / 2 - line);
          return top - bottom;
        }
        place();
        requestAnimationFrame(function() {
          requestAnimationFrame(function() {
            var size = place();
            requestAnimationFrame(function() { done(size); });
          });
        });
      JS
      expect(gap).to be > 2, 'no gap between the volumes; nothing to test'

      expect(page).to have_css(selected_chapter_selector(series_volumes.first))
      expect(page).to have_css('.book-nav-full .nav-link-chapter.selected', count: 1)
    end

    it 'moves the collection highlight away when scrolling to another section' do
      volume = series_volumes.first
      scroll_section_to_reading_position("#cwrapper_author_collection_#{volume.id}")
      expect(page).to have_css(selected_chapter_selector(volume))

      page.scroll_to(:top)
      expect(page).to have_no_css(selected_chapter_selector(volume))
    end

    it 'ignores the collections of a collapsed section, and tracks them again once expanded' do
      volume = series_volumes.first
      scroll_section_to_reading_position("#cwrapper_author_collection_#{volume.id}")
      expect(page).to have_css(selected_chapter_selector(volume))

      page.execute_script("$('#collection-author-collapse').collapse('hide')")
      expect(page).to have_css('#collection-author-collapse', visible: :hidden)
      expect(page).to have_no_css('.book-nav-full .nav-link-chapter.selected', visible: :all)
      # the section itself is still the one being read
      expect(page).to have_css(selected_item_selector('#works-author-collection-level'))

      page.execute_script("$('#collection-author-collapse').collapse('show')")
      expect(page).to have_css(selected_chapter_selector(volume))
    end
  end

  describe 'keeping the highlight in view in a navbar taller than its column' do
    # The navbar scrolls within its (sticky, viewport-high) column; in a window this
    # short it cannot fit, so items further down are clipped until it is scrolled.
    before { resize_window(1400, 400) }

    def navbar_column_js(expression)
      page.evaluate_script("(function(box) { return #{expression}; })(document.querySelector('.author-side-nav-col'))")
    end

    # Whether the most specific highlighted navbar item lies within the navbar column's visible part.
    def highlight_in_navbar_view?
      navbar_column_js(<<~JS.squish)
        (function(sel) {
          if (!sel) { return false; }
          var b = box.getBoundingClientRect(), r = sel.getBoundingClientRect();
          return r.top >= b.top && r.bottom <= b.bottom;
        })(document.querySelector('.book-nav-full .nav-link-chapter.selected') ||
           document.querySelector('.book-nav-full .book-type.selected'))
      JS
    end

    def expect_highlight_in_navbar_view
      page.document.synchronize(Capybara.default_max_wait_time, errors: [Capybara::ExpectationNotMet]) do
        raise Capybara::ExpectationNotMet, 'highlighted navbar item is clipped' unless highlight_in_navbar_view?
      end
    end

    it 'scrolls the navbar along with the highlight, down and back up' do
      overflowing = navbar_column_js('box.scrollHeight > box.clientHeight')
      expect(overflowing).to be(true), 'navbar fits its column at this window size; nothing to test'

      page.scroll_to(:bottom)
      expect(page).to have_css(selected_item_selector(spy_targets.last))
      expect_highlight_in_navbar_view
      expect(navbar_column_js('box.scrollTop')).to be > 0

      page.scroll_to(:top)
      expect(page).to have_css(selected_item_selector(spy_targets.first))
      expect_highlight_in_navbar_view
    end

    # Issue #1866: the column hangs below the fixed header, but its max-height
    # assumes a fixed header height, so with a taller header (e.g. before the page
    # scrolls) it reaches below the window. The highlight must then be brought into
    # the window, not merely into the column. Simulated here by a taller max-height.
    it 'keeps the highlight inside the window when the column extends below it' do
      page.execute_script(
        "document.querySelector('.author-side-nav-col').style.setProperty('max-height', 'calc(100vh - 40px)')"
      )
      # past the point where the header shrinks, moving the column up with it
      page.execute_script('window.scrollTo(0, 150)')
      expect(page).to have_css('body.scrolled')
      expect(page).to have_css(selected_item_selector(spy_targets.first))
      target = spy_targets[1]
      # Scroll the column so the item about to be highlighted -- the collection the
      # target section opens with -- sits just below the window, yet within the
      # column's box (which only clipping to the window catches).
      inside_box_below_window = navbar_column_js(<<~JS.squish)
        (function(item) {
          box.scrollTop += item.getBoundingClientRect().top - (window.innerHeight + 10);
          var b = box.getBoundingClientRect(), r = item.getBoundingClientRect();
          return r.top > window.innerHeight && r.bottom < b.bottom - 24;
        })($(".book-nav-full .truncate[data-scroll-target='#{target}']")
             .closest('.book-type').next('ul').find('.nav-link-chapter').get(0))
      JS
      expect(inside_box_below_window).to be(true), 'could not place the item below the window inside the column'

      expect(scroll_section_to_reading_position(target)).to be(true)
      expect(page).to have_css(selected_item_selector(target))
      expect(page).to have_css('.book-nav-full .nav-link-chapter.selected')
      page.document.synchronize(Capybara.default_max_wait_time, errors: [Capybara::ExpectationNotMet]) do
        in_window = page.evaluate_script(<<~JS.squish)
          document.querySelector('.book-nav-full .nav-link-chapter.selected').getBoundingClientRect().bottom <=
            document.documentElement.clientHeight
        JS
        raise Capybara::ExpectationNotMet, 'highlighted navbar item is below the window' unless in_window
      end
    end
  end
end

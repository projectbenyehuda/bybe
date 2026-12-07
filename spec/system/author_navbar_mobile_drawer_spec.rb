# frozen_string_literal: true

require 'rails_helper'

# GH #1862: on mobile, expanding the author page's in-page navbar used to open it as a box floating
# 50px in from the right edge, only as tall as its content, over a dimmed page -- a centered
# lightbox. It should instead open like the main mobile menu (#mySidenav): a drawer docked to the
# right edge of the screen, running from the page header down to the bottom of the viewport.
RSpec.describe 'Author page mobile navbar drawer', :js, :narrow_viewport, type: :system do
  let!(:author) { create(:authority, name: 'Test Author') }
  let!(:collection) { create(:collection, title: 'Test Collection', collection_type: :volume) }

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
    manifestation = Chewy.strategy(:atomic) do
      create(:manifestation, title: 'Test Work', status: :published, author: author)
    end
    create(:involved_authority, authority: author, item: collection, role: 'editor')
    create(:collection_item, collection: collection, item: manifestation)
    resize_window(375, 667)
  end

  after { Chewy.massacre }

  # Geometry of the expanded navbar, polled until it has finished sliding in: Capybara's matchers
  # cannot express a position, and reading it mid-animation would see it partly off-screen.
  def settled_drawer_geometry
    page.document.synchronize(Capybara.default_max_wait_time, errors: [Capybara::ExpectationNotMet]) do
      geometry = page.evaluate_script(<<~JS)
        (function() {
          var nav = document.querySelector('.book-nav-full.mobile-expanded');
          var r = nav.getBoundingClientRect();
          return { right: r.right, top: r.top, bottom: r.bottom,
                   viewportRight: document.documentElement.clientWidth,
                   viewportHeight: window.innerHeight,
                   animating: nav.getAnimations().length > 0 };
        })()
      JS
      raise Capybara::ExpectationNotMet, 'navbar is still sliding in' if geometry['animating']

      geometry
    end
  end

  def expand_navbar
    visit authority_path(author)
    find('.book-nav-thin .horizontal-collapse-expand').click
    expect(page).to have_css('.book-nav-full.mobile-expanded', visible: :visible)
  end

  it 'docks the expanded navbar to the right edge of the screen' do
    expand_navbar
    geometry = settled_drawer_geometry

    expect(geometry['right']).to be_within(1).of(geometry['viewportRight'])
  end

  it 'runs the expanded navbar from below the page header to the bottom of the viewport' do
    expand_navbar
    geometry = settled_drawer_geometry

    expect(geometry['top']).to be_within(1).of(header_bottom)
    expect(geometry['bottom']).to be_within(1).of(geometry['viewportHeight'])
  end

  it 'opens the drawer without sliding it in when the user prefers reduced motion' do
    page.driver.browser.execute_cdp(
      'Emulation.setEmulatedMedia', features: [{ name: 'prefers-reduced-motion', value: 'reduce' }]
    )
    expand_navbar

    animation_name = page.evaluate_script(
      "getComputedStyle(document.querySelector('.book-nav-full.mobile-expanded')).animationName"
    )
    expect(animation_name).to eq('none')
  end

  it 'does not dim the page behind the expanded navbar, but still closes when tapping outside it' do
    expand_navbar
    expect(page).to have_css('.mobile-navbar-backdrop.active', visible: :visible)

    backdrop_color = page.evaluate_script(
      "getComputedStyle(document.querySelector('.mobile-navbar-backdrop.active')).backgroundColor"
    )
    expect(backdrop_color).to eq('rgba(0, 0, 0, 0)')

    # Tap the strip of page left uncovered by the drawer (on its left, in this RTL layout).
    page.driver.browser.action.move_to_location(20, 400).click.perform
    expect(page).to have_no_css('.book-nav-full.mobile-expanded')
    expect(page).to have_css('.book-nav-thin', visible: :visible)
  end

  # Expanded, the drawer covers most of the viewport, so once a reader picks somewhere to go they
  # want to see it, not the navbar.
  it 'folds back to the thin navbar after a collection link is selected, showing that collection' do
    expand_navbar
    link = first('.book-nav-full.mobile-expanded .collection-anchor-link', text: 'Test Collection')
    target = link[:href].split('#').last
    link.click

    expect(page).to have_no_css('.book-nav-full.mobile-expanded')
    expect(page).to have_no_css('.mobile-navbar-backdrop.active')
    expect(page).to have_css('.book-nav-thin', visible: :visible)
    # The scroll to it is smooth: wait for it to arrive before checking where it landed.
    page.document.synchronize(Capybara.default_max_wait_time, errors: [Capybara::ExpectationNotMet]) do
      raise Capybara::ExpectationNotMet, 'still scrolling' if viewport_top("[id='#{target}']") > header_bottom + 80
    end
    expect_clear_of_header("[id='#{target}']", max_gap: 80)
  end
end

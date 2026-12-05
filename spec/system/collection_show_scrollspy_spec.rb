# frozen_string_literal: true

require 'rails_helper'

# Collection#show's side table of contents (#chapternav) highlights the item being read, through
# Bootstrap's scrollspy. Scrollspy finds each item's text through its navbar link's href, which used
# to be a bare "#" -- so it tracked nothing, and the first item stayed highlighted throughout.
RSpec.describe 'Collection#show navbar scrollspy', :js, type: :system do
  let(:paragraph) { (['פסקה ארוכה דיה כדי שאפשר יהיה לגלול את העמוד הרבה מטה.'] * 12).join(' ') }

  let(:collection) do
    Chewy.strategy(:atomic) do
      create(:collection, collection_type: :volume, title: 'Scrollspy Volume').tap do |coll|
        4.times do |n|
          item = create(:manifestation, status: :published, title: "Scrollspy Item #{n + 1}",
                                        markdown: Array.new(4) { paragraph }.join("\n\n"))
          coll.collection_items.create!(item: item, seqno: n + 1)
        end
      end
    end
  end

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
  end

  after { Chewy.massacre }

  def nav_entries
    all('#chapternav li.side-menu-item', minimum: 4)
  end

  # Scrolls the item's text to where clicking its navbar entry leaves it.
  def read_item(card_id)
    page.execute_script('document.getElementById(arguments[0]).scrollIntoView()', card_id)
    wait_for_scroll_to_settle
  end

  it 'highlights the item being read, following the scroll down and back up' do
    visit collection_path(collection)
    page.execute_script("document.body.style.paddingBottom = window.innerHeight + 'px'")
    entries = nav_entries.map { |li| [li[:id], li['data-target']] }

    [entries[2], entries[1], entries[3]].each do |id, anchor|
      read_item(anchor)
      expect(page).to have_css("#chapternav ##{id} .nav-link.active")
      expect(page).to have_css('#chapternav .nav-link.active', count: 1)
    end
  end

  it 'highlights the item picked in the navbar' do
    visit collection_path(collection)
    page.execute_script("document.body.style.paddingBottom = window.innerHeight + 'px'")
    entry = nav_entries[2]
    entry.find('a').click
    wait_until_scrolled
    wait_for_scroll_to_settle

    expect(page).to have_css("#chapternav ##{entry[:id]} .nav-link.active")
    expect(page).to have_css('#chapternav .nav-link.active', count: 1)
  end

  # The ids of the navbar entries that look highlighted: those whose link's background stands out
  # from the rest. Checked by computed style rather than by class, since it is what the reader sees,
  # whichever class put it there.
  def visibly_highlighted_entries
    backgrounds = page.evaluate_script(<<~JS)
      $('#chapternav li.side-menu-item').map(function() {
        return [[this.id, getComputedStyle($(this).find('a.nav-link')[0]).backgroundColor]];
      }).get()
    JS
    plain = backgrounds.map(&:last).tally.max_by(&:last).first
    backgrounds.reject { |_id, background| background == plain }.map(&:first)
  end

  # Moves the mouse off the navbar, whose :hover style would otherwise count as a highlight. A click
  # leaves the mouse over the navbar, and the navbar then moves under it as the header compacts.
  def move_mouse_off_navbar
    page.driver.browser.action.move_to_location(1, 1).perform
  end

  def expect_only_highlighted(entry_id)
    page.document.synchronize(Capybara.default_max_wait_time, errors: [Capybara::ExpectationNotMet]) do
      highlighted = visibly_highlighted_entries
      next if highlighted == [entry_id]

      raise Capybara::ExpectationNotMet, "expected only #{entry_id} highlighted, got #{highlighted.inspect}"
    end
  end

  # Regression: clicking an entry used to also mark it .current-menu-item, styled like the scrollspy
  # highlight but never cleared -- so it stayed highlighted after the reader scrolled away.
  it 'stops highlighting the item picked in the navbar once the reader scrolls on to another' do
    visit collection_path(collection)
    page.execute_script("document.body.style.paddingBottom = window.innerHeight + 'px'")
    entries = nav_entries.map { |li| [li[:id], li['data-target']] }
    picked_id, = entries[1]
    find("##{picked_id} a").click
    wait_until_scrolled
    wait_for_scroll_to_settle
    move_mouse_off_navbar
    expect_only_highlighted(picked_id)

    later_id, later_anchor = entries[3]
    read_item(later_anchor)

    expect_only_highlighted(later_id)
  end

  # Above the first item's text, Bootstrap's scrollspy clears its highlight. The page opens with the
  # first item highlighted, so scrolling back up there should look the same.
  it 'highlights the first item again once scrolled back up above the items' do
    visit collection_path(collection)
    page.execute_script("document.body.style.paddingBottom = window.innerHeight + 'px'")
    entries = nav_entries.map { |li| [li[:id], li['data-target']] }
    later_id, later_anchor = entries[2]
    read_item(later_anchor)
    expect_only_highlighted(later_id)

    page.scroll_to(:top)

    expect_only_highlighted(entries.first.first)
    expect(page).to have_css('#chapternav .nav-link.active', count: 1)
  end

  it 'keeps the item dropdown on the item being read' do
    visit collection_path(collection)
    page.execute_script("document.body.style.paddingBottom = window.innerHeight + 'px'")
    anchors = nav_entries.pluck('data-target')
    expect(page).to have_field('collitem_dropdown', with: anchors.first.delete_prefix('collitem_text_'))

    [anchors[2], anchors[1], anchors[3]].each do |anchor|
      read_item(anchor)
      expect(page).to have_field('collitem_dropdown', with: anchor.delete_prefix('collitem_text_'))
    end

    page.scroll_to(:top)
    expect(page).to have_field('collitem_dropdown', with: anchors.first.delete_prefix('collitem_text_'))
  end
end

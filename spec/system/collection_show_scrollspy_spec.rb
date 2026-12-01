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
end

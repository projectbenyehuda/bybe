# frozen_string_literal: true

require 'rails_helper'

# Issue #1360: a badge on each text having curated content leads to the tags panel of its page
RSpec.describe 'Curated content badge', :js, type: :system do
  let(:markdown) { "## Chapter 1\n\n#{"Text\n\n" * 60}## Chapter 2\n\nText" }

  let(:manifestation) do
    Chewy.strategy(:atomic) { create(:manifestation, title: 'Curated Text', markdown: markdown) }
  end

  let(:collection) do
    Chewy.strategy(:atomic) do
      create(:collection, collection_type: :volume, manifestations: [manifestation, create(:manifestation)])
    end
  end

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?

    Chewy.strategy(:atomic) { create(:tagging, taggable: manifestation, status: :approved) }
  end

  after { Chewy.massacre }

  it 'sits at the left end of the card header and leads to the tags panel' do
    visit collection_path(collection)
    badge = find('a.curated-content-badge')
    header = badge.ancestor('.by-card-header-v02')
    offset = page.evaluate_script(
      'arguments[0].getBoundingClientRect().left - arguments[1].getBoundingClientRect().left', badge, header
    )
    expect(offset).to be_between(0, 30)

    badge.click
    expect(page).to have_current_path(manifestation_path(manifestation))
    expect(page).to have_css('#curated #taggings')
    expect(page.evaluate_script('location.hash')).to eq('#curated')
    wait_until_scrolled
    wait_for_scroll_to_settle
    expect_clear_of_header('#curated')
  end

  it 'is reachable from the mobile chapters dialog, which closes to reveal the tags panel' do
    resize_window(500, 900)
    visit manifestation_path(manifestation)
    # room for the panel to scroll all the way up to the header
    page.execute_script("document.body.style.paddingBottom = window.innerHeight + 'px'")
    find('#chapter_mobile_dropdown button').click
    wait_until_modal_shown('#chapterDlg')
    find('#chapterDlg .curatorial-content a').click

    expect(page).to have_no_css('#chapterDlg', visible: :visible)
    wait_until_scrolled
    wait_for_scroll_to_settle
    expect_clear_of_header('#curated', max_gap: 40)
  end
end

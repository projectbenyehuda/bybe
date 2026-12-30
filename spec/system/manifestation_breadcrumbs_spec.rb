# frozen_string_literal: true

require 'rails_helper'

# Breadcrumbs on Manifestation#read. Since the move to Collection-based organization, the
# breadcrumbs show the full containing-collection ancestor chain (root-first) instead of the
# old trailing genre leaf: home -> authors -> author -> C -> B -> A, where sub-volume 'series'
# collections link to their heading within the containing volume/issue (GitHub issue #1362). Breadcrumbs
# are plain server-rendered markup, so rack_test exercises them reliably; only following an anchor needs JS.
describe 'Manifestation#read breadcrumbs', type: :system do
  let!(:author) { create(:authority, toc: create(:toc)) }

  # A text inside series A, inside series B, inside volume C.
  let!(:text) do
    Chewy.strategy(:atomic) do
      create(:manifestation, author: author, orig_lang: 'he', status: :published)
    end
  end

  let!(:series_a) do
    Chewy.strategy(:atomic) do
      create(:collection, title: 'Series A', collection_type: :series, manifestations: [text])
    end
  end

  let!(:series_b) do
    Chewy.strategy(:atomic) do
      create(:collection, title: 'Series B', collection_type: :series, included_collections: [series_a])
    end
  end

  let!(:volume_c) do
    Chewy.strategy(:atomic) do
      create(:collection, title: 'Volume C', collection_type: :volume, included_collections: [series_b])
    end
  end

  after { Chewy.massacre }

  it 'shows the full collection ancestor chain, root-first, with series linking into the volume' do
    visit manifestation_path(text)

    within('#breadcrumbs') do
      # home -> authors -> author
      expect(page).to have_link(I18n.t(:authors), href: authors_path)
      expect(page).to have_link(author.name, href: authority_path(author))

      # ancestor chain: volume C (clickable) -> series B -> series A (both leading into volume C)
      expect(page).to have_link('Volume C', href: collection_path(volume_c))
      expect(page).to have_link('Series B', href: collection_path(volume_c, anchor: "collection_#{series_b.id}"))
      expect(page).to have_link('Series A', href: collection_path(volume_c, anchor: "collection_#{series_a.id}"))

      # the old genre-leaf breadcrumb (linking into authors#toc with a genre param) is gone
      expect(page).not_to have_css("a[href*='genre=']")
    end
  end

  it 'orders the crumbs C before B before A (outermost first)' do
    visit manifestation_path(text)

    crumbs = all('#breadcrumbs .breadcrumbs-text').map(&:text)
    expect(crumbs.index('Volume C')).to be < crumbs.index('Series B')
    expect(crumbs.index('Series B')).to be < crumbs.index('Series A')
  end

  context 'when the series is not inside any volume or issue' do
    let!(:orphan_text) do
      Chewy.strategy(:atomic) do
        create(:manifestation, author: author, orig_lang: 'he', status: :published).tap do |m|
          create(:collection, title: 'Orphan series', collection_type: :series, manifestations: [m])
        end
      end
    end

    it 'shows the series as plain text' do
      visit manifestation_path(orphan_text)

      within('#breadcrumbs') do
        expect(page).to have_text('Orphan series')
        expect(page).not_to have_link('Orphan series')
      end
    end
  end

  context 'when following a series crumb', :js do
    before do
      skip 'WebDriver not available or misconfigured' unless webdriver_available?

      # enough content before and after series B for its heading to be scrolled to the top of the window
      Chewy.strategy(:atomic) do
        long_markdown = Array.new(60) { |i| "Paragraph #{i}" }.join("\n\n")
        before_text, after_text = Array.new(2) do
          create(:manifestation, author: author, orig_lang: 'he', status: :published, markdown: long_markdown)
        end
        volume_c.collection_items.first.update!(seqno: 2)
        create(:collection_item, collection: volume_c, item: before_text, seqno: 1)
        create(:collection_item, collection: volume_c, item: after_text, seqno: 3)
      end
    end

    it 'opens the containing volume scrolled to the title of the series' do
      visit manifestation_path(text)
      within('#breadcrumbs') { click_link 'Series A' }

      expect(page).to have_current_path(collection_path(volume_c))
      heading = find(".by-card-v02[data-item-type='Collection'][data-item-id='#{series_a.id}']")
      wait_until_scrolled
      wait_for_scroll_to_settle
      expect_clear_of_header(heading, max_gap: 60)
    end
  end

  context 'when the text is not in any collection' do
    let!(:lone_text) do
      Chewy.strategy(:atomic) do
        create(:manifestation, author: author, orig_lang: 'he', status: :published)
      end
    end

    it 'shows only home -> authors -> author with no collection crumbs or genre leaf' do
      visit manifestation_path(lone_text)

      within('#breadcrumbs') do
        expect(page).to have_link(I18n.t(:authors), href: authors_path)
        expect(page).to have_link(author.name, href: authority_path(author))
        expect(page).not_to have_css("a[href*='/collections/']")
        expect(page).not_to have_css("a[href*='genre=']")
      end
    end
  end
end

# frozen_string_literal: true

require 'rails_helper'

# Every in-page jump on the site -- footnote links, chapter and table-of-contents navigation, the
# author and lexicon navbars, the homepage's hash links, search-match scrolling -- must leave its
# target on screen and not hidden behind the site header that stays at the top of the window.
# Today each of these jumps compensates for the header with its own offset; epic by-8uc4 replaces
# that with a single mechanism and must keep all of them landing in view.
#
# max_gap bounds how far below the header a target may land: it must have been brought up to the
# upper part of the window, not merely somewhere on screen.
RSpec.describe 'In-page jumps land below the site header', :js, :narrow_viewport, type: :system do
  let(:max_gap) { 300 }

  let(:paragraph) { (['פסקה ארוכה דיה כדי שאפשר יהיה לגלול את העמוד הרבה מטה.'] * 12).join(' ') }
  let(:filler) { Array.new(4) { paragraph }.join("\n\n") }

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
  end

  after do
    resize_window(1400, 900)
    Chewy.massacre
  end

  def published_manifestation(markdown:, **attrs)
    Chewy.strategy(:atomic) do
      create(:manifestation, status: :published, markdown: markdown, **attrs).tap do |m|
        m.recalc_heading_lines
        m.save!
      end
    end
  end

  # Room below the page's last section, so that a jump to it can bring it up to the top.
  def pad_page_bottom
    page.execute_script("document.body.style.paddingBottom = window.innerHeight + 'px'")
  end

  # Some jumps only start scrolling after an animation (e.g. a navbar section expanding), so wait
  # for the scroll to begin before waiting for it to end.
  def expect_landed_below_header(target, gap: max_gap)
    wait_until_scrolled
    wait_for_scroll_to_settle
    expect_clear_of_header(target, max_gap: gap)
  end

  describe 'on a work page' do
    let(:markdown) do
      chapters = (1..4).map { |n| "## Chapter #{n}\n\n#{filler}" }
      "#{chapters.first}\n\nA sentence with a footnote.[^1]\n\n#{chapters.drop(1).join("\n\n")}\n\n" \
        '[^1]: The body of the footnote.'
    end
    let(:manifestation) { published_manifestation(markdown: markdown, title: 'Jumps Work') }

    it 'brings the chapter picked in the side navbar into view' do
      pending 'by-8uc4.3: the .ch_anch padding offset is ignored (inline anchor); the heading lands under the header'
      visit manifestation_path(manifestation)
      find('#chapternav a.nav-link', text: 'Chapter 3').click

      expect_landed_below_header(find('h2', text: 'Chapter 3'))
    end

    it "brings the chapter picked in the phone's chapter list into view" do
      resize_window(400, 800)
      visit manifestation_path(manifestation)
      find('#chapter_mobile_dropdown button').click
      wait_until_modal_shown('#chapterDlg')
      find('#chapterDlg .jumpch', text: 'Chapter 3').click

      expect_landed_below_header(find('h2', text: 'Chapter 3'))
    end

    it "brings the footnote into view from its popover's jump link, and the reference back from it" do
      visit manifestation_path(manifestation)
      find('a.footnote[data-toggle="popover"]').click
      within('.popover') { find('a[href="#fn:1"]').click }

      expect_landed_below_header('[id="fn:1"]')

      find('[id="fn:1"] a.reversefootnote').click

      expect_landed_below_header('[id="fnref:1"]')
    end
  end

  describe 'on a collection page' do
    let(:collection) do
      Chewy.strategy(:atomic) do
        create(:collection, collection_type: :volume, title: 'Jumps Volume').tap do |coll|
          3.times do |n|
            item = published_manifestation(markdown: filler, title: "Jumps Item #{n + 1}")
            coll.collection_items.create!(item: item, seqno: n + 1)
          end
        end
      end
    end

    def last_item_anchor
      find('#chapternav li.side-menu-item:last-child', visible: :all)['data-target']
    end

    it 'brings the item picked in the side table of contents into view' do
      visit collection_path(collection)
      anchor = last_item_anchor
      find('#chapternav li.side-menu-item:last-child a').click

      expect_landed_below_header("a[name='#{anchor}']")
    end

    it 'brings the item picked in the items dropdown into view' do
      pending 'by-8uc4.3: its fixed 120px offset is shorter than the header, which covers the item'
      visit collection_path(collection)
      anchor = last_item_anchor
      find('#collitem_dropdown option:last-child').select_option

      expect_landed_below_header("a[name='#{anchor}']")
    end
  end

  describe 'on an author page' do
    let(:author) { create(:authority, name: 'Jumps Author') }

    before do
      Chewy.strategy(:atomic) do
        %w(author translator).each do |role|
          volume = create(:collection, title: "Volume #{role}", collection_type: :volume)
          create_list(:manifestation, 10, status: :published).each_with_index do |manifestation, i|
            create(:collection_item, collection: volume, item: manifestation, seqno: i + 1)
          end
          create(:involved_authority, authority: author, item: volume, role: role)
        end
      end
    end

    it 'brings the section picked in the navbar into view' do
      visit authority_path(author)
      item = all('.book-nav-full .book-type .truncate[data-scroll-target]', minimum: 2).last
      target = item['data-scroll-target']
      item.click

      expect_landed_below_header(target)
    end
  end

  describe 'on a lexicon entry page' do
    let(:person) { create(:lex_person, bio: Array.new(10) { "<p>#{paragraph}</p>" }.join("\n")) }
    let(:entry) { create(:lex_entry, :person, title: 'Jumps Person', lex_item: person, status: :published) }

    before { create(:lex_link, item: person, url: 'https://example.com', description: 'A link') }

    it 'brings the section picked in the navbar into view' do
      visit lexicon_entry_path(entry)
      pad_page_bottom
      find('#genre-nav .nav-item[data-scroll-target="#lexicon-links"]').click

      expect_landed_below_header('#lexicon-links')
    end
  end

  describe 'on the homepage' do
    before do
      Chewy.strategy(:atomic) do
        create(:manifestation, title: 'Homepage Jumps Work', impressions_count: 100)
        ManifestationsIndex.reset!
      end
    end

    it 'brings the target of a link with a #hash into view' do
      pending "by-8uc4.3: its offset reads $('header').height(), which is 0 while #header is fixed"
      visit root_path(anchor: 'works-in-project')
      # The homepage re-positions hash targets on a 300ms timer; outlast it.
      wait_until_scrolled
      wait_for_scroll_to_settle(stable_frames: 45)

      expect_landed_below_header('#works-in-project')
    end
  end

  describe 'on a work page searched for a term' do
    let(:manifestation) do
      published_manifestation(markdown: "#{filler}\n\n#{filler}\n\nHere is the needle we look for.\n\n#{filler}",
                              title: 'Haystack')
    end

    it 'brings the first match into view' do
      visit manifestation_path(manifestation, q: 'needle')
      expect(page).to have_css('#search-highlight-controls', visible: :visible)

      # The match is deliberately placed some way down the window, with text above it for context.
      expect_landed_below_header('#actualtext mark', gap: 400)
    end
  end
end

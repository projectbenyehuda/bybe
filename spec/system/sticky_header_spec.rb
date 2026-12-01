# frozen_string_literal: true

require 'rails_helper'

# Characterizes how the site header behaves on the main kinds of pages, at a desktop and a phone
# width: it stays on screen as the page scrolls (shrinking to a compact form once scrolled past
# 100px, and growing back at 70px or less), the page content starts just below it rather than
# hidden behind it, and the header's change of size never moves the content or makes the header
# flip back and forth. See epic by-8uc4, which replaces the header's implementation and must keep
# all of this unchanged.
#
# Chrome (:narrow_viewport), since headless Firefox will not size its window below 500px.
RSpec.describe 'Site header', :js, :narrow_viewport, type: :system do
  let(:paragraph) { (['פסקה ארוכה דיה כדי שאפשר יהיה לגלול את העמוד הרבה מטה.'] * 12).join(' ') }
  let(:long_markdown) do
    (1..4).map { |n| "## Chapter #{n}\n\n#{Array.new(4) { paragraph }.join("\n\n")}" }.join("\n\n")
  end

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
  end

  after do
    resize_window(1400, 900)
    Chewy.massacre
  end

  def published_manifestation(**attrs)
    create(:manifestation, status: :published, markdown: long_markdown, **attrs).tap do |m|
      m.recalc_heading_lines
      m.save!
    end
  end

  # Makes sure the page is long enough to scroll 300px down, whatever its content.
  def ensure_scrollable(content_selector)
    page.execute_script(<<~JS, content_selector)
      document.querySelector(arguments[0]).style.minHeight = (window.innerHeight + 1000) + 'px';
    JS
  end

  def content_document_top(content_selector)
    page.evaluate_script(<<~JS, content_selector)
      document.querySelector(arguments[0]).getBoundingClientRect().top + window.pageYOffset
    JS
  end

  # known_bug: { 'phone' => 'reason' } marks a width's example pending (it must still fail).
  shared_examples 'a page under the site header' do |content_selector: '#content', content_gap: 25, known_bug: {}|
    [[1400, 900, 'desktop'], [400, 800, 'phone']].each do |width, height, label|
      it "keeps the header on screen and the content below it while scrolling (#{label})" do
        pending(known_bug[label]) if known_bug[label]
        aggregate_failures do
          resize_window(width, height)
          visit path
          expect(page).to have_css(content_selector)
          expect(page).to have_no_css('header.scrolled')

          # The content starts just below the (tall) header. (A few px of slack above the nominal
          # gap: the header can settle to a slightly different height after it was measured.)
          tall_header_bottom = header_bottom
          expect(viewport_top(content_selector) - tall_header_bottom).to be_between(content_gap - 2, content_gap + 12)

          ensure_scrollable(content_selector)
          content_top = content_document_top(content_selector)

          # Scrolling past the threshold shrinks the header once, keeps it on screen, and
          # neither moves the content nor changes the scroll position.
          result = scroll_and_settle(300)
          expect(result).to eq('scroll_y' => 300, 'flips' => 1)
          expect(page).to have_css('header.scrolled')
          expect(header_bottom).to be > 20
          expect(header_bottom).to be <= tall_header_bottom
          expect(content_document_top(content_selector)).to be_within(1).of(content_top)

          # Hysteresis: still compact at 85px...
          expect(scroll_and_settle(85)).to eq('scroll_y' => 85, 'flips' => 0)

          # ...and back to the tall header, content unmoved, at the top.
          expect(scroll_and_settle(0)).to eq('scroll_y' => 0, 'flips' => 1)
          expect(page).to have_no_css('header.scrolled')
          expect(header_bottom).to be_within(1).of(tall_header_bottom)
          expect(content_document_top(content_selector)).to be_within(1).of(content_top)

          # From the top, 85px is not yet past the threshold.
          expect(scroll_and_settle(85)).to eq('scroll_y' => 85, 'flips' => 0)
        end
      end
    end
  end

  describe 'homepage' do
    let(:path) do
      Chewy.strategy(:atomic) { published_manifestation(title: 'Homepage Work') }
      root_path
    end

    it_behaves_like 'a page under the site header'
  end

  describe 'author page' do
    let(:path) do
      author = create(:authority, name: 'Header Author')
      Chewy.strategy(:atomic) do
        3.times { |n| published_manifestation(title: "Author Work #{n}", author: author) }
      end
      authority_path(author)
    end

    it_behaves_like 'a page under the site header'
  end

  describe 'work page' do
    let(:path) { manifestation_path(Chewy.strategy(:atomic) { published_manifestation(title: 'Header Work') }) }

    it_behaves_like 'a page under the site header'
  end

  describe 'collection page' do
    let(:path) do
      collection = Chewy.strategy(:atomic) do
        create(:collection, collection_type: :volume, title: 'Header Volume').tap do |coll|
          2.times { |n| coll.collection_items.create!(item: published_manifestation(title: "Item #{n}"), seqno: n + 1) }
        end
      end
      collection_path(collection)
    end

    it_behaves_like 'a page under the site header'
  end

  describe 'lexicon entry page' do
    let(:path) do
      person = create(:lex_person, bio: Array.new(10) { "<p>#{paragraph}</p>" }.join("\n"))
      lexicon_entry_path(create(:lex_entry, :person, title: 'Header Person', lex_item: person, status: :published))
    end

    it_behaves_like 'a page under the site header'
  end

  describe 'works browse page' do
    let(:path) do
      Chewy.strategy(:atomic) do
        3.times { |n| published_manifestation(title: "Browse Work #{n}") }
        ManifestationsIndex.reset!
      end
      works_path
    end

    it_behaves_like 'a page under the site header'
  end

  describe 'whatsnew page' do
    let(:path) do
      Chewy.strategy(:atomic) { published_manifestation(title: 'New Work', created_at: 1.week.ago) }
      whatsnew_path
    end

    it_behaves_like 'a page under the site header'
  end

  describe 'backend page with a header partial' do
    let(:path) do
      login_as_moderator
      mock_tagging_lock
      tag_moderation_path
    end

    after { cleanup_tagging_lock }

    it_behaves_like 'a page under the site header',
                    content_selector: '#backend-content', content_gap: 0,
                    known_bug: { 'phone' => 'by-8uc4.2: the nested header partial covers the top of the content' }
  end
end

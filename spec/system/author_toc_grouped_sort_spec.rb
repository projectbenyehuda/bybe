# frozen_string_literal: true

require 'rails_helper'

# Authority TOC sort dropdown grouped into "titles" and "works" sections, and the
# newest-to-oldest titles sort ('colls_desc'), issue #1872. Like 'colls_abc',
# 'colls_desc' keeps one card per collection and only reorders the cards.
describe 'Author TOC grouped sort dropdown', :js, type: :system do
  # Lazy `let` (not `let!`) so the WebDriver skip in the before hook can
  # short-circuit without doing any DB/Chewy work when Chrome is unavailable.
  let(:author) { create(:authority, name: 'Grouped Sort Author') }

  # Same pub year, so chronological order (sort_term = [year, id]) is creation
  # order: Zebra, Apple, Mango. Three collections so that newest-first
  # (Mango, Apple, Zebra) differs from alphabetical (Apple, Mango, Zebra).
  let(:zebra) { create(:collection, title: 'Zebra Collection', collection_type: :volume) }
  let(:apple) { create(:collection, title: 'Apple Collection', collection_type: :volume) }
  let(:mango) { create(:collection, title: 'Mango Collection', collection_type: :volume) }

  let(:sel) { ->(coll) { "#browse_mainlist .cwrapper[data-collection-id='#{coll.id}']" } }
  let(:uncollected_sel) { '#browse_mainlist .cwrapper.uncollected' }

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?

    Chewy.strategy(:atomic) do
      [zebra, apple, mango].each do |coll|
        work = create(:manifestation, title: "#{coll.title} Work", status: :published, author: author,
                                      genre: 'poetry', orig_lang: 'he', language: 'he')
        create(:collection_item, collection: coll, item: work)
      end
      create(:manifestation, title: 'Solo Uncollected Work', status: :published, author: author,
                             genre: 'poetry', orig_lang: 'he', language: 'he')
    end
    RefreshUncollectedWorksCollection.call(author)
  end

  after { Chewy.massacre }

  def choose_sort(value)
    find("#sort_by option[value='#{value}']").select_option
  end

  # Layout-independent DOM order: -1 if a precedes b, 1 otherwise.
  def dom_order(sel_a, sel_b)
    page.evaluate_script(<<~JS)
      (function(){
        var a = document.querySelector(#{sel_a.to_json});
        var b = document.querySelector(#{sel_b.to_json});
        if(!a || !b) { return 0; }
        return (a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING) ? -1 : 1;
      })()
    JS
  end

  it 'groups the sort options under "titles" and "works" headings' do
    visit authority_path(author)

    titles = find("#sort_by optgroup[label='#{I18n.t('toc_sort.titles')}']")
    works = find("#sort_by optgroup[label='#{I18n.t('toc_sort.works')}']")
    expect(titles.all('option', visible: :all).map(&:value)).to eq(%w(colls colls_desc colls_abc))
    expect(works).to have_css("option[value='title']", visible: :all)
    expect(works).to have_css("option[value='upload_date_desc']", visible: :all)
    expect(find('#sort_by').value).to eq('colls')
  end

  it 'sorts collection cards newest to oldest, keeping one card per collection and uncollected last' do
    visit authority_path(author)
    expect(page).to have_css(sel[mango], visible: :all)
    expect(dom_order(sel[zebra], sel[apple])).to eq(-1)
    expect(dom_order(sel[apple], sel[mango])).to eq(-1)

    choose_sort('colls_desc')

    expect(page).to have_no_css('#sorted_card')
    expect(dom_order(sel[mango], sel[apple])).to eq(-1)
    expect(dom_order(sel[apple], sel[zebra])).to eq(-1)
    expect(dom_order(sel[zebra], uncollected_sel)).to eq(-1)

    # Still a grouped view: the sort/filter toggle stays in its "off" state.
    expect(page).to have_css('.author-page-top-sort-desktop .toggle-button-yes', visible: :hidden)
  end
end

# frozen_string_literal: true

require 'rails_helper'

# Flat-list filters pane for the Authority TOC (bead ln5): changing the sort order
# away from the default swaps the navbar for a filters pane and filters the flat
# manifestation list in-browser.
describe 'Author TOC flat-list filters', :js, type: :system do
  # Lazy `let` (not `let!`) so the WebDriver skip in the before hook can
  # short-circuit without running the DB + Chewy setup when Chrome is unavailable.
  let(:author) { create(:authority, name: 'Filter Author') }
  let(:volume) { create(:collection, title: 'A Volume', collection_type: :volume) }

  let(:poem) do
    Chewy.strategy(:atomic) do
      create(:manifestation, title: 'Alpha Poem', status: :published, author: author,
                             genre: 'poetry', orig_lang: 'he', language: 'he',
                             publication_date: '2010-01-01')
    end
  end
  let(:story) do
    Chewy.strategy(:atomic) do
      create(:manifestation, title: 'Beta Story', status: :published, author: author,
                             genre: 'prose', orig_lang: 'ru', language: 'he',
                             publication_date: '2020-01-01')
    end
  end

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?

    create(:collection_item, collection: volume, item: poem)
    create(:collection_item, collection: volume, item: story)
    create(:involved_authority, authority: author, item: volume, role: 'editor')
  end

  after { Chewy.massacre }

  def choose_sort(value)
    find("#sort_by option[value='#{value}']").select_option
  end

  # Any filter/sort refresh must return the reader to the top of the page, or a
  # shrunken list leaves them facing an empty main area.
  def scroll_offset
    page.evaluate_script('Math.round(window.pageYOffset)')
  end

  it 'swaps the navbar for the filters pane when sorting away from the default, and back' do
    visit authority_path(author)
    expect(page).to have_css('#browse_mainlist')

    # default (colls): navbar visible, filters hidden
    expect(page).to have_css('.book-nav-full', visible: :visible)
    expect(page).to have_css('#toc_filters_pane', visible: :hidden)

    choose_sort('title')
    expect(page).to have_css('#toc_filters_pane', visible: :visible)
    expect(page).to have_css('.book-nav-full', visible: :hidden)
    expect(page).to have_css('#sorted_card .manifestation-node', minimum: 2)

    # back to default: navbar restored, filters hidden
    choose_sort('colls')
    expect(page).to have_css('#toc_filters_pane', visible: :hidden)
    expect(page).to have_css('.book-nav-full', visible: :visible)
  end

  it 'activates alphabetical filtering mode via the desktop sort/filter toggle' do
    visit authority_path(author)
    expect(page).to have_css('#browse_mainlist')

    # off state: filters hidden, toggle showing the "no" knob, default sort
    expect(page).to have_css('#toc_filters_pane', visible: :hidden)
    expect(page).to have_css('.author-page-top-sort-desktop .toggle-button-yes', visible: :hidden)

    find('#toc-filter-toggle').click
    expect(page).to have_css('#toc_filters_pane', visible: :visible)
    expect(page).to have_css('#sorted_card .manifestation-node', minimum: 2)
    expect(page).to have_css('.author-page-top-sort-desktop .toggle-button-yes', visible: :visible)
    expect(page).to have_css('.author-page-top-sort-desktop .toggle-button-no', visible: :hidden)
    expect(find('#sort_by').value).to eq('title')

    # clicking again returns to the default grouped view
    find('#toc-filter-toggle').click
    expect(page).to have_css('#toc_filters_pane', visible: :hidden)
    expect(page).to have_css('.author-page-top-sort-desktop .toggle-button-yes', visible: :hidden)
    expect(find('#sort_by').value).to eq('colls')
  end

  it 'filters the flat list by free-text name (debounced)' do
    visit authority_path(author)
    choose_sort('title')
    expect(page).to have_css('#sorted_card .manifestation-node', minimum: 2)

    fill_in 'toc-filter-name', with: 'Alpha'
    within '#sorted_card' do
      expect(page).to have_content('Alpha Poem')
      expect(page).to have_no_content('Beta Story')
    end
  end

  it 'ignores niqqud when filtering by free-text name' do
    Chewy.strategy(:atomic) do
      create(:manifestation, title: 'שִׁירַת הַיָּם', status: :published, author: author,
                             genre: 'poetry', orig_lang: 'he', language: 'he')
    end
    visit authority_path(author)
    choose_sort('title')
    expect(page).to have_css('#sorted_card .manifestation-node', minimum: 3)

    fill_in 'toc-filter-name', with: 'שירת'
    within '#sorted_card' do
      expect(page).to have_no_content('Alpha Poem')
      expect(page).to have_content('שִׁירַת הַיָּם')
    end

    # Hide the target first so the assertion waits for the pointed query.
    fill_in 'toc-filter-name', with: 'Alpha'
    within('#sorted_card') { expect(page).to have_no_content('שִׁירַת הַיָּם') }
    fill_in 'toc-filter-name', with: 'הַיָּם'
    within('#sorted_card') { expect(page).to have_content('שִׁירַת הַיָּם') }
  end

  it 'uses the author-card genre chips as shortcuts into the filters pane' do
    visit authority_path(author)
    expect(page).to have_css('#browse_mainlist')

    # In the default grouped view the pane is hidden and nothing is checked.
    expect(page).to have_css('#toc_filters_pane', visible: :hidden)
    expect(page).to have_no_css('.toc-filter-genre:checked')

    # Clicking a genre chip switches into filter mode and checks that genre.
    find('.genre-toggle[data-genre="poetry"]').click
    expect(page).to have_css('#toc_filters_pane', visible: :visible)
    expect(page).to have_css('#toc-filter-genre-poetry:checked', visible: :all)
    expect(find('#sort_by').value).to eq('title')
    within '#sorted_card' do
      expect(page).to have_content('Alpha Poem')
      expect(page).to have_no_content('Beta Story')
    end

    # Clicking the same chip again unchecks the genre (toggle) and shows all.
    find('.genre-toggle[data-genre="poetry"]').click
    expect(page).to have_no_css('.toc-filter-genre:checked')
    within '#sorted_card' do
      expect(page).to have_content('Alpha Poem')
      expect(page).to have_content('Beta Story')
    end
  end

  # The chips count the author's whole oeuvre, so they contradict the list once
  # something other than genre is filtering it.
  it 'hides the author-card genre chips while a non-genre filter is active' do
    visit authority_path(author)
    expect(page).to have_css('#browse_mainlist')
    expect(page).to have_css('.author-works-by-type', visible: :visible)

    choose_sort('title')
    expect(page).to have_css('#sorted_card .manifestation-node', minimum: 2)
    # entering filter mode with nothing filtered leaves the chips alone
    expect(page).to have_css('.author-works-by-type', visible: :visible)

    # a genre-only filter keeps them up, so they remain usable as toggles
    check 'toc-filter-genre-poetry'
    within('#sorted_card') { expect(page).to have_no_content('Beta Story') }
    expect(page).to have_css('.author-works-by-type', visible: :visible)

    # any other section hides them
    check 'toc-filter-translated'
    expect(page).to have_css('.author-works-by-type', visible: :hidden)

    # ...and clearing that section brings them back
    uncheck 'toc-filter-translated'
    expect(page).to have_css('.author-works-by-type', visible: :visible)

    fill_in 'toc-filter-name', with: 'Alpha'
    expect(page).to have_css('.author-works-by-type', visible: :hidden)

    find('#toc-filter-reset').click
    expect(page).to have_css('.author-works-by-type', visible: :visible)
  end

  it 'restores the genre chips when leaving filter mode for the grouped view' do
    visit authority_path(author)
    choose_sort('title')
    expect(page).to have_css('#sorted_card .manifestation-node', minimum: 2)

    check 'toc-filter-translated'
    expect(page).to have_css('.author-works-by-type', visible: :hidden)

    choose_sort('colls')
    expect(page).to have_css('#toc_filters_pane', visible: :hidden)
    expect(page).to have_css('.author-works-by-type', visible: :visible)
  end

  it 'preserves active filters when switching between flat-list sort orders' do
    visit authority_path(author)
    choose_sort('title')
    expect(page).to have_css('#sorted_card .manifestation-node', minimum: 2)

    # Filter down to the single poetry work.
    check 'toc-filter-genre-poetry'
    within '#sorted_card' do
      expect(page).to have_content('Alpha Poem')
      expect(page).to have_no_content('Beta Story')
    end

    # Changing to another flat sort must NOT undo the filter.
    choose_sort('popularity_desc')
    within '#sorted_card' do
      expect(page).to have_content('Alpha Poem')
      expect(page).to have_no_content('Beta Story')
    end
    expect(page).to have_css('.toc-filter-genre:checked')
  end

  # The genre chips and the filters pane's genre facet count the same works: those listed, published ones.
  it 'shows the same genre counts on the author-card chips as in the genre facet' do
    Chewy.strategy(:atomic) do
      # listed (unlinked) but counted in neither place
      create(:manifestation, title: 'Draft Poem', status: :unpublished, author: author, genre: 'poetry',
                             orig_lang: 'he', language: 'he', collections: [volume])
      # credited as editor in a volume the author edited: shown collapsed, so not listed nor counted
      edited = create(:collection, title: 'Edited Letters', collection_type: :volume)
      create(:involved_authority, authority: author, item: edited, role: 'editor')
      create(:manifestation, title: 'A Letter', author: create(:authority), editor: author, genre: 'letters',
                             orig_lang: 'he', language: 'he', collections: [edited])
    end
    visit authority_path(author)

    expect(page).to have_css('.genre-toggle[data-genre="poetry"]', text: '(1)')
    expect(page).to have_css('.genre-toggle[data-genre="prose"]', text: '(1)')
    expect(page).to have_no_css('.genre-toggle[data-genre="letters"]')

    choose_sort('title')
    expect(page).to have_css('#sorted_card', text: 'Draft Poem')
    expect(page).to have_css(".toc-facet-count[data-value='poetry']", text: '(1)')
    expect(page).to have_css(".toc-facet-count[data-value='prose']", text: '(1)')
  end

  it 'filters by genre and updates the faceted counts' do
    visit authority_path(author)
    choose_sort('title')

    # initial faceted counts computed from the nodes
    expect(page).to have_css(".toc-facet-count[data-value='poetry']", text: '(1)')
    expect(page).to have_css(".toc-facet-count[data-value='prose']", text: '(1)')

    check 'toc-filter-genre-poetry'
    within '#sorted_card' do
      expect(page).to have_content('Alpha Poem')
      expect(page).to have_no_content('Beta Story')
    end
  end

  it 'shows the total number of works matching the filters at the top of the flat list (#1868)' do
    visit authority_path(author)
    choose_sort('title')

    expect(page).to have_css('#toc_flat_total', text: I18n.t(:x_works_plain, x: 2))

    check 'toc-filter-genre-poetry'
    expect(page).to have_css('#toc_flat_total', text: I18n.t(:x_works_plain, x: 1))

    # the total survives a flat->flat re-sort, reflecting the still-active filter
    choose_sort('popularity_desc')
    expect(page).to have_css('#toc_flat_total', text: I18n.t(:x_works_plain, x: 1))

    choose_sort('colls')
    expect(page).to have_no_css('#toc_flat_total')
  end

  it 'filters by the author\'s role, keeping works listed under several roles' do
    Chewy.strategy(:atomic) do
      create(:manifestation, title: 'Gamma Translation', status: :published, translator: author,
                             genre: 'prose', orig_lang: 'de', language: 'he')
      # Alpha Poem is also listed under 'illustrator'
      create(:involved_authority, authority: author, item: poem.expression.work, role: 'illustrator')
    end

    visit authority_path(author)
    choose_sort('title')
    expect(page).to have_css('#sorted_card .manifestation-node', count: 3)

    # a work listed under two roles counts once under each; the edited volume lists no texts,
    # so 'editor' is not offered at all
    expect(page).to have_css(".toc-facet-count[data-section='role'][data-value='author']", text: '(2)')
    expect(page).to have_css(".toc-facet-count[data-section='role'][data-value='illustrator']", text: '(1)')
    expect(page).to have_css(".toc-facet-count[data-section='role'][data-value='translator']", text: '(1)')
    expect(page).to have_no_css('#toc-filter-role-editor', visible: :all)

    check 'toc-filter-role-translator'
    within '#sorted_card' do
      expect(page).to have_content('Gamma Translation')
      expect(page).to have_no_content('Alpha Poem')
      expect(page).to have_no_content('Beta Story')
    end

    # the de-duplicated flat list kept Alpha Poem's 'author' copy, yet it still matches 'illustrator'
    uncheck 'toc-filter-role-translator'
    check 'toc-filter-role-illustrator'
    within '#sorted_card' do
      expect(page).to have_content('Alpha Poem')
      expect(page).to have_no_content('Beta Story')
      expect(page).to have_no_content('Gamma Translation')
    end

    # role filtering survives a flat->flat re-sort
    choose_sort('popularity_desc')
    within('#sorted_card') { expect(page).to have_no_content('Gamma Translation') }
    expect(page).to have_css('#toc-filter-role-illustrator:checked', visible: :all)
  end

  it 'lists in the flat list only the texts of a credited collection that the authority is credited on directly' do
    illustrator = create(:authority, name: 'Collection Illustrator')
    Chewy.strategy(:atomic) do
      illustrated = create(:manifestation, title: 'Illustrated Story', status: :published,
                                           illustrator: illustrator, genre: 'prose')
      plain = create(:manifestation, title: 'Plain Story', status: :published, genre: 'prose')
      collection = create(:collection, title: 'Story Collection', collection_type: :volume,
                                       manifestations: [illustrated, plain])
      create(:involved_authority, authority: illustrator, item: collection, role: 'illustrator')
      # a second role, so the pane shows its role section
      create(:manifestation, title: 'Own Poem', status: :published, author: illustrator, genre: 'poetry')
    end
    RefreshUncollectedWorksCollection.call(illustrator)

    visit authority_path(illustrator)
    # the grouped view lists the whole collection
    within '#browse_mainlist' do
      expect(page).to have_content('Illustrated Story')
      expect(page).to have_content('Plain Story')
    end

    choose_sort('title')
    within '#sorted_card' do
      expect(page).to have_content('Illustrated Story')
      expect(page).to have_content('Own Poem')
      expect(page).to have_no_content('Plain Story')
    end
    expect(page).to have_css('#sorted_card .manifestation-node', count: 2)
    expect(page).to have_css(".toc-facet-count[data-section='role'][data-value='illustrator']", text: '(1)')

    # back in the grouped view, the whole collection is listed again
    choose_sort('colls')
    within('#browse_mainlist') { expect(page).to have_content('Plain Story') }
  end

  it 'filters by source language (translated)' do
    visit authority_path(author)
    choose_sort('title')

    check 'toc-filter-translated'
    within '#sorted_card' do
      expect(page).to have_content('Beta Story')
      expect(page).to have_no_content('Alpha Poem')
    end
  end

  it 'uses the "other languages" checkbox to select or unselect all non-Hebrew source languages, kept in sync' do
    Chewy.strategy(:atomic) do
      create(:manifestation, title: 'Delta German', status: :published, author: author,
                             genre: 'prose', orig_lang: 'de', language: 'he')
    end

    visit authority_path(author)
    choose_sort('title')
    expect(page).to have_css('#sorted_card .manifestation-node', count: 3)
    # the parent count covers all translated languages (ru + de)
    expect(page).to have_css(".toc-facet-count[data-section='lang'][data-value='translated']", text: '(2)')

    # checking it selects every translated language, but not Hebrew
    check 'toc-filter-translated'
    expect(page).to have_checked_field('toc-filter-lang-ru')
    expect(page).to have_checked_field('toc-filter-lang-de')
    expect(page).to have_unchecked_field('toc-filter-lang-he')
    within('#sorted_card') { expect(page).to have_no_content('Alpha Poem') }

    # unchecking one language clears it, and filters by the rest
    uncheck 'toc-filter-lang-ru'
    expect(page).to have_unchecked_field('toc-filter-translated')
    expect(page).to have_checked_field('toc-filter-lang-de')
    within('#sorted_card') { expect(page).to have_no_content('Beta Story') }

    # manually selecting all translated languages sets it again
    check 'toc-filter-lang-ru'
    expect(page).to have_checked_field('toc-filter-translated')

    # a Hebrew selection doesn't affect it
    check 'toc-filter-lang-he'
    expect(page).to have_checked_field('toc-filter-translated')

    # unchecking it unselects every translated language, leaving Hebrew
    uncheck 'toc-filter-translated'
    expect(page).to have_unchecked_field('toc-filter-lang-ru')
    expect(page).to have_unchecked_field('toc-filter-lang-de')
    expect(page).to have_checked_field('toc-filter-lang-he')
    within('#sorted_card') { expect(page).to have_no_content('Delta German') }
  end

  it 'filters by upload-year date range and renders a histogram' do
    visit authority_path(author)
    choose_sort('title')

    btn = find(".toc-date-type[data-datefield='upload-year']")
    scroll_to(btn)
    btn.click
    expect(page).to have_css('#toc-date-histogram .toc-hist-bar', minimum: 1)

    from = find('#toc-date-from')
    scroll_to(from)
    from.set('2015')
    from.send_keys(:tab) # blur to fire the change handler
    within '#sorted_card' do
      expect(page).to have_content('Beta Story')
      expect(page).to have_no_content('Alpha Poem')
    end
  end

  it 'scrolls back to the top of the page after filtering while scrolled down' do
    # enough works to make the flat list taller than the viewport
    Chewy.strategy(:atomic) do
      create_list(:manifestation, 15, status: :published, author: author,
                                      genre: 'poetry', orig_lang: 'he', language: 'he')
    end

    visit authority_path(author)
    choose_sort('title')
    expect(page).to have_css('#sorted_card .manifestation-node', minimum: 15)

    # scroll to the bottom so the results sit above the viewport
    page.execute_script('window.scrollTo(0, document.body.scrollHeight)')
    expect(scroll_offset).to be > 0

    # filter down to the single translated work; the list shrinks dramatically
    check 'toc-filter-translated'
    within('#sorted_card') { expect(page).to have_content('Beta Story') }

    expect(scroll_offset).to eq 0
  end

  it 'scrolls back to the top of the page when activating filter mode while scrolled down' do
    # enough works to make the list taller than the viewport
    Chewy.strategy(:atomic) do
      create_list(:manifestation, 15, status: :published, author: author,
                                      genre: 'poetry', orig_lang: 'he', language: 'he')
    end

    visit authority_path(author)
    expect(page).to have_css('#browse_mainlist .manifestation-node', minimum: 15)

    page.execute_script('window.scrollTo(0, document.body.scrollHeight)')
    expect(scroll_offset).to be > 0

    # the sort/filter toggle stays reachable in the sticky header while scrolled
    find('#toc-filter-toggle').click
    expect(page).to have_css('#sorted_card .manifestation-node', minimum: 15)

    expect(scroll_offset).to eq 0
  end

  it 'scrolls back to the top of the page after dragging the date-range slider' do
    # uploaded well before the other two works, so raising the "from" year drops
    # all of them at once and the list shrinks dramatically
    Chewy.strategy(:atomic) do
      create_list(:manifestation, 15, status: :published, author: author,
                                      genre: 'poetry', orig_lang: 'he', language: 'he',
                                      publication_date: '2000-01-01')
    end

    visit authority_path(author)
    choose_sort('title')
    expect(page).to have_css('#sorted_card .manifestation-node', minimum: 15)

    # upload-year is the field that actually spans a range in this fixture
    btn = find(".toc-date-type[data-datefield='upload-year']")
    scroll_to(btn)
    btn.click
    expect(page).to have_css('#toc-date-histogram .toc-hist-bar', minimum: 2)

    # The filters pane is sticky with its own overflow; scroll the date slider
    # into the pane's visible area, then scroll the window down to the bottom.
    page.execute_script("document.getElementById('toc-date-handle-from').scrollIntoView({block: 'nearest'})")
    page.execute_script('window.scrollTo(0, document.body.scrollHeight)')
    expect(scroll_offset).to be > 0

    # drag the "from" handle to the middle of the track, narrowing the range
    find('#toc-date-handle-from').drag_to(find('#toc-date-range'), delay: 0.05)
    expect(page).to have_css('#sorted_card .manifestation-node', maximum: 5, visible: :visible)

    expect(scroll_offset).to eq 0
  end

  it 'clears all filters via the reset link' do
    visit authority_path(author)
    choose_sort('title')

    check 'toc-filter-genre-poetry'
    within('#sorted_card') { expect(page).to have_no_content('Beta Story') }

    find('#toc-filter-reset').click
    within '#sorted_card' do
      expect(page).to have_content('Alpha Poem')
      expect(page).to have_content('Beta Story')
    end
    expect(page).to have_no_css('.toc-filter-genre:checked')
  end

  describe 'date range widget (#1918)' do
    def show_upload_year_range
      visit authority_path(author)
      choose_sort('title')
      btn = find(".toc-date-type[data-datefield='upload-year']")
      scroll_to(btn)
      btn.click
      expect(page).to have_css('#toc-date-histogram .toc-hist-bar', minimum: 2)
      page.execute_script("document.getElementById('toc-date-reset').scrollIntoView({block: 'nearest'})")
    end

    def rect(selector)
      find(selector).rect
    end

    it 'fits both slider handles and both year fields inside the filters pane, the fields on one line' do
      show_upload_year_range

      pane = rect('#toc_filters_pane')
      %w(#toc-date-handle-from #toc-date-handle-to #toc-date-from #toc-date-to).each do |sel|
        r = rect(sel)
        expect(r.x).to be >= pane.x
        expect(r.x + r.width).to be <= pane.x + pane.width
      end

      from_field = rect('#toc-date-from')
      to_field = rect('#toc-date-to')
      expect(from_field.y).to eq(to_field.y)
      # RTL: "from" is the first, rightmost field
      expect(from_field.x).to be > to_field.x
      expect(find('#toc-date-from')[:placeholder]).to eq(I18n.t('author_toc_filters.from_year'))
      expect(find('#toc-date-to')[:placeholder]).to eq(I18n.t('author_toc_filters.to_year'))
    end

    it 'runs the slider right-to-left like the histogram: the "from" handle sits at the earliest-year end' do
      show_upload_year_range

      # the histogram is an RTL flex row, so its earliest year is its rightmost bar
      first_bar_x = page.evaluate_script("$('.toc-hist-bar').first().offset().left")
      last_bar_x = page.evaluate_script("$('.toc-hist-bar').last().offset().left")
      expect(first_bar_x).to be > last_bar_x

      track = rect('#toc-date-range')
      expect(rect('#toc-date-handle-from').x).to be > rect('#toc-date-handle-to').x
      # with the full range selected, the handles straddle the track's two ends
      from_handle = rect('#toc-date-handle-from')
      to_handle = rect('#toc-date-handle-to')
      expect(from_handle.x + (from_handle.width / 2)).to be_within(2).of(track.x + track.width)
      expect(to_handle.x + (to_handle.width / 2)).to be_within(2).of(track.x)

      # narrowing the "from" year moves the "from" handle leftward, into the track
      from = find('#toc-date-from')
      from.set('2015')
      from.send_keys(:tab)
      within('#sorted_card') { expect(page).to have_no_content('Alpha Poem') }
      moved = rect('#toc-date-handle-from')
      expect(moved.x + (moved.width / 2)).to be_within(2).of(track.x + (track.width / 2))
    end

    it 'clears only the date range via the date reset link, keeping the other filters' do
      Chewy.strategy(:atomic) do
        create(:manifestation, title: 'Gamma Poem', status: :published, author: author,
                               genre: 'poetry', orig_lang: 'he', language: 'he',
                               publication_date: '2020-06-01')
      end
      show_upload_year_range

      check 'toc-filter-genre-poetry'
      from = find('#toc-date-from')
      from.set('2015')
      from.send_keys(:tab)
      within '#sorted_card' do
        expect(page).to have_content('Gamma Poem')
        expect(page).to have_no_content('Alpha Poem')
      end

      find('#toc-date-reset').click
      within '#sorted_card' do
        expect(page).to have_content('Alpha Poem')
        expect(page).to have_content('Gamma Poem')
        expect(page).to have_no_content('Beta Story') # genre filter still applies
      end
      expect(page).to have_field('toc-date-from', with: '')
      expect(page).to have_field('toc-date-to', with: '')
      expect(page).to have_checked_field('toc-filter-genre-poetry')
      expect(page).to have_css(".toc-date-type.active[data-datefield='upload-year']")
    end
  end
end

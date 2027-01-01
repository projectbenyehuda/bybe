# frozen_string_literal: true

require 'rails_helper'

# Regression spec for by-wj3p: every change of the filters or of the sort order loaded a whole new page.
describe 'Lexicon entries list AJAX updates', :js, type: :system do
  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?

    create(:lex_entry, :person, status: :published, title: 'Abigail')
    create(:lex_entry, :person, status: :published, title: 'Zebulun')
    resize_window(width, 900)
    visit lexicon_entries_list_path
    page.execute_script('window.notReloaded = true')
  end

  let(:width) { 1400 }

  def expect_titles(*titles)
    expect(page).to have_css('#browse_mainlist li', count: titles.size)
    titles.each_with_index do |title, index|
      expect(page).to have_css("#browse_mainlist li:nth-child(#{index + 1})", text: title)
    end
    expect(page).to have_no_css('#PopupMask')
    expect(page.evaluate_script('window.notReloaded')).to be(true)
  end

  it 'filters, removes a filter, sorts and resets without reloading the page' do
    fill_in 'name_filter', with: 'Zeb'
    expect_titles('Zebulun')

    find('.filters .tag-x').click
    expect_titles('Abigail', 'Zebulun')

    select I18n.t(:alefbet_desc), from: 'sort_by_select'
    expect_titles('Zebulun', 'Abigail')

    fill_in 'name_filter', with: 'Abi'
    expect_titles('Abigail')

    find('.reset').click
    expect_titles('Zebulun', 'Abigail') # the sort order is kept
  end

  it 'keeps the focus and the cursor in the field' do
    fill_in 'name_filter', with: 'Zbulun'
    expect_titles

    find_by_id('name_filter').send_keys(:home, :right, 'e')
    expect_titles('Zebulun')

    expect(page).to have_css('#name_filter:focus')
    expect(page.evaluate_script('document.activeElement.selectionStart')).to eq(2)
  end

  it 'keeps what is typed while a request is running' do
    gate = Queue.new
    calls = 0
    allow(LexEntry).to receive(:publicly_listed).and_wrap_original do |original|
      calls += 1
      gate.pop(timeout: 10) if calls == 1
      original.call
    end

    fill_in 'name_filter', with: 'Ab'
    expect(page).to have_css('#PopupMask')
    page.driver.browser.switch_to.active_element.send_keys('sent')
    gate << true

    expect(page).to have_css('.filters .tag', text: 'Absent')
    expect_titles
    expect(page).to have_field('name_filter', with: 'Absent')
  end

  it 'lifts the spinner when a request fails' do
    page.execute_script("document.getElementById('authors_filters').action = '/no-such-page'")
    page.execute_script("$('#authors_filters').on('ajax:error', () => $('body').addClass('request-failed'))")

    fill_in 'name_filter', with: 'Zeb'
    expect(page).to have_css('body.request-failed')
    expect_titles('Abigail', 'Zebulun')
  end

  context 'when the columns are stacked but the filters apply by themselves' do
    let(:width) { 900 }

    it 'keeps the filter panel open' do
      find_by_id('lex-mobile-filter-toggle').click
      fill_in 'name_filter', with: 'Zeb'

      expect_titles('Zebulun')
      expect(page).to have_css('#lex-filter-card', visible: :visible)
      expect(page).to have_css('#lex-mobile-filter-toggle[aria-expanded="true"]')
    end
  end
end

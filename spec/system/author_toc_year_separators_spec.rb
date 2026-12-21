# frozen_string_literal: true

require 'rails_helper'

# Issue #1483: in the flat list sorted by a date, the year is shown once per year
# group in a separator row, instead of next to every text.
describe 'Author TOC year separators in date-sorted flat list', :js, type: :system do
  let(:author) { create(:authority, name: 'Separator Author') }

  def make_text(title, date)
    Chewy.strategy(:atomic) do
      create(:manifestation, title: title, status: :published, author: author,
                             genre: 'poetry', orig_lang: 'he', language: 'he',
                             expression_date: date)
    end
  end

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?

    make_text('Alpha Poem', 'תשל"ג, 1973')
    make_text('Beta Poem', '1973')
    make_text('Gamma Poem', '1981')
  end

  after { Chewy.massacre }

  def choose_sort(value)
    find("#sort_by option[value='#{value}']").select_option
  end

  def separator_years
    all('#sorted_card .toc-year-separator', visible: :visible).map(&:text)
  end

  it 'shows one separator per year, in sort order, and hides the per-text dates' do
    visit authority_path(author)
    expect(page).to have_css('#browse_mainlist')

    choose_sort('pubdate_asc')
    expect(page).to have_css('#sorted_card .toc-year-separator', count: 2)
    expect(separator_years).to eq(%w(1973 1981))
    # the 1973 separator heads both 1973 texts, the 1981 one heads the last text
    expect(page).to have_css('.toc-year-separator[data-year="1973"] + .manifestation-node ' \
                             '+ .manifestation-node + .toc-year-separator[data-year="1981"]')
    expect(page).to have_no_css('#sorted_card .metadata-pubdate', visible: :visible)

    choose_sort('pubdate_desc')
    expect(page).to have_css('#sorted_card .toc-year-separator:first-child[data-year="1981"]')
    expect(separator_years).to eq(%w(1981 1973))
  end

  it 'hides the separator of a year whose texts are all filtered out' do
    visit authority_path(author)
    choose_sort('pubdate_asc')
    expect(page).to have_css('#sorted_card .toc-year-separator', count: 2)

    fill_in 'toc-filter-name', with: 'Gamma'
    expect(page).to have_css('.toc-year-separator[data-year="1973"]', visible: :hidden)
    expect(separator_years).to eq(%w(1981))
  end

  it 'shows no separators in non-date sorts' do
    visit authority_path(author)
    choose_sort('title')
    expect(page).to have_css('#sorted_card .manifestation-node', count: 3)
    expect(page).to have_no_css('#sorted_card .toc-year-separator', visible: :all)
  end
end

# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'LexCitation text links in the verification workbench', :js, type: :system do
  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
    login_as_lexicon_editor
  end

  let!(:target_entry) { create(:lex_file, :publication, title: 'שדות ומזוודות').lex_entry }

  let!(:person) { create(:lex_person, birthdate: '1927', gender: :male) }

  let!(:entry) { create(:lex_entry, title: 'עמוס קינן', lex_item: person, status: :draft) }

  let!(:lex_file) do
    file_path = Rails.root.join('tmp/test_citation_text_links.php')
    File.write(file_path, '<html><body><h1>עמוס קינן</h1></body></html>')
    create(:lex_file,
           lex_entry: entry,
           fname: 'test_citation_text_links.php',
           full_path: file_path.to_s,
           status: :ingested,
           entrytype: :person)
  end

  let!(:citation) do
    create(:lex_citation,
           person: person,
           authors_count: 0,
           title: 'כל העסק מתפרק בכלל',
           from_publication: 'בספרו: שדות ומזוודות : תזות על הדרמה העברית',
           link: nil,
           text_links: [{ 'text' => 'שדות ומזוודות', 'entry_id' => target_entry.id }])
  end

  after { FileUtils.rm_f(Rails.root.join('tmp/test_citation_text_links.php')) }

  it 'renders the text link inside the citation publication line' do
    visit "/lex/verification/#{entry.id}"

    within "#citation-#{citation.id}" do
      expect(page).to have_link('שדות ומזוודות', href: "/lex/entries/#{target_entry.id}")
    end
  end

  it 'shows the existing text link in the citation edit modal' do
    visit "/lex/verification/#{entry.id}"

    within "#citation-#{citation.id}" do
      click_button I18n.t('lexicon.verification.migrated.edit')
    end

    expect(page).to have_css('#generalDlg.show', wait: 5)

    within '#generalDlg' do
      expect(page).to have_css('#text-links-list .badge', text: 'שדות ומזוודות', wait: 5)
    end
  end

  it 'adds a link to an arbitrary URL from the citation edit modal' do
    visit "/lex/verification/#{entry.id}"

    within "#citation-#{citation.id}" do
      click_button I18n.t('lexicon.verification.migrated.edit')
    end

    expect(page).to have_css('#generalDlg.show', wait: 5)

    within '#generalDlg' do
      expect(page).to have_css('#text-links-list .badge', text: 'שדות ומזוודות', wait: 5)
      fill_in 'text_link_text', with: 'תזות על הדרמה העברית'
      fill_in 'text_link_url', with: 'http://example.com/theses'
      click_button I18n.t(:add)

      expect(page).to have_css('#text-links-list .badge', text: 'תזות על הדרמה העברית', wait: 5)
    end

    expect(citation.reload.text_links).to include({ 'text' => 'תזות על הדרמה העברית',
                                                    'url' => 'http://example.com/theses' })
  end

  describe 'choosing between an entry and a URL as the link target' do
    # Chewy indices are not rolled back with the database, so entries imported for the
    # autocomplete would otherwise pile up across examples.
    after { Chewy.massacre }

    before { import_and_await(LexEntriesAutocompleteIndex, [target_entry]) }

    it 'clears the one target when the other is set' do
      visit "/lex/verification/#{entry.id}"

      within "#citation-#{citation.id}" do
        click_button I18n.t('lexicon.verification.migrated.edit')
      end

      expect(page).to have_css('#generalDlg.show', wait: 5)

      within '#generalDlg' do
        expect(page).to have_field('text_link_url', wait: 5)

        fill_in 'text_link_url', with: 'http://example.com/theses'
        fill_in 'text_link_entry_autocomplete', with: 'שדות'
      end
      # the autocomplete menu is appended to <body>, outside the modal
      find('ul.ui-autocomplete li', text: 'שדות ומזוודות', wait: 5).click

      within '#generalDlg' do
        expect(page).to have_field('text_link_url', with: '')
        expect(page).to have_field('text_link_entry_id', type: :hidden, with: target_entry.id.to_s)

        fill_in 'text_link_url', with: 'http://example.com/other'

        expect(page).to have_field('text_link_entry_autocomplete', with: '')
        expect(page).to have_field('text_link_entry_id', type: :hidden, with: '')
      end
    end
  end

  # GH #1853: the menu must hold every match, scroll rather than run off-screen, and put
  # people ahead of the works named after them.
  describe 'the entry suggestion menu' do
    after { Chewy.massacre }

    let!(:people) { Array.new(3) { |i| create(:lex_entry, :person, title: "שדות אדם #{i}") } }

    before do
      create_list(:lex_entry, 30, :publication, title: 'שדות כותר')
      import_and_await(LexEntriesAutocompleteIndex, LexEntry.all)
    end

    it 'scrolls through all matches, people first' do
      visit "/lex/verification/#{entry.id}"

      within "#citation-#{citation.id}" do
        click_button I18n.t('lexicon.verification.migrated.edit')
      end

      expect(page).to have_css('#generalDlg.show', wait: 5)
      within('#generalDlg') { fill_in 'text_link_entry_autocomplete', with: 'שדות' }

      # 3 people + 30 publications + the target entry from the outer setup
      expect(page).to have_css('ul.ui-autocomplete li.ui-menu-item', count: 34, wait: 5)

      labels = all('ul.ui-autocomplete li.ui-menu-item').map(&:text)
      expect(labels.first(3)).to eq(people.map { |p| "#{p.title} (#{I18n.t('lexicon.entry_types.person')})" })

      menu = find('ul.ui-autocomplete')
      expect(menu.evaluate_script('getComputedStyle(this).overflowY')).to eq('auto')
      expect(menu.evaluate_script('this.scrollHeight > this.clientHeight')).to be(true)
    end

    # jQuery UI would otherwise widen the menu to fit its longest suggestion
    it 'is as wide as its field even when a suggestion is longer' do
      import_and_await(LexEntriesAutocompleteIndex,
                       [create(:lex_entry, :publication, title: "שדות #{'ומזוודות ארוכות מאוד ' * 6}")])
      visit "/lex/verification/#{entry.id}"
      within("#citation-#{citation.id}") { click_button I18n.t('lexicon.verification.migrated.edit') }
      expect(page).to have_css('#generalDlg.show', wait: 5)
      within('#generalDlg') { fill_in 'text_link_entry_autocomplete', with: 'שדות' }
      expect(page).to have_css('ul.ui-autocomplete li.ui-menu-item', minimum: 1, wait: 5)

      widths = page.evaluate_script(<<~JS)
        [document.querySelector('ul.ui-autocomplete').offsetWidth,
         document.getElementById('text_link_entry_autocomplete').offsetWidth]
      JS
      expect(widths.first).to eq(widths.last)
    end
  end
end

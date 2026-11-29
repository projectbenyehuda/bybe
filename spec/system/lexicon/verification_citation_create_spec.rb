# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Adding a citation from the verification page', :js, type: :system do
  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
    login_as_lexicon_editor
  end

  let(:entry) { create(:lex_entry, :person, status: :draft) }
  let(:person) { entry.lex_item }
  let!(:existing_citation) { create(:lex_citation, person: person, title: 'מראה מקום קיים') }

  it 'reloads the verification view so the new citation shows' do
    visit lexicon_verification_path(entry)
    expect(page).to have_css("#citation-#{existing_citation.id}")

    click_on I18n.t('lexicon.verification.migrated.add_citation')

    within('#generalDlg') do
      fill_in 'lex_citation_title', with: 'מראה מקום חדש'
      fill_in 'lex_citation_from_publication', with: 'כתב עת כלשהו'
      click_on I18n.t(:save)
    end

    # The page reloads, so the new card appears in the migrated pane without any manual refresh
    expect(page).to have_css('.citation-card', text: 'מראה מקום חדש', wait: 10)

    new_citation = person.citations.reload.find_by!(title: 'מראה מקום חדש')
    expect(page).to have_css("#citation-#{new_citation.id}")
    expect(page).to have_css("#citation-#{existing_citation.id}")
  end

  context 'when the person has a citation sub-heading' do
    let(:group) { create(:lex_citation_group, person: person, title: 'ספרים') }
    let!(:grouped_citation) do
      create(:lex_citation, person: person, citation_group: group, title: 'מראה מקום בקבוצה')
    end

    it 'adds a citation from within the sub-heading, assigning it to that heading' do
      visit lexicon_verification_path(entry)
      expect(page).to have_css("#citation-#{grouped_citation.id}")

      within('.citation-group', text: 'ספרים') do
        click_on I18n.t('lexicon.verification.migrated.add_citation_to_heading')
      end

      within('#generalDlg') do
        expect(page).to have_select('lex_citation[lex_citation_group_id]', selected: 'ספרים')
        fill_in 'lex_citation_title', with: 'מראה מקום חדש בקבוצה'
        click_on I18n.t(:save)
      end

      expect(page).to have_css('.citation-group', text: 'מראה מקום חדש בקבוצה', wait: 10)
      new_citation = person.citations.reload.find_by!(title: 'מראה מקום חדש בקבוצה')
      expect(new_citation.citation_group).to eq(group)
      within(find('.citation-group', text: 'מראה מקום בקבוצה')) do
        expect(page).to have_css("#citation-#{new_citation.id}")
      end
    end
  end
end

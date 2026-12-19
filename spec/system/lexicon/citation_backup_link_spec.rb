# frozen_string_literal: true

require 'rails_helper'

# A legacy citation could carry, besides the link to its text, a '*' link to a backup copy of it.
# Once ingested, that backup file is shown on the public entry page as a bracketed [גיבוי] link right
# after the main link. (The verification page already lists the backup on its own line.)
# See GH #1856.
RSpec.describe 'Citation backup file link', :js, type: :system do
  let(:person) { create(:lex_person) }
  let!(:entry) { create(:lex_entry, :person, title: 'Test Person', lex_item: person, status: :published) }
  let(:backup_text) { I18n.t('lexicon.citations.backup_link') }

  let!(:citation) do
    create(:lex_citation, person: person, authors_count: 0, title: 'מאמר ראשון',
                          link: 'http://example.com/article').tap do |c|
      c.backup_file.attach(io: StringIO.new('%PDF'), filename: 'backup.pdf', content_type: 'application/pdf')
    end
  end

  let!(:citation_without_backup) do
    create(:lex_citation, person: person, authors_count: 0, title: 'מאמר שני',
                          link: 'http://example.com/other')
  end

  let(:backup_href) { rails_blob_path(citation.backup_file, disposition: :inline) }

  before { skip 'WebDriver not available or misconfigured' unless webdriver_available? }

  it 'shows the backup link after the main link on the public entry page' do
    visit lexicon_entry_path(entry)

    citation_li = find('li', text: 'מאמר ראשון')
    expect(citation_li).to have_link('מאמר ראשון', href: 'http://example.com/article')
    expect(citation_li).to have_link(backup_text, href: backup_href)
    expect(citation_li).to have_text("מאמר ראשון [#{backup_text}]")

    expect(find('li', text: 'מאמר שני')).to have_no_link(backup_text)
  end
end

# frozen_string_literal: true

require 'rails_helper'

# The author TOC page renders the collections the authority is credited on through the same
# shared/manage_collection partial as /collections/:id/manage, so a paratext or a placeholder is
# edited in the same #generalDlg dialog and a successful save refreshes every copy of the item on
# the page. A collection the authority is credited on in several roles is listed once per role
# section, so its items are on that page more than once.
RSpec.describe 'Collection item edit dialog on the author TOC page', :js, type: :system do
  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
  end

  let!(:author) { create(:authority, name: 'TOC Author') }
  let!(:collection) { create(:collection, title: 'TOC Volume', collection_type: :volume) }
  let!(:credit_as_author) do
    create(:involved_authority, authority: author, item: collection, role: 'author')
  end
  let!(:credit_as_translator) do
    create(:involved_authority, authority: author, item: collection, role: 'translator')
  end
  let!(:paratext) do
    create(:collection_item, collection: collection, paratext: true, markdown: 'original note',
                             alt_title: 'Original title', seqno: 1)
  end
  let!(:placeholder) do
    create(:collection_item, collection: collection, alt_title: 'Placeholder title', seqno: 2)
  end

  after { Chewy.massacre }

  # Both role sections list the collection at collection level, so every item is rendered twice.
  def open_dialog(collection_item)
    expect(page).to have_css("[data-ci-id='#{collection_item.id}']", count: 2)
    first("[data-ci-id='#{collection_item.id}'] .ci_title").double_click
    expect(page).to have_css('#generalDlg.show', wait: 5)
    wait_until_modal_shown('#generalDlg')
  end

  it 'saves on double click and refreshes both copies of the item' do
    login_as_catalog_editor
    visit authors_manage_toc_path(author)

    # One double click opens one dialog: the handler is bound once per page from an asset, while
    # this page renders the collection card (and with it the item) once per role section.
    page.execute_script(<<~JS)
      window.openModalCalls = 0;
      var openModalOriginal = window.openModal;
      window.openModal = function() {
        window.openModalCalls += 1;
        return openModalOriginal.apply(this, arguments);
      };
    JS

    open_dialog(paratext)
    expect(page.evaluate_script('window.openModalCalls')).to eq(1)

    within('#generalDlg') do
      expect(page).to have_css('.modal-title', text: I18n.t('collection_items.edit.edit_item'))
      fill_in 'collection_item_alt_title', with: 'Updated title'
      fill_in 'collection_item_markdown', with: 'updated note'
      click_button I18n.t(:save)
    end

    expect(page).to have_no_css('#generalDlg.show')
    expect(paratext.reload.alt_title).to eq('Updated title')
    expect(paratext.markdown).to eq('updated note')

    expect(page).to have_css("[data-ci-id='#{paratext.id}']", count: 2)
    all("[data-ci-id='#{paratext.id}']").each do |copy|
      within(copy) do
        expect(page).to have_css('.ci_title', text: 'Updated title')
        expect(page).to have_css('.paramarkdown', text: 'updated note')
      end
    end
  end

  it 're-renders the form with the validation error when the markdown is cleared' do
    login_as_catalog_editor
    visit authors_manage_toc_path(author)

    open_dialog(paratext)
    within('#generalDlg') do
      fill_in 'collection_item_alt_title', with: 'Draft title'
      fill_in 'collection_item_markdown', with: ''
      click_button I18n.t(:save)

      expect(page).to have_css('.invalid-feedback', text: I18n.t('errors.messages.blank'), wait: 5)
      expect(page).to have_field('collection_item_alt_title', with: 'Draft title')
      expect(page).to have_field('collection_item_markdown', with: '')
    end
    expect(page).to have_css('#generalDlg.show')

    expect(paratext.reload.alt_title).to eq('Original title')
    expect(paratext.markdown).to eq('original note')
  end

  it 'discards the edit when the dialog is cancelled' do
    login_as_catalog_editor
    visit authors_manage_toc_path(author)

    open_dialog(placeholder)
    within('#generalDlg') do
      # A placeholder has no markdown, only a title
      expect(page).to have_field('collection_item_alt_title', with: 'Placeholder title')
      expect(page).to have_no_field('collection_item_markdown')

      fill_in 'collection_item_alt_title', with: 'Discarded title'
      click_button I18n.t(:cancel)
    end

    expect(page).to have_no_css('#generalDlg.show')
    expect(placeholder.reload.alt_title).to eq('Placeholder title')
    expect(page).to have_css("[data-ci-id='#{placeholder.id}'] .ci_title",
                             text: 'Placeholder title', count: 2)
  end
end

# frozen_string_literal: true

require 'rails_helper'

# The edit form of a collection item is loaded on demand into the #generalDlg dialog and submitted
# remotely: a successful save closes the dialog and refreshes every copy of the item on the page,
# a validation error re-renders the form inside the still-open dialog, and Cancel discards the edit.
RSpec.describe 'Collection item edit dialog', :js, type: :system do
  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
  end

  let!(:collection) do
    create(:collection, title: 'Edited Collection', collection_type: :volume)
  end
  let!(:paratext) do
    create(:collection_item, collection: collection, paratext: true, markdown: 'original note',
                             alt_title: 'Original title', seqno: 1)
  end
  let!(:placeholder) do
    create(:collection_item, collection: collection, alt_title: 'Placeholder title', seqno: 2)
  end

  after { Chewy.massacre }

  def open_dialog_by_double_click(collection_item)
    within("[data-ci-id='#{collection_item.id}']:not(.spec-copy)") { find('.ci_title').double_click }
    expect(page).to have_css('#generalDlg.show', wait: 5)
    wait_until_modal_shown('#generalDlg')
  end

  it 'saves on double click and refreshes every copy of the item' do
    login_as_catalog_editor
    visit collection_manage_path(collection)

    # The update targets every copy of the item by its shared data-ci-id, but the manage tree
    # renders each item once (it refuses to descend into a collection twice), so a second copy is
    # duplicated in the DOM here to prove the first copy is not the only one refreshed.
    page.execute_script(<<~JS, "[data-ci-id='#{paratext.id}']")
      var copy = document.querySelector(arguments[0]).cloneNode(true);
      copy.classList.add('spec-copy');
      document.querySelector(arguments[0]).parentNode.appendChild(copy);
    JS
    expect(page).to have_css("[data-ci-id='#{paratext.id}']", count: 2)

    open_dialog_by_double_click(paratext)
    within('#generalDlg') do
      expect(page).to have_css('.modal-title', text: I18n.t('collection_items.edit.edit_item'))
      fill_in 'collection_item_alt_title', with: 'Updated title'
      fill_in 'collection_item_markdown', with: 'updated note'
      click_button I18n.t(:save)
    end

    expect(page).to have_no_css('#generalDlg.show')
    expect(paratext.reload.alt_title).to eq('Updated title')
    expect(paratext.markdown).to eq('updated note')

    ["[data-ci-id='#{paratext.id}']:not(.spec-copy)", '.spec-copy'].each do |scope|
      within(scope) do
        expect(page).to have_css('.ci_title', text: 'Updated title')
        expect(page).to have_css('.paramarkdown', text: 'updated note')
      end
    end
  end

  it 're-renders the form with the validation error when the markdown is cleared' do
    login_as_catalog_editor
    visit collection_manage_path(collection)

    within("[data-ci-id='#{paratext.id}'] .editable") { click_link I18n.t(:edit) }
    expect(page).to have_css('#generalDlg.show', wait: 5)

    within('#generalDlg') do
      wait_until_modal_shown('#generalDlg')
      fill_in 'collection_item_alt_title', with: 'Draft title'
      fill_in 'collection_item_markdown', with: ''
      click_button I18n.t(:save)

      # The 422 response is rendered back into the dialog, so the form keeps what was typed and
      # shows why it was refused.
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
    visit collection_manage_path(collection)

    within("[data-ci-id='#{placeholder.id}'] .editable") { click_link I18n.t(:edit) }
    expect(page).to have_css('#generalDlg.show', wait: 5)

    within('#generalDlg') do
      wait_until_modal_shown('#generalDlg')
      # A placeholder has no markdown, only a title
      expect(page).to have_field('collection_item_alt_title', with: 'Placeholder title')
      expect(page).to have_no_field('collection_item_markdown')

      fill_in 'collection_item_alt_title', with: 'Discarded title'
      click_button I18n.t(:cancel)
    end

    expect(page).to have_no_css('#generalDlg.show')
    expect(placeholder.reload.alt_title).to eq('Placeholder title')
    expect(page).to have_css("[data-ci-id='#{placeholder.id}'] .ci_title", text: 'Placeholder title')
  end
end

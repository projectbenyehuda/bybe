# frozen_string_literal: true

require 'rails_helper'

# The manage_collection asset opens the edit dialog of a paratext or a placeholder on a double
# click and submits its form remotely: a successful save closes the dialog and refreshes every copy
# of the item on the page, a validation error re-renders the form inside the still-open dialog, and
# Cancel discards the edit.
#
# The collection manage page and the author TOC page render the collection cards through the same
# partial, so the item behaves the same on both; the difference is that the author TOC page lists a
# collection the authority is credited on in several roles once per role section, which puts the
# same item on the page more than once.
RSpec.describe 'Manage collection', :js, type: :system do
  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
  end

  after { Chewy.massacre }

  def open_dialog_by_double_click(collection_item)
    # Scrolled into view here because the title span is only a text line tall: when Selenium does
    # its own scrolling, the click can land a few pixels away from it, on the card around it.
    row = first("[data-ci-id='#{collection_item.id}']")
    page.execute_script('arguments[0].scrollIntoView({block: "center", behavior: "instant"})', row)
    row.find('.ci_title').double_click
    expect(page).to have_css('#generalDlg.show', wait: 5)
    wait_until_modal_shown('#generalDlg')
  end

  context 'when a collection is edited' do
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

    it 'reveals and hides the details form of the collection' do
      login_as_catalog_editor
      visit collection_manage_path(collection)

      expect(page).to have_no_css('.editable_edit', visible: true)
      find('.editcolbutton').click
      expect(page).to have_css('.editable_edit', visible: true)
      within('.editable_edit') do
        expect(page).to have_css(%(input[name="collection[title]"][value="Edited Collection"]))
      end

      find('.cancel_editable_edit').click
      expect(page).to have_no_css('.editable_edit', visible: true)
    end

    it 'saves the edit on double click' do
      login_as_catalog_editor
      visit collection_manage_path(collection)

      open_dialog_by_double_click(paratext)
      within('#generalDlg') do
        expect(page).to have_css('.modal-title', text: I18n.t('collection_items.edit.edit_item'))
        # A paratext keeps its title optional, hence the hint and no required marker
        expect(page).to have_css('.form-text',
                                 text: I18n.t('simple_form.hints.collection_item.alt_title'))
        expect(find('#collection_item_alt_title')[:required]).to eq('false')
        expect(find('#collection_item_markdown')[:required]).to eq('false')

        fill_in 'collection_item_alt_title', with: 'Updated title'
        fill_in 'collection_item_markdown', with: 'updated note'
        click_button I18n.t(:save)
      end

      expect(page).to have_no_css('#generalDlg.show')
      expect(paratext.reload.alt_title).to eq('Updated title')
      expect(paratext.markdown).to eq('updated note')
      within("[data-ci-id='#{paratext.id}']") do
        expect(page).to have_css('.ci_title', text: 'Updated title')
        expect(page).to have_css('.paramarkdown', text: 'updated note')
      end
    end

    it 're-renders the form with the validation error when the markdown is cleared' do
      login_as_catalog_editor
      visit collection_manage_path(collection)

      open_dialog_by_double_click(paratext)
      within('#generalDlg') do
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

      open_dialog_by_double_click(placeholder)
      within('#generalDlg') do
        # A placeholder has no markdown, only a required title
        expect(page).to have_field('collection_item_alt_title', with: 'Placeholder title')
        expect(page).to have_no_field('collection_item_markdown')
        expect(find('#collection_item_alt_title')[:required]).to eq('true')
        expect(page).to have_no_css('.form-text')

        fill_in 'collection_item_alt_title', with: 'Discarded title'
        click_button I18n.t(:cancel)
      end

      expect(page).to have_no_css('#generalDlg.show')
      expect(placeholder.reload.alt_title).to eq('Placeholder title')
      expect(page).to have_css("[data-ci-id='#{placeholder.id}'] .ci_title",
                               text: 'Placeholder title')
    end
  end

  context 'when the author TOC is edited' do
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

    it 'saves the edit on double click and refreshes both copies of the item' do
      login_as_catalog_editor
      visit authors_manage_toc_path(author)

      expect(page).to have_css("[data-ci-id='#{paratext.id}']", count: 2)

      # One double click opens one dialog: the handler is bound once per page from the asset, while
      # this page renders the collection card (and with it the item) once per role section.
      page.execute_script(<<~JS)
        window.openModalCalls = 0;
        var openModalOriginal = window.openModal;
        window.openModal = function() {
          window.openModalCalls += 1;
          return openModalOriginal.apply(this, arguments);
        };
      JS

      open_dialog_by_double_click(paratext)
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

      open_dialog_by_double_click(paratext)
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

      open_dialog_by_double_click(placeholder)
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
end

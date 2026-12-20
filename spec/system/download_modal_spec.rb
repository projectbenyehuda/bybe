# frozen_string_literal: true

require 'rails_helper'

describe 'Download modal', :js, type: :system do
  let(:work) { create(:work) }
  let(:expression) { create(:expression, work: work) }
  let(:manifestation) do
    create(:manifestation,
           expression: expression,
           title: 'Test Manifestation',
           markdown: "# Test\n\nContent here")
  end

  before do
    manifestation # ensure it exists
  end

  it 'works correctly on repeated uses without page reload' do
    visit manifestation_path(manifestation)

    # First download attempt - click the download icon
    find('a.download[data-target="#downloadDlg"]').click
    expect(page).to have_css('#downloadDlg', visible: true, wait: 10)

    # Select format and submit
    within '#downloadDlg' do
      page.execute_script('arguments[0].click()', find('#format_pdf'))
      click_button I18n.t(:download)
    end

    # Modal should close (Capybara will wait for it to disappear)
    expect(page).to have_no_selector('#downloadDlg', visible: true)

    # Second download attempt (without page reload)
    find('a.download[data-target="#downloadDlg"]').click
    expect(page).to have_css('#downloadDlg', visible: true, wait: 10)

    # Select format and submit again
    within '#downloadDlg' do
      page.execute_script('arguments[0].click()', find('#format_html'))
      click_button I18n.t(:download)
    end

    # Modal should close again (Capybara will wait for it to disappear)
    expect(page).to have_no_selector('#downloadDlg', visible: true)

    # The test passes if we get here without errors or hanging
  end

  it 'works correctly for collections' do
    collection = create(:collection, title: 'Test Collection')
    create(:collection_item, collection: collection, item: manifestation, seqno: 1)

    visit collection_path(collection)

    # First download attempt - find download button by data-target
    find('[data-target="#downloadDlg"]').click
    expect(page).to have_css('#downloadDlg', visible: true, wait: 10)

    # Select format and submit
    within '#downloadDlg' do
      page.execute_script('arguments[0].click()', find('#format_epub'))
      click_button I18n.t(:download)
    end

    # Modal should close (Capybara will wait for it to disappear)
    expect(page).to have_no_selector('#downloadDlg', visible: true)

    # Second download attempt
    find('[data-target="#downloadDlg"]').click
    expect(page).to have_css('#downloadDlg', visible: true, wait: 10)

    # The download button should still be enabled
    within '#downloadDlg' do
      expect(page).to have_button(I18n.t(:download), disabled: false)
      page.execute_script('arguments[0].click()', find('#format_pdf'))
      click_button I18n.t(:download)
    end

    # Modal should close again (Capybara will wait for it to disappear)
    expect(page).to have_no_selector('#downloadDlg', visible: true)
  end

  # Issue: the format choices took too much vertical space; they are laid out in two columns on wider screens.
  describe 'format choices layout' do
    before do
      skip 'WebDriver not available or misconfigured' unless webdriver_available?
    end

    def format_label_rect(format)
      find("#format_#{format}", visible: :all).find(:xpath, './ancestor::label')
                                              .evaluate_script('this.getBoundingClientRect().toJSON()')
    end

    def open_download_dialog(trigger = 'a.download[data-target="#downloadDlg"]')
      visit manifestation_path(manifestation)
      find(trigger).click
      expect(page).to have_css('#downloadDlg', visible: true, wait: 10)
      wait_until_modal_shown('#downloadDlg')
    end

    it 'shows the formats in two columns, filled row by row from the right' do
      open_download_dialog

      pdf = format_label_rect('pdf')
      html = format_label_rect('html')
      docx = format_label_rect('docx')

      expect(html['top']).to be_within(2).of(pdf['top'])
      expect(html['right']).to be < pdf['right'] # RTL: first column on the right
      expect(docx['top']).to be > pdf['bottom']
      expect(docx['right']).to be_within(2).of(pdf['right'])
    end

    context 'with a narrow (mobile) viewport', :narrow_viewport do
      it 'shows the formats in a single column' do
        resize_window(390, 844)
        open_download_dialog('.chapters-and-icons-mobile .icons-group-v02 > .download')

        pdf = format_label_rect('pdf')
        html = format_label_rect('html')
        expect(html['top']).to be > pdf['bottom']
      end
    end
  end
end

# frozen_string_literal: true

require 'rails_helper'

# Issue #1333: in the collection download/print dialogs, selectable texts are shown nested under their
# sections (sub-collections), and a whole section can be selected at once.
RSpec.describe 'Collection download/print dialogs grouped by section', :js, type: :system do
  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
  end

  after do
    Chewy.massacre
  end

  let!(:collection) do
    Chewy.strategy(:atomic) do
      col = create(:collection, collection_type: :volume, title: 'Test Volume')
      section = create(:collection, collection_type: :series, title: 'First Section')
      col.collection_items.create!(item: create(:manifestation, title: 'Loose Text', status: :published), seqno: 1)
      col.collection_items.create!(item: section, seqno: 2)
      section.collection_items.create!(item: create(:manifestation, title: 'Section Text A', status: :published),
                                       seqno: 1)
      section.collection_items.create!(item: create(:manifestation, title: 'Section Text B', status: :published),
                                       seqno: 2)
      col
    end
  end

  def open_partial_selection(icon_selector, dialog_selector)
    visit collection_path(collection)
    find(icon_selector).click
    expect(page).to have_css(dialog_selector, visible: true, wait: 10)
    wait_until_modal_shown(dialog_selector)
    within(dialog_selector) do
      find('.search-mobile-option[data-scope="partial"]').click
    end
  end

  describe 'download dialog' do
    before { open_partial_selection('.by-icon-v02.download', '#downloadDlg') }

    it 'shows section texts nested under the section heading' do
      within('#texts-to-save') do
        section = find('li.selection-section', text: 'First Section')
        expect(section).to have_css('.selection-section-title', text: 'First Section')
        expect(section).to have_css('li', text: 'Section Text A')
        expect(section).to have_css('li', text: 'Section Text B')
        expect(section).to have_no_css('li', text: 'Loose Text')
        expect(page).to have_css('.multiselect_checkbox', count: 3)
      end
    end

    it 'selects and deselects all of a section\'s texts via the section checkbox' do
      section = find('#texts-to-save li.selection-section')
      section.find('.section-checkbox').check

      expect(page).to have_css('#selected-count', text: '2')
      expect(section).to have_css('.multiselect_checkbox:checked', count: 2)
      expect(page).to have_no_css('#texts-to-save > ol > li:not(.selection-section) .multiselect_checkbox:checked')

      section.find('.section-checkbox').uncheck
      expect(page).to have_css('#selected-count', text: '0')
    end

    it 'shows the section checkbox as partially selected when only some of its texts are selected' do
      section = find('#texts-to-save li.selection-section')
      section.find('li', text: 'Section Text A').find('.multiselect_checkbox').check
      expect(page).to have_css('#selected-count', text: '1')

      section_checkbox = section.find('.section-checkbox')
      expect(section_checkbox.evaluate_script('this.indeterminate')).to be true
      expect(section_checkbox).not_to be_checked

      section.find('li', text: 'Section Text B').find('.multiselect_checkbox').check
      expect(page).to have_css('#selected-count', text: '2')
      expect(section).to have_css('.section-checkbox:checked')
      expect(section_checkbox.evaluate_script('this.indeterminate')).to be false
    end

    it 'checks section checkboxes when selecting all' do
      find('#select-all-checkbox').check
      expect(page).to have_css('#selected-count', text: '3')
      expect(page).to have_css('#texts-to-save .section-checkbox:checked')
    end
  end

  describe 'print dialog' do
    before { open_partial_selection('.by-icon-v02.printbutton', '#printDlg') }

    it 'selects all of a section\'s texts via the section checkbox' do
      section = find('#texts-to-print li.selection-section', text: 'First Section')
      section.find('.section-checkbox').check

      expect(page).to have_css('#print-selected-count', text: '2')
      expect(section).to have_css('.print-multiselect_checkbox:checked', count: 2)
    end
  end
end

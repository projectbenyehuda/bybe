# frozen_string_literal: true

require 'rails_helper'

# Regression spec for GitHub issue #989: on phones, most of the user anthologies feature was hidden
# (list switcher, anthology actions, multi-select), unreachable, or covered by the folded panel.
RSpec.describe 'User anthologies on mobile', :js, :narrow_viewport, type: :system do
  let(:user) { create(:user) }
  let(:author) { create(:authority) }
  let!(:works) do
    Chewy.strategy(:atomic) { create_list(:manifestation, 3, author: author, status: :published) }
  end
  let(:anthology) { create(:anthology, user: user, manifestations: [works.first]) }

  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
    resize_window(390, 844)
  end

  after { Chewy.massacre }

  def anthology_work_ids
    anthology.reload.texts.pluck(:manifestation_id)
  end

  # The bookshelves entry of the pages that keep it in their "more" menu
  def open_panel_from_menu(menu_button, menu)
    find(menu_button).click
    find("#{menu} .anthologies_button").click
    expect(page).to have_css('#anthologiesDlg.show #anth_panel')
    wait_until_modal_shown('#anthologiesDlg')
  end

  # Expects the element to lie within the width of the viewport
  def expect_within_width(selector)
    box = page.evaluate_script("document.querySelector('#{selector}').getBoundingClientRect().toJSON()")
    expect(box['left']).to be >= 0, "#{selector} overflows on the left"
    expect(box['right']).to be <= page.evaluate_script('window.innerWidth'), "#{selector} overflows on the right"
  end

  context 'when the user has an anthology' do
    before do
      anthology
      user.reload
      login_as(user)
    end

    it 'offers all the anthology controls in the panel' do
      visit '/works'
      find('.author-page-top-icons-mobile .anthologies_button').click

      %w(#anthologies #display-anthology #download-anthology #print-anthology #copy-anthology #delete-anthology
         #share-anthology #access #add_works_btn #add_curated_btn .delbutton).each do |control|
        expect(page).to have_css("#anth_panel #{control}", visible: :visible)
        expect_within_width("#anth_panel #{control}")
      end
    end

    it 'removes a text from the anthology' do
      visit '/works'
      find('.author-page-top-icons-mobile .anthologies_button').click
      wait_until_modal_shown('#anthologiesDlg')
      find('#anth_panel .delbutton').click
      find_by_id('confirm_anth_text_destroy').click

      expect(page).to have_no_css('#anth_texts li')
      expect(anthology_work_ids).to be_empty
    end

    it 'adds works picked from the works list' do
      visit '/works'
      find_by_id('multiselect_btn').click
      find('#browse_mainlist li', text: works.last.title).find('.multiselect_checkbox').check
      find_by_id('add-to-anth-btn').click

      expect(page).to have_css('#anthErrorDlg', text: I18n.t(:anth_x_works_added, x: 1))
      expect(anthology_work_ids).to eq([works.first.id, works.last.id])
    end

    it 'does not cover the works list with the folded panel' do
      visit '/works'
      find('.author-page-top-icons-mobile .anthologies_button').click
      wait_until_modal_shown('#anthologiesDlg')
      find_by_id('add_works_btn').click

      expect(page).to have_css('#browse_mainlist .multiselect_checkbox', count: 3)
      expect(page).to have_no_css('.folded-anthology', visible: :visible)
    end

    it 'adds works picked from an author page, also after re-sorting it' do
      visit authority_path(author)
      open_panel_from_menu('#moreMobile-author #nav-more', '#menu-more')
      find_by_id('add_works_btn').click
      expect(page).to have_css('#browse_mainlist li.manifestation-node > .multiselect_checkbox', minimum: 3)

      find_by_id('sort_by').find('option[value="title"]').select_option
      expect(page).to have_css('#sorted_card .multiselect_checkbox', count: 3)
      find('#sorted_card li', text: works.last.title).find('.multiselect_checkbox').check
      expect(page).to have_css('#selected_counter', text: '1')
      find_by_id('add-to-anth-btn').click

      expect(page).to have_css('#anthErrorDlg', text: I18n.t(:anth_x_works_added, x: 1))
      expect(anthology_work_ids).to eq([works.first.id, works.last.id])
    end

    # Such a volume is shown as a single link: its only work is hidden, being named by the volume title
    context 'when a volume consists of a single work of the same title' do
      let!(:volume) do
        create(:collection, title: works.last.title, collection_type: :volume, manifestations: [works.last])
      end
      let(:volume_checkbox) { "#cwrapper_author_work_#{volume.id} > div > .multiselect_checkbox" }

      before do
        visit authority_path(author)
        open_panel_from_menu('#moreMobile-author #nav-more', '#menu-more')
        find_by_id('add_works_btn').click
      end

      it 'adds the work by the checkbox of the volume title' do
        expect(page).to have_css('.multiselect_checkbox', visible: :all, count: 3)
        find(volume_checkbox).check
        expect(page).to have_css('#selected_counter', text: '1')
        find_by_id('add-to-anth-btn').click

        expect(page).to have_css('#anthErrorDlg', text: I18n.t(:anth_x_works_added, x: 1))
        expect(anthology_work_ids).to eq([works.first.id, works.last.id])
      end

      it 'keeps the work selected when switching to the flat list' do
        find(volume_checkbox).check
        find_by_id('sort_by').find('option[value="title"]').select_option

        expect(page).to have_css('#sorted_card .multiselect_checkbox', count: 3)
        expect(find('#sorted_card li', text: works.last.title)).to have_css('.multiselect_checkbox:checked')
        expect(page).to have_css('#selected_counter', text: '1')
      end
    end

    it 'adds the work being read' do
      visit manifestation_path(works.last)
      open_panel_from_menu('#text-nav-more', '#text-menu-more')
      find_by_id('add_work_btn').click

      expect(page).to have_css('#anth_texts li', count: 2)
      expect(anthology_work_ids).to eq([works.first.id, works.last.id])
    end
  end

  context 'when the user has no anthology yet' do
    before { login_as(user) }

    it 'asks for one before adding, and can add to it as soon as it is created' do
      visit '/works'
      find_by_id('multiselect_btn').click
      first('#browse_mainlist .multiselect_checkbox').check
      accept_alert(I18n.t(:create_or_select_anthology_first)) { find_by_id('add-to-anth-btn').click }

      find('.author-page-top-icons-mobile .anthologies_button').click
      wait_until_modal_shown('#anthologiesDlg')
      find_by_id('create_anth').click
      click_button I18n.t(:create_new_anthology)
      expect(page).to have_css('#anth_panel #anthologies')
      find('#anthologiesDlg .anthology-top button').click
      expect(page).to have_no_css('#anthologiesDlg', visible: :visible)
      find_by_id('add-to-anth-btn').click

      expect(page).to have_css('#anthErrorDlg', text: I18n.t(:anth_x_works_added, x: 1))
      expect(user.anthologies.reload.sole.texts.count).to eq(1)
    end
  end

  context 'when not logged in' do
    it 'asks to log in and offers no multi-select' do
      visit '/works'
      expect(page).to have_css('#browse_mainlist li')
      expect(page).to have_no_css('#multiselect_btn', visible: :all)

      visit manifestation_path(works.last)
      find_by_id('text-nav-more').click
      accept_alert(I18n.t(:must_login_for_this)) { find('#text-menu-more .anthologies_button').click }

      visit authority_path(author)
      find('#moreMobile-author #nav-more').click
      accept_alert(I18n.t(:must_login_for_this)) { find('#menu-more .anthologies_button').click }
    end
  end
end

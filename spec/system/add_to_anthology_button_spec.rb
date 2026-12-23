# frozen_string_literal: true

require 'rails_helper'

# Regression spec for GitHub issue #1368: the multi-select "add to anthology" button holds two
# glyphs (a plus and the shelves icon), which wrapped inside the fixed 26px icon box, so the second
# one was cut off by the bottom of the button.
RSpec.describe 'Multi-select add-to-anthology button', :js, type: :system do
  before do
    skip 'WebDriver not available or misconfigured' unless webdriver_available?
    login_as(create(:user))
  end

  # The box of each non-blank glyph in the button, and of the button itself.
  def button_geometry
    page.evaluate_script(<<~JS)
      (function() {
        var button = document.querySelector('#add-to-anth-btn');
        var text = button.querySelector('.by-icon-v02').firstChild;
        var box = function(r) { return { top: r.top, bottom: r.bottom, left: r.left, right: r.right }; };
        var glyphs = [];
        for (var i = 0; i < text.length; i++) {
          if (!text.data[i].trim()) { continue; }
          var range = document.createRange();
          range.setStart(text, i);
          range.setEnd(text, i + 1);
          glyphs.push(box(range.getBoundingClientRect()));
        }
        return { button: box(button.getBoundingClientRect()), glyphs: glyphs };
      })()
    JS
  end

  def expect_whole_button
    expect(page).to have_css('#add-to-anth-btn', visible: :visible)

    geometry = button_geometry
    button = geometry['button']
    glyphs = geometry['glyphs']

    expect(glyphs.size).to eq(2)
    # both glyphs share one line
    expect(glyphs.first['top']).to be_within(1).of(glyphs.last['top'])
    glyphs.each do |glyph|
      expect(glyph['top']).to be >= button['top']
      expect(glyph['bottom']).to be <= button['bottom']
      expect(glyph['left']).to be >= button['left']
      expect(glyph['right']).to be <= button['right']
      # and is vertically centred in the button
      expect((glyph['top'] + glyph['bottom']) / 2).to be_within(2).of((button['top'] + button['bottom']) / 2)
    end
  end

  context 'when browsing works' do
    before do
      Chewy.strategy(:atomic) { create_list(:manifestation, 2, status: :published) }
    end

    after { Chewy.massacre }

    it 'shows both glyphs whole, and says what the button does' do
      visit '/works'
      find_by_id('multiselect_btn').click
      first('#browse_mainlist .multiselect_checkbox').check

      expect_whole_button
      expect(page).to have_css("#add-to-anth-btn[title='#{I18n.t(:add_selected_to_anthology_tt)}']")
    end
  end

  context 'when on an author page' do
    let(:author) { create(:authority) }

    before do
      Chewy.strategy(:atomic) { create(:manifestation, author: author, status: :published) }
    end

    after { Chewy.massacre }

    it 'shows both glyphs whole, and says what the button does' do
      visit authority_path(author)
      expect(page).to have_css('#browse_mainlist')
      # The toggle itself is hidden on this page; the anthology panel turns the mode on.
      page.execute_script('$.fn.browse_multi_select_toggle()')
      find_by_id('select-all').check

      expect_whole_button
      expect(page).to have_css("#add-to-anth-btn[title='#{I18n.t(:add_selected_to_anthology_tt)}']")
    end
  end
end

# frozen_string_literal: true

require 'rails_helper'

# A periodical's Collection#show lists each issue's ToC. The issue's editors are credited in the issue's
# heading, only if they differ from the periodical's own, and never anew on the issue's series.
RSpec.describe 'Periodical Collection#show editor credits', type: :request do
  let(:issue_editor) { create(:authority, name: 'Issue Editor') }
  let(:other_editor) { create(:authority, name: 'Other Editor') }
  let(:issue_editors) { [issue_editor] }
  let(:periodical_editors) { [] }
  let(:texts) { create_list(:manifestation, 2, status: :published) }
  let(:series) { create(:collection, title: 'A poem cycle', collection_type: :series, manifestations: texts) }
  let(:issue) do
    create(:collection, title: 'Issue 1', collection_type: :periodical_issue, editors: issue_editors,
                        included_collections: [series])
  end
  let(:included_issues) { [issue] }
  let(:periodical) do
    Chewy.strategy(:atomic) do
      create(:collection, title: 'Test Periodical', collection_type: :periodical, editors: periodical_editors,
                          included_collections: included_issues)
    end
  end
  let(:page) do
    get collection_path(periodical)
    Nokogiri::HTML(response.body)
  end
  let(:heading) { page.at_css('#collitem_text_1 .by-card-header-v02') }

  after { Chewy.massacre }

  it "does not carry the issue's editor over to its series sub-collections" do
    expect(page.at_css('.collection_toc li > strong').text).to eq('A poem cycle')
    expect(page.at_css('.collection_toc').text).not_to include('Issue Editor')
  end

  it "credits the issue's editor in its heading when the periodical has no editors" do
    expect(heading.text).to include(I18n.t(:edited_by))
    expect(heading.at_css("a[href='#{authority_path(issue_editor)}']").text).to eq('Issue Editor')
  end

  context 'when the periodical has the same editors, in another order' do
    let(:issue_editors) { [issue_editor, other_editor] }
    let(:periodical_editors) { [other_editor, issue_editor] }

    it 'shows no editor credit in the issue heading' do
      expect(heading.text).to include('Issue 1')
      expect(heading.text).not_to include(I18n.t(:edited_by))
    end
  end

  context "when only some of the issue's editors edit the whole periodical" do
    let(:issue_editors) { [issue_editor, other_editor] }
    let(:periodical_editors) { [other_editor] }

    it "credits all of the issue's editors" do
      expect(heading.text).to include('Issue Editor').and include('Other Editor')
    end
  end

  context 'when the issue has no editors' do
    let(:issue_editors) { [] }
    let(:periodical_editors) { [other_editor] }

    it 'shows no editor credit in the issue heading' do
      expect(heading.text).not_to include(I18n.t(:edited_by))
    end
  end

  context 'when the issue is collapsed into its single text' do
    let(:texts) { create_list(:manifestation, 1, status: :published) }
    # a second issue keeps the page from redirecting to the lone text
    let(:included_issues) do
      [issue, create(:collection, collection_type: :periodical_issue,
                                  manifestations: create_list(:manifestation, 2, status: :published))]
    end

    it "credits the issue's editor when the periodical has no editors" do
      expect(heading.text).to include('Issue Editor')
    end

    context 'when the periodical has the same editor' do
      let(:periodical_editors) { [issue_editor] }

      it 'shows no editor credit in the issue heading' do
        expect(heading.text).not_to include(I18n.t(:edited_by))
      end
    end
  end
end

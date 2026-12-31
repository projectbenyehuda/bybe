# frozen_string_literal: true

require 'rails_helper'

# Issue #1360: texts having curated content are marked as such
RSpec.describe 'Curated content indication', type: :request do
  let(:markdown) { "## Chapter 1\n\nBody\n\n## Chapter 2\n\nBody" }
  let(:manifestation) { create(:manifestation, title: 'Curated Text', markdown: markdown) }

  around { |example| Chewy.strategy(:atomic) { example.run } }

  after { Chewy.massacre }

  shared_examples 'detects curated content' do
    it 'is not indicated for a text with no curated content' do
      expect(indicated?).to be false
    end

    it 'is indicated for an approved tagging' do
      create(:tagging, taggable: manifestation, status: :approved)
      expect(indicated?).to be true
    end

    it 'is indicated for an approved external link' do
      create(:external_link, linkable: manifestation, linktype: :blog, status: :approved)
      expect(indicated?).to be true
    end

    it 'is not indicated for an approved publisher link, which is only a credit' do
      create(:external_link, linkable: manifestation, linktype: :publisher_site, status: :approved)
      expect(indicated?).to be false
    end

    it "is indicated when another work is about the text's work" do
      create(:aboutness, aboutable: manifestation.expression.work)
      expect(indicated?).to be true
    end

    it "is indicated when another work is about the text's expression" do
      create(:aboutness, aboutable: manifestation.expression)
      expect(indicated?).to be true
    end

    it 'is not indicated for taggings and links which are not approved, or when the text is about another' do
      create(:tagging, taggable: manifestation, status: :pending)
      create(:tagging, taggable: manifestation, status: :rejected)
      create(:external_link, linkable: manifestation, linktype: :blog, status: :submitted)
      create(:aboutness, work: manifestation.expression.work, aboutable: create(:manifestation).expression.work)
      expect(indicated?).to be false
    end
  end

  describe 'Manifestation#read' do
    # the chapters dropdowns (desktop and mobile) link to the curated content
    def indicated?
      get manifestation_path(manifestation)
      doc = Nokogiri::HTML(response.body)
      expect(doc.css('#curated #taggings').size).to eq(1) # the links' target
      links = doc.css('a[href="#curated"]').size
      expect(links).to eq(0).or eq(2)
      links.positive?
    end

    it_behaves_like 'detects curated content'
  end

  describe 'Collection#show' do
    let(:other) { create(:manifestation, title: 'Plain Text') }
    let(:collection) { create(:collection, collection_type: :volume, manifestations: [manifestation, other]) }

    def badges(path = collection_path(collection))
      get path
      expect(response).to have_http_status(:ok)
      Nokogiri::HTML(response.body).css('a.curated-content-badge')
    end

    def indicated?
      badges.any?
    end

    it_behaves_like 'detects curated content'

    context 'when a text has curated content' do
      before { create(:tagging, taggable: manifestation, status: :approved) }

      it 'shows one badge, in the header of that text only, leading to its tags panel' do
        badge = badges.sole
        expect(badge.text).to eq(I18n.t(:has_curated_content))
        expect(badge['href']).to eq(manifestation_path(manifestation, anchor: 'curated'))
        card = badge.ancestors('.proofable').first
        expect(card['data-item-id']).to eq(manifestation.id.to_s)
        expect(badge.ancestors('.by-card-header-v02')).to be_present
      end

      it 'shows the badge on texts nested in a sub-collection' do
        collection.update!(collection_type: :series)
        outer = create(:collection, collection_type: :volume, included_collections: [collection])
        expect(badges(collection_path(outer)).size).to eq(1)
      end

      it 'shows the badge on an issue heading standing for its only text' do
        issue = create(:collection, collection_type: :periodical_issue, manifestations: [manifestation])
        other_issue = create(:collection, collection_type: :periodical_issue, manifestations: [other])
        periodical = create(:collection, collection_type: :periodical, included_collections: [issue, other_issue])
        expect(badges(collection_path(periodical)).pluck('href'))
          .to eq([manifestation_path(manifestation, anchor: 'curated')])
      end

      it 'shows no badge on an unpublished text, whose title is not clickable either' do
        manifestation.update!(status: :unpublished)
        expect(badges).to be_empty
      end

      it 'shows no badges in reading mode' do
        expect(badges(collection_readmode_path(collection))).to be_empty
      end
    end
  end
end

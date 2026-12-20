# frozen_string_literal: true

require 'rails_helper'
require 'hebrew'

describe Manifestation do
  it 'strips leading/trailing whitespace from a manually-set sort_title on save' do
    manifestation = create(:manifestation, title: 'כותרת', sort_title: '  זבל  ')
    expect(manifestation.reload.sort_title).to eq('זבל')
  end

  describe '#safe_filename' do
    let(:manifestation) { create(:manifestation, title: 'שירי ערש') }

    it 'is based on the title, not the id' do
      expect(manifestation.safe_filename('pdf')).to eq 'benyehuda_שירי_ערש.pdf'
    end
  end

  describe '.genre(genre)' do
    before do
      create_list(:manifestation, 3, genre: :article)
      create_list(:manifestation, 2, genre: :article, status: :unpublished)
      create_list(:manifestation, 4, genre: :prose)
    end

    it 'takes in account unpublished manifestations as well' do
      expect(described_class.genre(:article).count).to eq 5
    end
  end

  describe '.cached_work_counts_by_genre' do
    subject { described_class.cached_work_counts_by_genre }

    before do
      create_list(:manifestation, 3, genre: :article)
      create_list(:manifestation, 4, genre: :prose)
      create_list(:manifestation, 5, genre: :fables)
    end

    let(:expected_result) do
      {
        'article' => 3,
        'drama' => 0,
        'fables' => 5,
        'letters' => 0,
        'lexicon' => 0,
        'memoir' => 0,
        'poetry' => 0,
        'prose' => 4,
        'reference' => 0,
        'visual_art' => 0
      }
    end

    it { is_expected.to eq expected_result }

    context 'when unpublished works exists' do
      before do
        create_list(:manifestation, 2, genre: :article, status: :unpublished)
        create_list(:manifestation, 2, genre: :lexicon, status: :unpublished)
        create_list(:manifestation, 2, genre: :prose, status: :unpublished)
      end

      it 'does not takes them in account' do
        expect(subject).to eq expected_result
      end
    end
  end

  describe '.cached_periodical_work_counts_by_genre' do
    subject { described_class.cached_periodical_work_counts_by_genre }

    let!(:periodical_issue) { create(:collection, collection_type: :periodical_issue) }
    let!(:regular_collection) { create(:collection, collection_type: :volume) }

    before do
      # Create manifestations in periodicals
      3.times do
        manifestation = create(:manifestation, genre: :article)
        create(:collection_item, collection: periodical_issue, item: manifestation)
      end

      2.times do
        manifestation = create(:manifestation, genre: :prose)
        create(:collection_item, collection: periodical_issue, item: manifestation)
      end

      # Create manifestations NOT in periodicals
      create_list(:manifestation, 4, genre: :article)
      create_list(:manifestation, 5, genre: :prose)

      # Create manifestations in regular (non-periodical) collections
      manifestation = create(:manifestation, genre: :poetry)
      create(:collection_item, collection: regular_collection, item: manifestation)

      # Reindex to update in_periodical field in Elasticsearch
      ManifestationsIndex.reset!
    end

    let(:expected_result) do
      {
        'article' => 3,
        'drama' => 0,
        'fables' => 0,
        'letters' => 0,
        'lexicon' => 0,
        'memoir' => 0,
        'poetry' => 0,
        'prose' => 2,
        'reference' => 0,
        'visual_art' => 0
      }
    end

    it 'only counts manifestations in periodical_issue collections' do
      expect(subject).to eq expected_result
    end

    context 'when unpublished works in periodicals exist' do
      before do
        2.times do
          manifestation = create(:manifestation, genre: :article, status: :unpublished)
          create(:collection_item, collection: periodical_issue, item: manifestation)
        end

        # Reindex after adding unpublished works
        ManifestationsIndex.reset!
      end

      it 'does not count unpublished works' do
        expect(subject).to eq expected_result
      end
    end
  end

  describe '#snippet_html' do
    subject(:snippet) { manifestation.snippet_html(10) }

    let(:manifestation) { create(:manifestation, markdown: markdown) }

    context 'when the text opens with a title and a chapter heading' do
      let(:markdown) { "\n\n## The Title\n\n### א\n\nThe first real line.\n\nThe second one.\n" }

      it 'skips the headings and starts at the text itself' do
        expect(snippet).to include('The first real line.')
        expect(snippet).to include('The second one.')
        expect(snippet).not_to include('The Title')
        expect(snippet).not_to include('<h')
      end
    end

    context 'when the text runs longer than the requested number of lines' do
      let(:markdown) { (1..40).map { |i| "Line #{i}." }.join("\n\n") }

      it 'stops after them' do
        expect(snippet).to include('Line 1.')
        expect(snippet).not_to include('Line 40.')
      end
    end
  end

  describe '#word_count' do
    let(:manifestation) { create(:manifestation, markdown: "One two three\nfour\n") }

    it 'is cached on save' do
      expect(manifestation.word_count).to eq 4
    end

    it 'is recalculated when the markdown changes' do
      expect { manifestation.update!(markdown: 'Only two') }
        .to change { manifestation.reload.word_count }.from(4).to(2)
    end

    it 'is not recalculated when the markdown is untouched' do
      # a value the markdown could never yield, so any recalculation would show
      manifestation.update_columns(word_count: 999)
      expect { manifestation.update!(title: 'A new title') }.not_to(change { manifestation.reload.word_count })
    end
  end

  describe '.manual_delete' do
    subject(:manual_delete) { manifestation.manual_delete }

    let!(:manifestation) { create(:manifestation, orig_lang: 'de') }

    it 'removes record with all dependent subrecords' do
      expect { manual_delete }.to change(described_class, :count).by(-1)
                                                                 .and change(Expression, :count).by(-1)
                                                                 .and change(Work, :count).by(-1)
                                                                 .and change(InvolvedAuthority, :count).by(-2)
                                                                 .and not_change(Person, :count)
    end
  end

  describe '.authors_string' do
    subject { manifestation.authors_string }

    context 'when authors present' do
      let(:author_1) { create(:authority, name: 'Alpha') }
      let(:author_2) { create(:authority, name: 'Beta') }
      let(:manifestation) do
        create(:manifestation, author: author_1).tap do |manifestation|
          manifestation.expression.work.involved_authorities.create!(role: :author, authority: author_2)
        end
      end

      it { is_expected.to eq 'Alpha, Beta' }
    end

    context 'when no authors present' do
      let(:manifestation) { create(:manifestation) }

      before do
        manifestation.expression.work.involved_authorities.delete_all
        manifestation.reload
      end

      it { is_expected.to eq I18n.t(:nil) }
    end
  end

  describe '.translators_string' do
    subject { manifestation.translators_string }

    context 'when translators present' do
      let(:translator_1) { create(:authority, name: 'Alpha') }
      let(:translator_2) { create(:authority, name: 'Beta') }
      let(:manifestation) do
        create(:manifestation, orig_lang: 'de', translator: translator_1).tap do |manifestation|
          manifestation.expression.involved_authorities.create!(role: :translator, authority: translator_2)
        end
      end

      it { is_expected.to eq 'Alpha, Beta' }
    end

    context 'when no translators present' do
      let(:manifestation) { create(:manifestation, orig_lang: 'de') }

      before do
        manifestation.expression.involved_authorities.delete_all
        manifestation.reload
      end

      it { is_expected.to eq I18n.t(:nil) }
    end
  end

  describe '.author_string' do
    subject { manifestation.author_string }

    let(:author_1) { create(:authority, name: 'Alpha') }
    let(:author_2) { create(:authority, name: 'Beta') }

    before do
      create(:involved_authority, item: manifestation.expression.work, role: :author, authority: author_2)
      manifestation.reload
    end

    context 'when work is not a translation' do
      let(:manifestation) { create(:manifestation, orig_lang: 'he', author: author_1) }

      context 'when authors are present' do
        it { is_expected.to eq 'Alpha, Beta' }
      end

      context 'when no authors present' do
        before do
          manifestation.expression.work.involved_authorities.delete_all
          manifestation.reload
        end

        it { is_expected.to eq I18n.t(:nil) }
      end
    end

    context 'when work is a translation' do
      let(:translator_1) { create(:authority, name: 'Gamma') }
      let(:translator_2) { create(:authority, name: 'Delta') }

      let(:manifestation) do
        create(:manifestation, orig_lang: 'de', author: author_1, translator: translator_1).tap do |manifestation|
          manifestation.expression.involved_authorities.create!(role: :translator, authority: translator_2)
        end
      end

      context 'when both authors and transaltors are present' do
        it { is_expected.to eq 'Alpha, Beta / Gamma, Delta' }
      end

      context 'when no authors present' do
        before do
          manifestation.expression.work.involved_authorities.delete_all
          manifestation.reload
        end

        it { is_expected.to eq I18n.t(:nil) }
      end

      context 'when no translators present' do
        before do
          manifestation.expression.involved_authorities.delete_all
          manifestation.reload
        end

        it { is_expected.to eq 'Alpha, Beta / ' + I18n.t(:unknown) }
      end
    end

    context 'when the work has visual artists' do
      let(:photographer) { create(:authority, name: 'Epsilon') }
      let(:illustrator) { create(:authority, name: 'Zeta') }
      let(:manifestation) { create(:manifestation, orig_lang: 'he', author: author_1, genre: genre) }

      before do
        manifestation.expression.involved_authorities.create!(role: :photographer, authority: photographer)
        manifestation.expression.work.involved_authorities.create!(role: :illustrator, authority: illustrator)
        manifestation.expression.involved_authorities.create!(role: :editor, authority: create(:authority))
        manifestation.reload
      end

      context 'when the genre is visual art' do
        let(:genre) { 'visual_art' }

        it { is_expected.to eq 'Alpha, Beta, Zeta, Epsilon' }

        context 'when no authors present' do
          before do
            manifestation.expression.work.involved_authorities.where(role: :author).delete_all
            manifestation.reload
          end

          it { is_expected.to eq 'Zeta, Epsilon' }
        end
      end

      context 'when the genre is not visual art' do
        let(:genre) { 'prose' }

        it { is_expected.to eq 'Alpha, Beta' }
      end
    end
  end

  describe '.title_and_authors_html' do
    subject(:string) { manifestation.title_and_authors_html }

    context 'when work is not a translation' do
      let(:manifestation) { create(:manifestation, orig_lang: :he) }

      it 'does not include info about translation' do
        expect(string.include?(I18n.t(:translated_from))).to be false
      end
    end

    context 'when work is a translation' do
      let(:manifestation) { create(:manifestation, orig_lang: :de) }

      it 'includes info about translation' do
        expect(string.include?(I18n.t(:translated_from))).to be_truthy
      end
    end
  end

  describe '.most_tagged' do
    let(:tag1) { create(:tag, status: :approved) }
    let(:tag2) { create(:tag, status: :approved) }
    let(:tag3) { create(:tag, status: :approved) }

    let!(:manifestation1) { create(:manifestation) }
    let!(:manifestation2) { create(:manifestation) }
    let!(:manifestation3) { create(:manifestation) }
    let!(:manifestation4) { create(:manifestation) }

    before do
      # manifestation1: 3 approved taggings
      create(:tagging, tag: tag1, taggable: manifestation1, status: :approved)
      create(:tagging, tag: tag2, taggable: manifestation1, status: :approved)
      create(:tagging, tag: tag3, taggable: manifestation1, status: :approved)

      # manifestation2: 2 approved taggings + 1 pending (should not count)
      create(:tagging, tag: tag1, taggable: manifestation2, status: :approved)
      create(:tagging, tag: tag2, taggable: manifestation2, status: :approved)
      create(:tagging, tag: tag3, taggable: manifestation2, status: :pending)

      # manifestation3: 1 approved tagging
      create(:tagging, tag: tag1, taggable: manifestation3, status: :approved)

      # manifestation4: no approved taggings (only rejected)
      create(:tagging, tag: tag1, taggable: manifestation4, status: :rejected)
    end

    it 'returns manifestations ordered by approved tagging count' do
      result = described_class.most_tagged(3)
      expect(result).to eq([manifestation1, manifestation2, manifestation3])
    end

    it 'respects the count parameter' do
      result = described_class.most_tagged(2)
      expect(result.length).to eq(2)
      expect(result).to eq([manifestation1, manifestation2])
    end

    it 'only counts approved taggings' do
      result = described_class.most_tagged(10)
      expect(result).not_to include(manifestation4)
    end

    it 'does not count pending taggings' do
      # manifestation2 has 2 approved + 1 pending, should rank below manifestation1 with 3 approved
      result = described_class.most_tagged(2)
      expect(result.first).to eq(manifestation1)
      expect(result.second).to eq(manifestation2)
    end
  end

  describe '.approved_tags' do
    subject { manifestation.approved_tags }

    let(:manifestation) { create(:manifestation) }
    let(:approved_tag) { create(:tag, status: :approved) }
    let(:pending_tag) { create(:tag, status: :pending) }

    let!(:approved_approved_tagging) { create(:tagging, tag: approved_tag, taggable: manifestation, status: :approved) }
    let!(:approved_pending_tagging) { create(:tagging, tag: pending_tag, taggable: manifestation, status: :approved) }
    let!(:pending_approved_tagging) { create(:tagging, tag: approved_tag, taggable: manifestation, status: :pending) }

    it { is_expected.to contain_exactly(approved_tag) }
  end

  describe '.to_html' do
    subject { manifestation.to_html }

    let(:manifestation) { create(:manifestation, markdown: '## Test', status: status) }

    context 'when published' do
      let(:status) { :published }

      it { is_expected.to eq "<h2 id=\"test\">Test</h2>\n" }
    end

    context 'when unpublished' do
      let(:status) { :unpublished }

      it { is_expected.to eq I18n.t(:not_public_yet) }
    end
  end

  describe '#fresh_downloadable_for' do
    let(:manifestation) { create(:manifestation) }

    context 'when downloadable has attached file' do
      let!(:downloadable) { create(:downloadable, :with_file, object: manifestation, doctype: :pdf) }

      it 'returns the downloadable' do
        expect(manifestation.fresh_downloadable_for('pdf')).to eq downloadable
      end
    end

    context 'when downloadable exists but has no attached file' do
      let!(:downloadable) { create(:downloadable, :without_file, object: manifestation, doctype: :pdf) }

      it 'returns nil' do
        expect(manifestation.fresh_downloadable_for('pdf')).to be_nil
      end
    end

    context 'when no downloadable exists' do
      it 'returns nil' do
        expect(manifestation.fresh_downloadable_for('pdf')).to be_nil
      end
    end
  end

  describe '#recalc_responsibility_statement' do
    let(:author) { create(:authority, name: 'Test Author') }
    let(:translator) { create(:authority, name: 'Test Translator') }
    let(:manifestation) { create(:manifestation, orig_lang: 'de', author: author, translator: translator) }

    it 'updates responsibility_statement to match author_string' do
      manifestation.recalc_responsibility_statement
      expect(manifestation.responsibility_statement).to eq(manifestation.author_string!)
    end

    it 'does not save the record' do
      expect { manifestation.recalc_responsibility_statement }.not_to change(manifestation, :updated_at)
    end
  end

  describe '#recalc_responsibility_statement!' do
    let(:author) { create(:authority, name: 'Test Author') }
    let(:translator) { create(:authority, name: 'Test Translator') }
    let(:manifestation) { create(:manifestation, orig_lang: 'de', author: author, translator: translator) }

    it 'updates and saves responsibility_statement to match author_string' do
      manifestation.recalc_responsibility_statement!
      manifestation.reload
      expect(manifestation.responsibility_statement).to eq(manifestation.author_string!)
    end
  end

  describe '#recalc_cached_people' do
    let(:author) { create(:authority, name: 'Test Author') }
    let(:translator) { create(:authority, name: 'Test Translator') }
    let(:manifestation) { create(:manifestation, orig_lang: 'de', author: author, translator: translator) }

    it 'updates cached_people to match author_string' do
      manifestation.recalc_cached_people
      expect(manifestation.cached_people).to eq(manifestation.author_string!)
    end

    it 'does not save the record' do
      expect { manifestation.recalc_cached_people }.not_to change(manifestation, :updated_at)
    end

    context 'when work has no authors' do
      let(:manifestation) { create(:manifestation) }

      before do
        manifestation.expression.work.involved_authorities.delete_all
        manifestation.reload
      end

      it 'sets cached_people to nil representation' do
        manifestation.recalc_cached_people
        expect(manifestation.cached_people).to eq(I18n.t(:nil))
      end
    end
  end

  describe '#recalc_cached_people!' do
    let(:author) { create(:authority, name: 'Test Author') }
    let(:translator) { create(:authority, name: 'Test Translator') }
    let(:manifestation) { create(:manifestation, orig_lang: 'de', author: author, translator: translator) }

    it 'updates and saves cached_people to match author_string' do
      manifestation.recalc_cached_people!
      manifestation.reload
      expect(manifestation.cached_people).to eq(manifestation.author_string!)
    end

    it 'persists the cached_people changes to the database' do
      # Ensure cached_people is initially different from author_string
      manifestation.update_column(:cached_people, 'different value')

      manifestation.recalc_cached_people!
      manifestation.reload
      expect(manifestation.cached_people).to eq(manifestation.author_string!)
    end
  end

  describe '#update_alternate_titles' do
    let(:manifestation) { create(:manifestation, title: 'פִּתְאֹם') }

    it 'updates alternate_titles with forms from AlternateHebrewForms service' do
      manifestation.update_alternate_titles
      expect(manifestation.alternate_titles).to eq('פתאם; פיתאום')
    end

    it 'preserves existing alternate titles and adds new ones' do
      manifestation.update_column(:alternate_titles, 'עוד משהו')
      manifestation.update_alternate_titles
      expect(manifestation.alternate_titles).to eq('עוד משהו; פתאם; פיתאום')
    end

    it 'removes duplicates when combining existing and new alternate forms' do
      manifestation.update_column(:alternate_titles, 'פיתאום')
      manifestation.update_alternate_titles
      expect(manifestation.alternate_titles).to eq('פיתאום; פתאם')
    end

    it 'handles empty existing alternate_titles' do
      manifestation.update_column(:alternate_titles, '')
      manifestation.update_alternate_titles
      expect(manifestation.alternate_titles).to eq('פתאם; פיתאום')
    end

    it 'handles nil existing alternate_titles' do
      manifestation.update_column(:alternate_titles, nil)
      manifestation.update_alternate_titles
      expect(manifestation.alternate_titles).to eq('פתאם; פיתאום')
    end

    context 'when alternate_titles has some other (user-provided) names' do
      it 'preserves existing alternate_titles' do
        manifestation.update_column(:alternate_titles, 'משהו אחר')
        manifestation.update_alternate_titles
        expect(manifestation.alternate_titles).to eq('משהו אחר; פתאם; פיתאום')
      end
    end
  end

  describe 'before_save callbacks' do
    let(:manifestation) { build(:manifestation, title: 'מִבְחַר שִירִים') }

    describe 'update_alternate_titles callback' do
      it 'is triggered when title changes' do
        expect(manifestation).to receive(:update_alternate_titles)
        manifestation.save!
      end

      it 'is not triggered when title does not change' do
        manifestation.save!
        manifestation.reload
        expect(manifestation).not_to receive(:update_alternate_titles)
        manifestation.update!(comment: 'new comment')
      end

      it 'is triggered when title changes on update' do
        manifestation.save!
        manifestation.reload
        expect(manifestation).to receive(:update_alternate_titles)
        manifestation.update!(title: 'כותר חדש')
      end
    end

    describe 'recalc_cached_people callback' do
      let(:expression) { create(:expression) }
      let(:new_expression) { create(:expression) }

      it 'is triggered when expression_id changes' do
        manifestation.expression = expression
        expect(manifestation).to receive(:recalc_cached_people)
        manifestation.save!
      end

      it 'is not triggered when expression_id does not change' do
        manifestation.expression = expression
        manifestation.save!
        manifestation.reload
        expect(manifestation).not_to receive(:recalc_cached_people)
        manifestation.update!(comment: 'new comment')
      end

      it 'is triggered when expression_id changes on update' do
        manifestation.expression = expression
        manifestation.save!
        manifestation.reload
        expect(manifestation).to receive(:recalc_cached_people)
        manifestation.update!(expression: new_expression)
      end
    end

    describe 'recalc_responsibility_statement callback' do
      let(:expression) { create(:expression) }
      let(:new_expression) { create(:expression) }

      it 'is triggered when expression_id changes' do
        manifestation.expression = expression
        expect(manifestation).to receive(:recalc_responsibility_statement)
        manifestation.save!
      end

      it 'is not triggered when expression_id does not change' do
        manifestation.expression = expression
        manifestation.save!
        manifestation.reload
        expect(manifestation).not_to receive(:recalc_responsibility_statement)
        manifestation.update!(comment: 'new comment')
      end

      it 'is triggered when expression_id changes on update' do
        manifestation.expression = expression
        manifestation.save!
        manifestation.reload
        expect(manifestation).to receive(:recalc_responsibility_statement)
        manifestation.update!(expression: new_expression)
      end
    end
  end

  describe '#publisher_link' do
    let(:manifestation) { create(:manifestation) }

    context 'when manifestation has a publisher_site external link' do
      let!(:publisher_link) do
        create(:external_link, linkable: manifestation, linktype: :publisher_site, url: 'https://example.com',
                               description: 'Test Publisher')
      end

      it 'returns the publisher link' do
        expect(manifestation.publisher_link).to eq publisher_link
      end
    end

    context 'when manifestation has no publisher link but is in a collection with one' do
      let(:collection) { create(:collection) }
      let!(:publisher_link) do
        create(:external_link, linkable: collection, linktype: :publisher_site, url: 'https://example.com',
                               description: 'Test Publisher')
      end

      before do
        create(:collection_item, collection: collection, item: manifestation)
        manifestation.reload
      end

      it 'returns the collection publisher link' do
        expect(manifestation.publisher_link).to eq publisher_link
      end
    end

    context 'when manifestation is in a nested collection hierarchy with publisher links' do
      let(:grandparent_collection) { create(:collection) }
      let(:parent_collection) { create(:collection) }
      let!(:grandparent_link) do
        create(:external_link, linkable: grandparent_collection, linktype: :publisher_site,
                               url: 'https://grandparent.com', description: 'Grandparent Publisher')
      end

      before do
        create(:collection_item, collection: grandparent_collection, item: parent_collection)
        create(:collection_item, collection: parent_collection, item: manifestation)
        manifestation.reload
      end

      it 'cascades through collections to find the grandparent link' do
        expect(manifestation.publisher_link).to eq grandparent_link
      end
    end

    context 'when manifestation has no publisher link and no containing collection has one' do
      it 'returns nil' do
        expect(manifestation.publisher_link).to be_nil
      end
    end

    context 'when manifestation has publisher link and collection also has one' do
      let(:collection) { create(:collection) }
      let!(:manifestation_link) do
        create(:external_link, linkable: manifestation, linktype: :publisher_site, url: 'https://manifestation.com',
                               description: 'Manifestation Publisher')
      end
      let!(:collection_link) do
        create(:external_link, linkable: collection, linktype: :publisher_site, url: 'https://collection.com',
                               description: 'Collection Publisher')
      end

      before do
        create(:collection_item, collection: collection, item: manifestation)
      end

      it 'returns the manifestation own link, not the collection' do
        expect(manifestation.publisher_link).to eq manifestation_link
      end
    end

    context 'when manifestation is in multiple collections with publisher links' do
      let(:collection1) { create(:collection) }
      let(:collection2) { create(:collection) }
      let!(:link1) do
        create(:external_link, linkable: collection1, linktype: :publisher_site, url: 'https://collection1.com',
                               description: 'Collection 1 Publisher')
      end
      let!(:link2) do
        create(:external_link, linkable: collection2, linktype: :publisher_site, url: 'https://collection2.com',
                               description: 'Collection 2 Publisher')
      end

      before do
        create(:collection_item, collection: collection1, item: manifestation, seqno: 1)
        create(:collection_item, collection: collection2, item: manifestation, seqno: 2)
        manifestation.reload
      end

      it 'returns the first found publisher link' do
        expect(manifestation.publisher_link).to eq link1
      end
    end
  end

  describe '#in_volume?' do
    let(:manifestation) { create(:manifestation) }

    context 'when manifestation is directly in a volume collection' do
      let(:volume) { create(:collection, collection_type: :volume) }

      before do
        create(:collection_item, collection: volume, item: manifestation)
        manifestation.reload
      end

      it 'returns true' do
        expect(manifestation.in_volume?).to be true
      end
    end

    context 'when manifestation is in a sub-collection of a volume' do
      let(:volume) { create(:collection, collection_type: :volume) }
      let(:subcollection) { create(:collection, collection_type: :series) }

      before do
        create(:collection_item, collection: volume, item: subcollection)
        create(:collection_item, collection: subcollection, item: manifestation)
        manifestation.reload
      end

      it 'returns true' do
        expect(manifestation.in_volume?).to be true
      end
    end

    context 'when manifestation is in a deeply nested collection within a volume' do
      let(:volume) { create(:collection, collection_type: :volume) }
      let(:subcollection1) { create(:collection, collection_type: :series) }
      let(:subcollection2) { create(:collection, collection_type: :other) }

      before do
        create(:collection_item, collection: volume, item: subcollection1)
        create(:collection_item, collection: subcollection1, item: subcollection2)
        create(:collection_item, collection: subcollection2, item: manifestation)
        manifestation.reload
      end

      it 'returns true' do
        expect(manifestation.in_volume?).to be true
      end
    end

    context 'when manifestation is not in any volume collection' do
      let(:periodical_issue) { create(:collection, collection_type: :periodical_issue) }

      before do
        create(:collection_item, collection: periodical_issue, item: manifestation)
        manifestation.reload
      end

      it 'returns false' do
        expect(manifestation.in_volume?).to be false
      end
    end

    context 'when manifestation has no collections' do
      it 'returns false' do
        expect(manifestation.in_volume?).to be false
      end
    end
  end

  describe '#in_periodical?' do
    let(:manifestation) { create(:manifestation) }

    context 'when manifestation is directly in a periodical_issue collection' do
      let(:periodical_issue) { create(:collection, collection_type: :periodical_issue) }

      before do
        create(:collection_item, collection: periodical_issue, item: manifestation)
        manifestation.reload
      end

      it 'returns true' do
        expect(manifestation.in_periodical?).to be true
      end
    end

    context 'when manifestation is in a sub-collection of a periodical_issue' do
      let(:periodical_issue) { create(:collection, collection_type: :periodical_issue) }
      let(:subcollection) { create(:collection, collection_type: :other) }

      before do
        create(:collection_item, collection: periodical_issue, item: subcollection)
        create(:collection_item, collection: subcollection, item: manifestation)
        manifestation.reload
      end

      it 'returns true' do
        expect(manifestation.in_periodical?).to be true
      end
    end

    context 'when manifestation is not in any periodical_issue collection' do
      let(:volume) { create(:collection, collection_type: :volume) }

      before do
        create(:collection_item, collection: volume, item: manifestation)
        manifestation.reload
      end

      it 'returns false' do
        expect(manifestation.in_periodical?).to be false
      end
    end

    context 'when manifestation has no collections' do
      it 'returns false' do
        expect(manifestation.in_periodical?).to be false
      end
    end
  end

  describe '#in_volume? and #in_periodical? together' do
    let(:manifestation) { create(:manifestation) }
    let(:volume) { create(:collection, collection_type: :volume) }
    let(:periodical_issue) { create(:collection, collection_type: :periodical_issue) }

    context 'when manifestation is in both a volume and a periodical_issue' do
      before do
        create(:collection_item, collection: volume, item: manifestation)
        create(:collection_item, collection: periodical_issue, item: manifestation)
        manifestation.reload
      end

      it 'returns true for both' do
        expect(manifestation.in_volume?).to be true
        expect(manifestation.in_periodical?).to be true
      end
    end

    context 'when manifestation is only in a volume' do
      before do
        create(:collection_item, collection: volume, item: manifestation)
        manifestation.reload
      end

      it 'returns true for in_volume? and false for in_periodical?' do
        expect(manifestation.in_volume?).to be true
        expect(manifestation.in_periodical?).to be false
      end
    end

    context 'when manifestation is only in a periodical_issue' do
      before do
        create(:collection_item, collection: periodical_issue, item: manifestation)
        manifestation.reload
      end

      it 'returns false for in_volume? and true for in_periodical?' do
        expect(manifestation.in_volume?).to be false
        expect(manifestation.in_periodical?).to be true
      end
    end
  end

  describe '#volumes' do
    let(:manifestation) { create(:manifestation) }

    it 'returns a directly containing volume' do
      volume = create(:collection, collection_type: :volume)
      create(:collection_item, collection: volume, item: manifestation)
      manifestation.reload
      expect(manifestation.volumes).to contain_exactly(volume)
    end

    it 'returns the volume when the manifestation is inside a series that is inside a volume' do
      volume = create(:collection, collection_type: :volume)
      series = create(:collection, collection_type: :series)
      create(:collection_item, collection: volume, item: series)
      create(:collection_item, collection: series, item: manifestation)
      manifestation.reload
      expect(manifestation.volumes).to contain_exactly(volume)
    end

    it 'returns the volume when nested more than one series level deep (regression for #1076)' do
      volume = create(:collection, collection_type: :volume)
      series_outer = create(:collection, collection_type: :series)
      series_inner = create(:collection, collection_type: :series)
      create(:collection_item, collection: volume, item: series_outer)
      create(:collection_item, collection: series_outer, item: series_inner)
      create(:collection_item, collection: series_inner, item: manifestation)
      manifestation.reload
      expect(manifestation.volumes).to contain_exactly(volume)
    end

    it 'returns empty when there is no volume in the parent tree' do
      series = create(:collection, collection_type: :series)
      create(:collection_item, collection: series, item: manifestation)
      manifestation.reload
      expect(manifestation.volumes).to be_empty
    end
  end

  describe '#sole_containing_volume' do
    let(:manifestation) { create(:manifestation) }

    it 'returns the volume when the manifestation is its only item' do
      volume = create(:collection, collection_type: :volume)
      create(:collection_item, collection: volume, item: manifestation)
      manifestation.reload
      expect(manifestation.sole_containing_volume).to eq(volume)
    end

    it 'returns nil when the volume holds other texts too' do
      volume = create(:collection, collection_type: :volume)
      create(:collection_item, collection: volume, item: manifestation)
      create(:collection_item, collection: volume, item: create(:manifestation))
      manifestation.reload
      expect(manifestation.sole_containing_volume).to be_nil
    end

    it 'returns nil when the manifestation is in no collection at all' do
      expect(manifestation.sole_containing_volume).to be_nil
    end

    # The gate has to be counted over the flattened tree, exactly as CollectionsController#show
    # counts it before redirecting to the single text -- otherwise the volume page redirects here
    # and its citations become unreachable.
    it 'returns the volume when it holds the manifestation through a series' do
      volume = create(:collection, collection_type: :volume)
      series = create(:collection, collection_type: :series)
      create(:collection_item, collection: volume, item: series)
      create(:collection_item, collection: series, item: manifestation)
      manifestation.reload
      expect(manifestation.sole_containing_volume).to eq(volume)
    end

    it 'returns nil when the series under the volume holds another text as well' do
      volume = create(:collection, collection_type: :volume)
      series = create(:collection, collection_type: :series)
      create(:collection_item, collection: volume, item: series)
      create(:collection_item, collection: series, item: manifestation)
      create(:collection_item, collection: series, item: create(:manifestation))
      manifestation.reload
      expect(manifestation.sole_containing_volume).to be_nil
    end

    # A series is a grouping *inside* a title, not a title of its own, so it never answers here.
    it 'returns nil for a single-item series with no volume above it' do
      series = create(:collection, collection_type: :series)
      create(:collection_item, collection: series, item: manifestation)
      manifestation.reload
      expect(manifestation.sole_containing_volume).to be_nil
    end

    it 'returns nil for a single-item collection of type other' do
      other = create(:collection, collection_type: :other)
      create(:collection_item, collection: other, item: manifestation)
      manifestation.reload
      expect(manifestation.sole_containing_volume).to be_nil
    end

    it 'skips a multi-text volume in favour of one the manifestation is alone in' do
      crowded = create(:collection, collection_type: :volume)
      create(:collection_item, collection: crowded, item: manifestation)
      create(:collection_item, collection: crowded, item: create(:manifestation))

      alone = create(:collection, collection_type: :volume)
      create(:collection_item, collection: alone, item: manifestation)

      manifestation.reload
      expect(manifestation.sole_containing_volume).to eq(alone)
    end

    it 'only considers the given candidate volumes' do
      first = create(:collection, collection_type: :volume)
      create(:collection_item, collection: first, item: manifestation)
      second = create(:collection, collection_type: :volume)
      create(:collection_item, collection: second, item: manifestation)

      manifestation.reload
      expect(manifestation.sole_containing_volume([second])).to eq(second)
      expect(manifestation.sole_containing_volume([])).to be_nil
    end
  end

  describe '.popular_works' do
    let!(:manifestation1) { create(:manifestation) }
    let!(:manifestation2) { create(:manifestation) }
    let!(:manifestation3) { create(:manifestation) }
    let!(:deleted_manifestation) { create(:manifestation) }
    let(:deleted_id) { deleted_manifestation.id }

    before do
      # Create recent view events (within last month)
      # manifestation1: 5 views (most popular)
      5.times do
        visit = create(:ahoy_visit, started_at: 1.day.ago)
        create(:ahoy_event, visit: visit, name: 'view', time: 1.day.ago,
                            properties: { id: manifestation1.id, type: 'Manifestation' })
      end

      # manifestation2: 3 views (second most popular)
      3.times do
        visit = create(:ahoy_visit, started_at: 2.days.ago)
        create(:ahoy_event, visit: visit, name: 'view', time: 2.days.ago,
                            properties: { id: manifestation2.id, type: 'Manifestation' })
      end

      # deleted_manifestation: 4 views (would be second most popular, but deleted)
      4.times do
        visit = create(:ahoy_visit, started_at: 3.days.ago)
        create(:ahoy_event, visit: visit, name: 'view', time: 3.days.ago,
                            properties: { id: deleted_manifestation.id, type: 'Manifestation' })
      end

      # manifestation3: 2 views (least popular of the existing ones)
      2.times do
        visit = create(:ahoy_visit, started_at: 4.days.ago)
        create(:ahoy_event, visit: visit, name: 'view', time: 4.days.ago,
                            properties: { id: manifestation3.id, type: 'Manifestation' })
      end

      # Delete the manifestation (simulating the production issue)
      deleted_manifestation.destroy!
    end

    it 'returns popular works without crashing when a manifestation is deleted' do
      expect { described_class.popular_works }.not_to raise_error
    end

    it 'returns only existing manifestations in order of popularity' do
      result = described_class.popular_works
      expect(result).to eq([manifestation1, manifestation2, manifestation3])
    end

    it 'skips deleted manifestations that still have view events' do
      result = described_class.popular_works
      expect(result).not_to include(deleted_manifestation)
    end

    it 'preloads involved_authorities for efficient querying' do
      # Call popular_works
      result = described_class.popular_works

      # Verify that the association is preloaded by checking that accessing it doesn't trigger queries
      expect do
        result.each do |manifestation|
          manifestation.expression.involved_authorities.to_a
          manifestation.expression.work.involved_authorities.to_a
        end
      end.not_to exceed_query_limit(0)
    end

    context 'when there are no view events' do
      before do
        Ahoy::Event.where(name: 'view', item_type: 'Manifestation').delete_all
      end

      it 'returns an empty array' do
        expect(described_class.popular_works).to eq([])
      end
    end

    context 'when all viewed manifestations have been deleted' do
      before do
        manifestation1.destroy!
        manifestation2.destroy!
        manifestation3.destroy!
      end

      it 'returns an empty array without crashing' do
        expect { described_class.popular_works }.not_to raise_error
        expect(described_class.popular_works).to eq([])
      end
    end
  end

  describe '.update_suspected_typos_list' do
    subject(:run) { described_class.update_suspected_typos_list }

    let(:listkey) { described_class::SUSPECTED_TYPOS_LISTKEY }
    let(:clean_text) { "שלום עולם, מה שלומך?\n" }
    let(:typo_text) { "הוא נכנס לבי1ת ויצא\n" }

    def queued?(manifestation)
      ListItem.exists?(listkey: listkey, item: manifestation)
    end

    context 'when a published text has suspected typos' do
      let!(:flagged) { create(:manifestation, genre: :poetry, markdown: typo_text) }

      it 'queues it with a tally of the findings' do
        expect { run }.to change { queued?(flagged) }.from(false).to(true)
        expect(ListItem.find_by(listkey: listkey, item: flagged).extra).to eq 'digit_in_word:1'
      end
    end

    context 'when a published text is clean' do
      let!(:clean) { create(:manifestation, genre: :poetry, markdown: clean_text) }

      it 'does not queue it' do
        run
        expect(queued?(clean)).to be false
      end
    end

    context 'when a queued text has since been fixed' do
      let!(:fixed) { create(:manifestation, genre: :poetry, markdown: clean_text) }
      let!(:list_item) { create(:list_item, listkey: listkey, item: fixed, extra: 'digit_in_word:1') }

      it 'drops it from the queue' do
        expect { run }.to change { ListItem.exists?(list_item.id) }.from(true).to(false)
      end
    end

    context 'when a queued text still has typos' do
      let!(:flagged) { create(:manifestation, genre: :poetry, markdown: typo_text) }
      let!(:list_item) { create(:list_item, listkey: listkey, item: flagged, extra: 'stale') }

      it 'refreshes the tally in place rather than adding a second entry' do
        run
        expect(ListItem.where(listkey: listkey, item: flagged).pluck(:id)).to eq [list_item.id]
        expect(list_item.reload.extra).to eq 'digit_in_word:1'
      end
    end

    context 'when the text has been whitelisted by an editor' do
      let!(:whitelisted) { create(:manifestation, genre: :poetry, markdown: typo_text) }

      before do
        create(:list_item, listkey: described_class::SUSPECTED_TYPOS_OKAY_LISTKEY, item: whitelisted)
      end

      it 'is not queued' do
        run
        expect(queued?(whitelisted)).to be false
      end

      it 'has any pre-existing queue entry dropped' do
        list_item = create(:list_item, listkey: listkey, item: whitelisted)
        run
        expect(ListItem.exists?(list_item.id)).to be false
      end
    end

    context 'when the text is not published' do
      let!(:unpublished) { create(:manifestation, status: :unpublished, genre: :poetry, markdown: typo_text) }

      it 'is not scanned' do
        run
        expect(queued?(unpublished)).to be false
      end
    end

    context 'when the genre is prose' do
      let(:sentence) { (['אבגד הוזח טיכל מנסע פצקר שתאב גדהו זחטי'] * 4).join(' ') }
      let!(:prose) { create(:manifestation, genre: :prose, markdown: "\n#{sentence}\n") }
      let!(:poem) { create(:manifestation, genre: :poetry, markdown: "\n#{sentence}\n") }

      it 'applies the paragraph check to prose but not to poetry' do
        run
        expect(queued?(prose)).to be true
        expect(queued?(poem)).to be false
      end
    end

    # These examples run the scan more than once, so they call it directly: `run` is a
    # memoized subject and would only ever execute the first time.
    describe 'incremental scanning' do
      include ActiveSupport::Testing::TimeHelpers

      subject(:scan) { described_class.method(:update_suspected_typos_list) }

      let(:last_run_listkey) { described_class::SUSPECTED_TYPOS_LAST_RUN_LISTKEY }
      let!(:flagged) { create(:manifestation, genre: :poetry, markdown: typo_text) }

      # Removing the queue entry between runs makes the next run's behaviour visible: the
      # entry comes back only if the text was actually rescanned.
      def dequeue(manifestation)
        ListItem.where(listkey: listkey, item: manifestation).destroy_all
      end

      it 'records the watermark it scanned through' do
        scan.call
        # Recorded to second precision, and rounded down, so a text saved in the same second
        # is rescanned rather than missed.
        expect(described_class.suspected_typos_scanned_through).to be_within(5.seconds).of(Time.zone.now)
      end

      it 'reuses one marker row across runs rather than accumulating them' do
        scan.call
        scan.call
        expect(ListItem.where(listkey: last_run_listkey).count).to eq 1
      end

      it 'skips a text that has not been modified since the previous run' do
        # Both runs are moved well clear of the text's own timestamp, so the assertion turns
        # on the incremental filter rather than on where a sub-second boundary happened to fall.
        travel(1.minute) { scan.call }
        dequeue(flagged)
        travel(2.minutes) { scan.call }
        expect(queued?(flagged)).to be false
      end

      it 'rescans a text modified since the previous run' do
        scan.call
        dequeue(flagged)
        travel 1.minute do
          flagged.touch
          scan.call
        end
        expect(queued?(flagged)).to be true
      end

      it 'rescans everything when asked for a full run' do
        scan.call
        dequeue(flagged)
        scan.call(full: true)
        expect(queued?(flagged)).to be true
      end

      it 'drops the queue entry of a text unpublished since it was queued' do
        scan.call
        flagged.update!(status: :unpublished)
        scan.call
        expect(queued?(flagged)).to be false
      end

      it 'drops the queue entry of a text whitelisted since it was queued' do
        scan.call
        create(:list_item, listkey: described_class::SUSPECTED_TYPOS_OKAY_LISTKEY, item: flagged)
        scan.call
        expect(queued?(flagged)).to be false
      end
    end
  end

  describe '#soft_redirect_destination' do
    subject(:destination) { deprecated.soft_redirect_destination }

    let(:live) { create(:manifestation) }
    let(:deprecated) { create(:manifestation, status: :deprecated, soft_redirect: live.id) }

    it 'returns the live manifestation it points at' do
      expect(destination).to eq(live)
    end

    it 'is nil when nothing is pointed at' do
      deprecated.update!(soft_redirect: nil)
      expect(destination).to be_nil
    end

    it 'is nil for a manifestation that is not deprecated at all' do
      expect(live.soft_redirect_destination).to be_nil
    end

    it 'walks a chain to the first live manifestation' do
      final = create(:manifestation)
      live.update!(status: :deprecated, soft_redirect: final.id)
      expect(destination).to eq(final)
    end

    it 'is nil when the chain closes into a cycle' do
      live.update!(status: :deprecated, soft_redirect: deprecated.id)
      expect(destination).to be_nil
    end

    it 'gives up rather than walking a chain longer than SOFT_REDIRECT_MAX_HOPS' do
      links = create_list(:manifestation, described_class::SOFT_REDIRECT_MAX_HOPS + 1, status: :deprecated)
      previous = deprecated
      links.each do |link|
        previous.update!(soft_redirect: link.id)
        previous = link
      end
      previous.update!(soft_redirect: create(:manifestation).id)
      expect(destination).to be_nil
    end
  end

  # CollectionsIndex only holds collections with a published manifestation somewhere in their tree,
  # so a status change can move a containing collection (and its ancestors) into or out of the index.
  describe 'keeping CollectionsIndex in step with status changes' do
    let(:series) { create(:collection, collection_type: :series) }
    let(:volume) { create(:collection, collection_type: :volume) }
    let(:manifestation) { create(:manifestation, status: :unpublished) }

    before do
      create(:collection_item, collection: series, item: volume)
      create(:collection_item, collection: volume, item: manifestation)
    end

    it 'indexes the containing collection and its ancestors when the manifestation is published' do
      expect { manifestation.update!(status: :published) }
        .to update_index(CollectionsIndex).and_reindex(volume, series)
    end

    it 'removes them from the index when their only published manifestation is unpublished' do
      manifestation.update!(status: :published)
      expect { manifestation.update!(status: :unpublished) }
        .to update_index(CollectionsIndex).and_delete(volume, series)
    end

    it 'does not touch CollectionsIndex when the status is unchanged' do
      expect { manifestation.update!(title: 'A new title') }
        .not_to update_index(CollectionsIndex)
    end
  end
end

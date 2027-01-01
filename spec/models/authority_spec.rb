# frozen_string_literal: true

require 'rails_helper'

describe Authority do
  describe 'validations' do
    it 'considers empty Authority invalid' do
      a = described_class.new
      expect(a).not_to be_valid
    end

    it 'considers Authority with all mandatory fields filled as valid' do
      a = described_class.new(
        name: Faker::Artist.name,
        intellectual_property: :public_domain,
        person: create(:person)
      )
      expect(a).to be_valid
    end

    it 'strips leading/trailing whitespace from name on save' do
      a = create(:authority, name: '  ביאליק  ', person: create(:person))
      expect(a.reload.name).to eq('ביאליק')
    end

    describe 'uncollected works collection type validation' do
      let(:authority) { build(:authority, uncollected_works_collection: uncollected_works_collection) }

      context 'when uncollected collection is not set' do
        let(:uncollected_works_collection) { nil }

        it { expect(authority).to be_valid }
      end

      context 'when uncollected collection is set and has uncollected type' do
        let(:uncollected_works_collection) { create(:collection, :uncollected) }

        it { expect(authority).to be_valid }
      end

      context 'when uncollected collection is set but has wrong type' do
        let(:uncollected_works_collection) { create(:collection) }

        it 'fails validation' do
          expect(authority).not_to be_valid
          expect(authority.errors[:uncollected_works_collection]).to eq [
            I18n.t('activerecord.errors.models.authority.wrong_collection_type', expected_type: :uncollected)
          ]
        end
      end
    end

    describe '.validate_linked_authority' do
      subject(:result) { authority.valid? }

      let(:authority) do
        described_class.new(
          name: Faker::Artist.name,
          intellectual_property: :public_domain,
          person: person,
          corporate_body: corporate_body
        )
      end

      context 'when person and corporate body are nil' do
        let(:corporate_body) { nil }
        let(:person) { nil }

        it 'fails' do
          expect(result).to be false
          expect(authority.errors[:base]).to contain_exactly(
            I18n.t('activerecord.errors.models.authority.attributes.base.no_linked_authority')
          )
        end
      end

      context 'when person and corporate body both present' do
        let(:corporate_body) { create(:corporate_body) }
        let(:person) { create(:person) }

        it 'fails' do
          expect(result).to be false
          expect(authority.errors[:base]).to contain_exactly(
            I18n.t('activerecord.errors.models.authority.attributes.base.multiple_linked_authorities')
          )
        end
      end

      context 'when person present' do
        let(:corporate_body) { nil }
        let(:person) { create(:person) }

        it { is_expected.to be_truthy }
      end

      context 'when corporate_body present' do
        let(:corporate_body) { create(:corporate_body) }
        let(:person) { nil }

        it { is_expected.to be_truthy }
      end
    end

    describe '.wikidata_uri' do
      subject(:result) { authority.valid? }

      let(:authority) { build(:authority, wikidata_uri: value) }

      context 'when value is blank' do
        let(:value) { '  ' }

        it 'succeed but sets value to nil' do
          expect(result).to be_truthy
          expect(authority.wikidata_uri).to be_nil
        end
      end

      context 'when uri has wrong format' do
        let(:value) { 'http://wikidata.org/wiki/q1234' } # wrong protocol

        it { is_expected.to be false }
      end

      context 'when uri is correct has wrong case' do
        let(:value) { ' HTTPS://wikidata.org/WIKI/q1234  ' }

        it 'normalizes it by adjusting case and removing leading/trailing whitespaces' do
          expect(result).to be_truthy
          expect(authority.wikidata_uri).to eq 'https://wikidata.org/wiki/Q1234'
        end
      end

      context 'when uri is correct but id is not numeric' do
        let(:value) { 'https://wikidata.org/wiki/Q1234A' }

        it { is_expected.to be false }
      end

      context 'when input is a plain number' do
        let(:value) { '123' }

        it 'transforms it into a canonical Wikidata URL' do
          expect(result).to be_truthy
          expect(authority.wikidata_uri).to eq 'https://wikidata.org/wiki/Q123'
        end
      end

      context 'when input is a plain number with whitespace' do
        let(:value) { '  456  ' }

        it 'transforms it into a canonical Wikidata URL' do
          expect(result).to be_truthy
          expect(authority.wikidata_uri).to eq 'https://wikidata.org/wiki/Q456'
        end
      end

      context 'when input is Q-prefixed (uppercase)' do
        let(:value) { 'Q789' }

        it 'transforms it into a canonical Wikidata URL' do
          expect(result).to be_truthy
          expect(authority.wikidata_uri).to eq 'https://wikidata.org/wiki/Q789'
        end
      end

      context 'when input is Q-prefixed (lowercase)' do
        let(:value) { 'q321' }

        it 'transforms it into a canonical Wikidata URL with uppercase Q' do
          expect(result).to be_truthy
          expect(authority.wikidata_uri).to eq 'https://wikidata.org/wiki/Q321'
        end
      end

      context 'when input is Q-prefixed with whitespace' do
        let(:value) { '  Q654  ' }

        it 'transforms it into a canonical Wikidata URL' do
          expect(result).to be_truthy
          expect(authority.wikidata_uri).to eq 'https://wikidata.org/wiki/Q654'
        end
      end
    end
  end

  describe 'instance methods' do
    let(:authority) { create(:authority) }

    describe '.all_genres' do
      subject { authority.all_genres }

      before do
        create(:manifestation, author: authority, genre: 'poetry')
        create(:manifestation, author: authority, genre: 'poetry')
        create(:manifestation, illustrator: authority, genre: 'fables') # illustrated works should not be included
        create(:manifestation, translator: authority, orig_lang: 'ru', genre: 'article')
        create(:manifestation, translator: authority, orig_lang: 'ru', genre: 'memoir')
        create(:manifestation, editor: authority, genre: 'prose') # edited works should not be included
      end

      it { is_expected.to eq %w(article memoir poetry) }
    end

    describe '.genre_stats' do
      subject(:result) { authority.genre_stats }

      let!(:poetry_as_author) { create(:manifestation, author: authority, genre: :poetry) }
      let!(:poetry_as_author2) { create(:manifestation, author: authority, genre: :poetry) }
      let!(:memoir_as_translator) { create(:manifestation, orig_lang: 'ru', translator: authority, genre: :memoir) }
      let!(:article_as_translator) { create(:manifestation, orig_lang: 'en', translator: authority, genre: :article) }
      let!(:fables_as_illustrator) { create(:manifestation, illustrator: authority, genre: :fables) }
      let!(:prose_as_editor) { create(:manifestation, editor: authority, genre: :prose) }
      let!(:unpublished) { create(:manifestation, author: authority, genre: :drama, status: :unpublished) }

      before do
        create_list(:manifestation, 3) # unrelated manifestations
      end

      it 'returns hash with genre counts for all roles, excluding unpublished works' do
        expect(result).to eq({
                               'poetry' => 2,
                               'memoir' => 1,
                               'article' => 1,
                               'fables' => 1,
                               'prose' => 1
                             })
      end

      it 'does not include genres with zero manifestations' do
        expect(result.keys).not_to include('drama', 'letters', 'reference', 'lexicon')
      end

      context 'when authority has no manifestations' do
        let(:authority_without_works) { create(:authority) }

        it 'returns empty hash' do
          expect(authority_without_works.genre_stats).to eq({})
        end
      end

      context 'when authority has multiple roles in same manifestation' do
        let!(:multi_role) { create(:manifestation, author: authority, illustrator: authority, genre: :letters) }

        it 'counts the manifestation only once per genre' do
          expect(result['letters']).to eq(1)
        end
      end

      context 'when all manifestations are unpublished' do
        before do
          Manifestation.where(id: [poetry_as_author, poetry_as_author2, memoir_as_translator,
                                   article_as_translator, fables_as_illustrator, prose_as_editor].map(&:id))
                       .update_all(status: Manifestation.statuses[:unpublished])
        end

        it 'returns empty hash' do
          expect(result).to eq({})
        end
      end
    end

    describe '.cached_genre_stats' do
      subject(:cached_result) { authority.cached_genre_stats }

      let!(:poetry_as_author) { create(:manifestation, author: authority, genre: :poetry) }
      let!(:memoir_as_translator) { create(:manifestation, orig_lang: 'ru', translator: authority, genre: :memoir) }

      before do
        Rails.cache.clear
      end

      it 'returns the same result as genre_stats' do
        expect(cached_result).to eq(authority.genre_stats)
      end

      it 'caches the result across multiple calls' do
        expected_result = { 'poetry' => 1, 'memoir' => 1 }

        # First call should compute and cache the result
        first_result = authority.cached_genre_stats
        expect(first_result).to eq(expected_result)

        # Second call should return the same cached result
        second_result = authority.cached_genre_stats
        expect(second_result).to eq(first_result)
        expect(second_result).to eq(expected_result)
      end

      it 'uses the correct cache key' do
        allow(Rails.cache).to receive(:fetch).and_call_original
        authority.cached_genre_stats
        expect(Rails.cache).to have_received(:fetch).with("au_#{authority.id}_genre_stats_v2", expires_in: 12.hours)
      end
    end

    describe '.most_read' do
      subject { authority.most_read(limit).pluck(:id) }

      let!(:manifestation_1) { create(:manifestation, author: authority, impressions_count: 10, genre: :fables) }
      let!(:manifestation_2) { create(:manifestation, author: authority, impressions_count: 20, genre: :memoir) }
      let!(:manifestation_3) { create(:manifestation, author: authority, impressions_count: 30, genre: :article) }

      context 'when limit is less than total number of works' do
        let(:limit) { 2 }

        it { is_expected.to eq [manifestation_3.id, manifestation_2.id] }
      end

      context 'when limit is equal to total number of works' do
        let(:limit) { 3 }

        it { is_expected.to eq [manifestation_3.id, manifestation_2.id, manifestation_1.id] }
      end

      context 'when limit is bigger than total number of works' do
        let(:limit) { 4 }

        it { is_expected.to eq [manifestation_3.id, manifestation_2.id, manifestation_1.id] }
      end
    end

    describe '.any_hebrew_works?' do
      subject { authority.any_hebrew_works? }

      context 'when authority has no works' do
        it { is_expected.to be false }
      end

      context 'when authority has original and translated works but not in hebrew' do
        before do
          create(:manifestation, language: 'he', orig_lang: 'de', author: authority)
          create(:manifestation, language: 'en', orig_lang: 'he', translator: authority)
        end

        it { is_expected.to be false }
      end

      context 'when authority has original work in hebrew' do
        before do
          create(:manifestation, language: 'de', orig_lang: 'he', author: authority)
        end

        it { is_expected.to be_truthy }
      end

      context 'when authority has translated work in hebrew' do
        before do
          create(:manifestation, language: 'he', orig_lang: 'ru', translator: authority)
        end

        it { is_expected.to be_truthy }
      end
    end

    describe '.any_non_hebrew_works?' do
      subject { authority.any_non_hebrew_works? }

      context 'when authority has no works' do
        it { is_expected.to be false }
      end

      context 'when authority has non-hebrew work' do
        before do
          create(:manifestation, orig_lang: 'ru', author: authority)
        end

        it { is_expected.to be_truthy }
      end

      context 'when authority has hebrew work' do
        before do
          create(:manifestation, orig_lang: 'he', author: authority)
        end

        it { is_expected.to be false }
      end
    end

    describe '.latest_stuff' do
      subject(:latest_stuff) { authority.latest_stuff }

      let!(:original_work) { create(:manifestation, author: authority) }
      let!(:translated_work) { create(:manifestation, orig_lang: 'ru', translator: authority) }
      let!(:edited_work) { create(:manifestation, orig_lang: 'ru', editor: authority) }

      it 'returns latest original and translated works' do
        expect(latest_stuff).to contain_exactly(original_work, translated_work)
      end

      context 'when a manifestation belongs to a non-primary work' do
        let!(:non_primary_work) { create(:manifestation, author: authority, primary: false) }

        it 'excludes the non-primary manifestation' do
          expect(latest_stuff).not_to include(non_primary_work)
        end
      end

      context 'when more than 20 records present' do
        before do
          create_list(:manifestation, 25, author: authority)
        end

        it 'returns first 20 records only' do
          expect(latest_stuff.length).to eq 20
        end
      end
    end

    describe '.works_since' do
      subject(:works_since) { authority.works_since(2.weeks.ago, 100) }

      let!(:recent_original) { create(:manifestation, author: authority, created_at: 1.week.ago) }
      let!(:recent_translation) do
        create(:manifestation, orig_lang: 'ru', translator: authority, created_at: 1.week.ago)
      end
      let!(:old_work) { create(:manifestation, author: authority, created_at: 3.months.ago) }

      it 'returns recent original and translated works' do
        expect(works_since).to include(recent_original, recent_translation)
      end

      it 'excludes old works' do
        expect(works_since).not_to include(old_work)
      end

      context 'when a recent manifestation belongs to a non-primary work' do
        let!(:non_primary_recent) do
          create(:manifestation, author: authority, primary: false, created_at: 1.week.ago)
        end

        it 'excludes the non-primary manifestation' do
          expect(works_since).not_to include(non_primary_recent)
        end
      end
    end

    describe '.cached_works_count' do
      subject { authority.cached_works_count }

      before do
        create(:manifestation, author: authority) # should be counted
        create(:manifestation, editor: authority) # should be counted
        create(:manifestation, orig_lang: 'de', author: authority, translator: authority) # should be counted only once
        create(:manifestation, author: authority, status: :unpublished) # should not be counted
        create(:manifestation, editor: authority, status: :unpublished) # should not be counted
        create(:manifestation)                                          # should not be counted
      end

      it { is_expected.to eq 3 }
    end

    describe '.cached_collections_count' do
      subject { authority.cached_collections_count }

      before do
        Rails.cache.clear

        # Create collections of countable types where authority is involved in various roles
        collection1 = create(:collection, collection_type: :volume)
        collection2 = create(:collection, collection_type: :periodical)
        collection3 = create(:collection, collection_type: :periodical_issue)

        # Add authority to collections through involved_authorities
        create(:involved_authority, authority: authority, item: collection1, role: :author)
        create(:involved_authority, authority: authority, item: collection2, role: :editor)
        create(:involved_authority, authority: authority, item: collection3, role: :translator)

        # Create a collection without this authority (should not be counted)
        create(:collection, collection_type: :volume)
      end

      it { is_expected.to eq 3 }

      # Collection types the reader never sees as a title of their own: a `series` is a section
      # inside a volume, so counting it made the author page advertise more titles than its TOC
      # shows volume cards (benyehuda.org/author/1024 said 4 titles over 2 volumes).
      context 'when the authority is also involved in collections of non-title types' do
        before do
          %i(series volume_series other).each do |collection_type|
            uncountable = create(:collection, collection_type: collection_type)
            create(:involved_authority, authority: authority, item: uncountable, role: :author)
          end
          Rails.cache.clear
        end

        it { is_expected.to eq 3 }

        it 'only counts types that actually exist in the enum' do
          expect(Collection.collection_types.keys).to include(*Authority::COUNTED_COLLECTION_TYPES.map(&:to_s))
        end
      end

      it 'caches the result' do
        allow(Rails.cache).to receive(:fetch).and_call_original

        first_result = authority.cached_collections_count
        second_result = authority.cached_collections_count

        expect(first_result).to eq 3
        expect(second_result).to eq first_result
        # Both calls go through the cache; only the first one runs the query behind it
        expect(Rails.cache).to have_received(:fetch)
          .with("au_#{authority.id}_counted_collections_count", expires_in: 12.hours).twice
      end
    end

    describe '.all_works_by_title' do
      subject { authority.all_works_by_title(title) }

      let(:title) { 'search term' }
      let!(:translated_work) do
        create(
          :manifestation,
          title: "translated #{title} work", language: 'he', orig_lang: 'ru', translator: authority
        )
      end
      let!(:original_work) do
        create(:manifestation, title: "original #{title} work", author: authority)
      end

      # this item should not be duplicated
      let!(:original_and_translated_work) do
        create(:manifestation,
               title: "original translated #{title} work", language: 'he', orig_lang: 'ru',
               author: authority, translator: authority)
      end

      before do
        # those records has different title
        create_list(:manifestation, 2, language: 'he', orig_lang: 'ru', translator: authority)
        create_list(:manifestation, 2, author: authority)
      end

      it { is_expected.to contain_exactly(original_work, translated_work, original_and_translated_work) }
    end

    describe '.manifestations' do
      let!(:as_author) { create(:manifestation, author: authority) }
      let!(:as_translator) { create(:manifestation, translator: authority, orig_lang: 'en') }
      let!(:as_author_and_illustrator) { create(:manifestation, author: authority, illustrator: authority) }
      let!(:as_author_unpublished) { create(:manifestation, author: authority, status: :unpublished) }
      let!(:as_illustrator_on_expression_level) do
        create(:manifestation).tap do |manifestation|
          manifestation.expression.involved_authorities.create!(role: :illustrator, authority: authority)
        end
      end

      before do
        create_list(:manifestation, 5)
      end

      context 'when single role is passed' do
        it 'returns all manifestations where authority has given role, including unpublished' do
          expect(authority.manifestations(:author)).to contain_exactly(
            as_author,
            as_author_unpublished,
            as_author_and_illustrator
          )
          expect(authority.manifestations(:translator)).to eq [as_translator]
          expect(authority.manifestations(:illustrator)).to contain_exactly(
            as_author_and_illustrator,
            as_illustrator_on_expression_level
          )
          expect(authority.manifestations(:editor)).to be_empty
        end
      end

      context 'when several roles are passed' do
        it 'returns all manifestations where authority has given role, including unpublished' do
          expect(authority.manifestations(:author, :editor)).to contain_exactly(
            as_author,
            as_author_unpublished,
            as_author_and_illustrator
          )

          expect(authority.manifestations(:author, :translator)).to contain_exactly(
            as_author,
            as_author_unpublished,
            as_author_and_illustrator,
            as_translator
          )

          expect(authority.manifestations(:translator, :illustrator)).to contain_exactly(
            as_translator,
            as_author_and_illustrator,
            as_illustrator_on_expression_level
          )

          expect(authority.manifestations(:editor, :other)).to be_empty
        end
      end

      context 'when no roles are passed' do
        it 'returns all manifestations where authority has any role, including unpublished' do
          expect(authority.manifestations).to contain_exactly(
            as_author,
            as_author_unpublished,
            as_author_and_illustrator,
            as_translator,
            as_illustrator_on_expression_level
          )
        end
      end
    end

    describe '.published_manifestations' do
      let!(:as_author) { create(:manifestation, author: authority) }
      let!(:as_translator) { create(:manifestation, translator: authority, orig_lang: 'en') }
      let!(:as_author_and_illustrator) { create(:manifestation, author: authority, illustrator: authority) }
      let!(:as_author_unpublished) { create(:manifestation, author: authority, status: :unpublished) }

      before do
        create_list(:manifestation, 5)
      end

      it 'works correctly and ignores unpublished works' do
        expect(authority.published_manifestations).to contain_exactly(
          as_author, as_translator, as_author_and_illustrator
        )
        expect(authority.published_manifestations(:author)).to contain_exactly(
          as_author, as_author_and_illustrator
        )
        expect(authority.published_manifestations(:translator, :illustrator)).to contain_exactly(
          as_translator, as_author_and_illustrator
        )
        expect(authority.published_manifestations(:editor)).to be_empty
      end
    end

    describe '.original_works_by_genre' do
      subject(:result) { authority.original_works_by_genre }

      let!(:fables) { create_list(:manifestation, 5, genre: :fables, author: authority) }
      let!(:poetry) { create_list(:manifestation, 2, genre: :poetry, author: authority) }

      # The order of works within a genre is not defined
      it 'works correctly' do
        expect(result).to match({
                                  'article' => [],
                                  'drama' => [],
                                  'fables' => match_array(fables),
                                  'letters' => [],
                                  'lexicon' => [],
                                  'memoir' => [],
                                  'poetry' => match_array(poetry),
                                  'prose' => [],
                                  'reference' => [],
                                  'visual_art' => []
                                })
      end
    end

    describe '.translations_by_genre' do
      subject(:result) { authority.translations_by_genre }

      let!(:memoirs) { create_list(:manifestation, 5, genre: :memoir, orig_lang: :ru, translator: authority) }
      let!(:poetry) { create_list(:manifestation, 2, genre: :poetry, orig_lang: :en, translator: authority) }
      let!(:articles) { create_list(:manifestation, 3, genre: :article, orig_lang: :de, translator: authority) }

      # The order of works within a genre is not defined
      it 'works correctly' do
        expect(result).to match({
                                  'article' => match_array(articles),
                                  'drama' => [],
                                  'fables' => [],
                                  'letters' => [],
                                  'lexicon' => [],
                                  'memoir' => match_array(memoirs),
                                  'poetry' => match_array(poetry),
                                  'prose' => [],
                                  'reference' => [],
                                  'visual_art' => []
                                })
      end
    end

    describe 'responsibility_statement update on name change' do
      let(:author) { create(:authority, name: 'Original Name') }
      let!(:manifestation) { create(:manifestation, author: author) }

      it 'enqueues Job to update responsibility changes' do
        expect do
          author.update!(name: 'New Name')
        end.to have_enqueued_job(UpdateManifestationResponsibilityStatementsJob).with([manifestation.id])
      end

      it 'includes the new name in responsibility_statement' do
        perform_enqueued_jobs do
          author.update!(name: 'Updated Name')
        end
        manifestation.reload
        expect(manifestation.responsibility_statement).to include('Updated Name')
      end
    end

    describe '#update_other_designation' do
      let(:authority) { create(:authority, name: 'פִּתְאֹם') }

      it 'updates other_designation with forms from AlternateHebrewForms service' do
        authority.update_column(:other_designation, nil)
        authority.update_other_designation
        expect(authority.other_designation).to eq('פתאם; פיתאום')
      end

      it 'preserves existing other designation and adds new ones' do
        authority.update_column(:other_designation, 'עוד משהו')
        authority.update_other_designation
        expect(authority.other_designation).to eq('עוד משהו; פתאם; פיתאום')
      end

      it 'removes duplicates when combining existing and new alternate forms' do
        authority.update_column(:other_designation, 'פיתאום')
        authority.update_other_designation
        expect(authority.other_designation).to eq('פיתאום; פתאם')
      end

      it 'handles empty existing other_designation' do
        authority.update_column(:other_designation, '')
        authority.update_other_designation
        expect(authority.other_designation).to eq('פתאם; פיתאום')
      end

      it 'handles nil existing other_designation' do
        authority.update_column(:other_designation, nil)
        authority.update_other_designation
        expect(authority.other_designation).to eq('פתאם; פיתאום')
      end

      context 'when other_designation has some other (user-provided) names' do
        it 'preserves existing other_designation' do
          authority.update_column(:other_designation, 'משהו אחר')
          authority.update_other_designation
          expect(authority.other_designation).to eq('משהו אחר; פתאם; פיתאום')
        end
      end
    end

    describe 'before_save callbacks' do
      let(:authority) { build(:authority, name: 'מִבְחַר שִירִים') }

      describe 'update_other_designation callback' do
        it 'is triggered when name changes' do
          expect(authority).to receive(:update_other_designation)
          authority.save!
        end

        it 'is not triggered when name does not change' do
          authority.save!
          authority.reload
          expect(authority).not_to receive(:update_other_designation)
          authority.update!(other_designation: 'new designation')
        end

        it 'is triggered when name changes on update' do
          authority.save!
          authority.reload
          expect(authority).to receive(:update_other_designation)
          authority.update!(name: 'שם חדש')
        end
      end
    end

    describe '.sorted_comparison_names' do
      context 'when authority has only a name' do
        let(:authority) { create(:authority, name: 'James Smith', other_designation: nil) }

        it 'returns array with sorted name' do
          expect(authority.sorted_comparison_names).to eq(['James Smith'])
        end
      end

      context 'when name has multiple words' do
        let(:authority) { create(:authority, name: 'Robert Ames', other_designation: nil) }

        it 'sorts words alphabetically within the name' do
          expect(authority.sorted_comparison_names).to eq(['Ames Robert'])
        end
      end

      context 'when name has three words' do
        let(:authority) { create(:authority, name: 'James Clark Maxwell', other_designation: nil) }

        it 'sorts all words alphabetically' do
          expect(authority.sorted_comparison_names).to eq(['Clark James Maxwell'])
        end
      end

      context 'when authority has alternate names in other_designation' do
        let(:authority) do
          create(:authority, name: 'James Smith', other_designation: 'Robert Ames; John Doe')
        end

        it 'returns sorted array of all sorted names' do
          result = authority.sorted_comparison_names
          expect(result).to eq(['Ames Robert', 'Doe John', 'James Smith'])
        end
      end

      context 'when other_designation has names with extra spaces' do
        let(:authority) do
          create(:authority, name: 'Alice Brown', other_designation: ' Robert Green  ; Mary White ')
        end

        it 'handles spaces correctly' do
          result = authority.sorted_comparison_names
          expect(result).to eq(['Alice Brown', 'Green Robert', 'Mary White'])
        end
      end

      context 'when other_designation is empty string' do
        let(:authority) { create(:authority, name: 'John Doe', other_designation: '') }

        it 'returns only the main name sorted' do
          expect(authority.sorted_comparison_names).to eq(['Doe John'])
        end
      end
    end

    describe '#normalize_sort_name' do
      let(:authority) { build(:authority) }

      it 'replaces Hebrew maqaf (־) with space' do
        authority.sort_name = 'חנה־לאה'
        authority.normalize_sort_name
        expect(authority.sort_name).to eq('חנה לאה')
      end

      it 'replaces regular hyphen (-) with space' do
        authority.sort_name = 'Smith-Jones'
        authority.normalize_sort_name
        expect(authority.sort_name).to eq('Smith Jones')
      end

      it 'replaces en dash (–) with space' do
        authority.sort_name = 'Name–Other'
        authority.normalize_sort_name
        expect(authority.sort_name).to eq('Name Other')
      end

      it 'replaces em dash (—) with space' do
        authority.sort_name = 'Name—Other'
        authority.normalize_sort_name
        expect(authority.sort_name).to eq('Name Other')
      end

      it 'replaces multiple types of dashes in one string' do
        authority.sort_name = 'חנה־לאה–Smith-Jones—Test'
        authority.normalize_sort_name
        expect(authority.sort_name).to eq('חנה לאה Smith Jones Test')
      end

      it 'does nothing when sort_name is nil' do
        authority.sort_name = nil
        expect { authority.normalize_sort_name }.not_to raise_error
        expect(authority.sort_name).to be_nil
      end

      it 'does nothing when sort_name is empty' do
        authority.sort_name = ''
        authority.normalize_sort_name
        expect(authority.sort_name).to eq('')
      end

      it 'normalizes sort_name on save' do
        authority.sort_name = 'Test-Name'
        authority.save!
        expect(authority.sort_name).to eq('Test Name')
      end

      it 'normalizes sort_name on update' do
        authority.save!
        authority.update!(sort_name: 'חנה־לאה')
        expect(authority.reload.sort_name).to eq('חנה לאה')
      end
    end

    describe '#volumes_including_series' do
      subject(:result) { authority.volumes_including_series }

      let(:authority) { create(:authority) }

      context 'with a volume the authority is directly involved in' do
        let!(:own_volume) { create(:collection, collection_type: :volume, authors: [authority]) }

        it 'includes it, as #volumes does' do
          expect(result).to contain_exactly(own_volume)
        end
      end

      context 'with a volume that only its containing volume_series credits the authority for' do
        let(:series_volume) { create(:collection, collection_type: :volume, authors: []) }
        let!(:series) do
          create(:collection, collection_type: :volume_series, authors: [authority],
                              included_collections: [series_volume])
        end

        it 'includes the volume even though it has no involved_authorities of its own' do
          expect(series_volume.involved_authorities).to be_empty
          expect(result).to contain_exactly(series_volume)
        end

        it 'is exactly what #volumes misses' do
          expect(authority.volumes).to be_empty
        end

        it 'does not include the volume_series itself' do
          expect(result).not_to include(series)
        end
      end

      context 'when a volume is both directly credited and inside a credited series' do
        let(:volume) { create(:collection, collection_type: :volume, authors: [authority]) }

        before do
          create(:collection, collection_type: :volume_series, authors: [authority],
                              included_collections: [volume])
        end

        it 'returns it once' do
          expect(result.to_a).to contain_exactly(volume)
        end
      end

      context 'with a volume_series belonging to a different authority' do
        let(:other_volume) { create(:collection, collection_type: :volume, authors: []) }

        before do
          create(:collection, collection_type: :volume_series, authors: [create(:authority)],
                              included_collections: [other_volume])
        end

        it 'does not include that series\' volumes' do
          expect(result).to be_empty
        end
      end

      context 'with a non-volume collection inside a credited volume_series' do
        let(:nested_series) { create(:collection, collection_type: :series, authors: []) }

        before do
          create(:collection, collection_type: :volume_series, authors: [authority],
                              included_collections: [nested_series])
        end

        it 'excludes it, since only volumes are selectable' do
          expect(result).to be_empty
        end
      end
    end
  end

  describe 'scopes' do
    describe '.featurable' do
      let!(:featurable_authority) { create(:authority, do_not_feature: false) }
      let!(:non_featurable_authority) { create(:authority, do_not_feature: true) }

      it 'includes authorities with do_not_feature false' do
        expect(described_class.featurable).to include(featurable_authority)
      end

      it 'excludes authorities with do_not_feature true' do
        expect(described_class.featurable).not_to include(non_featurable_authority)
      end

      it 'excludes pageless authorities' do
        pageless = create(:authority, do_not_feature: false, pageless: true)
        expect(described_class.featurable).not_to include(pageless)
      end
    end

    describe '.with_published_works' do
      let!(:with_published) { create(:manifestation, status: :published).authors.first }
      let!(:with_unpublished) { create(:manifestation, status: :unpublished).authors.first }
      let!(:without_works) { create(:authority) }

      it 'includes only authorities with a published work' do
        result = described_class.with_published_works
        expect(result).to include(with_published)
        expect(result).not_to include(with_unpublished, without_works)
      end
    end

    describe '.not_pageless' do
      let!(:regular_authority) { create(:authority) }
      let!(:pageless_authority) { create(:authority, pageless: true) }

      it 'includes authorities without the pageless flag' do
        expect(described_class.not_pageless).to include(regular_authority)
      end

      it 'excludes pageless authorities' do
        expect(described_class.not_pageless).not_to include(pageless_authority)
      end
    end
  end

  describe '#publish!' do
    let(:authority) { create(:authority, status: :unpublished) }
    let!(:text) { create(:manifestation, author: authority, orig_lang: 'he', status: :unpublished) }
    let!(:deprecated_text) { create(:manifestation, author: authority, orig_lang: 'he', status: :deprecated) }

    it 'publishes the works, leaving deprecated ones alone' do
      authority.publish!
      expect(authority.reload).to be_published
      expect(text.reload).to be_published
      expect(deprecated_text.reload).to be_deprecated
    end

    it 'holds back works rejected by the given block' do
      authority.publish! { |m| m != text }
      expect(authority.reload).to be_published
      expect(text.reload).to be_unpublished
    end
  end

  # published_at backs the 'upload date' sort on /authors (AuthoritiesIndex#pby_publication_date).
  # It used to be written only inside #publish!, so authorities published by any other route kept a
  # NULL and, since Elasticsearch sorts missing values last, never surfaced under 'newest first'.
  describe 'published_at stamping' do
    it 'stamps published_at when an unpublished authority is published directly' do
      authority = create(:authority, status: :unpublished, published_at: nil)
      expect { authority.update!(status: :published) }
        .to change { authority.reload.published_at }.from(nil).to(be_present)
    end

    it 'stamps published_at when an awaiting_first authority is published' do
      authority = create(:authority, status: :awaiting_first, published_at: nil)
      authority.published!
      expect(authority.reload.published_at).to be_present
    end

    it 'stamps published_at on an authority created as published' do
      expect(create(:authority, status: :published).published_at).to be_present
    end

    it 'stamps published_at via #publish!' do
      authority = create(:authority, status: :unpublished, published_at: nil)
      Chewy.strategy(:atomic) { authority.publish! }
      expect(authority.reload.published_at).to be_present
    end

    it 'does not override an explicitly supplied published_at on publish transition' do
      explicit_time = Time.zone.parse('2012-05-06 07:08:09')
      authority = create(:authority, status: :unpublished, published_at: nil)
      authority.update!(status: :published, published_at: explicit_time)
      expect(authority.reload.published_at).to eq(explicit_time)
    end

    it 'leaves published_at alone when a published authority is edited' do
      authority = create(:authority, status: :published)
      expect { authority.update!(name: 'New Name') }.not_to(change { authority.reload.published_at })
    end

    it 'leaves published_at alone when an authority is unpublished' do
      authority = create(:authority, status: :published)
      expect { authority.update!(status: :unpublished) }.not_to(change { authority.reload.published_at })
    end

    # Deliberate: publish! also back-dates the works' created_at to now so they resurface in
    # whatsnew, so a re-published authority is likewise treated as newly available.
    it 're-stamps published_at when a previously published authority is published again' do
      authority = create(:authority, status: :published, published_at: 2.years.ago)
      authority.update!(status: :unpublished)
      expect { authority.update!(status: :published) }
        .to change { authority.reload.published_at.to_date }.to(Time.zone.today)
    end
  end

  # This number is shown to readers as 'N authors in the project' and labels a link to the
  # authorities list, so it must count exactly what that list shows.
  describe '.cached_count' do
    let!(:published_authority) { create(:authority, status: :published) }

    it 'counts published authorities' do
      expect(described_class.cached_count).to eq 1
    end

    it 'excludes unpublished authorities' do
      create(:authority, status: :unpublished)
      expect(described_class.cached_count).to eq 1
    end

    it 'excludes awaiting_first authorities' do
      create(:authority, status: :awaiting_first)
      expect(described_class.cached_count).to eq 1
    end

    it 'excludes pageless authorities' do
      create(:authority, status: :published, pageless: true)
      expect(described_class.cached_count).to eq 1
    end
  end

  describe 'pageless authorities' do
    let!(:pageless_authority) { create(:authority, pageless: true) }
    let!(:regular_authority) { create(:authority) }

    describe '.pageless_ids' do
      it 'lists the ids of pageless authorities only' do
        expect(described_class.pageless_ids).to include(pageless_authority.id)
        expect(described_class.pageless_ids).not_to include(regular_authority.id)
      end
    end

    describe '.pageless_id?' do
      it 'is true for a pageless authority' do
        expect(described_class.pageless_id?(pageless_authority.id)).to be true
      end

      it 'is false for a regular authority' do
        expect(described_class.pageless_id?(regular_authority.id)).to be false
      end

      it 'accepts a string id' do
        expect(described_class.pageless_id?(pageless_authority.id.to_s)).to be true
      end
    end

    # The id list is cached, so toggling the flag must invalidate that cache -- otherwise an authority
    # would stay (un)linked for up to 12 hours after an editor changed it.
    describe 'cache invalidation' do
      around do |example|
        original = Rails.cache
        Rails.cache = ActiveSupport::Cache::MemoryStore.new
        example.run
        Rails.cache = original
      end

      it 'picks up an authority that has become pageless' do
        expect(described_class.pageless_id?(regular_authority.id)).to be false
        regular_authority.update!(pageless: true)
        expect(described_class.pageless_id?(regular_authority.id)).to be true
      end

      it 'picks up an authority that has stopped being pageless' do
        expect(described_class.pageless_id?(pageless_authority.id)).to be true
        pageless_authority.update!(pageless: false)
        expect(described_class.pageless_id?(pageless_authority.id)).to be false
      end

      it 'picks up a destroyed pageless authority' do
        expect(described_class.pageless_id?(pageless_authority.id)).to be true
        pageless_authority.destroy!
        expect(described_class.pageless_ids).not_to include(pageless_authority.id)
      end
    end
  end

  describe '.popular_authors' do
    before do
      # Clear cache before test
      Rails.cache.delete('m_popular_authors')
    end

    let!(:popular_authority) { create(:authority) }
    let!(:popular_non_featurable) { create(:authority, do_not_feature: true) }
    let!(:unpopular_authority) { create(:authority) }

    before do
      # Create view events for popular authorities
      20.times do
        create(:ahoy_event, :with_item, name: 'view', item: popular_authority, time: 1.week.ago)
      end
      15.times do
        create(:ahoy_event, :with_item, name: 'view', item: popular_non_featurable, time: 1.week.ago)
      end
      5.times do
        create(:ahoy_event, :with_item, name: 'view', item: unpopular_authority, time: 1.week.ago)
      end
    end

    it 'includes popular authorities that are featurable' do
      result = described_class.popular_authors
      expect(result).to include(popular_authority)
    end

    it 'excludes popular authorities with do_not_feature flag' do
      result = described_class.popular_authors
      expect(result).not_to include(popular_non_featurable)
    end
  end

  describe 'credits' do
    let(:authority) { create(:authority, legacy_credits: legacy_credits) }
    let(:legacy_credits) { nil }

    describe '#fetch_credits' do
      subject(:fetched_credits) { authority.fetch_credits.lines.map(&:strip) }

      let(:legacy_credits) { "רינה רוזן\nגלי סנדיק" }

      before do
        create(:manifestation, author: authority, credits: "נורית רכס\nגלי סנדיק")
        create(:manifestation, author: authority, credits: "אביבה שמר\n...\n\nשלומית אפל")
      end

      # 'גלי סנדיק' appears both in the manual credits and in a work's credits, and 'נורית רכס'
      # appears in two different works
      it 'merges manual and harvested credits into a sorted list with no repetitions' do
        expect(fetched_credits).to eq ['אביבה שמר', 'גלי סנדיק', 'נורית רכס', 'רינה רוזן', 'שלומית אפל']
      end

      it 'sorts and dedups credits cached in an arbitrary order (e.g. cached by older code)' do
        authority.update_column(:cached_credits, "נורית רכס\nאביבה שמר\nנורית רכס")
        expect(fetched_credits).to eq ['אביבה שמר', 'נורית רכס']
      end

      it 'recomputes the credits when the manual credits are edited' do
        expect(fetched_credits).to include 'רינה רוזן'
        authority.update!(legacy_credits: 'גלי סנדיק')
        expect(authority.fetch_credits.lines.map(&:strip)).not_to include 'רינה רוזן'
      end
    end

    describe 'legacy_credits normalization on save' do
      let(:legacy_credits) { " נורית רכס \nגלי סנדיק\n\nנורית רכס\nאביבה שמר" } # with a repeated name

      it 'stores the manually-maintained credits sorted, stripped and deduplicated' do
        expect(authority.reload.legacy_credits).to eq "אביבה שמר\nגלי סנדיק\nנורית רכס"
      end

      context 'when legacy_credits is blank' do
        let(:legacy_credits) { nil }

        it 'leaves it alone' do
          expect(authority.reload.legacy_credits).to be_nil
        end
      end
    end
  end
end

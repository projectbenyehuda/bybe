# frozen_string_literal: true

require 'rails_helper'

describe Ingestible do
  describe '.author_required?' do
    it 'requires an author for non-visual-art genres even when an artist is linked' do
      expect(described_class.author_required?('prose', %w(illustrator))).to be true
    end

    it 'does not require an author when one is linked' do
      expect(described_class.author_required?('prose', %w(author))).to be false
    end

    it 'does not require an author for visual art with a linked artist' do
      expect(described_class.author_required?('visual_art', %w(photographer))).to be false
    end

    it 'does not require an author for visual art with no one linked' do
      expect(described_class.author_required?('visual_art', [])).to be false
    end
  end

  describe 'collection_authorities and default_authorities' do
    let(:ingestible) { create(:ingestible) }
    let(:authority1) { create(:authority) }
    let(:authority2) { create(:authority) }

    describe '#should_mirror_authorities?' do
      context 'when default_authorities is blank' do
        it 'returns true' do
          ingestible.default_authorities = ''
          ingestible.collection_authorities = [{ seqno: 1, authority_id: authority1.id,
                                                 authority_name: authority1.name, role: 'author' }].to_json
          expect(ingestible.should_mirror_authorities?).to be true
        end
      end

      context 'when default_authorities matches old collection_authorities' do
        it 'returns true' do
          old_coll = [{ seqno: 1, authority_id: authority1.id, authority_name: authority1.name,
                        role: 'author' }].to_json
          ingestible.collection_authorities = old_coll
          ingestible.default_authorities = old_coll
          ingestible.save!
          # Now change collection_authorities
          new_coll = [{ seqno: 1, authority_id: authority2.id, authority_name: authority2.name,
                        role: 'author' }].to_json
          ingestible.collection_authorities = new_coll
          expect(ingestible.should_mirror_authorities?).to be true
        end
      end

      context 'when default_authorities has been manually changed' do
        it 'returns false' do
          ingestible.collection_authorities = [{ seqno: 1, authority_id: authority1.id,
                                                 authority_name: authority1.name, role: 'author' }].to_json
          ingestible.default_authorities = [{ seqno: 1, authority_id: authority2.id,
                                              authority_name: authority2.name, role: 'translator' }].to_json
          ingestible.save!
          # Now change collection_authorities - should not mirror
          new_coll = [{ seqno: 1, authority_id: authority1.id, authority_name: authority1.name,
                        role: 'editor' }].to_json
          ingestible.collection_authorities = new_coll
          expect(ingestible.should_mirror_authorities?).to be false
        end
      end
    end

    describe '#mirror_collection_to_default_authorities' do
      it 'copies collection_authorities to default_authorities' do
        coll_auth = [{ seqno: 1, authority_id: authority1.id, authority_name: authority1.name,
                       role: 'author' }].to_json
        ingestible.collection_authorities = coll_auth
        ingestible.mirror_collection_to_default_authorities
        expect(ingestible.default_authorities).to eq(coll_auth)
      end
    end

    describe '#update_authorities_and_metadata_from_volume' do
      let(:collection) { create(:collection) }
      let!(:involved_authority) do
        collection.involved_authorities.create!(authority: authority1, role: :author)
      end

      it 'populates collection_authorities from volume' do
        ingestible.update!(prospective_volume_id: collection.id.to_s)
        ingestible.update_authorities_and_metadata_from_volume
        expect(ingestible.collection_authorities).to be_present
        coll_auths = JSON.parse(ingestible.collection_authorities)
        expect(coll_auths.length).to eq(1)
        expect(coll_auths.first['authority_id']).to eq(authority1.id)
        expect(coll_auths.first['role']).to eq('author')
      end

      it 'mirrors to default_authorities when appropriate' do
        ingestible.default_authorities = ''
        ingestible.update!(prospective_volume_id: collection.id.to_s)
        ingestible.update_authorities_and_metadata_from_volume
        expect(ingestible.default_authorities).to eq(ingestible.collection_authorities)
      end

      it 'does not mirror when default_authorities was manually changed' do
        manual_default = [{ seqno: 1, authority_id: authority2.id, authority_name: authority2.name,
                            role: 'translator' }].to_json
        ingestible.default_authorities = manual_default
        ingestible.collection_authorities = ''
        ingestible.save!
        ingestible.update!(prospective_volume_id: collection.id.to_s)
        ingestible.update_authorities_and_metadata_from_volume
        expect(ingestible.default_authorities).to eq(manual_default)
        expect(ingestible.collection_authorities).not_to eq(manual_default)
      end

      context 'when the target collection has no edition details (e.g. a new periodical issue)' do
        let(:issue) { create(:collection, collection_type: 'periodical_issue', publisher_line: nil, pub_year: nil) }

        before do
          ingestible.update!(publisher: 'Tel Aviv: Am Oved', year_published: '1950')
        end

        it 'keeps the ingestible edition details when assigned as prospective volume' do
          ingestible.update!(prospective_volume_id: issue.id.to_s, no_volume: false)
          ingestible.update_authorities_and_metadata_from_volume(replace_publisher: true)
          expect(ingestible.publisher).to eq('Tel Aviv: Am Oved')
          expect(ingestible.year_published).to eq('1950')
        end

        it 'keeps the ingestible edition details when assigned as volume' do
          ingestible.update!(volume_id: issue.id, no_volume: false)
          ingestible.update_authorities_and_metadata_from_volume(replace_publisher: true)
          expect(ingestible.publisher).to eq('Tel Aviv: Am Oved')
          expect(ingestible.year_published).to eq('1950')
        end
      end

      context 'when the target collection has only some edition details' do
        let(:volume) { create(:collection, collection_type: 'volume', publisher_line: nil, pub_year: '1960') }

        it 'copies the present field and keeps the ingestible value for the blank one' do
          ingestible.update!(publisher: 'Tel Aviv: Am Oved', year_published: '1950',
                             prospective_volume_id: volume.id.to_s, no_volume: false)
          ingestible.update_authorities_and_metadata_from_volume(replace_publisher: true)
          expect(ingestible.publisher).to eq('Tel Aviv: Am Oved')
          expect(ingestible.year_published).to eq('1960')
        end
      end

      context 'when the target collection has edition details' do
        let(:volume) do
          create(:collection, collection_type: 'volume', publisher_line: 'Jerusalem: Bialik', pub_year: '1960')
        end

        it 'copies the collection edition details over the ingestible ones' do
          ingestible.update!(publisher: 'Tel Aviv: Am Oved', year_published: '1950',
                             prospective_volume_id: volume.id.to_s, no_volume: false)
          ingestible.update_authorities_and_metadata_from_volume(replace_publisher: true)
          ingestible.reload
          expect(ingestible.publisher).to eq('Jerusalem: Bialik')
          expect(ingestible.year_published).to eq('1960')
        end
      end
    end
  end

  describe '.locked?' do
    subject { ingestible.locked? }

    let(:ingestible) { create(:ingestible, locked_by_user: user, locked_at: locked_at) }

    context 'when record is not locked' do
      let(:locked_at) { nil }
      let(:user) { nil }

      it { is_expected.to be false }
    end

    context 'when record is locked less than 15 minutes ago' do
      let(:locked_at) { 890.seconds.ago }
      let(:user) { create(:user) }

      it { is_expected.to be true }
    end

    context 'when record is locked more than 15 minutes ago' do
      let(:locked_at) { 901.seconds.ago }
      let(:user) { create(:user) }

      it { is_expected.to be false }
    end
  end

  describe '.obtain_lock?' do
    subject(:result) { ingestible.obtain_lock?(user) }

    let(:user) { create(:user) }
    let(:ingestible) { create(:ingestible, locked_by_user: other_user, locked_at: locked_at) }

    shared_examples 'lock obtained' do
      it 'locks record and returns true' do
        expect(result).to be_truthy
        ingestible.reload
        expect(ingestible.locked_by_user).to eq user
        expect(ingestible.locked_at).to be_within(2.seconds).of(Time.zone.now)
      end
    end

    context 'when record is not locked' do
      let(:locked_at) { nil }
      let(:other_user) { nil }

      it_behaves_like 'lock obtained'
    end

    context 'when record is locked by same user' do
      let(:locked_at) { 5.minutes.ago }
      let(:other_user) { user }

      it_behaves_like 'lock obtained'
    end

    context 'when record is locked by same user less than 10 seconds ago' do
      let(:locked_at) { 5.seconds.ago }
      let(:other_user) { user }

      it 'returns true but does not updates lock timestamp' do
        expect(result).to be_truthy
        ingestible.reload
        expect(ingestible.locked_by_user).to eq user
        expect(ingestible.locked_at).to be_within(1.second).of(locked_at)
      end
    end

    context 'when record is locked by different user, but lock is expired' do
      let(:locked_at) { 20.minutes.ago }
      let(:other_user) { create(:user) }

      it_behaves_like 'lock obtained'
    end

    context 'when record is locked by different user and lock is not expired' do
      let(:locked_at) { 10.minutes.ago }
      let(:other_user) { create(:user) }

      it 'returns false and does not changes lock information' do
        expect(result).to be false
        ingestible.reload
        expect(ingestible.locked_by_user).to eq other_user
        expect(ingestible.locked_at).to be_within(1.second).of(locked_at)
      end
    end
  end

  describe 'project association' do
    let(:project) { create(:project, default_external_link: 'https://example.com', default_link_description: 'Test Link') }
    let(:ingestible) { create(:ingestible, project: project) }

    it 'belongs to a project' do
      expect(ingestible.project).to eq(project)
    end

    it 'can be created without a project' do
      ingestible_without_project = create(:ingestible, project: nil)
      expect(ingestible_without_project).to be_valid
      expect(ingestible_without_project.project).to be_nil
    end

    it 'has access to project external link information' do
      expect(ingestible.project.default_external_link).to eq('https://example.com')
      expect(ingestible.project.default_link_description).to eq('Test Link')
    end
  end

  describe 'duplicate volume prevention' do
    let(:authority1) { create(:authority) }
    let(:authority2) { create(:authority) }
    let(:collection_auths_json) do
      [{ seqno: 1, authority_id: authority1.id, authority_name: authority1.name, role: 'author' }].to_json
    end
    let(:different_collection_auths_json) do
      [{ seqno: 1, authority_id: authority2.id, authority_name: authority2.name, role: 'author' }].to_json
    end

    describe '#creating_new_volume?' do
      it 'returns false when no_volume is true' do
        ingestible = build(:ingestible, no_volume: true)
        expect(ingestible.creating_new_volume?).to be false
      end

      it 'returns false when using existing volume_id' do
        collection = create(:collection)
        ingestible = build(:ingestible, volume_id: collection.id)
        expect(ingestible.creating_new_volume?).to be false
      end

      it 'returns false when loading existing collection via prospective_volume_id' do
        collection = create(:collection)
        ingestible = build(:ingestible, prospective_volume_id: collection.id.to_s)
        expect(ingestible.creating_new_volume?).to be false
      end

      it 'returns true when creating from scratch with prospective_volume_title' do
        ingestible = build(:ingestible, no_volume: false, prospective_volume_title: 'New Volume')
        expect(ingestible.creating_new_volume?).to be true
      end

      it 'returns true when creating from Publication' do
        publication = create(:publication)
        ingestible = build(:ingestible, no_volume: false, prospective_volume_id: "P#{publication.id}")
        expect(ingestible.creating_new_volume?).to be true
      end
    end

    describe '#check_duplicate_volume' do
      context 'when creating volume from scratch' do
        it 'prevents duplicate volume with same title and authorities' do
          # Create an existing volume
          collection = create(:collection, collection_type: 'volume', title: 'Test Volume')
          collection.involved_authorities.create!(authority: authority1, role: :author)

          # Try to create ingestible with same volume info
          ingestible = build(:ingestible,
                             no_volume: false,
                             prospective_volume_title: 'Test Volume',
                             collection_authorities: collection_auths_json)
          expect(ingestible).not_to be_valid
          error_message = I18n.t('ingestible.errors.duplicate_volume_by_title')
          expect(ingestible.errors[:prospective_volume_title]).to include(error_message)
        end

        it 'allows volume with same title but different authorities' do
          # Create an existing volume
          collection = create(:collection, collection_type: 'volume', title: 'Test Volume')
          collection.involved_authorities.create!(authority: authority1, role: :author)

          # Try to create ingestible with same title but different authorities
          ingestible = build(:ingestible,
                             no_volume: false,
                             prospective_volume_title: 'Test Volume',
                             collection_authorities: different_collection_auths_json)
          expect(ingestible).to be_valid
        end

        it 'allows volume with different title but same authorities' do
          # Create an existing volume
          collection = create(:collection, collection_type: 'volume', title: 'Test Volume')
          collection.involved_authorities.create!(authority: authority1, role: :author)

          # Try to create ingestible with different title
          ingestible = build(:ingestible,
                             no_volume: false,
                             prospective_volume_title: 'Different Volume',
                             collection_authorities: collection_auths_json)
          expect(ingestible).to be_valid
        end

        it 'prevents duplicate when another draft ingestible proposes same volume' do
          # Create first ingestible proposing a volume
          create(:ingestible,
                 no_volume: false,
                 status: :draft,
                 prospective_volume_title: 'New Volume',
                 collection_authorities: collection_auths_json)

          # Try to create second ingestible with same volume info
          second_ingestible = build(:ingestible,
                                    no_volume: false,
                                    prospective_volume_title: 'New Volume',
                                    collection_authorities: collection_auths_json)
          expect(second_ingestible).not_to be_valid
          error_message = I18n.t('ingestible.errors.another_ingestible_proposing_volume')
          expect(second_ingestible.errors[:base]).to include(error_message)
        end

        it 'prevents duplicate when another awaiting_authorities ingestible proposes same volume' do
          # Create first ingestible proposing a volume
          create(:ingestible,
                 no_volume: false,
                 status: :awaiting_authorities,
                 prospective_volume_title: 'New Volume',
                 collection_authorities: collection_auths_json)

          # Try to create second ingestible with same volume info
          second_ingestible = build(:ingestible,
                                    no_volume: false,
                                    prospective_volume_title: 'New Volume',
                                    collection_authorities: collection_auths_json)
          expect(second_ingestible).not_to be_valid
          error_message = I18n.t('ingestible.errors.another_ingestible_proposing_volume')
          expect(second_ingestible.errors[:base]).to include(error_message)
        end

        it 'allows duplicate when other ingestible is already ingested' do
          # Create ingested ingestible
          create(:ingestible,
                 no_volume: false,
                 status: :ingested,
                 prospective_volume_title: 'New Volume',
                 collection_authorities: collection_auths_json)

          # Should allow second ingestible since first is already ingested
          second_ingestible = build(:ingestible,
                                    no_volume: false,
                                    prospective_volume_title: 'New Volume',
                                    collection_authorities: collection_auths_json)
          expect(second_ingestible).to be_valid
        end

        it 'allows same ingestible to be saved again' do
          ingestible = create(:ingestible,
                              no_volume: false,
                              prospective_volume_title: 'New Volume',
                              collection_authorities: collection_auths_json)
          ingestible.markdown = 'Updated content'
          expect(ingestible).to be_valid
        end
      end

      context 'when creating from Publication' do
        let(:publication) { create(:publication) }

        it 'prevents duplicate volume for same publication and authorities' do
          # Create an existing volume from publication
          collection = create(:collection, collection_type: 'volume', publication: publication)
          collection.involved_authorities.create!(authority: authority1, role: :author)

          # Try to create ingestible for same publication
          ingestible = build(:ingestible,
                             no_volume: false,
                             prospective_volume_id: "P#{publication.id}",
                             collection_authorities: collection_auths_json)
          expect(ingestible).not_to be_valid
          error_message = I18n.t('ingestible.errors.duplicate_volume_for_publication')
          expect(ingestible.errors[:prospective_volume_id]).to include(error_message)
        end

        it 'allows volume for same publication but different authorities' do
          # Create an existing volume from publication
          collection = create(:collection, collection_type: 'volume', publication: publication)
          collection.involved_authorities.create!(authority: authority1, role: :author)

          # Try to create ingestible with different authorities
          ingestible = build(:ingestible,
                             no_volume: false,
                             prospective_volume_id: "P#{publication.id}",
                             collection_authorities: different_collection_auths_json)
          expect(ingestible).to be_valid
        end

        it 'prevents duplicate when another ingestible proposes same publication volume' do
          # Create first ingestible proposing a volume from publication
          create(:ingestible,
                 no_volume: false,
                 status: :draft,
                 prospective_volume_id: "P#{publication.id}",
                 collection_authorities: collection_auths_json)

          # Try to create second ingestible for same publication
          second_ingestible = build(:ingestible,
                                    no_volume: false,
                                    prospective_volume_id: "P#{publication.id}",
                                    collection_authorities: collection_auths_json)
          expect(second_ingestible).not_to be_valid
          error_message = I18n.t('ingestible.errors.another_ingestible_proposing_volume')
          expect(second_ingestible.errors[:base]).to include(error_message)
        end
      end

      context 'when not creating a new volume' do
        it 'does not validate when using existing volume_id' do
          collection = create(:collection, collection_type: 'volume')
          ingestible = build(:ingestible, volume_id: collection.id)
          expect(ingestible).to be_valid
        end

        it 'does not validate when loading existing collection' do
          collection = create(:collection)
          ingestible = build(:ingestible, prospective_volume_id: collection.id.to_s)
          expect(ingestible).to be_valid
        end

        it 'does not validate when no_volume is true' do
          ingestible = build(:ingestible, no_volume: true)
          expect(ingestible).to be_valid
        end
      end
    end
  end

  describe '#calculate_copyright_status' do
    let(:ingestible) { create(:ingestible) }
    let(:public_domain_authority1) { create(:authority, intellectual_property: :public_domain) }
    let(:public_domain_authority2) { create(:authority, intellectual_property: :public_domain) }
    let(:copyrighted_authority) { create(:authority, intellectual_property: :copyrighted) }
    let(:orphan_authority) { create(:authority, intellectual_property: :orphan) }

    context 'when all involved authorities are public domain' do
      it 'returns public_domain for text with only public domain authorities' do
        text_authorities = [
          { seqno: 1, authority_id: public_domain_authority1.id, authority_name: public_domain_authority1.name,
            role: 'author' }
        ].to_json
        ingestible.default_authorities = ''

        result = ingestible.calculate_copyright_status(text_authorities)
        expect(result).to eq('public_domain')
      end

      it 'returns public_domain when text and default authorities are all public domain' do
        text_authorities = [
          { seqno: 1, authority_id: public_domain_authority1.id, authority_name: public_domain_authority1.name,
            role: 'author' }
        ].to_json
        ingestible.default_authorities = [
          { seqno: 1, authority_id: public_domain_authority2.id, authority_name: public_domain_authority2.name,
            role: 'translator' }
        ].to_json

        result = ingestible.calculate_copyright_status(text_authorities)
        expect(result).to eq('public_domain')
      end

      it 'returns public_domain when only defaults are set and all are public domain' do
        text_authorities = ''
        ingestible.default_authorities = [
          { seqno: 1, authority_id: public_domain_authority1.id, authority_name: public_domain_authority1.name,
            role: 'author' },
          { seqno: 2, authority_id: public_domain_authority2.id, authority_name: public_domain_authority2.name,
            role: 'translator' }
        ].to_json

        result = ingestible.calculate_copyright_status(text_authorities)
        expect(result).to eq('public_domain')
      end
    end

    context 'when at least one authority is not public domain' do
      it 'returns copyrighted when text has a copyrighted authority' do
        text_authorities = [
          { seqno: 1, authority_id: public_domain_authority1.id, authority_name: public_domain_authority1.name,
            role: 'author' },
          { seqno: 2, authority_id: copyrighted_authority.id, authority_name: copyrighted_authority.name,
            role: 'translator' }
        ].to_json
        ingestible.default_authorities = ''

        result = ingestible.calculate_copyright_status(text_authorities)
        expect(result).to eq('copyrighted')
      end

      it 'returns copyrighted when default authorities include copyrighted authority' do
        text_authorities = [
          { seqno: 1, authority_id: public_domain_authority1.id, authority_name: public_domain_authority1.name,
            role: 'author' }
        ].to_json
        ingestible.default_authorities = [
          { seqno: 1, authority_id: copyrighted_authority.id, authority_name: copyrighted_authority.name,
            role: 'translator' }
        ].to_json

        result = ingestible.calculate_copyright_status(text_authorities)
        expect(result).to eq('copyrighted')
      end

      it 'returns copyrighted when authority is orphan' do
        text_authorities = [
          { seqno: 1, authority_id: orphan_authority.id, authority_name: orphan_authority.name, role: 'author' }
        ].to_json
        ingestible.default_authorities = ''

        result = ingestible.calculate_copyright_status(text_authorities)
        expect(result).to eq('copyrighted')
      end
    end

    context 'with collection authorities' do
      it 'considers collection authorities when determining copyright status' do
        text_authorities = ''
        ingestible.default_authorities = ''
        ingestible.collection_authorities = [
          { seqno: 1, authority_id: copyrighted_authority.id, authority_name: copyrighted_authority.name,
            role: 'author' }
        ].to_json

        result = ingestible.calculate_copyright_status(text_authorities)
        expect(result).to eq('copyrighted')
      end

      it 'returns public_domain when collection authorities are all public domain' do
        text_authorities = ''
        ingestible.default_authorities = ''
        ingestible.collection_authorities = [
          { seqno: 1, authority_id: public_domain_authority1.id, authority_name: public_domain_authority1.name,
            role: 'author' }
        ].to_json

        result = ingestible.calculate_copyright_status(text_authorities)
        expect(result).to eq('public_domain')
      end
    end

    context 'with authority role merging' do
      it 'overrides default authority for same role with text authority' do
        # Text has public domain author, default has copyrighted translator
        text_authorities = [
          { seqno: 1, authority_id: public_domain_authority1.id, authority_name: public_domain_authority1.name,
            role: 'author' }
        ].to_json
        ingestible.default_authorities = [
          { seqno: 1, authority_id: public_domain_authority2.id, authority_name: public_domain_authority2.name,
            role: 'author' },
          { seqno: 2, authority_id: copyrighted_authority.id, authority_name: copyrighted_authority.name,
            role: 'translator' }
        ].to_json

        result = ingestible.calculate_copyright_status(text_authorities)
        # Should use public_domain_authority1 (not default author), plus copyrighted_authority (default translator)
        expect(result).to eq('copyrighted')
      end
    end

    context 'when handling edge cases' do
      it 'returns copyrighted when no authorities are specified' do
        text_authorities = ''
        ingestible.default_authorities = ''
        ingestible.collection_authorities = ''

        result = ingestible.calculate_copyright_status(text_authorities)
        expect(result).to eq('copyrighted')
      end

      it 'returns copyrighted when authorities have no IDs (new_person)' do
        text_authorities = [
          { seqno: 1, new_person: 'Unknown Author', role: 'author' }
        ].to_json
        ingestible.default_authorities = ''

        result = ingestible.calculate_copyright_status(text_authorities)
        expect(result).to eq('copyrighted')
      end

      it 'returns copyrighted when some authorities have IDs and some are copyrighted' do
        text_authorities = [
          { seqno: 1, authority_id: public_domain_authority1.id, authority_name: public_domain_authority1.name,
            role: 'author' },
          { seqno: 2, new_person: 'Unknown Translator', role: 'translator' }
        ].to_json
        ingestible.default_authorities = [
          { seqno: 1, authority_id: copyrighted_authority.id, authority_name: copyrighted_authority.name,
            role: 'editor' }
        ].to_json

        result = ingestible.calculate_copyright_status(text_authorities)
        expect(result).to eq('copyrighted')
      end
    end
  end

  describe 'auto-population of project_id from tasks_project_id' do
    let!(:project) { create(:project, tasks_project_id: 123) }

    context 'when tasks_project_id matches a project' do
      it 'auto-populates project_id on create' do
        ingestible = create(:ingestible, tasks_project_id: 123)
        expect(ingestible.project_id).to eq(project.id)
      end

      it 'auto-populates project_id on update' do
        ingestible = create(:ingestible)
        expect(ingestible.project_id).to be_nil

        ingestible.update!(tasks_project_id: 123)
        expect(ingestible.project_id).to eq(project.id)
      end
    end

    context 'when tasks_project_id does not match any project' do
      it 'does not set project_id' do
        ingestible = create(:ingestible, tasks_project_id: 999)
        expect(ingestible.project_id).to be_nil
      end
    end

    context 'when project_id is already set' do
      let(:other_project) { create(:project) }

      it 'does not override existing project_id' do
        ingestible = create(:ingestible, project_id: other_project.id)
        ingestible.update!(tasks_project_id: 123)
        expect(ingestible.project_id).to eq(other_project.id)
      end
    end

    context 'when tasks_project_id is not set' do
      it 'does not set project_id' do
        ingestible = create(:ingestible)
        expect(ingestible.project_id).to be_nil
      end
    end
  end

  describe '#clear_dangling_volume' do
    context 'when prospective_volume_id points at a Collection that no longer exists' do
      let(:ingestible) do
        collection = create(:collection)
        ing = create(:ingestible, no_volume: false, prospective_volume_id: collection.id.to_s)
        collection.destroy
        ing
      end

      it 'nulls the prospective_volume_id and reports it cleared something' do
        expect(ingestible.clear_dangling_volume).to be true
        expect(ingestible.prospective_volume_id).to be_nil
      end

      it 'leaves the ingestible invalid until a volume decision is made' do
        ingestible.clear_dangling_volume
        expect(ingestible).not_to be_valid
        expect(ingestible.errors[:volume_id]).to be_present
      end

      it 'makes the ingestible valid again once no_volume is checked' do
        ingestible.clear_dangling_volume
        ingestible.no_volume = true
        expect(ingestible).to be_valid
      end
    end

    context 'when the associated Collection still exists' do
      let(:collection) { create(:collection) }
      let(:ingestible) { create(:ingestible, no_volume: false, prospective_volume_id: collection.id.to_s) }

      it 'does not clear anything' do
        expect(ingestible.clear_dangling_volume).to be false
        expect(ingestible.prospective_volume_id).to eq(collection.id.to_s)
      end
    end

    context "when prospective_volume_id references a Publication ('P<id>')" do
      let(:ingestible) do
        create(:ingestible, no_volume: false, prospective_volume_id: 'P999999')
      end

      it 'leaves the Publication reference untouched' do
        expect(ingestible.clear_dangling_volume).to be false
        expect(ingestible.prospective_volume_id).to eq('P999999')
      end
    end
  end

  describe '#update_buffers' do
    let(:ingestible) do
      create(:ingestible,
             markdown: "&&& First\nfirst content\n&&& Second\nsecond content",
             works_buffer: [
               { title: 'First', content: 'old', secondary: true, sefaria_linker: true },
               { title: 'Second', content: 'old', secondary: false, sefaria_linker: false }
             ].to_json)
    end

    it 'preserves per-text flags (matched by title) when re-splitting the markdown' do
      ingestible.update_buffers
      ingestible.reload
      expect(ingestible.texts.map { |t| [t.title, t.content, t.secondary, t.sefaria_linker] }).to eq(
        [['First', 'first content', true, true], ['Second', 'second content', false, false]]
      )
    end

    it 'defaults flags to false for texts with new titles' do
      ingestible.update!(markdown: "&&& Brand New\ncontent")
      ingestible.update_buffers
      ingestible.reload
      expect(ingestible.texts.first).to have_attributes(title: 'Brand New', secondary: false, sefaria_linker: false)
    end
  end
end

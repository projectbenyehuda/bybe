# frozen_string_literal: true

require 'rails_helper'

RSpec.describe LexEntry, type: :model do
  describe '#profile_image' do
    let(:entry) { create(:lex_entry) }

    context 'when no profile_image_id is set' do
      it 'returns nil' do
        expect(entry.profile_image).to be_nil
      end
    end

    context 'when profile_image_id is set' do
      it 'returns the attachment with that ID' do
        # Attach a file to the entry
        entry.attachments.attach(
          io: StringIO.new('test image content'),
          filename: 'test.jpg',
          content_type: 'image/jpeg'
        )

        attachment = entry.attachments.first
        entry.update!(profile_image_id: attachment.id)

        expect(entry.profile_image).to eq(attachment)
      end
    end
  end

  describe '#entry_type' do
    context 'when backed by a lex_item' do
      it 'reports the item type without loading the polymorphic association' do
        expect(create(:lex_entry, :person).entry_type).to eq(:person)
        expect(create(:lex_entry, :publication).entry_type).to eq(:publication)
      end
    end

    context 'when the entry is still awaiting ingestion and has no lex_item' do
      it 'falls back to the legacy file type' do
        expect(create(:lex_file, :person, entry_status: :raw).lex_entry.entry_type).to eq(:person)
        expect(create(:lex_file, :publication, entry_status: :raw).lex_entry.entry_type).to eq(:publication)
      end
    end

    context 'when the entry has neither a lex_item nor a lex_file' do
      it { expect(build(:lex_entry, lex_item: nil).entry_type).to be_nil }
    end
  end

  describe '.person_type' do
    # The scope is the SQL counterpart of #entry_type == :person, and the two are written in
    # different languages against the same rule -- so assert they agree across every shape rather
    # than restating the rule a second time.
    it 'selects exactly the entries #entry_type calls a person' do
      create(:lex_entry, :person)
      create(:lex_entry, :publication)
      create(:lex_file, :person, entry_status: :raw)
      create(:lex_file, :publication, entry_status: :raw)
      # a lex_item outranks the legacy file, so this one is a publication despite its person file
      create(:lex_file, :person).lex_entry.update!(lex_item: create(:lex_publication))

      expect(described_class.person_type)
        .to match_array(described_class.all.select { |entry| entry.entry_type == :person })
    end
  end

  describe '.publicly_listed' do
    # Unmigrated entries are reachable too -- /lex/entries/:id redirects them to their legacy PHP
    # file -- so they belong in the public listing (and in the menu count derived from it) exactly
    # like published ones. Only editor-facing entries are left out.
    let!(:published) { create(:lex_entry, status: :published) }
    let!(:unmigrated) { create(:lex_file, :person, entry_status: :raw).lex_entry }
    let!(:verifying) { create(:lex_entry, status: :verifying) }

    it 'includes published entries and entries whose migration has not completed' do
      expect(described_class.publicly_listed).to contain_exactly(published, unmigrated, verifying)
    end

    it 'excludes draft, deprecated and secondary entries' do
      create(:lex_entry, status: :draft)
      create(:lex_entry, status: :deprecated)
      create(:lex_entry, status: :published, main: false)

      expect(described_class.publicly_listed).to contain_exactly(published, unmigrated, verifying)
    end
  end

  describe '.cached_public_count' do
    it 'counts unmigrated entries alongside published ones' do
      create(:lex_entry, status: :published)
      create(:lex_file, :person, entry_status: :raw)
      create(:lex_entry, status: :draft)

      expect(described_class.cached_public_count).to eq 2
    end
  end

  describe '#surname_first_title' do
    subject(:surname_first_title) { entry.surname_first_title }

    let(:entry) { build(:lex_entry, :person, title: title) }

    context 'with a given-name-first person title' do
      let(:title) { 'תלמה אדמון' }

      it { is_expected.to eq('אדמון, תלמה') }
    end

    context 'with a trailing life-years parenthetical' do
      let(:title) { 'אהוד בן־עזר (1936)' }

      it 'drops the life years, which are not part of the name' do
        expect(surname_first_title).to eq('בן־עזר, אהוד')
      end
    end

    context 'with a multi-part given name' do
      let(:title) { 'סיגל נאור פרלמן' }

      it 'treats only the last token as the surname' do
        expect(surname_first_title).to eq('פרלמן, סיגל נאור')
      end
    end

    context 'with a latin-script title' do
      let(:title) { 'Dana Olmert' }

      it { is_expected.to eq('Olmert, Dana') }
    end

    context 'with a single-word title' do
      let(:title) { 'רש״י (1040–1105)' }

      it 'has nothing to invert and only drops the life years' do
        expect(surname_first_title).to eq('רש״י')
      end
    end

    context 'with a non-person entry' do
      let(:entry) { build(:lex_entry, :publication, title: 'כתובים') }

      it 'returns the title unchanged' do
        expect(surname_first_title).to eq('כתובים')
      end
    end
  end

  describe 'works verification' do
    let(:person) { create(:lex_person) }
    let(:entry) { create(:lex_entry, lex_item: person) }

    describe '#build_checklist' do
      context 'when person has works' do
        let!(:work1) { create(:lex_person_work, person: person, title: 'Work 1') }
        let!(:work2) { create(:lex_person_work, person: person, title: 'Work 2') }

        it 'creates works as a collection with individual items' do
          entry.start_verification!('test@example.com')
          checklist = entry.verification_progress['checklist']

          expect(checklist['works']).to be_present
          expect(checklist['works']['verified']).to be false
          expect(checklist['works']['items']).to be_a(Hash)
          expect(checklist['works']['items'].size).to eq(2)
          expect(checklist['works']['items'][work1.id.to_s]).to eq({ 'verified' => false, 'notes' => '' })
          expect(checklist['works']['items'][work2.id.to_s]).to eq({ 'verified' => false, 'notes' => '' })
        end
      end

      context 'when person has no works' do
        it 'creates works collection with empty items' do
          entry.start_verification!('test@example.com')
          checklist = entry.verification_progress['checklist']

          expect(checklist['works']).to be_present
          expect(checklist['works']['items']).to eq({})
        end
      end
    end

    describe '#add_work_to_checklist!' do
      before do
        entry.start_verification!('test@example.com')
      end

      it 'adds the work ID to checklist items' do
        work = create(:lex_person_work, person: person, title: 'New Work')
        entry.add_work_to_checklist!(work.id)

        items = entry.reload.verification_progress.dig('checklist', 'works', 'items')
        expect(items[work.id.to_s]).to eq({ 'verified' => false, 'notes' => '' })
      end

      it 'is idempotent when work already exists in checklist' do
        work = create(:lex_person_work, person: person, title: 'Existing Work')
        entry.add_work_to_checklist!(work.id)
        entry.update_checklist_item("works.items.#{work.id}", true)
        entry.add_work_to_checklist!(work.id)

        items = entry.reload.verification_progress.dig('checklist', 'works', 'items')
        expect(items[work.id.to_s]['verified']).to be true
      end

      it 'does nothing when verification_progress is blank' do
        entry.update_column(:verification_progress, nil)
        work = create(:lex_person_work, person: person, title: 'New Work')
        expect { entry.add_work_to_checklist!(work.id) }.not_to raise_error
      end

      context 'when called on a stale instance after a concurrent update_checklist_item' do
        it 'does not overwrite the committed change (with_lock prevents lost update)' do
          stale_entry = described_class.find(entry.id)

          entry.update_checklist_item('date_of_manual_update', true)

          expect(stale_entry.verification_progress.dig('checklist', 'date_of_manual_update', 'verified')).to be false

          work = create(:lex_person_work, person: person, title: 'New Work')
          stale_entry.add_work_to_checklist!(work.id)

          expect(entry.reload.verification_progress.dig('checklist', 'date_of_manual_update', 'verified')).to be true
        end
      end
    end

    describe '#remove_work_from_checklist!' do
      let!(:work1) { create(:lex_person_work, person: person, title: 'Work 1') }
      let!(:work2) { create(:lex_person_work, person: person, title: 'Work 2') }

      before do
        person.reload
        entry.start_verification!('test@example.com')
      end

      it 'removes the work ID from checklist items' do
        work1.destroy!
        entry.remove_work_from_checklist!(work1.id)

        items = entry.reload.verification_progress.dig('checklist', 'works', 'items')
        expect(items[work1.id.to_s]).to be_nil
        expect(items[work2.id.to_s]).to be_present
      end

      it 'does nothing when the work ID is not in the checklist' do
        expect { entry.remove_work_from_checklist!(999_999) }.not_to raise_error
      end

      it 'auto-verifies collection when all remaining works are verified' do
        entry.update_checklist_item("works.items.#{work1.id}", true)
        entry.update_checklist_item("works.items.#{work2.id}", true)

        work1.destroy!
        entry.remove_work_from_checklist!(work1.id)

        expect(entry.reload.verification_progress.dig('checklist', 'works', 'verified')).to be true
      end
    end

    describe '#remove_link_from_checklist!' do
      let!(:link1) { create(:lex_link, item: person) }
      let!(:link2) { create(:lex_link, item: person) }

      before do
        person.reload
        entry.start_verification!('test@example.com')
      end

      it 'removes the link ID from checklist items' do
        link1.destroy!
        entry.remove_link_from_checklist!(link1.id)

        items = entry.reload.verification_progress.dig('checklist', 'links', 'items')
        expect(items[link1.id.to_s]).to be_nil
        expect(items[link2.id.to_s]).to be_present
      end

      it 'does nothing when the link ID is not in the checklist' do
        expect { entry.remove_link_from_checklist!(999_999) }.not_to raise_error
      end

      it 'auto-verifies the section when all remaining links are verified' do
        entry.update_checklist_item("links.items.#{link2.id}", true)

        link1.destroy!
        entry.remove_link_from_checklist!(link1.id)

        expect(entry.reload.verification_progress.dig('checklist', 'links', 'verified')).to be true
      end

      it 'keeps the links section verified when the last verified link goes' do
        entry.update_checklist_item("links.items.#{link1.id}", true)
        entry.update_checklist_item("links.items.#{link2.id}", true)

        [link1, link2].each do |link|
          link.destroy!
          entry.remove_link_from_checklist!(link.id)
        end

        progress = entry.reload.verification_progress
        expect(progress.dig('checklist', 'links', 'items')).to be_empty
        expect(progress.dig('checklist', 'links', 'verified')).to be true
      end
    end

    describe '#remove_citation_from_checklist!' do
      let!(:citation1) { create(:lex_citation, person: person) }
      let!(:citation2) { create(:lex_citation, person: person) }

      before do
        person.reload
        entry.start_verification!('test@example.com')
      end

      it 'removes the citation ID from checklist items' do
        citation1.destroy!
        entry.remove_citation_from_checklist!(citation1.id)

        items = entry.reload.verification_progress.dig('checklist', 'citations', 'items')
        expect(items[citation1.id.to_s]).to be_nil
        expect(items[citation2.id.to_s]).to be_present
      end

      it 'does nothing when the citation ID is not in the checklist' do
        expect { entry.remove_citation_from_checklist!(999_999) }.not_to raise_error
      end

      it 'auto-verifies the section when all remaining citations are verified' do
        entry.update_checklist_item("citations.items.#{citation2.id}", true)

        citation1.destroy!
        entry.remove_citation_from_checklist!(citation1.id)

        expect(entry.reload.verification_progress.dig('checklist', 'citations', 'verified')).to be true
      end

      it 'keeps the citations section verified when the last verified citation goes' do
        entry.update_checklist_item("citations.items.#{citation1.id}", true)
        entry.update_checklist_item("citations.items.#{citation2.id}", true)

        [citation1, citation2].each do |citation|
          citation.destroy!
          entry.remove_citation_from_checklist!(citation.id)
        end

        progress = entry.reload.verification_progress
        expect(progress.dig('checklist', 'citations', 'items')).to be_empty
        expect(progress.dig('checklist', 'citations', 'verified')).to be true
      end
    end

    describe '#verification_percentage' do
      let!(:work1) { create(:lex_person_work, person: person, title: 'Work 1') }
      let!(:work2) { create(:lex_person_work, person: person, title: 'Work 2') }

      before do
        person.reload # Reload to get the newly created works
        entry.start_verification!('test@example.com')
      end

      it 'includes individual works in percentage calculation' do
        # Reload to ensure we have the latest checklist
        entry.reload

        # Initially, nothing is verified, but should have items to verify
        initial_percentage = entry.verification_percentage
        expect(initial_percentage).to eq(0) # 0% because nothing is verified yet

        # Verify one work
        entry.update_checklist_item("works.items.#{work1.id}", true, '')
        percentage_after_one = entry.verification_percentage

        # Verify second work
        entry.update_checklist_item("works.items.#{work2.id}", true, '')
        percentage_after_two = entry.verification_percentage

        # Percentage should increase as works are verified
        expect(percentage_after_two).to be > percentage_after_one
        expect(percentage_after_one).to be > initial_percentage
      end

      it 'counts works items separately from collection' do
        checklist = entry.verification_progress['checklist']
        total_items = 0

        # Count non-collection items
        %w(title life_years bio description toc az_navbar attachments).each do |key|
          total_items += 1 if checklist[key]
        end

        # Count collection items
        %w(citations links works).each do |collection|
          next unless checklist[collection]&.dig('items')

          total_items += checklist[collection]['items'].size
        end

        # Should have 2 works items
        expect(checklist.dig('works', 'items').size).to eq(2)
      end
    end

    describe 'auto-verify collections' do
      let!(:work1) { create(:lex_person_work, person: person, title: 'Work 1') }
      let!(:work2) { create(:lex_person_work, person: person, title: 'Work 2') }

      before do
        entry.start_verification!('test@example.com')
      end

      it 'auto-verifies works collection when all individual works are verified' do
        expect(entry.verification_progress.dig('checklist', 'works', 'verified')).to be false

        entry.update_checklist_item("works.items.#{work1.id}", true, '')
        expect(entry.verification_progress.dig('checklist', 'works', 'verified')).to be false

        entry.update_checklist_item("works.items.#{work2.id}", true, '')
        expect(entry.verification_progress.dig('checklist', 'works', 'verified')).to be true
      end

      it 'removes auto-verification when a work is unchecked' do
        # Verify all works
        entry.update_checklist_item("works.items.#{work1.id}", true, '')
        entry.update_checklist_item("works.items.#{work2.id}", true, '')
        expect(entry.verification_progress.dig('checklist', 'works', 'verified')).to be true

        # Unverify one work
        entry.update_checklist_item("works.items.#{work1.id}", false, '')
        expect(entry.verification_progress.dig('checklist', 'works', 'verified')).to be false
      end
    end

    describe '#mark_all_works_verified!' do
      let!(:work1) { create(:lex_person_work, person: person, title: 'Work 1') }
      let!(:work2) { create(:lex_person_work, person: person, title: 'Work 2') }
      let!(:work3) { create(:lex_person_work, person: person, title: 'Work 3') }

      before do
        person.reload
        entry.start_verification!('test@example.com')
      end

      it 'marks all individual works as verified' do
        entry.mark_all_works_verified!('Verified all works')

        checklist = entry.verification_progress['checklist']
        expect(checklist.dig('works', 'items', work1.id.to_s, 'verified')).to be true
        expect(checklist.dig('works', 'items', work2.id.to_s, 'verified')).to be true
        expect(checklist.dig('works', 'items', work3.id.to_s, 'verified')).to be true
      end

      it 'marks the works section itself as verified' do
        entry.mark_all_works_verified!('Verified all works')

        checklist = entry.verification_progress['checklist']
        expect(checklist.dig('works', 'verified')).to be true
      end

      it 'sets notes on all individual works' do
        entry.mark_all_works_verified!('All verified')

        checklist = entry.verification_progress['checklist']
        expect(checklist.dig('works', 'items', work1.id.to_s, 'notes')).to eq('All verified')
        expect(checklist.dig('works', 'items', work2.id.to_s, 'notes')).to eq('All verified')
        expect(checklist.dig('works', 'items', work3.id.to_s, 'notes')).to eq('All verified')
      end

      it 'sets notes on the works section' do
        entry.mark_all_works_verified!('Section verified')

        checklist = entry.verification_progress['checklist']
        expect(checklist.dig('works', 'notes')).to eq('Section verified')
      end

      it 'handles entries with no works gracefully' do
        person_no_works = create(:lex_person)
        entry_no_works = create(:lex_entry, lex_item: person_no_works)
        entry_no_works.start_verification!('test@example.com')

        expect { entry_no_works.mark_all_works_verified! }.not_to raise_error

        checklist = entry_no_works.verification_progress['checklist']
        expect(checklist.dig('works', 'verified')).to be true
        expect(checklist.dig('works', 'items')).to eq({})
      end
    end
  end

  describe 'citation subject headings verification' do
    let(:person) { create(:lex_person) }
    let(:entry) { create(:lex_entry, lex_item: person) }

    describe '#build_checklist' do
      it 'includes citation_subjects in the checklist for LexPerson entries' do
        entry.start_verification!('test@example.com')

        expect(entry.verification_progress.dig('checklist', 'citation_subjects'))
          .to eq({ 'verified' => false, 'notes' => '' })
      end

      it 'omits citation_subjects for LexPublication entries' do
        pub_entry = create(:lex_entry, :publication)
        pub_entry.start_verification!('test@example.com')

        expect(pub_entry.verification_progress['checklist']).not_to have_key('citation_subjects')
      end
    end

    describe '#verification_percentage' do
      before { entry.start_verification!('test@example.com') }

      it 'counts the citation_subjects section towards the total' do
        expect { entry.update_checklist_item('citation_subjects', true, '') }
          .to change(entry, :verification_percentage).by_at_least(1)
      end
    end

    describe '#citation_subjects_verifiable?' do
      before { entry.start_verification!('test@example.com') }

      context 'with an unresolved heading' do
        before { create(:lex_citation, person: person, subject: 'על "אור פרא"') }

        it 'is false until the auto-match dialog has been opened' do
          expect(entry).not_to be_citation_subjects_verifiable
          entry.mark_citation_subjects_auto_match_opened!
          expect(entry).to be_citation_subjects_verifiable
        end

        it 'keeps the flag when the section is later marked verified' do
          entry.mark_citation_subjects_auto_match_opened!
          entry.update_checklist_item('citation_subjects', true, '')

          expect(entry.reload).to be_citation_subjects_verifiable
        end
      end

      it 'is true when no heading is left to resolve' do
        expect(entry).to be_citation_subjects_verifiable
      end
    end
  end

  describe 'external_identifiers verification' do
    let(:person) { create(:lex_person) }
    let(:entry) { create(:lex_entry, lex_item: person) }

    describe '#build_checklist' do
      it 'includes external_identifiers in the checklist for LexPerson entries' do
        entry.start_verification!('test@example.com')
        checklist = entry.verification_progress['checklist']

        expect(checklist['external_identifiers']).to eq({ 'verified' => false, 'notes' => '' })
      end

      context 'when entry is a LexPublication' do
        let(:publication) { create(:lex_publication) }
        let(:pub_entry) { create(:lex_entry, lex_item: publication) }

        it 'includes external_identifiers in the checklist for LexPublication entries' do
          pub_entry.start_verification!('test@example.com')
          checklist = pub_entry.verification_progress['checklist']

          expect(checklist['external_identifiers']).to eq({ 'verified' => false, 'notes' => '' })
        end
      end
    end

    describe '#verification_percentage' do
      it 'counts external_identifiers in the percentage calculation' do
        entry.start_verification!('test@example.com')
        percentage_before = entry.verification_percentage

        entry.update_checklist_item('external_identifiers', true, '')
        percentage_after = entry.verification_percentage

        expect(percentage_after).to be > percentage_before
      end
    end

    describe '#update_checklist_item for external_identifiers' do
      before { entry.start_verification!('test@example.com') }

      it 'marks external_identifiers as verified' do
        entry.update_checklist_item('external_identifiers', true, 'Looks good')
        expect(entry.verification_progress.dig('checklist', 'external_identifiers', 'verified')).to be true
        expect(entry.verification_progress.dig('checklist', 'external_identifiers', 'notes')).to eq('Looks good')
      end
    end
  end

  describe '.needs_verification scope' do
    it 'includes draft, verifying, error, and escalated entries' do
      draft_entry     = create(:lex_entry, status: :draft)
      verifying_entry = create(:lex_entry, status: :verifying, verification_progress: { 'checklist' => {} })
      error_entry     = create(:lex_entry, status: :error)
      escalated_entry = create(:lex_entry, status: :escalated, verification_progress: { 'checklist' => {} })
      published_entry = create(:lex_entry, status: :published)
      verified_entry  = create(:lex_entry, status: :verified, verification_progress: { 'checklist' => {} })

      result = described_class.needs_verification
      expect(result).to include(draft_entry, verifying_entry, error_entry, escalated_entry)
      expect(result).not_to include(published_entry, verified_entry)
    end
  end

  describe '#needs_verification?' do
    it 'is true for the same statuses matched by the needs_verification scope' do
      LexEntry::VERIFICATION_STATUSES.each do |status|
        expect(create(:lex_entry, status: status).needs_verification?).to be(true)
      end
    end

    it 'is false once the entry has left the verification workflow' do
      %i(published deprecated verified).each do |status|
        expect(create(:lex_entry, status: status).needs_verification?).to be(false)
      end
    end
  end

  describe '#redo_migration_eligible?' do
    it 'is true for draft, verifying, and escalated entries that have a lex_file' do
      %i(draft verifying escalated).each do |status|
        file = create(:lex_file, :person, entry_status: status)
        expect(file.lex_entry.redo_migration_eligible?).to be(true)
      end
    end

    it 'is false for entries in other statuses even with a lex_file' do
      %i(raw migrating error verified published).each do |status|
        file = create(:lex_file, :person, entry_status: status)
        expect(file.lex_entry.redo_migration_eligible?).to be(false)
      end
    end

    it 'is false when the entry has no lex_file' do
      entry = create(:lex_entry, status: :verifying, verification_progress: { 'checklist' => {} })
      expect(entry.redo_migration_eligible?).to be(false)
    end
  end

  describe '#redo_migration_allowed?' do
    it 'is true for the routinely eligible statuses, plus published' do
      %i(draft verifying escalated published).each do |status|
        file = create(:lex_file, :person, entry_status: status)
        expect(file.lex_entry.redo_migration_allowed?).to be(true)
      end
    end

    it 'is false for entries in other statuses even with a lex_file' do
      %i(raw migrating error verified).each do |status|
        file = create(:lex_file, :person, entry_status: status)
        expect(file.lex_entry.redo_migration_allowed?).to be(false)
      end
    end

    it 'is false for a published entry with no lex_file' do
      expect(create(:lex_entry, status: :published).redo_migration_allowed?).to be(false)
    end
  end

  describe '#last_content_update' do
    let(:person) { create(:lex_person) }
    let(:entry) { create(:lex_entry, lex_item: person) }

    let(:base_time)   { 3.days.ago.change(usec: 0) }
    let(:newest_time) { 1.day.ago.change(usec: 0) }

    before { entry.update_columns(updated_at: base_time) }

    it 'returns the entry updated_at when nothing else is newer' do
      person.update_columns(updated_at: base_time)
      expect(entry.last_content_update).to eq(base_time)
    end

    it 'returns the lex_item updated_at when it is newest' do
      person.update_columns(updated_at: newest_time)
      expect(entry.last_content_update).to eq(newest_time)
    end

    it 'returns a citation updated_at when it is newest' do
      person.update_columns(updated_at: base_time)
      citation = create(:lex_citation, person: person)
      citation.update_columns(updated_at: newest_time)
      expect(entry.last_content_update).to eq(newest_time)
    end

    it 'returns a work updated_at when it is newest' do
      person.update_columns(updated_at: base_time)
      work = create(:lex_person_work, person: person)
      work.update_columns(updated_at: newest_time)
      expect(entry.last_content_update).to eq(newest_time)
    end

    it 'returns a lex_link updated_at when it is newest' do
      person.update_columns(updated_at: base_time)
      lex_link = create(:lex_link, item: person)
      lex_link.update_columns(updated_at: newest_time)
      expect(entry.last_content_update).to eq(newest_time)
    end

    context 'when syncing updated_at to the computed max' do
      it 'syncs updated_at when constituent is more than 24h newer' do
        person.update_columns(updated_at: newest_time) # 2 days after entry's base_time
        entry.last_content_update
        expect(entry.reload.updated_at).to eq(newest_time)
      end

      it 'does not sync updated_at when constituent is within 24h' do
        within_24h = (base_time + 20.hours).change(usec: 0)
        person.update_columns(updated_at: within_24h)
        entry.last_content_update
        expect(entry.reload.updated_at).to eq(base_time)
      end

      it 'does not sync when entry is already the newest' do
        person.update_columns(updated_at: base_time)
        entry.last_content_update
        expect(entry.reload.updated_at).to eq(base_time)
      end
    end

    context 'when entry has no lex_item' do
      let(:bare_entry) { create(:lex_entry, status: :raw) }

      before { bare_entry.update_columns(updated_at: base_time) }

      it 'returns the entry updated_at' do
        expect(bare_entry.last_content_update).to eq(base_time)
      end
    end

    context 'with a LexPublication entry' do
      let(:publication) { create(:lex_publication) }
      let(:pub_entry) { create(:lex_entry, lex_item: publication) }

      before do
        pub_entry.update_columns(updated_at: base_time)
        publication.update_columns(updated_at: base_time)
      end

      it 'returns publication updated_at when it is newest' do
        publication.update_columns(updated_at: newest_time)
        expect(pub_entry.last_content_update).to eq(newest_time)
      end
    end
  end

  describe '#normalized_title' do
    it 'is derived from the title on create' do
      entry = create(:lex_entry, title: 'בן־ציון כ״ץ (1875–1958)')

      expect(entry.reload.normalized_title).to eq 'בן ציון כץ (1875 1958)'
    end

    it 'is re-derived when the title changes' do
      entry = create(:lex_entry, title: 'אמונה אלון')
      entry.update!(title: 'אמונה אֵלון')

      expect(entry.reload.normalized_title).to eq 'אמונה אלון'
    end

    it 'is left alone when some other attribute changes' do
      entry = create(:lex_entry, title: 'יואב כ״ץ')
      expect { entry.update!(other_designation: 'alias') }
        .not_to(change { entry.reload.normalized_title })
    end
  end

  describe '#other_designation' do
    it 'can be read and written' do
      entry = create(:lex_entry, other_designation: 'alias1; alias2')
      expect(entry.reload.other_designation).to eq('alias1; alias2')
    end
  end

  describe '#mark_verified! other_designation copy' do
    let(:person) { create(:lex_person) }
    let(:entry) { create(:lex_entry, lex_item: person) }

    before do
      # Stub verification_complete? so we can test mark_verified! behaviour
      # without going through the full checklist flow.
      allow(entry).to receive(:verification_complete?).and_return(true)
      entry.update!(verification_progress: { 'checklist' => {}, 'overall_notes' => '',
                                             'ready_for_publish' => false })
    end

    context 'when the LexPerson is linked to an Authority with other_designation' do
      let(:authority) { create(:authority, other_designation: 'שם א; שם ב') }

      before { person.update!(authority: authority) }

      it 'copies the Authority\'s names onto the entry' do
        entry.mark_verified!
        expect(entry.reload.other_designation).to eq("#{authority.name}; שם א; שם ב")
      end

      it 'sets status to published' do
        entry.mark_verified!
        expect(entry.reload).to be_status_published
      end
    end

    context 'when the LexPerson has no linked Authority' do
      it 'leaves other_designation unchanged' do
        entry.mark_verified!
        expect(entry.reload.other_designation).to be_nil
      end
    end

    context 'when the linked Authority has blank other_designation' do
      let(:authority) { create(:authority, other_designation: '') }

      before { person.update!(authority: authority) }

      it 'keeps the existing other_designation, adding only the Authority\'s name' do
        entry.update!(other_designation: 'existing value')
        entry.mark_verified!
        expect(entry.reload.other_designation).to eq("existing value; #{authority.name}")
      end
    end

    context 'when the entry belongs to a LexPublication (not LexPerson)' do
      let(:publication) { create(:lex_publication) }
      let(:pub_entry) { create(:lex_entry, lex_item: publication, other_designation: nil) }

      before do
        allow(pub_entry).to receive(:verification_complete?).and_return(true)
        pub_entry.update!(verification_progress: { 'checklist' => {}, 'overall_notes' => '',
                                                   'ready_for_publish' => false })
      end

      it 'does not raise and leaves other_designation nil' do
        expect { pub_entry.mark_verified! }.not_to raise_error
        expect(pub_entry.reload.other_designation).to be_nil
      end
    end
  end

  describe '#import_authority_designations!' do
    let(:entry) { create(:lex_entry, :person, title: 'איל אדר', other_designation: other_designation) }
    let(:other_designation) { nil }
    let(:authority) { create(:authority, name: 'אייל אדר', other_designation: 'א. אדר; איל אדר') }

    it "adds the Authority's name and other designations, skipping the entry's own title" do
      entry.import_authority_designations!(authority)
      expect(entry.reload.other_designation).to eq('אייל אדר; א. אדר')
    end

    context 'when the entry already has other designations' do
      let(:other_designation) { 'אדר, איל; א. אדר' }

      it 'keeps them, appending only the names it lacks' do
        entry.import_authority_designations!(authority)
        expect(entry.reload.other_designation).to eq('אדר, איל; א. אדר; אייל אדר')
      end
    end

    it 'updates the normalized form the list filter searches' do
      entry.import_authority_designations!(create(:authority, name: 'בן־ציון אדר', other_designation: ''))
      expect(entry.reload.normalized_other_designation).to eq('בן ציון אדר')
    end

    it 'does nothing for a nil authority' do
      expect { entry.import_authority_designations!(nil) }.not_to(change { entry.reload.updated_at })
    end

    context 'when the merged names would overflow the column' do
      let(:other_designation) { Array.new(30) { |i| "כינוי קיים מספר #{i}" }.join('; ') }
      let(:authority) do
        create(:authority, name: 'אייל אדר', other_designation: Array.new(30) { |i| "שם חלופי ארוך #{i}" }.join('; '))
      end

      it 'drops the names that do not fit rather than failing to save' do
        entry.import_authority_designations!(authority)
        merged = entry.reload.other_designation
        expect(merged.length).to be <= 1024
        expect(merged).to start_with("#{other_designation}; אייל אדר; שם חלופי ארוך 0")
        expect(merged).not_to include('שם חלופי ארוך 29')
      end
    end
  end

  describe 'linking the LexPerson to an Authority' do
    let(:entry) { create(:lex_entry, :person, title: 'איל אדר') }
    let(:authority) { create(:authority, name: 'אייל אדר', other_designation: '') }

    it "imports the Authority's names into the entry" do
      entry.lex_item.update!(authority: authority)
      expect(entry.reload.other_designation).to eq('אייל אדר')
    end

    it 'leaves the entry alone when the person is saved without changing the authority' do
      entry.lex_item.update!(authority: authority)
      entry.update!(other_designation: 'edited by hand')
      entry.lex_item.reload.update!(bio: 'new bio')
      expect(entry.reload.other_designation).to eq('edited by hand')
    end
  end
end

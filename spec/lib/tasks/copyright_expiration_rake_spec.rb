# frozen_string_literal: true

require 'rails_helper'
require 'rake'

RSpec.describe 'copyright_expiration rake task' do
  before(:all) do
    Rake.application.rake_require 'tasks/copyright_expiration'
    Rake::Task.define_task(:environment)
  end

  let(:task) { Rake::Task['copyright_expiration'] }
  let(:current_year) { Time.zone.today.year }
  let(:target_year) { current_year - 71 }
  let(:output) { StringIO.new }

  before do
    task.reenable # Allow the task to be run multiple times
    # Bypass Chewy's :atomic strategy to avoid Elasticsearch writes in tests.
    # The rake task explicitly uses Chewy.strategy(:atomic) { ... }, which overrides
    # the global :bypass set in rails_helper. We intercept block-form calls and just
    # yield the block so ActiveRecord updates still happen without hitting ES.
    allow(Chewy).to receive(:strategy).and_wrap_original do |original, name = nil, &block|
      block ? block.call : original.call(name)
    end
  end

  describe 'dry-run mode (default)' do
    let!(:person_died_target_year) do
      create(:person, deathdate: "#{target_year}-05-15", birthdate: '1880-01-01')
    end
    let!(:authority_copyrighted) do
      create(:authority, person: person_died_target_year, intellectual_property: :copyrighted)
    end
    let!(:manifestation) do
      create(:manifestation, author: authority_copyrighted, intellectual_property: :copyrighted)
    end

    it 'does not update any records' do
      expect { task.invoke(nil, output) }.not_to(change { authority_copyrighted.reload.intellectual_property })
    end

    it 'reports statistics' do
      task.invoke(nil, output)
      output_string = output.string
      expect(output_string).to match(/Authorities:/)
      expect(output_string).to match(/Manifestations:/)
    end

    it 'indicates dry-run mode' do
      task.invoke(nil, output)
      expect(output.string).to match(/Running in DRY-RUN mode/)
    end
  end

  describe 'execute mode' do
    let!(:person_died_target_year) do
      create(:person, deathdate: "#{target_year}-05-15", birthdate: '1880-01-01')
    end
    let!(:authority_copyrighted) do
      create(:authority, person: person_died_target_year, intellectual_property: :copyrighted)
    end
    let!(:expression_copyrighted) do
      create(:expression, intellectual_property: :copyrighted)
    end
    let!(:manifestation) do
      create(:manifestation, expression: expression_copyrighted)
    end

    before do
      # Link the authority to the expression through involved_authority
      expression_copyrighted.work.involved_authorities.create!(
        role: :author,
        authority: authority_copyrighted
      )
    end

    it 'updates authority to public_domain' do
      expect { task.invoke('execute', output) }.to change { authority_copyrighted.reload.intellectual_property }
        .from('copyrighted').to('public_domain')
    end

    it 'updates expression to public_domain when all authorities are public_domain' do
      expect { task.invoke('execute', output) }.to change { expression_copyrighted.reload.intellectual_property }
        .from('copyrighted').to('public_domain')
    end

    it 'indicates execute mode' do
      task.invoke('execute', output)
      expect(output.string).to match(/Running in EXECUTE mode/)
    end

    it 'reports updated statistics' do
      task.invoke('execute', output)
      expect(output.string).to match(/Updated: 1/)
    end
  end

  describe 'multiple authorities scenario' do
    let!(:person1_died_target_year) do
      create(:person, deathdate: "#{target_year}-05-15", birthdate: '1880-01-01')
    end
    let!(:authority1) do
      create(:authority, person: person1_died_target_year, intellectual_property: :copyrighted)
    end

    let!(:person2_died_earlier) do
      create(:person, deathdate: "#{target_year - 10}-03-20", birthdate: '1870-01-01')
    end
    let!(:authority2) do
      create(:authority, person: person2_died_earlier, intellectual_property: :public_domain)
    end

    let!(:expression_multi_author) do
      create(:expression, intellectual_property: :copyrighted)
    end
    let!(:manifestation_multi_author) do
      create(:manifestation, expression: expression_multi_author)
    end

    before do
      # Link both authorities to the work
      expression_multi_author.work.involved_authorities.create!(
        role: :author,
        authority: authority1
      )
      expression_multi_author.work.involved_authorities.create!(
        role: :author,
        authority: authority2
      )
    end

    it 'updates expression when all involved authorities are public_domain' do
      expect { task.invoke('execute', output) }.to change { expression_multi_author.reload.intellectual_property }
        .from('copyrighted').to('public_domain')
    end
  end

  describe 'mixed authorities scenario' do
    let!(:person_died_target_year) do
      create(:person, deathdate: "#{target_year}-05-15", birthdate: '1880-01-01')
    end
    let!(:authority1) do
      create(:authority, person: person_died_target_year, intellectual_property: :copyrighted)
    end

    let!(:person2_alive_copyrighted) do
      create(:person, deathdate: nil, birthdate: '1950-01-01')
    end
    let!(:authority2) do
      create(:authority, person: person2_alive_copyrighted, intellectual_property: :copyrighted)
    end

    let!(:expression_mixed) do
      create(:expression, intellectual_property: :copyrighted)
    end
    let!(:manifestation_mixed) do
      create(:manifestation, expression: expression_mixed)
    end

    before do
      # Link both authorities
      expression_mixed.work.involved_authorities.create!(
        role: :author,
        authority: authority1
      )
      expression_mixed.work.involved_authorities.create!(
        role: :author,
        authority: authority2
      )
    end

    it 'does not update expression if not all authorities are public_domain' do
      expect { task.invoke('execute', output) }.not_to(change { expression_mixed.reload.intellectual_property })
    end

    it 'still updates the authority that died 71 years ago' do
      expect { task.invoke('execute', output) }.to change { authority1.reload.intellectual_property }
        .from('copyrighted').to('public_domain')
    end
  end

  describe 'already public_domain authority' do
    let!(:person_died_target_year) do
      create(:person, deathdate: "#{target_year}-05-15", birthdate: '1880-01-01')
    end
    let!(:authority_already_pd) do
      create(:authority, person: person_died_target_year, intellectual_property: :public_domain)
    end

    it 'skips authorities already marked as public_domain' do
      task.invoke(nil, output)
      expect(output.string).to match(/already public_domain, skipping/)
    end

    it 'does not count skipped authorities in updated count' do
      task.invoke(nil, output)
      expect(output.string).to match(/Would update: 0/)
    end
  end

  describe 'statistics reporting' do
    let!(:person1) { create(:person, deathdate: "#{target_year}-05-15", birthdate: '1880-01-01') }
    let!(:authority1) { create(:authority, person: person1, intellectual_property: :copyrighted) }
    let!(:person2) { create(:person, deathdate: "#{target_year}-08-20", birthdate: '1885-01-01') }
    let!(:authority2) { create(:authority, person: person2, intellectual_property: :copyrighted) }

    it 'reports correct number of authorities checked' do
      task.invoke(nil, output)
      expect(output.string).to match(/Checked: 2/)
    end

    it 'reports correct number of authorities to update' do
      task.invoke(nil, output)
      expect(output.string).to match(/Would update: 2/)
    end
  end

  describe 'publishing texts of a newly public domain authority' do
    let(:person) { create(:person, deathdate: "#{target_year}-05-15", birthdate: '1880-01-01') }
    let(:authority) do
      create(:authority, person: person, intellectual_property: :copyrighted, status: :unpublished)
    end
    let(:translator_status) { :published }
    let(:translator) do
      create(:authority, intellectual_property: translator_intellectual_property, status: translator_status)
    end
    let(:translator_intellectual_property) { :public_domain }
    let(:text_status) { :nonpd }
    let!(:text) do
      create(:manifestation, author: authority, translator: translator, orig_lang: 'en',
                             intellectual_property: :copyrighted, status: text_status)
    end

    it 'publishes a text whose authorities are all public domain' do
      task.invoke('execute', output)
      expect(authority.reload).to be_published
      expect(text.reload).to be_published
      expect(text.expression.reload).to be_intellectual_property_public_domain
    end

    context 'when a published co-authority is still under copyright' do
      let(:translator_intellectual_property) { :copyrighted }

      it 'publishes the authority but holds the text back, and says so' do
        task.invoke('execute', output)
        expect(authority.reload).to be_published
        expect(text.reload).to be_nonpd
        expect(text.expression.reload).to be_intellectual_property_copyrighted
        expect(output.string).to include("Not publishing '#{text.title}' (ID: #{text.id})")
      end
    end

    context 'when a public domain co-authority is not published yet' do
      let(:translator_status) { :unpublished }

      it 'marks the text as public domain but leaves it unpublished, and says so' do
        task.invoke('execute', output)
        expect(text.expression.reload).to be_intellectual_property_public_domain
        expect(text.reload).to be_nonpd
        expect(output.string).to include("Not publishing '#{text.title}' (ID: #{text.id})")
      end

      it 'does not publish it as a sibling of a published manifestation either' do
        create(:manifestation, expression: text.expression, status: :published)
        task.invoke('execute', output)
        expect(text.reload).to be_nonpd
      end
    end

    context 'when the text is deprecated' do
      let(:text_status) { :deprecated }

      it 'does not republish it' do
        task.invoke('execute', output)
        expect(text.reload).to be_deprecated
      end

      it 'still publishes another manifestation of the same expression' do
        live_text = create(:manifestation, expression: text.expression, status: :nonpd)
        authority.published!
        task.invoke('execute', output)
        expect(text.reload).to be_deprecated
        expect(live_text.reload).to be_published
      end
    end
  end

  # The result must not depend on which of the two happens to be processed first
  describe 'a joint text of two authorities whose copyright expires together' do
    def create_expiring_authority(status)
      person = create(:person, deathdate: "#{target_year}-05-15", birthdate: '1880-01-01')
      create(:authority, person: person, intellectual_property: :copyrighted, status: status)
    end

    statuses = %i(published unpublished)
    statuses.product(statuses, %i(copyrighted public_domain), [true, false])
            .each do |author_status, translator_status, text_ip, author_first|
      # Texts of already published authorities, themselves already public domain, are not the task's business
      next if author_status == :published && translator_status == :published && text_ip == :public_domain

      context "with #{author_status} author, #{translator_status} translator, #{text_ip} text, " \
              "#{author_first ? 'author' : 'translator'} processed first" do
        let!(:authorities) do
          if author_first
            author = create_expiring_authority(author_status)
            [author, create_expiring_authority(translator_status)]
          else
            translator = create_expiring_authority(translator_status)
            [create_expiring_authority(author_status), translator]
          end
        end
        let!(:text) do
          create(:manifestation, author: authorities.first, translator: authorities.last, orig_lang: 'en',
                                 intellectual_property: text_ip, status: :nonpd)
        end

        it 'publishes the text and both authorities as public domain' do
          task.invoke('execute', output)
          expect(authorities.map(&:reload)).to all(be_published.and(be_intellectual_property_public_domain))
          expect(text.reload).to be_published
          expect(text.expression.reload).to be_intellectual_property_public_domain
          expect(output.string).not_to include('Not publishing')
        end
      end
    end

    it 'is reported once by the dry run' do
      author = create_expiring_authority(:published)
      text = create(:manifestation, author: author, translator: create_expiring_authority(:published),
                                    orig_lang: 'en', intellectual_property: :copyrighted, status: :nonpd)
      task.invoke(nil, output)
      expect(output.string.scan("Manifestation '#{text.title}' (ID: #{text.id})").size).to eq 1
      expect(text.reload).to be_nonpd
    end
  end

  describe 'default target year' do
    include ActiveSupport::Testing::TimeHelpers

    it 'follows the calendar in Israel, not UTC' do
      travel_to(Time.utc(2026, 12, 31, 22, 30)) do # 00:30 on January 1st, 2027 in Israel
        task.invoke(nil, output)
      end
      expect(output.string).to include('Target year: 1956')
    end
  end
end

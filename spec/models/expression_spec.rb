require 'rails_helper'

describe Expression do
  describe '#normalized_first_publication_date' do
    it 'is auto-computed from first_publication_date on save' do
      expression = create(:expression, first_publication_date: '1910')
      expect(expression.normalized_first_publication_date).to be_present
    end

    it 'remains nil when first_publication_date is blank' do
      expression = create(:expression, first_publication_date: nil)
      expect(expression.normalized_first_publication_date).to be_nil
    end

    it 'updates when first_publication_date changes' do
      expression = create(:expression, first_publication_date: nil)
      expression.update!(first_publication_date: '1920')
      expect(expression.normalized_first_publication_date).to be_present
    end
  end

  describe 'search index' do
    let(:manifestation) { create(:manifestation, intellectual_property: :copyrighted) }
    let(:expression) { manifestation.expression }

    it 'reindexes the manifestations when intellectual_property changes' do
      expression
      expect { Chewy.strategy(:atomic) { expression.update!(intellectual_property: :public_domain) } }
        .to update_index(ManifestationsIndex)
        .and_reindex(manifestation.id => { intellectual_property: 'public_domain' })
    end

    it 'does not reindex the manifestations on unrelated changes' do
      expression
      expect { Chewy.strategy(:atomic) { expression.update!(comment: 'changed') } }
        .not_to update_index(ManifestationsIndex)
    end
  end

  describe '.cached_work_counts_by_periods' do
    let(:subject) { Expression.cached_work_count_by_periods }

    before do
      create(:manifestation, status: :unpublished, period: :ancient)
      create(:manifestation, period: :ancient)
      create(:manifestation, period: :medieval)
      create(:manifestation, period: :medieval)
      non_primary_work = create(:work, primary: false)
      non_primary_expr = create(:expression, period: :medieval, work: non_primary_work)
      create(:manifestation, period: :medieval, expression: non_primary_expr)
    end

    it 'does not count unpublished works' do
      expect(subject.size).to eq 2
      expect(subject['ancient']).to eq 1
      expect(subject['medieval']).to eq 2
    end

    it 'does not count non-primary works' do
      expect(subject['medieval']).to eq 2
    end
  end

  describe '#translated_from_language' do
    let(:expression) { create(:expression, orig_lang: 'fi', language: 'he') }

    it "is the work's original language when there is no mediating language" do
      expect(expression.translated_from_language).to eq 'fi'
    end

    it 'is the mediating language when one is set' do
      expression.mediating_language = 'ru'
      expect(expression.translated_from_language).to eq 'ru'
    end

    it 'ignores a blank mediating language' do
      expression.mediating_language = ''
      expect(expression.translated_from_language).to eq 'fi'
    end
  end
end

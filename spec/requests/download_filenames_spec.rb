# frozen_string_literal: true

require 'rails_helper'

# GH #1776: downloaded files are named 'benyehuda_<title, max 30 chars>.<ext>' in UTF-8,
# rather than after the record id.
describe 'Download filenames', type: :request do
  let(:manifestation) { create(:manifestation, title: 'שירי ערש', markdown: 'שורה ראשונה') }

  # downloadables.updated_at has whole-second precision while e.g. collection_items.updated_at keeps
  # fractions, so a downloadable generated in the same second as its items can look stale. Push it
  # forward so these examples exercise the cached path deterministically.
  def keep_fresh(entity)
    entity.downloadables.find_by(doctype: 'html').update_column(:updated_at, 1.minute.from_now)
  end

  describe 'text download' do
    it 'names the stored file after the text title, not its id' do
      get manifestation_download_path(manifestation, format: 'html')

      expect(response).to be_redirect
      blob = manifestation.downloadables.find_by(doctype: 'html').stored_file.blob
      expect(blob.filename.to_s).to eq 'benyehuda_שירי_ערש.html'
    end

    it 'renames a cached file stored under the old id-based name without regenerating it' do
      get manifestation_download_path(manifestation, format: 'html')
      blob = manifestation.downloadables.find_by(doctype: 'html').stored_file.blob
      blob.update!(filename: "#{manifestation.id}.html")
      keep_fresh(manifestation)

      get manifestation_download_path(manifestation, format: 'html')

      dl = manifestation.downloadables.find_by(doctype: 'html')
      expect(dl.stored_file.blob.id).to eq blob.id
      expect(dl.stored_file.blob.filename.to_s).to eq 'benyehuda_שירי_ערש.html'
    end

    it 'names the KWIC file after the text title' do
      get manifestation_download_path(manifestation, format: 'kwic')

      blob = manifestation.downloadables.find_by(doctype: 'kwic').stored_file.blob
      expect(blob.filename.to_s).to eq 'benyehuda_שירי_ערש.kwic.txt'
    end
  end

  describe 'collection download' do
    let(:collection) do
      create(:collection, title: 'אוסף שירים ארוך מאוד שחורג משלושים תווים').tap do |coll|
        coll.collection_items.create!(item: manifestation, seqno: 1)
      end
    end

    it 'names the stored file after the truncated collection title' do
      post collection_download_path(collection, format: 'html')

      expect(response).to be_redirect
      blob = collection.downloadables.find_by(doctype: 'html').stored_file.blob
      expect(blob.filename.to_s).to eq 'benyehuda_אוסף_שירים_ארוך_מאוד_שחורג_משל.html'
    end

    it 'renames a cached file stored under an old name without regenerating it' do
      post collection_download_path(collection, format: 'html')
      blob = collection.downloadables.find_by(doctype: 'html').stored_file.blob
      blob.update!(filename: 'old_name.html')
      keep_fresh(collection)

      post collection_download_path(collection, format: 'html')

      dl = collection.downloadables.find_by(doctype: 'html')
      expect(dl.stored_file.blob.id).to eq blob.id
      expect(dl.stored_file.blob.filename.to_s).to eq 'benyehuda_אוסף_שירים_ארוך_מאוד_שחורג_משל.html'
    end

    it 'names the KWIC file generated in the background with the same .kwic.txt extension as other KWIC files' do
      collection.update_column(:kwic_generation_started_at, Time.zone.now)
      GenerateKwicConcordanceJob.perform_now('Collection', collection.id)

      blob = collection.downloadables.find_by(doctype: 'kwic').stored_file.blob
      expect(blob.filename.to_s).to eq 'benyehuda_אוסף_שירים_ארוך_מאוד_שחורג_משל.kwic.txt'
    end

    it 'sends a partial download with a UTF-8 encoded filename' do
      post collection_download_path(collection, format: 'html'),
           params: { download_scope: 'partial', manifestation_ids: [manifestation.id] }

      expect(response).to be_successful
      expected = ERB::Util.url_encode('benyehuda_אוסף_שירים_ארוך_מאוד_שחורג_משל.html')
      expect(response.headers['Content-Disposition']).to include("filename*=UTF-8''#{expected}")
    end
  end

  describe 'anthology download' do
    let(:anthology) { create(:anthology, user: create(:user), access: :pub, title: 'מקראה אישית') }

    before { create(:anthology_text, anthology: anthology, manifestation: manifestation) }

    it 'names the stored file after the anthology title, renaming a cached file stored under an old name' do
      post anthology_download_path(anthology, format: 'html')
      blob = anthology.downloadables.find_by(doctype: 'html').stored_file.blob
      expect(blob.filename.to_s).to eq 'benyehuda_מקראה_אישית.html'
      blob.update!(filename: 'old_name.html')
      keep_fresh(anthology)

      post anthology_download_path(anthology, format: 'html')

      dl = anthology.downloadables.find_by(doctype: 'html')
      expect(dl.stored_file.blob.id).to eq blob.id
      expect(dl.stored_file.blob.filename.to_s).to eq 'benyehuda_מקראה_אישית.html'
    end
  end
end

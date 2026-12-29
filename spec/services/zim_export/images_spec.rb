# frozen_string_literal: true

require 'rails_helper'

describe ZimExport::Images do
  subject(:images) { described_class.new { |*image| added << image } }

  let(:added) { [] }
  let(:wide_png) { Vips::Image.gaussnoise(2000, 500).cast(:uchar).pngsave_buffer }

  def blob_url(content, content_type)
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(content), filename: 'x', content_type: content_type,
                                                  identify: false)
    Rails.application.routes.url_helpers.rails_blob_path(blob, only_path: true)
  end

  describe '#path_for_src' do
    it 'scales images down, adding each one only once' do
      url = blob_url(wide_png, 'image/png')
      paths = Array.new(2) { images.path_for_src(url) }

      expect(added.size).to eq 1
      path, _mimetype, content = added.first
      expect(paths).to eq [path, path]
      expect(Vips::Image.new_from_buffer(content, '').size).to eq [1000, 250]
    end

    it 'leaves vector images alone' do
      images.path_for_src(blob_url('<svg/>', 'image/svg+xml'))
      expect(added.first[1..]).to eq ['image/svg+xml', '<svg/>']
    end

    it 'reports images that are unavailable or broken' do
      expect(images.path_for_src('media/image1.png')).to be_nil
      expect(images.path_for_src(blob_url('not an image', 'image/png'))).to be_nil
      expect(added).to be_empty
      expect(images.missing.size).to eq 2
    end
  end

  describe '#path_for_portrait' do
    let(:authority) { create(:authority, :with_image) }

    it 'returns nil for an authority without a portrait' do
      expect(images.path_for_portrait(create(:authority))).to be_nil
      expect(images.missing).to be_empty
    end

    it 'fetches the portrait' do
      authority.update_column(:profile_image_content_type, 'image/png')
      allow(Faraday).to receive(:get).and_return(instance_double(Faraday::Response, success?: true, body: wide_png))
      expect(images.path_for_portrait(authority)).to eq added.first.first
    end

    it 'does without a portrait that cannot be fetched' do
      allow(Faraday).to receive(:get).and_raise(Faraday::ConnectionFailed.new('no network'))
      expect(images.path_for_portrait(authority)).to be_nil
      expect(images.missing).to eq ["authority#{authority.id}"]
    end
  end
end

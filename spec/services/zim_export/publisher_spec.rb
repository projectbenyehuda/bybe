# frozen_string_literal: true

require 'rails_helper'

describe ZimExport::Publisher do
  subject(:publish) { described_class.call(file.path, date: Date.new(2027, 5, 1), client: client) }

  let(:file) { Tempfile.new('zim').tap { |file| file.write('ZIM') && file.flush } }
  let(:client) { Aws::S3::Client.new(stub_responses: true, region: 'us-east-1') }
  let(:keys) do
    %w(zim/benyehuda_he_public-domain.zim zim/benyehuda_he_public-domain_2027-01-01.zim
       zim/benyehuda_he_public-domain_2027-03-01.zim zim/benyehuda_he_public-domain_2027-05-01.zim zim/other.zim)
  end

  before { client.stub_responses(:list_objects_v2, contents: keys.map { |key| { key: key } }) }

  def requests(operation)
    client.api_requests.select { |request| request[:operation_name] == operation }.pluck(:params)
  end

  it 'uploads a public dated edition, and copies it to the stable URL' do
    expect(publish).to eq described_class.public_url
    expect(requests(:put_object)).to contain_exactly(
      a_hash_including(key: 'zim/benyehuda_he_public-domain_2027-05-01.zim', acl: 'public-read')
    )
    expect(requests(:copy_object)).to contain_exactly(
      a_hash_including(key: 'zim/benyehuda_he_public-domain.zim', acl: 'public-read',
                       copy_source: a_string_ending_with('_2027-05-01.zim'))
    )
  end

  it 'keeps only the last two dated editions, touching nothing else' do
    publish
    expect(requests(:delete_object).pluck(:key)).to eq ['zim/benyehuda_he_public-domain_2027-01-01.zim']
  end

  context 'when there are not more than two editions' do
    let(:keys) { %w(zim/benyehuda_he_public-domain.zim zim/benyehuda_he_public-domain_2027-05-01.zim) }

    it 'deletes nothing' do
      publish
      expect(requests(:delete_object)).to be_empty
    end
  end
end

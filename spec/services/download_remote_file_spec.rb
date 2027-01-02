# frozen_string_literal: true

require 'rails_helper'

describe DownloadRemoteFile do
  subject(:download) { described_class.call(url) }

  let(:url) { 'https://tasks.example.com/files/1/text.docx' }

  before do
    allow(Resolv).to receive(:getaddresses).and_return(['93.184.216.34'])
  end

  it 'returns the content of the file' do
    stub_request(:get, url).to_return(body: "PK\x03\x04binary".b)

    expect(download.read).to eq("PK\x03\x04binary".b)
  end

  it 'connects to the address that was checked, so that the name cannot resolve to another one meanwhile' do
    stub_request(:get, url)
    http = Net::HTTP.new('tasks.example.com', 443)
    allow(Net::HTTP).to receive(:new).and_return(http)

    download

    expect(http.ipaddr).to eq('93.184.216.34')
  end

  describe 'strings that are not http(s) URLs' do
    let(:marker) { Rails.root.join("tmp/download_remote_file_#{SecureRandom.hex(4)}").to_s }

    after { FileUtils.rm_f(marker) }

    it 'does not run commands' do
      expect { described_class.call("| touch #{marker}") }.to raise_error(described_class::InvalidUrl)
      expect(File).not_to exist(marker)
    end

    ['/etc/hostname', 'file:///etc/hostname', 'ftp://example.com/a.docx', 'https://', 'not a url'].each do |value|
      it "rejects #{value.inspect}" do
        expect { described_class.call(value) }.to raise_error(described_class::InvalidUrl)
      end
    end
  end

  describe 'private addresses' do
    %w(127.0.0.1 0.0.0.0 10.0.0.5 172.16.3.4 192.168.1.1 169.254.169.254 ::1 ::ffff:127.0.0.1 fd00::1).each do |address|
      it "refuses a host that resolves to #{address}" do
        allow(Resolv).to receive(:getaddresses).and_return([address])

        expect { download }.to raise_error(described_class::DownloadFailed)
        expect(a_request(:any, /.*/)).not_to have_been_made
      end
    end

    it 'refuses a host when only one of its addresses is private' do
      allow(Resolv).to receive(:getaddresses).and_return(['93.184.216.34', '10.0.0.5'])

      expect { download }.to raise_error(described_class::DownloadFailed)
    end

    it 'refuses a host that does not resolve' do
      allow(Resolv).to receive(:getaddresses).and_return([])

      expect { download }.to raise_error(described_class::DownloadFailed)
    end
  end

  describe 'redirects' do
    it 'follows absolute and relative redirects' do
      stub_request(:get, url).to_return(status: 302, headers: { 'Location' => '/moved.docx' })
      stub_request(:get, 'https://tasks.example.com/moved.docx')
        .to_return(status: 302, headers: { 'Location' => 'https://files.example.com/final.docx' })
      stub_request(:get, 'https://files.example.com/final.docx').to_return(body: 'final')

      expect(download.read).to eq('final')
    end

    it 'refuses a redirect to a private address' do
      allow(Resolv).to receive(:getaddresses).with('internal.example.com').and_return(['169.254.169.254'])
      stub_request(:get, url).to_return(status: 302, headers: { 'Location' => 'http://internal.example.com/secret' })

      expect { download }.to raise_error(described_class::DownloadFailed)
      expect(a_request(:get, 'http://internal.example.com/secret')).not_to have_been_made
    end

    it 'refuses a redirect to another scheme' do
      stub_request(:get, url).to_return(status: 302, headers: { 'Location' => 'file:///etc/hostname' })

      expect { download }.to raise_error(described_class::DownloadFailed)
    end

    it 'gives up on a redirect loop' do
      stub_request(:get, url).to_return(status: 302, headers: { 'Location' => url })

      expect { download }.to raise_error(described_class::DownloadFailed)
    end
  end

  it 'fails on an HTTP error' do
    stub_request(:get, url).to_return(status: 404)

    expect { download }.to raise_error(described_class::DownloadFailed)
  end

  it 'fails on a timeout' do
    stub_request(:get, url).to_timeout

    expect { download }.to raise_error(described_class::DownloadFailed)
  end
end

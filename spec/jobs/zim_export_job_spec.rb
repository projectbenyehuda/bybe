# frozen_string_literal: true

require 'rails_helper'

describe ZimExportJob do
  subject(:call) { described_class.perform_now }

  let(:result) do
    ZimExport::Builder::Result.new(path: '/tmp/export.zim', text_count: 1, held_back: [], missing_images: [])
  end

  before { allow(ZimExport::Publisher).to receive(:call) }

  it 'builds an export and publishes it' do
    allow(ZimExport::Builder).to receive(:call).and_return(result)
    call
    expect(ZimExport::Publisher).to have_received(:call).with('/tmp/export.zim')
  end

  it 'publishes nothing if the export fails' do
    allow(ZimExport::Builder).to receive(:call).and_raise(ZimExport::Error)
    expect { call }.to raise_error(ZimExport::Error)
    expect(ZimExport::Publisher).not_to have_received(:call)
  end

  it 'does nothing on staging' do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('cache_nonce').and_return('staging')
    allow(ZimExport::Builder).to receive(:call)
    call
    expect(ZimExport::Builder).not_to have_received(:call)
  end
end

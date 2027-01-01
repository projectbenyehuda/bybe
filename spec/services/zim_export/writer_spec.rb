# frozen_string_literal: true

require 'rails_helper'

describe ZimExport::Writer do
  describe '.implementation' do
    before do
      allow(ZimExport::FfiWriter).to receive(:available?).and_return(ffi)
      allow(ZimExport::CliWriter).to receive(:available?).and_return(cli)
    end

    let(:ffi) { true }
    let(:cli) { true }

    it 'prefers the libzim shim' do
      expect(described_class.implementation).to eq ZimExport::FfiWriter
    end

    context 'when the shim is unavailable' do
      let(:ffi) { false }

      it 'falls back to zimwriterfs' do
        expect(described_class.implementation).to eq ZimExport::CliWriter
      end

      context 'when zimwriterfs is unavailable too' do
        let(:cli) { false }

        it 'raises an error' do
          expect { described_class.implementation }.to raise_error(ZimExport::Error, /zimwriterfs/)
        end
      end
    end
  end

  [ZimExport::FfiWriter, ZimExport::CliWriter].each do |writer_class|
    describe writer_class, :silence_stdout do
      let(:directory) { Dir.mktmpdir }
      let(:path) { File.join(directory, 'test.zim') }
      let(:metadata) do
        { 'Title' => 'כותרת', 'Description' => 'תיאור', 'LongDescription' => 'תיאור ארוך', 'Creator' => 'x',
          'Publisher' => 'x', 'Name' => 'x', 'Date' => '2026-01-01', 'Language' => 'heb' }
      end

      before { skip "#{writer_class} is not available" unless writer_class.available? }

      after { FileUtils.remove_entry(directory) }

      def open_writer
        described_class.new(path, metadata: metadata, illustration: ZimExport::Builder::ILLUSTRATION.binread)
      end

      it 'writes a valid ZIM file' do
        writer = open_writer
        writer.add('home.html', 'text/html', '<html><head><title>שלום</title></head><body>עולם</body></html>',
                   title: 'שלום', front: true)
        writer.finish

        expect(File.binread(path, 4)).to eq "ZIM\x04".b
        expect(system('zimcheck', '--integrity', '--metadata', '--main', path, out: File::NULL)).not_to be false
      end

      it 'raises an error if the file cannot be written' do
        expect do
          writer = described_class.new('/nonexistent/test.zim', metadata: metadata,
                                                                illustration: ZimExport::Builder::ILLUSTRATION.binread)
          writer.add('home.html', 'text/html', '<html></html>', title: 'x')
          writer.finish
        end.to raise_error(ZimExport::Error)
      end
    end
  end
end

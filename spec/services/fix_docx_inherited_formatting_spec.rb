# frozen_string_literal: true

require 'rails_helper'

RSpec.describe FixDocxInheritedFormatting do
  describe '#call' do
    let(:input_file) { Rails.root.join('spec/fixtures/docx/inherited_formatting_test.docx') }
    let(:docx_binary) { File.binread(input_file) }
    let(:service) { described_class.new }

    it 'fixes inherited formatting in DOCX files' do
      fixed_binary = service.call(docx_binary)

      expect(fixed_binary).to be_present
      expect(fixed_binary).to be_a(String)
      expect(fixed_binary.encoding).to eq(Encoding::ASCII_8BIT)

      # Verify it's a valid ZIP file (DOCX is a ZIP)
      Tempfile.create(['test_output_', '.docx'], encoding: 'ascii-8bit') do |tmpfile|
        tmpfile.write(fixed_binary)
        tmpfile.flush

        expect do
          Zip::File.open(tmpfile.path) { |zip| zip.entries }
        end.not_to raise_error
      end
    end

    it 'preserves DOCX structure' do
      fixed_binary = service.call(docx_binary)

      Tempfile.create(['test_output_', '.docx'], encoding: 'ascii-8bit') do |tmpfile|
        tmpfile.write(fixed_binary)
        tmpfile.flush

        # Verify key files exist in the ZIP
        Zip::File.open(tmpfile.path) do |zip|
          expect(zip.find_entry('word/document.xml')).to be_present
          expect(zip.find_entry('word/styles.xml')).to be_present
          expect(zip.find_entry('[Content_Types].xml')).to be_present
        end
      end
    end

    # Some DOCX readers reject ZIP64 archives, see https://github.com/ruby-docx/docx/issues/168
    it 'does not write ZIP64 entries' do
      Zip::File.open_buffer(StringIO.new(service.call(docx_binary))) do |zip|
        expect(zip.entries).not_to be_empty
        expect(zip.entries.select(&:zip64?)).to be_empty
      end
    end

    it 'handles archives whose entries are recorded with no permissions' do
      unreadable_docx = Zip::OutputStream.write_buffer(StringIO.new(''.b)) do |zos|
        Zip::File.open(input_file.to_s) do |zip|
          zip.select(&:file?).each do |source|
            entry = Zip::Entry.new(nil, source.name)
            entry.unix_perms = 0
            zos.put_next_entry(entry)
            zos.write source.get_input_stream.read
          end
        end
      end.string

      expect { service.call(unreadable_docx) }.not_to raise_error
    end

    context 'with bold text in paragraph styles' do
      it 'explicitly applies inherited bold formatting to runs' do
        fixed_binary = service.call(docx_binary)

        # Verify the fixed file can be converted to markdown with bold preserved
        Tempfile.create(['test_output_', '.docx'], encoding: 'ascii-8bit') do |tmpfile|
          tmpfile.write(fixed_binary)
          tmpfile.flush

          # Convert to markdown and check for bold markers
          require 'open3'
          markdown, _stderr, _status = Open3.capture3('pandoc', '-f', 'docx', '-t', 'markdown_mmd', tmpfile.path)

          # Check that יומן is now bolded in the output
          expect(markdown).to include('**יומן**')
        end
      end
    end

    it 'handles documents without inherited formatting gracefully' do
      # Should not raise errors even if there's nothing to fix
      expect { service.call(docx_binary) }.not_to raise_error
    end
  end
end

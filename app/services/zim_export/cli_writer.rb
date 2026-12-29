# frozen_string_literal: true

require 'open3'

module ZimExport
  # Fallback writer: collects the entries in a temporary directory and packs it with zimwriterfs
  # (Debian/Ubuntu package zim-tools). Titles come from the pages' own <title> tags, and every HTML
  # page is offered in title search, since zimwriterfs has no way of excluding some.
  class CliWriter
    COMMAND = 'zimwriterfs'
    ILLUSTRATION = 'illustration.png'
    METADATA_OPTIONS = {
      'Title' => '--title',
      'Description' => '--description',
      'LongDescription' => '--longDescription',
      'Creator' => '--creator',
      'Publisher' => '--publisher',
      'Name' => '--name',
      'Tags' => '--tags',
      'Source' => '--source',
      'Scraper' => '--scraper'
    }.freeze

    def self.available?
      ENV.fetch('PATH', '').split(File::PATH_SEPARATOR).any? { |dir| File.executable?(File.join(dir, COMMAND)) }
    end

    def initialize(output_path, metadata:, illustration:)
      @output_path = output_path.to_s
      @metadata = metadata
      @directory = Dir.mktmpdir('zim_export')
      add(ILLUSTRATION, 'image/png', illustration)
    end

    def add(path, _mimetype, content, title: nil, front: nil) # rubocop:disable Lint/UnusedMethodArgument
      target = File.join(@directory, path)
      FileUtils.mkdir_p(File.dirname(target))
      File.binwrite(target, content)
    end

    def finish
      output, status = Open3.capture2e(COMMAND, *options, @directory, @output_path)
      raise Error, "#{COMMAND} failed: #{output.last(2000)}" unless status.success?
    ensure
      discard
    end

    def discard
      FileUtils.remove_entry(@directory) if @directory
      @directory = nil
    end

    private

    # Date is set by zimwriterfs itself, and there is no option for other metadata
    def options
      ['--welcome', Writer::MAIN_PATH, '--illustration', ILLUSTRATION, '--language', Writer::LANGUAGE] +
        @metadata.slice(*METADATA_OPTIONS.keys).flat_map { |name, value| [METADATA_OPTIONS[name], value] }
    end
  end
end

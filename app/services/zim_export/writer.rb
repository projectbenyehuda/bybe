# frozen_string_literal: true

module ZimExport
  # Chooses how the ZIM file gets written: straight through libzim where our compiled shim is
  # available, otherwise with the zimwriterfs command-line tool.
  #
  # Both writers respond to:
  #   add(path, mimetype, content, title: '', front: false)
  #   finish
  #   discard -- gives up, discarding partial output
  module Writer
    MAIN_PATH = 'home.html'
    LANGUAGE = 'heb'

    def self.open(output_path, metadata:, illustration:)
      implementation.new(output_path, metadata: metadata, illustration: illustration)
    end

    def self.implementation
      return FfiWriter if FfiWriter.available?
      return CliWriter if CliWriter.available?

      raise Error, 'Cannot write ZIM files: neither the libzim shim (make -C ext/zim_shim) nor zimwriterfs is available'
    end
  end
end

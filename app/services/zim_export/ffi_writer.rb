# frozen_string_literal: true

module ZimExport
  # Writes a ZIM file directly through libzim, using the C shim in ext/zim_shim
  class FfiWriter
    WORKERS = 4

    def self.library_path
      ENV.fetch('ZIM_SHIM_PATH') { Rails.root.join('ext/zim_shim/libzim_shim.so').to_s }
    end

    # The bindings, loaded on first use; nil if the shim (or libzim itself) is missing
    def self.library
      return @library if defined?(@library)

      @library = load_library
    end

    def self.available?
      library.present?
    end

    def self.load_library
      return nil unless File.exist?(library_path)

      path = library_path
      Module.new do
        extend FFI::Library

        ffi_lib path
        attach_function :zim_shim_error, [], :string
        attach_function :zim_shim_open, %i(string string string uint), :pointer
        attach_function :zim_shim_add_metadata, %i(pointer string string), :int
        attach_function :zim_shim_add_illustration, %i(pointer buffer_in size_t), :int
        attach_function :zim_shim_add_item, %i(pointer string string string buffer_in size_t int), :int
        attach_function :zim_shim_finish, [:pointer], :int, blocking: true
        attach_function :zim_shim_free, [:pointer], :void, blocking: true
      end
    rescue LoadError => e # raised by FFI when the shim is there but e.g. libzim is not, or a symbol is missing
      Rails.logger.warn("libzim shim could not be loaded: #{e.message}")
      nil
    end
    private_class_method :load_library

    def initialize(output_path, metadata:, illustration:)
      @library = self.class.library
      @creator = @library.zim_shim_open(output_path.to_s, Writer::LANGUAGE, Writer::MAIN_PATH, WORKERS)
      raise Error, @library.zim_shim_error if @creator.null?

      metadata.each { |name, value| check(@library.zim_shim_add_metadata(@creator, name, value)) }
      check(@library.zim_shim_add_illustration(@creator, illustration, illustration.bytesize))
    end

    def add(path, mimetype, content, title: '', front: false)
      check(@library.zim_shim_add_item(@creator, path, mimetype, title.delete("\0"),
                                       content, content.bytesize, front ? 1 : 0))
    end

    def finish
      check(@library.zim_shim_finish(@creator))
    ensure
      release
    end

    def discard
      release
    end

    private

    def check(status)
      raise Error, @library.zim_shim_error unless status.zero?
    end

    def release
      @library.zim_shim_free(@creator) if @creator
      @creator = nil
    end
  end
end

# frozen_string_literal: true

module ZimExport
  # Supplies the images of the export: those embedded in texts, and the portraits of authorities.
  # Each image is scaled down to a size sensible for offline reading and handed over only once,
  # however many pages use it.
  class Images
    MAX_WIDTH = 1000
    JPEG_QUALITY = 80
    PORTRAIT_STYLE = :thumb
    SIGNED_ID_PATTERN = %r{/rails/active_storage/(?:blobs|representations)/(?:redirect/|proxy/)?([^/?#]+)}
    EXTENSIONS = {
      'image/jpeg' => 'jpg', 'image/png' => 'png', 'image/gif' => 'gif', 'image/webp' => 'webp',
      'image/svg+xml' => 'svg'
    }.freeze

    attr_reader :missing

    # @yield [path, mimetype, content] called once for each image that needs to be added to the export
    def initialize(&on_image)
      @on_image = on_image
      @paths = {}
      @missing = []
    end

    # @param src [String] URL of an image, as found in the HTML of a text
    # @return [String, nil] path of the image within the export; nil if it is not available
    def path_for_src(src)
      signed_id = src.to_s[SIGNED_ID_PATTERN, 1]
      blob = signed_id && ActiveStorage::Blob.find_signed(CGI.unescape(signed_id))
      if blob.nil?
        @missing << src.to_s.truncate(200)
        return nil
      end

      fetch("blob#{blob.id}", blob.content_type) { blob.download }
    end

    # @return [String, nil] path of the authority's portrait within the export; nil if there is none
    def path_for_portrait(authority)
      return nil unless authority.profile_image.file?

      fetch("authority#{authority.id}", authority.profile_image_content_type) do
        url = authority.profile_image.url(PORTRAIT_STYLE)
        response = Faraday.get(url.start_with?('//') ? "https:#{url}" : url)
        raise Error, "HTTP status #{response.status}" unless response.success?

        response.body
      end
    end

    private

    def fetch(name, content_type)
      return @paths[name] if @paths.key?(name)

      @paths[name] = begin
        mimetype, content = shrink(yield.b, content_type)
        path = "images/#{name}.#{EXTENSIONS.fetch(mimetype)}"
        @on_image.call(path, mimetype, content)
        path
      rescue ActiveStorage::Error, Aws::Errors::ServiceError, Faraday::Error, Vips::Error, KeyError, Error => e
        Rails.logger.warn("ZIM export: image #{name} is not available: #{e.class} #{e.message}")
        @missing << name
        nil
      end
    end

    # Animated and vector images are left alone, as is any image that re-encoding would only make larger
    def shrink(content, content_type)
      return [content_type, content] if %w(image/gif image/svg+xml).include?(content_type)

      image = Vips::Image.thumbnail_buffer(content, MAX_WIDTH, height: Vips::MAX_COORD, size: :down)
      smaller = image.has_alpha? ? image.pngsave_buffer : image.jpegsave_buffer(Q: JPEG_QUALITY, strip: true)
      if smaller.bytesize >= content.bytesize && EXTENSIONS.key?(content_type)
        [content_type, content]
      else
        [image.has_alpha? ? 'image/png' : 'image/jpeg', smaller]
      end
    end
  end
end

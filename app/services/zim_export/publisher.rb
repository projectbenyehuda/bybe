# frozen_string_literal: true

module ZimExport
  # Puts a finished ZIM file on S3, publicly readable. Each edition is kept under a dated name, and
  # the newest one is also available at a URL that never changes. Only the last few dated ones stay.
  class Publisher < ApplicationService
    PREFIX = 'zim/'
    BASENAME = 'benyehuda_he_public-domain'
    STABLE_KEY = "#{PREFIX}#{BASENAME}.zim".freeze
    DATED_KEY = /\A#{Regexp.escape(PREFIX + BASENAME)}_\d{4}-\d{2}-\d{2}\.zim\z/
    EDITIONS_KEPT = 2
    CONTENT_TYPE = 'application/x-zim'
    ACL = 'public-read'

    def self.bucket
      ENV.fetch('S3_BUCKET')
    end

    def self.region
      ENV.fetch('S3_REGION')
    end

    # Path-style, like the URLs of authorities' portraits
    def self.public_url
      "https://s3.#{region}.amazonaws.com/#{bucket}/#{STABLE_KEY}"
    end

    # @param path [String] the file to publish
    # @return [String] its stable public URL
    def call(path, date: Time.zone.today, client: nil)
      @client = client || Aws::S3::Client.new(region: self.class.region)
      dated_key = "#{PREFIX}#{BASENAME}_#{date.iso8601}.zim"
      Aws::S3::TransferManager.new(client: @client)
                              .upload_file(path, bucket: self.class.bucket, key: dated_key,
                                                 acl: ACL, content_type: CONTENT_TYPE)
      # Copying within S3 replaces the stable object at once, so nobody can download half an edition
      bucket.object(STABLE_KEY).copy_from(bucket.object(dated_key), acl: ACL, multipart_copy: large?(path))
      delete_old_editions
      self.class.public_url
    end

    private

    # S3 cannot copy objects of over 5 GB in a single request
    def large?(path)
      File.size(path) > 5.gigabytes
    end

    def bucket
      @bucket ||= Aws::S3::Bucket.new(self.class.bucket, client: @client)
    end

    def delete_old_editions
      keys = bucket.objects(prefix: PREFIX).map(&:key).grep(DATED_KEY)
      keys.sort[...-EDITIONS_KEPT]&.each { |key| bucket.object(key).delete }
    end
  end
end

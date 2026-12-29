# frozen_string_literal: true

require 'open3'

module ZimExport
  # Builds the ZIM file of all public domain texts, verifies it, and only then puts it in place.
  class Builder < ApplicationService
    Result = Struct.new(:path, :text_count, :held_back, :missing_images, keyword_init: true)

    ASSETS_DIR = Rails.root.join('lib/zim_export_assets')
    # name within the export => [source file, MIME type]
    ASSETS = {
      'style.css' => [ASSETS_DIR.join('style.css'), 'text/css'],
      'alef-regular.ttf' => [ASSETS_DIR.join('alef-regular.ttf'), 'font/ttf'],
      'alef-bold.ttf' => [ASSETS_DIR.join('alef-bold.ttf'), 'font/ttf'],
      'alef-OFL.txt' => [ASSETS_DIR.join('alef-OFL.txt'), 'text/plain'],
      'ben-yehuda2.woff' => [Rails.root.join('app/assets/fonts/ben-yehuda2.woff'), 'font/woff'],
      'logo.svg' => [Rails.root.join('app/assets/images/BYP_logo.svg'), 'image/svg+xml'],
      'logo-white.svg' => [Rails.root.join('app/assets/images/BYP_logo_scroll_white.svg'), 'image/svg+xml']
    }.freeze
    ILLUSTRATION = ASSETS_DIR.join('illustration.png')

    LOCAL_REFERENCE = /\b(?:href|src)="(?!#|[a-z][a-z0-9+.-]*:)([^"#]+)/i
    ZIMCHECK_TESTS = %w(--checksum --integrity --metadata --favicon --main --url_internal).freeze

    # @param output_path [String, Pathname] where to put the file; an existing one is replaced on success
    # @return [Result]
    # @raise [ZimExport::Error] if the export failed or did not pass verification
    def call(output_path)
      # The edition is Hebrew whatever the locale of the caller
      I18n.with_locale(:he) { build(output_path.to_s) }
    end

    private

    def build(output_path)
      partial_path = "#{output_path}.partial"
      FileUtils.rm_f(partial_path)
      @paths = Set.new
      @references = Set.new
      catalog = Catalog.new
      raise Error, 'There are no texts to export' if catalog.texts.empty?

      images = write(catalog, partial_path)
      run_zimcheck(partial_path)
      File.rename(partial_path, output_path)
      Result.new(path: output_path, text_count: catalog.texts.size, held_back: catalog.held_back,
                 missing_images: images.missing)
    ensure
      FileUtils.rm_f(partial_path)
    end

    def write(catalog, path)
      writer = Writer.open(path, metadata: metadata, illustration: ILLUSTRATION.binread)
      images = Images.new { |image_path, mimetype, content| add(writer, image_path, mimetype, content) }
      ASSETS.each { |name, (source, mimetype)| add(writer, "assets/#{name}", mimetype, source.binread) }
      Pages.new(catalog, images).each do |page|
        collect_references(page)
        add(writer, page.path, 'text/html', page.html, title: page.title, front: page.front)
      end
      verify_references
      verify_rights
      writer.finish
      images
    rescue StandardError
      writer&.discard
      raise
    end

    def add(writer, path, mimetype, content, **)
      raise Error, "#{path} was added twice" unless @paths.add?(path)

      writer.add(path, mimetype, content, **)
    end

    def metadata
      {
        'Title' => I18n.t(:project_ben_yehuda),
        'Description' => I18n.t('zim_export.description'),
        'LongDescription' => I18n.t('zim_export.long_description').squish,
        'Language' => Writer::LANGUAGE,
        'Creator' => 'Project Ben-Yehuda',
        'Publisher' => 'Project Ben-Yehuda',
        'Name' => 'benyehuda_he_public-domain',
        'Date' => Time.zone.today.iso8601,
        'Source' => CleanHtml::SITE_URL,
        'Scraper' => 'bybe'
      }
    end

    def collect_references(page)
      page.html.scan(LOCAL_REFERENCE) do |(target)|
        @references << File.expand_path(target, "/#{File.dirname(page.path)}").delete_prefix('/')
      end
    end

    def verify_references
      broken = @references - @paths
      raise Error, "#{broken.size} broken links, e.g. to #{broken.first(5).join(', ')}" if broken.any?
    end

    # Deliberately independent of Catalog: asks the database about what was actually written
    def verify_rights
      ids = @paths.filter_map { |path| path[%r{\Atext/(\d+)\.html\z}, 1]&.to_i }
      offending = ids.each_slice(1000).flat_map do |slice|
        exported = Manifestation.where(id: slice).joins(:expression)
        free = exported.all_published.merge(Expression.intellectual_property_public_domain).pluck(:id)
        (slice - free) + credited_to_non_public_domain(exported)
      end
      return if offending.empty?

      raise Error, "#{offending.size} texts are not public domain, e.g. #{offending.first(5).join(', ')}"
    end

    def credited_to_non_public_domain(manifestations)
      credits = InvolvedAuthority.joins(:authority)
                                 .where.not(authorities: { intellectual_property: :public_domain })
      manifestations.where(expressions: { id: credits.where(item_type: 'Expression').select(:item_id) })
                    .or(manifestations.where(expressions: { work_id: credits.where(item_type: 'Work')
                                                                            .select(:item_id) }))
                    .pluck(:id)
    end

    def run_zimcheck(path)
      output, status = Open3.capture2e('zimcheck', *ZIMCHECK_TESTS, path)
      raise Error, "zimcheck found problems: #{output.last(2000)}" unless status.success?
    rescue Errno::ENOENT
      Rails.logger.warn('ZIM export: zimcheck is not installed, skipping its checks')
    end
  end
end

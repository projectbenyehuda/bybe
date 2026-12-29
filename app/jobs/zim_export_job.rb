# frozen_string_literal: true

# Builds a fresh ZIM file of all public domain texts, and publishes it. If anything goes wrong, the
# previously published file stays in place.
class ZimExportJob < ApplicationJob
  def perform
    if ApplicationController.helpers.staging?
      Rails.logger.info 'ZIM export: skipped, as this is the staging server'
      return
    end

    Dir.mktmpdir('zim_export') do |directory|
      result = ZimExport::Builder.call(File.join(directory, 'export.zim'))
      url = ZimExport::Publisher.call(result.path)
      Rails.logger.info "ZIM export: published #{result.text_count} texts at #{url}. " \
                        "#{result.held_back.size} texts held back, #{result.missing_images.size} images missing"
    end
  end
end

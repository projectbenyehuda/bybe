# frozen_string_literal: true

require 'csv'

namespace :zim do
  desc 'Export all public domain texts to a ZIM file, e.g. rake zim:export[/tmp/benyehuda.zim]'
  task :export, [:path] => :environment do |_task, args|
    abort 'Please specify the path of the file to create, e.g. rake zim:export[/tmp/benyehuda.zim]' if args.path.blank?

    result = ZimExport::Builder.call(args.path)
    puts "Exported #{result.text_count} texts to #{result.path} (#{File.size(result.path) / 1.megabyte} MB)"
    puts "Held back #{result.held_back.size} texts (rake zim:held_back lists them)"
    puts "#{result.missing_images.size} images were not available"
  end

  desc 'List, as CSV, texts marked public domain that the ZIM export holds back because of their authorities'
  task held_back: :environment do
    puts %w(id title url authorities).to_csv
    ZimExport::Catalog.new.held_back.each do |held_back|
      text = held_back.text
      authorities = held_back.authorities.map { |authority| "#{authority.name} (#{authority.intellectual_property})" }
      puts [text.id, text.title, "https://benyehuda.org/read/#{text.id}", authorities.join('; ')].to_csv
    end
  end

  desc 'Export all public domain texts to a ZIM file and publish it on S3 (does nothing on staging)'
  task publish: :environment do
    ZimExportJob.perform_now
  end
end

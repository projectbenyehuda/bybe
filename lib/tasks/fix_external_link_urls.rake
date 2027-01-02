# frozen_string_literal: true

# Repairs ExternalLink URLs saved before the model stripped and validated them: some have whitespace
# around them, and some are wrapped in parentheses. Either breaks the link, and most of these URLs
# cannot be parsed at all.
#
# Reports what it would change; run rake "fix_external_link_urls[apply]" to write.
# Invalid URLs it cannot repair (e.g. without a scheme) are listed, to be fixed by hand.
desc 'Strip whitespace and wrapping parentheses from ExternalLink URLs (dry run unless given [apply])'
task :fix_external_link_urls, [:mode] => :environment do |_task, args|
  apply = args[:mode] == 'apply'
  repaired = 0
  unrepairable = 0

  ExternalLink.where.not(url: [nil, '']).find_each do |link|
    link.url = link.url.strip.sub(/\A\((.*)\)\z/, '\1')
    link.validate

    if link.errors[:url].any?
      puts "INVALID ExternalLink #{link.id}: #{link.url_in_database.inspect}"
      unrepairable += 1
    elsif link.url_changed?
      puts "ExternalLink #{link.id}: #{link.url_in_database.inspect} -> #{link.url.inspect}"
      # update_column deliberately: the newsfeed shows links by updated_at, so touching it would
      # present old links as new
      link.update_column(:url, link.url) if apply
      repaired += 1
    end
  end

  puts apply ? "#{repaired} URLs repaired" : "#{repaired} URLs would be repaired (dry run; pass 'apply' to write)"
  puts "#{unrepairable} invalid URLs left for manual repair"
end

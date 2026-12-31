# frozen_string_literal: true

# uncomment for testing with time travel to the new year
# require 'active_support/testing/time_helpers'
# include ActiveSupport::Testing::TimeHelpers

desc 'Transition authorities and manifestations to public domain based on copyright expiration (death + 71 years)'
task :copyright_expiration, %i(execute output target_year) => :environment do |_task, args|
  # Default to dry-run mode unless --execute is passed
  execute_mode = args[:execute] == 'execute'
  # Allow output redirection for testing (defaults to $stdout)
  output = args[:output] || $stdout

  # travel_to(Time.zone.local(2026, 1, 1, 10, 0, 0)) do
  output.puts Time.current

  if execute_mode
    output.puts 'Running in EXECUTE mode - changes will be saved to database'
  else
    output.puts 'Running in DRY-RUN mode - no changes will be saved'
    output.puts 'To execute changes, run: rake copyright_expiration[execute]'
  end
  output.puts ''

  # Use provided target_year or calculate it (71 years ago from current year)
  current_year = Time.zone.today.year
  if args[:target_year].present?
    target_year = args[:target_year].to_i
    output.puts "Processing authorities who died in #{target_year} (explicitly specified)..."
  else
    target_year = current_year - 71
    output.puts "Processing authorities who died in #{target_year} (#{current_year} - 71 years)..."
  end
  output.puts ''

  # Statistics
  stats = {
    authorities_checked: 0,
    authorities_updated: 0,
    manifestations_checked: 0,
    manifestations_updated: 0
  }

  # Find the authorities of all people who died in the target year
  authorities = Person.find_each.filter_map do |person|
    person.authority if person.deathdate.present? && person.death_year.to_i == target_year
  end
  authority_ids = authorities.to_set(&:id)
  stats[:authorities_checked] = authorities.size

  # Each of the following steps is completed for all authorities before the next one starts, so that joint works of
  # authorities whose copyright expires together are treated the same whatever the processing order.

  # Step 1: mark the authorities as public domain
  authorities.each do |authority|
    if authority.intellectual_property_public_domain?
      output.puts "Authority '#{authority.name}' (ID: #{authority.id}) - already public_domain, skipping"
      next
    end

    output.puts "Authority '#{authority.name}' (ID: #{authority.id}) - died in #{target_year}"
    output.puts "  Current status: #{authority.intellectual_property}"
    output.puts '  Updating to: public_domain'

    if execute_mode
      Chewy.strategy(:atomic) do
        authority.update!(intellectual_property: :public_domain)
      end
      output.puts '  ✓ Updated'
    else
      output.puts '  [DRY-RUN] Would update'
    end
    stats[:authorities_updated] += 1
  end
  output.puts ''

  # In a dry run the authorities being processed are not updated, but should be treated as if they were
  all_public_domain = lambda do |manifestation|
    manifestation.involved_authorities.map(&:authority).uniq.all? do |auth|
      authority_ids.include?(auth.id) || auth.intellectual_property_public_domain?
    end
  end

  # Step 2: publish the authorities with their works. A joint work of several unpublished authorities is published
  # along with the last of them.
  if execute_mode
    authorities.each do |authority|
      output.puts "Publishing authority #{authority.name} (ID: #{authority.id})... "
      Chewy.strategy(:atomic) do
        unless authority.published?
          authority.publish! do |manifestation|
            all_public_domain.call(manifestation).tap do |publishable|
              next if publishable

              output.puts "  Not publishing '#{manifestation.title}' (ID: #{manifestation.id}) - " \
                          'other involved authorities are not public_domain'
            end
          end
        end
      end
      Rails.cache.delete("au_#{authority.id}_work_count")
      output.puts 'done.'
    end
    output.puts ''
  end

  # Step 3: mark the works as public domain, and publish those not published yet
  processed_expression_ids = Set.new # a joint work is found once for each of its authorities
  authorities.each do |authority|
    authority.manifestations.each do |manifestation|
      stats[:manifestations_checked] += 1

      # Only update if all authorities are public_domain
      next unless all_public_domain.call(manifestation)

      expression = manifestation.expression

      # Check if expression needs updating
      next if expression.intellectual_property_public_domain?
      next unless processed_expression_ids.add?(expression.id)

      output.puts "  Manifestation '#{manifestation.title}' (ID: #{manifestation.id})"
      output.puts "    Expression (ID: #{expression.id}) current status: #{expression.intellectual_property}"
      output.puts '    Updating expression to: public_domain'

      if execute_mode
        Chewy.strategy(:atomic) do
          expression.update!(intellectual_property: :public_domain)
          expression.manifestations.each do |m|
            next if m.published? || m.deprecated?

            if authority.co_authorities_published?(m)
              m.published!
            else
              output.puts "    Not publishing '#{m.title}' (ID: #{m.id}) - " \
                          'other authors or translators are unpublished'
            end
          end
        end
        output.puts '    ✓ Updated'
      else
        output.puts '    [DRY-RUN] Would update'
      end
      stats[:manifestations_updated] += 1
    end
  end
  output.puts ''

  Rails.cache.delete('newest_authors') # force cache refresh
  Rails.cache.delete('homepage_authors')

  # Print summary
  output.puts '=' * 80
  output.puts 'SUMMARY'
  output.puts '=' * 80
  output.puts "Mode: #{execute_mode ? 'EXECUTE' : 'DRY-RUN'}"
  output.puts "Target year: #{target_year}"
  output.puts ''
  output.puts 'Authorities:'
  output.puts "  Checked: #{stats[:authorities_checked]}"
  output.puts "  #{execute_mode ? 'Updated' : 'Would update'}: #{stats[:authorities_updated]}"
  output.puts ''
  output.puts 'Manifestations:'
  output.puts "  Checked: #{stats[:manifestations_checked]}"
  output.puts "  #{execute_mode ? 'Updated' : 'Would update'}: #{stats[:manifestations_updated]}"
  output.puts '=' * 80

  unless execute_mode
    output.puts ''
    output.puts 'This was a dry-run. To apply changes, run:'
    output.puts '  rake copyright_expiration[execute]'
    output.puts ''
    output.puts 'To specify a different year:'
    output.puts '  rake copyright_expiration[,,YYYY]  # dry-run for specific year'
    output.puts '  rake copyright_expiration[execute,,YYYY]  # execute for specific year'
  end
  # end
end

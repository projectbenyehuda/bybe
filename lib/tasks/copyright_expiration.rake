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

  # Find all people who died in the target year and are not yet public domain
  Person.find_each do |person|
    next if person.authority.nil?
    next if person.deathdate.blank?

    death_year = person.death_year.to_i
    next if death_year == 0 || death_year != target_year

    authority = person.authority
    stats[:authorities_checked] += 1

    # The authority itself counts as public domain: it is about to be updated (or would be, in a dry run)
    all_public_domain = lambda do |manifestation|
      manifestation.involved_authorities.map(&:authority).uniq.all? do |auth|
        auth.id == authority.id || auth.intellectual_property_public_domain?
      end
    end

    if execute_mode
      output.print "Publishing authority #{authority.name} (ID: #{authority.id})... "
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

    # Skip if already public domain
    if authority.intellectual_property_public_domain?
      output.puts "Authority '#{authority.name}' (ID: #{authority.id}) - already public_domain, skipping"
    else
      output.puts "Authority '#{authority.name}' (ID: #{authority.id}) - died in #{death_year}"
      output.puts "  Current status: #{authority.intellectual_property}"
      output.puts '  Updating to: public_domain'

      if execute_mode
        Chewy.strategy(:atomic) do
          authority.update!(intellectual_property: :public_domain)
        end
        stats[:authorities_updated] += 1
        output.puts '  ✓ Updated'
      else
        stats[:authorities_updated] += 1
        output.puts '  [DRY-RUN] Would update'
      end
    end

    # Now check manifestations involving this authority
    manifestations = authority.manifestations

    manifestations.each do |manifestation|
      stats[:manifestations_checked] += 1

      # Only update if all authorities are public_domain
      next unless all_public_domain.call(manifestation)

      expression = manifestation.expression

      # Check if expression needs updating
      next if expression.intellectual_property_public_domain?

      output.puts "  Manifestation '#{manifestation.title}' (ID: #{manifestation.id})"
      output.puts "    Expression (ID: #{expression.id}) current status: #{expression.intellectual_property}"
      output.puts '    Updating expression to: public_domain'

      if execute_mode
        Chewy.strategy(:atomic) do
          expression.update!(intellectual_property: :public_domain)
          expression.manifestations.each { |m| m.published! unless m.published? || m.deprecated? }
        end
        stats[:manifestations_updated] += 1
        output.puts '    ✓ Updated'
      else
        stats[:manifestations_updated] += 1
        output.puts '    [DRY-RUN] Would update'
      end
    end

    output.puts ''
  end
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

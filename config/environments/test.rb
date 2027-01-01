# The test environment is used exclusively to run your application's
# test suite. You never need to work with it otherwise. Remember that
# your test database is "scratch space" for the test suite and is wiped
# and recreated between test runs. Don't rely on the data there!

# Parallel spec processes (see bin/parallel_rspec) wipe the database they are pointed at, so refuse to boot
# unless it is this process's own test database.
if ENV.key?('TEST_ENV_NUMBER')
  expected_suffix = "test#{ENV['TEST_ENV_NUMBER']}"
  database = URI.parse(ENV.fetch('DATABASE_URL')).path.delete_prefix('/')
  unless database.end_with?(expected_suffix)
    raise "Parallel specs: database '#{database}' should end with '#{expected_suffix}'. " \
          'If you set DATABASE_URL in .env.test.local, append ${TEST_ENV_NUMBER} to it.'
  end
end

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # No code reloading in tests. With it on, every request a system or request spec makes checks
  # whether any app .rb file or view template changed, and if one did -- say, edited while a long
  # suite runs -- unloads every autoloaded constant. Classes already captured by the specs
  # (RSpec.describe Lexicon::Foo) are then stale, and their constant lookups raise NameError
  # (e.g. "uninitialized constant Lexicon::AttachImages::MigrateAttachment"), failing hundreds of
  # unrelated examples for the rest of the run. See RAILS_GOTCHAS.md.
  config.enable_reloading = false

  # Eager loading loads your entire application. When running a single test locally,
  # this is usually not necessary, and can slow down your test suite. However, it's
  # recommended that you enable it in continuous integration systems to ensure eager
  # loading is working properly before deploying your code.
  config.eager_load = ENV["CI"].present?

  # Configure public file server for tests with cache-control for performance.
  config.public_file_server.headers = { "cache-control" => "public, max-age=3600" }

  # In test environment we allow using of different locales (en for now) for non-hebrew speaking developers
  config.i18n.default_locale = ENV['BY_LANGUAGE']&.to_sym || :he

  # Show full error reports.
  config.consider_all_requests_local = true
  config.cache_store = :null_store

  # Render exception templates for rescuable exceptions and raise for other exceptions.
  config.action_dispatch.show_exceptions = :rescuable

  # Disable request forgery protection in test environment.
  config.action_controller.allow_forgery_protection = false

  # Store uploaded files on the local file system in a temporary directory.
  config.active_storage.service = :test

  # Tell Action Mailer not to deliver emails to the real world.
  # The :test delivery method accumulates sent emails in the
  # ActionMailer::Base.deliveries array.
  config.action_mailer.delivery_method = :test

  config.i18n.raise_on_missing_translations = true

  # Set host to be used by links generated in mailer templates.
  config.action_mailer.default_url_options = { host: "example.com" }

  # Print deprecation notices to the stderr.
  config.active_support.deprecation = :stderr

  # Raises error for missing translations.
  # config.i18n.raise_on_missing_translations = true

  # Annotate rendered view with file names.
  # config.action_view.annotate_rendered_view_with_filenames = true

  # Raise error when a before_action's only/except options reference missing actions.
  config.action_controller.raise_on_missing_callback_actions = true

  routes.default_url_options[:host] = 'localhost:3000'
  config.active_storage.service = :test
  config.active_job.queue_adapter = :test
end

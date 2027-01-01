# frozen_string_literal: true

ruby '3.4.13'

source 'https://rubygems.org'

gem 'actionview'
gem 'concurrent-ruby'
gem 'rails', '~> 8.1.4.1'
gem 'rails-i18n', '~> 8' # version should match major version of Rails
gem 'sass-rails', '~> 6.0.0'
gem 'sprockets', '~> 4.2.1'
gem 'solid_queue', '~> 1.4.0' # ActiveJobs backend and scheduler

gem 'damerau-levenshtein' # string distance
gem 'mysql2'
gem 'omniauth-google-oauth2'
gem 'rails-ujs'

gem 'active_data' # for *Search classes in Chewy
gem 'chewy', '~> 8.4.0' # for ElasticSearch 8.x
gem 'image_processing', '~> 2.0'
gem 'ruby-vips', '~> 2.0' # since image_processing 2.0, ruby-vips is a soft dependency so explicitly include it here.

gem 'jquery-slick-rails' # for carousel slider
gem 'property_sets', '>= 3.7.1' # for key/value properties per model; version 3.7.1 supports Ruby 3.0 per https://github.com/zendesk/property_sets/issues/85
gem 'rails-jquery-autocomplete', '>= 1.0.5' # for auto-completion
# gem "mini_magick", ">= 4.9.4" # now (Rails 6.1) required by image_processing
gem 'human_enum_name' # i18n for enums
gem 'marcel', '~> 1'
gem 'msgpack', '>= 1.7.0' # required by ActiveSupport:MessagePack
gem 'omniauth-rails_csrf_protection'
gem 'rack-cors', require: 'rack/cors'

gem 'aws-sdk-s3' # for Active Storage
gem 'diffy'
gem 'faraday-retry' # for retrying failed HTTP requests
gem 'ruby_llm', '~> 2.2'
gem 'schematist' # used to describe desired output format for LLM requests

gem 'simple_form', '~> 5.3.0'

gem 'kt-paperclip'

gem 'jbuilder', '~> 2.0' # for JSON APIs
gem 'sqlite3' # for dictionary imports
# gem 'rollbar' # error reporting. Airbrake replacement.

gem 'activerecord-session_store'
gem 'addressable' # used in application_helper
gem 'jquery-rails'
gem 'jquery-ui-rails'

# To use ActiveModel has_secure_password
# gem 'bcrypt-ruby', '~> 3.0.0'

gem 'client_side_validations'

gem 'ffi', '~> 1.17' # calls our C shim over libzim (see ext/zim_shim)
gem 'htmlentities'
gem 'kaminari'
gem 'nokogiri'

# new wrapper over Fletcher Penney's MultiMarkDown 6 (MMD 6)
gem 'rmultimarkdown'
gem 'yt' # for polling YouTube for new videos

gem 'gared', '>= 0.1.2' # https://gitlab.com/abartov/gared # for scraping bibliographic data from Hebrew sources
gem 'hebrew', '>= 0.2.1' # https://github.com/abartov/hebrew
# gem 'goldiloader'
gem 'haml'
# gem 'zoom', '~>0.4.1', :git => 'https://github.com/bricestacey/ruby-zoom.git' # for Z39.50 queries to libraries
gem 'docx', '~> 0.9.1' # for pre-processing DOCX files to preserve stanzas. Version locked until they fix https://github.com/ruby-docx/docx/issues/168
gem 'gepub' # for generating EPUBs
gem 'haml-rails'
gem 'pandoc-ruby' # for converting to DOCX
gem 'paper_trail' # for versioning entities
gem 'project-honeypot2', '>= 0.1.3' # for HTTP:BL service by Project Honeypot
gem 'responders' # for respond_to at controller level (in api_controller)
# gem 'forty_facets' # for faceted search
gem 'better_sjr' # ease debugging of server-side JS responses
# gem 'histogram' # for histograms in date filter
gem 'bootstrap4-datetime-picker-rails' # for date picker in filters
gem 'hebruby' # for Hebrew date handling
gem 'momentjs-rails' # for date picker in filters

gem 'ahoy_matey' # for recording events
gem 'blazer' # for exploring Ahoy events

gem 'grape', '~> 3.1.0'
gem 'grape-entity', '~> 1.0.4'
gem 'grape-swagger', '~> 2.2.0'
gem 'grape-swagger-entity', '~> 0.7.1'

gem 'puma'
gem 'rack-attack' # control misbehaving clients
gem 'rswag-api'
gem 'rswag-ui'

## these were used for some legacy HtmlDir VIAF lookup stuff. They have a huge RAM footprint (~160MB per process), so commented out until needed again.
# gem 'rdf' #, '~> 2.0.1'
# gem 'linkeddata' # for RDF etc.
# gem 'rdf-vocab' # for SKOS predefined vocab
# gem 'sparql-client'#, '~> 2.0.1'

gem 'sentry-rails'
gem 'sentry-ruby'
group :production do
  gem 'dalli'
  gem 'evil-seed', require: false # for seeding large databases without timeouts
end

group :test do
  gem 'faker', '~> 2.19.0'
  gem 'rails-controller-testing', '~> 1.0.5'
  gem 'rspec-sqlimit' # to limit number of SQL queries in tests https://github.com/nepalez/rspec-sqlimit
  gem 'simplecov', require: false
  gem 'turn', '0.8.2', require: false
  gem 'vcr'
  gem 'webmock'
end

group :development do
  gem 'active_record_query_trace'
  gem 'bcrypt_pbkdf'
  gem 'bullet' # for suggestions to add/remove eager loading
  gem 'debug'
  gem 'derailed_benchmarks'
  gem 'ed25519'
  gem 'haml_lint', '~> 0.68.0', require: false
  gem 'immigrant'
  gem 'listen'
  gem 'pronto'
  gem 'pronto-brakeman', require: false
  gem 'pronto-haml', require: false
  gem 'pronto-rubocop', require: false
  gem 'rails-erd' # for making ER diagrams
  gem 'rubocop', '1.79.1', require: false
  gem 'rubocop-factory_bot', require: false
  gem 'rubocop-rails', require: false
  gem 'rubocop-rspec', require: false
  gem 'ruby-lsp-rspec', require: false
  gem 'ruby-prof' # for profiling
  gem 'rvm1-capistrano3', require: false
  gem 'stackprof'
  gem 'web-console'
end

group :test, :development do
  gem 'dotenv-rails'
  gem 'brakeman'
  gem 'factory_bot_rails', '~> 6.2.0'
  gem 'observer' # for factory_bot, soon leaving stdlib
  # Use through bin/parallel_rspec. Not required, so that its parallel:* rake tasks stay unavailable: most of
  # them boot in development and would hand the development DATABASE_URL to the test processes.
  gem 'parallel_tests', require: false
  gem 'rspec-rails'
  gem 'spring', '4.2.1' # later version yields https://github.com/rails/spring/issues/734
  gem 'spring-commands-rspec'

  gem 'capybara' # for integration tests
  gem 'selenium-webdriver' # For system tests with a browser driver like Chrome/Firefox
end

# frozen_string_literal: true

require 'deployment_helpers'

prefix = case Rails.env
         when 'production'
           ENV['is_staging'] == 'true' ? 'staging' : nil
         when 'test'
           # Each parallel spec process gets its own prefix (test, test2, test3...). There must be no underscore
           # before the number: Chewy.massacre deletes "<prefix>_*", so "test_*" would also match "test_2_...".
           "test#{ENV.fetch('TEST_ENV_NUMBER', nil)}"
         end

unless DeploymentHelpers.assets_compilation?
  Chewy.settings = {
    host: ENV.fetch('ELASTICSEARCH_HOST'),
    prefix: prefix,
    delete_all_enabled: Rails.env.test? # to use Chewy.massacre in tests
  }
end

# Use :bypass as the root strategy so that ActiveJobs which don't
# explicitly set a Chewy strategy (e.g. ActiveStorage::AnalyzeJob) silently
# skip Elasticsearch indexing instead of raising UndefinedUpdateStrategy.
# Jobs that DO need indexing (e.g. Lexicon::IngestFile) wrap their work in
# Chewy.strategy(:atomic) themselves, which overrides this root.
Chewy.root_strategy = :bypass

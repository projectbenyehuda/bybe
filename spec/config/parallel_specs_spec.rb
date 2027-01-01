# frozen_string_literal: true

require 'rails_helper'
require 'open3'

# Isolation between the processes started by bin/parallel_rspec. These hold in a plain `rspec` run too,
# where TEST_ENV_NUMBER is not set.
RSpec.describe 'Parallel specs configuration' do # rubocop:disable RSpec/DescribeClass
  include TestHelpers

  let(:process_number) { ENV.fetch('TEST_ENV_NUMBER', '') }

  it 'gives the process its own database, Elasticsearch prefix and tagging lock' do
    expect(ActiveRecord::Base.connection_db_config.database).to end_with("test#{process_number}")
    # No underscore before the number, or Chewy.massacre of process 1 ("test_*") would match other processes
    expect(ManifestationsIndex.index_name).to eq("test#{process_number}_manifestations")
    expect(tagging_lock_path).to eq("/tmp/tagging#{process_number}.lock")
  end

  describe 'database guard' do
    # The port is unreachable, so a broken guard cannot harm a real database
    def boot(database)
      env = { 'RAILS_ENV' => 'test', 'TEST_ENV_NUMBER' => '2', 'DISABLE_SPRING' => '1',
              'DATABASE_URL' => "mysql2://user:password@127.0.0.1:1/#{database}" }
      Open3.capture2e(env, 'bin/rails', 'runner', 'puts :booted', chdir: Rails.root.to_s)
    end

    it "refuses to boot against a database that is not the process's own" do
      output, status = boot('bybe_dev')

      expect(status).not_to be_success
      expect(output).to include("database 'bybe_dev' should end with 'test2'")
    end
  end
end

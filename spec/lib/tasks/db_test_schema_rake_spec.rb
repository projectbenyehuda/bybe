# frozen_string_literal: true

require 'rails_helper'
require 'rake'

RSpec.describe 'db_test_schema.rake' do
  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?('db:test:prepare')
  end

  let(:connection) { ActiveRecord::Base.connection }
  let(:schema_file) do
    Tempfile.new(['schema', '.rb']).tap do |file|
      file.write('ActiveRecord::Base.connection.execute("SET @checks_during_load = @@foreign_key_checks")')
      file.flush
    end
  end

  after { schema_file.close! }

  it 'turns foreign key checks off only while the test schema is loading' do
    ActiveRecord::Tasks::DatabaseTasks.load_schema(ActiveRecord::Base.connection_db_config, :ruby, schema_file.path)

    expect(connection.select_value('SELECT @checks_during_load')).to eq(0)
    expect(connection.select_value('SELECT @@foreign_key_checks')).to eq(1)
  end
end

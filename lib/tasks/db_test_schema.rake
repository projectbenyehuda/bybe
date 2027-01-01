# frozen_string_literal: true

# Makes db:test:prepare, which rspec runs whenever db/schema.rb has changed, load the schema faster. With foreign
# key checks on, MySQL rebuilds the whole table for every foreign key added, even though all tables are empty.
# The checks are only off in the session loading the schema, not when specs run.
module FastTestSchemaLoad
  def load_schema(db_config, ...)
    return super unless db_config.env_name == 'test'

    migration_connection.disable_referential_integrity { super }
  end
end

ActiveRecord::Tasks::DatabaseTasks.singleton_class.prepend(FastTestSchemaLoad)

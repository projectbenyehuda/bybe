# frozen_string_literal: true

# Remembered browse filters (GH #48) are stored as JSON, which doesn't fit in 255 characters
class ChangeBaseUserPreferencesValueToText < ActiveRecord::Migration[8.1]
  def up
    change_column :base_user_preferences, :value, :text
  end

  def down
    # Remembered filters are disposable, and may be too long for the narrower column
    execute "DELETE FROM base_user_preferences WHERE name IN ('works_filters', 'authors_filters')"
    change_column :base_user_preferences, :value, :string
  end
end

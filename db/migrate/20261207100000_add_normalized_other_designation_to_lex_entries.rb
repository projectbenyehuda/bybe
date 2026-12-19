# frozen_string_literal: true

# The public lexicon list's name filter compares against normalized forms (see
# Lexicon::NormalizeSearchText); this holds the normalized counterpart of other_designation so
# entries are found by their alternative names too (GH #1852).
class AddNormalizedOtherDesignationToLexEntries < ActiveRecord::Migration[8.1]
  # Lightweight model, so the backfill doesn't depend on LexEntry's callbacks or index updates
  class MigrationLexEntry < ApplicationRecord
    self.table_name = 'lex_entries'
  end

  def up
    add_column :lex_entries, :normalized_other_designation, :string, limit: 1024

    MigrationLexEntry.where.not(other_designation: [nil, '']).find_each do |entry|
      entry.update_column(:normalized_other_designation,
                          Lexicon::NormalizeSearchText.call(entry.other_designation))
    end
  end

  def down
    remove_column :lex_entries, :normalized_other_designation
  end
end

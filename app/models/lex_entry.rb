# frozen_string_literal: true

# Lexicon Entry (Person, Publication, etc.)
class LexEntry < ApplicationRecord
  include SortedTitle
  include DownloadLink
  include Lockable

  has_one :lex_file, dependent: :nullify

  # this can be LexPerson or LexPublication (or...?)
  # TODO: make relation mandatory after all PHP files will be migrated
  belongs_to :lex_item, polymorphic: true, optional: true, dependent: :destroy, inverse_of: :entry

  has_many :linked_people,
           class_name: 'LexLinkedPerson',
           inverse_of: :person_entry,
           dependent: :nullify

  # Statuses related to migration process
  MIGRATION_STATUSES = %w(raw migrating error verifying verified escalated).freeze

  # Statuses in which the legacy file has not (yet) been successfully ingested: either
  # untouched, in flight, or failed. Everything else means the ingestion completed, whatever
  # the entry's subsequent editorial state.
  UNINGESTED_STATUSES = %w(raw migrating error).freeze

  enum :status, {
    draft: 0,       # entry created but not ready for public access
    published: 1,   # entry approved for public access
    deprecated: 2,  # entry deprecated (maybe superseded by another entry)
    raw: 101,       # migration not done
    migrating: 102, # async migration in progress
    error: 103,     # error during migration
    verifying: 104, # under verification review
    verified: 105,  # verification complete, ready for publishing
    escalated: 106  # escalated for further review due to some problem
  }, prefix: true

  has_many_attached :attachments # attachments referenced by link or image on the entry page
  has_many :legacy_links, class_name: 'LexLegacyLink', dependent: :destroy, inverse_of: :lex_entry

  validates :title, :sort_title, :status, presence: true

  # Statuses in which an entry is still part of the migration verification workflow
  VERIFICATION_STATUSES = %i(draft verifying error escalated).freeze

  # Scopes for verification queue
  scope :needs_verification, -> { where(status: VERIFICATION_STATUSES) }
  scope :in_verification, -> { where(status: :verifying) }

  # Main entries are shown in /lex; secondary entries (main: false) are only
  # reachable via internal links from another entry.
  scope :main, -> { where(main: true) }

  # The entries the public lexicon index lists, and the ones a visitor can actually reach:
  # published entries, plus entries whose migration has not completed -- those are still served,
  # by redirecting to their legacy PHP file. Draft and deprecated entries are editor-only.
  scope :publicly_listed, -> { main.where(status: MIGRATION_STATUSES + %w(published)) }

  # SQL counterpart of `#entry_type == :person`: entries backed by a LexPerson item, plus entries
  # still awaiting ingestion -- no lex_item yet -- whose legacy file is a person file. The
  # lex_item_type IS NULL half matters: #entry_type only consults the file when the column is
  # unset, so an entry carrying a LexPublication is a publication whatever its file says.
  scope :person_type, lambda {
    left_joins(:lex_file)
      .where(lex_item_type: 'LexPerson')
      .or(
        LexEntry.left_joins(:lex_file)
                .where(lex_item_type: nil, lex_files: { entrytype: LexFile.entrytypes[:person] })
      )
  }

  update_index('lex_entries') { self }
  update_index('lex_entries_autocomplete') { self }

  # The form the lexicon's name filters compare against, kept in step with the title it derives
  # from. before_save rather than before_validation, so that SortedTitle has already stripped
  # the stray nbsps that arrive with bibliographic data.
  before_save :update_normalized_title, if: :title_changed?
  # Likewise for the alternative names, which the same filters search alongside the title
  before_save :update_normalized_other_designation, if: :other_designation_changed?

  # Returns the entry type for autocomplete and display purposes.
  # Returns :person if the entry is backed by a LexPerson item or a person-type LexFile.
  # Returns :publication if the entry is backed by a LexPublication item or a text-type LexFile.
  # Decided from the lex_item_type column rather than from the lex_item record itself, so that
  # callers rendering a list of entries do not pay a query per row to load the polymorphic
  # association; only entries still awaiting ingestion fall back to their lex_file.
  def entry_type
    case lex_item_type
    when 'LexPerson'
      :person
    when 'LexPublication'
      :publication
    when nil
      return :person if lex_file&.entrytype_person?

      :publication if lex_file&.entrytype_text?
    end
  end

  # Person entries are titled given-name first, optionally followed by life years —
  # "תלמה אדמון (1949)". Bibliographies list authors surname first, which is the form the
  # legacy lexicon stored in LexCitationAuthor#name ("אדמון, תלמה"); this derives the same
  # form for authors that carry no name of their own, so migrated and manually added
  # citation authors display alike.
  # Titles of non-person entries are returned untouched. A title with only one word left to
  # it has no surname to move, so it comes back with just the life years stripped.
  def surname_first_title
    return title unless entry_type == :person

    # a trailing parenthetical containing a digit is life years, not part of the name
    name = title.sub(/\s*[(\[][^)\]]*\d[^)\]]*[)\]]\z/, '').strip
    name = title if name.blank?

    parts = name.split(/\s+/)
    return name if parts.size < 2

    "#{parts.pop}, #{parts.join(' ')}"
  end

  # Instance-level counterpart of the needs_verification scope: is this entry still
  # going through migration verification (as opposed to published/deprecated)?
  def needs_verification?
    VERIFICATION_STATUSES.include?(status.to_sym)
  end

  # returns link to page representing this entry in old lexicon system
  # TODO: remove after migration is complete
  def old_lexicon_url
    return nil unless lex_file

    "#{Lexicon::OLD_LEXICON_URL}/#{lex_file.fname}"
  end

  # Returns the attachment selected as the profile image, or nil if none selected
  def profile_image
    return nil unless profile_image_id

    attachments.find_by(id: profile_image_id)
  end

  # Whether a (re-)migration can be launched for this entry. This is the single source of
  # truth for redo eligibility, used by Lexicon::FilesController#redo_migration and the
  # verification queue. A lex_file is required to re-run ingestion.
  def redo_migration_eligible?
    lex_file.present? && (status_draft? || status_verifying? || status_escalated?)
  end

  # A published entry may also be re-migrated, but that is a rare and thoroughly destructive
  # operation: everything editors added or corrected since the original migration is lost.
  # The entry is reset to `raw` and then set to `migrating`, disappearing from the public
  # site until it is verified and published again. Deliberately kept apart from
  # #redo_migration_eligible? so that the routine verification-queue redo never picks up
  # published entries; only the files queue offers this, behind its own confirmation.
  def redo_migration_allowed?
    redo_migration_eligible? || (lex_file.present? && status_published?)
  end

  # Should be called if we want to re-ingest the lex file
  def reset_ingestion!
    return if lex_file.nil? # Should not be called for entries without lex_file

    Chewy.strategy(:atomic) do
      lex_item&.destroy!
      legacy_links.each(&:destroy!)
      attachments.purge
      status_raw!
      lex_file.update!(error_message: nil)
    end
  end

  # Returns the latest updated_at across the entry, its lex_item (LexPerson/LexPublication),
  # lex_item citations and works (LexPerson only), and lex_item links.
  # As a side effect, if the computed date is more than 24 hours later than updated_at,
  # silently syncs updated_at so list views eventually reflect the real last change.
  def last_content_update
    timestamps = [updated_at, lex_item&.updated_at]

    if lex_item.is_a?(LexPerson)
      timestamps << lex_item.citations.maximum(:updated_at)
      timestamps << lex_item.works.maximum(:updated_at)
    end

    timestamps << lex_item&.links&.maximum(:updated_at)

    max = timestamps.compact.max
    update_column(:updated_at, max) if max > updated_at + 24.hours
    max
  end

  def self.cached_count
    Rails.cache.fetch('lex_entry_count', expires_in: 24.hours) do
      LexEntry.count
    end
  end

  # Number shown in the site menu next to the lexicon link. Counts every entry a visitor can
  # reach, not just the migrated ones -- unmigrated entries are served from the legacy PHP files.
  def self.cached_public_count
    Rails.cache.fetch('lex_entry_public_count', expires_in: 24.hours) do
      publicly_listed.count
    end
  end

  # Initialize verification progress for this entry
  def start_verification!(user_email)
    update!(
      status: :verifying,
      verification_progress: {
        verified_by: user_email,
        started_at: Time.current.iso8601,
        last_updated_at: Time.current.iso8601,
        checklist: build_checklist,
        overall_notes: '',
        ready_for_publish: false
      }
    )
  end

  # Calculate verification percentage (0-100)
  def verification_percentage
    return 0 if verification_progress.blank? || verification_progress == {}

    checklist = verification_progress['checklist'] || {}
    total = 0
    verified = 0

    # Count top-level items (excluding collections)
    %w(title life_years bio description toc az_navbar citation_subjects
       external_identifiers attachments date_of_manual_update).each do |key|
      next unless checklist[key]

      total += 1
      verified += 1 if checklist[key]['verified']
    end

    # Count collection items (citations/מראי מקום, links, works)
    %w(citations links works).each do |collection|
      next unless checklist[collection]&.dig('items')

      items = checklist[collection]['items']
      total += items.size
      verified += items.count { |_k, v| v['verified'] }
    end

    return 0 if total.zero?

    ((verified.to_f / total) * 100).round
  end

  # Check if all verification items are complete
  def verification_complete?
    verification_percentage == 100
  end

  # Mark entry as verified (only if verification is complete).
  # If the entry belongs to a LexPerson linked to an Authority, the Authority's names are merged
  # into this entry's other_designation (see #import_authority_designations!).
  def mark_verified!
    raise 'Verification not complete' unless verification_complete?

    self.other_designation = merged_authority_designations(lex_item.authority) if lex_item.is_a?(LexPerson)

    update!(
      status: :published,
      verification_progress: verification_progress.merge(
        'ready_for_publish' => true,
        'completed_at' => Time.current.iso8601
      )
    )
  end

  # Merges the names a linked Authority is known by -- its name and its other_designation -- into
  # this entry's other_designation, so the entry is found by them too (GH #1852). Names the entry
  # already carries, including its own title, are not repeated, and the editor's own names are kept.
  # Names that would overflow the column are dropped rather than failing the save.
  def import_authority_designations!(authority)
    return if authority.nil?

    merged = merged_authority_designations(authority)
    update!(other_designation: merged) unless merged == other_designation
  end

  # Update a specific checklist item
  def update_checklist_item(path, verified, notes = '')
    with_lock do
      progress = verification_progress.deep_dup
      checklist = progress['checklist']

      # Navigate to nested key and update
      keys = path.split('.')

      if keys.length > 1
        # For nested paths like "works.items.123", navigate to parent and update child
        parent_keys = keys[0..-2]
        last_key = keys.last

        # Navigate to the parent hash, ensuring it exists
        target = checklist
        parent_keys.each do |key|
          target[key] ||= {}
          target = target[key]
        end

        # Set the value on the target
        target[last_key] = { 'verified' => verified, 'notes' => notes }
      else
        # For top-level paths like "title"
        checklist[keys.first] = { 'verified' => verified, 'notes' => notes }
      end

      # Auto-verify parent collections when all items are verified
      auto_verify_collections!(checklist)

      progress['last_updated_at'] = Time.current.iso8601
      update!(verification_progress: progress)
    end
  end

  # Add a single work to the verification checklist (called synchronously when a work is created)
  def add_work_to_checklist!(work_id)
    return unless lex_item_type == 'LexPerson'

    with_lock do
      return if verification_progress.blank?

      progress = verification_progress.deep_dup
      checklist = progress['checklist']
      return unless checklist&.dig('works')

      checklist['works']['items'] ||= {}
      checklist['works']['items'][work_id.to_s] ||= { 'verified' => false, 'notes' => '' }
      auto_verify_collections!(checklist)
      progress['last_updated_at'] = Time.current.iso8601
      update!(verification_progress: progress)
    end
  end

  # Remove a single work from the verification checklist (called synchronously when a work is destroyed)
  def remove_work_from_checklist!(work_id)
    return unless lex_item_type == 'LexPerson'

    remove_collection_item_from_checklist!('works', work_id, auto_verify_when_empty: true)
  end

  # Remove a single link from the verification checklist (called synchronously when a link is destroyed),
  # so the deleted link stops counting towards the section's verified/total tally.
  def remove_link_from_checklist!(link_id)
    remove_collection_item_from_checklist!('links', link_id)
  end

  # Remove a single citation from the verification checklist (called synchronously when a citation is
  # destroyed), so the deleted citation stops counting towards the section's verified/total tally.
  def remove_citation_from_checklist!(citation_id)
    return unless lex_item_type == 'LexPerson'

    remove_collection_item_from_checklist!('citations', citation_id)
  end

  # Mark all works as verified (called when marking entire works section as verified)
  def mark_all_works_verified!(notes = '')
    return unless lex_item_type == 'LexPerson'

    with_lock do
      return if verification_progress.blank?

      progress = verification_progress.deep_dup
      checklist = progress['checklist']
      return unless checklist && checklist['works']

      # Get all current work IDs from database
      works = lex_item&.works
      work_ids = works ? works.pluck(:id).map(&:to_s) : []

      # Mark each individual work as verified
      work_ids.each do |work_id|
        checklist['works']['items'] ||= {}
        checklist['works']['items'][work_id] = { 'verified' => true, 'notes' => notes }
      end

      # Mark the works section itself as verified
      checklist['works']['verified'] = true
      checklist['works']['notes'] = notes

      progress['last_updated_at'] = Time.current.iso8601
      update!(verification_progress: progress)
    end
  end

  # The citation-headings section may only be marked verified once the editor has actually looked
  # at the auto-match proposals — the whole point of the section is that a heading left unresolved
  # hides its citations from the public work page. An entry with no heading left to resolve has
  # nothing to look at, so it is verifiable straight away.
  def citation_subjects_verifiable?
    return true unless lex_item.is_a?(LexPerson) && lex_item.unresolved_citation_subjects?

    verification_progress&.dig('citation_subjects_auto_match_opened') == true
  end

  # Records that the citation-headings auto-match modal has been opened at least once. Kept beside
  # the checklist rather than inside it: update_checklist_item replaces a section's hash wholesale,
  # which would drop the flag the moment the section is verified.
  def mark_citation_subjects_auto_match_opened!
    return if verification_progress.blank? || verification_progress['citation_subjects_auto_match_opened']

    with_lock do
      progress = verification_progress.deep_dup
      progress['citation_subjects_auto_match_opened'] = true
      progress['last_updated_at'] = Time.current.iso8601
      update!(verification_progress: progress)
    end
  end

  private

  def update_normalized_title
    self.normalized_title = Lexicon::NormalizeSearchText.call(title)
  end

  def update_normalized_other_designation
    self.normalized_other_designation = Lexicon::NormalizeSearchText.call(other_designation)
  end

  # The entry's other_designation with the Authority's names appended, or unchanged when there is
  # no authority or nothing new to add.
  def merged_authority_designations(authority)
    return other_designation if authority.nil?

    existing = split_designations(other_designation)
    known = (existing + [title]).map { |name| Lexicon::NormalizeSearchText.call(name) }

    merged = existing.dup
    ([authority.name] + split_designations(authority.other_designation)).each do |name|
      normalized = Lexicon::NormalizeSearchText.call(name)
      next if normalized.blank? || known.include?(normalized)

      candidate = (merged + [name]).join('; ')
      next if candidate.length > other_designation_max_length

      merged << name
      known << normalized
    end

    merged == existing ? other_designation : merged.join('; ')
  end

  # Read from the column itself, so the fit check cannot drift from the schema
  def other_designation_max_length
    self.class.columns_hash['other_designation'].limit
  end

  def split_designations(str)
    str.to_s.split(';').map(&:strip).compact_blank
  end

  # Drop one item from a collection section of the checklist. `auto_verify_when_empty` controls what
  # happens once the section runs dry: works re-derive their verified flag from the database (so an
  # emptied works section correctly becomes unverified), while citations and links keep whatever
  # verified state they had — an empty section can legitimately be marked verified by hand.
  def remove_collection_item_from_checklist!(collection, item_id, auto_verify_when_empty: false)
    with_lock do
      return if verification_progress.blank?

      progress = verification_progress.deep_dup
      checklist = progress['checklist']
      return unless checklist&.dig(collection, 'items')&.key?(item_id.to_s)

      checklist[collection]['items'].delete(item_id.to_s)
      auto_verify_collections!(checklist) if auto_verify_when_empty || checklist[collection]['items'].any?
      progress['last_updated_at'] = Time.current.iso8601
      update!(verification_progress: progress)
    end
  end

  # Auto-verify collection sections when all items are verified
  def auto_verify_collections!(checklist)
    %w(citations links works).each do |collection|
      next unless checklist[collection]&.dig('items')

      items = checklist[collection]['items']

      # Special handling for works: verify against actual database records
      if collection == 'works' && lex_item_type == 'LexPerson'
        works = lex_item&.works
        actual_work_ids = works ? works.pluck(:id).map(&:to_s) : []

        # Only mark as verified if:
        # 1. We have works in the database
        # 2. All database works have corresponding checklist items
        # 3. All those checklist items are verified
        if actual_work_ids.any?
          all_verified = actual_work_ids.all? do |work_id|
            items[work_id].is_a?(Hash) && items[work_id]['verified'] == true
          end
          checklist[collection]['verified'] = all_verified
        else
          checklist[collection]['verified'] = false
        end
      else
        # For other collections (citations, links), use the simpler check
        checklist[collection]['verified'] =
          items.any? &&
          items.values.all? { |v| v.is_a?(Hash) && v['verified'] == true }
      end
    end
  end

  # Build initial checklist based on item type
  def build_checklist
    checklist = {}

    case lex_item_type
    when 'LexPerson'
      checklist['title'] = { 'verified' => false, 'notes' => '' }
      checklist['life_years'] = { 'verified' => false, 'notes' => '' }
      checklist['bio'] = { 'verified' => false, 'notes' => '' }

      # Works (יצירות)
      work_items = if lex_item&.works&.any?
                     lex_item.works.each_with_object({}) do |work, hash|
                       hash[work.id.to_s] = { 'verified' => false, 'notes' => '' }
                     end
                   else
                     {}
                   end
      checklist['works'] = { 'verified' => false, 'items' => work_items }

      # Citations (מראי מקום)
      citation_items = if lex_item&.citations&.any?
                         lex_item.citations.each_with_object({}) do |cit, hash|
                           hash[cit.id.to_s] = { 'verified' => false, 'notes' => '' }
                         end
                       else
                         {}
                       end
      checklist['citations'] = { 'verified' => false, 'items' => citation_items }

      # Citation subject headings (מראי מקום: כותרות) — matching each legacy heading to the work
      # it names, so its citations reach that work's public citations card.
      checklist['citation_subjects'] = { 'verified' => false, 'notes' => '' }

    when 'LexPublication'
      checklist['title'] = { 'verified' => false, 'notes' => '' }
      checklist['description'] = { 'verified' => false, 'notes' => '' }
      checklist['toc'] = { 'verified' => false, 'notes' => '' }
      checklist['az_navbar'] = { 'verified' => false, 'notes' => '' }
    end

    # External Identifiers (common to both)
    checklist['external_identifiers'] = { 'verified' => false, 'notes' => '' }

    # Links (common to both)
    link_items = if lex_item&.links&.any?
                   lex_item.links.each_with_object({}) do |link, hash|
                     hash[link.id.to_s] = { 'verified' => false, 'notes' => '' }
                   end
                 else
                   {}
                 end
    checklist['links'] = { 'verified' => false, 'items' => link_items }

    # Attachments
    checklist['attachments'] = { 'verified' => false, 'notes' => '' }

    # Date of manual update (common to both)
    checklist['date_of_manual_update'] = { 'verified' => false, 'notes' => '' }

    checklist
  end
end

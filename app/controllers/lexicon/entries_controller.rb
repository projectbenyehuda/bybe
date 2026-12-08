# frozen_string_literal: true

module Lexicon
  # Controller to render list of all Lexicon entries
  class EntriesController < ApplicationController
    include LockLexEntryConcern

    before_action except: %i(show list) do |c|
      c.require_editor('edit_lexicon')
    end
    before_action :set_lex_entry, only: %i(show edit update destroy unlock)

    before_action :try_to_lock_record, only: %i(edit update destroy)

    layout 'lexicon_backend', except: %i(show list)

    # Common names match many entries (a person's name also titles the collections of their work),
    # so the menu scrolls through up to this many suggestions rather than cutting off at a handful.
    AUTOCOMPLETE_LIMIT = 500

    # Matches alternative names as well as titles, but always suggests an entry under its title
    def autocomplete
      filter = { term: { entry_type: params[:entry_type] } } if params[:entry_type].present?
      items = ElasticsearchAutocomplete.call(
        params[:term],
        LexEntriesAutocompleteIndex,
        %i(title other_designation),
        filter: filter,
        limit: AUTOCOMPLETE_LIMIT
      )
      render json: autocomplete_json(sort_autocomplete_items(items))
    end

    # GET /lex_entries or /lex_entries.json
    def index
      scope = LexEntry.where.not(lex_item: nil).includes(:lex_item)

      # Filter by status if provided
      scope = scope.where(status: params[:status]) if params[:status].present?

      # Filter by title substring if provided (ignoring case, punctuation and pointing)
      scope = filter_by_name(scope, params[:title]) if params[:title].present?

      # Separate currently-locked entries into their own sections (mine vs. others') and exclude
      # them from the main paginated list to avoid showing the same entry twice.
      locked_scope = scope.where('locked_at > ?', LexEntry::LOCK_TIMEOUT_IN_SECONDS.seconds.ago)
                          .includes(:locked_by_user)
      @my_locked_entries = locked_scope.where(locked_by_user: current_user)
      @locked_by_others_entries = locked_scope.where.not(locked_by_user: current_user)

      @lex_entries = scope.where.not(id: locked_scope.select(:id)).page(params[:page])
    end

    # Public listing of lexicon entries with filtering and sorting
    # Available to all users (including non-logged-in)
    def list
      @page_title = "#{t('.page_title')} - #{t(:project_ben_yehuda)}"
      @pagetype = :lex_entries
      @header_partial = 'lexicon/entries/list_top'

      # Handle sorting
      @sort = params[:sort_by].presence || 'alphabetical_asc'

      # Extract filter parameters
      @name_filter = params[:name_filter].to_s.strip
      @genders = Array(params[:ckb_genders]).compact_blank
      @birth_year_from = params[:birth_year_from].to_i if params[:birth_year_from].present?
      @birth_year_to = params[:birth_year_to].to_i if params[:birth_year_to].present?
      @death_year_from = params[:death_year_from].to_i if params[:death_year_from].present?
      @death_year_to = params[:death_year_to].to_i if params[:death_year_to].present?

      # Determine if person-specific filters are active
      @person_filters_active = @genders.any? || @birth_year_from.present? || @birth_year_to.present? ||
                               @death_year_from.present? || @death_year_to.present?

      # Start with base scope: published entries plus not-completed migrations (which get
      # redirected to the old site); see LexEntry.publicly_listed.
      @lex_entries = LexEntry.publicly_listed.includes(:lex_item)

      # Calculate gender facets (before applying gender filter)
      @gender_facet = calculate_gender_facets

      # Apply filters
      @lex_entries = apply_filters(@lex_entries)

      # Build @filters array for pills
      @filters = build_filter_pills

      # Apply sorting
      @lex_entries = apply_sorting(@lex_entries)

      # Paginate
      @lex_entries = @lex_entries.page(params[:page])
      @total = @lex_entries.total_count

      # Respond to AJAX
      respond_to do |format|
        format.html
        format.js
      end
    end

    def show
      # If we've not yet migrated this entry and user is not a lexicon editor, redirect to old site
      # Lexicon editors are allowed to view migrated but not-yet-published entries on the new site
      if LexEntry::MIGRATION_STATUSES.include?(@lex_entry.status) &&
         !(@lex_entry.lex_item.present? && current_user&.editor? && current_user.has_bit?('edit_lexicon'))
        old_path = @lex_entry.old_lexicon_url
        if old_path.present?
          redirect_to old_path, allow_other_host: true
          return
        end
      end

      @header_partial = 'lexicon/entries/entry_top'
      @page_title = "#{@lex_entry.title} - #{t(:project_ben_yehuda)}"
      @pagetype = :lex_entry

      return if @lex_entry.status_published?

      require_editor('edit_lexicon')
    end

    def edit
      @edit_properties_path = if @lex_entry.lex_item.is_a?(LexPerson)
                                edit_lexicon_person_path(@lex_entry.lex_item)
                              elsif @lex_entry.lex_item.is_a?(LexPublication)
                                edit_lexicon_publication_path(@lex_entry.lex_item)
                              else
                                raise "Unexpected lex_entry type: #{@lex_entry.lex_item.class}"
                              end

      @tab = params[:tab] || 'properties'
    end

    def update
      # Chewy's root strategy is :bypass (see config/initializers/chewy.rb), so without this
      # the lex_entries / lex_entries_autocomplete docs never pick up the new title.
      Chewy.strategy(:atomic) do
        if @lex_entry.update(lex_entry_params)
          render json: { success: true, status: @lex_entry.status }
        else
          render json: { success: false, errors: @lex_entry.errors.full_messages }, status: :unprocessable_content
        end
      end
    end

    def destroy
      # Chewy's root strategy is :bypass (see config/initializers/chewy.rb), so without this
      # the lex_entries / lex_entries_autocomplete docs are never removed, leaving stale
      # autocomplete suggestions for entries that no longer exist. See by-0ys.
      Chewy.strategy(:atomic) do
        @lex_entry.destroy
      end
      redirect_to lexicon_entries_url, alert: t('.success')
    end

    # PATCH /lex/entries/:id/unlock
    # Lets an editor deliberately release a lock they hold on an entry.
    # Redirects back to the originating page (entries admin index or files queue).
    def unlock
      if @lex_entry.locked_by_user == current_user
        @lex_entry.release_lock!
        redirect_back_or_to lexicon_entries_url, notice: t('.success')
      else
        redirect_back_or_to lexicon_entries_url, alert: t('.not_locked_by_you')
      end
    end

    private

    # Several entries can share a title (e.g. a person and a book both named "נתן אלתרמן"), so the
    # suggestion menu appends the entry type: "נתן אלתרמן (אדם)". Only the label carries the type —
    # the value inserted into the field stays the bare title, since callers such as the citation
    # author and linked person forms store it verbatim as the displayed name.
    def autocomplete_json(items)
      json_for_autocomplete(items, :title, [:entry_type]).each do |item|
        entry_type = item.delete(:entry_type)
        item[:label] = "#{item[:label]} (#{t("lexicon.entry_types.#{entry_type}")})" if entry_type.present?
      end
    end

    # People first, since linking to a person is by far the most common case, then everything else;
    # alphabetical within each group, ignoring pointing and punctuation.
    def sort_autocomplete_items(items)
      items.sort_by do |item|
        [item.entry_type == 'person' ? 0 : 1, Lexicon::NormalizeSearchText.call(item.title.to_s), item.title.to_s]
      end
    end

    # Use callbacks to share common setup or constraints between actions.
    def set_lex_entry
      @lex_entry = LexEntry.find(params[:id])
    end

    # Only allow a list of trusted parameters through.
    def lex_entry_params
      params.expect(lex_entry: %i(title status lex_person_id lex_publication_id))
    end

    # Matches against the normalized title and alternative names rather than the raw text, so
    # that a visitor who types "בן ציון בן משה", "אמונה אלון" or "כץ" finds "בן־ציון בן־משה",
    # "אמונה אֵלון" and "כ״ץ" without having to reproduce their punctuation or pointing. Normalizing the filter
    # the same way keeps it working for a visitor who does type them.
    #
    # A query made of nothing but marks the normalizer strips ("־", "״") comes back empty, and
    # an empty LIKE pattern would match every entry -- the opposite of what whoever typed it
    # asked for -- so such a query matches nothing instead.
    def filter_by_name(scope, query)
      normalized = Lexicon::NormalizeSearchText.call(query)
      return scope.none if normalized.blank?

      pattern = "%#{normalized}%"
      scope.where('lex_entries.normalized_title LIKE ? OR lex_entries.normalized_other_designation LIKE ?',
                  pattern, pattern)
    end

    def apply_filters(scope)
      # Name substring filter
      scope = filter_by_name(scope, @name_filter) if @name_filter.present?

      # If person filters active, only show LexPerson entries
      if @person_filters_active
        scope = scope.where(lex_item_type: 'LexPerson')
        scope = scope.joins('INNER JOIN lex_people ON lex_entries.lex_item_id = lex_people.id')
      end

      # Gender filter (person-specific)
      if @genders.any?
        # Convert gender strings to enum integer values
        gender_values = @genders.map { |g| LexPerson.genders[g] }.compact
        scope = scope.where('lex_people.gender IN (?)', gender_values) if gender_values.any?
      end

      # Birth year range filter (person-specific)
      if @birth_year_from.present? || @birth_year_to.present?
        scope = scope.where('lex_people.birthdate IS NOT NULL')
        if @birth_year_from.present?
          scope = scope.where('CAST(SUBSTRING(lex_people.birthdate, 1, 4) AS SIGNED) >= ?', @birth_year_from)
        end
        if @birth_year_to.present?
          scope = scope.where('CAST(SUBSTRING(lex_people.birthdate, 1, 4) AS SIGNED) <= ?', @birth_year_to)
        end
      end

      # Death year range filter (person-specific)
      if @death_year_from.present? || @death_year_to.present?
        scope = scope.where('lex_people.deathdate IS NOT NULL')
        if @death_year_from.present?
          scope = scope.where('CAST(SUBSTRING(lex_people.deathdate, 1, 4) AS SIGNED) >= ?', @death_year_from)
        end
        if @death_year_to.present?
          scope = scope.where('CAST(SUBSTRING(lex_people.deathdate, 1, 4) AS SIGNED) <= ?', @death_year_to)
        end
      end

      scope
    end

    def apply_sorting(scope)
      # For date-based sorting, ensure we have the JOIN if not already added
      needs_join = @sort.include?('year') && !@person_filters_active

      if needs_join
        scope = scope.joins("LEFT JOIN lex_people ON lex_entries.lex_item_type = 'LexPerson' " \
                            'AND lex_entries.lex_item_id = lex_people.id')
      end

      case @sort
      when 'alphabetical_asc'
        scope.order('lex_entries.sort_title ASC')
      when 'alphabetical_desc'
        scope.order('lex_entries.sort_title DESC')
      when 'birth_year_asc'
        scope.order(Arel.sql('CASE WHEN lex_people.birthdate IS NULL THEN 1 ELSE 0 END, lex_people.birthdate ASC'))
      when 'birth_year_desc'
        scope.order(Arel.sql('CASE WHEN lex_people.birthdate IS NULL THEN 1 ELSE 0 END, lex_people.birthdate DESC'))
      when 'death_year_asc'
        scope.order(Arel.sql('CASE WHEN lex_people.deathdate IS NULL THEN 1 ELSE 0 END, lex_people.deathdate ASC'))
      when 'death_year_desc'
        scope.order(Arel.sql('CASE WHEN lex_people.deathdate IS NULL THEN 1 ELSE 0 END, lex_people.deathdate DESC'))
      else
        scope.order('lex_entries.title ASC')
      end
    end

    def build_filter_pills
      filters = []

      if @name_filter.present?
        filters << [t('lexicon.entries.list.filters.name_contains', name: @name_filter), 'name_filter', :text]
      end

      @genders.each do |gender|
        filters << [t("lexicon.entries.list.filters.gender_#{gender}"), "ckb_genders_#{gender}", :checkbox]
      end

      if @birth_year_from.present?
        filters << [t('lexicon.entries.list.filters.birth_from', year: @birth_year_from), 'birth_year_from', :text]
      end

      if @birth_year_to.present?
        filters << [t('lexicon.entries.list.filters.birth_to', year: @birth_year_to), 'birth_year_to', :text]
      end

      if @death_year_from.present?
        filters << [t('lexicon.entries.list.filters.death_from', year: @death_year_from), 'death_year_from', :text]
      end

      if @death_year_to.present?
        filters << [t('lexicon.entries.list.filters.death_to', year: @death_year_to), 'death_year_to', :text]
      end

      filters
    end

    def calculate_gender_facets
      # Build a scope with all filters EXCEPT gender
      scope = LexEntry.where.not(lex_item: nil).where(status: :published)
                      .where(lex_item_type: 'LexPerson')
                      .joins('INNER JOIN lex_people ON lex_entries.lex_item_id = lex_people.id')

      # Apply name filter
      scope = filter_by_name(scope, @name_filter) if @name_filter.present?

      # Apply birth year filters
      if @birth_year_from.present? || @birth_year_to.present?
        scope = scope.where('lex_people.birthdate IS NOT NULL')
        if @birth_year_from.present?
          scope = scope.where('CAST(SUBSTRING(lex_people.birthdate, 1, 4) AS SIGNED) >= ?', @birth_year_from)
        end
        if @birth_year_to.present?
          scope = scope.where('CAST(SUBSTRING(lex_people.birthdate, 1, 4) AS SIGNED) <= ?', @birth_year_to)
        end
      end

      # Apply death year filters
      if @death_year_from.present? || @death_year_to.present?
        scope = scope.where('lex_people.deathdate IS NOT NULL')
        if @death_year_from.present?
          scope = scope.where('CAST(SUBSTRING(lex_people.deathdate, 1, 4) AS SIGNED) >= ?', @death_year_from)
        end
        if @death_year_to.present?
          scope = scope.where('CAST(SUBSTRING(lex_people.deathdate, 1, 4) AS SIGNED) <= ?', @death_year_to)
        end
      end

      # Group by gender and count
      counts = scope.group('lex_people.gender').count

      # Convert integer keys to string keys and return as hash
      facet = {}
      LexPerson.genders.each do |gender_name, gender_value|
        facet[gender_name] = counts[gender_value] || 0
      end

      facet
    end
  end
end

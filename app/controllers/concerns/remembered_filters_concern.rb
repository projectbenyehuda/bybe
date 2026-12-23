# frozen_string_literal: true

# Remembers the filters and sort order last applied in a browse page's filter form, per user or (for anonymous visitors)
# per session, and restores them when the page is next opened without any params.
#
# Restoring is done by redirecting to the filtered URL, so that the address bar and the permalink match what is shown.
module RememberedFiltersConcern
  extend ActiveSupport::Concern

  # Pagination params are deliberately not remembered
  SCALAR_FILTER_PARAMS = %i(search_input search_type authorstr authors authors_names fulltext_input tag_ids
                            date_type fromdate todate to_letter).freeze
  ARRAY_FILTER_PARAMS = %i(ckb_genders ckb_tgenders ckb_intellectual_property ckb_genres ckb_periods
                           ckb_languages ckb_collection_types).freeze

  # Sort order used when none was chosen, so there is no need to remember it
  DEFAULT_SORT = 'alphabetical_asc'

  # Actions rendering the browse page with its filter form
  FILTER_FORM_ACTIONS = %w(browse all by_tag genre period translations).freeze

  # Longer filter sets are not remembered: the redirect's Location header has to fit in the reverse proxy's buffer
  MAX_REMEMBERED_QUERY_LENGTH = 3000

  private

  # Only filters submitted using the filter form are remembered: following a permalink, or a link from another page,
  # doesn't replace the visitor's own choice.
  # To be called after the search was performed, so we never remember filters that cause an error.
  def remember_filters(preference)
    return unless filter_form_submitted?

    filters = @filters.present? ? submitted_filters : {}
    filters['sort_by'] = @sort unless @sort == DEFAULT_SORT
    filters = {} if filters.to_query.length > MAX_REMEMBERED_QUERY_LENGTH

    # no need to create a BaseUser just to record that there is nothing to remember
    user = base_user(filters.present?)
    return if user.nil? || user.get_preference(preference).to_h == filters

    user.set_preference(preference, filters)
  end

  # The form is submitted either by XHR or as an ordinary page load. The latter may be a GET request looking exactly
  # like a permalink, so we tell them apart by the referrer, which must be a page containing this controller's filter
  # form.
  def filter_form_submitted?
    return true if request.xhr?

    referrer = URI.parse(request.referer.to_s)
    return false unless referrer.host == request.host

    route = Rails.application.routes.recognize_path(referrer.path)
    route[:controller] == controller_path && FILTER_FORM_ACTIONS.include?(route[:action])
  rescue URI::InvalidURIError, ActionController::RoutingError
    false
  end

  # Returns blank value if there is nothing to restore
  def filters_to_restore(preference)
    return if !request.get? || request.xhr? || request.query_parameters.present?

    base_user&.get_preference(preference)
  end

  def submitted_filters
    names = SCALAR_FILTER_PARAMS + ARRAY_FILTER_PARAMS
    params.slice(*names)
          .permit(*SCALAR_FILTER_PARAMS, **ARRAY_FILTER_PARAMS.index_with { [] })
          .to_h.compact_blank.to_hash
  end
end

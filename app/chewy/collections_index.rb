# frozen_string_literal: true

# Index representing all published Collections: only those with at least one published Manifestation
# somewhere in their item tree. Manifestation reindexes its containing collections when its status changes,
# so a collection enters (or leaves) the index as its first (or last) published text does.
class CollectionsIndex < Chewy::Index
  settings index: {
    number_of_shards: 1,
    number_of_replicas: 0
  }

  index_scope Collection.where.not(collection_type: %w(periodical_issue uncollected))
                        .with_published_manifestations
                        .preload(involved_authorities: :authority)
  field :id, type: :integer
  field :title
  # for sorting; normalize whitespace so incidental leading/trailing spaces don't corrupt alphabetical order
  field :sort_title, type: :keyword, value: ->(c) { SortedTitle.normalize_whitespace(c.sort_title) }
  field :alternate_titles
  field :subtitle
  field :collection_type, type: :keyword # for filtering
  field :involved_authorities_string, value: lambda { |c|
    c.involved_authorities.preload(:authority).map { |ia| ia.authority.name }.join(', ')
  }
  field :involved_authority_ids, type: :integer, value: ->(c) { c.involved_authorities.pluck(:authority_id) }
  field :involved_authority_roles, type: :keyword, value: ->(c) { c.involved_authorities.pluck(:role).uniq }
  field :impressions_count, type: :integer
  # field :any_public_manifestations, type: :boolean, value: lambda { |c|
  #   c.flatten_items.any? { |ci| ci.item_type == 'Manifestation' && ci.item.present? && ci.item.public? }
  # }
  field :tags, type: :integer, value: ->(c) { c.tags.pluck(:id) }
  field :first_letter, type: :keyword, value: lambda { |c|
    st = SortedTitle.normalize_whitespace(c.sort_title)
    st.present? ? st[0].downcase : 'א'
  }
  field :items_count, type: :integer, value: ->(c) { c.collection_items.count }
  field :inception_year, type: :integer
  field :normalized_pub_year, type: :integer
end

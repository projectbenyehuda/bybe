class FeaturedAuthorFeature < ApplicationRecord
  # Calendar dates kept in datetime columns: without this they would be shifted by the time zone's UTC offset
  attribute :fromdate, :date
  attribute :todate, :date

  belongs_to :featured_author, inverse_of: :featurings

  validates :fromdate, :todate, presence: true
end

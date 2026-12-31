class VolunteerProfileFeature < ApplicationRecord
  # Calendar dates kept in datetime columns: without this they would be shifted by the time zone's UTC offset
  attribute :fromdate, :date
  attribute :todate, :date

  belongs_to :volunteer_profile
end

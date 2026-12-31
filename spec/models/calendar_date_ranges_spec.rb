# frozen_string_literal: true

require 'rails_helper'

# fromdate and todate are calendar dates stored in datetime columns, and are compared with plain dates in SQL.
RSpec.describe 'Calendar date ranges' do # rubocop:disable RSpec/DescribeClass -- behaviour shared by several models
  let(:today) { Time.zone.today }
  let(:records) do
    dates = { fromdate: today, todate: today }
    [
      create(:featured_content_feature, featured_content: create(:featured_content), **dates),
      create(:featured_author_feature, featured_author: create(:featured_author), **dates),
      create(:sitenotice, **dates),
      VolunteerProfileFeature.create!(volunteer_profile: VolunteerProfile.create!(name: 'V', bio: 'B'), **dates)
    ]
  end

  it 'includes both the first and the last day, regardless of the time zone' do
    records.each do |record|
      expect(record.reload).to have_attributes(fromdate: today, todate: today)
      in_effect = record.class.where('fromdate <= :now AND todate >= :now', now: today)
      expect(in_effect).to include(record), "#{record.class} is not in effect on its last day"
    end
  end
end

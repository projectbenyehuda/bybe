# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'The application time zone' do # rubocop:disable RSpec/DescribeClass -- a configuration, not a class
  it 'is Israel time' do
    expect(Time.zone.tzinfo.identifier).to eq 'Asia/Jerusalem'
  end

  it 'leaves database timestamps in UTC' do
    expect(ActiveRecord.default_timezone).to eq :utc
  end
end

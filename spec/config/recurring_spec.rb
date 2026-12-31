# frozen_string_literal: true

require 'rails_helper'
require 'fugit' # the parser Solid Queue uses for the schedules

RSpec.describe 'The recurring tasks' do # rubocop:disable RSpec/DescribeClass -- a configuration, not a class
  let(:tasks) { ActiveSupport::ConfigurationFile.parse(Rails.root.join('config/recurring.yml'))['production'] }

  it 'all have a valid schedule' do
    expect(tasks.values.map { |task| Fugit.parse(task['schedule']) }).to all(be_a(Fugit::Cron))
  end

  it 'run the copyright expiration at the very start of the year in Israel' do
    task = tasks.fetch('copyright_expiration')
    expect(task['command']).to include('rake copyright_expiration[execute]')

    next_run = Fugit.parse(task['schedule']).next_time(Time.utc(2026, 12, 31, 12)).to_t
    expect(next_run).to eq Time.utc(2026, 12, 31, 22)
    expect(next_run.in_time_zone.to_date).to eq Date.new(2027, 1, 1)
  end
end

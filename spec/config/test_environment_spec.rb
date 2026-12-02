# frozen_string_literal: true

require 'rails_helper'

# With code reloading on, any app file or view template changed while the suite runs makes the next
# spec request unload every autoloaded constant, failing hundreds of later examples with NameErrors.
# See "Code Reloading in the Test Environment Breaks a Running Suite" in RAILS_GOTCHAS.md.
RSpec.describe 'The test environment' do # rubocop:disable RSpec/DescribeClass -- a configuration, not a class
  it 'does not reload code' do
    expect(Rails.application.config.reloading_enabled?).to be(false)
  end
end

# frozen_string_literal: true

require 'rails_helper'

describe 'Link to the ZIM export in the footer' do # rubocop:disable RSpec/DescribeClass
  let(:link) { "href=\"#{ZimExport::Publisher.public_url}\"" }

  it 'is shown' do
    get pby_volumes_path
    expect(response.body).to include(link)
  end

  it 'is not shown on staging, where no export is published' do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('cache_nonce').and_return('staging')
    get pby_volumes_path
    expect(response.body).not_to include(link)
  end
end

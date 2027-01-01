# frozen_string_literal: true

require 'rails_helper'

# Regression (by-3ljy): stubs used to outlive the example that registered them, so a stub from one
# spec file could hide a missing stub or cassette entry in another.
RSpec.describe WebMock, order: :defined do
  let(:url) { 'http://webmock-isolation.example.com/' }

  it 'serves a stub within the example that registers it' do
    stub_request(:get, url).to_return(status: 200)

    expect(Net::HTTP.get_response(URI(url)).code).to eq('200')
    expect(a_request(:get, url)).to have_been_made.once
  end

  it 'drops the stubs and the request history of the previous example' do
    expect(a_request(:get, url)).not_to have_been_made
    expect { Net::HTTP.get_response(URI(url)) }.to raise_error(VCR::Errors::UnhandledHTTPRequestError)
  end
end

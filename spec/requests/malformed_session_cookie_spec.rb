# frozen_string_literal: true

require 'rails_helper'

# A request arrived with a _session_id cookie whose percent-decoded bytes are not valid UTF-8.
describe 'Session cookie processing' do
  # Using author page for tests
  subject(:call) { get authority_path(author), headers: headers }
  let(:author) { create(:authority) }

  context 'when request cookies are valid' do
    let(:headers) { {} }

    it 'renders the author page' do
      expect(call).to eq(200)
      expect(response.body).to include(author.name)
    end
  end

  context 'when session_id in cookie is not valid UTF-8' do
    let(:headers) { { 'Cookie' => '_session_id=%FF%FE%80deadbeef' } }

    it 'raises "invalid byte sequence in UTF-8"' do
      expect { call }.to raise_error(ArgumentError, 'invalid byte sequence in UTF-8')
    end
  end
end

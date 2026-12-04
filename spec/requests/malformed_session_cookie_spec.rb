# frozen_string_literal: true

require 'rails_helper'

# A request arrived with a _session_id cookie whose percent-decoded bytes are not valid UTF-8.
describe 'Session cookie processing', type: :request do
  # Using author page for tests
  subject(:call) { get authority_path(author), headers: headers }

  let(:author) { create(:authority) }
  let(:logger) { instance_double(Sentry::StructuredLogger, warn: nil) }

  before do
    allow(Sentry).to receive(:logger).and_return(logger)
  end

  context 'when request cookies are valid' do
    let(:headers) { {} }

    it 'renders the author page' do
      expect(call).to eq(200)
      expect(response.body).to include(author.name)
      expect(Sentry).not_to have_received(:logger)
    end
  end

  context 'when session_id in cookie is not valid UTF-8' do
    let(:headers) { { 'Cookie' => '_session_id=%FF%FE%80deadbeef' } }

    it 'renders the author page as an anonymous visitor and logs a warning' do
      expect(call).to eq(200)
      expect(response.body).to include(author.name)
      expect(logger).to have_received(:warn).with(
        'Dropped a _session_id cookie that is not valid UTF-8',
        path: authority_path(author),
        session_id: "\xFF\xFE\x80deadbeef"
      )
    end
  end
end

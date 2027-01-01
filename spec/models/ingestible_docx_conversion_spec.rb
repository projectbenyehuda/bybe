# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Ingestible do
  describe '#convert_to_markdown' do
    let(:ingestible) { create(:ingestible) }

    before do
      ingestible.docx.attach(
        io: Rails.root.join('spec/fixtures/docx/inherited_formatting_test.docx').open,
        filename: 'inherited_formatting_test.docx',
        content_type: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
      )
    end

    # A failure in FixDocxInheritedFormatting is rescued and only logged, silently losing the formatting,
    # so check the result of the whole DOCX -> markdown pipeline
    it 'preserves bold formatting inherited from paragraph styles' do
      allow(Rails.logger).to receive(:error)

      expect(ingestible.convert_to_markdown).to include('**יומן**')
      expect(Rails.logger).not_to have_received(:error).with(/FixDocxInheritedFormatting failed/)
    end
  end
end

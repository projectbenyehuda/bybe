# frozen_string_literal: true

require 'rails_helper'

describe CompactEvents do
  include ActiveSupport::Testing::TimeHelpers
  self.use_transactional_tests = false

  subject(:call) { described_class.call }

  let(:utc) { Time.find_zone!('UTC') } # events are grouped by their year in UTC

  let!(:manifestation) { create(:manifestation, orig_lang: 'ru') }
  let!(:author) { manifestation.authors.first }
  let!(:translator) { manifestation.translators.first }

  # Page view event should not be affected
  let!(:page_view) do
    create(
      :ahoy_event,
      name: 'page_view',
      properties: { action: 'index', controller: 'welcome' },
      time: utc.parse('2024-11-11 23:00:00')
    )
  end

  # Some events for 2025 (should not be affected)
  let!(:visit_end_of_2024) do
    create(:ahoy_visit, started_at: utc.parse('2024-12-31 23:00:00'))
  end
  let!(:view_2025) do
    create(
      :ahoy_event,
      :with_item,
      visit: visit_end_of_2024,
      name: 'view',
      item: author,
      time: utc.parse('2025-01-01 01:00:00')
    )
  end
  let!(:download_2025) do
    create(
      :ahoy_event,
      :with_item,
      visit: visit_end_of_2024,
      name: 'download',
      item: manifestation,
      time: utc.parse('2025-01-01 01:00:00')
    )
  end

  let!(:manifestation_download_total) do
    create(:year_total, item: manifestation, event: 'download', year: 2024, total: 10)
  end
  let!(:author_view_total) { create(:year_total, item: author, event: 'view', year: 2024, total: 20) }

  before do
    # Set of records for 2024
    create_list(:ahoy_event, 5, :with_item, name: 'view', item: manifestation,
                                            time: utc.parse('2024-12-30 00:00:00'))
    # (already 2025 in Israel, but still 2024 in UTC)
    create_list(:ahoy_event, 3, :with_item, name: 'download', item: manifestation,
                                            time: utc.parse('2024-12-31 22:30:00'))
    create_list(:ahoy_event, 7, :with_item, name: 'view', item: author, time: utc.parse('2024-10-01 00:00:00'))
    create_list(:ahoy_event, 4, :with_item, name: 'view', item: translator,
                                            time: utc.parse('2024-10-01 00:00:00'))

    # Some records for 2023
    create_list(:ahoy_event, 2, :with_item, name: 'view', item: manifestation,
                                            time: utc.parse('2023-10-01 00:00:00'))
  end

  after(:all) do
    clean_tables
  end

  it 'completes successfully' do
    # The visits of the 3 downloads made just before the end of the year may still be going on, so they are kept
    travel_to utc.parse('2025-01-01 12:00:00') do
      expect { call }.to change(Ahoy::Event, :count).by(-21)
                                                    .and change(YearTotal, :count).by(3)
                                                    .and change(Ahoy::Visit, :count).by(-18)
    end

    # Ensuring events from 2025 are not affected as well as their visit
    expect { view_2025.reload }.not_to raise_error
    expect { download_2025.reload }.not_to raise_error
    expect { visit_end_of_2024.reload }.not_to raise_error

    # Ensuring not-tied to object events are not affected
    expect { page_view.reload }.not_to raise_error

    # Ensuring that already existed records for 2024 was properly updated
    manifestation_download_total.reload
    expect(manifestation_download_total.total).to eq(13) # 10 + 3

    author_view_total.reload
    expect(author_view_total.total).to eq(27) # 20 + 7

    # Ensuring new records was created
    expect(YearTotal.find_by!(event: 'view', year: 2024, item: manifestation).total).to eq(5)
    expect(YearTotal.find_by!(event: 'view', year: 2024, item: translator).total).to eq(4)
    expect(YearTotal.find_by!(event: 'view', year: 2023, item: manifestation).total).to eq(2)
  end
end

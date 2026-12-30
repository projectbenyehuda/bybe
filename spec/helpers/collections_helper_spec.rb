# frozen_string_literal: true

require 'rails_helper'

RSpec.describe CollectionsHelper, type: :helper do
  describe '#download_selection_tree' do
    let(:volume) { create(:collection, collection_type: :volume) }
    let(:section) { create(:collection, collection_type: :series, title: 'Section A') }
    let(:subsection) { create(:collection, collection_type: :series, title: 'Subsection') }
    let(:empty_section) { create(:collection, collection_type: :series, title: 'Empty') }
    let(:m_top) { create(:manifestation) }
    let(:m_sec) { create(:manifestation) }
    let(:m_sub) { create(:manifestation) }

    before do
      volume.collection_items.create!(item: m_top, seqno: 1)
      volume.collection_items.create!(item: section, seqno: 2)
      volume.collection_items.create!(item: empty_section, seqno: 3)
      volume.collection_items.create!(alt_title: 'placeholder', seqno: 4)
      section.collection_items.create!(item: m_sec, seqno: 1)
      section.collection_items.create!(item: subsection, seqno: 2)
      subsection.collection_items.create!(item: m_sub, seqno: 1)
    end

    it 'nests texts under their sections, preserving order' do
      tree = helper.download_selection_tree(volume)
      expect(tree.map { |n| n[:ci].item }).to eq([m_top, section])
      expect(tree[0][:children]).to be_nil
      sec_node = tree[1]
      expect(sec_node[:children].map { |n| n[:ci].item }).to eq([m_sec, subsection])
      expect(sec_node[:children][1][:children].map { |n| n[:ci].item }).to eq([m_sub])
    end

    it 'omits sections without downloadable texts, placeholders, and deprecated texts' do
      m_sub.update_column(:status, Manifestation.statuses[:deprecated])
      tree = helper.download_selection_tree(volume)
      sec_node = tree[1]
      expect(sec_node[:children].map { |n| n[:ci].item }).to eq([m_sec])
    end
  end

  describe '#url_for_collection_item' do
    it 'returns nil when the item is a series sub-collection (not clickable)' do
      series = create(:collection, collection_type: :series)
      ci = build(:collection_item, item: series)
      expect(helper.url_for_collection_item(ci)).to be_nil
    end

    it 'returns a URL for a periodical_issue sub-collection (clickable in its periodical view)' do
      issue = create(:collection, collection_type: :periodical_issue)
      ci = build(:collection_item, item: issue)
      expect(helper.url_for_collection_item(ci)).to eq(url_for(issue))
    end

    it 'returns a URL for a volume sub-collection (still clickable)' do
      volume = create(:collection, collection_type: :volume)
      ci = build(:collection_item, item: volume)
      expect(helper.url_for_collection_item(ci)).to eq(url_for(volume))
    end

    it 'returns a URL for a manifestation item' do
      manifestation = create(:manifestation)
      ci = build(:collection_item, item: manifestation)
      expect(helper.url_for_collection_item(ci)).to eq(url_for(manifestation))
    end
  end

  describe '#browse_collection_popularity' do
    # Regression: t(:views) used to collide with the reserved will_paginate
    # `views` I18n namespace, leaking the pagination hash into the label
    # (e.g. "(12155 {:pagination=>{...}})"). It must render a plain unit label.
    it 'renders the impressions count with a plain views label, not a hash' do
      collection = create(:collection)
      allow(collection).to receive(:impressions_count).and_return(12_155)

      result = helper.browse_collection_popularity(collection)

      expect(result).to include('12155')
      expect(result).to include(I18n.t(:num_views))
      expect(result).not_to include('pagination')
      expect(result).not_to include('=>')
    end
  end

  describe '#collection_search_result_path' do
    let(:query) { 'search term' }

    it 'links a series result to its volume parent plus an anchor to the sub-collection' do
      series = create(:collection, collection_type: :series)
      volume = create(:collection, collection_type: :volume, included_collections: [series])
      result = Struct.new(:id, :collection_type).new(series.id, 'series')

      expect(helper.collection_search_result_path(result, query))
        .to eq(collection_path(volume.id, q: query, anchor: "collection_#{series.id}"))
    end

    it 'links a series result with no volume/issue ancestor to its own show page' do
      series = create(:collection, collection_type: :series)
      result = Struct.new(:id, :collection_type).new(series.id, 'series')

      expect(helper.collection_search_result_path(result, query))
        .to eq(collection_path(series.id, q: query))
    end

    it 'links a non-series result to its own show page' do
      volume = create(:collection, collection_type: :volume)
      result = Struct.new(:id, :collection_type).new(volume.id, 'volume')

      expect(helper.collection_search_result_path(result, query))
        .to eq(collection_path(volume.id, q: query))
    end
  end

  describe '#collection_up_link_path' do
    it 'links a series to its volume parent plus an anchor to the sub-collection' do
      series = create(:collection, collection_type: :series)
      volume = create(:collection, collection_type: :volume, included_collections: [series])

      expect(helper.collection_up_link_path(series))
        .to eq(collection_path(volume.id, anchor: "collection_#{series.id}"))
    end

    it 'bubbles up to the nearest volume/issue ancestor for a nested series' do
      inner = create(:collection, collection_type: :series)
      outer = create(:collection, collection_type: :series, included_collections: [inner])
      volume = create(:collection, collection_type: :volume, included_collections: [outer])

      expect(helper.collection_up_link_path(inner))
        .to eq(collection_path(volume.id, anchor: "collection_#{inner.id}"))
    end

    it 'links a series with no volume/issue ancestor to its own show page' do
      series = create(:collection, collection_type: :series)

      expect(helper.collection_up_link_path(series)).to eq(collection_path(series))
    end

    it 'links a volume collection to its own show page' do
      volume = create(:collection, collection_type: :volume)

      expect(helper.collection_up_link_path(volume)).to eq(collection_path(volume))
    end
  end

  describe '#breadcrumb_collection_path' do
    let(:series) { create(:collection, collection_type: :series) }

    it 'links a series to its heading within the nearest volume/issue above it in the chain' do
      outer = create(:collection, collection_type: :series, included_collections: [series])
      issue = create(:collection, collection_type: :periodical_issue, included_collections: [outer])
      periodical = create(:collection, collection_type: :periodical, included_collections: [issue])
      chain = [periodical, issue, outer, series]

      expect(helper.breadcrumb_collection_path(series, chain))
        .to eq(collection_path(issue, anchor: "collection_#{series.id}"))
      expect(helper.breadcrumb_collection_path(outer, chain))
        .to eq(collection_path(issue, anchor: "collection_#{outer.id}"))
      expect(helper.breadcrumb_collection_path(issue, chain)).to eq(collection_path(issue))
      expect(helper.breadcrumb_collection_path(periodical, chain)).to eq(collection_path(periodical))
    end

    it 'prefers the volume shown in the breadcrumbs when the series is in several volumes' do
      volumes = Array.new(2) { create(:collection, collection_type: :volume, included_collections: [series]) }

      volumes.each do |volume|
        expect(helper.breadcrumb_collection_path(series, [volume, series]))
          .to eq(collection_path(volume, anchor: "collection_#{series.id}"))
      end
    end

    it 'falls back to a containing volume that is not in the chain' do
      volume = create(:collection, collection_type: :volume, included_collections: [series])

      expect(helper.breadcrumb_collection_path(series, [series]))
        .to eq(collection_path(volume, anchor: "collection_#{series.id}"))
    end

    it 'returns nil for a series with no volume/issue ancestor' do
      expect(helper.breadcrumb_collection_path(series, [series])).to be_nil
    end
  end

  describe '#convert_internal_links_to_relative' do
    let(:base_url) { 'https://example.com' }

    context 'when html contains absolute links to the same domain' do
      it 'converts absolute URLs to relative paths' do
        html = '<a href="https://example.com/path/to/page">Link</a>'
        result = helper.convert_internal_links_to_relative(base_url, html)
        expect(result).to include('href="/path/to/page"')
      end

      it 'preserves query strings' do
        html = '<a href="https://example.com/path?param=value">Link</a>'
        result = helper.convert_internal_links_to_relative(base_url, html)
        expect(result).to include('href="/path?param=value"')
      end

      it 'preserves fragments' do
        html = '<a href="https://example.com/path#section">Link</a>'
        result = helper.convert_internal_links_to_relative(base_url, html)
        expect(result).to include('href="/path#section"')
      end

      it 'preserves query strings and fragments together' do
        html = '<a href="https://example.com/path?param=value#section">Link</a>'
        result = helper.convert_internal_links_to_relative(base_url, html)
        expect(result).to include('href="/path?param=value#section"')
      end

      it 'converts URLs with no path to root path' do
        html = '<a href="https://example.com">Link</a>'
        result = helper.convert_internal_links_to_relative(base_url, html)
        expect(result).to include('href="/"')
      end

      it 'converts URLs with no path but with query string' do
        html = '<a href="https://example.com?query=value">Link</a>'
        result = helper.convert_internal_links_to_relative(base_url, html)
        expect(result).to include('href="/?query=value"')
      end

      it 'converts URLs with no path but with fragment' do
        html = '<a href="https://example.com#section">Link</a>'
        result = helper.convert_internal_links_to_relative(base_url, html)
        expect(result).to include('href="/#section"')
      end

      it 'preserves target attribute on internal links' do
        html = '<a href="https://example.com/path" target="_blank">Link</a>'
        result = helper.convert_internal_links_to_relative(base_url, html)
        expect(result).to include('href="/path"')
        expect(result).to include('target="_blank"')
      end

      it 'preserves target attribute on root path links' do
        html = '<a href="https://example.com" target="_blank">Home</a>'
        result = helper.convert_internal_links_to_relative(base_url, html)
        expect(result).to include('href="/"')
        expect(result).to include('target="_blank"')
      end

      it 'removes target attribute for same-page anchor links when current_path matches' do
        html = '<a href="https://example.com/current-page#section" target="_blank">Section</a>'
        result = helper.convert_internal_links_to_relative(base_url, html, '/current-page')
        expect(result).to include('href="/current-page#section"')
        expect(result).not_to include('target=')
      end

      it 'removes target attribute for same-page anchor links at the root path' do
        html = '<a href="https://example.com#section" target="_blank">Section</a>'
        result = helper.convert_internal_links_to_relative(base_url, html, '/')
        expect(result).to include('href="/#section"')
        expect(result).not_to include('target=')
      end

      it 'preserves target attribute for links to other pages with fragments' do
        html = '<a href="https://example.com/other-page#section" target="_blank">Section</a>'
        result = helper.convert_internal_links_to_relative(base_url, html, '/current-page')
        expect(result).to include('href="/other-page#section"')
        expect(result).to include('target="_blank"')
      end

      it 'preserves target attribute for same-path links without fragments' do
        html = '<a href="https://example.com/current-page" target="_blank">Page</a>'
        result = helper.convert_internal_links_to_relative(base_url, html, '/current-page')
        expect(result).to include('href="/current-page"')
        expect(result).to include('target="_blank"')
      end
    end

    context 'when html contains external links' do
      it 'does not modify links to different domains' do
        html = '<a href="https://other-domain.com/path">External Link</a>'
        result = helper.convert_internal_links_to_relative(base_url, html)
        expect(result).to include('href="https://other-domain.com/path"')
      end

      it 'does not modify links with different schemes' do
        html = '<a href="http://example.com/path">HTTP Link</a>'
        result = helper.convert_internal_links_to_relative('https://example.com', html)
        expect(result).to include('href="http://example.com/path"')
      end

      it 'preserves target attribute on external links' do
        html = '<a href="https://other-domain.com/path" target="_blank">External Link</a>'
        result = helper.convert_internal_links_to_relative(base_url, html)
        expect(result).to include('href="https://other-domain.com/path"')
        expect(result).to include('target="_blank"')
      end
    end

    context 'when html contains relative links' do
      it 'does not modify already relative links' do
        html = '<a href="/path/to/page">Relative Link</a>'
        result = helper.convert_internal_links_to_relative(base_url, html)
        expect(result).to include('href="/path/to/page"')
      end

      it 'does not modify fragment-only links' do
        html = '<a href="#section">Fragment Link</a>'
        result = helper.convert_internal_links_to_relative(base_url, html)
        expect(result).to include('href="#section"')
      end
    end

    context 'when html contains multiple links' do
      it 'converts only internal absolute links' do
        html = <<~HTML
          <a href="https://example.com/internal1">Internal 1</a>
          <a href="https://other.com/external">External</a>
          <a href="https://example.com/internal2?q=test">Internal 2</a>
          <a href="/already-relative">Relative</a>
        HTML
        result = helper.convert_internal_links_to_relative(base_url, html)
        expect(result).to include('href="/internal1"')
        expect(result).to include('href="/internal2?q=test"')
        expect(result).to include('href="https://other.com/external"')
        expect(result).to include('href="/already-relative"')
      end
    end

    context 'when html contains malformed links' do
      it 'skips malformed URIs without errors' do
        html = '<a href="not a valid uri">Invalid</a>'
        expect { helper.convert_internal_links_to_relative(base_url, html) }.not_to raise_error
      end
    end

    context 'when html or base_url is blank' do
      it 'returns the original html when html is blank' do
        result = helper.convert_internal_links_to_relative(base_url, '')
        expect(result).to eq('')
      end

      it 'returns the original html when html is nil' do
        result = helper.convert_internal_links_to_relative(base_url, nil)
        expect(result).to be_nil
      end

      it 'returns the original html when base_url is blank' do
        html = '<a href="https://example.com/path">Link</a>'
        result = helper.convert_internal_links_to_relative('', html)
        expect(result).to eq(html)
      end

      it 'returns the original html when base_url is malformed' do
        html = '<a href="https://example.com/path">Link</a>'
        malformed_base = 'not a valid url at all'
        result = helper.convert_internal_links_to_relative(malformed_base, html)
        expect(result).to eq(html)
      end
    end

    context 'when base_url has a trailing slash' do
      it 'normalizes the base_url correctly' do
        html = '<a href="https://example.com/path">Link</a>'
        result = helper.convert_internal_links_to_relative('https://example.com/', html)
        expect(result).to include('href="/path"')
      end
    end
  end
end

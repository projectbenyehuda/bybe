# frozen_string_literal: true

require 'rails_helper'

describe ZimExport::CleanHtml do
  subject(:service) { described_class.new(catalog, images) }

  let(:catalog) { instance_double(ZimExport::Catalog) }
  let(:images) { instance_double(ZimExport::Images, path_for_src: nil) }

  before do
    allow(catalog).to receive(:text_page?) { |id| id == 1 }
    allow(catalog).to receive(:authority_page?) { |id| id == 2 }
    allow(catalog).to receive(:collection_page?) { |id| id == 3 }
  end

  def href_of(url)
    Nokogiri::HTML.fragment(service.call("<a href=\"#{url}\">קישור</a>").html).at_css('a')&.[]('href')
  end

  it 'points links to exported pages, or else to the live site' do
    expect(href_of('/read/1')).to eq '../text/1.html'
    expect(href_of('http://www.benyehuda.org/author/2')).to eq '../author/2.html'
    expect(href_of('/collections/3')).to eq '../collection/3.html'
    expect(href_of('https://benyehuda.org')).to eq '../home.html'
    expect(href_of('/read/99')).to eq 'https://benyehuda.org/read/99'
    expect(href_of('/page/about')).to eq 'https://benyehuda.org/page/about'
  end

  it 'keeps the anchor, but not the query, of links to exported pages' do
    expect(href_of('https://benyehuda.org/read/1#heading-2')).to eq '../text/1.html#heading-2'
    expect(href_of('/read/1?q=x#fn:3')).to eq '../text/1.html#fn:3'
    expect(href_of('/author/2#works')).to eq '../author/2.html#works'
    expect(href_of('/collections/3#x')).to eq '../collection/3.html#x'
    expect(href_of('/read/1#')).to eq '../text/1.html'
  end

  it 'prefixes ids, and the links to them, on request' do
    markdown = "## פרק\n\nגוף[^1] <a href=\"/read/1#fn:1\">אחר</a>\n\n[^1]: הערה"
    result = service.call(markdown, id_prefix: 'p7-')
    fragment = Nokogiri::HTML.fragment(result.html)

    expect(fragment.css('[id]').pluck(:id)).to contain_exactly('p7-heading-1', 'p7-fnref:1', 'p7-fn:1')
    expect(fragment.css('a').pluck(:href)).to contain_exactly('#p7-fn:1', '../text/1.html#fn:1', '#p7-fnref:1')
    expect(result.headings.map(&:id)).to eq ['p7-heading-1']
  end

  it 'keeps external links and anchors' do
    expect(href_of('https://example.com/x')).to eq 'https://example.com/x'
    expect(href_of('#fn:1')).to eq '#fn:1'
  end

  it 'drops dead links but keeps their text' do
    ['carlyle5.html', 'javascript:open_window()', 'file:///C:/x', 'media/x.png', ''].each do |url|
      html = service.call("<a href=\"#{url}\">קישור</a>").html
      expect(html).to include('קישור')
      expect(html).not_to include('<a')
    end
  end

  it 'removes scripts, event handlers and footnote popovers, keeping the footnotes' do
    html = service.call("גוף[^1] <b onclick=\"x()\">מודגש</b><script>x()</script>\n\n[^1]: הערה").html
    expect(html).not_to match(/onclick|<script|data-content|data-toggle/)
    expect(html).to include('href="#fn:1"')
    expect(html.scan('הערה').size).to eq 1
  end

  it 'lists chapter headings, without their footnotes' do
    headings = service.call("## פרק א[^1]\n\nטקסט\n\n## פרק ב\n\nטקסט\n\n[^1]: הערה").headings
    expect(headings.map(&:title)).to eq ['פרק א', 'פרק ב']
    expect(headings.map(&:id)).to eq %w(heading-1 heading-2)
  end

  it 'replaces images by exported ones, or by a note if they are unavailable' do
    allow(images).to receive(:path_for_src).with('/good.png').and_return('images/blob1.png')
    html = service.call("![x](/good.png)\n\n![x](/bad.png)").html
    expect(html).to include('src="../images/blob1.png"').and include('class="missing-image"')
    expect(html).not_to include('bad.png')
  end
end

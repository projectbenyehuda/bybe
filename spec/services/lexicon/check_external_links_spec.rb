# frozen_string_literal: true

require 'rails_helper'

describe Lexicon::CheckExternalLinks do
  subject(:call) { described_class.call(entry) }

  let(:person) { create(:lex_person) }
  let(:entry) { create(:lex_entry, :person, lex_item: person) }

  before do
    # WebMock blocks all real HTTP connections in tests; we stub selectively below.
    WebMock.disable_net_connect!(allow_localhost: true)
    # Default: allow Resolv to resolve stubbed hostnames to a public IP.
    allow(Resolv).to receive(:getaddresses).and_return(['93.184.216.34'])
    # Default: no archived snapshot; the Wayback lookup itself is covered by wayback_lookup_spec.
    allow(Lexicon::WaybackLookup).to receive(:call).and_return(nil)
  end

  context 'when entry has no lex_item' do
    let(:entry) { create(:lex_entry, lex_item: nil, status: :raw) }

    it 'does nothing and does not raise' do
      expect { call }.not_to raise_error
    end
  end

  context 'when the person has no links or citations with links' do
    it 'does nothing' do
      expect { call }.not_to change(LexLink, :count)
    end
  end

  context 'with a working link (HTTP 200)' do
    let!(:link) { create(:lex_link, item: person, url: 'http://example.com/ok') }

    before do
      stub_request(:head, 'http://example.com/ok').to_return(status: 200)
    end

    it 'records 200 on the link' do
      call
      expect(link.reload.http_status).to eq(200)
    end
  end

  context 'with a broken link (HTTP 404)' do
    let!(:link) { create(:lex_link, item: person, url: 'http://example.com/missing') }

    before do
      stub_request(:head, 'http://example.com/missing').to_return(status: 404)
    end

    it 'records 404 on the link' do
      call
      expect(link.reload.http_status).to eq(404)
    end

    it 'marks the link as broken' do
      call
      expect(link.reload).to be_broken
    end
  end

  context 'with a server error link (HTTP 500)' do
    let!(:link) { create(:lex_link, item: person, url: 'http://example.com/error') }

    before do
      stub_request(:head, 'http://example.com/error').to_return(status: 500)
    end

    it 'records 500 and marks broken' do
      call
      expect(link.reload.http_status).to eq(500)
      expect(link.reload).to be_broken
    end
  end

  context 'with a redirect link (HTTP 301) that resolves to 200' do
    let!(:link) { create(:lex_link, item: person, url: 'http://example.com/old') }

    before do
      stub_request(:head, 'http://example.com/old')
        .to_return(status: 301, headers: { 'Location' => 'http://example.com/new' })
      stub_request(:head, 'http://example.com/new').to_return(status: 200)
    end

    it 'follows the redirect and records 200' do
      call
      expect(link.reload.http_status).to eq(200)
      expect(link.reload).not_to be_broken
    end
  end

  context 'with a redirect that leads to a 404' do
    let!(:link) { create(:lex_link, item: person, url: 'http://example.com/gone') }

    before do
      stub_request(:head, 'http://example.com/gone')
        .to_return(status: 302, headers: { 'Location' => 'http://example.com/notfound' })
      stub_request(:head, 'http://example.com/notfound').to_return(status: 404)
    end

    it 'follows redirect and records 404 as broken' do
      call
      expect(link.reload.http_status).to eq(404)
      expect(link.reload).to be_broken
    end
  end

  # Many servers reject the HEAD method with something other than the correct 405 -- notably a
  # bare 403, which is indistinguishable from "broken" unless we retry with GET.
  describe 'falling back to GET when the server rejects HEAD' do
    [400, 403, 405, 501].each do |head_status|
      context "when HEAD returns #{head_status} but GET succeeds" do
        let!(:link) { create(:lex_link, item: person, url: 'http://example.com/head-rejected') }

        before do
          stub_request(:head, 'http://example.com/head-rejected').to_return(status: head_status)
          stub_request(:get, 'http://example.com/head-rejected').to_return(status: 200)
        end

        it 'records 200 and does not mark the link broken' do
          call
          expect(link.reload.http_status).to eq(200)
          expect(link.reload).not_to be_broken
        end
      end
    end

    context 'when both HEAD and GET are refused (genuinely gated or broken)' do
      let!(:link) { create(:lex_link, item: person, url: 'http://example.com/gated') }

      before do
        stub_request(:head, 'http://example.com/gated').to_return(status: 403)
        stub_request(:get, 'http://example.com/gated').to_return(status: 403)
      end

      it 'records the 403 and marks the link broken' do
        call
        expect(link.reload.http_status).to eq(403)
        expect(link.reload).to be_broken
      end
    end

    context 'when HEAD returns a status that is not a HEAD rejection' do
      let!(:link) { create(:lex_link, item: person, url: 'http://example.com/really-missing') }

      before do
        stub_request(:head, 'http://example.com/really-missing').to_return(status: 404)
      end

      it 'does not retry with GET' do
        call
        expect(link.reload.http_status).to eq(404)
        assert_not_requested(:get, 'http://example.com/really-missing')
      end
    end
  end

  # Link checking runs from a datacenter IP and cannot execute a JS challenge, so a Cloudflare
  # challenge is a false negative, not a dead link. See by-9jz (www.nli.org.il).
  describe 'links behind a bot challenge' do
    let!(:link) { create(:lex_link, item: person, url: url) }

    context 'when the host answers with a Cloudflare managed challenge' do
      let(:url) { 'http://challenged.example.com/record' }
      let(:cf_headers) { { 'cf-mitigated' => 'challenge', 'Server' => 'cloudflare' } }

      before do
        stub_request(:head, url).to_return(status: 403, headers: cf_headers)
        stub_request(:get, url).to_return(status: 403, headers: cf_headers)
      end

      it 'flags the link unverifiable and keeps the raw status for diagnostics' do
        call
        link.reload
        expect(link.unverifiable).to be true
        expect(link.http_status).to eq(403)
      end

      it 'does not report the link as broken' do
        call
        expect(link.reload).not_to be_broken
      end
    end

    context 'when Cloudflare 403s without the cf-mitigated header' do
      let(:url) { 'http://cf-plain-403.example.com/record' }

      before do
        stub_request(:head, url).to_return(status: 403, headers: { 'Server' => 'cloudflare' })
        stub_request(:get, url).to_return(status: 403, headers: { 'Server' => 'cloudflare' })
      end

      it 'still flags the link unverifiable' do
        call
        expect(link.reload.unverifiable).to be true
      end
    end

    # The point of keying off headers rather than a hostname list is that ordinary refusals from
    # ordinary servers must keep counting as broken.
    context 'when a plain 403 arrives without any challenge headers' do
      let(:url) { 'http://plain-403.example.com/denied' }

      before do
        stub_request(:head, url).to_return(status: 403)
        stub_request(:get, url).to_return(status: 403)
      end

      it 'leaves the link broken and not unverifiable' do
        call
        link.reload
        expect(link.unverifiable).to be false
        expect(link).to be_broken
      end
    end

    context 'when a Cloudflare-fronted host returns an honest 404' do
      let(:url) { 'http://cf-404.example.com/missing' }

      before do
        stub_request(:head, url).to_return(status: 404, headers: { 'Server' => 'cloudflare' })
      end

      it 'is broken, not unverifiable' do
        call
        link.reload
        expect(link.unverifiable).to be false
        expect(link).to be_broken
      end
    end

    context 'when a previously challenged link now answers normally' do
      let(:url) { 'http://was-challenged.example.com/record' }

      before do
        link.update_columns(http_status: 403, unverifiable: true, checked_at: 1.day.ago)
        stub_request(:head, url).to_return(status: 200)
      end

      it 'clears the unverifiable flag' do
        call
        link.reload
        expect(link.unverifiable).to be false
        expect(link.http_status).to eq(200)
      end
    end
  end

  describe 'citation links behind a bot challenge' do
    let(:citation) { create(:lex_citation, person: person, link: 'http://challenged.example.com/cit') }

    before do
      citation
      headers = { 'cf-mitigated' => 'challenge', 'Server' => 'cloudflare' }
      stub_request(:head, 'http://challenged.example.com/cit').to_return(status: 403, headers: headers)
      stub_request(:get, 'http://challenged.example.com/cit').to_return(status: 403, headers: headers)
    end

    it 'flags the citation link unverifiable rather than broken' do
      call
      citation.reload
      expect(citation.link_unverifiable).to be true
      expect(citation).not_to be_link_broken
    end
  end

  describe '#check_url' do
    it 'returns the status and the unverifiable verdict for a challenged URL' do
      headers = { 'cf-mitigated' => 'challenge', 'Server' => 'cloudflare' }
      stub_request(:head, 'http://challenged.example.com/one').to_return(status: 403, headers: headers)
      stub_request(:get, 'http://challenged.example.com/one').to_return(status: 403, headers: headers)

      result = described_class.new.check_url('http://challenged.example.com/one')
      expect(result.status).to eq(403)
      expect(result).to be_unverifiable
    end

    it 'returns a nil status and no verdict for an unreachable URL' do
      stub_request(:head, 'http://dead.example.com/one').to_raise(Errno::ECONNREFUSED)

      result = described_class.new.check_url('http://dead.example.com/one')
      expect(result.status).to be_nil
      expect(result).not_to be_unverifiable
    end
  end

  # Regression: www.text.org.il's mod_security rules 403 any User-Agent containing "link"
  # (matching "linkchecker"), which made every link on that host look broken. See #1594.
  describe 'the address connected to' do
    subject(:result) { described_class.new.check_url('http://example.com/one') }

    let(:attempts) { [] }
    let(:unreachable_addresses) { [] }

    before do
      allow(Resolv).to receive(:getaddresses).and_return(['2606:2800:220:1::1', '93.184.216.34'])
      stub_request(:head, 'http://example.com/one').to_return(status: 200)
      allow(Net::HTTP).to receive(:start).and_wrap_original do |original, *args, **options|
        attempts << options[:ipaddr]
        raise Errno::ENETUNREACH if unreachable_addresses.include?(options[:ipaddr])

        original.call(*args, options)
      end
    end

    it 'is the one that was checked, so that the name cannot resolve to another one meanwhile' do
      expect(result.status).to eq 200
      expect(attempts).to eq ['2606:2800:220:1::1']
    end

    context 'when the first address is unreachable' do
      let(:unreachable_addresses) { ['2606:2800:220:1::1'] }

      it 'falls back to the next one' do
        expect(result.status).to eq 200
        expect(attempts).to eq ['2606:2800:220:1::1', '93.184.216.34']
      end
    end

    context 'when no address is reachable' do
      let(:unreachable_addresses) { ['2606:2800:220:1::1', '93.184.216.34'] }

      it 'reports the URL broken' do
        expect(result).to have_attributes(status: nil, broken?: true, archive_lookup?: true)
      end
    end
  end

  describe 'the User-Agent sent to external servers' do
    let!(:link) { create(:lex_link, item: person, url: url) }

    before { stub_request(:head, url).to_return(status: 200) }

    context 'when checking a link' do
      let(:url) { 'http://example.com/ua-no-link-token' }

      it 'sends no User-Agent containing "link", which trips stock bad-bot WAF rules' do
        call
        assert_not_requested(:head, url, headers: { 'User-Agent' => /link/i })
      end
    end

    context 'when identifying ourselves' do
      let(:url) { 'http://example.com/ua-identifies-project' }

      it 'names the project and its URL' do
        call
        assert_requested(:head, url,
                         headers: { 'User-Agent' => %r{\AProject-Ben-Yehuda/.*benyehuda\.org} })
      end
    end
  end

  context 'when network connection fails' do
    let!(:link) { create(:lex_link, item: person, url: 'http://unreachable.example.com/') }

    before do
      stub_request(:head, 'http://unreachable.example.com/').to_raise(Errno::ECONNREFUSED)
    end

    it 'writes nil to http_status (clears any stale value)' do
      link.update_column(:http_status, 200) # simulate prior check
      call
      expect(link.reload.http_status).to be_nil
    end

    it 'marks the link broken and records when it was checked' do
      call
      link.reload
      expect(link).to be_broken
      expect(link.checked_at).to be_present
    end
  end

  context 'with an invalid URL' do
    let!(:link) { create(:lex_link, item: person, url: 'not-a-url') }

    it 'writes nil and does not raise' do
      expect { call }.not_to raise_error
      expect(link.reload.http_status).to be_nil
    end
  end

  context 'with a non-HTTP URL (e.g. mailto:)' do
    let!(:link) { create(:lex_link, item: person, url: 'mailto:someone@example.com') }

    it 'writes nil' do
      expect { call }.not_to raise_error
      expect(link.reload.http_status).to be_nil
    end
  end

  context 'with a local file path URL (e.g. /files/lex/...)' do
    let!(:link) { create(:lex_link, item: person, url: '/files/lex/7635/doc.pdf') }

    it 'does not attempt to check the URL' do
      call
      expect(link.reload.checked_at).to be_nil
      expect(link.reload.http_status).to be_nil
    end

    it 'does not mark the link as broken' do
      call
      expect(link.reload).not_to be_broken
    end
  end

  context 'with SSRF protection against private/loopback addresses' do
    context 'when the URL resolves to a loopback address (127.0.0.1)' do
      let!(:link) { create(:lex_link, item: person, url: 'http://internal.example.com/secret') }

      before do
        allow(Resolv).to receive(:getaddresses).with('internal.example.com').and_return(['127.0.0.1'])
      end

      it 'does not make an HTTP request and writes nil' do
        call
        assert_not_requested(:any, 'http://internal.example.com/secret')
        expect(link.reload.http_status).to be_nil
      end
    end

    context 'when the URL resolves to a private RFC1918 address' do
      let!(:link) { create(:lex_link, item: person, url: 'http://private.example.com/data') }

      before do
        allow(Resolv).to receive(:getaddresses).with('private.example.com').and_return(['192.168.1.100'])
      end

      it 'does not connect and writes nil' do
        call
        expect(link.reload.http_status).to be_nil
      end
    end

    context 'when a public URL redirects to a private address' do
      let!(:link) { create(:lex_link, item: person, url: 'http://example.com/moved') }
      let(:internal_url) { 'http://internal.example.com/secret' }

      before do
        allow(Resolv).to receive(:getaddresses).with('internal.example.com').and_return(['169.254.169.254'])
        stub_request(:head, 'http://example.com/moved').to_return(status: 302, headers: { 'Location' => internal_url })
        stub_request(:any, internal_url).to_return(status: 200)
      end

      it 'does not request the private address, and reports the link broken' do
        call

        assert_not_requested(:any, internal_url)
        expect(link.reload).to have_attributes(http_status: nil, broken?: true)
      end

      it 'still looks up a snapshot of the original, public URL' do
        call

        expect(Lexicon::WaybackLookup).to have_received(:call).with('http://example.com/moved')
      end
    end

    context 'when DNS resolution fails' do
      let!(:link) { create(:lex_link, item: person, url: 'http://nonexistent.example.com/') }

      before do
        allow(Resolv).to receive(:getaddresses).with('nonexistent.example.com')
                                               .and_raise(Resolv::ResolvError)
      end

      it 'does not connect and writes nil' do
        call
        expect(link.reload.http_status).to be_nil
      end

      it 'marks the link broken (host is defunct)' do
        call
        link.reload
        expect(link).to be_broken
        expect(link.checked_at).to be_present
      end
    end
  end

  context 'when person has a citation with a broken link' do
    let(:citation) { create(:lex_citation, person: person, link: 'http://example.com/cit-broken') }

    before do
      citation # materialize
      stub_request(:head, 'http://example.com/cit-broken').to_return(status: 410)
    end

    it 'records the HTTP status on the citation' do
      call
      expect(citation.reload.link_http_status).to eq(410)
    end

    it 'marks the citation link as broken' do
      call
      expect(citation.reload).to be_link_broken
    end
  end

  context 'when person has a citation with a working link' do
    let(:citation) { create(:lex_citation, person: person, link: 'http://example.com/cit-ok') }

    before do
      citation
      stub_request(:head, 'http://example.com/cit-ok').to_return(status: 200)
    end

    it 'records 200 on the citation link' do
      call
      expect(citation.reload.link_http_status).to eq(200)
      expect(citation.reload).not_to be_link_broken
    end
  end

  context 'when person has a citation without a link' do
    let!(:citation) { create(:lex_citation, person: person, link: nil) }

    it 'does not check and leaves link_http_status nil' do
      call
      expect(citation.reload.link_http_status).to be_nil
    end
  end

  context 'when person has a citation with a local file path link' do
    let!(:citation) { create(:lex_citation, person: person, link: '/files/lex/7635/article.pdf') }

    it 'does not attempt to check the URL' do
      call
      expect(citation.reload.link_checked_at).to be_nil
      expect(citation.reload.link_http_status).to be_nil
    end

    it 'does not mark the citation link as broken' do
      call
      expect(citation.reload).not_to be_link_broken
    end
  end

  context 'when person has a citation with a local internal URL' do
    let!(:citation) { create(:lex_citation, person: person, link: '/lex/entries/1234#no5') }

    it 'does not attempt to check the URL and does not mark broken' do
      call
      expect(citation.reload.link_checked_at).to be_nil
      expect(citation.reload).not_to be_link_broken
    end
  end

  context 'when citation check fails (network error)' do
    let(:citation) { create(:lex_citation, person: person, link: 'http://example.com/cit-fail') }

    before do
      citation
      stub_request(:head, 'http://example.com/cit-fail').to_raise(Errno::ECONNREFUSED)
    end

    it 'writes nil to link_http_status (clears any stale value)' do
      citation.update_column(:link_http_status, 200) # simulate prior check
      call
      expect(citation.reload.link_http_status).to be_nil
    end

    it 'marks the citation link broken and records when it was checked' do
      call
      citation.reload
      expect(citation).to be_link_broken
      expect(citation.link_checked_at).to be_present
    end
  end

  context 'with a LexPublication entry' do
    let(:publication) { create(:lex_publication) }
    let(:entry) { create(:lex_entry, :publication, lex_item: publication) }
    let!(:link) { create(:lex_link, item: publication, url: 'http://example.com/pub-ok') }

    before do
      stub_request(:head, 'http://example.com/pub-ok').to_return(status: 200)
    end

    it 'checks publication links' do
      call
      expect(link.reload.http_status).to eq(200)
    end
  end

  describe 'Internet Archive snapshots' do
    let(:snapshot) { 'https://web.archive.org/web/20200101000000/http://example.com/gone' }

    before do
      allow(Lexicon::WaybackLookup).to receive(:call).with('http://example.com/gone').and_return(snapshot)
      stub_request(:head, 'http://example.com/gone').to_return(status: 404)
      stub_request(:head, 'http://example.com/ok').to_return(status: 200)
    end

    it 'records the snapshot of a broken link' do
      link = create(:lex_link, item: person, url: 'http://example.com/gone')
      call
      expect(link.reload.archive_url).to eq snapshot
    end

    it 'records the snapshot of a broken citation link' do
      citation = create(:lex_citation, person: person, link: 'http://example.com/gone')
      call
      expect(citation.reload.link_archive_url).to eq snapshot
    end

    it 'does not look up a working link, and clears a stale snapshot' do
      link = create(:lex_link, item: person, url: 'http://example.com/ok', archive_url: snapshot)
      call
      expect(link.reload.archive_url).to be_nil
      expect(Lexicon::WaybackLookup).not_to have_received(:call)
    end

    it 'does not look up an unverifiable link' do
      %i(head get).each do |method|
        stub_request(method, 'http://challenged.example.com/x')
          .to_return(status: 403, headers: { 'cf-mitigated' => 'challenge' })
      end
      create(:lex_link, item: person, url: 'http://challenged.example.com/x')
      call
      expect(Lexicon::WaybackLookup).not_to have_received(:call)
    end

    describe '#check_url_with_archive' do
      subject(:result) { described_class.new.check_url_with_archive(url) }

      # The SSRF guard refuses the request; sending the URL on to archive.org would leak it anyway
      context 'with a URL on a private address' do
        let(:url) { 'http://internal.example.com/secret' }

        before { allow(Resolv).to receive(:getaddresses).and_return(['10.0.0.5']) }

        it 'reports the link broken but does not look it up' do
          expect(result).to be_broken
          expect(Lexicon::WaybackLookup).not_to have_received(:call)
        end
      end

      context 'with a relative URL' do
        let(:url) { '/files/lex/00001.pdf' }

        it 'does not look it up' do
          expect(result.archive_lookup?).to be false
          expect(Lexicon::WaybackLookup).not_to have_received(:call)
        end
      end

      context 'with an unreachable host' do
        let(:url) { 'http://example.com/gone' }

        before { stub_request(:head, url).to_raise(SocketError) }

        it 'looks it up' do
          expect(result.archive_url).to eq(snapshot)
        end
      end
    end
  end
end

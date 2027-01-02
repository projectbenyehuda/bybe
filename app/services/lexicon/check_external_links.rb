# frozen_string_literal: true

require 'net/http'
require 'uri'

module Lexicon
  # Checks all external links associated with a LexEntry during migration.
  #
  # For each link (LexLink or LexCitation.link):
  # - Validates that the target host, and that of every redirect, is not a private/loopback address (SSRF guard)
  # - Makes an HTTP HEAD request (falls back to GET when the server rejects HEAD)
  # - Follows up to MAX_REDIRECTS redirects
  # - Stores the final HTTP status code on the record (nil = check failed)
  # - 4xx/5xx codes indicate a broken link
  # - Unless the refusal is a bot challenge, in which case the link is flagged unverifiable
  #   rather than broken (see #challenge_response?)
  # - For a broken link, looks up its last good snapshot in the Wayback Machine (see WaybackLookup)
  #
  # Invoked asynchronously via Lexicon::CheckExternalLinksJob after ingestion.
  class CheckExternalLinks < ApplicationService
    include PrivateAddressGuard

    # Outcome of checking one URL. +unverifiable+ means the host refused us with a bot challenge
    # we cannot solve, so +status+ says nothing about whether the link actually works.
    # +archive_url+ is the Wayback Machine snapshot of a broken link, when one exists.
    # +rejected+ means we never requested the URL at all (blank, not http(s), or a private address).
    Result = Data.define(:status, :unverifiable, :archive_url, :rejected) do
      def self.checked(status, unverifiable: false, archive_url: nil)
        new(status: status, unverifiable: unverifiable, archive_url: archive_url, rejected: false)
      end

      # No verdict at all: unreachable host, invalid URL, blocked address, redirect loop.
      def self.unreachable
        checked(nil)
      end

      # Unreachable because we refused to request it. Still no verdict, so still broken in the
      # records -- but not worth an archive lookup, and a private address must not be leaked to one.
      def self.rejected
        new(status: nil, unverifiable: false, archive_url: nil, rejected: true)
      end

      def unverifiable?
        unverifiable
      end

      # Same verdict as LexLink#broken? / LexCitation#link_broken? for a checked external URL
      def broken?
        !unverifiable? && (status.nil? || status >= 400)
      end

      # Whether it is worth asking the Wayback Machine for a snapshot of this URL
      def archive_lookup?
        broken? && !rejected
      end
    end

    # Where each kind of record keeps its URL and the outcome of checking it
    RECORD_COLUMNS = {
      'LexLink' => { url: :url, status: :http_status, checked_at: :checked_at, unverifiable: :unverifiable,
                     archive_url: :archive_url, broken: :broken? },
      'LexCitation' => { url: :link, status: :link_http_status, checked_at: :link_checked_at,
                         unverifiable: :link_unverifiable, archive_url: :link_archive_url, broken: :link_broken? }
    }.freeze

    MAX_REDIRECTS = 5
    TIMEOUT_SECONDS = 15
    REDIRECT_STATUSES = [301, 302, 303, 307, 308].freeze

    # Statuses that commonly mean "this server dislikes HEAD" rather than "this URL is broken".
    # Plenty of servers reject HEAD with 400/403/501 instead of the correct 405, so we retry
    # once with GET before believing the link is dead.
    HEAD_REJECTED_STATUSES = [400, 403, 405, 501].freeze

    # Deliberately does NOT contain the word "link": mod_security's stock bad-bot rules match
    # /link/ (as in "linkchecker") in the User-Agent and answer 403 to everything. www.text.org.il
    # does exactly this -- `Project-Ben-Yehuda/1.0 (link-checker; +...)` gets a blanket 403 there
    # while `Project-Ben-Yehuda/1.0 (+...)` gets 200. Keep us identifiable, just not by that token.
    USER_AGENT = 'Project-Ben-Yehuda/1.0 (+https://benyehuda.org)'

    # Cloudflare sets cf-mitigated on a request it blocked (value "challenge" for a managed
    # challenge). Older/other configurations only give us a 403 with a cloudflare Server header.
    # Keyed off headers rather than a hostname allowlist so the next gated site is handled too.
    CHALLENGE_STATUS = 403

    def call(lex_entry)
      item = lex_entry.lex_item
      return unless item

      check_item_links(item)
      check_citation_links(item) if item.is_a?(LexPerson)
    end

    # Check a single URL and return a Result.
    def check_url(url)
      fetch_result(url)
    end

    # Like #check_url, but a broken URL's Result also carries its Wayback Machine snapshot. The
    # lookup can take a minute (see WaybackLookup), so this is for background checks only.
    def check_url_with_archive(url)
      result = fetch_result(url)
      return result unless result.archive_lookup?

      result.with(archive_url: WaybackLookup.call(url))
    end

    private

    def check_item_links(item)
      item.links.find_each do |lex_link|
        next unless external_url?(lex_link.url)

        result = check_url_with_archive(lex_link.url)
        lex_link.update_columns(http_status: result.status, unverifiable: result.unverifiable?,
                                archive_url: result.archive_url, checked_at: Time.current)
      end
    end

    def check_citation_links(person)
      person.citations.where.not(link: [nil, '']).find_each do |citation|
        next unless external_url?(citation.link)

        result = check_url_with_archive(citation.link)
        citation.update_columns(link_http_status: result.status, link_unverifiable: result.unverifiable?,
                                link_archive_url: result.archive_url, link_checked_at: Time.current)
      end
    end

    def external_url?(url)
      url.to_s.start_with?('http://', 'https://')
    end

    # Returns the Result of the check after following redirects.
    def fetch_result(url)
      return Result.rejected if url.blank?

      uri = parse_uri(url)
      return Result.rejected unless uri

      addresses = public_addresses(uri.hostname)
      return Result.rejected if addresses.empty?

      follow_redirects(uri, addresses, MAX_REDIRECTS)
    rescue StandardError => e
      Rails.logger.warn("Lexicon::CheckExternalLinks: failed to check #{url}: #{e.message}")
      Result.unreachable
    end

    # +addresses+ are the checked addresses of the URL's host.
    # Errors propagate to fetch_result where they are logged.
    def follow_redirects(uri, addresses, remaining_hops)
      return Result.unreachable if remaining_hops <= 0

      response = make_request(uri, addresses)
      status = response.code.to_i

      if REDIRECT_STATUSES.include?(status) && response['location'].present?
        new_uri = resolve_redirect(uri, response['location'])
        return follow_redirect_to(new_uri, remaining_hops - 1) if new_uri
      end

      Result.checked(status, unverifiable: challenge_response?(response))
    end

    # A redirect to a private or defunct host makes the link unreachable rather than rejected: its
    # original URL is public, so a snapshot of it is still worth looking up.
    def follow_redirect_to(uri, remaining_hops)
      addresses = public_addresses(uri.hostname)
      return Result.unreachable if addresses.empty?

      follow_redirects(uri, addresses, remaining_hops)
    end

    # True when the response is a bot challenge rather than a verdict about the URL. We cannot
    # execute a JS challenge from Net::HTTP (and our datacenter IP scores badly), so "we cannot
    # tell" is the honest reading of such a refusal -- not "the link is dead".
    def challenge_response?(response)
      return true if response['cf-mitigated'].present?

      response.code.to_i == CHALLENGE_STATUS && response['server'].to_s.casecmp?('cloudflare')
    end

    def make_request(uri, addresses)
      http = connect(uri, addresses)
      response = http.request(Net::HTTP::Head.new(uri.request_uri, default_headers))

      # Fall back to GET if the server appears to be rejecting the HEAD method itself
      if HEAD_REJECTED_STATUSES.include?(response.code.to_i)
        response = http.request(Net::HTTP::Get.new(uri.request_uri, default_headers))
      end

      response
    ensure
      http&.finish
    end

    # Connects to one of the addresses that were checked, rather than letting Net::HTTP resolve the
    # name again and possibly get another one. Like Net::HTTP, falls back to the next address when
    # one is unreachable (e.g. an IPv6 address on a host without IPv6 connectivity).
    def connect(uri, addresses)
      address, *others = addresses
      Net::HTTP.start(uri.hostname, uri.port, ipaddr: address, use_ssl: uri.scheme == 'https',
                                              open_timeout: TIMEOUT_SECONDS, read_timeout: TIMEOUT_SECONDS)
    rescue SystemCallError
      raise if others.empty?

      connect(uri, others)
    end

    def default_headers
      { 'User-Agent' => USER_AGENT }
    end

    def parse_uri(url)
      uri = URI.parse(url.strip)
      return nil unless uri.is_a?(URI::HTTP) || uri.is_a?(URI::HTTPS)
      return nil if uri.host.blank?

      uri
    rescue URI::InvalidURIError
      nil
    end

    def resolve_redirect(base_uri, location)
      # Location may be absolute or relative
      redirect_uri = URI.parse(location)
      redirect_uri = base_uri.merge(redirect_uri) unless redirect_uri.absolute?
      return nil unless redirect_uri.is_a?(URI::HTTP) || redirect_uri.is_a?(URI::HTTPS)

      redirect_uri
    rescue URI::InvalidURIError
      nil
    end
  end
end

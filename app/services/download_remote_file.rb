# frozen_string_literal: true

require 'net/http'

# Downloads a file from a URL given by a user, and returns its content as an IO.
#
# Never pass such a URL to URI.open: given a string that is not a URL, it runs commands ("| ls") and
# opens local files. Only http(s) URLs on public addresses are requested here, redirects included.
class DownloadRemoteFile < ApplicationService
  include PrivateAddressGuard

  class InvalidUrl < StandardError; end
  class DownloadFailed < StandardError; end

  MAX_REDIRECTS = 5
  OPEN_TIMEOUT_SECONDS = 15
  READ_TIMEOUT_SECONDS = 60

  def call(url)
    uri = parse_uri(url)
    raise InvalidUrl, "Not an http(s) URL: #{url}" if uri.nil?

    (MAX_REDIRECTS + 1).times do
      response = request(uri)
      return StringIO.new(response.body.to_s) if response.is_a?(Net::HTTPSuccess)

      uri = redirect_target(uri, response)
    end
    raise DownloadFailed, "Too many redirects: #{url}"
  rescue SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError,
         Net::ProtocolError, Net::HTTPBadResponse, Zlib::Error => e
    raise DownloadFailed, "#{e.class}: #{e.message}"
  end

  private

  def parse_uri(url)
    uri = URI.parse(url.to_s.strip)
    uri if uri.is_a?(URI::HTTP) && uri.host.present? # URI::HTTPS is a URI::HTTP
  rescue URI::InvalidURIError
    nil
  end

  def request(uri)
    address = public_addresses(uri.hostname).first
    raise DownloadFailed, "Host does not resolve to a public address: #{uri.host}" if address.nil?

    http = Net::HTTP.new(uri.hostname, uri.port)
    http.ipaddr = address # the one just checked: resolving the name again might give another
    http.use_ssl = uri.scheme == 'https'
    http.open_timeout = OPEN_TIMEOUT_SECONDS
    http.read_timeout = READ_TIMEOUT_SECONDS
    http.start { http.get(uri.request_uri) }
  end

  def redirect_target(uri, response)
    unless response.is_a?(Net::HTTPRedirection) && response['location'].present?
      raise DownloadFailed, "HTTP #{response.code}: #{uri}"
    end

    parse_uri(URI.join(uri, response['location'])) ||
      raise(DownloadFailed, "Redirected to a URL that is not http(s): #{response['location']}")
  rescue URI::Error => e
    raise DownloadFailed, "Invalid redirect: #{e.message}"
  end
end

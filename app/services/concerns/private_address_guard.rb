# frozen_string_literal: true

require 'ipaddr'
require 'resolv'

# SSRF guard for services that request URLs given by users: tells whether a host is on a private network.
module PrivateAddressGuard
  # "This host", RFC1918, shared (RFC6598), loopback, link-local, and IPv6 private ranges
  PRIVATE_IP_RANGES = [
    IPAddr.new('0.0.0.0/8'),
    IPAddr.new('10.0.0.0/8'),
    IPAddr.new('100.64.0.0/10'),
    IPAddr.new('127.0.0.0/8'),
    IPAddr.new('169.254.0.0/16'),
    IPAddr.new('172.16.0.0/12'),
    IPAddr.new('192.168.0.0/16'),
    IPAddr.new('::/128'),
    IPAddr.new('::1/128'),
    IPAddr.new('fc00::/7'),
    IPAddr.new('fe80::/10')
  ].freeze

  private

  # The addresses of the host, or an empty array if it does not resolve or if any of them is private.
  def public_addresses(host)
    addresses = Resolv.getaddresses(host)
    addresses.any? { |address| private_address?(address) } ? [] : addresses
  rescue Resolv::ResolvError, Resolv::ResolvTimeout
    []
  end

  def private_address?(address)
    ip = IPAddr.new(address).native # an IPv4 address may be given in its IPv6 form (::ffff:127.0.0.1)
    PRIVATE_IP_RANGES.any? { |range| range.include?(ip) }
  rescue IPAddr::InvalidAddressError
    true # Treat unrecognised addresses as unsafe
  end
end

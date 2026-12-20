# frozen_string_literal: true

require "ipaddr"
require "resolv"

module Alerts
  # Webhook URLs come from the public. Before RexCheck posts to one, the URL
  # must be https (http only outside production) and every address its host
  # resolves to must be public. Otherwise a subscriber could make the server
  # call its own Redis, Postgres, or a cloud metadata endpoint.
  #
  # The delivery connects to the address checked here, not to a second DNS
  # answer, so a host cannot pass the check and then resolve somewhere private.
  module WebhookUrlPolicy
    BLOCKED = %w[
      0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12
      192.0.0.0/24 192.168.0.0/16 198.18.0.0/15 224.0.0.0/4 240.0.0.0/4
      ::/128 ::1/128 fc00::/7 fe80::/10 ff00::/8 ::ffff:0:0/96
    ].map { |cidr| IPAddr.new(cidr) }.freeze

    Resolved = Struct.new(:uri, :ip, keyword_init: true)

    class Rejected < StandardError; end

    module_function

    # nil when the URL is acceptable, otherwise a short reason for the form.
    def check(url, production: Rails.env.production?)
      resolve!(url, production: production)
      nil
    rescue Rejected => e
      e.message
    end

    def resolve!(url, production: Rails.env.production?)
      uri = parse(url, production: production)
      addresses = lookup(uri.host)
      raise Rejected, "host does not resolve" if addresses.empty?

      unless allow_private?(production)
        bad = addresses.find { |address| blocked?(address) }
        raise Rejected, "must be a public address" if bad
      end
      Resolved.new(uri: uri, ip: addresses.first)
    end

    def parse(url, production:)
      uri = URI.parse(url.to_s.strip)
      raise Rejected, "must be a full URL" unless uri.is_a?(URI::HTTP) && uri.host.present?
      raise Rejected, "must use https" if uri.scheme != "https" && production
      raise Rejected, "must not contain a username or password" if uri.userinfo.present?
      raise Rejected, "is too long" if url.to_s.length > 500

      uri
    rescue URI::InvalidURIError
      raise Rejected, "must be a full URL"
    end

    def lookup(host)
      literal = IPAddr.new(host.delete("[]")) rescue nil
      return [ literal.to_s ] if literal

      Resolv.getaddresses(host).uniq
    rescue Resolv::ResolvError
      []
    end

    def blocked?(address)
      ip = IPAddr.new(address)
      BLOCKED.any? { |range| range.family == ip.family && range.include?(ip) }
    rescue IPAddr::InvalidAddressError
      true
    end

    # Local development and tests post to localhost receivers.
    def allow_private?(production)
      !production && ENV["REXCHECK_WEBHOOK_ALLOW_PRIVATE"] == "1"
    end
  end
end

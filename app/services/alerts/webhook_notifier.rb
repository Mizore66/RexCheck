# frozen_string_literal: true

require "net/http"
require "openssl"

module Alerts
  # POSTs one alert as JSON to a subscriber's webhook.
  #
  # The body is signed so the receiver can check it came from RexCheck:
  #   X-RexCheck-Signature: sha256=<hex HMAC-SHA256 of "<timestamp>.<body>">
  #   X-RexCheck-Timestamp: <unix seconds>
  # with the subscription's signing secret, shown once when it was created.
  # Including the timestamp lets a receiver reject old replays.
  class WebhookNotifier
    OPEN_TIMEOUT = 3
    READ_TIMEOUT = 5

    Outcome = Struct.new(:ok, :code, :error, keyword_init: true)

    def self.payload(alert, subscription)
      {
        event: "pool_alert",
        alert: alert.as_json,
        pool_url: Alerts::Links.pool_url(alert.pool),
        manage_url: Alerts::Links.manage_url(subscription)
      }
    end

    def self.signature(secret, timestamp, body)
      "sha256=" + OpenSSL::HMAC.hexdigest("SHA256", secret, "#{timestamp}.#{body}")
    end

    def initialize(transport: nil, clock: -> { Time.current })
      @transport = transport
      @clock = clock
    end

    def deliver(alert, subscription)
      body = self.class.payload(alert, subscription).to_json
      timestamp = @clock.call.to_i.to_s
      headers = {
        "Content-Type" => "application/json",
        "User-Agent" => "RexCheck-Alerts/1.0",
        "X-RexCheck-Event" => "pool_alert",
        "X-RexCheck-Timestamp" => timestamp,
        "X-RexCheck-Signature" => self.class.signature(subscription.signing_secret, timestamp, body)
      }
      code = post(subscription.target, body, headers)
      if code.between?(200, 299)
        Outcome.new(ok: true, code: code)
      else
        Outcome.new(ok: false, code: code, error: "http_#{code}")
      end
    rescue WebhookUrlPolicy::Rejected => e
      Outcome.new(ok: false, error: "url_rejected: #{e.message}")
    rescue Net::OpenTimeout, Net::ReadTimeout, Timeout::Error
      Outcome.new(ok: false, error: "timeout")
    rescue SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError => e
      Outcome.new(ok: false, error: e.class.name)
    end

    private

    def post(url, body, headers)
      return @transport.call(url, body, headers).to_i if @transport

      resolved = WebhookUrlPolicy.resolve!(url)
      uri = resolved.uri
      http = Net::HTTP.new(uri.host, uri.port)
      http.ipaddr = resolved.ip
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = OPEN_TIMEOUT
      http.read_timeout = READ_TIMEOUT
      request = Net::HTTP::Post.new(uri.request_uri, headers)
      request.body = body
      # Redirects are not followed: a 3xx counts as a failed delivery.
      http.request(request).code.to_i
    end
  end
end

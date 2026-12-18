# frozen_string_literal: true

require "net/http"
require "json"

# Reads one pool from GeckoTerminal. The observation clock is the local time
# after a successful response parse. GeckoTerminal's pool_created_at is not an
# observation time and is never copied into observed_at.
class GeckoTerminalClient
  OPEN_TIMEOUT = 5
  READ_TIMEOUT = 5

  Result = Struct.new(
    :ok, :error, :http_status, :retry_after, :attributes, :observed_at,
    :base_token_symbol, :quote_token_symbol,
    keyword_init: true
  )

  def initialize(transport: nil, clock: -> { Time.current })
    @transport = transport
    @clock = clock
  end

  def fetch_pool(network:, address:)
    uri = URI("https://api.geckoterminal.com/api/v2/networks/#{network}/pools/#{address}")
    response = @transport ? @transport.call(uri) : http_get(uri)
    status = response.code.to_i

    if status == 429
      return Result.new(ok: false, error: "http_429", http_status: 429, retry_after: capped_retry_after(response), attributes: nil, observed_at: nil)
    end

    unless status == 200
      error = status >= 500 ? "http_5xx" : "http_#{status}"
      return Result.new(ok: false, error: error, http_status: status, retry_after: nil, attributes: nil, observed_at: nil)
    end

    body = JSON.parse(response.body, symbolize_names: true)
    attrs = body.dig(:data, :attributes)
    unless attrs.is_a?(Hash)
      return Result.new(ok: false, error: "bad_payload", http_status: 200, retry_after: nil, attributes: nil, observed_at: nil)
    end

    symbols = TokenSymbolExtractor.from_resource(body[:data], body[:included])
    Result.new(
      ok: true,
      error: nil,
      http_status: 200,
      retry_after: nil,
      attributes: attrs,
      observed_at: @clock.call.utc.change(usec: 0),
      base_token_symbol: symbols[:base_token_symbol],
      quote_token_symbol: symbols[:quote_token_symbol]
    )
  rescue JSON::ParserError
    Result.new(ok: false, error: "bad_payload", http_status: 200, retry_after: nil, attributes: nil, observed_at: nil)
  rescue Net::OpenTimeout, Net::ReadTimeout, Timeout::Error, Errno::ETIMEDOUT, SocketError, IOError => e
    Result.new(ok: false, error: "timeout", http_status: nil, retry_after: nil, attributes: nil, observed_at: nil).tap do
      AssessmentLog.emit("refresh_failed", reason: "timeout", detail: e.class.name)
    end
  end

  private

  def http_get(uri)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = OPEN_TIMEOUT
    http.read_timeout = READ_TIMEOUT
    request = Net::HTTP::Get.new(uri)
    request["Accept"] = "application/json;version=20230302"
    request["User-Agent"] = "rexcheck-rails/1.0"
    http.request(request)
  end

  def capped_retry_after(response)
    seconds = Integer(response["Retry-After"])
    [[seconds, 0].max, 30].min
  rescue ArgumentError, TypeError
    1
  end
end

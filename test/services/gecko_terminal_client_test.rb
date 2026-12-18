# frozen_string_literal: true

require "test_helper"
require "net/http"

class GeckoTerminalClientTest < ActiveSupport::TestCase
  FakeResponse = Struct.new(:code, :body, :retry_after) do
    def [](key)
      key == "Retry-After" ? retry_after : nil
    end
  end

  FakeHttp = Struct.new(:response, :error) do
    attr_accessor :use_ssl, :open_timeout, :read_timeout

    def request(_request)
      raise error if error

      response
    end
  end

  test "a successful response stamps the fetch clock and keeps pool attributes" do
    clock = Time.utc(2026, 6, 1, 12, 0, 4)
    response = FakeResponse.new("200", { data: { attributes: { reserve_in_usd: "12" } } }.to_json, nil)
    with_http(FakeHttp.new(response, nil)) do
      result = GeckoTerminalClient.new(clock: -> { clock }).fetch_pool(network: "eth", address: "0xabc")
      assert result.ok
      assert_equal "12", result.attributes[:reserve_in_usd]
      assert_equal clock.change(usec: 0), result.observed_at
    end
  end

  test "429 retry-after is capped and a bad header falls back to one second" do
    with_http(FakeHttp.new(FakeResponse.new("429", "", "90"), nil)) do
      result = GeckoTerminalClient.new.fetch_pool(network: "eth", address: "0xabc")
      assert_equal "http_429", result.error
      assert_equal 30, result.retry_after
    end
    with_http(FakeHttp.new(FakeResponse.new("429", "", "soon"), nil)) do
      result = GeckoTerminalClient.new.fetch_pool(network: "eth", address: "0xabc")
      assert_equal 1, result.retry_after
    end
  end

  test "http errors bad payloads and timeouts do not invent an observation time" do
    with_http(FakeHttp.new(FakeResponse.new("503", "", nil), nil)) do
      result = GeckoTerminalClient.new.fetch_pool(network: "eth", address: "0xabc")
      assert_equal "http_5xx", result.error
      assert_nil result.observed_at
    end
    with_http(FakeHttp.new(FakeResponse.new("404", "", nil), nil)) do
      result = GeckoTerminalClient.new.fetch_pool(network: "eth", address: "0xabc")
      assert_equal "http_404", result.error
    end
    with_http(FakeHttp.new(FakeResponse.new("200", "not-json", nil), nil)) do
      result = GeckoTerminalClient.new.fetch_pool(network: "eth", address: "0xabc")
      assert_equal "bad_payload", result.error
    end
    with_http(FakeHttp.new(FakeResponse.new("200", { data: {} }.to_json, nil), nil)) do
      result = GeckoTerminalClient.new.fetch_pool(network: "eth", address: "0xabc")
      assert_equal "bad_payload", result.error
    end
    with_http(FakeHttp.new(nil, Net::ReadTimeout.new("timed out"))) do
      result = GeckoTerminalClient.new.fetch_pool(network: "eth", address: "0xabc")
      assert_equal "timeout", result.error
      assert_nil result.observed_at
    end
  end

  def with_http(http)
    original = Net::HTTP.method(:new)
    Net::HTTP.define_singleton_method(:new) { |*| http }
    yield
  ensure
    Net::HTTP.define_singleton_method(:new, original) if original
  end
end

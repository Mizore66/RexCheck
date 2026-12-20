# frozen_string_literal: true

require "test_helper"

class Alerts::LinksTest < ActiveSupport::TestCase
  setup do
    @saved = ENV.to_h.slice("REXCHECK_PUBLIC_URL", "SITE_ADDRESS")
    ENV.delete("REXCHECK_PUBLIC_URL")
    ENV.delete("SITE_ADDRESS")
  end

  teardown do
    ENV.delete("REXCHECK_PUBLIC_URL")
    ENV.delete("SITE_ADDRESS")
    @saved.each { |key, value| ENV[key] = value }
  end

  test "REXCHECK_PUBLIC_URL wins" do
    ENV["REXCHECK_PUBLIC_URL"] = "https://alerts.example.com/"
    ENV["SITE_ADDRESS"] = "rexcheck.example.com"
    assert_equal "https://alerts.example.com", Alerts::Links.base_url
  end

  test "the Lightsail site address is used next, with https for a bare host" do
    ENV["SITE_ADDRESS"] = "rexcheck.example.com"
    assert_equal "https://rexcheck.example.com", Alerts::Links.base_url

    ENV["SITE_ADDRESS"] = "http://52.76.145.156"
    assert_equal "http://52.76.145.156", Alerts::Links.base_url
  end

  test "empty values fall through to localhost" do
    ENV["REXCHECK_PUBLIC_URL"] = ""
    ENV["SITE_ADDRESS"] = ""
    assert_equal "http://localhost:3000", Alerts::Links.base_url
  end
end

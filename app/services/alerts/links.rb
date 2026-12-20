# frozen_string_literal: true

module Alerts
  # Absolute links in webhook bodies and Telegram messages. The host comes
  # from REXCHECK_PUBLIC_URL, for example https://rexcheck.example.com, or
  # else from the Lightsail stack's SITE_ADDRESS (the address Caddy serves).
  module Links
    module_function

    def base_url
      explicit = ENV["REXCHECK_PUBLIC_URL"].presence
      return explicit.chomp("/") if explicit

      site = ENV["SITE_ADDRESS"].presence
      return "http://localhost:3000" unless site

      (site.match?(%r{\Ahttps?://}) ? site : "https://#{site}").chomp("/")
    end

    def pool_url(pool)
      base_url + Rails.application.routes.url_helpers.pool_path(network: pool.network_id, address: pool.pool_address)
    end

    def manage_url(subscription)
      base_url + Rails.application.routes.url_helpers.alert_subscription_path(subscription.token)
    end
  end
end

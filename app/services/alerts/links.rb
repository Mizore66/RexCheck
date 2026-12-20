# frozen_string_literal: true

module Alerts
  # Absolute links in webhook bodies and Telegram messages. The host comes
  # from REXCHECK_PUBLIC_URL, for example https://rexcheck.example.com.
  module Links
    module_function

    def base_url
      ENV.fetch("REXCHECK_PUBLIC_URL", "http://localhost:3000").chomp("/")
    end

    def pool_url(pool)
      base_url + Rails.application.routes.url_helpers.pool_path(network: pool.network_id, address: pool.pool_address)
    end

    def manage_url(subscription)
      base_url + Rails.application.routes.url_helpers.alert_subscription_path(subscription.token)
    end
  end
end

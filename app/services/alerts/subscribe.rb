# frozen_string_literal: true

module Alerts
  # Creates a subscription from form or API input. Shared by the pool page and
  # POST /api/v1/alert_subscriptions so both follow the same rules.
  #
  # Webhook: active at once once the URL passes WebhookUrlPolicy.
  # Telegram: needs the bot configured. Without a chat id it starts pending and
  # becomes active when the person presses Start on the bot's deep link.
  module Subscribe
    Result = Struct.new(:subscription, :error, keyword_init: true) do
      def ok?
        error.nil?
      end
    end

    module_function

    def call(pool:, channel:, url: nil, chat_id: nil, min_severity: nil)
      channel = channel.to_s
      unless AlertSubscription::CHANNELS.include?(channel)
        return Result.new(error: "Choose webhook or Telegram.")
      end
      if channel == "telegram" && !TelegramClient.configured?
        return Result.new(error: "Telegram alerts are not set up on this server yet.")
      end

      subscription = pool.alert_subscriptions.new(
        channel: channel,
        min_severity: PoolAlert::SEVERITIES.include?(min_severity.to_s) ? min_severity.to_s : "warning"
      )
      if channel == "webhook"
        subscription.target = url.to_s.strip
        subscription.status = "active"
      elsif chat_id.present?
        subscription.target = chat_id.to_s.strip
        subscription.status = "active"
      else
        subscription.status = "pending"
      end

      if subscription.save
        Result.new(subscription: subscription)
      else
        Result.new(subscription: subscription, error: subscription.errors.full_messages.to_sentence.sub(/\ATarget/, channel == "webhook" ? "Webhook URL" : "Chat"))
      end
    end
  end
end

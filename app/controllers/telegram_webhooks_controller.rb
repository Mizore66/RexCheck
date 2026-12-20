# frozen_string_literal: true

# Telegram calls this when someone messages the bot. The only message handled
# is "/start <token>" from the subscribe deep link: it links that chat to the
# pending subscription. Telegram sends the secret set with setWebhook in a
# header, and anything without it is refused.
class TelegramWebhooksController < ActionController::API
  def create
    secret = Alerts::TelegramClient.webhook_secret
    return head :not_found unless secret && Alerts::TelegramClient.token

    provided = request.headers["X-Telegram-Bot-Api-Secret-Token"].to_s
    return head :unauthorized unless ActiveSupport::SecurityUtils.secure_compare(provided, secret)

    message = params[:message] || {}
    text = message[:text].to_s
    chat_id = message.dig(:chat, :id)
    token = text[%r{\A/start\s+([A-Za-z0-9]+)\z}, 1]

    if token && chat_id
      subscription = AlertSubscription.find_by(token: token, channel: "telegram")
      if subscription&.pending?
        subscription.update!(target: chat_id.to_s, status: "active")
        Alerts::TelegramClient.new.send_message(chat_id, "✅ Subscribed to alerts for #{ERB::Util.html_escape(subscription.pool.pool_name.presence || subscription.pool.pool_address)}.")
      end
    end
    # Always 200, so Telegram does not retry messages we chose to ignore.
    head :ok
  end
end

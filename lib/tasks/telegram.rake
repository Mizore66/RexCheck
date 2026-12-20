# frozen_string_literal: true

namespace :telegram do
  desc "Point the Telegram bot at this app: rails telegram:set_webhook (uses REXCHECK_PUBLIC_URL)"
  task set_webhook: :environment do
    client = Alerts::TelegramClient
    abort "TELEGRAM_BOT_TOKEN is not set; Telegram alerts stay off." unless client.token
    abort "TELEGRAM_WEBHOOK_SECRET is not set." unless client.webhook_secret

    url = "#{Alerts::Links.base_url}/telegram/webhook"
    code = client.new.set_webhook(url, client.webhook_secret)
    abort "Telegram answered HTTP #{code}" unless code == 200
    puts "Telegram will deliver bot messages to #{url}"
  end
end

# frozen_string_literal: true

require "net/http"

module Alerts
  # Telegram Bot API, optional. Without TELEGRAM_BOT_TOKEN the Telegram option
  # is hidden in the UI, the API refuses telegram subscriptions, and any
  # delivery that is somehow queued is recorded as skipped, not failed.
  #
  #   TELEGRAM_BOT_TOKEN      token from @BotFather
  #   TELEGRAM_BOT_USERNAME   the bot's username, for the t.me deep link
  #   TELEGRAM_WEBHOOK_SECRET random string; Telegram echoes it on every update
  class TelegramClient
    API = "https://api.telegram.org"

    Outcome = Struct.new(:ok, :code, :error, keyword_init: true)

    def self.token
      ENV["TELEGRAM_BOT_TOKEN"].presence
    end

    def self.bot_username
      ENV["TELEGRAM_BOT_USERNAME"].to_s.delete_prefix("@").presence
    end

    def self.webhook_secret
      ENV["TELEGRAM_WEBHOOK_SECRET"].presence
    end

    def self.configured?
      token.present? && bot_username.present?
    end

    def initialize(token: self.class.token, transport: nil)
      @token = token
      @transport = transport
    end

    def send_message(chat_id, text)
      return Outcome.new(ok: false, error: "telegram_not_configured") if @token.blank?

      code = call("sendMessage", {
        chat_id: chat_id,
        text: text,
        parse_mode: "HTML",
        disable_web_page_preview: true
      })
      code == 200 ? Outcome.new(ok: true, code: code) : Outcome.new(ok: false, code: code, error: "http_#{code}")
    rescue Net::OpenTimeout, Net::ReadTimeout, Timeout::Error
      Outcome.new(ok: false, error: "timeout")
    rescue SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError => e
      Outcome.new(ok: false, error: e.class.name)
    end

    # Points Telegram at this app's webhook. See `rails telegram:set_webhook`.
    def set_webhook(url, secret)
      call("setWebhook", { url: url, secret_token: secret, allowed_updates: [ "message" ] })
    end

    def self.alert_text(alert)
      pool = alert.pool
      icon = alert.critical? ? "🔴" : "🟠"
      name = ERB::Util.html_escape(pool.pool_name.presence || pool.pool_address)
      <<~TEXT.strip
        #{icon} <b>#{ERB::Util.html_escape(alert.title)}</b> · #{name}
        #{ERB::Util.html_escape(alert.detail)}
        #{ERB::Util.html_escape(Alerts::Links.pool_url(pool))}
      TEXT
    end

    private

    def call(method, params)
      uri = URI("#{API}/bot#{@token}/#{method}")
      return @transport.call(method, params).to_i if @transport

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true
      http.open_timeout = 3
      http.read_timeout = 5
      request = Net::HTTP::Post.new(uri.request_uri, "Content-Type" => "application/json")
      request.body = params.to_json
      http.request(request).code.to_i
    end
  end
end

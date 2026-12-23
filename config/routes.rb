Rails.application.routes.draw do
  # The landing page (the showcase) sits at "/"; the live board is at /board.
  root "landing#show"
  get "board", to: "dashboard#index", as: :board

  get "analyze", to: "analyze#index"
  get "polling", to: "polling#show"

  # Alerts: the live feed, one page per pool with its history, and the
  # private manage page a subscriber reaches through their link.
  get "alerts", to: "alerts#index"
  get "pools/:network/:address", to: "pools#show", as: :pool, constraints: { address: %r{[^/]+} }
  resources :alert_subscriptions, only: [ :create, :show, :destroy ], param: :token do
    post :test, on: :member
  end
  post "telegram/webhook", to: "telegram_webhooks#create", as: :telegram_webhook

  namespace :api do
    namespace :v1 do
      get "scheduler", to: "scheduler#show"
      namespace :mcp do
        get "pool_status",     to: "pool_status#show"
        get "token_analysis",  to: "token_analysis#show"
        get "list_tokens",     to: "token_analysis#list_tokens"
      end

      get "alerts", to: "alerts#index"
      get "pool_history", to: "alerts#history"
      post "alert_subscriptions", to: "alert_subscriptions#create"
      delete "alert_subscriptions/:token", to: "alert_subscriptions#destroy"
    end
  end

  get "up" => "rails/health#show", as: :rails_health_check
end

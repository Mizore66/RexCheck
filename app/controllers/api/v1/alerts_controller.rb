# frozen_string_literal: true

module Api
  module V1
    # GET /api/v1/alerts?network=eth&address=0x...&limit=50
    #   Newest alerts first, across all pools or for one pool.
    # GET /api/v1/pool_history?network=eth&address=0x...
    #   The readings and alerts behind the pool page's history chart.
    class AlertsController < ActionController::API
      after_action { response.headers["Cache-Control"] = "no-store" }

      def index
        scope = PoolAlert.includes(:pool).recent
        if params[:network].present? || params[:address].present?
          pool = find_pool or return
          scope = scope.where(pool: pool)
        end
        scope = scope.where(severity: params[:severity]) if PoolAlert::SEVERITIES.include?(params[:severity])
        limit = params.fetch(:limit, 50).to_i.clamp(1, 200)
        render json: { server_time: PoolAssessment.iso(Time.current), alerts: scope.limit(limit).map(&:as_json) }
      end

      def history
        pool = find_pool or return
        render json: PoolHistory.new(pool).as_json
      end

      private

      def find_pool
        unless params[:network].present? && params[:address].present?
          render json: { error: "Missing required parameters: address and network" }, status: :bad_request
          return nil
        end
        pool = Pool.find_by_identity(params[:network], params[:address])
        render json: { error: "Pool not found" }, status: :not_found unless pool
        pool
      end
    end
  end
end

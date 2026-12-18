module Api
  module V1
    module Mcp
      class PoolStatusController < ActionController::API
        after_action :mark_uncacheable

        # GET /api/v1/mcp/pool_status?address=0x...&network=eth
        def show
          address = params[:address]
          network = params[:network]

          unless address.present? && network.present?
            return render json: {
              error: "Missing required parameters: address and network"
            }, status: :bad_request
          end

          pool = Pool.includes(:latest_scan).find_by(pool_address: address, network_id: network)

          unless pool
            return render json: {
              error: "Pool not found",
              pool_address: address,
              network: network
            }, status: :not_found
          end

          render json: PoolAssessment.for_pool(pool, at: Time.current).as_json
        end

        private

        def mark_uncacheable
          response.headers["Cache-Control"] = "no-store"
        end
      end
    end
  end
end

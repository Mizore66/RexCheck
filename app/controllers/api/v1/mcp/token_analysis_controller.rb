module Api
  module V1
    module Mcp
      class TokenAnalysisController < ActionController::API
        after_action :mark_uncacheable

        # GET /api/v1/mcp/token_analysis?symbol=ETH&network=eth
        def show
          symbol = params[:symbol]&.strip
          network = params[:network]&.strip

          unless symbol.present?
            return render json: {
              error: "Missing required parameter: symbol (e.g. ETH, SOL, USDC)"
            }, status: :bad_request
          end

          pools = Pool.by_token_symbol(symbol)
          pools = pools.by_network(network) if network.present?
          pools = pools.includes(:latest_scan).to_a

          if pools.empty?
            return render json: {
              symbol: symbol.upcase,
              network: network.presence,
              match: "symbol_search",
              error: "No pools found for token #{symbol.upcase}"
            }, status: :not_found
          end

          render json: TokenAssessment.aggregate(pools, at: Time.current, symbol: symbol, network: network)
        end

        # GET /api/v1/mcp/list_tokens?network=eth
        def list_tokens
          network = params[:network]&.strip
          scope = Pool.all
          scope = scope.by_network(network) if network.present?
          pools = scope.select(:id, :network_id, :base_token_symbol, :quote_token_symbol).to_a

          symbols = {}
          pools.each do |pool|
            [pool.base_token_symbol, pool.quote_token_symbol].each do |symbol|
              next if symbol.blank?

              row = (symbols[symbol] ||= { symbol: symbol, networks: [], pool_ids: {} })
              row[:networks] << pool.network_id if pool.network_id.present? && !row[:networks].include?(pool.network_id)
              row[:pool_ids][pool.id] = true
            end
          end

          tokens = symbols.values.map { |row|
            { symbol: row[:symbol], networks: row[:networks].sort, pool_count: row[:pool_ids].size }
          }.sort_by { |row| row[:symbol] }

          render json: {
            token_count: tokens.size,
            match: "symbol_search",
            network: network.presence,
            tokens: tokens
          }
        end

        private

        def mark_uncacheable
          response.headers["Cache-Control"] = "no-store"
        end
      end
    end
  end
end

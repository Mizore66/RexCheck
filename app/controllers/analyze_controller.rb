class AnalyzeController < ApplicationController
  def index
    symbol = params[:symbol]&.strip
    @assessed_at = Time.current

    if symbol.present?
      @analyzed_pools = Pool.by_token_symbol(symbol).includes(:latest_scan).to_a
      if @analyzed_pools.empty?
        @not_found = symbol.upcase
      else
        @result = TokenAssessment.aggregate(@analyzed_pools, at: @assessed_at, symbol: symbol)
      end
    end

    @available_tokens = Pool.where("base_token_symbol IS NOT NULL OR quote_token_symbol IS NOT NULL")
                            .pluck(:base_token_symbol, :quote_token_symbol)
                            .flatten
                            .compact
                            .uniq
                            .sort
  end
end

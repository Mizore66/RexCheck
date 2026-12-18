class AnalyzeController < ApplicationController
  def index
    symbol = params[:symbol]&.strip

    if symbol.present?
      pools = Pool.by_token_symbol(symbol).includes(:latest_scan).to_a
      if pools.empty?
        @not_found = symbol.upcase
      else
        @result = TokenAssessment.aggregate(pools, at: Time.current, symbol: symbol)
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

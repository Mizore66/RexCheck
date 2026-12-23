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

    load_token_shortcuts(symbol)
  end

  private

  # How many quick-pick chips sit under the search box. The full list of
  # tracked symbols (a few hundred on a live install) goes into the search
  # box's autocomplete instead of onto the page.
  SHORTCUT_COUNT = 8

  # Symbols are grouped case-insensitively, because the lookup itself is
  # case-insensitive. Each group keeps the first spelling it was seen with.
  def load_token_shortcuts(symbol)
    counts = Hash.new(0)
    names = {}
    Pool.pluck(:base_token_symbol, :quote_token_symbol).each do |pair|
      pair.compact.map(&:strip).reject(&:empty?).uniq(&:upcase).each do |name|
        key = name.upcase
        counts[key] += 1
        names[key] ||= name
      end
    end

    ranked = counts.sort_by { |key, count| [-count, key] }.map(&:first)
    picked = symbol.to_s.upcase
    shortcuts = ranked.first(SHORTCUT_COUNT)
    shortcuts << picked if names.key?(picked) && !shortcuts.include?(picked)

    @token_shortcuts = shortcuts.map { |key| [names[key], counts[key]] }
    @token_suggestions = names.values.sort_by(&:upcase)
  end
end

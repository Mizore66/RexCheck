# frozen_string_literal: true

# Copies token symbols that the provider actually sent.
# A pool name such as "SOL/USDC" is not a symbol source.
class TokenSymbolExtractor
  def self.from_payload(payload)
    payload = deep_symbolize(payload)
    extracted = from_resource(payload, payload[:included])
    {
      base_token_symbol: payload[:base_token_symbol].presence || extracted[:base_token_symbol],
      quote_token_symbol: payload[:quote_token_symbol].presence || extracted[:quote_token_symbol]
    }
  end

  def self.from_resource(resource, included)
    resource = deep_symbolize(resource)
    index = Array(included).filter_map { |item| deep_symbolize(item) }.index_by { |item| item[:id] }
    {
      base_token_symbol: symbol_for(resource, index, :base_token),
      quote_token_symbol: symbol_for(resource, index, :quote_token)
    }
  end

  def self.assign!(pool, symbols)
    updates = {}
    base = symbols[:base_token_symbol].presence
    quote = symbols[:quote_token_symbol].presence
    updates[:base_token_symbol] = base if base
    updates[:quote_token_symbol] = quote if quote
    pool.update!(updates) if updates.any?
  end

  def self.symbol_for(resource, index, role)
    data = resource.dig(:relationships, role, :data)
    return nil unless data.is_a?(Hash)

    embedded = data.dig(:attributes, :symbol)
    return embedded.to_s.strip.presence if embedded.present?

    token = index[data[:id]]
    raw = token.is_a?(Hash) ? token.dig(:attributes, :symbol) : nil
    raw.to_s.strip.presence
  end

  def self.deep_symbolize(value)
    return {} if value.nil?
    return value.deep_symbolize_keys if value.respond_to?(:deep_symbolize_keys)

    value
  end
  private_class_method :deep_symbolize, :symbol_for
end

require "test_helper"

class AnalyzeShortcutsTest < ActionDispatch::IntegrationTest
  setup do
    # WETH trades in four pools, USDC in three, and twelve one-off tokens in one each.
    4.times { |i| create_pool!(network: "eth", address: "0xweth#{i}", base_token_symbol: "ONE#{i}", quote_token_symbol: "WETH") }
    3.times { |i| create_pool!(network: "base", address: "0xusdc#{i}", base_token_symbol: "TWO#{i}", quote_token_symbol: "usdc") }
    5.times { |i| create_pool!(network: "solana", address: "0xlone#{i}", base_token_symbol: "LONE#{i}", quote_token_symbol: nil) }
  end

  test "shows a short list of the most tracked tokens, not every symbol" do
    get analyze_path

    chips = css_select("ul.chips a.chip").map { |a| a.text.strip }
    assert_equal AnalyzeController::SHORTCUT_COUNT, chips.size
    assert_equal %w[WETH usdc], chips.first(2)
    assert_select "ul.chips .chips__label", "Most tracked:"
  end

  test "every tracked symbol stays reachable through the search box autocomplete" do
    get analyze_path

    assert_select "input#symbol[list=tracked-symbols]"
    assert_select "datalist#tracked-symbols option", 14
    assert_select "datalist#tracked-symbols option[value=?]", "LONE4"
  end

  test "the token being checked is added to the shortcuts and marked current" do
    get analyze_path(symbol: "two2")

    assert_select "ul.chips a.chip[aria-current=true]", "TWO2"
    assert_equal AnalyzeController::SHORTCUT_COUNT + 1, css_select("ul.chips a.chip").size
  end
end

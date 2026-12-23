require "test_helper"

class LandingTest < ActionDispatch::IntegrationTest
  test "the live board lives at /board" do
    get board_path
    assert_response :success
    assert_select "nav.nav a[aria-current=page]", "Board"
  end

  test "the landing page serves the built showcase and lets its inline loader run" do
    index = LandingController::INDEX
    built = index.file?
    unless built
      FileUtils.mkdir_p(index.dirname)
      File.write(index, %(<!DOCTYPE html><html><head><script>document.documentElement.classList.add("js")</script><script type="module" src="/landing/assets/x.js"></script></head><body><a href="/board">Live board</a></body></html>))
    end

    get root_path
    assert_response :success
    assert_includes response.body, %(href="/board")
    script_src = response.headers["Content-Security-Policy"].to_s[/script-src[^;]*/]
    assert_includes script_src, "'unsafe-inline'"
    assert_not_includes script_src, "nonce-", "a nonce would switch off 'unsafe-inline' and block the loader script"
  ensure
    FileUtils.rm_f(index) unless built
  end

  test "without a showcase build, / goes to the live board" do
    index = LandingController::INDEX
    skip "showcase is built in this checkout" if index.file?

    get root_path
    assert_redirected_to board_path
  end
end

# The landing page is the showcase site (showcase/site), built by Vite into
# public/landing/ with `pnpm run build:app`. Rails serves its index.html at "/"
# and the public file server serves its assets under /landing/.
class LandingController < ApplicationController
  INDEX = Rails.root.join("public/landing/index.html")

  # The page is static and has one inline script (its loader gate). A nonce in
  # script-src would switch off 'unsafe-inline' and block it, and this page has
  # no session to derive a nonce from, so this page's policy carries no nonce.
  before_action { request.content_security_policy_nonce_directives = [] }

  def show
    # Not built (e.g. a fresh checkout without the showcase build): go to the live board.
    return redirect_to(board_path) unless INDEX.file?

    render html: INDEX.read.html_safe, layout: false
  end
end

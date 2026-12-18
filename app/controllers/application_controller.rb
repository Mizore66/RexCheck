class ApplicationController < ActionController::Base
  protect_from_forgery with: :exception
  after_action :prevent_cached_assessment

  private

  # A cached page or JSON body must not keep serving a recommendation after expiry.
  def prevent_cached_assessment
    response.headers["Cache-Control"] = "no-store"
  end
end

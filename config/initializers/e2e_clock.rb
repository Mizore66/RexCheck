# frozen_string_literal: true

# Test and local demo only. Production refuses to boot with this set.
# A second process advances tmp/e2e_clock so the browser clock and the server
# clock can move together without a production test route.
if ENV["REXCHECK_E2E_CLOCK"] == "1"
  if Rails.env.production?
    abort("REXCHECK_E2E_CLOCK is refused in production")
  end

  module RexcheckE2eClock
    def now
      path = Rails.root.join("tmp/e2e_clock")
      return rexcheck_system_now unless path.file?

      match = path.read.strip.match(/\A(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})/)
      return rexcheck_system_now unless match

      Time.utc(*match.captures.map(&:to_i))
    rescue ArgumentError, Errno::ENOENT
      rexcheck_system_now
    end
  end

  class << Time
    alias_method :rexcheck_system_now, :now unless method_defined?(:rexcheck_system_now)
  end

  Time.singleton_class.prepend(RexcheckE2eClock)
end

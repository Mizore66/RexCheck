# frozen_string_literal: true

ENV["RAILS_ENV"] ||= "test"
ENV["REXCHECK_REFRESH_DELAY_SECONDS"] ||= "0"
ENV["SECRET_KEY_BASE"] ||= "test_secret_key_base_not_for_production"

require "simplecov"
SimpleCov.start do
  skip "/test/"
  skip "/config/"
  skip "/db/"
  skip "/vendor/"
  cover "app/services/{pool_assessment,token_assessment,observation_validator,observation_recorder,gecko_terminal_client,risk_calculator}.rb"
end

require_relative "../config/environment"
require "rails/test_help"
require_relative "support/observation_factory"
require_relative "support/poll_schedule_redis"

module ActiveSupport
  class TestCase
    include ObservationFactory
    include PollScheduleTestHelper
    parallelize(workers: 1)
  end
end

# Rails 8.1 loads routes lazily outside production. Two threads that render
# their first route helper at the same time (a broadcast in a threaded test)
# can race that load and see the helpers missing, so load them up front.
# Production eager-loads routes at boot.
Rails.application.reload_routes_unless_loaded

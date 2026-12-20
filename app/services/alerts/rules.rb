# frozen_string_literal: true

module Alerts
  # Thresholds from config/alert_rules.yml, read once per process.
  module Rules
    module_function

    def config
      @config ||= load_file(Rails.root.join("config/alert_rules.yml"))
    end

    # Tests swap thresholds with Rules.override({ ... }) { ... }.
    def override(values)
      previous = @config
      @config = config.deep_merge(values.deep_stringify_keys)
      yield
    ensure
      @config = previous
    end

    def load_file(path)
      YAML.safe_load_file(path).freeze
    end

    def cooldown
      config.fetch("cooldown_minutes").to_i.minutes
    end

    def for(rule)
      config.fetch(rule.to_s)
    end
  end
end

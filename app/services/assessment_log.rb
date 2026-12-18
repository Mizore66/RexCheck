# frozen_string_literal: true

# Structured diagnostic logs for refresh, lag, late writes, and recovery.
# Identifiers are included so a single pool can be traced. Raw provider payloads are not.
class AssessmentLog
  def self.emit(event, **fields)
    payload = {
      service: "rexcheck",
      event: event,
      at: Time.current.utc.iso8601
    }.merge(fields)
    Rails.logger.info(payload.to_json)
  end
end

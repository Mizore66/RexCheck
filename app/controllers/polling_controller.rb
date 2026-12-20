# The polling panel on its own, so the dashboard can reload it in place.
class PollingController < ApplicationController
  def show
    render partial: "polling/panel", locals: { schedule: PollSchedule.status }
  end
end

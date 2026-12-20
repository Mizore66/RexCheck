# frozen_string_literal: true

# The live alert feed across every pool.
class AlertsController < ApplicationController
  def index
    scope = PoolAlert.includes(:pool).recent
    @severity = params[:severity].presence_in(PoolAlert::SEVERITIES)
    scope = scope.where(severity: @severity) if @severity
    @alerts = scope.limit(100)
  end
end

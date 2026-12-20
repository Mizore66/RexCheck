module Api
  module V1
    # GET /api/v1/scheduler: the ingestion worker's polling state.
    class SchedulerController < ActionController::API
      def show
        response.headers["Cache-Control"] = "no-store"
        schedule = PollSchedule.status
        render json: { running: !schedule.nil?, poll_grace_seconds: PoolAssessment.poll_grace_seconds }
          .merge(schedule ? schedule.as_json : { fallback: "rails_rotation", ttl_seconds: PoolAssessment.ttl_seconds })
      end
    end
  end
end

module Api
  class ArtifactsController < ApplicationController
    before_action :load_artifact

    def approve
      AgentPipeline.approve!(@artifact, current_user)
      render json: { task: ApiJson.task_detail(@artifact.task.reload, current_user) }
    end

    def approve_and_dispatch
      external_agent =
        if params[:external_agent_id].present?
          Agent.external_workers.find(params[:external_agent_id])
        end

      dispatched_task, target_agent = AgentPipeline.approve_and_dispatch!(
        @artifact,
        current_user,
        external_agent: external_agent
      )

      render json: {
        task: ApiJson.task_detail(@artifact.task.reload, current_user),
        dispatched_task: ApiJson.task(dispatched_task.reload),
        external_agent: ApiJson.agent_summary(target_agent)
      }
    rescue AgentPipeline::DispatchError => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    def reject
      feedback = params.require(:feedback).to_s.strip
      raise ActionController::ParameterMissing, :feedback if feedback.empty?

      AgentPipeline.reject!(@artifact, current_user, feedback)
      render json: { task: ApiJson.task_detail(@artifact.task.reload, current_user) }
    end

    private

    # Only managers of the artifact's project may review agent output.
    def load_artifact
      @artifact = Artifact.joins(:task).merge(Task.accessible_by(current_user)).find(params[:id])
      require_manager!(@artifact.task.project)
      raise Forbidden, "Bu çıktı artık onay beklemiyor" unless @artifact.status == "pending_review"
    end
  end
end

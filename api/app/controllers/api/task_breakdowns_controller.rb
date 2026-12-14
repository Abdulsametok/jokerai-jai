module Api
  class TaskBreakdownsController < ApplicationController
    def preview
      project = find_project!(params[:project_id])
      result = TaskBreakdownService.new(project: project, user: current_user).preview(params[:source_text])
      render json: { breakdown: result }
    rescue Security::InputGuard::InjectionDetected => e
      render json: {
        error: e.message,
        blocked: true,
        matched_rule: e.result.matched_rule
      }, status: :unprocessable_entity
    rescue ArgumentError => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    def apply
      project = find_project!(params[:project_id])
      raw_tasks = params.require(:tasks)
      tasks_payload = Array(raw_tasks).map do |t|
        t.permit(
          :ref, :title, :description, :depends_on, :priority, :effort_size, :estimated_hours,
          :due_in_days, :assignee_id, :agent_executable, :agent_kind, :executor_rationale,
          subtasks: []
        ).to_h
      end
      auto_start = ActiveModel::Type::Boolean.new.cast(params[:auto_start_agents]) || false

      summary = TaskBreakdownService.new(project: project, user: current_user).apply!(
        tasks_payload: tasks_payload,
        auto_start_agents: auto_start
      )

      render json: {
        created_count: summary[:created_count],
        started_agents: summary[:started_agents],
        project: ApiJson.project_detail(project.reload, current_user)
      }, status: :created
    end
  end
end

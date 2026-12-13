module Api
  class ProjectsController < ApplicationController
    def index
      projects = current_user.projects.includes(:owner, :goal, :project_memberships).order(updated_at: :desc)
      render json: { projects: projects.map { |p| ApiJson.project_summary(p, current_user) } }
    end

    def show
      render json: { project: ApiJson.project_detail(find_project!(params[:id]), current_user) }
    end

    # Lightweight polling endpoint for live board synchronization (Render free-plan safe).
    def events
      project = find_project!(params[:id])
      since_id = params[:since_id].to_i
      latest_task_ts = project.tasks.maximum(:updated_at)
      latest_activity_id = project.activities.maximum(:id).to_i
      agent_active = project.tasks.where(agent_state: %w[queued working]).exists?

      recent_events =
        if since_id.positive? && latest_activity_id > since_id
          project.activities
            .where("id > ?", since_id)
            .includes(:actor, :task)
            .order(:id)
            .limit(15)
            .map do |a|
              {
                id: a.id,
                action: a.action,
                task_id: a.task_id,
                task_title: a.task&.title,
                actor_name: a.actor ? a.actor.name : "JokerAI",
                by_agent: a.actor_id.nil?,
                data: a.data,
                created_at: a.created_at
              }
            end
        else
          []
        end

      version = [
        project.updated_at.to_i,
        latest_task_ts.to_i,
        latest_activity_id,
        agent_active ? 1 : 0
      ].join("-")

      render json: {
        version: version,
        latest_activity_id: latest_activity_id,
        agent_active: agent_active,
        server_time: Time.current.iso8601,
        events: recent_events
      }
    end

    def create
      project = Project.new(project_params.merge(owner: current_user))
      project.color ||= Project::COLORS.sample
      project.save!
      Activity.log!(project: project, actor: current_user, action: "project_created", data: { name: project.name })
      render json: { project: ApiJson.project_detail(project, current_user) }, status: :created
    end

    def update
      project = find_project!(params[:id])
      require_manager!(project)
      project.update!(project_params)
      render json: { project: ApiJson.project_detail(project, current_user) }
    end

    def destroy
      project = find_project!(params[:id])
      raise Forbidden, "Projeyi sadece sahibi silebilir" unless project.role_for(current_user) == "owner"

      project.destroy!
      head :no_content
    end

    private

    def project_params
      params.require(:project).permit(:name, :description, :color, :due_on)
    end
  end
end

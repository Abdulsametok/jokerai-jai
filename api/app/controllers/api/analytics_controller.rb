module Api
  # Team workload balance + AI time/cost savings analytics scoped to projects
  # the current user belongs to.
  class AnalyticsController < ApplicationController
    MINUTES_SAVED = {
      "plan" => 60,
      "execute" => 45,
      "revise" => 15,
      "next_step" => 10,
      "breakdown" => 30,
      "status_update" => 15
    }.freeze

    # Average OpenAI call cost benchmark (~$0.00055/run) for estimating savings from 0-token & free runs.
    BENCHMARK_DEEP_CALL_USD = 0.00055
    DEFAULT_TASK_HOURS = 2.0

    def show
      projects = current_user.projects.includes(:tasks, :project_memberships).order(updated_at: :desc)
      project_ids = projects.map(&:id)
      today = Date.current

      top_tasks = Task.where(project_id: project_ids, parent_id: nil).includes(:assignee, :artifacts).to_a
      open_tasks = top_tasks.reject(&:completed?)

      # Team members across accessible projects
      member_ids = ProjectMembership.where(project_id: project_ids).distinct.pluck(:user_id)
      users = User.where(id: member_ids).includes(:team).order(:name)

      tasks_by_user = top_tasks.group_by(&:assignee_id)
      members = users.map do |u|
        utasks = tasks_by_user[u.id] || []
        uopen = utasks.reject(&:completed?)
        uoverdue = uopen.select { |t| t.due_on.present? && t.due_on < today }
        ucompleted = utasks.select(&:completed?)
        uawaiting = uopen.select { |t| t.agent_state == "awaiting_review" }
        explicit_hours = uopen.sum { |t| (t.estimated_hours || 0).to_f }
        effective_hours = uopen.sum { |t| (t.estimated_hours || DEFAULT_TASK_HOURS).to_f }
        agent_assisted = utasks.count { |t| t.agent_executable || t.artifacts.any? }

        load_level =
          if uopen.size >= 7 || effective_hours > 30.0 || uoverdue.size >= 2
            "overloaded"
          elsif uopen.size >= 4 || effective_hours > 16.0 || uoverdue.size == 1
            "busy"
          else
            "balanced"
          end

        capacity_percent = [ ((effective_hours / 32.0) * 100.0).round, 100 ].min

        {
          user: ApiJson.user(u).merge(skills: u.skills),
          open_tasks: uopen.size,
          overdue_tasks: uoverdue.size,
          completed_tasks: ucompleted.size,
          awaiting_review_tasks: uawaiting.size,
          explicit_open_hours: explicit_hours.round(1),
          estimated_open_hours: effective_hours.round(1),
          capacity_percent: capacity_percent,
          agent_assisted_tasks: agent_assisted,
          load_level: load_level
        }
      end.sort_by { |m| [ -m[:overdue_tasks], -m[:estimated_open_hours], -m[:open_tasks] ] }

      # AI runs across accessible projects/goals
      goal_ids = projects.filter_map { |p| p.goal&.id }
      task_ids = top_tasks.map(&:id)
      runs = AgentRun.where(task_id: task_ids).or(AgentRun.where(goal_id: goal_ids))
      ok_runs = runs.where(status: "ok")

      total_runs = runs.count
      repeatable_runs = runs.where(execution_mode: "repeatable").count
      light_runs = runs.where(execution_mode: "light_generative").count
      deep_runs = runs.where(execution_mode: "deep_generative").count
      blocked_runs = runs.where(execution_mode: "blocked_injection").count
      handoff_runs = runs.where(execution_mode: "human_handoff").count

      minutes_saved = ok_runs.group(:kind).count.sum { |kind, count| MINUTES_SAVED.fetch(kind, 0) * count }
      zero_token_runs = repeatable_runs + blocked_runs
      zero_token_rate = total_runs.zero? ? 0.0 : ((zero_token_runs.to_f / total_runs) * 100.0).round(1)
      total_cost = ok_runs.sum(:cost_usd).to_f.round(6)
      estimated_cost_saved = ((repeatable_runs + light_runs + blocked_runs) * BENCHMARK_DEEP_CALL_USD).round(5)
      approved_outputs = Artifact.where(task_id: task_ids, status: "approved").count

      agent_tasks = top_tasks.count(&:agent_executable)
      human_tasks = top_tasks.size - agent_tasks

      project_rows = projects.map do |p|
        ptasks = top_tasks.select { |t| t.project_id == p.id }
        popen = ptasks.reject(&:completed?)
        poverdue = popen.count { |t| t.due_on.present? && t.due_on < today }
        pagent = ptasks.count(&:agent_executable)
        phours = popen.sum { |t| (t.estimated_hours || DEFAULT_TASK_HOURS).to_f }.round(1)
        {
          id: p.id,
          name: p.name,
          color: p.color,
          total_tasks: ptasks.size,
          open_tasks: popen.size,
          overdue_tasks: poverdue,
          agent_tasks: pagent,
          human_tasks: ptasks.size - pagent,
          estimated_open_hours: phours,
          progress_percent: p.progress[:percent]
        }
      end

      render json: {
        summary: {
          total_open_tasks: open_tasks.size,
          total_overdue_tasks: open_tasks.count { |t| t.due_on.present? && t.due_on < today },
          unassigned_open_tasks: open_tasks.count { |t| t.assignee_id.nil? },
          overloaded_members: members.count { |m| m[:load_level] == "overloaded" },
          estimated_hours_saved: (minutes_saved / 60.0).round(1),
          estimated_minutes_saved: minutes_saved
        },
        ai_savings: {
          total_runs: total_runs,
          approved_outputs: approved_outputs,
          repeatable_runs: repeatable_runs,
          light_runs: light_runs,
          deep_runs: deep_runs,
          blocked_runs: blocked_runs,
          handoff_runs: handoff_runs,
          zero_token_runs: zero_token_runs,
          zero_token_rate: zero_token_rate,
          total_cost_usd: total_cost,
          estimated_cost_saved_usd: estimated_cost_saved,
          agent_tasks: agent_tasks,
          human_tasks: human_tasks,
          agent_share_percent: top_tasks.empty? ? 0 : ((agent_tasks.to_f / top_tasks.size) * 100.0).round
        },
        members: members,
        projects: project_rows
      }
    end
  end
end

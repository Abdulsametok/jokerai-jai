module Api
  # Secure callback endpoints invoked directly by the GitHub Actions
  # `jokerai-claude.yml` workflow using a short-lived signed `task_token`.
  class GithubActionsController < ApplicationController
    allow_unauthenticated_access
    skip_before_action :verify_request_origin
    before_action :authenticate_task_token!

    # GET /api/github/actions/tasks/:id
    def show_task
      task = @authorized_task
      dep_artifacts = TaskExecutor.collect_dependency_artifacts(task)
      dep_titles = dep_artifacts.map { |d| d[:title] }
      project_approved = Artifact
        .joins(:task)
        .where(status: "approved", tasks: { project_id: task.project_id })
        .where.not(task_id: task.id)
        .includes(:task)
        .order(reviewed_at: :desc, id: :desc)
        .limit(5)
        .reject { |a| dep_titles.include?(a.task.title) }
        .map { |a| { title: "#{a.task.title} — #{a.title}", content: a.content.to_s.first(4500) } }

      all_plans = dep_artifacts + project_approved
      plan_markdown = all_plans.map { |p| "### #{p[:title]}\n\n#{p[:content]}" }.join("\n\n---\n\n")

      comments = task.comments
        .reject { |c| c.body.to_s.lstrip.start_with?(Security::InputGuard::GUARD_COMMENT_PREFIX) }
        .last(8)
        .map { |c| { by_agent: c.by_agent, author: c.author&.name, body: c.body.to_s.first(1000) } }

      latest_rejected = task.artifacts.where(status: "rejected").order(:version).last
      untrusted_context = {
        project: { id: task.project.id, name: task.project.name, description: task.project.description },
        subtasks: task.subtasks.map { |s| { id: s.id, title: s.title, completed: s.completed? } },
        comments: comments,
        revision_feedback: latest_rejected&.feedback
      }

      render json: {
        task: {
          id: task.id,
          title: task.title,
          description: task.description,
          priority: task.priority,
          agent_kind: task.agent_kind,
          github_branch: task.github_branch,
          project: { id: task.project.id, name: task.project.name, github_repo: task.project.github_repo_full_name }
        },
        plan_markdown: plan_markdown,
        untrusted_data: Security::InputGuard.wrap_untrusted(untrusted_context, tag: "untrusted_data")
      }
    end

    # POST /api/github/actions/tasks/:id/callback
    def callback
      task = @authorized_task
      result_status = params[:status].to_s.strip.downcase.presence || "completed"
      summary = params[:summary].to_s.strip
      pr_url = params[:pr_url].to_s.strip.presence
      branch = params[:branch].to_s.strip.presence || task.github_branch
      run_url = params[:run_url].to_s.strip.presence || task.github_workflow_run_url
      artifacts = normalize_artifacts(params[:artifacts])

      if result_status == "failed"
        err_reason = summary.presence || "GitHub Actions Claude Code çalışması başarısız oldu."
        run = AgentRun.create!(
          kind: "execute",
          model: "github-actions:claude-code",
          tokens_in: 0,
          tokens_out: 0,
          cost_usd: 0.0,
          duration_ms: elapsed_ms(task),
          status: "error",
          error: err_reason.first(500),
          execution_mode: "human_handoff",
          decision_reason: err_reason,
          confidence_score: 0.5,
          user: task.assignee,
          goal: task.project.goal,
          task: task
        )
        task.update!(
          external_execution_status: "failed",
          agent_result_summary: err_reason,
          agent_artifacts: artifacts,
          github_workflow_run_url: run_url,
          github_branch: branch
        )
        AgentPipeline.record_human_handoff!(task, run, { "handoff_reason" => err_reason })
        return render json: { ok: true, agent_state: task.reload.agent_state }
      end

      effective_summary = summary.presence || "GitHub Actions (Claude Code) planı uygulayıp Pull Request oluşturdu."
      Task.transaction do
        run = AgentRun.create!(
          kind: "execute",
          model: "github-actions:claude-code",
          tokens_in: 0,
          tokens_out: 0,
          cost_usd: 0.0,
          duration_ms: elapsed_ms(task),
          status: "ok",
          execution_mode: "external_worker",
          decision_reason: "GitHub Actions (#{task.project.github_repo_full_name}) Claude Code Action görevi tamamladı#{pr_url ? " (#{pr_url})" : ""}.",
          confidence_score: 0.96,
          user: task.assignee,
          goal: task.project.goal,
          task: task
        )

        task.artifacts.where(status: "pending_review").update_all(status: "superseded")
        version = (task.artifacts.maximum(:version) || 0) + 1
        task.artifacts.create!(
          version: version,
          kind: task.agent_kind || "integration",
          title: "#{task.title} (GitHub Claude Code PR)",
          content: render_markdown(task: task, summary: effective_summary, pr_url: pr_url, branch: branch, run_url: run_url, artifacts: artifacts),
          agent_run: run,
          status: "pending_review"
        )

        review = task.project.section_of_kind("review")
        task.move_to!(review, 0) if review && task.parent_id.nil? && task.section_id != review.id
        task.update!(
          agent_state: "awaiting_review",
          external_execution_status: "awaiting_review",
          agent_result_summary: effective_summary,
          agent_artifacts: artifacts,
          github_pr_url: pr_url,
          github_branch: branch,
          github_workflow_run_url: run_url
        )
        task.comments.create!(
          by_agent: true,
          body: "[GitHub Claude Code] #{effective_summary.first(600)}#{pr_url ? "\n\nPull Request: #{pr_url}" : ""}"
        )
        Activity.log!(
          project: task.project,
          task: task,
          action: "artifact_generated",
          data: { version: version, execution_mode: "external_worker", github_pr_url: pr_url }
        )
        task.project.touch
        AgentPipeline.notify_reviewers(task, run: run)
      end

      render json: { ok: true, agent_state: task.reload.agent_state, github_pr_url: task.github_pr_url }
    end

    private

    def authenticate_task_token!
      auth = request.headers["Authorization"].to_s
      token = auth.start_with?("Bearer ") ? auth.delete_prefix("Bearer ").strip : ""
      claims = Github::ActionsDispatcher.verify_task_token(token)
      unless claims && claims["task_id"].to_i == params[:id].to_i
        return render json: { error: "Geçersiz veya süresi dolmuş GitHub Actions token'ı" }, status: :unauthorized
      end

      @authorized_task = Task.find(claims["task_id"])
    end

    def normalize_artifacts(raw)
      Array(raw).first(30).filter_map do |item|
        next unless item.is_a?(ActionController::Parameters) || item.is_a?(Hash)

        h = item.respond_to?(:to_unsafe_h) ? item.to_unsafe_h : item
        h = h.stringify_keys.slice("kind", "label", "title", "path", "url", "summary", "content")
        h.empty? ? nil : h
      end
    end

    def render_markdown(task:, summary:, pr_url:, branch:, run_url:, artifacts:)
      lines = [
        "## #{task.title}",
        "",
        "> **GitHub Actions · Claude Code Action** · Repo: `#{task.project.github_repo_full_name}` · Branch: `#{branch}`"
      ]
      lines << "> **Pull Request:** [PR'ı Görüntüle](#{pr_url})" if pr_url.present?
      lines << "> **Actions Log:** [Workflow Çalışmasını Görüntüle](#{run_url})" if run_url.present?
      lines << ""
      lines << "### Yapılanlar"
      lines << ""
      lines << summary

      files = artifacts.select { |a| a["kind"] == "file" && a["path"].present? }
      if files.any?
        lines << ""
        lines << "### Değişen Dosyalar"
        lines << ""
        files.each { |f| lines << "- `#{f['path']}`#{f['summary'].present? ? " (#{f['summary']})" : ""}" }
      end

      lines.join("\n")
    end

    def elapsed_ms(task)
      return 0 unless task.updated_at

      ((Time.current - task.updated_at) * 1000).round.clamp(0, 86_400_000)
    end
  end
end

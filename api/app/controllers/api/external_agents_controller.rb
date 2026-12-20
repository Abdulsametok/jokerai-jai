module Api
  # Pull-Queue & Heartbeat bridge for local/IDE external coding agents
  # (Cursor, Claude Code, Antigravity, custom MCP/CLI workers).
  # Authenticates via `Authorization: Bearer <agent_token>` instead of browser cookies.
  class ExternalAgentsController < ApplicationController
    allow_unauthenticated_access
    skip_before_action :verify_request_origin
    before_action :authenticate_external_agent!

    # POST /api/external_agents/heartbeat
    def heartbeat
      now = Time.current
      active_task = current_agent.current_task
      still_working = active_task.present? && active_task.external_execution_status == "in_progress_by_agent"

      current_agent.update!(
        last_heartbeat_at: now,
        status: still_working ? "busy" : "online",
        current_task_id: still_working ? active_task.id : nil
      )

      render json: {
        ok: true,
        status: current_agent.effective_status(reference_time: now),
        agent: ApiJson.agent(current_agent),
        system_prompt: current_agent.system_prompt,
        specialties: Array(current_agent.specialties),
        current_task_id: current_agent.current_task_id,
        server_time: now.iso8601
      }
    end

    # GET /api/external_agents/tasks/next
    def next_task
      now = Time.current
      current_agent.update!(last_heartbeat_at: now)

      # If this agent is already actively working on a task, return it idempotently.
      if current_agent.current_task&.external_execution_status == "in_progress_by_agent"
        task = current_agent.current_task
        return render json: build_task_payload(task)
      end

      claimed = claim_next_task_for(current_agent, now: now)
      if claimed.nil?
        current_agent.update!(status: "online", current_task_id: nil, last_heartbeat_at: now)
        return render json: {
          task: nil,
          system_prompt: current_agent.system_prompt,
          specialties: Array(current_agent.specialties)
        }
      end

      render json: build_task_payload(claimed)
    end

    # POST /api/external_agents/tasks/:id/complete
    def complete_task
      task = find_agent_task!(params[:id])
      result_status = params[:status].to_s.strip.downcase.presence || "completed"
      summary = params[:summary].to_s.strip
      reason = params[:reason].to_s.strip
      artifacts = normalize_artifacts(params[:artifacts])
      duration_ms = elapsed_since_task_started(task)

      if result_status == "needs_human"
        handoff_reason = reason.presence || summary.presence ||
          "Harici ajan '#{current_agent.name}' görevi insan değerlendirmesine devretti."

        run = AgentRun.create!(
          kind: "execute",
          agent: current_agent,
          model: "external:#{current_agent.slug}",
          tokens_in: 0,
          tokens_out: 0,
          cost_usd: 0.0,
          duration_ms: duration_ms,
          status: "ok",
          execution_mode: "human_handoff",
          decision_reason: handoff_reason,
          confidence_score: 0.9,
          user: task.assignee,
          goal: task.project.goal,
          task: task
        )

        task.update!(
          external_execution_status: "unassigned",
          agent_result_summary: handoff_reason,
          agent_artifacts: artifacts
        )
        AgentPipeline.record_human_handoff!(task, run, { "handoff_reason" => handoff_reason })
        release_agent!(current_agent)

        return render json: {
          ok: true,
          task_id: task.id,
          agent_state: task.reload.agent_state,
          external_execution_status: task.external_execution_status,
          agent_status: current_agent.reload.effective_status
        }
      end

      # Completed -> move to awaiting_review and create reviewable Artifact + AgentRun
      effective_summary = summary.presence || "'#{current_agent.name}' harici ajanı görevi tamamladı ve onayınıza sundu."
      decision_reason = reason.presence ||
        "Harici ajan '#{current_agent.name}' (#{current_agent.slug}) görevi yerel çalışma ortamında tamamladı."

      Task.transaction do
        run = AgentRun.create!(
          kind: "execute",
          agent: current_agent,
          model: "external:#{current_agent.slug}",
          tokens_in: 0,
          tokens_out: 0,
          cost_usd: 0.0,
          duration_ms: duration_ms,
          status: "ok",
          execution_mode: "external_worker",
          decision_reason: decision_reason,
          confidence_score: 0.95,
          user: task.assignee,
          goal: task.project.goal,
          task: task
        )

        task.artifacts.where(status: "pending_review").update_all(status: "superseded")
        version = (task.artifacts.maximum(:version) || 0) + 1
        task.artifacts.create!(
          version: version,
          kind: task.agent_kind || "draft",
          title: "#{task.title} (#{current_agent.name})",
          content: render_artifact_markdown(task: task, summary: effective_summary, artifacts: artifacts),
          agent_run: run,
          status: "pending_review"
        )

        review = task.project.section_of_kind("review")
        task.move_to!(review, 0) if review && task.parent_id.nil? && task.section_id != review.id
        task.update!(
          agent_state: "awaiting_review",
          external_execution_status: "awaiting_review",
          agent_result_summary: effective_summary,
          agent_artifacts: artifacts
        )
        task.comments.create!(by_agent: true, body: "[#{current_agent.name}] #{effective_summary}")
        Activity.log!(
          project: task.project,
          task: task,
          action: "artifact_generated",
          data: { version: version, execution_mode: "external_worker", agent_name: current_agent.name }
        )
        task.project.touch
        AgentPipeline.notify_reviewers(task, run: run)
        release_agent!(current_agent)
      end

      render json: {
        ok: true,
        task_id: task.id,
        agent_state: task.reload.agent_state,
        external_execution_status: task.external_execution_status,
        agent_status: current_agent.reload.effective_status
      }
    end

    # POST /api/external_agents/tasks/:id/fail
    def fail_task
      task = find_agent_task!(params[:id])
      error_message = params[:error].presence || params[:reason].presence || params[:summary].presence ||
        "Harici ajan '#{current_agent.name}' görevi yürütürken hata bildirdi."
      artifacts = normalize_artifacts(params[:artifacts])
      duration_ms = elapsed_since_task_started(task)

      handoff_reason = "Harici ajan '#{current_agent.name}' görevi tamamlayamadı: #{error_message.to_s.first(240)}"

      run = AgentRun.create!(
        kind: "execute",
        agent: current_agent,
        model: "external:#{current_agent.slug}",
        tokens_in: 0,
        tokens_out: 0,
        cost_usd: 0.0,
        duration_ms: duration_ms,
        status: "error",
        error: error_message.to_s.first(500),
        execution_mode: "human_handoff",
        decision_reason: handoff_reason,
        confidence_score: 0.5,
        user: task.assignee,
        goal: task.project.goal,
        task: task
      )

      task.update!(
        external_execution_status: "failed",
        agent_result_summary: handoff_reason,
        agent_artifacts: artifacts
      )
      AgentPipeline.record_human_handoff!(task, run, { "handoff_reason" => handoff_reason })
      release_agent!(current_agent)

      render json: {
        ok: true,
        task_id: task.id,
        agent_state: task.reload.agent_state,
        external_execution_status: task.external_execution_status,
        agent_status: current_agent.reload.effective_status
      }
    end

    private

    def current_agent
      @current_agent
    end

    def authenticate_external_agent!
      auth = request.headers["Authorization"].to_s
      token = auth.start_with?("Bearer ") ? auth.delete_prefix("Bearer ").strip : ""
      @current_agent = Agent.authenticate_by_token(token)
      return if @current_agent

      render json: { error: "Geçersiz veya devre dışı bırakılmış ajan token'ı" }, status: :unauthorized
    end

    def find_agent_task!(id)
      task = Task.find(id)
      allowed = task.assigned_agent_id == current_agent.id || current_agent.current_task_id == task.id
      raise Forbidden, "Bu görev mevcut harici ajana atanmamış" unless allowed

      task
    end

    def claim_next_task_for(agent, now:)
      # 1) Directly assigned queued tasks first
      direct_candidates = Task.open
        .where(assigned_agent_id: agent.id, external_execution_status: "queued_for_agent")
        .order(:updated_at, :id)
        .limit(10)
        .to_a

      # 2) Unassigned queued tasks matching this agent's specialties
      unassigned_candidates = Task.open
        .where(assigned_agent_id: nil, external_execution_status: "queued_for_agent")
        .order(:updated_at, :id)
        .limit(20)
        .to_a
        .select { |t| task_matches_agent_specialties?(t, agent) }

      (direct_candidates + unassigned_candidates).each do |candidate|
        claimed = try_claim_task(candidate, agent, now: now)
        return claimed if claimed
      end

      nil
    end

    def try_claim_task(candidate, agent, now:)
      Task.transaction do
        task = Task.lock.find(candidate.id)
        return nil unless task.external_execution_status == "queued_for_agent"
        return nil if task.assigned_agent_id.present? && task.assigned_agent_id != agent.id

        # Defense-in-depth InputGuard scan right before handing task to external worker.
        comments = task.comments.to_a
        dep_artifacts = TaskExecutor.collect_dependency_artifacts(task)
        rejected = task.artifacts.where(status: "rejected").order(:version).last
        guard = Security::InputGuard.scan(
          task: task,
          comments: comments,
          dependency_artifacts: dep_artifacts,
          revision_feedback: rejected&.feedback
        )
        if guard.blocked?
          task.update!(external_execution_status: "failed")
          AgentPipeline.record_blocked_execution!(task, guard, revision_of: rejected)
          return nil
        end

        task.update!(
          assigned_agent_id: agent.id,
          external_execution_status: "in_progress_by_agent",
          agent_state: "working"
        )
        agent.update!(
          status: "busy",
          current_task_id: task.id,
          last_heartbeat_at: now
        )
        Activity.log!(
          project: task.project,
          task: task,
          action: "task_updated",
          data: { external_agent: agent.name, external_execution_status: "in_progress_by_agent" }
        )
        task.project.touch
        task
      end
    end

    def task_matches_agent_specialties?(task, agent)
      specs = Array(agent.specialties).map { |s| s.to_s.downcase.strip }
      return false if specs.empty?
      return true if (specs & HybridExecutionRouter::WILDCARD_SPECIALTIES).any?

      text = "#{task.title} #{task.description}".strip
      HybridExecutionRouter.matching_specialties_for(agent, text: text, agent_kind: task.agent_kind).any?
    end

    def build_task_payload(task)
      comments = task.comments
        .reject { |c| c.body.to_s.lstrip.start_with?(Security::InputGuard::GUARD_COMMENT_PREFIX) }
        .last(10)
        .map { |c| { by_agent: c.by_agent, author: c.author&.name, body: c.body.to_s.first(1000), created_at: c.created_at } }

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
        .map { |a| { task_title: a.task.title, title: a.title, kind: a.kind, content: a.content.to_s.first(4000) } }

      latest_rejected = task.artifacts.where(status: "rejected").order(:version).last

      untrusted_context = {
        project: {
          id: task.project.id,
          name: task.project.name,
          description: task.project.description
        },
        subtasks: task.subtasks.map { |s| { id: s.id, title: s.title, completed: s.completed? } },
        comments: comments,
        dependency_artifacts: dep_artifacts,
        approved_project_artifacts: project_approved,
        revision_feedback: latest_rejected&.feedback
      }

      {
        task: {
          id: task.id,
          title: task.title,
          description: task.description,
          priority: task.priority,
          agent_kind: task.agent_kind,
          due_on: task.due_on,
          external_execution_status: task.external_execution_status,
          project: { id: task.project.id, name: task.project.name }
        },
        agent: {
          id: current_agent.id,
          name: current_agent.name,
          slug: current_agent.slug,
          system_prompt: current_agent.system_prompt,
          specialties: Array(current_agent.specialties)
        },
        system_prompt: current_agent.system_prompt,
        untrusted_data: Security::InputGuard.wrap_untrusted(untrusted_context, tag: "untrusted_data")
      }
    end

    def normalize_artifacts(raw)
      Array(raw).first(30).filter_map do |item|
        case item
        when String
          val = item.strip
          next if val.blank?

          val.start_with?("http://", "https://") ? { "kind" => "link", "label" => val, "url" => val } : { "kind" => "file", "path" => val }
        when ActionController::Parameters, Hash
          h = item.respond_to?(:to_unsafe_h) ? item.to_unsafe_h : item
          h = h.stringify_keys.slice("kind", "label", "title", "path", "url", "summary", "content")
          next if h.empty?

          h["kind"] ||= h["url"].present? ? "link" : (h["path"].present? ? "file" : "note")
          h
        end
      end
    end

    def render_artifact_markdown(task:, summary:, artifacts:)
      lines = [
        "## #{task.title}",
        "",
        "> **Harici Ajan:** `#{current_agent.name}` (`#{current_agent.slug}`)",
        "",
        "### Çalışma Özeti",
        "",
        summary
      ]

      if artifacts.any?
        lines << ""
        lines << "### Üretilen Çıktılar & Değişiklikler"
        lines << ""
        artifacts.each do |art|
          label = art["label"] || art["title"] || art["path"] || art["url"] || "Çıktı"
          if art["url"].present?
            lines << "- **[#{art['kind'] || 'link'}]** [#{label}](#{art['url']})#{art['summary'].present? ? " — #{art['summary']}" : ""}"
          elsif art["path"].present?
            lines << "- **[#{art['kind'] || 'file'}]** `#{art['path']}`#{art['summary'].present? ? " — #{art['summary']}" : ""}"
          else
            lines << "- **[#{art['kind'] || 'note'}]** #{label}#{art['content'].present? ? ": #{art['content']}" : ""}"
          end
        end
      end

      lines.join("\n")
    end

    def elapsed_since_task_started(task)
      return 0 unless task.updated_at

      ((Time.current - task.updated_at) * 1000).round.clamp(0, 86_400_000)
    end

    def release_agent!(agent)
      agent.update!(
        status: agent.disabled? ? "disabled" : "online",
        current_task_id: nil,
        last_heartbeat_at: Time.current
      )
    end
  end
end

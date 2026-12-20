# State machine for agent work on a task:
#   idle -> queued -> working -> awaiting_review -> approved (task completed)
#                        |           \-> rejected with feedback -> queued (new version)
#                        +-> blocked (security shield triggered, 0 tokens)
#                        +-> needs_human (honest handoff: missing context or authority limit)
# Completing any task hands the next step a "usable pass" (NextStepJob).
module AgentPipeline
  class DispatchError < StandardError; end

  module_function

  def enqueue_execution(task, revision_of: nil)
    task.update!(agent_state: "queued")
    task.project.touch
    Activity.log!(project: task.project, task: task, action: "agent_queued")
    ExecuteTaskJob.perform_later(task.id, revision_of&.id)
  end

  def execute!(task, revision_of: nil)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    task.update!(agent_state: "working")

    comments = task.comments.to_a
    dependency_artifacts = TaskExecutor.collect_dependency_artifacts(task)

    # GATE 1 (ALWAYS FIRST — NO SHORT-CIRCUIT): Multi-layer prompt injection scan.
    guard = Security::InputGuard.scan(
      task: task,
      comments: comments,
      dependency_artifacts: dependency_artifacts,
      revision_feedback: revision_of&.feedback
    )
    if guard.blocked?
      record_blocked_execution!(task, guard, revision_of: revision_of, started: started)
      return
    end

    # GATE 2: 3-tier hybrid decision router (repeatable vs light vs deep generative).
    decision = HybridExecutionRouter.decide(
      task: task,
      comments: comments,
      dependency_artifacts: dependency_artifacts,
      revision_of: revision_of
    )

    # GATE 3: Execute via chosen engine or enqueue for external pull-worker.
    if decision.mode == "external_worker" && decision.selected_agent
      enqueue_for_external_worker!(task, decision: decision, revision_of: revision_of)
      return
    end

    data, run =
      if decision.mode == "repeatable"
        RepeatableTemplateEngine.new(task, decision: decision).call
      else
        TaskExecutor.new(
          task,
          revision_of: revision_of,
          decision: decision,
          comments: comments,
          dependency_artifacts: dependency_artifacts
        ).call
      end

    # GATE 4: Honest agent & human handoff ("anti-sycophancy") check.
    if data["can_execute"] == false
      record_human_handoff!(task, run, data)
      return
    end

    # GATE 5: Normal artifact delivery & reviewer notification.
    Task.transaction do
      task.artifacts.where(status: "pending_review").update_all(status: "superseded")
      version = (task.artifacts.maximum(:version) || 0) + 1
      task.artifacts.create!(
        version: version, kind: task.agent_kind || "draft", title: data["title"].presence || task.title,
        content: data["content_markdown"], agent_run: run, status: "pending_review"
      )
      review = task.project.section_of_kind("review")
      task.move_to!(review, 0) if review && task.parent_id.nil? && task.section_id != review.id
      task.update!(agent_state: "awaiting_review")
      task.comments.create!(by_agent: true, body: data["summary_comment"]) if data["summary_comment"].present?
      Activity.log!(
        project: task.project, task: task, action: "artifact_generated",
        data: { version: version, execution_mode: run&.execution_mode }
      )
      task.project.touch
      notify_reviewers(task, run: run)
    end
  rescue Security::InputGuard::InjectionDetected => e
    record_blocked_execution!(task, e.result, revision_of: revision_of, started: started)
  rescue StandardError => e
    Rails.logger.error("[AgentPipeline] task #{task.id} failed: #{e.class} #{e.message}")
    task.update_columns(agent_state: "failed", updated_at: Time.current)
    Activity.log!(project: task.project, task: task, action: "agent_failed", data: { error: e.message.first(200) })
  end

  def enqueue_for_external_worker!(task, decision:, revision_of: nil)
    agent = decision.selected_agent
    Task.transaction do
      task.update!(
        assigned_agent: agent,
        external_execution_status: "queued_for_agent",
        agent_state: "queued"
      )
      AgentRun.create!(
        kind: revision_of ? "revise" : "execute",
        agent: agent,
        model: "external:#{agent.slug}",
        tokens_in: 0,
        tokens_out: 0,
        cost_usd: 0.0,
        duration_ms: 0,
        status: "ok",
        execution_mode: "external_worker",
        decision_reason: decision.reason,
        confidence_score: decision.confidence,
        user: task.assignee,
        goal: task.project.goal,
        task: task
      )
      Activity.log!(
        project: task.project,
        task: task,
        action: "agent_queued",
        data: { external_agent: agent.name, external_execution_status: "queued_for_agent" }
      )
      task.project.touch
    end
  end

  def record_blocked_execution!(task, guard_result, revision_of: nil, started: nil)
    duration_ms = started ? ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round : 0
    reason = "Güvenlik Kalkanı: #{guard_result.reason}"

    Task.transaction do
      AgentRun.create!(
        kind: revision_of ? "revise" : "execute",
        model: "security-guard",
        tokens_in: 0,
        tokens_out: 0,
        cost_usd: 0.0,
        duration_ms: duration_ms,
        status: "blocked",
        execution_mode: "blocked_injection",
        decision_reason: reason,
        confidence_score: guard_result.confidence,
        user: task.assignee,
        goal: task.project.goal,
        task: task
      )
      task.update!(agent_state: "blocked")
      task.comments.create!(
        by_agent: true,
        body: "#{Security::InputGuard::GUARD_COMMENT_PREFIX} Bu görevde güvenlik politikasına aykırı/enjeksiyon şüphesi içeren bir ifade tespit edildiği için LLM çağrısı yapılmadan işlem durduruldu.\n\nNeden: #{guard_result.reason}"
      )
      Activity.log!(
        project: task.project, task: task, action: "agent_blocked",
        data: { rule: guard_result.matched_rule, source: guard_result.source }
      )
      task.project.touch
      block_message = "Güvenlik Kalkanı '#{task.title}' görevinde şüpheli yönerge tespit etti ve yürütmeyi engelledi."
      notify_managers(task, kind: "agent_blocked", message: block_message)
      WebhookNotifier.dispatch(
        project: task.project,
        event: "agent_blocked",
        task: task,
        message: block_message,
        details: { execution_mode: "blocked_injection", decision_reason: reason }
      )
    end
  end

  def record_human_handoff!(task, run, data)
    reason = data["handoff_reason"].presence || data["summary_comment"].presence ||
             "Eksik bilgi veya yetki sınırı nedeniyle görev insana devredildi."

    Task.transaction do
      run&.update!(execution_mode: "human_handoff", decision_reason: reason)
      task.update!(agent_state: "needs_human")
      task.comments.create!(
        by_agent: true,
        body: "İnsan müdahalesi gerekiyor: #{reason}"
      )
      Activity.log!(
        project: task.project, task: task, action: "agent_handoff",
        data: { reason: reason.first(200) }
      )
      task.project.touch
      notify_handoff(task, reason)
      WebhookNotifier.dispatch(
        project: task.project,
        event: "human_handoff",
        task: task,
        message: "JokerAI '#{task.title}' görevini insan kararına devretti: #{reason.first(140)}",
        details: { execution_mode: "human_handoff", decision_reason: reason }
      )
    end
  end

  def approve!(artifact, user, trigger_next_steps: true)
    task = artifact.task
    Task.transaction do
      artifact.update!(status: "approved", reviewed_by: user, reviewed_at: Time.current)
      task.update!(agent_state: "approved")
      Activity.log!(project: task.project, task: task, actor: user, action: "artifact_approved", data: { version: artifact.version })
      unless task.completed?
        task.complete!
        TaskEvents.completed(task, user) if trigger_next_steps
      end
    end
  end

  # HITL Approval Gate: approves the planner/report artifact and explicitly
  # dispatches implementation to an external coding agent (e.g. Claude Code CLI)
  # via the pull-queue (`queued_for_agent`).
  def approve_and_dispatch!(artifact, user, external_agent: nil)
    target_agent = resolve_dispatch_external_agent!(external_agent)
    source_task = artifact.task
    project = source_task.project

    # Approve the plan/report artifact without auto-firing other next steps twice.
    approve!(artifact, user, trigger_next_steps: false)

    # Reuse an existing open dependent agent/external task if present; otherwise create one.
    target_task = source_task.dependents.open.where(parent_id: nil)
      .find { |t| t.assigned_agent&.external_worker? || t.agent_executable? }

    if target_task.nil?
      todo = project.section_of_kind("todo") || project.sections.first
      target_task = project.tasks.create!(
        section: todo,
        depends_on: source_task,
        creator: user,
        assignee: user,
        assigned_agent: target_agent,
        title: "Plana göre kodlama: #{source_task.title}".first(190),
        description: "Onaylı '#{artifact.title}' planı/raporu doğrultusunda #{target_agent.name} tarafından kodlanıp doğrulanacak.",
        priority: source_task.priority,
        agent_executable: true,
        agent_kind: "integration"
      )
      Activity.log!(
        project: project,
        task: target_task,
        actor: user,
        action: "task_created",
        data: { title: target_task.title, dispatched_from_task_id: source_task.id, external_agent: target_agent.name }
      )
    else
      target_task.update!(assigned_agent: target_agent, agent_executable: true)
    end

    # Security Gate 1 before placing into external pull-queue.
    comments = target_task.comments.to_a
    dependency_artifacts = TaskExecutor.collect_dependency_artifacts(target_task)
    guard = Security::InputGuard.scan(
      task: target_task,
      comments: comments,
      dependency_artifacts: dependency_artifacts
    )
    if guard.blocked?
      record_blocked_execution!(target_task, guard)
      raise DispatchError, "Güvenlik Kalkanı nedeniyle harici ajana gönderim engellendi: #{guard.reason}"
    end

    decision = HybridExecutionRouter::Decision.new(
      mode: "external_worker",
      reason: "İnsan onay kapısından (HITL) geçirilerek #{user.name} tarafından '#{target_agent.name}' (#{target_agent.slug}) harici kodlama ajanının kuyruğuna gönderildi.",
      confidence: 1.0,
      selected_agent: target_agent,
      matched_specialties: Array(target_agent.specialties),
      fallback_candidates: []
    )
    enqueue_for_external_worker!(target_task, decision: decision)

    [ target_task, target_agent ]
  end

  # HITL Cloud Approval Gate: approves the planner/report artifact and triggers
  # GitHub Actions (Claude Code Action) directly on the project's linked GitHub repo.
  def approve_and_dispatch_github!(artifact, user, api_base_url: nil)
    source_task = artifact.task
    project = source_task.project
    raise DispatchError, "Bu projeye bağlı GitHub reposu yok. Önce proje başlığından GitHub reposu bağlayın." if project.github_repo_full_name.blank?

    approve!(artifact, user, trigger_next_steps: false)

    target_task = source_task.dependents.open.where(parent_id: nil)
      .find { |t| t.agent_executable? || t.assigned_agent&.external_worker? }

    if target_task.nil?
      todo = project.section_of_kind("todo") || project.sections.first
      target_task = project.tasks.create!(
        section: todo,
        depends_on: source_task,
        creator: user,
        assignee: user,
        title: "GitHub Claude Code Uygulaması: #{source_task.title}".first(190),
        description: "Onaylı '#{artifact.title}' planı/raporu temel alınarak #{project.github_repo_full_name} reposunda GitHub Actions Claude Code tarafından uygulanıp PR açılacak.",
        priority: source_task.priority,
        agent_executable: true,
        agent_kind: "integration"
      )
    end

    comments = target_task.comments.to_a
    dependency_artifacts = TaskExecutor.collect_dependency_artifacts(target_task)
    guard = Security::InputGuard.scan(
      task: target_task,
      comments: comments,
      dependency_artifacts: dependency_artifacts
    )
    if guard.blocked?
      record_blocked_execution!(target_task, guard)
      raise DispatchError, "Güvenlik Kalkanı nedeniyle GitHub Actions tetiklemesi engellendi: #{guard.reason}"
    end

    dispatch_info = Github::ActionsDispatcher.new(
      task: target_task,
      user: user,
      api_base_url: api_base_url
    ).dispatch!

    [ target_task, dispatch_info ]
  end

  def resolve_dispatch_external_agent!(explicit_agent)
    if explicit_agent
      raise DispatchError, "Seçilen ajan harici worker değil" unless explicit_agent.external_worker?
      raise DispatchError, "Seçilen harici ajan devre dışı bırakılmış" if explicit_agent.disabled?

      return explicit_agent
    end

    pool = Agent.external_workers.where.not(status: "disabled").order(:priority_order, :id).to_a
    preferred =
      pool.find { |a| a.slug == "claude-code-agent" && a.available_for_external_dispatch? } ||
      pool.find(&:available_for_external_dispatch?) ||
      pool.find { |a| a.slug == "claude-code-agent" } ||
      pool.first

    raise DispatchError, "Kayıtlı harici kodlama ajanı bulunamadı. Önce 'Ajanlarım' sayfasından Claude Code / Cursor ajanı ekleyin." unless preferred

    preferred
  end

  def reject!(artifact, user, feedback)
    task = artifact.task
    artifact.update!(status: "rejected", feedback: feedback, reviewed_by: user, reviewed_at: Time.current)
    Activity.log!(project: task.project, task: task, actor: user, action: "artifact_rejected", data: { feedback: feedback.first(200) })
    enqueue_execution(task, revision_of: artifact)
  end

  def after_completion(task)
    NextStepJob.perform_later(task.id) if task.dependents.open.exists?
  end

  # The usable pass: agent-executable next steps start immediately; human
  # next steps get a ready starting brief and a notification.
  def prepare_next_steps!(task)
    task.dependents.open.where(parent_id: nil).find_each do |next_task|
      # HITL gate: external coding agents wait for explicit human dispatch approval.
      if next_task.assigned_agent&.external_worker?
        Activity.log!(project: next_task.project, task: next_task, action: "next_step_prepared",
          data: { from: task.title, awaiting_hitl_dispatch: true })
        notify_managers(
          next_task,
          kind: "next_step",
          message: "'#{task.title}' onaylandı. '#{next_task.title}' görevi harici ajana (#{next_task.assigned_agent.name}) gönderim onayı bekliyor."
        )
        next
      end

      if next_task.agent_executable
        next unless %w[idle failed].include?(next_task.agent_state)

        Activity.log!(project: next_task.project, task: next_task, action: "next_step_prepared", data: { from: task.title })
        enqueue_execution(next_task)
      else
        prepare_human_step!(task, next_task)
      end
    end
  end

  # A failed or blocked brief must not block the handoff: the assignee is still
  # told the dependency is done.
  def prepare_human_step!(task, next_task)
    message =
      begin
        NextStepBrief.new(task, next_task).call
      rescue Security::InputGuard::InjectionDetected => e
        Rails.logger.warn("[AgentPipeline] brief for task #{next_task.id} blocked by security guard: #{e.message}")
        nil
      rescue StandardError => e
        Rails.logger.error("[AgentPipeline] brief for task #{next_task.id} failed: #{e.class} #{e.message}")
        nil
      end

    if message.present?
      next_task.comments.create!(by_agent: true, body: message)
      Activity.log!(project: next_task.project, task: next_task, action: "next_step_prepared", data: { from: task.title })
    end
    Notification.notify!(user: next_task.assignee, kind: "next_step", task: next_task,
      message: message.present? ? "'#{task.title}' tamamlandı. JokerAI '#{next_task.title}' için başlangıç notunu hazırladı." :
                                  "'#{task.title}' tamamlandı; '#{next_task.title}' artık başlayabilir.")
  end

  def notify_reviewers(task, run: nil)
    msg = "JokerAI '#{task.title}' görevini tamamladı, onayınızı bekliyor."
    notify_managers(task, kind: "approval_requested", message: msg)
    WebhookNotifier.dispatch(
      project: task.project,
      event: "approval_requested",
      task: task,
      message: msg,
      details: { execution_mode: run&.execution_mode, decision_reason: run&.decision_reason }
    )
  end

  def notify_managers(task, kind:, message:)
    managers = task.project.project_memberships.where(role: ProjectMembership::MANAGER_ROLES).includes(:user).map(&:user)
    managers.each do |user|
      Notification.notify!(user: user, kind: kind, task: task, message: message)
    end
  end

  def notify_handoff(task, reason)
    managers = task.project.project_memberships.where(role: ProjectMembership::MANAGER_ROLES).includes(:user).map(&:user)
    recipients = (managers + [ task.assignee ]).compact.uniq(&:id)
    recipients.each do |user|
      Notification.notify!(
        user: user,
        kind: "human_handoff",
        task: task,
        message: "JokerAI '#{task.title}' görevini insan kararına devretti: #{reason.first(120)}"
      )
    end
  end
end

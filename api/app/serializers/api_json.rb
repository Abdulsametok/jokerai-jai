module ApiJson
  module_function

  def user(user)
    return nil unless user

    {
      id: user.id,
      name: user.name,
      email: user.email,
      title: user.title,
      initials: user.initials,
      avatar_color: user.avatar_color,
      team: user.team&.name
    }
  end

  def me(user)
    user(user).merge(
      unread_notifications: user.notifications.unread.count,
      github_connected: user.github_connected?,
      github_username: user.github_username
    )
  end

  def project_summary(project, viewer)
    {
      id: project.id,
      name: project.name,
      description: project.description,
      color: project.color,
      due_on: project.due_on,
      owner: user(project.owner),
      role: project.role_for(viewer),
      progress: project.progress,
      member_count: project.project_memberships.size,
      from_goal: project.goal.present?,
      github_repo_full_name: project.github_repo_full_name,
      github_repo_url: project.github_repo_url,
      github_default_branch: project.github_default_branch,
      github_workflow_installed: project.github_workflow_installed,
      updated_at: project.updated_at
    }
  end

  def project_detail(project, viewer)
    tasks = project.tasks.top_level.includes(:assignee, :assigned_agent, :subtasks, :artifacts).order(:position, :id).to_a
    today = Date.current
    open_tasks = tasks.reject(&:completed?)
    project_summary(project, viewer).merge(
      goal: project.goal && { id: project.goal.id, title: project.goal.title },
      members: project.project_memberships.includes(:user).map { |m| user(m.user).merge(role: m.role) },
      sections: project.sections.map { |s| section(s) },
      tasks: tasks.map { |t| task(t) },
      workload_summary: {
        open_count: open_tasks.size,
        overdue_count: open_tasks.count { |t| t.due_on.present? && t.due_on < today },
        agent_count: open_tasks.count(&:agent_executable),
        human_count: open_tasks.count { |t| !t.agent_executable },
        estimated_open_hours: open_tasks.sum { |t| (t.estimated_hours || 0).to_f }.round(1)
      },
      webhook_count: project.project_webhooks.active.count
    )
  end

  def section(section)
    { id: section.id, name: section.name, kind: section.kind, position: section.position }
  end

  def task(task)
    subtasks = task.subtasks.to_a
    latest = task.artifacts.max_by(&:version)
    {
      id: task.id,
      project_id: task.project_id,
      section_id: task.section_id,
      parent_id: task.parent_id,
      depends_on_id: task.depends_on_id,
      title: task.title,
      description: task.description,
      due_on: task.due_on,
      priority: task.priority,
      estimated_hours: task.estimated_hours&.to_f,
      effort_size: task.effort_size,
      position: task.position,
      completed: task.completed?,
      completed_at: task.completed_at,
      assignee: user(task.assignee),
      assigned_agent_id: task.assigned_agent_id,
      assigned_agent: agent_summary(task.assigned_agent),
      subtask_count: subtasks.size,
      subtask_done: subtasks.count(&:completed?),
      agent_executable: task.agent_executable,
      agent_kind: task.agent_kind,
      agent_state: task.agent_state,
      external_execution_status: task.external_execution_status,
      agent_result_summary: task.agent_result_summary,
      agent_artifacts: Array(task.agent_artifacts),
      github_workflow_run_url: task.github_workflow_run_url,
      github_pr_url: task.github_pr_url,
      github_branch: task.github_branch,
      latest_artifact_status: latest&.status,
      created_at: task.created_at
    }
  end

  def task_detail(task, viewer)
    task(task).merge(
      project: {
        id: task.project.id,
        name: task.project.name,
        color: task.project.color,
        github_repo_full_name: task.project.github_repo_full_name,
        github_repo_url: task.project.github_repo_url,
        github_workflow_installed: task.project.github_workflow_installed
      },
      can_review: task.project.manager?(viewer),
      parent: task.parent && { id: task.parent.id, title: task.parent.title },
      depends_on: task.depends_on && { id: task.depends_on.id, title: task.depends_on.title, completed: task.depends_on.completed? },
      creator: user(task.creator),
      subtasks: task.subtasks.includes(:assignee, :assigned_agent, :artifacts, :subtasks).map { |t| task(t) },
      comments: task.comments.includes(:author).map { |c| comment(c) },
      artifacts: task.artifacts.includes(:reviewed_by, :agent_run).map { |a| artifact(a) },
      latest_agent_run: agent_run(task.agent_runs.includes(:agent).order(:id).last),
      activities: task.activities.includes(:actor).order(created_at: :desc).limit(30).map { |a| activity(a) }
    )
  end

  def comment(comment)
    {
      id: comment.id,
      task_id: comment.task_id,
      body: comment.body,
      by_agent: comment.by_agent,
      author: user(comment.author),
      created_at: comment.created_at
    }
  end

  def activity(activity)
    {
      id: activity.id,
      action: activity.action,
      data: activity.data,
      actor: user(activity.actor),
      by_agent: activity.actor_id.nil?,
      task_id: activity.task_id,
      created_at: activity.created_at
    }
  end

  def notification(notification)
    {
      id: notification.id,
      kind: notification.kind,
      message: notification.message,
      read: notification.read_at.present?,
      actor: user(notification.actor),
      task: notification.task && { id: notification.task.id, title: notification.task.title },
      project: notification.project && { id: notification.project.id, name: notification.project.name },
      created_at: notification.created_at
    }
  end

  def artifact(artifact)
    {
      id: artifact.id,
      task_id: artifact.task_id,
      version: artifact.version,
      kind: artifact.kind,
      title: artifact.title,
      content: artifact.content,
      status: artifact.status,
      feedback: artifact.feedback,
      reviewed_by: user(artifact.reviewed_by),
      reviewed_at: artifact.reviewed_at,
      execution_mode: artifact.agent_run&.execution_mode,
      created_at: artifact.created_at
    }
  end

  def agent(agent)
    return nil unless agent

    {
      id: agent.id,
      name: agent.name,
      slug: agent.slug,
      agent_type: agent.agent_type,
      provider: agent.provider,
      endpoint_url: agent.endpoint_url,
      has_api_key: agent.has_api_key?,
      api_key_masked: agent.masked_api_key,
      llm_model: agent.llm_model,
      system_prompt: agent.system_prompt,
      role_summary: agent.role_summary,
      cost_tier: agent.cost_tier,
      is_system_default: agent.is_system_default?,
      orchestrator_role: agent.orchestrator_role,
      priority_order: agent.priority_order,
      specialties: Array(agent.specialties),
      status: agent.effective_status,
      raw_status: agent.status,
      last_heartbeat_at: agent.last_heartbeat_at,
      current_task_id: agent.current_task_id,
      current_task: agent.current_task && { id: agent.current_task.id, title: agent.current_task.title },
      last_health_check_at: agent.last_health_check_at,
      avg_latency_ms: agent.avg_latency_ms,
      last_error_message: agent.last_error_message,
      created_at: agent.created_at,
      updated_at: agent.updated_at
    }
  end

  def agent_summary(agent)
    return nil unless agent

    {
      id: agent.id,
      name: agent.name,
      slug: agent.slug,
      agent_type: agent.agent_type,
      provider: agent.provider,
      llm_model: agent.llm_model,
      cost_tier: agent.cost_tier,
      is_system_default: agent.is_system_default?,
      orchestrator_role: agent.orchestrator_role,
      priority_order: agent.priority_order,
      specialties: Array(agent.specialties),
      role_summary: agent.role_summary,
      status: agent.effective_status,
      last_heartbeat_at: agent.last_heartbeat_at,
      current_task_id: agent.current_task_id,
      avg_latency_ms: agent.avg_latency_ms
    }
  end

  def agent_run(run)
    return nil unless run

    {
      id: run.id,
      kind: run.kind,
      model: run.model,
      status: run.status,
      execution_mode: run.execution_mode,
      decision_reason: run.decision_reason,
      confidence_score: run.confidence_score,
      tokens_in: run.tokens_in.to_i,
      tokens_out: run.tokens_out.to_i,
      cost_usd: run.cost_usd.to_f,
      duration_ms: run.duration_ms.to_i,
      latency_ms: run.duration_ms.to_i,
      agent_id: run.agent_id,
      agent: agent_summary(run.agent),
      created_at: run.created_at
    }
  end

  def goal(goal)
    {
      id: goal.id,
      title: goal.title,
      context: goal.context,
      deadline: goal.deadline,
      status: goal.status,
      plan: goal.plan,
      error: goal.error,
      project_id: goal.project_id,
      created_at: goal.created_at
    }
  end
end

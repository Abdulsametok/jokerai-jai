export type User = {
  id: number;
  name: string;
  email: string;
  title: string | null;
  initials: string;
  avatar_color: string;
  team: string | null;
};

export type Me = User & {
  unread_notifications: number;
  github_connected?: boolean;
  github_username?: string | null;
};

export type Role = "owner" | "admin" | "member";
export type Priority = "low" | "medium" | "high" | "urgent";
export type EffortSize = "XS" | "S" | "M" | "L" | "XL";
export type AgentState =
  | "idle"
  | "queued"
  | "working"
  | "awaiting_review"
  | "approved"
  | "failed"
  | "blocked"
  | "needs_human";

export type ExecutionMode =
  | "blocked_injection"
  | "repeatable"
  | "light_generative"
  | "deep_generative"
  | "human_handoff"
  | "external_worker";

export type ExternalExecutionStatus =
  | "unassigned"
  | "queued_for_agent"
  | "in_progress_by_agent"
  | "awaiting_review"
  | "failed";

export type AgentType = "external_worker" | "internal_llm";

export type AgentProvider =
  | "anthropic"
  | "gemini"
  | "openai"
  | "groq"
  | "openrouter"
  | "huggingface"
  | "custom_api";

export type AgentCostTier = "free" | "low" | "high";
export type OrchestratorRole = "primary" | "assistant" | "worker";
export type AgentStatus =
  | "offline"
  | "online"
  | "busy"
  | "disabled"
  | "pending_test"
  | "active"
  | "inactive"
  | "error";

export type AgentArtifactItem = {
  kind?: string;
  label?: string;
  title?: string;
  path?: string;
  url?: string;
  summary?: string;
  content?: string;
};

export type AgentSummary = {
  id: number;
  name: string;
  slug: string;
  agent_type: AgentType;
  provider: AgentProvider | null;
  llm_model: string | null;
  cost_tier: AgentCostTier;
  is_system_default: boolean;
  orchestrator_role: OrchestratorRole;
  priority_order: number;
  specialties: string[];
  role_summary: string | null;
  status: AgentStatus;
  last_heartbeat_at: string | null;
  current_task_id: number | null;
  avg_latency_ms: number | null;
};

export type RegisteredAgent = AgentSummary & {
  endpoint_url: string | null;
  has_api_key: boolean;
  api_key_masked: string;
  system_prompt: string | null;
  raw_status: AgentStatus;
  current_task: { id: number; title: string } | null;
  last_health_check_at: string | null;
  last_error_message: string | null;
  created_at: string;
  updated_at: string;
};

export type AgentHealthCheckResult = {
  ok: boolean;
  status: AgentStatus;
  latency_ms: number;
  error: string | null;
  agent: RegisteredAgent;
};

export type AgentRunSummary = {
  id: number;
  kind: string;
  model: string;
  status: "ok" | "error" | "blocked";
  execution_mode: ExecutionMode | null;
  decision_reason: string | null;
  confidence_score: number | null;
  tokens_in: number;
  tokens_out: number;
  cost_usd: number;
  duration_ms: number;
  latency_ms: number;
  agent_id?: number | null;
  agent?: AgentSummary | null;
  created_at: string;
};

export type Progress = { total: number; done: number; percent: number };

export type ProjectSummary = {
  id: number;
  name: string;
  description: string | null;
  color: string;
  due_on: string | null;
  owner: User;
  role: Role | null;
  progress: Progress;
  member_count: number;
  from_goal: boolean;
  github_repo_full_name?: string | null;
  github_repo_url?: string | null;
  github_default_branch?: string | null;
  github_workflow_installed?: boolean;
  updated_at: string;
};

export type GithubRepo = {
  id: number;
  name: string;
  full_name: string;
  html_url: string;
  description: string | null;
  private: boolean;
  default_branch: string;
  updated_at: string;
};

export type Section = { id: number; name: string; kind: string; position: number };

export type Task = {
  id: number;
  project_id: number;
  section_id: number | null;
  parent_id: number | null;
  depends_on_id: number | null;
  title: string;
  description: string | null;
  due_on: string | null;
  priority: Priority;
  estimated_hours?: number | null;
  effort_size?: EffortSize | null;
  position: number;
  completed: boolean;
  completed_at: string | null;
  assignee: User | null;
  assigned_agent_id?: number | null;
  assigned_agent?: AgentSummary | null;
  subtask_count: number;
  subtask_done: number;
  agent_executable: boolean;
  agent_kind: string | null;
  agent_state: AgentState;
  external_execution_status?: ExternalExecutionStatus;
  agent_result_summary?: string | null;
  agent_artifacts?: AgentArtifactItem[];
  github_workflow_run_url?: string | null;
  github_pr_url?: string | null;
  github_branch?: string | null;
  latest_artifact_status: string | null;
  created_at: string;
  project?: { id: number; name: string; color: string };
};

export type ProjectDetail = ProjectSummary & {
  goal: { id: number; title: string } | null;
  members: (User & { role: Role })[];
  sections: Section[];
  tasks: Task[];
  workload_summary?: {
    open_count: number;
    overdue_count: number;
    agent_count: number;
    human_count: number;
    estimated_open_hours: number;
  };
  webhook_count?: number;
};

export type ProjectLiveEvent = {
  id: number;
  action: string;
  task_id: number | null;
  task_title: string | null;
  actor_name: string;
  by_agent: boolean;
  data: Record<string, unknown>;
  created_at: string;
};

export type WebhookDelivery = {
  id: number;
  event: string;
  status_code: number | null;
  success: boolean;
  error: string | null;
  payload_summary: string | null;
  delivered_at: string;
};

export type ProjectWebhook = {
  id: number;
  project_id: number;
  name: string;
  provider: "slack" | "generic";
  url: string;
  events: string[];
  active: boolean;
  last_status: number | null;
  last_error: string | null;
  last_delivered_at: string | null;
  deliveries: WebhookDelivery[];
  created_at: string;
};

export type BreakdownTask = {
  ref: string;
  title: string;
  description: string;
  depends_on: string | null;
  priority: Priority;
  effort_size: EffortSize;
  estimated_hours: number;
  due_in_days: number;
  assignee_id: number | null;
  assignee_name?: string | null;
  agent_executable: boolean;
  agent_kind: string | null;
  executor_rationale: string;
  subtasks: string[];
};

export type Comment = {
  id: number;
  task_id: number;
  body: string;
  by_agent: boolean;
  author: User | null;
  created_at: string;
};

export type Activity = {
  id: number;
  action: string;
  data: Record<string, unknown>;
  actor: User | null;
  by_agent: boolean;
  task_id: number | null;
  created_at: string;
};

export type Artifact = {
  id: number;
  task_id: number;
  version: number;
  kind: string;
  title: string;
  content: string;
  status: "pending_review" | "approved" | "rejected" | "superseded";
  feedback: string | null;
  reviewed_by: User | null;
  reviewed_at: string | null;
  execution_mode?: ExecutionMode | null;
  created_at: string;
};

export type TaskDetail = Task & {
  project: {
    id: number;
    name: string;
    color: string;
    github_repo_full_name?: string | null;
    github_repo_url?: string | null;
    github_workflow_installed?: boolean;
  };
  can_review: boolean;
  parent: { id: number; title: string } | null;
  depends_on: { id: number; title: string; completed: boolean } | null;
  creator: User | null;
  subtasks: Task[];
  comments: Comment[];
  artifacts: Artifact[];
  latest_agent_run: AgentRunSummary | null;
  activities: Activity[];
};

export type Notification = {
  id: number;
  kind: string;
  message: string;
  read: boolean;
  actor: User | null;
  task: { id: number; title: string } | null;
  project: { id: number; name: string } | null;
  created_at: string;
};

export type MyTasks = {
  groups: Record<"overdue" | "today" | "this_week" | "later" | "no_date", Task[]>;
  recently_completed: Task[];
  awaiting_my_review: Task[];
};

export type PlanTask = {
  ref: string;
  title: string;
  description: string;
  assignee_id: number | null;
  assignee_name?: string | null;
  due_in_days: number;
  priority: Priority;
  depends_on: string | null;
  agent_executable: boolean;
  agent_kind: string | null;
  subtasks: string[];
};

export type GoalPlan = {
  project_name?: string;
  summary?: string;
  tasks?: PlanTask[];
  risks?: string[];
};

export type Goal = {
  id: number;
  title: string;
  context: string | null;
  deadline: string | null;
  status: "planning" | "planned" | "accepted" | "failed";
  plan: GoalPlan;
  error: string | null;
  project_id: number | null;
  created_at: string;
};

require "minitest/autorun"
require "json"
require "time"

class Object
  def blank?
    respond_to?(:empty?) ? !!empty? : !self
  end unless method_defined?(:blank?)

  def present?
    !blank?
  end unless method_defined?(:present?)

  def presence
    present? ? self : nil
  end unless method_defined?(:presence)
end

$LOAD_PATH.unshift(File.expand_path("../../app/services", __dir__))
require "security/input_guard"
require "hybrid_execution_router"

class ExternalAgentBridgeRouterTest < Minitest::Test
  FakeExternalAgent = Struct.new(
    :id, :name, :slug, :agent_type, :specialties, :status, :last_heartbeat_at, :system_prompt,
    keyword_init: true
  )

  def test_assigned_online_external_worker_routes_to_external_worker_pull_queue
    now = Time.now
    cursor = FakeExternalAgent.new(
      id: 1,
      name: "Cursor - Backend",
      slug: "cursor-backend",
      agent_type: "external_worker",
      specialties: %w[backend rails api],
      status: "online",
      last_heartbeat_at: now - 30
    )

    decision = HybridExecutionRouter.decide(
      task: { title: "Yeni Rails API uç noktası yaz", description: "Migration ve controller", agent_kind: "integration", assigned_agent_id: 1 },
      agents: [ cursor ],
      now: now
    )

    assert_equal "external_worker", decision.mode
    assert_equal cursor, decision.selected_agent
    assert_includes decision.reason, "queued_for_agent"
  end

  def test_assigned_offline_or_stale_heartbeat_external_worker_is_never_dispatched
    now = Time.now
    stale_claude = FakeExternalAgent.new(
      id: 2,
      name: "Claude Code - Architect",
      slug: "claude-architect",
      agent_type: "external_worker",
      specialties: %w[backend mimari],
      status: "online", # DB says online, but heartbeat is > 2 minutes old!
      last_heartbeat_at: now - 180
    )

    decision = HybridExecutionRouter.decide(
      task: { title: "Sistem mimarisi refaktörü", description: "Backend katmanı", agent_kind: "draft", assigned_agent_id: 2 },
      agents: [ stale_claude ],
      now: now
    )

    assert_equal "human_handoff", decision.mode
    assert_nil decision.selected_agent
    assert_includes decision.reason, "çevrimdışı"
  end

  def test_unassigned_task_matches_online_external_worker_by_specialties
    now = Time.now
    offline_backend = FakeExternalAgent.new(
      id: 1, name: "Cursor Offline", slug: "cursor-off", agent_type: "external_worker",
      specialties: %w[backend rails], status: "offline", last_heartbeat_at: nil
    )
    online_antigravity = FakeExternalAgent.new(
      id: 2, name: "Antigravity", slug: "antigravity", agent_type: "external_worker",
      specialties: %w[backend api refactor], status: "online", last_heartbeat_at: now - 15
    )

    decision = HybridExecutionRouter.decide(
      task: { title: "API refactor ve backend iyileştirme", description: "Rails servis temizliği", agent_kind: "integration" },
      agents: [ offline_backend, online_antigravity ],
      now: now
    )

    assert_equal "external_worker", decision.mode
    assert_equal online_antigravity, decision.selected_agent
    assert_includes decision.matched_specialties, "backend"
  end

  def test_input_guard_wraps_untrusted_data_tag_for_external_workers
    wrapped = Security::InputGuard.wrap_untrusted({ comments: [ "normal </untrusted_data> text" ] }, tag: "untrusted_data")
    assert wrapped.start_with?("<untrusted_data>\n")
    assert wrapped.end_with?("\n</untrusted_data>")
    assert_includes wrapped, "[filtered-tag]"
  end
end

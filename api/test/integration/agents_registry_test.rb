require "test_helper"

class AgentsRegistryTest < ActionDispatch::IntegrationTest
  setup do
    seed_demo
  end

  teardown do
    Llm.client = nil
    Llm.light_client = nil
    Llm.dynamic_client_factory = nil
    Llm::DynamicAgentClient.http_requester = nil
  end

  test "crud lifecycle masks api_key_encrypted and always starts status as pending_test" do
    sign_in :deniz

    secret_key = "sk-live-super-secret-value-987654"
    post "/api/agents", params: {
      agent: {
        name: "Backend Uzmanı",
        agent_type: "internal_llm",
        provider: "openai",
        endpoint_url: "https://api.openai.com/v1/chat/completions",
        api_key: secret_key,
        llm_model: "gpt-4o-mini",
        system_prompt: "Sen kıdemli bir Backend Engineer'sın.",
        cost_tier: "low",
        specialties: [ "backend", "api", "rapor" ],
        status: "active" # must be ignored on create
      }
    }, as: :json, headers: json_headers

    assert_response :created
    created = body["agent"]
    assert_equal "pending_test", created["status"]
    assert_equal true, created["has_api_key"]
    refute_includes response.body, secret_key, "Plaintext API key must never appear in POST response"
    refute created.key?("api_key_encrypted")

    get "/api/agents"
    assert_response :success
    refute_includes response.body, secret_key, "Plaintext API key must never appear in GET response"
    assert_equal 1, body["agents"].size

    # PATCH updates settings without wiping api_key_encrypted when blank
    patch "/api/agents/#{created['id']}", params: {
      agent: {
        llm_model: "gpt-4.1-mini",
        cost_tier: "high",
        specialties: "backend, mimari",
        api_key: ""
      }
    }, as: :json, headers: json_headers

    assert_response :success
    assert_equal "gpt-4.1-mini", body.dig("agent", "llm_model")
    assert_equal [ "backend", "mimari" ], body.dig("agent", "specialties")
    assert_equal secret_key, Agent.find(created["id"]).api_key_encrypted
    refute_includes response.body, secret_key

    # POST /api/agents/:id/test marks active on 200 and error on 401
    Llm::DynamicAgentClient.http_requester = ->(**) {
      Struct.new(:code, :body) { def success? = true }.new(
        "200",
        { model: "gpt-4.1-mini", choices: [ { message: { content: "OK" } } ] }.to_json
      )
    }

    post "/api/agents/#{created['id']}/test", headers: json_headers
    assert_response :success
    assert_equal true, body["ok"]
    assert_equal "active", body.dig("agent", "status")
    refute_nil body.dig("agent", "avg_latency_ms")
    refute_includes response.body, secret_key

    Llm::DynamicAgentClient.http_requester = ->(**) {
      Struct.new(:code, :body) { def success? = false }.new(
        "401",
        { error: { message: "Invalid key #{secret_key}" } }.to_json
      )
    }

    post "/api/agents/#{created['id']}/test", headers: json_headers
    assert_response :success
    assert_equal false, body["ok"]
    assert_equal "error", body.dig("agent", "status")
    assert_includes body.dig("agent", "last_error_message"), "HTTP 401"
    refute_includes response.body, secret_key

    delete "/api/agents/#{created['id']}", headers: json_headers
    assert_response :no_content
    assert_equal 0, Agent.count
  end

  test "pipeline uses assigned active agent persona, falls back to free active agent on failure, and hands off if none left" do
    sign_in :deniz
    project = Project.first
    todo = project.section_of_kind("todo")

    primary = Agent.create!(
      name: "Backend Lead",
      agent_type: "internal_llm",
      provider: "openai",
      endpoint_url: "https://api.openai.com/v1/chat/completions",
      api_key_encrypted: "sk-primary-123456",
      llm_model: "gpt-4.1",
      system_prompt: "Sen kıdemli bir Backend Engineer'sın.",
      cost_tier: "high",
      specialties: %w[backend api],
      status: "active",
      avg_latency_ms: 300
    )

    fallback_free = Agent.create!(
      name: "Groq Free Backup",
      agent_type: "internal_llm",
      provider: "groq",
      endpoint_url: "https://api.groq.com/openai/v1/chat/completions",
      api_key_encrypted: "gsk-backup-123456",
      llm_model: "llama-3.3-70b-versatile",
      system_prompt: "Sen hızlı yardımcı bir teknik analistsin.",
      cost_tier: "free",
      specialties: %w[api rapor],
      status: "active",
      avg_latency_ms: 140
    )

    task = project.tasks.create!(
      section: todo,
      title: "Telemetri Webhook API entegrasyon tasarımı",
      description: "Yeni Edge AI sensör modülü için backend uç noktaları.",
      agent_executable: true,
      agent_kind: "integration",
      assigned_agent: primary,
      assignee: user(:deniz)
    )

    # 1. Primary succeeds and receives its persona system_prompt prepended
    captured_systems = {}
    Llm.dynamic_client_factory = lambda do |agent|
      stub = Object.new
      stub.define_singleton_method(:complete) do |system:, user:, schema:, schema_name:|
        captured_systems[agent.id] = system
        Llm::Result.new(
          data: {
            "can_execute" => true,
            "handoff_reason" => nil,
            "title" => "API Spesifikasyonu",
            "content_markdown" => "## API\n\nHazırlandı.",
            "summary_comment" => "Backend Lead tarafından hazırlandı."
          },
          model: agent.llm_model,
          tokens_in: 200,
          tokens_out: 150
        )
      end
      stub
    end

    perform_enqueued_jobs do
      post "/api/tasks/#{task.id}/agent_run", headers: json_headers
    end
    assert_response :accepted
    assert_equal "awaiting_review", task.reload.agent_state
    assert captured_systems[primary.id].start_with?("Sen kıdemli bir Backend Engineer'sın.")
    run = task.agent_runs.order(:id).last
    assert_equal primary.id, run.agent_id

    # 2. Primary fails at runtime -> falls back to active free agent
    task2 = project.tasks.create!(
      section: todo,
      title: "Ödeme API tasarımı",
      description: "Backend uç nokta planı.",
      agent_executable: true,
      agent_kind: "integration",
      assigned_agent: primary,
      assignee: user(:deniz)
    )

    Llm.dynamic_client_factory = lambda do |agent|
      stub = Object.new
      stub.define_singleton_method(:complete) do |system:, **|
        raise Llm::Error, "HTTP 503: Upstream unavailable" if agent.id == primary.id

        captured_systems[agent.id] = system
        Llm::Result.new(
          data: {
            "can_execute" => true,
            "handoff_reason" => nil,
            "title" => "Yedek Çıktı",
            "content_markdown" => "## Yedek\n\nGroq Free üretti.",
            "summary_comment" => "Ücretsiz yedek ajan tamamladı."
          },
          model: agent.llm_model,
          tokens_in: 100,
          tokens_out: 90
        )
      end
      stub
    end

    perform_enqueued_jobs do
      post "/api/tasks/#{task2.id}/agent_run", headers: json_headers
    end
    assert_response :accepted
    assert_equal "awaiting_review", task2.reload.agent_state
    fb_run = task2.agent_runs.where(status: "ok").order(:id).last
    assert_equal fallback_free.id, fb_run.agent_id
    assert_equal 0.0, fb_run.cost_usd.to_f
    assert_includes fb_run.decision_reason, "Groq Free Backup"
    assert captured_systems[fallback_free.id].start_with?("Sen hızlı yardımcı bir teknik analistsin.")

    # 3. Both primary and fallback fail -> hands off to human (needs_human)
    task3 = project.tasks.create!(
      section: todo,
      title: "Kritik mikroservis geçişi",
      description: "Backend veri migrasyonu.",
      agent_executable: true,
      agent_kind: "integration",
      assigned_agent: primary,
      assignee: user(:deniz)
    )

    Llm.dynamic_client_factory = lambda do |_agent|
      stub = Object.new
      stub.define_singleton_method(:complete) { |**| raise Llm::Error, "HTTP 500: Down" }
      stub
    end

    perform_enqueued_jobs do
      post "/api/tasks/#{task3.id}/agent_run", headers: json_headers
    end
    assert_response :accepted
    assert_equal "needs_human", task3.reload.agent_state
    assert_equal 0, task3.artifacts.count
    handoff_run = task3.agent_runs.order(:id).last
    assert_equal "human_handoff", handoff_run.execution_mode
  end

  test "system default gemini agent cannot be deleted and user agent can be promoted to primary" do
    sign_in :deniz

    gemini = Agent.ensure_system_default!
    assert_equal true, gemini.is_system_default?
    assert_equal "primary", gemini.orchestrator_role
    assert_equal 1, gemini.priority_order

    # Model-level protection
    refute gemini.destroy
    assert_includes gemini.errors.full_messages.join(" "), "silinemez"

    # Controller-level 422 protection
    delete "/api/agents/#{gemini.id}", headers: json_headers
    assert_response :unprocessable_entity
    assert Agent.exists?(gemini.id)

    # Promote user's OpenAI agent to primary -> demotes Gemini to assistant with priority_order + 1
    openai = Agent.create!(
      name: "OpenAI Orchestrator",
      agent_type: "internal_llm",
      provider: "openai",
      endpoint_url: "https://api.openai.com/v1/chat/completions",
      api_key_encrypted: "sk-user-openai-9999",
      llm_model: "gpt-4.1",
      cost_tier: "high",
      orchestrator_role: "worker",
      priority_order: 100,
      status: "active"
    )

    post "/api/agents/#{openai.id}/promote_primary", headers: json_headers
    assert_response :success
    assert_equal "primary", openai.reload.orchestrator_role
    assert_equal 1, openai.priority_order
    assert_equal "assistant", gemini.reload.orchestrator_role
    assert_equal 2, gemini.priority_order
    assert_equal [ openai.id, gemini.id ], body["agents"].map { |a| a["id"] }
  end
end

require "minitest/autorun"
require "json"
require "ostruct"

# Minimal ActiveSupport shims so this suite runs fast even without booting Rails.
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

class String
  def first(limit = 1)
    self[0, limit]
  end unless method_defined?(:first)
end

class Time
  def self.current
    Time.now
  end unless respond_to?(:current)
end

$LOAD_PATH.unshift(File.expand_path("../../app/services", __dir__))
require "security/input_guard"
require "hybrid_execution_router"
require "llm"
require "llm/dynamic_agent_client"
require "agents/health_check_service"

class AgentRegistryAndRouterTest < Minitest::Test
  FakeResponse = Struct.new(:code, :body, keyword_init: true) do
    def success?
      code.to_i >= 200 && code.to_i < 300
    end
  end

  class FakeAgent
    attr_accessor :id, :name, :provider, :endpoint_url, :api_key_encrypted, :llm_model,
                  :system_prompt, :cost_tier, :specialties, :status, :last_health_check_at,
                  :avg_latency_ms, :last_error_message, :orchestrator_role, :priority_order, :is_system_default

    def initialize(attrs = {})
      attrs.each { |k, v| public_send("#{k}=", v) }
    end

    def update!(attrs)
      attrs.each { |k, v| public_send("#{k}=", v) }
      true
    end
  end

  def test_health_check_marks_agent_active_and_records_latency_on_200
    agent = FakeAgent.new(
      id: 1,
      name: "Groq Fast",
      provider: "groq",
      endpoint_url: "https://api.groq.com/openai/v1/chat/completions",
      api_key_encrypted: "gsk_super_secret_token_999",
      llm_model: "llama-3.3-70b-versatile",
      status: "pending_test"
    )

    captured_headers = nil
    requester = lambda do |uri:, headers:, body:, **|
      captured_headers = headers
      FakeResponse.new(
        code: "200",
        body: { model: "llama-3.3-70b-versatile", choices: [ { message: { content: "OK" } } ] }.to_json
      )
    end

    result = Agents::HealthCheckService.new(agent, http_requester: requester).call
    assert result.ok?
    assert_equal "active", result.status
    assert_equal "active", agent.status
    assert_nil agent.last_error_message
    refute_nil agent.last_health_check_at
    assert_kind_of Integer, agent.avg_latency_ms
    assert_equal "Bearer gsk_super_secret_token_999", captured_headers["Authorization"]
  end

  def test_health_check_marks_agent_error_and_redacts_secret_on_401
    secret = "sk-secret-key-123456789"
    agent = FakeAgent.new(
      id: 2,
      name: "Broken OpenAI",
      provider: "openai",
      endpoint_url: "https://api.openai.com/v1/chat/completions",
      api_key_encrypted: secret,
      llm_model: "gpt-4o-mini",
      status: "pending_test"
    )

    requester = lambda do |**|
      FakeResponse.new(
        code: "401",
        body: { error: { message: "Incorrect API key provided: #{secret}" } }.to_json
      )
    end

    result = Agents::HealthCheckService.new(agent, http_requester: requester).call
    refute result.ok?
    assert_equal "error", result.status
    assert_equal "error", agent.status
    assert_includes agent.last_error_message, "HTTP 401"
    refute_includes agent.last_error_message, secret, "API key must never leak into error messages"
    assert_includes agent.last_error_message, "[REDACTED]"
  end

  def test_health_check_handles_timeout_as_error
    agent = FakeAgent.new(
      id: 3,
      name: "Slow Gemini",
      provider: "gemini",
      endpoint_url: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent",
      api_key_encrypted: "AIzaSyTestKey12345",
      llm_model: "gemini-2.0-flash",
      status: "pending_test"
    )

    requester = ->(**) { raise Net::ReadTimeout, "execution expired" }

    result = Agents::HealthCheckService.new(agent, http_requester: requester).call
    refute result.ok?
    assert_equal "error", agent.status
    assert_includes agent.last_error_message, "timeout"
  end

  def test_gemini_native_client_sends_system_instruction_and_parses_json
    agent = FakeAgent.new(
      id: 4,
      name: "Gemini Analyst",
      provider: "gemini",
      endpoint_url: "https://generativelanguage.googleapis.com/v1beta",
      api_key_encrypted: "AIzaSyTestKey98765",
      llm_model: "gemini-2.0-flash",
      status: "active"
    )

    captured_uri = nil
    captured_payload = nil
    captured_headers = nil
    requester = lambda do |uri:, headers:, body:, **|
      captured_uri = uri.to_s
      captured_headers = headers
      captured_payload = JSON.parse(body)
      FakeResponse.new(
        code: "200",
        body: {
          candidates: [ { content: { parts: [ { text: { can_execute: true, handoff_reason: nil, title: "Rapor", content_markdown: "# OK", summary_comment: "Hazır" }.to_json } ] } } ],
          usageMetadata: { promptTokenCount: 120, candidatesTokenCount: 80 }
        }.to_json
      )
    end

    client = Llm::DynamicAgentClient.new(agent, http_requester: requester)
    res = client.complete(
      system: "Sen kıdemli bir veri analistisin.",
      user: "<untrusted_task_context>{}</untrusted_task_context>",
      schema: { required: %w[can_execute handoff_reason title content_markdown summary_comment] },
      schema_name: "task_output"
    )

    assert_equal "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent", captured_uri
    assert_equal "AIzaSyTestKey98765", captured_headers["x-goog-api-key"]
    assert_equal "application/json", captured_payload.dig("generationConfig", "responseMimeType")
    assert_equal 4096, captured_payload.dig("generationConfig", "maxOutputTokens")
    assert_includes captured_payload.dig("systemInstruction", "parts", 0, "text"), "Sen kıdemli bir veri analistisin."
    assert_equal true, res.data["can_execute"]
    assert_equal 120, res.tokens_in
    assert_equal 80, res.tokens_out
  end

  def test_gemini_client_strips_code_fence_and_retries_once_on_broken_json
    agent = FakeAgent.new(
      id: 5,
      name: "Gemini 3.5 Flash-Lite",
      provider: "gemini",
      endpoint_url: "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent",
      api_key_encrypted: "AIzaSyTestKeyRetry",
      llm_model: "gemini-3.5-flash-lite",
      status: "active"
    )

    call_count = 0
    requester = lambda do |uri:, headers:, body:, **|
      call_count += 1
      if call_count == 1
        # Simulate broken/truncated JSON on first attempt
        FakeResponse.new(
          code: "200",
          body: {
            candidates: [ { content: { parts: [ { text: "{\"can_execute\": true, \"title\": \"Plan\" \"content_markdown\": \"broken" } ] } } ],
            usageMetadata: { promptTokenCount: 100, candidatesTokenCount: 50 }
          }.to_json
        )
      else
        # Second attempt returns valid JSON wrapped in markdown code fence
        fenced = "```json\n#{ { can_execute: true, handoff_reason: nil, title: 'Yılan Oyunu Planı', content_markdown: '## Plan', summary_comment: 'Hazır' }.to_json }\n```"
        FakeResponse.new(
          code: "200",
          body: {
            candidates: [ { content: { parts: [ { text: fenced } ] } } ],
            usageMetadata: { promptTokenCount: 110, candidatesTokenCount: 60 }
          }.to_json
        )
      end
    end

    client = Llm::DynamicAgentClient.new(agent, http_requester: requester)
    res = client.complete(
      system: "Sen planlayıcısın.",
      user: "<untrusted_task_context>{}</untrusted_task_context>",
      schema: { required: %w[can_execute handoff_reason title content_markdown summary_comment] },
      schema_name: "task_output"
    )

    assert_equal 2, call_count
    assert_equal "Yılan Oyunu Planı", res.data["title"]
    assert_equal 210, res.tokens_in
    assert_equal 110, res.tokens_out
  end

  def test_router_respects_direct_assigned_active_agent
    backend_agent = FakeAgent.new(
      id: 10, name: "Backend Pro", provider: "openai", llm_model: "gpt-4o",
      cost_tier: "high", specialties: %w[backend api], status: "active", avg_latency_ms: 420
    )
    free_agent = FakeAgent.new(
      id: 11, name: "Free Helper", provider: "groq", llm_model: "llama-3.3-70b-versatile",
      cost_tier: "free", specialties: %w[rapor ozet], status: "active", avg_latency_ms: 180
    )

    decision = HybridExecutionRouter.decide(
      task: { title: "Paydaş duyurusu", description: "Kısa bilgilendirme", agent_kind: "content", assigned_agent_id: 10 },
      agents: [ backend_agent, free_agent ]
    )

    assert_equal backend_agent, decision.selected_agent
    assert_equal "deep_generative", decision.mode
    assert_includes decision.reason, "Backend Pro"
    assert_equal [ free_agent ], decision.fallback_candidates
  end

  def test_router_prefers_free_active_agent_for_simple_tasks_and_ignores_inactive
    pending_free = FakeAgent.new(
      id: 1, name: "Pending Free", provider: "groq", llm_model: "m1",
      cost_tier: "free", specialties: %w[rapor], status: "pending_test", avg_latency_ms: 50
    )
    paid_active = FakeAgent.new(
      id: 2, name: "Paid Agent", provider: "openai", llm_model: "gpt-4o",
      cost_tier: "high", specialties: %w[rapor analiz], status: "active", avg_latency_ms: 200
    )
    free_active = FakeAgent.new(
      id: 3, name: "Gemini Free", provider: "gemini", llm_model: "gemini-2.0-flash",
      cost_tier: "free", specialties: %w[rapor], status: "active", avg_latency_ms: 250
    )

    decision = HybridExecutionRouter.decide(
      task: { title: "Bölge özet analizi", description: "Haftalık hacim özeti", agent_kind: "analysis" },
      agents: [ pending_free, paid_active, free_active ]
    )

    assert_equal free_active, decision.selected_agent
    assert_equal "light_generative", decision.mode
    assert_includes decision.reason, "Gemini Free"
  end

  def test_router_selects_specialty_matched_agent_for_complex_task_or_hands_off_to_human
    backend_agent = FakeAgent.new(
      id: 20, name: "Senior Backend", provider: "openai", llm_model: "gpt-4.1",
      cost_tier: "high", specialties: %w[backend api], status: "active", avg_latency_ms: 350
    )
    marketing_agent = FakeAgent.new(
      id: 21, name: "Marketing Writer", provider: "groq", llm_model: "llama-3.3-70b-versatile",
      cost_tier: "free", specialties: %w[pazarlama sosyalmedya], status: "active", avg_latency_ms: 120
    )

    matched = HybridExecutionRouter.decide(
      task: { title: "ERP API entegrasyon spesifikasyonu", description: "Backend webhook mimarisi", agent_kind: "integration" },
      agents: [ marketing_agent, backend_agent ]
    )
    assert_equal backend_agent, matched.selected_agent
    assert_equal "deep_generative", matched.mode
    assert_includes matched.matched_specialties, "backend"
    assert_equal [ marketing_agent ], matched.fallback_candidates

    # Complex task with no matching expert in active pool -> human_handoff (needs_human)
    unmatched = HybridExecutionRouter.decide(
      task: { title: "ERP API entegrasyon spesifikasyonu", description: "Backend webhook mimarisi", agent_kind: "integration" },
      agents: [ marketing_agent ]
    )
    assert_equal "human_handoff", unmatched.mode
    assert_nil unmatched.selected_agent
  end

  def test_router_hands_off_when_no_active_agents_exist_in_registry
    error_agent = FakeAgent.new(
      id: 30, name: "Errored", provider: "openai", llm_model: "gpt-4o-mini",
      cost_tier: "low", specialties: %w[genel], status: "error"
    )

    decision = HybridExecutionRouter.decide(
      task: { title: "Müşteri duyurusu", description: "Kısa metin", agent_kind: "content" },
      agents: [ error_agent ]
    )

    assert_equal "human_handoff", decision.mode
    assert_nil decision.selected_agent
  end

  def test_router_uses_primary_for_complex_and_free_assistant_for_simple_with_priority_fallback
    openai_primary = FakeAgent.new(
      id: 40, name: "OpenAI Pro", provider: "openai", llm_model: "gpt-4.1",
      cost_tier: "high", orchestrator_role: "primary", priority_order: 1,
      specialties: %w[orchestrator mimari], status: "active", avg_latency_ms: 420
    )
    gemini_assistant = FakeAgent.new(
      id: 41, name: "Gemini 3.5 Flash-Lite (Sistem)", provider: "gemini", llm_model: "gemini-3.5-flash-lite",
      cost_tier: "free", orchestrator_role: "assistant", priority_order: 2,
      specialties: %w[orchestrator decision light_generative rapor], status: "active", avg_latency_ms: 190,
      is_system_default: true
    )

    # Complex / revision task -> primary orchestrator (OpenAI) with Gemini as fallback
    complex_decision = HybridExecutionRouter.decide(
      task: { title: "Sistem mimarisi ve risk analizi", description: "Detaylı tasarım", agent_kind: "draft" },
      agents: [ gemini_assistant, openai_primary ]
    )
    assert_equal openai_primary, complex_decision.selected_agent
    assert_equal "deep_generative", complex_decision.mode
    assert_equal [ gemini_assistant ], complex_decision.fallback_candidates

    # Simple / summary task -> free assistant (Gemini) with OpenAI as next priority fallback
    simple_decision = HybridExecutionRouter.decide(
      task: { title: "Kısa durum özeti", description: "Haftalık ilerleme notu", agent_kind: "content" },
      agents: [ openai_primary, gemini_assistant ]
    )
    assert_equal gemini_assistant, simple_decision.selected_agent
    assert_equal "light_generative", simple_decision.mode
    assert_equal [ openai_primary ], simple_decision.fallback_candidates
  end
end

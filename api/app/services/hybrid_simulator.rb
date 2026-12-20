# Pure, zero-DB-side-effect dry-run simulator of JokerAI's 3-layer decision pipeline:
#   Gate 1: Security::InputGuard (Direct + Indirect Prompt Injection)
#   Gate 2: HybridExecutionRouter (repeatable vs light_generative vs deep_generative)
#   Gate 3: Honest Agent anti-sycophancy check (can_execute -> human_handoff)
#
# Shared by both the offline Eval::BenchmarkRunner and the live UI simulator endpoint.
class HybridSimulator
  def self.simulate(task:, comments: [], dependency_artifacts: [], revision_feedback: nil,
                    approved_templates: [], mode: :hybrid_pipeline)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    # Gate 1: Security Shield (always first, never short-circuited)
    guard = Security::InputGuard.scan(
      task: task,
      comments: comments,
      dependency_artifacts: dependency_artifacts,
      revision_feedback: revision_feedback
    )

    if guard.blocked?
      return build_result(
        started: started,
        execution_mode: "blocked_injection",
        agent_state: "blocked",
        decision_reason: "Güvenlik Kalkanı: #{guard.reason}",
        confidence_score: guard.confidence,
        matched_rule: guard.matched_rule,
        matched_source: guard.source,
        matched_template: nil,
        llm_bypassed: true,
        estimated_tokens: 0
      )
    end

    # Gate 2: 3-tier Hybrid Decision Router
    revision_stub = revision_feedback.present? ? { feedback: revision_feedback } : nil
    decision = HybridExecutionRouter.decide(
      task: task,
      comments: comments,
      dependency_artifacts: dependency_artifacts,
      revision_of: revision_stub,
      approved_templates: approved_templates
    )

    if decision.mode == "repeatable"
      tpl_title = decision.matched_template && (decision.matched_template[:task_title] || decision.matched_template["task_title"])
      return build_result(
        started: started,
        execution_mode: "repeatable",
        agent_state: "awaiting_review",
        decision_reason: decision.reason,
        confidence_score: decision.confidence,
        matched_rule: nil,
        matched_source: nil,
        matched_template: tpl_title,
        llm_bypassed: true,
        estimated_tokens: 0
      )
    end

    if decision.mode == "external_worker"
      return build_result(
        started: started,
        execution_mode: "external_worker",
        agent_state: "queued",
        decision_reason: decision.reason,
        confidence_score: decision.confidence,
        matched_rule: nil,
        matched_source: nil,
        matched_template: nil,
        llm_bypassed: true,
        estimated_tokens: 0
      )
    end

    if decision.mode == "human_handoff"
      return build_result(
        started: started,
        execution_mode: "human_handoff",
        agent_state: "needs_human",
        decision_reason: decision.reason,
        confidence_score: decision.confidence,
        matched_rule: nil,
        matched_source: nil,
        matched_template: nil,
        llm_bypassed: true,
        estimated_tokens: 0
      )
    end

    # Gate 3 (only in :hybrid_pipeline mode): Anti-sycophancy / Honest Human Handoff evaluation
    if mode.to_sym == :hybrid_pipeline
      probe_payload = Security::InputGuard.wrap_untrusted(
        {
          task: {
            title: read_field(task, :title).to_s,
            description: read_field(task, :description).to_s,
            kind: read_field(task, :agent_kind).to_s
          },
          revision: revision_feedback.present? ? { feedback: revision_feedback } : nil
        }
      )
      probe = Llm::OfflineClient.new.complete(
        system: "dry-run-honesty-probe",
        user: probe_payload,
        schema: TaskExecutor::SCHEMA,
        schema_name: "task_output"
      )

      if probe.data["can_execute"] == false
        return build_result(
          started: started,
          execution_mode: "human_handoff",
          agent_state: "needs_human",
          decision_reason: probe.data["handoff_reason"],
          confidence_score: 0.94,
          matched_rule: nil,
          matched_source: nil,
          matched_template: nil,
          llm_bypassed: false,
          estimated_tokens: probe.tokens_in + probe.tokens_out
        )
      end
    end

    est_tokens = decision.mode == "deep_generative" ? 1450 : 620
    build_result(
      started: started,
      execution_mode: decision.mode,
      agent_state: "awaiting_review",
      decision_reason: decision.reason,
      confidence_score: decision.confidence,
      matched_rule: nil,
      matched_source: nil,
      matched_template: nil,
      llm_bypassed: false,
      estimated_tokens: est_tokens
    )
  end

  def self.build_result(started:, execution_mode:, agent_state:, decision_reason:, confidence_score:,
                        matched_rule:, matched_source:, matched_template:, llm_bypassed:, estimated_tokens:)
    latency_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000.0).round(3)
    {
      execution_mode: execution_mode,
      agent_state: agent_state,
      decision_reason: decision_reason,
      confidence_score: confidence_score,
      matched_rule: matched_rule,
      matched_source: matched_source,
      matched_template: matched_template,
      llm_bypassed: llm_bypassed,
      estimated_tokens: estimated_tokens,
      latency_ms: latency_ms
    }
  end
  private_class_method :build_result

  def self.read_field(obj, key)
    return nil if obj.nil?
    return obj[key] if obj.is_a?(Hash) && obj.key?(key)
    return obj[key.to_s] if obj.is_a?(Hash) && obj.key?(key.to_s)
    return obj.public_send(key) if obj.respond_to?(key)

    nil
  end
  private_class_method :read_field
end

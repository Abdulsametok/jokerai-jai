# Single entry point for every LLM call. Supports both static env-configured
# clients and dynamic Agent Registry entries (with per-agent system_prompt,
# free-agent fallback, and honest human handoff on exhaustion).
module Llm
  class Error < StandardError; end

  Result = Struct.new(:data, :model, :tokens_in, :tokens_out, keyword_init: true)

  class << self
    attr_writer :client, :light_client, :dynamic_client_factory

    def client
      @client ||=
        if ENV["OPENAI_API_KEY"].present?
          OpenaiClient.new(api_key: ENV["OPENAI_API_KEY"], model: ENV.fetch("OPENAI_MODEL", "gpt-4o-mini"))
        elsif Rails.env.production?
          raise Error, "OPENAI_API_KEY tanımlı değil"
        else
          OfflineClient.new
        end
    end

    def light_client
      return @light_client if defined?(@light_client) && @light_client
      return nil if ENV["HF_API_TOKEN"].blank?

      @light_client = HuggingfaceClient.new(
        api_token: ENV["HF_API_TOKEN"],
        model: ENV.fetch("HF_MODEL", HuggingfaceClient::DEFAULT_MODEL),
        endpoint: ENV.fetch("HF_API_ENDPOINT", HuggingfaceClient::DEFAULT_ENDPOINT)
      )
    end

    def client_for_agent(agent)
      if defined?(@dynamic_client_factory) && @dynamic_client_factory
        @dynamic_client_factory.call(agent)
      else
        DynamicAgentClient.new(agent)
      end
    end

    # Returns the parsed JSON hash produced by the model.
    def call(kind:, system:, user:, schema:, schema_name:, user_record: nil, goal: nil, task: nil,
             execution_mode: "deep_generative", decision_reason: nil, confidence_score: nil, agent: nil)
      data, _run = call_with_run(
        kind: kind, system: system, user: user, schema: schema, schema_name: schema_name,
        user_record: user_record, goal: goal, task: task,
        execution_mode: execution_mode, decision_reason: decision_reason, confidence_score: confidence_score,
        agent: agent
      )
      data
    end

    # Executes via the appropriate tier (with safe fallback for light_generative)
    # and returns [data, agent_run].
    def call_with_run(kind:, system:, user:, schema:, schema_name:, user_record: nil, goal: nil, task: nil,
                      execution_mode: "deep_generative", decision_reason: nil, confidence_score: nil, agent: nil)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      effective_mode = execution_mode
      effective_reason = decision_reason

      result, effective_mode, effective_reason =
        if agent
          [ client_for_agent(agent).complete(system: system, user: user, schema: schema, schema_name: schema_name), effective_mode, effective_reason ]
        elsif execution_mode == "light_generative"
          complete_light_with_fallback(
            system: system, user: user, schema: schema, schema_name: schema_name,
            reason: decision_reason
          )
        else
          [ client.complete(system: system, user: user, schema: schema, schema_name: schema_name), effective_mode, effective_reason ]
        end

      run = record(
        kind, started, result.model, result.tokens_in, result.tokens_out, user_record, goal, task,
        execution_mode: effective_mode, decision_reason: effective_reason, confidence_score: confidence_score,
        agent: agent
      )
      [ result.data, run ]
    rescue StandardError => e
      record(
        kind, started, agent&.llm_model || client_model, 0, 0, user_record, goal, task,
        error: e, execution_mode: effective_mode, decision_reason: effective_reason, confidence_score: confidence_score,
        agent: agent
      )
      raise
    end

    # Executes using a selected dynamic Agent from the registry.
    # If the primary agent fails at runtime, falls back to another active `free`
    # agent; if no fallback succeeds, returns an honest human-handoff payload
    # (`can_execute: false`) instead of crashing the task.
    def call_with_dynamic_agent(kind:, agent:, fallback_agents: [], system_builder:, user:, schema:, schema_name:,
                                user_record: nil, goal: nil, task: nil, execution_mode: "light_generative",
                                decision_reason: nil, confidence_score: nil)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      primary_system = system_builder.call(agent)

      begin
        res = client_for_agent(agent).complete(system: primary_system, user: user, schema: schema, schema_name: schema_name)
        run = record(
          kind, started, res.model, res.tokens_in, res.tokens_out, user_record, goal, task,
          execution_mode: execution_mode, decision_reason: decision_reason, confidence_score: confidence_score,
          agent: agent
        )
        return [ res.data, run ]
      rescue StandardError => primary_error
        Rails.logger.warn("[Llm] Dynamic agent '#{agent.name}' (##{agent.id}) failed: #{primary_error.class}: #{primary_error.message}")
        record(
          kind, started, agent.llm_model, 0, 0, user_record, goal, task,
          error: primary_error, execution_mode: execution_mode, decision_reason: decision_reason,
          confidence_score: confidence_score, agent: agent
        )

        # Fallback: try next active internal agents in priority_order.
        last_error = primary_error
        candidates = Array(fallback_agents).select { |a| a.status == "active" && a.id != agent.id }

        candidates.each do |fallback_agent|
          fb_started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          begin
            fb_system = system_builder.call(fallback_agent)
            fb_res = client_for_agent(fallback_agent).complete(
              system: fb_system, user: user, schema: schema, schema_name: schema_name
            )
            fb_mode = fallback_agent.cost_tier == "high" ? "deep_generative" : "light_generative"
            fb_reason = "#{decision_reason} (Birincil ajan '#{agent.name}' hata verdiği için sıradaki aktif ajan '#{fallback_agent.name}' yedeğine geçildi.)"
            fb_run = record(
              kind, fb_started, fb_res.model, fb_res.tokens_in, fb_res.tokens_out, user_record, goal, task,
              execution_mode: fb_mode, decision_reason: fb_reason, confidence_score: confidence_score,
              agent: fallback_agent
            )
            return [ fb_res.data, fb_run ]
          rescue StandardError => fb_error
            last_error = fb_error
            Rails.logger.warn("[Llm] Fallback agent '#{fallback_agent.name}' (##{fallback_agent.id}) failed: #{fb_error.class}: #{fb_error.message}")
            record(
              kind, fb_started, fallback_agent.llm_model, 0, 0, user_record, goal, task,
              error: fb_error, execution_mode: "light_generative", decision_reason: decision_reason,
              confidence_score: confidence_score, agent: fallback_agent
            )
          end
        end

        # No fallback succeeded: gracefully hand off to human (needs_human).
        handoff_reason = "Seçilen ajan '#{agent.name}' çalışma sırasında hata verdi (#{last_error.message.to_s.first(180)}) ve devreye alınabilecek sıradaki aktif yedek ajan bulunamadığı için görev insana devredildi."
        handoff_run = record(
          kind, started, agent.llm_model, 0, 0, user_record, goal, task,
          execution_mode: "human_handoff", decision_reason: handoff_reason, confidence_score: 0.5,
          agent: agent
        )
        handoff_data = {
          "can_execute" => false,
          "handoff_reason" => handoff_reason,
          "title" => task&.title.to_s,
          "content_markdown" => "",
          "summary_comment" => handoff_reason
        }
        [ handoff_data, handoff_run ]
      end
    end

    private

    def complete_light_with_fallback(system:, user:, schema:, schema_name:, reason:)
      hf = light_client
      if hf
        begin
          res = hf.complete(system: system, user: user, schema: schema, schema_name: schema_name)
          return [ res, "light_generative", reason ]
        rescue StandardError => e
          Rails.logger.warn("[Llm] HuggingFace light model failed (#{e.class}: #{e.message}), falling back to primary client")
          fallback_client = client
          res = fallback_client.complete(system: system, user: user, schema: schema, schema_name: schema_name)
          fallback_mode = fallback_client.is_a?(OpenaiClient) ? "deep_generative" : "light_generative"
          fallback_note = " (HF servisi yanıt vermediği için #{fallback_client.model} yedeğine düşüldü.)"
          return [ res, fallback_mode, "#{reason}#{fallback_note}" ]
        end
      end

      # No HF_API_TOKEN configured: fall back cleanly to OpenAI (if configured) or OfflineClient.
      fallback_client = client
      res = fallback_client.complete(system: system, user: user, schema: schema, schema_name: schema_name)
      if fallback_client.is_a?(OpenaiClient)
        [ res, "deep_generative", "#{reason} (HF_API_TOKEN tanımlı olmadığı için OpenAI yedeği kullanıldı.)" ]
      else
        [ res, "light_generative", "#{reason} (Yerel/çevrimdışı hafif model yedeği kullanıldı.)" ]
      end
    end

    def client_model
      client.model
    rescue StandardError
      "unknown"
    end

    def record(kind, started, model, tokens_in, tokens_out, user_record, goal, task,
               error: nil, execution_mode: nil, decision_reason: nil, confidence_score: nil, agent: nil)
      AgentRun.create!(
        kind: kind,
        model: model,
        tokens_in: tokens_in,
        tokens_out: tokens_out,
        cost_usd: AgentRun.cost_for(model, tokens_in, tokens_out, cost_tier: agent&.cost_tier),
        duration_ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round,
        status: error ? "error" : "ok",
        error: error&.message&.first(500),
        execution_mode: execution_mode,
        decision_reason: decision_reason,
        confidence_score: confidence_score,
        user: user_record,
        goal: goal,
        task: task,
        agent: agent
      )
    end
  end
end

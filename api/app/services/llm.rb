# Single entry point for every LLM call. API keys are read from the server
# environment only; each call is recorded in agent_runs with tokens, cost,
# execution_mode, decision_reason and latency.
module Llm
  class Error < StandardError; end

  Result = Struct.new(:data, :model, :tokens_in, :tokens_out, keyword_init: true)

  class << self
    attr_writer :client, :light_client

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

    # Returns the parsed JSON hash produced by the model.
    def call(kind:, system:, user:, schema:, schema_name:, user_record: nil, goal: nil, task: nil,
             execution_mode: "deep_generative", decision_reason: nil, confidence_score: nil)
      data, _run = call_with_run(
        kind: kind, system: system, user: user, schema: schema, schema_name: schema_name,
        user_record: user_record, goal: goal, task: task,
        execution_mode: execution_mode, decision_reason: decision_reason, confidence_score: confidence_score
      )
      data
    end

    # Executes via the appropriate tier (with safe fallback for light_generative)
    # and returns [data, agent_run].
    def call_with_run(kind:, system:, user:, schema:, schema_name:, user_record: nil, goal: nil, task: nil,
                      execution_mode: "deep_generative", decision_reason: nil, confidence_score: nil)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      effective_mode = execution_mode
      effective_reason = decision_reason

      result, effective_mode, effective_reason =
        if execution_mode == "light_generative"
          complete_light_with_fallback(
            system: system, user: user, schema: schema, schema_name: schema_name,
            reason: decision_reason
          )
        else
          [ client.complete(system: system, user: user, schema: schema, schema_name: schema_name), effective_mode, effective_reason ]
        end

      run = record(
        kind, started, result.model, result.tokens_in, result.tokens_out, user_record, goal, task,
        execution_mode: effective_mode, decision_reason: effective_reason, confidence_score: confidence_score
      )
      [ result.data, run ]
    rescue StandardError => e
      record(
        kind, started, client_model, 0, 0, user_record, goal, task,
        error: e, execution_mode: effective_mode, decision_reason: effective_reason, confidence_score: confidence_score
      )
      raise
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
               error: nil, execution_mode: nil, decision_reason: nil, confidence_score: nil)
      AgentRun.create!(
        kind: kind,
        model: model,
        tokens_in: tokens_in,
        tokens_out: tokens_out,
        cost_usd: AgentRun.cost_for(model, tokens_in, tokens_out),
        duration_ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round,
        status: error ? "error" : "ok",
        error: error&.message&.first(500),
        execution_mode: execution_mode,
        decision_reason: decision_reason,
        confidence_score: confidence_score,
        user: user_record,
        goal: goal,
        task: task
      )
    end
  end
end

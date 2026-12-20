module Agents
  # Sends a lightweight real API ping/prompt to verify an Agent's endpoint,
  # credentials, and model availability. Updates status, latency, and error
  # metadata on the Agent record.
  class HealthCheckService
    Result = Struct.new(:ok, :status, :latency_ms, :error, :agent, keyword_init: true) do
      def ok? = !!ok
    end

    def initialize(agent, client: nil, http_requester: nil)
      @agent = agent
      @client = client || Llm::DynamicAgentClient.new(agent, http_requester: http_requester)
    end

    def call
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      @client.ping!
      latency_ms = elapsed_ms(started)

      @agent.update!(
        status: "active",
        last_health_check_at: Time.current,
        avg_latency_ms: latency_ms,
        last_error_message: nil
      )

      Result.new(ok: true, status: "active", latency_ms: latency_ms, error: nil, agent: @agent)
    rescue StandardError => e
      latency_ms = elapsed_ms(started)
      error_message = sanitize_error(e.message)

      @agent.update!(
        status: "error",
        last_health_check_at: Time.current,
        avg_latency_ms: latency_ms,
        last_error_message: error_message
      )

      Result.new(ok: false, status: "error", latency_ms: latency_ms, error: error_message, agent: @agent)
    end

    private

    def elapsed_ms(started)
      ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
    end

    def sanitize_error(message)
      text = message.to_s.presence || "Bağlantı testi başarısız oldu"
      key = @agent.api_key_encrypted.to_s
      text = text.gsub(key, "[REDACTED]") if key.present? && key.length >= 6
      text.first(500)
    end
  end
end

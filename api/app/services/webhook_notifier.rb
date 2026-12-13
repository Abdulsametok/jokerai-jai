require "net/http"

# Outbound Slack & generic JSON webhook dispatcher for high-signal agent events
# (approval_requested, agent_blocked, human_handoff).
#
# Uses Solid Queue (DeliverWebhookJob) for asynchronous delivery so slow or
# unreachable external endpoints never delay task execution.
class WebhookNotifier
  EVENT_LABELS = {
    "approval_requested" => "Onay Bekliyor",
    "agent_blocked" => "Güvenlik Engeli (Prompt Injection)",
    "human_handoff" => "İnsan Devri Gerekli",
    "test" => "Test Bildirimi"
  }.freeze

  EVENT_EMOJI = {
    "approval_requested" => ":white_check_mark:",
    "agent_blocked" => ":rotating_light:",
    "human_handoff" => ":raised_hand:",
    "test" => ":bell:"
  }.freeze

  class << self
    # Optional injectable callable `(uri, payload_hash) -> [status_code, error_or_nil]` for tests.
    attr_accessor :http_poster

    def dispatch(project:, event:, task: nil, message:, details: {})
      event_str = event.to_s
      return unless project

      project.project_webhooks.active.find_each do |webhook|
        next unless webhook.subscribed_to?(event_str)

        DeliverWebhookJob.perform_later(
          webhook.id,
          event_str,
          message,
          task&.id,
          details.stringify_keys
        )
      end

      # Optional global ENV webhook fallback when configured on the server.
      global_url = ENV["SLACK_WEBHOOK_URL"].presence || ENV["WEBHOOK_URL"].presence
      if global_url.present? && !project.project_webhooks.active.exists?
        provider = ENV["SLACK_WEBHOOK_URL"].present? ? "slack" : "generic"
        DeliverWebhookJob.perform_later(
          nil,
          event_str,
          message,
          task&.id,
          details.stringify_keys.merge("global_url" => global_url, "global_provider" => provider, "project_id" => project.id, "project_name" => project.name)
        )
      end
    end

    def deliver_to_webhook!(webhook, event:, message:, task: nil, details: {})
      payload = build_payload(
        provider: webhook.provider,
        project: webhook.project,
        event: event,
        message: message,
        task: task,
        details: details
      )
      status_code, error = post_json(webhook.url, payload)
      success = error.nil? && status_code.to_i.between?(200, 299)
      now = Time.current

      delivery = webhook.webhook_deliveries.create!(
        event: event.to_s,
        status_code: status_code,
        success: success,
        error: error&.first(500),
        payload_summary: message.to_s.first(220),
        delivered_at: now
      )
      webhook.update_columns(
        last_status: status_code,
        last_error: error&.first(500),
        last_delivered_at: now,
        updated_at: now
      )
      delivery
    end

    def deliver_to_global!(url:, provider:, project:, event:, message:, task: nil, details: {})
      payload = build_payload(
        provider: provider,
        project: project,
        event: event,
        message: message,
        task: task,
        details: details
      )
      post_json(url, payload)
    end

    def build_payload(provider:, project:, event:, message:, task: nil, details: {})
      base_url = ENV.fetch("FRONTEND_URL", "https://jokerai.abdulsametok.com").chomp("/")
      project_url = project ? "#{base_url}/projects/#{project.id}" : base_url
      label = EVENT_LABELS.fetch(event.to_s, event.to_s)
      emoji = EVENT_EMOJI.fetch(event.to_s, ":robot_face:")
      mode = details["execution_mode"] || details[:execution_mode]
      reason = details["decision_reason"] || details[:decision_reason]

      if provider == "slack"
        blocks = [
          {
            type: "header",
            text: { type: "plain_text", text: "JokerAI · #{label}", emoji: true }
          },
          {
            type: "section",
            text: {
              type: "mrkdwn",
              text: "#{emoji} *#{project&.name || 'JokerAI'}*\n#{message}"
            }
          }
        ]
        meta_parts = []
        meta_parts << "*Görev:* #{task.title}" if task
        meta_parts << "*Mod:* `#{mode}`" if mode.present?
        meta_parts << "*Gerekçe:* #{reason.to_s.first(240)}" if reason.present?
        if meta_parts.any?
          blocks << {
            type: "context",
            elements: [ { type: "mrkdwn", text: meta_parts.join(" · ") } ]
          }
        end
        blocks << {
          type: "actions",
          elements: [
            {
              type: "button",
              text: { type: "plain_text", text: "Projeyi Aç", emoji: true },
              url: project_url
            }
          ]
        }

        { text: "[JokerAI · #{label}] #{message}", blocks: blocks }
      else
        {
          source: "jokerai",
          event: event.to_s,
          label: label,
          message: message,
          project: project && { id: project.id, name: project.name, url: project_url },
          task: task && { id: task.id, title: task.title, agent_state: task.agent_state },
          execution_mode: mode,
          decision_reason: reason,
          timestamp: Time.current.iso8601
        }
      end
    end

    private

    def post_json(url, payload)
      uri = URI.parse(url.strip)
      if http_poster
        return http_poster.call(uri, payload)
      end

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = (uri.scheme == "https")
      http.open_timeout = 5
      http.read_timeout = 10
      request = Net::HTTP::Post.new(uri)
      request["Content-Type"] = "application/json"
      request["User-Agent"] = "JokerAI-Webhook/1.0"
      request.body = payload.to_json
      response = http.request(request)
      code = response.code.to_i
      err = code.between?(200, 299) ? nil : "HTTP #{code}: #{response.body.to_s.first(200)}"
      [ code, err ]
    rescue StandardError => e
      [ nil, "#{e.class}: #{e.message}" ]
    end
  end
end

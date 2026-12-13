class DeliverWebhookJob < ApplicationJob
  queue_as :default
  discard_on ActiveRecord::RecordNotFound

  def perform(webhook_id, event, message, task_id = nil, details = {})
    task = task_id ? Task.find_by(id: task_id) : nil

    if webhook_id.present?
      webhook = ProjectWebhook.find(webhook_id)
      return unless webhook.active?

      WebhookNotifier.deliver_to_webhook!(webhook, event: event, message: message, task: task, details: details)
    elsif details["global_url"].present?
      project = details["project_id"] ? Project.find_by(id: details["project_id"]) : nil
      WebhookNotifier.deliver_to_global!(
        url: details["global_url"],
        provider: details["global_provider"] || "slack",
        project: project,
        event: event,
        message: message,
        task: task,
        details: details
      )
    end
  end
end

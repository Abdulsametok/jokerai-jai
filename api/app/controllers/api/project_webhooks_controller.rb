module Api
  class ProjectWebhooksController < ApplicationController
    def index
      project = find_project!(params[:project_id])
      require_manager!(project)

      webhooks = project.project_webhooks.includes(:webhook_deliveries).order(created_at: :desc)
      render json: {
        webhooks: webhooks.map { |w| serialize_webhook(w) },
        global_env_configured: ENV["SLACK_WEBHOOK_URL"].present? || ENV["WEBHOOK_URL"].present?,
        supported_events: ProjectWebhook::EVENTS
      }
    end

    def create
      project = find_project!(params[:project_id])
      require_manager!(project)

      webhook = project.project_webhooks.create!(webhook_params)
      render json: { webhook: serialize_webhook(webhook) }, status: :created
    end

    def update
      project = find_project!(params[:project_id])
      require_manager!(project)

      webhook = project.project_webhooks.find(params[:id])
      webhook.update!(webhook_params)
      render json: { webhook: serialize_webhook(webhook) }
    end

    def destroy
      project = find_project!(params[:project_id])
      require_manager!(project)

      project.project_webhooks.find(params[:id]).destroy!
      head :no_content
    end

    def test
      project = find_project!(params[:project_id])
      require_manager!(project)

      webhook = project.project_webhooks.find(params[:id])
      delivery = WebhookNotifier.deliver_to_webhook!(
        webhook,
        event: "test",
        message: "#{current_user.name} tarafından '#{project.name}' projesi için test bildirimi gönderildi.",
        details: { execution_mode: "repeatable", decision_reason: "Webhook bağlantısı doğrulandı." }
      )
      render json: {
        delivery: serialize_delivery(delivery),
        webhook: serialize_webhook(webhook.reload)
      }
    end

    private

    def webhook_params
      params.require(:webhook).permit(:name, :provider, :url, :active, events: [])
    end

    def serialize_webhook(webhook)
      {
        id: webhook.id,
        project_id: webhook.project_id,
        name: webhook.name,
        provider: webhook.provider,
        url: webhook.url,
        events: webhook.events,
        active: webhook.active,
        last_status: webhook.last_status,
        last_error: webhook.last_error,
        last_delivered_at: webhook.last_delivered_at,
        deliveries: webhook.webhook_deliveries.first(6).map { |d| serialize_delivery(d) },
        created_at: webhook.created_at
      }
    end

    def serialize_delivery(d)
      {
        id: d.id,
        event: d.event,
        status_code: d.status_code,
        success: d.success,
        error: d.error,
        payload_summary: d.payload_summary,
        delivered_at: d.delivered_at
      }
    end
  end
end

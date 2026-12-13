class WebhookDelivery < ApplicationRecord
  belongs_to :project_webhook

  validates :event, presence: true
  validates :delivered_at, presence: true
end

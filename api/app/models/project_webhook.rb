require "uri"
require "ipaddr"

class ProjectWebhook < ApplicationRecord
  PROVIDERS = %w[slack generic].freeze
  EVENTS = %w[approval_requested agent_blocked human_handoff].freeze

  belongs_to :project
  has_many :webhook_deliveries, -> { order(delivered_at: :desc, id: :desc) }, dependent: :destroy

  validates :name, presence: true, length: { maximum: 100 }
  validates :provider, inclusion: { in: PROVIDERS }
  validates :url, presence: true
  validate :valid_webhook_url
  validate :valid_events_list

  scope :active, -> { where(active: true) }

  def subscribed_to?(event)
    active? && Array(events).include?(event.to_s)
  end

  private

  def valid_events_list
    list = Array(events).map(&:to_s).uniq
    if list.empty?
      errors.add(:events, "en az bir olay seçilmelidir")
    elsif (list - EVENTS).any?
      errors.add(:events, "geçersiz olay türü içeriyor")
    end
    self.events = list
  end

  def valid_webhook_url
    return if url.blank?

    uri = URI.parse(url.strip)
    allowed_schemes = Rails.env.production? ? %w[https] : %w[http https]
    unless allowed_schemes.include?(uri.scheme) && uri.host.present?
      errors.add(:url, Rails.env.production? ? "geçerli bir https:// adresi olmalıdır" : "geçerli bir http(s):// adresi olmalıdır")
      return
    end

    if Rails.env.production? && forbidden_host?(uri.host)
      errors.add(:url, "yerel veya özel ağ adreslerine izin verilmez")
    end
  rescue URI::InvalidURIError
    errors.add(:url, "geçersiz URL biçimi")
  end

  def forbidden_host?(host)
    h = host.downcase
    return true if h == "localhost" || h.end_with?(".local", ".internal")

    ip = IPAddr.new(h) rescue nil
    return false unless ip

    ip.loopback? || ip.private? || ip.link_local?
  end
end

require "uri"

class Agent < ApplicationRecord
  PROVIDERS = %w[gemini openai groq openrouter huggingface custom_api].freeze
  COST_TIERS = %w[free low high].freeze
  STATUSES = %w[pending_test active inactive error].freeze

  encrypts :api_key_encrypted

  has_many :assigned_tasks, class_name: "Task", foreign_key: :assigned_agent_id, dependent: :nullify, inverse_of: :assigned_agent
  has_many :agent_runs, dependent: :nullify

  before_validation :normalize_fields

  validates :name, presence: true, length: { maximum: 120 }
  validates :provider, presence: true, inclusion: { in: PROVIDERS }
  validates :endpoint_url, presence: true, length: { maximum: 500 }
  validates :model_name, presence: true, length: { maximum: 160 }
  validates :cost_tier, inclusion: { in: COST_TIERS }
  validates :status, inclusion: { in: STATUSES }
  validate :valid_endpoint_url

  scope :active, -> { where(status: "active") }
  scope :free_tier, -> { where(cost_tier: "free") }

  def active?
    status == "active"
  end

  def has_api_key?
    api_key_encrypted.present?
  end

  # Never expose plaintext API keys in API responses or logs.
  def masked_api_key
    key = api_key_encrypted.to_s
    return "" if key.blank?
    return "••••••••" if key.length < 10

    "#{key[0, 3]}••••#{key[-4, 4]}"
  end

  def api_key=(value)
    self.api_key_encrypted = value
  end

  def role_summary
    text = system_prompt.to_s.strip
    return nil if text.blank?

    first_line = text.lines.first.to_s.strip
    first_line.length > 140 ? "#{first_line[0, 137]}..." : first_line
  end

  private

  def normalize_fields
    self.name = name.to_s.strip
    self.provider = provider.to_s.strip.downcase
    self.endpoint_url = endpoint_url.to_s.strip
    self.model_name = model_name.to_s.strip
    self.cost_tier = cost_tier.presence&.to_s&.strip&.downcase || "free"
    self.status = status.presence&.to_s&.strip&.downcase || "pending_test"

    raw_specs =
      case specialties
      when String
        specialties.split(/[,;\n]/)
      when Array
        specialties
      else
        []
      end

    self.specialties = raw_specs
      .map { |s| s.to_s.strip.downcase }
      .reject(&:blank?)
      .uniq
      .first(20)
  end

  def valid_endpoint_url
    return if endpoint_url.blank?

    uri = URI.parse(endpoint_url)
    unless uri.is_a?(URI::HTTP) && uri.host.present?
      errors.add(:endpoint_url, "geçerli bir http/https URL olmalıdır")
    end
  rescue URI::InvalidURIError
    errors.add(:endpoint_url, "geçerli bir URL formatında olmalıdır")
  end
end

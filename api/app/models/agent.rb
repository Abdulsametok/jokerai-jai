require "uri"
require "digest"
require "securerandom"

class Agent < ApplicationRecord
  AGENT_TYPES = %w[external_worker internal_llm].freeze
  PROVIDERS = %w[anthropic gemini openai groq openrouter huggingface custom_api].freeze
  COST_TIERS = %w[free low high].freeze
  ORCHESTRATOR_ROLES = %w[primary assistant worker].freeze
  EXTERNAL_STATUSES = %w[offline online busy disabled].freeze
  INTERNAL_STATUSES = %w[pending_test active inactive error].freeze
  STATUSES = (EXTERNAL_STATUSES + INTERNAL_STATUSES).uniq.freeze

  SYSTEM_DEFAULT_SLUG = "system-gemini-default".freeze
  HEARTBEAT_TIMEOUT = 2.minutes
  TOKEN_PREFIX = "jkr_ag_".freeze

  encrypts :api_key_encrypted

  belongs_to :current_task, class_name: "Task", optional: true
  has_many :assigned_tasks, class_name: "Task", foreign_key: :assigned_agent_id, dependent: :nullify, inverse_of: :assigned_agent
  has_many :agent_runs, dependent: :nullify

  attr_reader :raw_api_token

  before_validation :normalize_fields
  before_validation :ensure_slug
  before_validation :ensure_api_token, on: :create
  before_destroy :prevent_destroy_if_system_default

  validates :name, presence: true, length: { maximum: 120 }
  validates :slug, presence: true, uniqueness: true, length: { maximum: 100 },
            format: { with: /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/, message: "yalnızca küçük harf, rakam ve tire içerebilir" }
  validates :agent_type, presence: true, inclusion: { in: AGENT_TYPES }
  validates :api_token_digest, presence: true, uniqueness: true
  validates :cost_tier, inclusion: { in: COST_TIERS }
  validates :orchestrator_role, presence: true, inclusion: { in: ORCHESTRATOR_ROLES }
  validates :priority_order, numericality: { only_integer: true, greater_than_or_equal_to: 1 }
  validates :status, inclusion: { in: STATUSES }

  # Push-based internal_llm fields are required only for internal_llm agents.
  validates :provider, presence: true, inclusion: { in: PROVIDERS }, if: :internal_llm?
  validates :endpoint_url, presence: true, length: { maximum: 500 }, if: :internal_llm?
  validates :llm_model, presence: true, length: { maximum: 160 }, if: :internal_llm?
  validate :valid_endpoint_url, if: -> { endpoint_url.present? }

  scope :external_workers, -> { where(agent_type: "external_worker") }
  scope :internal_llms, -> { where(agent_type: "internal_llm") }
  scope :active, -> { where(status: "active") }
  scope :free_tier, -> { where(cost_tier: "free") }
  scope :ordered_by_priority, -> { order(priority_order: :asc, created_at: :desc, id: :desc) }
  scope :online_external, -> {
    external_workers
      .where(status: %w[online busy])
      .where("last_heartbeat_at >= ?", HEARTBEAT_TIMEOUT.ago)
  }

  def self.ensure_system_default!
    find_or_create_by!(slug: SYSTEM_DEFAULT_SLUG) do |agent|
      agent.name = "Gemini 3.5 Flash-Lite (Sistem)"
      agent.agent_type = "internal_llm"
      agent.provider = "gemini"
      agent.llm_model = "gemini-3.5-flash-lite"
      agent.endpoint_url = "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent"
      agent.cost_tier = "free"
      agent.is_system_default = true
      agent.orchestrator_role = "primary"
      agent.priority_order = 1
      agent.specialties = %w[orchestrator decision light_generative rapor]
      agent.system_prompt = "Sen JokerAI sisteminin varsayılan yardımcı yapay zeka ajanısın."
      agent.api_key_encrypted = ENV["GEMINI_API_KEY"].presence
      agent.status = ENV["GEMINI_API_KEY"].present? ? "active" : "pending_test"
    end
  end

  def promote_to_primary!
    self.class.transaction do
      self.class.internal_llms.where(orchestrator_role: "primary").where.not(id: id).find_each do |prev|
        prev.update!(
          orchestrator_role: "assistant",
          priority_order: prev.priority_order.to_i + 1
        )
      end
      update!(orchestrator_role: "primary", priority_order: 1)
    end
    reload
  end

  def self.digest_token(raw_token)
    Digest::SHA256.hexdigest(raw_token.to_s)
  end

  def self.authenticate_by_token(raw_token)
    return nil if raw_token.blank?

    digest = digest_token(raw_token.to_s.strip)
    agent = find_by(api_token_digest: digest)
    return nil unless agent
    return nil if agent.disabled?

    ActiveSupport::SecurityUtils.secure_compare(agent.api_token_digest, digest) ? agent : nil
  end

  def external_worker?
    agent_type == "external_worker"
  end

  def internal_llm?
    agent_type == "internal_llm"
  end

  def disabled?
    status == "disabled"
  end

  def heartbeat_fresh?(reference_time: Time.current)
    last_heartbeat_at.present? && last_heartbeat_at >= (reference_time - HEARTBEAT_TIMEOUT)
  end

  # Reflects heartbeat timeout automatically without requiring a background sweeper.
  def effective_status(reference_time: Time.current)
    return status unless external_worker?
    return "disabled" if disabled?
    return "offline" unless heartbeat_fresh?(reference_time: reference_time)

    %w[online busy].include?(status) ? status : "offline"
  end

  def online?(reference_time: Time.current)
    effective_status(reference_time: reference_time) == "online"
  end

  def available_for_external_dispatch?(reference_time: Time.current)
    return false unless external_worker?
    return false if disabled?

    %w[online busy].include?(effective_status(reference_time: reference_time))
  end

  def active?
    internal_llm? ? status == "active" : available_for_external_dispatch?
  end

  def has_api_key?
    api_key_encrypted.present?
  rescue ActiveRecord::Encryption::Errors::Decryption
    false
  end

  # Never expose plaintext API keys in API responses or logs.
  def masked_api_key
    key = api_key_encrypted.to_s
    return "" if key.blank?
    return "••••••••" if key.length < 10

    "#{key[0, 3]}••••#{key[-4, 4]}"
  rescue ActiveRecord::Encryption::Errors::Decryption
    "••••••••"
  end

  def api_key=(value)
    self.api_key_encrypted = value
  end

  def regenerate_api_token!
    token = "#{TOKEN_PREFIX}#{SecureRandom.hex(24)}"
    @raw_api_token = token
    update!(api_token_digest: self.class.digest_token(token))
    token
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
    self.agent_type = agent_type.presence&.to_s&.strip&.downcase || "external_worker"
    self.provider = provider.presence&.to_s&.strip&.downcase
    self.endpoint_url = endpoint_url.presence&.to_s&.strip
    self.llm_model = llm_model.presence&.to_s&.strip
    self.cost_tier = cost_tier.presence&.to_s&.strip&.downcase || "free"
    self.orchestrator_role = orchestrator_role.presence&.to_s&.strip&.downcase || "worker"
    self.priority_order = priority_order.present? ? priority_order.to_i : 100

    default_status = external_worker? ? "offline" : "pending_test"
    self.status = status.presence&.to_s&.strip&.downcase || default_status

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

  def ensure_slug
    source = slug.present? ? slug.to_s : name.to_s
    base = source
      .gsub("İ", "i").gsub("I", "i")
      .downcase
      .tr("çğıöşü", "cgiosu")
      .gsub(/[^a-z0-9]+/, "-")
      .gsub(/\A-+|-+\z/, "")
      .first(80)
    base = "agent" if base.blank?

    if slug.blank?
      candidate = base
      counter = 2
      scope = persisted? ? self.class.where.not(id: id) : self.class
      while scope.exists?(slug: candidate)
        candidate = "#{base}-#{counter}"
        counter += 1
      end
      self.slug = candidate
    else
      self.slug = base
    end
  end

  def ensure_api_token
    return if api_token_digest.present?

    token = "#{TOKEN_PREFIX}#{SecureRandom.hex(24)}"
    @raw_api_token = token
    self.api_token_digest = self.class.digest_token(token)
  end

  def prevent_destroy_if_system_default
    return unless is_system_default?

    errors.add(:base, "Sistem varsayılan ajanı silinemez")
    throw(:abort)
  end

  def valid_endpoint_url
    uri = URI.parse(endpoint_url)
    unless uri.is_a?(URI::HTTP) && uri.host.present?
      errors.add(:endpoint_url, "geçerli bir http/https URL olmalıdır")
    end
  rescue URI::InvalidURIError
    errors.add(:endpoint_url, "geçerli bir URL formatında olmalıdır")
  end
end

class AgentRun < ApplicationRecord
  KINDS = %w[plan execute revise next_step status_update breakdown].freeze
  STATUSES = %w[ok error blocked].freeze
  EXECUTION_MODES = %w[blocked_injection repeatable light_generative deep_generative human_handoff external_worker].freeze

  # USD per 1M tokens (input, output)
  PRICING = {
    "gpt-4o-mini" => [ 0.15, 0.60 ],
    "gpt-4.1-mini" => [ 0.40, 1.60 ],
    "gpt-4.1" => [ 2.00, 8.00 ],
    "gpt-4o" => [ 2.50, 10.00 ],
    "demo-offline" => [ 0.0, 0.0 ],
    "repeatable-engine" => [ 0.0, 0.0 ],
    "security-guard" => [ 0.0, 0.0 ],
    "hf:" => [ 0.0, 0.0 ],
    "Qwen/" => [ 0.0, 0.0 ],
    "meta-llama/" => [ 0.0, 0.0 ],
    "mistralai/" => [ 0.0, 0.0 ]
  }.freeze

  belongs_to :user, optional: true
  belongs_to :goal, optional: true
  belongs_to :task, optional: true
  belongs_to :agent, optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }
  validates :execution_mode, inclusion: { in: EXECUTION_MODES }, allow_nil: true

  def self.cost_for(model, tokens_in, tokens_out, cost_tier: nil)
    return 0.0 if cost_tier.to_s == "free"
    return 0.0 if tokens_in.to_i.zero? && tokens_out.to_i.zero?

    input, output = PRICING.find { |name, _| model.to_s.start_with?(name) }&.last ||
      (cost_tier.to_s == "high" ? PRICING["gpt-4.1"] : PRICING["gpt-4o-mini"])
    ((tokens_in.to_i * input) + (tokens_out.to_i * output)) / 1_000_000.0
  end
end

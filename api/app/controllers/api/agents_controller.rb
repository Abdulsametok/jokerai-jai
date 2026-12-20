require "securerandom"
require "digest"

module Api
  class AgentsController < ApplicationController
    def index
      agents = Agent.includes(:current_task).ordered_by_priority.to_a
      if params[:agent_type].present? && Agent::AGENT_TYPES.include?(params[:agent_type])
        agents = agents.select { |a| a.agent_type == params[:agent_type] }
      end
      if params[:status].present?
        requested = params[:status].to_s
        agents = agents.select do |a|
          if requested == "available"
            a.active?
          else
            a.effective_status == requested
          end
        end
      end

      render json: { agents: agents.map { |agent| ApiJson.agent(agent) } }
    end

    def create
      attrs = agent_params.except(:status, :is_system_default)
      agent_type = attrs[:agent_type].presence || "external_worker"
      initial_status = agent_type == "internal_llm" ? "pending_test" : "offline"

      raw_token = "#{Agent::TOKEN_PREFIX}#{SecureRandom.hex(24)}"
      token_digest = Digest::SHA256.hexdigest(raw_token)

      agent = Agent.new(
        attrs.merge(
          agent_type: agent_type,
          status: initial_status,
          specialties: attrs[:specialties] || [],
          api_token_digest: token_digest
        )
      )
      agent.save!

      payload = { agent: ApiJson.agent(agent) }
      # Return raw Bearer token ONCE at creation time for external workers.
      payload[:api_token] = raw_token if agent.external_worker?

      render json: payload, status: :created
    rescue ActiveRecord::RecordInvalid => e
      render json: {
        error: e.record.errors.full_messages.to_sentence,
        errors: e.record.errors.to_hash
      }, status: :unprocessable_entity
    rescue ActionController::ParameterMissing => e
      render json: { error: e.message }, status: :bad_request
    rescue StandardError => e
      safe_msg = e.message.to_s
      safe_msg = safe_msg.gsub(raw_token, "[REDACTED]") if defined?(raw_token) && raw_token.present?
      Rails.logger.error("[Api::AgentsController#create] #{e.class}: #{safe_msg}\n#{Array(e.backtrace).first(12).join("\n")}")
      render json: { error: "#{e.class}: #{safe_msg}" }, status: :internal_server_error
    end

    def update
      agent = Agent.find(params[:id])
      attrs = agent_params.except(:agent_type, :is_system_default)

      # Keep existing encrypted API key when the form leaves it blank.
      attrs = attrs.except(:api_key) if attrs.key?(:api_key) && attrs[:api_key].blank?
      attrs = attrs.except(:api_key_encrypted) if attrs.key?(:api_key_encrypted) && attrs[:api_key_encrypted].blank?

      if attrs.key?(:status)
        allowed_statuses =
          if agent.external_worker?
            %w[disabled offline]
          else
            %w[active inactive pending_test]
          end
        attrs = attrs.except(:status) unless allowed_statuses.include?(attrs[:status].to_s)
      end

      promote_requested = agent.internal_llm? && attrs[:orchestrator_role].to_s == "primary" && agent.orchestrator_role != "primary"
      attrs = attrs.except(:orchestrator_role, :priority_order) if promote_requested

      Agent.transaction do
        agent.update!(attrs) if attrs.any?
        agent.promote_to_primary! if promote_requested
      end

      render json: { agent: ApiJson.agent(agent.reload) }
    end

    def promote_primary
      agent = Agent.find(params[:id])
      unless agent.internal_llm?
        return render json: { error: "Yalnızca dahili LLM ajanları Ana Orchestrator yapılabilir" }, status: :unprocessable_entity
      end

      agent.promote_to_primary!
      agents = Agent.includes(:current_task).ordered_by_priority.to_a
      render json: {
        agent: ApiJson.agent(agent.reload),
        agents: agents.map { |a| ApiJson.agent(a) }
      }
    end

    def destroy
      agent = Agent.find(params[:id])
      if agent.is_system_default?
        return render json: { error: "Sistem varsayılan ajanı silinemez" }, status: :unprocessable_entity
      end

      unless agent.destroy
        return render json: { error: agent.errors.full_messages.to_sentence.presence || "Ajan silinemedi" },
          status: :unprocessable_entity
      end

      head :no_content
    end

    def test
      agent = Agent.find(params[:id])
      if agent.external_worker?
        return render json: {
          ok: agent.available_for_external_dispatch?,
          status: agent.effective_status,
          latency_ms: 0,
          error: agent.available_for_external_dispatch? ? nil : "Harici ajan çevrimdışı. Lokal worker scripti ile heartbeat gönderin.",
          agent: ApiJson.agent(agent)
        }
      end

      result = Agents::HealthCheckService.new(agent).call
      render json: {
        ok: result.ok?,
        status: result.status,
        latency_ms: result.latency_ms,
        error: result.error,
        agent: ApiJson.agent(agent.reload)
      }
    end

    private

    def agent_params
      source = params[:agent].is_a?(ActionController::Parameters) ? params.require(:agent) : params
      permitted = source.permit(
        :name,
        :slug,
        :agent_type,
        :provider,
        :endpoint_url,
        :api_key,
        :api_key_encrypted,
        :llm_model,
        :system_prompt,
        :cost_tier,
        :orchestrator_role,
        :priority_order,
        :status
      ).to_h.symbolize_keys

      if source.key?(:specialties)
        permitted[:specialties] = normalize_specialties_param(source[:specialties])
      end

      if permitted.key?(:api_key) && !permitted.key?(:api_key_encrypted)
        permitted[:api_key_encrypted] = permitted.delete(:api_key)
      else
        permitted.delete(:api_key)
      end

      permitted
    end

    def normalize_specialties_param(raw)
      list =
        case raw
        when Array
          raw
        when String
          raw.split(/[,;\n]/)
        else
          []
        end

      list.map { |s| s.to_s.strip.downcase }.reject(&:blank?).uniq.first(20)
    end
  end
end

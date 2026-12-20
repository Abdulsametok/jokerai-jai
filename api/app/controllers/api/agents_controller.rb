module Api
  class AgentsController < ApplicationController
    def index
      agents = Agent.includes(:current_task).order(created_at: :desc, id: :desc).to_a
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
      attrs = agent_params.except(:status)
      agent_type = attrs[:agent_type].presence || "external_worker"
      initial_status = agent_type == "internal_llm" ? "pending_test" : "offline"

      agent = Agent.new(attrs.merge(agent_type: agent_type, status: initial_status))
      agent.save!

      payload = { agent: ApiJson.agent(agent) }
      # Return raw Bearer token ONCE at creation time for external workers.
      payload[:api_token] = agent.raw_api_token if agent.external_worker? && agent.raw_api_token.present?

      render json: payload, status: :created
    end

    def update
      agent = Agent.find(params[:id])
      attrs = agent_params.except(:agent_type)

      # Keep existing encrypted API key when the form leaves it blank.
      attrs = attrs.except(:api_key) if attrs.key?(:api_key) && attrs[:api_key].blank?
      attrs = attrs.except(:api_key_encrypted) if attrs.key?(:api_key_encrypted) && attrs[:api_key_encrypted].blank?

      if attrs.key?(:status)
        allowed_statuses = agent.external_worker? ? %w[disabled offline] : %w[inactive pending_test]
        attrs = attrs.except(:status) unless allowed_statuses.include?(attrs[:status].to_s)
      end

      agent.update!(attrs)
      render json: { agent: ApiJson.agent(agent.reload) }
    end

    def destroy
      agent = Agent.find(params[:id])
      agent.destroy!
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
      specs_rule = source[:specialties].is_a?(Array) ? { specialties: [] } : :specialties
      permitted = source.permit(
        :name,
        :slug,
        :agent_type,
        :provider,
        :endpoint_url,
        :api_key,
        :api_key_encrypted,
        :model_name,
        :system_prompt,
        :cost_tier,
        :status,
        specs_rule
      )

      if permitted.key?(:api_key) && !permitted.key?(:api_key_encrypted)
        permitted[:api_key_encrypted] = permitted.delete(:api_key)
      else
        permitted.delete(:api_key)
      end

      permitted
    end
  end
end

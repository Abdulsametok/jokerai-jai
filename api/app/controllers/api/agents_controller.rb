module Api
  class AgentsController < ApplicationController
    def index
      scope = Agent.order(created_at: :desc, id: :desc)
      scope = scope.where(status: params[:status]) if params[:status].present? && Agent::STATUSES.include?(params[:status])
      render json: { agents: scope.map { |agent| ApiJson.agent(agent) } }
    end

    def create
      attrs = agent_params
      # Status ALWAYS starts as pending_test until HealthCheckService passes.
      attrs = attrs.except(:status)
      agent = Agent.new(attrs.merge(status: "pending_test"))
      agent.save!
      render json: { agent: ApiJson.agent(agent) }, status: :created
    end

    def update
      agent = Agent.find(params[:id])
      attrs = agent_params

      # Keep existing encrypted API key when the form leaves it blank.
      if attrs.key?(:api_key) && attrs[:api_key].blank?
        attrs = attrs.except(:api_key)
      end
      if attrs.key?(:api_key_encrypted) && attrs[:api_key_encrypted].blank?
        attrs = attrs.except(:api_key_encrypted)
      end

      # Prevent bypassing health check to force active status directly.
      if attrs.key?(:status) && !%w[inactive pending_test].include?(attrs[:status].to_s)
        attrs = attrs.except(:status)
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

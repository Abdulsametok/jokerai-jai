module Api
  class AgentRunsController < ApplicationController
    def create
      task = find_task!(params[:task_id])
      raise Forbidden, "Bu görev ajan tarafından yürütülebilir olarak işaretli değil" unless task.agent_executable
      if %w[queued working].include?(task.agent_state) || %w[queued_for_agent in_progress_by_agent].include?(task.external_execution_status)
        raise Forbidden, "Ajan bu görev üzerinde zaten çalışıyor veya kuyrukta bekliyor"
      end

      if task.assigned_agent&.external_worker? && !task.assigned_agent.available_for_external_dispatch?
        raise Forbidden, "Atanan harici ajan '#{task.assigned_agent.name}' şu an çevrimdışı (son 2 dakikada heartbeat alınmadı). Önce lokal worker bağlantısını başlatın."
      end

      AgentPipeline.enqueue_execution(task)
      render json: { task: ApiJson.task_detail(task.reload, current_user) }, status: :accepted
    end
  end
end

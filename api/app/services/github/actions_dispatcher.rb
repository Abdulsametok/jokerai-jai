module Github
  # Dispatches a JokerAI task directly to GitHub Actions (Claude Code Action)
  # using a short-lived HMAC-signed task token for secure callbacks.
  class ActionsDispatcher
    TOKEN_PURPOSE = :github_actions_task
    TOKEN_TTL = 2.hours

    class << self
      def verifier
        secret = ENV["SECRET_KEY_BASE"].presence ||
          (begin
            Rails.application.secret_key_base.presence
          rescue StandardError
            nil
          end) ||
          "jokerai-github-actions-fallback-secret"
        ActiveSupport::MessageVerifier.new(secret, digest: "SHA256", serializer: JSON)
      end

      def generate_task_token(task_id:, project_id:)
        verifier.generate(
          { "task_id" => task_id.to_i, "project_id" => project_id.to_i },
          expires_in: TOKEN_TTL,
          purpose: TOKEN_PURPOSE
        )
      end

      def verify_task_token(token)
        return nil if token.blank?

        verifier.verify(token.to_s.strip, purpose: TOKEN_PURPOSE)
      rescue ActiveSupport::MessageVerifier::InvalidSignature
        nil
      end
    end

    def initialize(task:, user:, api_base_url: nil, client: nil)
      @task = task
      @project = task.project
      @user = user
      @api_base_url = (api_base_url.presence || ENV["PUBLIC_API_URL"].presence || "https://api-jokerai.abdulsametok.com").sub(%r{/+\z}, "")
      @client = client || Github::Client.new(access_token: resolve_github_token!)
    end

    def dispatch!
      raise Github::Client::Error, "Bu projeye bağlı bir GitHub reposu yok. Önce proje başlığından GitHub reposu bağlayın." if @project.github_repo_full_name.blank?

      unless @project.github_workflow_installed?
        Github::WorkflowInstaller.new(client: @client, project: @project).install!
      end

      branch_name = "jokerai/task-#{@task.id}"
      token = self.class.generate_task_token(task_id: @task.id, project_id: @project.id)
      ref = @project.github_default_branch.presence || "main"

      @client.dispatch_workflow(
        full_name: @project.github_repo_full_name,
        workflow_file: Github::WorkflowInstaller::WORKFLOW_FILE,
        ref: ref,
        inputs: {
          task_id: @task.id.to_s,
          branch_name: branch_name,
          jokerai_api_url: @api_base_url,
          task_token: token
        }
      )

      actions_url = "https://github.com/#{@project.github_repo_full_name}/actions/workflows/#{Github::WorkflowInstaller::WORKFLOW_FILE}"

      Task.transaction do
        @task.update!(
          agent_executable: true,
          agent_state: "working",
          external_execution_status: "in_progress_by_agent",
          github_branch: branch_name,
          github_workflow_run_url: actions_url
        )
        AgentRun.create!(
          kind: "execute",
          model: "github-actions:claude-code",
          tokens_in: 0,
          tokens_out: 0,
          cost_usd: 0.0,
          duration_ms: 0,
          status: "ok",
          execution_mode: "external_worker",
          decision_reason: "GitHub Actions (#{@project.github_repo_full_name}) üzerinde Claude Code Action bulutta tetiklendi (branch: #{branch_name}).",
          confidence_score: 1.0,
          user: @user,
          goal: @project.goal,
          task: @task
        )
        Activity.log!(
          project: @project,
          task: @task,
          actor: @user,
          action: "agent_queued",
          data: { github_repo: @project.github_repo_full_name, branch: branch_name, runner: "github_actions_claude" }
        )
        @project.touch
      end

      { repo: @project.github_repo_full_name, branch: branch_name, actions_url: actions_url }
    end

    private

    def resolve_github_token!
      token = @user&.github_access_token_encrypted.presence ||
        @project.owner&.github_access_token_encrypted.presence
      raise Github::Client::Error, "GitHub hesabı bağlı değil. Lütfen proje başlığındaki 'GitHub Bağla' butonundan GitHub ile bağlanın." if token.blank?

      token
    end
  end
end

module Api
  # Manages user GitHub connection (synced from Next.js Better Auth GitHub OAuth
  # or PAT fallback), repo listing/creation, and project <-> GitHub repo linking.
  class GithubController < ApplicationController
    # GET /api/github/status
    def status
      render json: {
        connected: current_user.github_connected?,
        username: current_user.github_username,
        connected_at: current_user.github_connected_at
      }
    end

    # POST /api/github/connect
    def connect
      token = params.require(:access_token).to_s.strip
      raise ActionController::ParameterMissing, :access_token if token.blank?

      viewer = Github::Client.new(access_token: token).viewer
      username = viewer["login"].to_s.presence || params[:username].to_s.presence || "github-user"

      current_user.update!(
        github_username: username,
        github_access_token_encrypted: token,
        github_connected_at: Time.current
      )

      render json: {
        connected: true,
        username: current_user.github_username,
        connected_at: current_user.github_connected_at
      }
    rescue Github::Client::Error => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    # DELETE /api/github/disconnect
    def disconnect
      current_user.update!(
        github_username: nil,
        github_access_token_encrypted: nil,
        github_connected_at: nil
      )
      render json: { connected: false, username: nil }
    end

    # GET /api/github/repos
    def repos
      client = github_client!
      raw_repos = Array(client.list_repos(per_page: 60))
      render json: {
        username: current_user.github_username,
        repos: raw_repos.map { |r| format_repo(r) }
      }
    rescue Github::Client::Error => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    # POST /api/github/repos
    def create_repo
      client = github_client!
      name = params.require(:name).to_s.strip
      description = params[:description].to_s.strip
      is_private = params.key?(:private) ? ActiveModel::Type::Boolean.new.cast(params[:private]) : true

      created = client.create_repo(name: name, description: description, private_repo: is_private)
      repo_json = format_repo(created)

      linked_project = nil
      if params[:project_id].present?
        project = find_project!(params[:project_id])
        require_manager!(project)
        link_and_install!(project, repo_json, client: client)
        linked_project = ApiJson.project_detail(project.reload, current_user)
      end

      render json: { repo: repo_json, project: linked_project }, status: :created
    rescue Github::Client::Error => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    # POST /api/projects/:project_id/github/link
    def link_project
      project = find_project!(params[:project_id])
      require_manager!(project)
      client = github_client!

      full_name = params.require(:repo_full_name).to_s.strip
      repo_data = client.get_repo(full_name)
      repo_json = format_repo(repo_data)

      install_wf = params.key?(:install_workflow) ? ActiveModel::Type::Boolean.new.cast(params[:install_workflow]) : true
      workflow_error = link_and_install!(project, repo_json, client: client, install_workflow: install_wf)

      render json: {
        project: ApiJson.project_detail(project.reload, current_user),
        workflow_error: workflow_error
      }
    rescue Github::Client::Error => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    # DELETE /api/projects/:project_id/github/link
    def unlink_project
      project = find_project!(params[:project_id])
      require_manager!(project)

      project.update!(
        github_repo_full_name: nil,
        github_repo_url: nil,
        github_default_branch: "main",
        github_workflow_installed: false
      )
      render json: { project: ApiJson.project_detail(project.reload, current_user) }
    end

    # POST /api/projects/:project_id/github/install_workflow
    def install_workflow
      project = find_project!(params[:project_id])
      require_manager!(project)
      client = github_client!

      Github::WorkflowInstaller.new(client: client, project: project).install!
      render json: { project: ApiJson.project_detail(project.reload, current_user) }
    rescue Github::Client::Error => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    private

    def github_client!
      unless current_user.github_connected?
        raise Github::Client::Error, "GitHub hesabı bağlı değil. Önce GitHub ile bağlanın."
      end

      Github::Client.new(access_token: current_user.github_access_token_encrypted)
    end

    def format_repo(raw)
      {
        id: raw["id"],
        name: raw["name"],
        full_name: raw["full_name"],
        html_url: raw["html_url"],
        description: raw["description"],
        private: !!raw["private"],
        default_branch: raw["default_branch"].presence || "main",
        updated_at: raw["updated_at"]
      }
    end

    def link_and_install!(project, repo_json, client:, install_workflow: true)
      project.update!(
        github_repo_full_name: repo_json[:full_name],
        github_repo_url: repo_json[:html_url],
        github_default_branch: repo_json[:default_branch],
        github_workflow_installed: false
      )

      return nil unless install_workflow

      begin
        Github::WorkflowInstaller.new(client: client, project: project).install!
        nil
      rescue Github::Client::Error => e
        Rails.logger.warn("[GithubController] Workflow install warning for #{repo_json[:full_name]}: #{e.message}")
        e.message
      end
    end
  end
end

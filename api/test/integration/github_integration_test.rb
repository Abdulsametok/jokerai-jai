require "test_helper"

class GithubIntegrationTest < ActionDispatch::IntegrationTest
  FakeResponse = Struct.new(:code, :body, keyword_init: true)

  setup do
    seed_demo
  end

  teardown do
    Github::Client.http_requester = nil
  end

  test "user connects github, creates repo, links workflow, dispatches via HITL, and receives PR callback" do
    sign_in :deniz
    project = Project.first
    todo = project.section_of_kind("todo")

    dispatched_workflows = []
    Github::Client.http_requester = lambda do |method:, uri:, body:, **|
      case [ method, uri.path ]
      when [ :get, "/user" ]
        FakeResponse.new(code: "200", body: { login: "abdulsametok" }.to_json)
      when [ :post, "/user/repos" ]
        FakeResponse.new(code: "201", body: {
          id: 99, name: "yilan-oyunu", full_name: "abdulsametok/yilan-oyunu",
          html_url: "https://github.com/abdulsametok/yilan-oyunu",
          description: "Yılan oyunu", private: true, default_branch: "main"
        }.to_json)
      when [ :get, "/repos/abdulsametok/yilan-oyunu/contents/.github/workflows/jokerai-claude.yml" ]
        FakeResponse.new(code: "404", body: { message: "Not Found" }.to_json)
      when [ :put, "/repos/abdulsametok/yilan-oyunu/contents/.github/workflows/jokerai-claude.yml" ]
        FakeResponse.new(code: "201", body: { content: { path: ".github/workflows/jokerai-claude.yml" } }.to_json)
      when [ :post, "/repos/abdulsametok/yilan-oyunu/actions/workflows/jokerai-claude.yml/dispatches" ]
        dispatched_workflows << JSON.parse(body)
        FakeResponse.new(code: "204", body: "")
      else
        FakeResponse.new(code: "200", body: [].to_json)
      end
    end

    # 1. Connect GitHub token -> stored encrypted, never returned in status
    post "/api/github/connect", params: { access_token: "gho_secret_token_abc123" }, as: :json, headers: json_headers
    assert_response :success
    assert_equal true, body["connected"]
    assert_equal "abdulsametok", body["username"]
    refute_includes response.body, "gho_secret_token_abc123"

    # 2. Create GitHub repo from JokerAI & link to project + install workflow
    post "/api/github/repos", params: {
      name: "yilan-oyunu",
      description: "HTML5 Canvas Yılan Oyunu",
      private: true,
      project_id: project.id
    }, as: :json, headers: json_headers
    assert_response :created
    assert_equal "abdulsametok/yilan-oyunu", project.reload.github_repo_full_name
    assert_equal true, project.github_workflow_installed

    # 3. HITL approve_and_dispatch triggers GitHub Actions workflow_dispatch
    plan_task = project.tasks.create!(
      section: todo,
      title: "Yılan oyunu teknik planı",
      description: "Canvas tabanlı oyun planı.",
      agent_executable: true,
      agent_kind: "draft",
      agent_state: "awaiting_review",
      assignee: user(:deniz)
    )
    artifact = plan_task.artifacts.create!(
      version: 1, kind: "draft", title: "Yılan Oyunu Planı",
      content: "## Plan\n\nindex.html ve snake.js oluştur.", status: "pending_review"
    )

    post "/api/artifacts/#{artifact.id}/approve_and_dispatch",
      params: { dispatch_mode: "github_actions" },
      as: :json, headers: json_headers
    assert_response :success
    assert_equal "github_actions", body["dispatch_mode"]
    assert_equal 1, dispatched_workflows.size

    dispatched_task_id = body.dig("dispatched_task", "id")
    task_token = dispatched_workflows.first.dig("inputs", "task_token")
    assert task_token.present?

    # 4. GitHub Actions runner fetches plan & reports PR completion via callback
    get "/api/github/actions/tasks/#{dispatched_task_id}",
      headers: { "Authorization" => "Bearer #{task_token}" }
    assert_response :success
    assert_includes body["plan_markdown"], "index.html ve snake.js"

    post "/api/github/actions/tasks/#{dispatched_task_id}/callback", params: {
      status: "completed",
      summary: "Yılan oyunu geliştirildi ve PR açıldı.",
      pr_url: "https://github.com/abdulsametok/yilan-oyunu/pull/1",
      branch: "jokerai/task-#{dispatched_task_id}",
      run_url: "https://github.com/abdulsametok/yilan-oyunu/actions/runs/1001",
      artifacts: [ { kind: "file", path: "index.html", summary: "A" } ]
    }, as: :json, headers: { "Authorization" => "Bearer #{task_token}" }

    assert_response :success
    dispatched = Task.find(dispatched_task_id)
    assert_equal "awaiting_review", dispatched.agent_state
    assert_equal "https://github.com/abdulsametok/yilan-oyunu/pull/1", dispatched.github_pr_url
    assert_equal 1, dispatched.artifacts.count
  end
end

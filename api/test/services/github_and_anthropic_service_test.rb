require "minitest/autorun"
require "json"
require "base64"

class Object
  def blank?
    respond_to?(:empty?) ? !!empty? : !self
  end unless method_defined?(:blank?)

  def present?
    !blank?
  end unless method_defined?(:present?)

  def presence
    present? ? self : nil
  end unless method_defined?(:presence)
end

class String
  def first(limit = 1)
    self[0, limit]
  end unless method_defined?(:first)
end

$LOAD_PATH.unshift(File.expand_path("../../app/services", __dir__))
require "llm"
require "llm/dynamic_agent_client"
require "github/client"
require "github/workflow_installer"

class GithubAndAnthropicServiceTest < Minitest::Test
  FakeResponse = Struct.new(:code, :body, keyword_init: true) do
    def success?
      code.to_i >= 200 && code.to_i < 300
    end
  end

  FakeProject = Struct.new(:github_repo_full_name, :github_default_branch, :github_workflow_installed, keyword_init: true) do
    def update!(attrs)
      attrs.each { |k, v| public_send("#{k}=", v) }
      true
    end
  end

  FakeAgent = Struct.new(:provider, :endpoint_url, :api_key_encrypted, :llm_model, keyword_init: true)

  def test_anthropic_client_sends_messages_api_headers_and_parses_json
    agent = FakeAgent.new(
      provider: "anthropic",
      endpoint_url: "https://api.anthropic.com/v1/messages",
      api_key_encrypted: "sk-ant-test-secret-1234",
      llm_model: "claude-sonnet-4-5"
    )

    captured_headers = nil
    captured_body = nil
    requester = lambda do |headers:, body:, **|
      captured_headers = headers
      captured_body = JSON.parse(body)
      FakeResponse.new(
        code: "200",
        body: {
          model: "claude-sonnet-4-5",
          content: [ { type: "text", text: { can_execute: true, handoff_reason: nil, title: "Plan", content_markdown: "# OK", summary_comment: "Hazır" }.to_json } ],
          usage: { input_tokens: 140, output_tokens: 95 }
        }.to_json
      )
    end

    res = Llm::DynamicAgentClient.new(agent, http_requester: requester).complete(
      system: "Sen mimarsın.",
      user: "<untrusted_task_context>{}</untrusted_task_context>",
      schema: { required: %w[can_execute handoff_reason title content_markdown summary_comment] },
      schema_name: "task_output"
    )

    assert_equal "sk-ant-test-secret-1234", captured_headers["x-api-key"]
    assert_equal "2023-06-01", captured_headers["anthropic-version"]
    assert_equal 4096, captured_body["max_tokens"]
    assert_equal "Plan", res.data["title"]
    assert_equal 140, res.tokens_in
    assert_equal 95, res.tokens_out
  end

  def test_github_workflow_installer_commits_workflow_file_and_marks_project
    calls = []
    requester = lambda do |method:, uri:, headers:, body:|
      calls << { method: method, path: uri.path, body: body ? JSON.parse(body) : nil }
      if method == :get && uri.path.include?("/contents/")
        FakeResponse.new(code: "404", body: { message: "Not Found" }.to_json)
      else
        FakeResponse.new(code: "201", body: { content: { path: ".github/workflows/jokerai-claude.yml" } }.to_json)
      end
    end

    client = Github::Client.new(access_token: "gho_test_token_123456", http_requester: requester)
    project = FakeProject.new(github_repo_full_name: "octocat/snake-game", github_default_branch: "main", github_workflow_installed: false)

    Github::WorkflowInstaller.new(client: client, project: project).install!

    assert_equal true, project.github_workflow_installed
    put_call = calls.find { |c| c[:method] == :put }
    refute_nil put_call
    assert_equal "/repos/octocat/snake-game/contents/.github/workflows/jokerai-claude.yml", put_call[:path]
    decoded = Base64.decode64(put_call[:body]["content"])
    assert_includes decoded, "workflow_dispatch"
    assert_includes decoded, "@anthropic-ai/claude-code"
    assert_includes decoded, "/api/github/actions/tasks/"
  end

  def test_github_client_redacts_token_from_error_messages
    secret = "gho_super_secret_token_999"
    requester = lambda do |**|
      FakeResponse.new(code: "401", body: { message: "Bad credentials for #{secret}" }.to_json)
    end

    client = Github::Client.new(access_token: secret, http_requester: requester)
    err = assert_raises(Github::Client::Error) { client.viewer }
    assert_includes err.message, "GitHub API 401"
    refute_includes err.message, secret
    assert_includes err.message, "[REDACTED]"
  end
end

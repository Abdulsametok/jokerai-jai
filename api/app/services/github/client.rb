require "net/http"
require "openssl"
require "json"
require "uri"
require "base64"

module Github
  # Minimal, zero-gem GitHub REST API v3 client using Net::HTTP.
  # Supports injectable `http_requester` for deterministic tests.
  class Client
    API_BASE = "https://api.github.com".freeze

    class Error < StandardError
      attr_reader :status_code

      def initialize(message, status_code: nil)
        @status_code = status_code
        super(message)
      end
    end

    class << self
      attr_accessor :http_requester
    end

    def initialize(access_token:, http_requester: nil)
      @access_token = access_token.to_s.strip
      @http_requester = http_requester || self.class.http_requester
      raise Error, "GitHub erişim anahtarı eksik" if @access_token.blank?
    end

    def viewer
      request(:get, "/user")
    end

    def viewer_emails
      request(:get, "/user/emails")
    rescue Error
      []
    end

    def list_repos(per_page: 50)
      request(:get, "/user/repos?sort=updated&affiliation=owner,collaborator&per_page=#{per_page.to_i.clamp(1, 100)}")
    end

    def get_repo(full_name)
      request(:get, "/repos/#{sanitize_repo(full_name)}")
    end

    def create_repo(name:, description: nil, private_repo: true)
      request(:post, "/user/repos", body: {
        name: name.to_s.strip,
        description: description.to_s.strip.presence,
        private: !!private_repo,
        auto_init: true
      }.compact)
    end

    # Creates or updates a file in the repository (used to install .github/workflows/jokerai-claude.yml).
    def upsert_file(full_name:, path:, content:, message:, branch: nil)
      repo = sanitize_repo(full_name)
      clean_path = path.to_s.sub(%r{\A/+}, "")
      existing_sha = fetch_file_sha(repo, clean_path, branch: branch)

      payload = {
        message: message,
        content: Base64.strict_encode64(content.to_s),
        branch: branch.presence,
        sha: existing_sha
      }.compact

      request(:put, "/repos/#{repo}/contents/#{clean_path}", body: payload)
    end

    # Triggers a `workflow_dispatch` event on GitHub Actions.
    def dispatch_workflow(full_name:, workflow_file:, ref:, inputs: {})
      repo = sanitize_repo(full_name)
      request(
        :post,
        "/repos/#{repo}/actions/workflows/#{workflow_file}/dispatches",
        body: { ref: ref, inputs: inputs.transform_keys(&:to_s).transform_values(&:to_s) },
        allow_empty: true
      )
    end

    private

    def fetch_file_sha(repo, path, branch: nil)
      query = branch.present? ? "?ref=#{URI.encode_uri_component(branch)}" : ""
      res = request(:get, "/repos/#{repo}/contents/#{path}#{query}")
      res.is_a?(Hash) ? res["sha"] : nil
    rescue Error => e
      return nil if e.status_code == 404

      raise
    end

    def sanitize_repo(full_name)
      cleaned = full_name.to_s.strip
      unless cleaned.match?(%r{\A[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\z})
        raise Error, "Geçersiz GitHub repo adı: #{cleaned}"
      end

      cleaned
    end

    def request(method, path, body: nil, allow_empty: false)
      uri = URI.parse("#{API_BASE}#{path}")
      headers = {
        "Accept" => "application/vnd.github+json",
        "Authorization" => "Bearer #{@access_token}",
        "User-Agent" => "JokerAI-GitHub-Bridge",
        "X-GitHub-Api-Version" => "2022-11-28"
      }
      headers["Content-Type"] = "application/json" if body

      response = execute_http(method: method, uri: uri, headers: headers, body: body&.to_json)
      code = response.code.to_i
      raw = response.body.to_s
      parsed = raw.strip.empty? ? nil : parse_json_safe(raw)

      unless code >= 200 && code < 300
        detail = parsed.is_a?(Hash) ? (parsed["message"] || parsed["error"]) : raw.first(200)
        raise Error.new(sanitize_message("GitHub API #{code}: #{detail.presence || 'Bilinmeyen hata'}"), status_code: code)
      end

      return {} if allow_empty && parsed.nil?

      parsed
    rescue Net::OpenTimeout, Net::ReadTimeout, Timeout::Error
      raise Error, "GitHub API zaman aşımına uğradı"
    rescue SocketError, Errno::ECONNREFUSED, OpenSSL::SSL::SSLError => e
      raise Error, sanitize_message("GitHub bağlantı hatası: #{e.message}")
    end

    def execute_http(method:, uri:, headers:, body:)
      if @http_requester
        return @http_requester.call(method: method, uri: uri, headers: headers, body: body)
      end

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true
      http.open_timeout = 10
      http.read_timeout = 30

      klass = case method
      when :get then Net::HTTP::Get
      when :post then Net::HTTP::Post
      when :put then Net::HTTP::Put
      when :delete then Net::HTTP::Delete
      else raise ArgumentError, "Unsupported HTTP method: #{method}"
      end

      req = klass.new(uri)
      headers.each { |k, v| req[k] = v }
      req.body = body if body
      http.request(req)
    end

    def parse_json_safe(raw)
      JSON.parse(raw)
    rescue JSON::ParserError
      nil
    end

    def sanitize_message(msg)
      text = msg.to_s
      text = text.gsub(@access_token, "[REDACTED]") if @access_token.length >= 6
      text.first(400)
    end
  end
end

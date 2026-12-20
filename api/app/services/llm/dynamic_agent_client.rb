require "net/http"
require "openssl"
require "json"
require "uri"

module Llm
  # Multi-provider HTTP client for dynamic Agent Registry entries.
  # Supports Gemini (native REST & OpenAI-compatible), OpenAI, Groq, OpenRouter,
  # Hugging Face Inference Router, and OpenAI-compatible custom_api endpoints.
  class DynamicAgentClient
    class HttpError < Llm::Error
      attr_reader :status_code

      def initialize(message, status_code: nil)
        @status_code = status_code
        super(message)
      end
    end

    class JsonParseError < HttpError; end

    DEFAULT_MAX_OUTPUT_TOKENS = 4096
    MAX_JSON_RETRIES = 1

    attr_reader :agent

    class << self
      # Optional test hook: callable accepting (uri:, headers:, body:, open_timeout:, read_timeout:)
      # and returning a struct/object responding to #code, #body, and #success? (or Net::HTTPResponse).
      attr_accessor :http_requester
    end

    def initialize(agent, http_requester: nil)
      @agent = agent
      @http_requester = http_requester || self.class.http_requester
    end

    def model
      agent.llm_model
    end

    # Minimal ping call used by Agents::HealthCheckService.
    def ping!(open_timeout: 8, read_timeout: 15)
      if gemini_native?
        ping_gemini(open_timeout: open_timeout, read_timeout: read_timeout)
      elsif anthropic_native?
        ping_anthropic(open_timeout: open_timeout, read_timeout: read_timeout)
      else
        ping_openai_compatible(open_timeout: open_timeout, read_timeout: read_timeout)
      end
    end

    # Full structured task completion call used by TaskExecutor.
    def complete(system:, user:, schema:, schema_name:, open_timeout: 10, read_timeout: 60)
      if gemini_native?
        complete_gemini(system: system, user: user, schema: schema, schema_name: schema_name,
          open_timeout: open_timeout, read_timeout: read_timeout)
      elsif anthropic_native?
        complete_anthropic(system: system, user: user, schema: schema, schema_name: schema_name,
          open_timeout: open_timeout, read_timeout: read_timeout)
      else
        complete_openai_compatible(system: system, user: user, schema: schema, schema_name: schema_name,
          open_timeout: open_timeout, read_timeout: read_timeout)
      end
    end

    private

    def provider
      agent.provider.to_s.downcase
    end

    def api_key
      agent.api_key_encrypted.to_s
    end

    def gemini_native?
      provider == "gemini" && !agent.endpoint_url.to_s.include?("/chat/completions")
    end

    def anthropic_native?
      provider == "anthropic"
    end

    def resolved_uri
      raw = agent.endpoint_url.to_s.strip
      if gemini_native?
        if raw.include?("{model}")
          raw = raw.gsub("{model}", URI.encode_uri_component(agent.llm_model))
        elsif !raw.include?(":generateContent")
          base = raw.chomp("/")
          raw = base.end_with?("/models") ? "#{base}/#{agent.llm_model}:generateContent" : "#{base}/models/#{agent.llm_model}:generateContent"
        end
      end
      URI.parse(raw)
    rescue URI::InvalidURIError => e
      raise HttpError.new("Geçersiz endpoint URL: #{e.message}")
    end

    def ping_gemini(open_timeout:, read_timeout:)
      payload = {
        contents: [ { role: "user", parts: [ { text: "Ping. Reply with OK." } ] } ],
        generationConfig: { maxOutputTokens: 16, temperature: 0.0 }
      }
      body = perform_json_post(resolved_uri, gemini_headers, payload, open_timeout: open_timeout, read_timeout: read_timeout)
      text = extract_gemini_text(body)
      raise HttpError.new("Gemini boş yanıt döndürdü") if text.blank?

      { ok: true, content: text, model: agent.llm_model }
    end

    def ping_anthropic(open_timeout:, read_timeout:)
      payload = {
        model: agent.llm_model,
        max_tokens: 16,
        messages: [ { role: "user", content: "Ping. Reply with OK." } ]
      }
      body = perform_json_post(resolved_uri, anthropic_headers, payload, open_timeout: open_timeout, read_timeout: read_timeout)
      text = extract_anthropic_text(body)
      raise HttpError.new("Anthropic boş yanıt döndürdü") if text.blank?

      { ok: true, content: text, model: body["model"].presence || agent.llm_model }
    end

    def ping_openai_compatible(open_timeout:, read_timeout:)
      payload = {
        model: agent.llm_model,
        max_tokens: 16,
        temperature: 0.0,
        messages: [
          { role: "user", content: "Ping. Reply with OK." }
        ]
      }
      body = perform_json_post(resolved_uri, openai_headers, payload, open_timeout: open_timeout, read_timeout: read_timeout)
      text = extract_openai_or_custom_text(body)
      raise HttpError.new("API boş veya geçersiz yanıt döndürdü") if text.blank?

      { ok: true, content: text, model: body["model"].presence || agent.llm_model }
    end

    def complete_gemini(system:, user:, schema:, schema_name:, open_timeout:, read_timeout:)
      schema_instruction = build_schema_instruction(schema, schema_name)
      attempts = 0
      total_in = 0
      total_out = 0
      retry_hint = nil

      loop do
        attempts += 1
        user_text =
          if retry_hint
            "#{user}\n\n[DÜZELTME UYARISI]: #{retry_hint}"
          else
            user
          end

        payload = {
          systemInstruction: {
            parts: [ { text: "#{system}\n\n#{schema_instruction}" } ]
          },
          contents: [
            { role: "user", parts: [ { text: user_text } ] }
          ],
          generationConfig: {
            temperature: attempts == 1 ? 0.2 : 0.0,
            maxOutputTokens: DEFAULT_MAX_OUTPUT_TOKENS,
            responseMimeType: "application/json"
          }
        }

        body = perform_json_post(resolved_uri, gemini_headers, payload, open_timeout: open_timeout, read_timeout: read_timeout)
        total_in += body.dig("usageMetadata", "promptTokenCount").to_i
        total_out += body.dig("usageMetadata", "candidatesTokenCount").to_i
        raw_text = extract_gemini_text(body)

        begin
          parsed = extract_json!(raw_text, schema)
          return Result.new(
            data: parsed,
            model: body["modelVersion"].presence || agent.llm_model,
            tokens_in: total_in,
            tokens_out: total_out
          )
        rescue JsonParseError => e
          raise if attempts > MAX_JSON_RETRIES

          retry_hint = "Önceki yanıtın geçersiz JSON üretti (#{e.message}). Lütfen markdown kod bloğu (```) kullanmadan, metin içindeki çift tırnak (\\\") ve satır sonlarını (\\n) doğru kaçışlayarak YALNIZCA geçerli tek bir JSON nesnesi döndür."
        end
      end
    end

    def complete_anthropic(system:, user:, schema:, schema_name:, open_timeout:, read_timeout:)
      schema_instruction = build_schema_instruction(schema, schema_name)
      attempts = 0
      total_in = 0
      total_out = 0
      retry_hint = nil

      loop do
        attempts += 1
        user_text = retry_hint ? "#{user}\n\n[DÜZELTME UYARISI]: #{retry_hint}" : user
        payload = {
          model: agent.llm_model,
          max_tokens: DEFAULT_MAX_OUTPUT_TOKENS,
          temperature: attempts == 1 ? 0.2 : 0.0,
          system: "#{system}\n\n#{schema_instruction}",
          messages: [ { role: "user", content: user_text } ]
        }

        body = perform_json_post(resolved_uri, anthropic_headers, payload, open_timeout: open_timeout, read_timeout: read_timeout)
        total_in += body.dig("usage", "input_tokens").to_i
        total_out += body.dig("usage", "output_tokens").to_i
        raw_text = extract_anthropic_text(body)

        begin
          parsed = extract_json!(raw_text, schema)
          return Result.new(
            data: parsed,
            model: body["model"].presence || agent.llm_model,
            tokens_in: total_in,
            tokens_out: total_out
          )
        rescue JsonParseError => e
          raise if attempts > MAX_JSON_RETRIES

          retry_hint = "Önceki yanıtın geçersiz JSON üretti (#{e.message}). Lütfen markdown kod bloğu kullanmadan YALNIZCA geçerli tek bir JSON nesnesi döndür."
        end
      end
    end

    def complete_openai_compatible(system:, user:, schema:, schema_name:, open_timeout:, read_timeout:)
      schema_instruction = build_schema_instruction(schema, schema_name)
      attempts = 0
      total_in = 0
      total_out = 0
      retry_hint = nil

      loop do
        attempts += 1
        user_text = retry_hint ? "#{user}\n\n[DÜZELTME UYARISI]: #{retry_hint}" : user
        payload = {
          model: agent.llm_model,
          temperature: attempts == 1 ? 0.2 : 0.0,
          max_tokens: DEFAULT_MAX_OUTPUT_TOKENS,
          messages: [
            { role: "system", content: provider == "openai" ? system : "#{system}\n\n#{schema_instruction}" },
            { role: "user", content: user_text }
          ]
        }

        if provider == "openai"
          payload[:response_format] = {
            type: "json_schema",
            json_schema: { name: schema_name, strict: true, schema: schema }
          }
        end

        body = perform_json_post(resolved_uri, openai_headers, payload, open_timeout: open_timeout, read_timeout: read_timeout)
        refusal = body.dig("choices", 0, "message", "refusal")
        raise HttpError.new("Model isteği reddetti: #{refusal}") if refusal.present?

        total_in += body.dig("usage", "prompt_tokens").to_i
        total_out += body.dig("usage", "completion_tokens").to_i
        raw_text = extract_openai_or_custom_text(body)

        begin
          parsed = extract_json!(raw_text, schema)
          return Result.new(
            data: parsed,
            model: body["model"].presence || agent.llm_model,
            tokens_in: total_in,
            tokens_out: total_out
          )
        rescue JsonParseError => e
          raise if attempts > MAX_JSON_RETRIES

          retry_hint = "Önceki yanıtın geçersiz JSON üretti (#{e.message}). Lütfen markdown kod bloğu kullanmadan YALNIZCA geçerli tek bir JSON nesnesi döndür."
        end
      end
    end

    def gemini_headers
      headers = { "Content-Type" => "application/json", "Accept" => "application/json" }
      headers["x-goog-api-key"] = api_key if api_key.present?
      headers
    end

    def anthropic_headers
      headers = {
        "Content-Type" => "application/json",
        "Accept" => "application/json",
        "anthropic-version" => "2023-06-01"
      }
      headers["x-api-key"] = api_key if api_key.present?
      headers
    end

    def openai_headers
      headers = { "Content-Type" => "application/json", "Accept" => "application/json" }
      headers["Authorization"] = "Bearer #{api_key}" if api_key.present?
      if provider == "openrouter"
        headers["HTTP-Referer"] = ENV.fetch("APP_URL", "https://jokerai.local")
        headers["X-Title"] = "JokerAI"
      end
      headers
    end

    def perform_json_post(uri, headers, payload, open_timeout:, read_timeout:)
      response = execute_http(uri: uri, headers: headers, body: payload.to_json, open_timeout: open_timeout, read_timeout: read_timeout)
      code = response.code.to_i
      raw_body = response.body.to_s
      parsed = parse_json_safe(raw_body)

      unless success_response?(response, code)
        detail = extract_error_detail(parsed, raw_body)
        raise HttpError.new(sanitize_message("HTTP #{code}: #{detail}"), status_code: code)
      end

      raise HttpError.new("API geçerli JSON döndürmedi", status_code: code) unless parsed.is_a?(Hash)

      parsed
    rescue Net::OpenTimeout, Net::ReadTimeout, Timeout::Error
      raise HttpError.new("Bağlantı zaman aşımına uğradı (timeout)")
    rescue SocketError, Errno::ECONNREFUSED, Errno::EHOSTUNREACH, OpenSSL::SSL::SSLError => e
      raise HttpError.new(sanitize_message("Ağ/SSL bağlantı hatası: #{e.message}"))
    end

    def execute_http(uri:, headers:, body:, open_timeout:, read_timeout:)
      if @http_requester
        return @http_requester.call(
          uri: uri, headers: headers, body: body,
          open_timeout: open_timeout, read_timeout: read_timeout
        )
      end

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = (uri.scheme == "https")
      http.open_timeout = open_timeout
      http.read_timeout = read_timeout

      request = Net::HTTP::Post.new(uri)
      headers.each { |k, v| request[k] = v }
      request.body = body
      http.request(request)
    end

    def success_response?(response, code)
      return response.success? if response.respond_to?(:success?)
      return response.is_a?(Net::HTTPSuccess) if response.is_a?(Net::HTTPResponse)

      code >= 200 && code < 300
    end

    def parse_json_safe(raw)
      return nil if raw.strip.empty?

      JSON.parse(raw)
    rescue JSON::ParserError
      nil
    end

    def extract_error_detail(parsed, raw_body)
      if parsed.is_a?(Hash)
        err = parsed["error"]
        return err["message"].to_s if err.is_a?(Hash) && err["message"].present?
        return err.to_s if err.is_a?(String) && err.present?
        return parsed["message"].to_s if parsed["message"].present?
        return parsed["detail"].to_s if parsed["detail"].present?
      end
      raw_body.strip.first(220).presence || "Bilinmeyen API hatası"
    end

    def extract_gemini_text(body)
      parts = body.dig("candidates", 0, "content", "parts")
      return "" unless parts.is_a?(Array)

      parts.map { |p| p.is_a?(Hash) ? p["text"].to_s : "" }.join("\n").strip
    end

    def extract_anthropic_text(body)
      content = body["content"]
      return "" unless content.is_a?(Array)

      content.select { |b| b.is_a?(Hash) && b["type"] == "text" }.map { |b| b["text"].to_s }.join("\n").strip
    end

    def extract_openai_or_custom_text(body)
      msg = body.dig("choices", 0, "message", "content")
      return msg.to_s.strip if msg.is_a?(String) && msg.strip.present?
      if msg.is_a?(Array)
        joined = msg.map { |part| part.is_a?(Hash) ? part["text"].to_s : part.to_s }.join("\n").strip
        return joined if joined.present?
      end

      choice_text = body.dig("choices", 0, "text")
      return choice_text.to_s.strip if choice_text.present?

      if provider == "custom_api"
        %w[content response output text message result].each do |key|
          val = body[key]
          return val.is_a?(String) ? val.strip : val.to_json if val.present?
        end
        return "ok" if body["status"].to_s.downcase == "ok" || body["ok"] == true
      end

      ""
    end

    def build_schema_instruction(schema, schema_name)
      <<~TXT
        Yanıtını YALNIZCA geçerli tek bir JSON nesnesi olarak döndür (markdown kod bloğu ``` veya ekstra açıklama yazma).
        JSON string değerleri içinde satır sonlarını \\n, çift tırnakları \\" olarak doğru kaçışla.
        JSON şu şemaya uymalıdır (#{schema_name}):
        #{schema.to_json}
      TXT
    end

    def extract_json!(raw, schema)
      cleaned = strip_code_fences(raw)
      parsed = parse_json_object_tolerant(cleaned)

      raise JsonParseError.new("Model yanıtı JSON nesnesi değil") unless parsed.is_a?(Hash)

      required = Array(schema[:required] || schema["required"]).map(&:to_s)
      missing = required.reject { |key| parsed.key?(key) }
      raise JsonParseError.new("Model eksik alanlar döndürdü: #{missing.join(', ')}") if missing.any?

      parsed
    rescue JSON::ParserError => e
      raise JsonParseError.new("JSON ayrıştırma hatası: #{e.message}")
    end

    def strip_code_fences(raw)
      text = raw.to_s.strip
      if (match = text.match(/```(?:json)?\s*\r?\n(.*?)\r?\n?```/im))
        text = match[1].strip
      else
        text = text.sub(/\A```(?:json)?\s*/i, "").sub(/\s*```\z/, "").strip
      end

      unless text.start_with?("{") && text.end_with?("}")
        first_brace = text.index("{")
        last_brace = text.rindex("}")
        text = text[first_brace..last_brace] if first_brace && last_brace && last_brace > first_brace
      end
      text
    end

    def parse_json_object_tolerant(text)
      JSON.parse(text)
    rescue JSON::ParserError => first_err
      # Attempt gentle recovery for trailing commas or raw control characters inside JSON strings.
      repaired = text
        .gsub(/,\s*([}\]])/, '\1')
        .gsub(/[\x00-\x08\x0B\x0C\x0E-\x1F]/, "")
      JSON.parse(repaired)
    rescue JSON::ParserError
      raise first_err
    end

    def sanitize_message(msg)
      text = msg.to_s
      text = text.gsub(api_key, "[REDACTED]") if api_key.present? && api_key.length >= 6
      text.first(450)
    end
  end
end

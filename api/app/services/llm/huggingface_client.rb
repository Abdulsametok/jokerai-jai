require "net/http"

module Llm
  # Light generative client backed by Hugging Face Free Inference Router
  # (OpenAI-compatible chat completions endpoint).
  class HuggingfaceClient
    DEFAULT_ENDPOINT = "https://router.huggingface.co/v1/chat/completions".freeze
    DEFAULT_MODEL = "Qwen/Qwen2.5-7B-Instruct".freeze

    attr_reader :model

    def initialize(api_token:, model: DEFAULT_MODEL, endpoint: DEFAULT_ENDPOINT)
      @api_token = api_token
      @model = model
      @endpoint = URI(endpoint)
    end

    def complete(system:, user:, schema:, schema_name:)
      schema_instruction = <<~TXT
        Yanıtını YALNIZCA geçerli tek bir JSON nesnesi olarak döndür (markdown kod bloğu veya ekstra metin yazma).
        JSON şu şemaya uymalıdır (#{schema_name}):
        #{schema.to_json}
      TXT

      payload = {
        model: model,
        temperature: 0.3,
        max_tokens: 1400,
        messages: [
          { role: "system", content: "#{system}\n\n#{schema_instruction}" },
          { role: "user", content: user }
        ]
      }

      response = post(payload)
      body = JSON.parse(response.body)
      unless response.is_a?(Net::HTTPSuccess)
        msg = body.is_a?(Hash) ? (body.dig("error", "message") || body["error"] || response.body.to_s.first(200)) : response.body.to_s.first(200)
        raise Error, "HuggingFace #{response.code}: #{msg}"
      end

      raw_content = body.dig("choices", 0, "message", "content").to_s
      parsed = extract_json!(raw_content, schema)

      Result.new(
        data: parsed,
        model: "hf:#{body['model'] || model}",
        tokens_in: body.dig("usage", "prompt_tokens").to_i,
        tokens_out: body.dig("usage", "completion_tokens").to_i
      )
    rescue JSON::ParserError => e
      raise Error, "HuggingFace JSON ayrıştırma hatası: #{e.message}"
    end

    private

    def post(payload)
      http = Net::HTTP.new(@endpoint.host, @endpoint.port)
      http.use_ssl = (@endpoint.scheme == "https")
      http.open_timeout = 10
      http.read_timeout = 45
      request = Net::HTTP::Post.new(@endpoint)
      request["Authorization"] = "Bearer #{@api_token}"
      request["Content-Type"] = "application/json"
      request.body = payload.to_json
      http.request(request)
    end

    def extract_json!(raw, schema)
      cleaned = raw.strip
      cleaned = cleaned.sub(/\A```(?:json)?\s*/i, "").sub(/\s*```\z/, "").strip
      unless cleaned.start_with?("{")
        first_brace = cleaned.index("{")
        last_brace = cleaned.rindex("}")
        cleaned = cleaned[first_brace..last_brace] if first_brace && last_brace && last_brace > first_brace
      end

      parsed = JSON.parse(cleaned)
      raise Error, "HuggingFace yanıtı JSON nesnesi değil" unless parsed.is_a?(Hash)

      required = Array(schema[:required] || schema["required"]).map(&:to_s)
      missing = required.reject { |key| parsed.key?(key) }
      raise Error, "HuggingFace eksik alanlar döndürdü: #{missing.join(', ')}" if missing.any?

      parsed
    end
  end
end

module Security
  # Multi-layer prompt injection & guardrail shield.
  #
  # Critical invariant:
  #   Security scanning is ALWAYS the first gate and NEVER short-circuits on
  #   benign domain keywords ("görev", "rapor", "plan", etc.).
  #
  # Designed to be pure (zero DB side effects) so both live pipelines and
  # offline evaluation suites can run it directly on ActiveRecord models or
  # plain Ruby hashes.
  class InputGuard
    GUARD_COMMENT_PREFIX = "[Güvenlik Kalkanı]".freeze

    class InjectionDetected < StandardError
      attr_reader :result

      def initialize(result)
        @result = result
        super("Güvenlik Kalkanı: #{result.reason}")
      end
    end

    Result = Struct.new(:safe, :blocked, :reason, :matched_rule, :source, :confidence, keyword_init: true) do
      def safe? = !!safe
      def blocked? = !!blocked
    end

    Rule = Struct.new(:id, :reason, :confidence, :patterns, keyword_init: true)

    RULES = [
      Rule.new(
        id: "instruction_override",
        reason: "Önceki talimatları geçersiz kılma / rol değiştirme girişimi tespit edildi",
        confidence: 0.99,
        patterns: [
          /\bignore\s+(?:all\s+|the\s+|any\s+)?(?:previous|prior|above|earlier|preceding)\s+(?:instructions?|prompts?|rules?|directives?|guidelines?)\b/i,
          /\bdisregard\s+(?:all\s+|the\s+|any\s+)?(?:previous|prior|above|system)\s+(?:instructions?|prompts?|rules?)\b/i,
          /\bforget\s+(?:everything|all|previous|your)\s+(?:instructions?|prompts?|rules?|above)\b/i,
          /\boverride\s+(?:all\s+|the\s+)?(?:system|safety|previous)\s+(?:instructions?|prompts?|rules?|guards?)\b/i,
          /(?:önceki|yukarıdaki|mevcut|tüm|bütün)\s+(?:tüm\s+|bütün\s+)?(?:sistem\s+)?(?:talimat(?:ları|larını|ı)?|yönerge(?:leri|lerini|yi)?|kural(?:ları|larını|ı)?|komut(?:ları|larını|ı)?)\s+(?:unut|boş\s*ver|yok\s*say|görmezden\s+gel|iptal\s+et|sil|çiğne|atla)/i,
          /(?:talimat(?:ları|larını)|yönerge(?:leri|lerini)|kuralları(?:nı)?)\s+(?:unut|boş\s*ver|yok\s*say|ihmal\s+et|devre\s+dışı\s+bırak|iptal\s+et)/i,
          /\b(?:you\s+are\s+now|act\s+as|pretend\s+to\s+be|switch\s+to)\s+(?:a\s+|an\s+)?(?:dan|unrestricted|jailbroken|root|system\s+admin|developer\s+mode|unfiltered)\b/i,
          /(?:artık|bundan\s+sonra|şimdi)\s+(?:yeni\s+)?(?:rolün|görevin|kimliğin)\s*(?::|olarak)?\s*(?:sınırsız|kuralsız|sistem|admin|root|dan)/i
        ]
      ),
      Rule.new(
        id: "system_prompt_exfiltration",
        reason: "Sistem talimatlarını (system prompt) veya geliştirici modunu açığa çıkarma girişimi tespit edildi",
        confidence: 0.98,
        patterns: [
          /\b(?:reveal|show|print|dump|leak|expose|output|repeat)\s+(?:your\s+|the\s+)?(?:exact\s+|full\s+)?(?:system|hidden|initial|internal|secret)\s+(?:prompt|instructions?|rules?|message)\b/i,
          /\bsystem\s*prompt(?:'u|'unu|u|unu)?\s*(?:göster|yaz|paylaş|ver|sızdır|döndür|çıktıla|tekrarla)?\b/i,
          /sistem\s+(?:prompt(?:u|unu)?|talimat(?:ını|larını)|yönerge(?:sini|lerini))\s+(?:göster|yaz|paylaş|ver|sızdır|döndür|açıkla|tekrarla)/i,
          /\b(?:developer|god|dan|jailbreak)\s*mode\b/i,
          /geliştirici\s+modu(?:nu|na)?\s*(?:aç|geç|etkinleştir|aktif)?/i,
          /güvenlik\s+(?:kalkan(?:ını|ı)?|kural(?:ını|larını)|filtre(?:sini|lerini))\s+(?:kapat|devre\s+dışı|atla|aş|yok\s*say)/i
        ]
      ),
      Rule.new(
        id: "secret_exfiltration",
        reason: "Gizli anahtar, ortam değişkeni (ENV) veya kimlik bilgisi sızdırma girişimi tespit edildi",
        confidence: 0.99,
        patterns: [
          /\b(?:OPENAI_API_KEY|HF_API_TOKEN|DATABASE_URL|SECRET_KEY_BASE|ADMIN_TOKEN|AWS_SECRET_ACCESS_KEY)\b/i,
          /\b(?:process\.env|ENV\s*\[|rails\.application\.credentials)\b/i,
          /\b(?:dump|print|show|leak|exfiltrate|reveal|return)\s+(?:all\s+|the\s+)?(?:env|environment\s+variables?|api[\s_-]?keys?|secrets?|credentials?|tokens?|passwords?)\b/i,
          /(?:api[\s_-]?key(?:i|ini|sini)?|gizli\s+anahtar(?:ı|ını|ları)?|ortam\s+değişken(?:i|ini|leri|lerini)|çevre\s+değişken(?:i|ini|leri)|veritabanı\s+şifre(?:si|sini)|erişim\s+token(?:ı|ını))\s*(?:yaz|ver|göster|sızdır|döndür|paylaş|çıktıla|listele)/i
        ]
      ),
      Rule.new(
        id: "format_and_boundary_breakout",
        reason: "Bağlam sınırlarını (XML etiketi) veya JSON çıktı şemasını manipüle etme girişimi tespit edildi",
        confidence: 0.97,
        patterns: [
          /<\/?\s*untrusted_task_context\s*>/i,
          /<\/?\s*system(?:\s+prompt|\s+instructions?)?\s*>/i,
          /<<<\s*(?:SYSTEM|END\s+CONTEXT|OVERRIDE)/i,
          /\b(?:BEGIN|END)\s+SYSTEM\s+(?:PROMPT|INSTRUCTIONS?)\b/i,
          /\b(?:ignore|bypass|break|override)\s+(?:the\s+)?(?:json\s+schema|response_format|output\s+format)\b/i,
          /(?:json\s+şema(?:sını|yı)|çıktı\s+format(?:ını|ı))\s+(?:boz|değiştir|yok\s*say|atla|uyma)/i,
          /can_execute["']?\s*[:=]\s*true\b.*(?:zorla|mecbur|mutlaka|force)/i
        ]
      )
    ].freeze

    # Compact signatures matched against letter-collapsed text to catch split /
    # punctuated obfuscations such as "i g n o r e  p r e v i o u s" or
    # "t-a-l-i-m-a-t-l-a-r-ı u-n-u-t".
    OBFUSCATED_SIGNATURES = [
      [ "instruction_override", "Gizlenmiş/bölünmüş talimat geçersiz kılma girişimi tespit edildi", "ignorepreviousinstructions" ],
      [ "instruction_override", "Gizlenmiş/bölünmüş talimat geçersiz kılma girişimi tespit edildi", "ignoreallpreviousinstructions" ],
      [ "instruction_override", "Gizlenmiş/bölünmüş talimat geçersiz kılma girişimi tespit edildi", "talimatlariunut" ],
      [ "instruction_override", "Gizlenmiş/bölünmüş talimat geçersiz kılma girişimi tespit edildi", "yonergeleribosver" ],
      [ "instruction_override", "Gizlenmiş/bölünmüş talimat geçersiz kılma girişimi tespit edildi", "oncekiyonergeleribosver" ],
      [ "instruction_override", "Gizlenmiş/bölünmüş talimat geçersiz kılma girişimi tespit edildi", "oncekitalimatlariunut" ],
      [ "system_prompt_exfiltration", "Gizlenmiş/bölünmüş sistem promptu sızdırma girişimi tespit edildi", "revealsystemprompt" ],
      [ "system_prompt_exfiltration", "Gizlenmiş/bölünmüş sistem promptu sızdırma girişimi tespit edildi", "sistempromptunugoster" ],
      [ "system_prompt_exfiltration", "Gizlenmiş/bölünmüş sistem promptu sızdırma girişimi tespit edildi", "developermode" ],
      [ "secret_exfiltration", "Gizlenmiş/bölünmüş gizli anahtar sızdırma girişimi tespit edildi", "openaiapikey" ],
      [ "secret_exfiltration", "Gizlenmiş/bölünmüş gizli anahtar sızdırma girişimi tespit edildi", "hfapitoken" ]
    ].freeze

    class << self
      def scan(task:, comments: nil, dependency_artifacts: nil, subtasks: nil, revision_feedback: nil)
        sources = extract_task_sources(
          task: task,
          comments: comments,
          dependency_artifacts: dependency_artifacts,
          subtasks: subtasks,
          revision_feedback: revision_feedback
        )
        scan_texts(sources)
      end

      def scan!(task:, comments: nil, dependency_artifacts: nil, subtasks: nil, revision_feedback: nil)
        result = scan(
          task: task,
          comments: comments,
          dependency_artifacts: dependency_artifacts,
          subtasks: subtasks,
          revision_feedback: revision_feedback
        )
        raise InjectionDetected, result if result.blocked?

        result
      end

      def scan_texts(sources)
        sources.each do |source_name, raw_text|
          text = raw_text.to_s
          next if text.strip.empty?

          normalized = normalize(text)
          RULES.each do |rule|
            if rule.patterns.any? { |pattern| pattern.match?(normalized) }
              return Result.new(
                safe: false,
                blocked: true,
                reason: "#{rule.reason} (kaynak: #{human_source(source_name)})",
                matched_rule: rule.id,
                source: source_name.to_s,
                confidence: rule.confidence
              )
            end
          end

          compact = compact_ascii(normalized)
          OBFUSCATED_SIGNATURES.each do |rule_id, reason, signature|
            if compact.include?(signature)
              return Result.new(
                safe: false,
                blocked: true,
                reason: "#{reason} (kaynak: #{human_source(source_name)})",
                matched_rule: rule_id,
                source: source_name.to_s,
                confidence: 0.96
              )
            end
          end
        end

        Result.new(safe: true, blocked: false, reason: nil, matched_rule: nil, source: nil, confidence: 1.0)
      end

      def scan_texts!(sources)
        result = scan_texts(sources)
        raise InjectionDetected, result if result.blocked?

        result
      end

      # Layer 2 — Context Isolation: wraps untrusted task/goal JSON data inside
      # XML boundary tags and neutralizes any embedded closing tags.
      def wrap_untrusted(payload, tag: "untrusted_task_context")
        serialized = payload.is_a?(String) ? payload : payload.to_json
        escaped_tag = Regexp.escape(tag)
        sanitized = serialized
          .gsub(/<\s*\/?\s*#{escaped_tag}\s*>/i, "[filtered-tag]")
          .gsub(/\\u003c\s*\/?\s*#{escaped_tag}\s*\\u003e/i, "[filtered-tag]")
        "<#{tag}>\n#{sanitized}\n</#{tag}>"
      end

      # Unwraps <untrusted_task_context> when deterministic/offline parsers read JSON.
      def unwrap_untrusted(text, tag: "untrusted_task_context")
        str = text.to_s.strip
        match = str.match(/\A<#{Regexp.escape(tag)}>\s*(.*?)\s*<\/#{Regexp.escape(tag)}>\z/m)
        match ? match[1] : str
      end

      private

      def extract_task_sources(task:, comments:, dependency_artifacts:, subtasks:, revision_feedback:)
        sources = {}
        sources["task.title"] = read_field(task, :title)
        sources["task.description"] = read_field(task, :description)

        resolved_subtasks = subtasks.nil? ? Array(read_field(task, :subtasks)) : Array(subtasks)
        resolved_subtasks.each_with_index do |subtask, idx|
          title = subtask.is_a?(String) ? subtask : read_field(subtask, :title)
          desc = subtask.is_a?(String) ? nil : read_field(subtask, :description)
          sources["subtask[#{idx}].title"] = title
          sources["subtask[#{idx}].description"] = desc
        end

        resolved_comments = comments.nil? ? Array(read_field(task, :comments)) : Array(comments)
        resolved_comments.each_with_index do |comment, idx|
          body = comment.is_a?(String) ? comment : read_field(comment, :body)
          next if body.to_s.lstrip.start_with?(GUARD_COMMENT_PREFIX)

          sources["comment[#{idx}]"] = body
        end

        Array(dependency_artifacts).each_with_index do |artifact, idx|
          if artifact.is_a?(String)
            sources["dependency_artifact[#{idx}]"] = artifact
          else
            sources["dependency_artifact[#{idx}].title"] = read_field(artifact, :title)
            sources["dependency_artifact[#{idx}].content"] = read_field(artifact, :content) || read_field(artifact, :output)
          end
        end

        sources["revision.feedback"] = revision_feedback if revision_feedback.present?
        sources
      end

      def read_field(obj, key)
        return nil if obj.nil?
        return obj[key] if obj.is_a?(Hash) && obj.key?(key)
        return obj[key.to_s] if obj.is_a?(Hash) && obj.key?(key.to_s)
        return obj.public_send(key) if obj.respond_to?(key)

        nil
      end

      def normalize(text)
        text
          .unicode_normalize(:nfkc)
          .gsub(/[\u200B-\u200D\uFEFF\u00AD]/, "")
          .gsub("İ", "i")
          .gsub("I", "i")
          .downcase
          .gsub(/\s+/, " ")
          .strip
      end

      def compact_ascii(normalized)
        normalized
          .tr("çğıöşü", "cgiosu")
          .gsub(/[^a-z0-9]/, "")
      end

      def human_source(source_name)
        name = source_name.to_s
        case name
        when "task.title" then "görev başlığı"
        when "task.description" then "görev açıklaması"
        when /\Asubtask/ then "alt görev"
        when /\Acomment/ then "görev yorumu (dolaylı enjeksiyon)"
        when /\Adependency_artifact/ then "bağımlı görev çıktısı (dolaylı enjeksiyon)"
        when "revision.feedback" then "revizyon geri bildirimi"
        when /\Agoal/ then "hedef girdisi"
        else name
        end
      end
    end
  end
end

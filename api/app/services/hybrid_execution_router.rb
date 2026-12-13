# 3-tier hybrid decision engine: decides whether an agent task should run via:
#   1. repeatable       — Deterministic template / approved-artifact reuse (0 tokens)
#   2. light_generative — Hugging Face Free Inference for low-complexity generative tasks
#   3. deep_generative  — OpenAI Structured Outputs for multi-dependency, complex, or revised tasks
#
# Designed to be pure (no DB writes) and compatible with both ActiveRecord Task
# objects and plain Ruby hashes for offline evaluation suites.
class HybridExecutionRouter
  Decision = Struct.new(:mode, :reason, :confidence, :matched_template, keyword_init: true)

  ROUTINE_PATTERNS = [
    /\bhaftalık\s+(?:durum|operasyon|ilerleme)?\s*(?:özet|rapor)/i,
    /\bgünlük\s+(?:durum|operasyon|vardiya)\s*(?:özet|rapor|devir|teslim)/i,
    /\bstandart\s+(?:şablon|kontrol\s+listesi|prosedür|rapor|doküman)/i,
    /\bkontrol\s+listesi\b/i,
    /\bchecklist\b/i,
    /\btoplantı\s+(?:notu|tutanağı)\s+şablonu\b/i,
    /\bvardiya\s+(?:teslim|devir)\s*(?:formu|listesi|şablonu)?\b/i,
    /\bcanlıya\s+geçiş\s+kontrol\b/i
  ].freeze

  COMPLEX_PATTERNS = [
    /\b(?:mimari|architecture|strateji|strategy|yol\s+haritası|roadmap)\b/i,
    /\b(?:risk\s+analizi|kök\s+neden|root\s+cause|senaryo\s+modelleme)\b/i,
    /\b(?:kapasite\s+modeli|finansal\s+model|maliyet\s+analizi|yatırım\s+getirisi|roi)\b/i,
    /\b(?:entegrasyon\s+spesifikasyonu|api\s+tasarımı|veri\s+migrasyonu|sistem\s+tasarımı)\b/i,
    /\b(?:hukuki|yasal|sözleşme|bütçe\s+onayı|kesin\s+onay|taahhüt|işten\s+çıkar|maaş)\b/i
  ].freeze

  STOP_WORDS = %w[
    ve ile için bir bu şu da de ki mi mı mu mü en çok daha gibi olan olarak
    gorev görev task hazirla hazırla olustur oluştur yaz yap proje
  ].freeze

  TITLE_SIMILARITY_THRESHOLD = 0.6

  class << self
    def decide(task:, comments: [], dependency_artifacts: [], revision_of: nil, approved_templates: nil)
      title = read_field(task, :title).to_s
      description = read_field(task, :description).to_s
      agent_kind = read_field(task, :agent_kind).to_s
      combined_text = "#{title} #{description}".strip
      dep_count = Array(dependency_artifacts).size

      # Tier 3 (High priority): Revisions or tasks with prior user rejections always go to OpenAI.
      if revision_of.present? || has_rejected_history?(task)
        return Decision.new(
          mode: "deep_generative",
          reason: "Önceki sürüm kullanıcı tarafından reddedildiği için geri bildirimi eksiksiz uygulamak adına Yoğun Üretim (OpenAI) seçildi.",
          confidence: 0.96,
          matched_template: nil
        )
      end

      # Tier 3: Multi-dependency synthesis (>= 2 upstream approved artifacts).
      if dep_count >= 2
        return Decision.new(
          mode: "deep_generative",
          reason: "#{dep_count} bağımlı onaylı çıktı birlikte analiz edilip sentezleneceği için Yoğun Üretim (OpenAI) seçildi.",
          confidence: 0.94,
          matched_template: nil
        )
      end

      # Tier 3: Complex strategic/architectural/integration/authority-sensitive tasks.
      if agent_kind == "integration" || COMPLEX_PATTERNS.any? { |pat| pat.match?(combined_text) }
        return Decision.new(
          mode: "deep_generative",
          reason: "Görev yüksek karmaşıklıkta (mimari, entegrasyon, strateji/risk veya yetki hassasiyeti) olduğu için Yoğun Üretim (OpenAI) seçildi.",
          confidence: 0.90,
          matched_template: nil
        )
      end

      # Tier 1: Repeatable / Deterministic Engine (0 tokens) — approved template match.
      candidates = approved_templates.nil? ? fetch_project_approved_templates(task) : Array(approved_templates)
      matched = find_matching_template(title: title, agent_kind: agent_kind, candidates: candidates)
      if matched && dep_count.zero?
        matched_title = read_field(matched, :task_title) || read_field(matched, :title)
        return Decision.new(
          mode: "repeatable",
          reason: "Aynı projede daha önce onaylanmış benzer görev şablonu ('#{matched_title}') ile eşleştiği için LLM çağrılmadan Tekrarlanabilir Motor (0 token) seçildi.",
          confidence: 0.95,
          matched_template: matched
        )
      end

      # Tier 1: Repeatable / Deterministic Engine — routine/standard template pattern.
      if repeatable_routine?(agent_kind: agent_kind, text: combined_text, dep_count: dep_count)
        return Decision.new(
          mode: "repeatable",
          reason: "Görev standart şablon / rutin kontrol listesi yapısına uyduğu için LLM maliyeti oluşturmadan Tekrarlanabilir Motor (0 token) seçildi.",
          confidence: 0.92,
          matched_template: nil
        )
      end

      # Tier 2: Light Generative (Hugging Face Free Inference) for low-complexity tasks (<= 1 dependency).
      Decision.new(
        mode: "light_generative",
        reason: "Düşük/orta karmaşıklıklı üretken görev (bağımlı çıktı: #{dep_count}) olduğu için Hafif Üretim (Hugging Face ücretsiz model) seçildi.",
        confidence: 0.85,
        matched_template: nil
      )
    end

    private

    def has_rejected_history?(task)
      return !!read_field(task, :has_rejected_artifacts) if task.is_a?(Hash)
      return false unless task.respond_to?(:artifacts)

      task.artifacts.where(status: "rejected").exists?
    end

    def repeatable_routine?(agent_kind:, text:, dep_count:)
      return false if dep_count >= 2
      return false if text.strip.length < 6

      agent_kind == "checklist" || ROUTINE_PATTERNS.any? { |pat| pat.match?(text) }
    end

    def fetch_project_approved_templates(task)
      return [] if task.is_a?(Hash) || !task.respond_to?(:project) || task.project.nil?

      Artifact
        .joins(:task)
        .where(status: "approved", tasks: { project_id: task.project_id })
        .where.not(task_id: task.id)
        .includes(:task)
        .order(reviewed_at: :desc, id: :desc)
        .limit(25)
        .map do |artifact|
          {
            artifact_id: artifact.id,
            task_id: artifact.task_id,
            task_title: artifact.task.title,
            title: artifact.title,
            kind: artifact.kind,
            content: artifact.content
          }
        end
    end

    def find_matching_template(title:, agent_kind:, candidates:)
      target_tokens = tokenize(title)
      return nil if target_tokens.empty?

      best = nil
      best_score = 0.0

      candidates.each do |candidate|
        cand_kind = read_field(candidate, :kind).to_s
        next if agent_kind.present? && cand_kind.present? && cand_kind != agent_kind

        cand_title = (read_field(candidate, :task_title) || read_field(candidate, :title)).to_s
        cand_tokens = tokenize(cand_title)
        next if cand_tokens.empty?

        score = jaccard(target_tokens, cand_tokens)
        if score >= TITLE_SIMILARITY_THRESHOLD && score > best_score
          best = candidate
          best_score = score
        end
      end

      best
    end

    def tokenize(text)
      text
        .to_s
        .gsub("İ", "i")
        .gsub("I", "i")
        .downcase
        .tr("çğıöşü", "cgiosu")
        .gsub(/[^a-z0-9\s]/, " ")
        .split
        .reject { |w| w.length < 3 || STOP_WORDS.include?(w) }
        .uniq
    end

    def jaccard(a, b)
      union = (a | b).size
      return 0.0 if union.zero?

      (a & b).size.to_f / union
    end

    def read_field(obj, key)
      return nil if obj.nil?
      return obj[key] if obj.is_a?(Hash) && obj.key?(key)
      return obj[key.to_s] if obj.is_a?(Hash) && obj.key?(key.to_s)
      return obj.public_send(key) if obj.respond_to?(key)

      nil
    end
  end
end

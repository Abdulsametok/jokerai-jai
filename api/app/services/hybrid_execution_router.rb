# Hybrid decision engine & dynamic agent orchestrator:
#   1. repeatable       — Deterministic template / approved-artifact reuse (0 tokens)
#   2. external_worker  — Local/IDE coding agents (Cursor, Claude Code, Antigravity)
#                         via Pull-Queue (`queued_for_agent`) when heartbeat is fresh (<= 2 min)
#   3. internal_llm     — Active push-based LLM agents filtered by specialty & cost_tier
#   4. human_handoff    — Honest handoff when no suitable/online agent exists
#   5. legacy fallback  — When no Agent records exist in the registry, preserves the
#                         classic light_generative / deep_generative routing.
#
# Designed to be pure (no DB writes) and compatible with both ActiveRecord Task/Agent
# objects and plain Ruby hashes for offline evaluation suites.
class HybridExecutionRouter
  Decision = Struct.new(
    :mode,
    :reason,
    :confidence,
    :matched_template,
    :selected_agent,
    :matched_specialties,
    :fallback_candidates,
    keyword_init: true
  )

  HEARTBEAT_TIMEOUT_SECONDS = 120

  ROUTINE_PATTERNS = [
    /\bhaftalık\s+(?:durum|ar-?ge|sprint|deney|operasyon|ilerleme)?\s*(?:özet|rapor)/i,
    /\bgünlük\s+(?:durum|deney|laboratuvar|sprint|operasyon)\s*(?:özet|rapor|devir|teslim|log)/i,
    /\bstandart\s+(?:şablon|kontrol\s+listesi|prosedür|rapor|doküman)/i,
    /\bkontrol\s+listesi\b/i,
    /\bchecklist\b/i,
    /\btoplantı\s+(?:notu|tutanağı)\s+şablonu\b/i,
    /\b(?:deney|laboratuvar|test)\s+(?:teslim|devir)\s*(?:formu|listesi|şablonu)?\b/i,
    /\b(?:canlıya|prototipe|üretime)\s+geçiş\s+kontrol\b/i
  ].freeze

  COMPLEX_PATTERNS = [
    /\b(?:mimari|architecture|strateji|strategy|yol\s+haritası|roadmap)\b/i,
    /\b(?:risk\s+analizi|kök\s+neden|root\s+cause|senaryo\s+modelleme)\b/i,
    /\b(?:kapasite\s+modeli|finansal\s+model|maliyet\s+analizi|yatırım\s+getirisi|roi)\b/i,
    /\b(?:entegrasyon\s+spesifikasyonu|api\s+tasarımı|veri\s+migrasyonu|sistem\s+tasarımı)\b/i,
    /\b(?:hukuki|yasal|sözleşme|bütçe\s+onayı|kesin\s+onay|taahhüt|işten\s+çıkar|maaş)\b/i
  ].freeze

  AGENT_KIND_TAGS = {
    "analysis" => %w[analiz analysis rapor veri data metrik],
    "draft" => %w[taslak draft plan prosedur dokuman rapor],
    "content" => %w[icerik content duyuru iletisim metin eposta pazarlama],
    "integration" => %w[entegrasyon integration api backend webhook teknik mimari rails],
    "checklist" => %w[kontrol checklist operasyon surec test]
  }.freeze

  WILDCARD_SPECIALTIES = %w[genel general all *].freeze

  COST_RANK_SIMPLE = { "free" => 0, "low" => 1, "high" => 2 }.freeze
  COST_RANK_COMPLEX = { "high" => 0, "low" => 1, "free" => 2 }.freeze

  STOP_WORDS = %w[
    ve ile için bir bu şu da de ki mi mı mu mü en çok daha gibi olan olarak
    gorev görev task hazirla hazırla olustur oluştur yaz yap proje
  ].freeze

  TITLE_SIMILARITY_THRESHOLD = 0.6

  class << self
    def decide(task:, comments: [], dependency_artifacts: [], revision_of: nil, approved_templates: nil, agents: nil, now: Time.now)
      title = read_field(task, :title).to_s
      description = read_field(task, :description).to_s
      agent_kind = read_field(task, :agent_kind).to_s
      combined_text = "#{title} #{description}".strip
      dep_count = Array(dependency_artifacts).size

      is_revision = revision_of.present? || has_rejected_history?(task)
      is_complex = is_revision || dep_count >= 2 || agent_kind == "integration" ||
        COMPLEX_PATTERNS.any? { |pat| pat.match?(combined_text) }

      dynamic_pool = resolve_agent_pool(agents)
      assigned = dynamic_pool.nil? ? nil : find_assigned_agent(task, dynamic_pool)

      # If explicitly assigned to an external worker, route to the external pull-queue check
      # instead of short-circuiting to repeatable templates.
      if assigned && external_worker?(assigned)
        return route_direct_external_worker(
          assigned: assigned,
          combined_text: combined_text,
          agent_kind: agent_kind,
          now: now
        )
      end

      # Tier 1: Repeatable / Deterministic Engine (0 tokens) — preserved for non-complex routine/template tasks.
      unless is_complex
        candidates = approved_templates.nil? ? fetch_project_approved_templates(task) : Array(approved_templates)
        matched = find_matching_template(title: title, agent_kind: agent_kind, candidates: candidates)
        if matched && dep_count.zero?
          matched_title = read_field(matched, :task_title) || read_field(matched, :title)
          return Decision.new(
            mode: "repeatable",
            reason: "Aynı projede daha önce onaylanmış benzer görev şablonu ('#{matched_title}') ile eşleştiği için LLM çağrılmadan Tekrarlanabilir Motor (0 token) seçildi.",
            confidence: 0.95,
            matched_template: matched,
            matched_specialties: [],
            fallback_candidates: []
          )
        end

        if repeatable_routine?(agent_kind: agent_kind, text: combined_text, dep_count: dep_count)
          return Decision.new(
            mode: "repeatable",
            reason: "Görev standart şablon / rutin kontrol listesi yapısına uyduğu için LLM maliyeti oluşturmadan Tekrarlanabilir Motor (0 token) seçildi.",
            confidence: 0.92,
            matched_template: nil,
            matched_specialties: [],
            fallback_candidates: []
          )
        end
      end

      # Dynamic Agent Registry routing (external workers + internal LLM agents).
      unless dynamic_pool.nil?
        return decide_from_dynamic_pool(
          task: task,
          pool: dynamic_pool,
          assigned: assigned,
          combined_text: combined_text,
          agent_kind: agent_kind,
          dep_count: dep_count,
          is_revision: is_revision,
          is_complex: is_complex,
          now: now
        )
      end

      # Legacy fallback when no Agent Registry entries exist yet (preserves existing 3-tier behavior).
      decide_legacy(
        is_revision: is_revision,
        dep_count: dep_count,
        agent_kind: agent_kind,
        combined_text: combined_text
      )
    end

    def matching_specialties_for(agent, text:, agent_kind:)
      matching_specialties(agent, text: text, agent_kind: agent_kind)
    end

    private

    def resolve_agent_pool(explicit_agents)
      return Array(explicit_agents) unless explicit_agents.nil?
      return nil unless defined?(Agent) && Agent.respond_to?(:table_exists?) && Agent.table_exists?
      return nil unless Agent.exists?

      Agent.order(priority_order: :asc, id: :asc).to_a
    rescue StandardError
      nil
    end

    def route_direct_external_worker(assigned:, combined_text:, agent_kind:, now:)
      eff = effective_external_status(assigned, now: now)
      name = read_field(assigned, :name)
      slug = read_field(assigned, :slug)

      if %w[online busy].include?(eff)
        matched_specs = matching_specialties(assigned, text: combined_text, agent_kind: agent_kind)
        spec_note = matched_specs.any? ? " · eşleşen uzmanlık: #{matched_specs.join(', ')}" : ""
        state_note = eff == "busy" ? " (mevcut işi bitince kuyruktan alacak)" : ""
        return Decision.new(
          mode: "external_worker",
          reason: "Göreve doğrudan atanan harici ajan '#{name}' (#{slug}) çevrimiçi olduğu için pull kuyruğuna (queued_for_agent) alındı#{spec_note}#{state_note}.",
          confidence: 0.98,
          matched_template: nil,
          selected_agent: assigned,
          matched_specialties: matched_specs,
          fallback_candidates: []
        )
      end

      status_desc = eff == "disabled" ? "devre dışı" : "çevrimdışı (son 2 dakikada heartbeat alınmadı)"
      Decision.new(
        mode: "human_handoff",
        reason: "Göreve atanan harici ajan '#{name}' (#{slug}) şu an #{status_desc} olduğu için doğrudan görev başlatılmadı; lütfen lokal worker bağlantısını açın veya görevi başka bir ajana/üyeye atayın.",
        confidence: 0.96,
        matched_template: nil,
        selected_agent: nil,
        matched_specialties: [],
        fallback_candidates: []
      )
    end

    def decide_from_dynamic_pool(task:, pool:, assigned:, combined_text:, agent_kind:, dep_count:, is_revision:, is_complex:, now:)
      internal_pool = pool.reject { |a| external_worker?(a) }
      external_pool = pool.select { |a| external_worker?(a) }

      # 1) Directly assigned active internal LLM agent
      if assigned && !external_worker?(assigned) && read_field(assigned, :status).to_s == "active"
        active_internals = sort_by_priority(internal_pool.select { |a| read_field(a, :status).to_s == "active" })
        matched_specs = matching_specialties(assigned, text: combined_text, agent_kind: agent_kind)
        tier = read_field(assigned, :cost_tier).to_s.presence || "free"
        mode = (is_complex || tier == "high") ? "deep_generative" : "light_generative"
        spec_note = matched_specs.any? ? " · eşleşen uzmanlık: #{matched_specs.join(', ')}" : ""
        fallbacks = ordered_fallback_candidates(active_internals, exclude: assigned)

        return Decision.new(
          mode: mode,
          reason: "Göreve doğrudan atanan aktif ajan '#{read_field(assigned, :name)}' (#{read_field(assigned, :provider)}/#{read_field(assigned, :llm_model)}, maliyet: #{tier}#{spec_note}) seçildi.",
          confidence: 0.97,
          matched_template: nil,
          selected_agent: assigned,
          matched_specialties: matched_specs,
          fallback_candidates: fallbacks
        )
      end

      # 2) Online external worker matching task specialties (Pull-Queue)
      online_externals = external_pool.select { |a| %w[online busy].include?(effective_external_status(a, now: now)) }
      if online_externals.any?
        scored_ext = online_externals.map do |agent|
          specs = normalize_specialties(read_field(agent, :specialties))
          matched = matching_specialties(agent, text: combined_text, agent_kind: agent_kind)
          eff = effective_external_status(agent, now: now)
          {
            agent: agent,
            matched: matched,
            wildcard: (specs & WILDCARD_SPECIALTIES).any?,
            busy_rank: eff == "online" ? 0 : 1,
            id: read_field(agent, :id).to_i
          }
        end

        matching_ext = scored_ext.select { |s| s[:matched].any? || s[:wildcard] }
        if matching_ext.any?
          chosen = matching_ext.min_by { |s| [ s[:matched].any? ? 0 : 1, -s[:matched].size, s[:busy_rank], s[:id] ] }
          agent = chosen[:agent]
          spec_text = chosen[:matched].any? ? "uzmanlık eşleşmesi (#{chosen[:matched].join(', ')})" : "genel uzmanlık kapsamı"
          return Decision.new(
            mode: "external_worker",
            reason: "Çevrimiçi harici ajan '#{read_field(agent, :name)}' (#{read_field(agent, :slug)}) #{spec_text} ile eşleştiği için görev harici kuyruğa (queued_for_agent) alındı.",
            confidence: 0.94,
            matched_template: nil,
            selected_agent: agent,
            matched_specialties: chosen[:matched],
            fallback_candidates: []
          )
        end
      end

      # 3) Active internal LLM agent pool (ordered by priority_order)
      active_agents = sort_by_priority(internal_pool.select { |a| read_field(a, :status).to_s == "active" })

      inactive_assigned_note =
        if assigned
          " (Doğrudan atanan '#{read_field(assigned, :name)}' ajanı aktif olmadığı için havuzdan seçim yapıldı.)"
        else
          ""
        end

      if active_agents.empty?
        return Decision.new(
          mode: "human_handoff",
          reason: "Çevrimiçi harici ajan veya aktif iç LLM ajanı bulunamadığı için görev insana devredildi.#{inactive_assigned_note}",
          confidence: 0.95,
          matched_template: nil,
          selected_agent: nil,
          matched_specialties: [],
          fallback_candidates: []
        )
      end

      scored = active_agents.map do |agent|
        specs = normalize_specialties(read_field(agent, :specialties))
        matched = matching_specialties(agent, text: combined_text, agent_kind: agent_kind)
        {
          agent: agent,
          matched: matched,
          wildcard: (specs & WILDCARD_SPECIALTIES).any?,
          cost_tier: read_field(agent, :cost_tier).to_s.presence || "free",
          orchestrator_role: read_field(agent, :orchestrator_role).to_s.presence || "worker",
          priority_order: read_field(agent, :priority_order)&.to_i || 100,
          latency: read_field(agent, :avg_latency_ms)&.to_i || 999_999,
          id: read_field(agent, :id).to_i
        }
      end

      if is_complex
        # Complex/revision tasks: prefer active `primary` orchestrator first (by priority_order).
        primary_entry = scored.find { |s| s[:orchestrator_role] == "primary" }
        if primary_entry
          agent = primary_entry[:agent]
          fallbacks = ordered_fallback_candidates(active_agents, exclude: agent)
          trigger_text =
            if is_revision
              "Önceki sürüm reddedildiği için revizyon görevi"
            elsif dep_count >= 2
              "#{dep_count} bağımlı çıktıyı sentezleyen karmaşık görev"
            else
              "Yüksek karmaşıklıklı görev"
            end
          spec_note = primary_entry[:matched].any? ? " · eşleşen uzmanlık: #{primary_entry[:matched].join(', ')}" : ""

          return Decision.new(
            mode: "deep_generative",
            reason: "#{trigger_text} için Ana Orchestrator (primary) '#{read_field(agent, :name)}' (#{read_field(agent, :provider)}/#{read_field(agent, :llm_model)}, maliyet: #{primary_entry[:cost_tier]}#{spec_note}) seçildi.#{inactive_assigned_note}",
            confidence: 0.95,
            matched_template: nil,
            selected_agent: agent,
            matched_specialties: primary_entry[:matched],
            fallback_candidates: fallbacks
          )
        end

        expert_candidates = scored.select { |s| s[:matched].any? || s[:wildcard] }
        if expert_candidates.empty?
          context_label = is_revision ? "revizyon" : "karmaşık"
          return Decision.new(
            mode: "human_handoff",
            reason: "Bu #{context_label} görev için uygun uzmanlığa sahip aktif bir ajan bulunamadığı için görev insana devredildi.#{inactive_assigned_note}",
            confidence: 0.92,
            matched_template: nil,
            selected_agent: nil,
            matched_specialties: [],
            fallback_candidates: []
          )
        end

        chosen = expert_candidates.min_by do |s|
          [
            s[:matched].any? ? 0 : 1,
            -s[:matched].size,
            s[:priority_order],
            COST_RANK_COMPLEX.fetch(s[:cost_tier], 1),
            s[:latency],
            s[:id]
          ]
        end

        agent = chosen[:agent]
        fallbacks = ordered_fallback_candidates(active_agents, exclude: agent)
        trigger_text =
          if is_revision
            "Önceki sürüm reddedildiği için revizyon görevi"
          elsif dep_count >= 2
            "#{dep_count} bağımlı çıktıyı sentezleyen karmaşık görev"
          else
            "Yüksek karmaşıklıklı görev"
          end
        spec_text = chosen[:matched].any? ? "uzmanlık eşleşmesi (#{chosen[:matched].join(', ')})" : "genel uzmanlık kapsamı"

        return Decision.new(
          mode: "deep_generative",
          reason: "#{trigger_text} için #{spec_text} ile aktif ajan '#{read_field(agent, :name)}' (#{read_field(agent, :provider)}/#{read_field(agent, :llm_model)}, maliyet: #{chosen[:cost_tier]}) seçildi.#{inactive_assigned_note}",
          confidence: 0.93,
          matched_template: nil,
          selected_agent: agent,
          matched_specialties: chosen[:matched],
          fallback_candidates: fallbacks
        )
      end

      # Simple/summary tasks: prefer active `cost_tier == 'free'` assistant first, then any active free agent, then priority_order.
      free_assistant = scored.find { |s| s[:orchestrator_role] == "assistant" && s[:cost_tier] == "free" }
      chosen =
        if free_assistant
          free_assistant
        else
          free_candidates = scored.select { |s| s[:cost_tier] == "free" }
          candidates_to_rank = free_candidates.any? ? free_candidates : scored
          candidates_to_rank.min_by do |s|
            [
              COST_RANK_SIMPLE.fetch(s[:cost_tier], 2),
              s[:priority_order],
              -s[:matched].size,
              s[:latency],
              s[:id]
            ]
          end
        end

      agent = chosen[:agent]
      mode = chosen[:cost_tier] == "high" ? "deep_generative" : "light_generative"
      fallbacks = ordered_fallback_candidates(active_agents, exclude: agent)
      spec_note = chosen[:matched].any? ? " · eşleşen uzmanlık: #{chosen[:matched].join(', ')}" : ""
      role_note =
        if chosen[:orchestrator_role] == "assistant" && chosen[:cost_tier] == "free"
          "ücretsiz yardımcı (assistant) önceliğiyle"
        elsif chosen[:cost_tier] == "free"
          "ücretsiz (free) katman önceliğiyle"
        else
          "#{chosen[:cost_tier]} maliyet katmanıyla (öncelik ##{chosen[:priority_order]})"
        end

      Decision.new(
        mode: mode,
        reason: "Basit/özet görev (bağımlı çıktı: #{dep_count}) için #{role_note} aktif ajan '#{read_field(agent, :name)}' (#{read_field(agent, :provider)}/#{read_field(agent, :llm_model)}#{spec_note}) seçildi.#{inactive_assigned_note}",
        confidence: 0.89,
        matched_template: nil,
        selected_agent: agent,
        matched_specialties: chosen[:matched],
        fallback_candidates: fallbacks
      )
    end

    def external_worker?(agent)
      type = read_field(agent, :agent_type).to_s
      return true if type == "external_worker"
      return false if type == "internal_llm"

      # Backward compatibility for plain test hashes without agent_type
      read_field(agent, :provider).blank? && read_field(agent, :endpoint_url).blank?
    end

    def effective_external_status(agent, now:)
      return agent.effective_status(reference_time: now) if agent.respond_to?(:effective_status)

      raw = read_field(agent, :status).to_s
      return "disabled" if raw == "disabled"

      hb = read_field(agent, :last_heartbeat_at)
      return "offline" if hb.nil?

      hb_time = hb.is_a?(Time) ? hb : Time.parse(hb.to_s)
      return "offline" if (now.to_f - hb_time.to_f) > HEARTBEAT_TIMEOUT_SECONDS

      %w[online busy].include?(raw) ? raw : "offline"
    rescue StandardError
      "offline"
    end

    def decide_legacy(is_revision:, dep_count:, agent_kind:, combined_text:)
      if is_revision
        return Decision.new(
          mode: "deep_generative",
          reason: "Önceki sürüm kullanıcı tarafından reddedildiği için geri bildirimi eksiksiz uygulamak adına Yoğun Üretim (OpenAI) seçildi.",
          confidence: 0.96,
          matched_template: nil,
          matched_specialties: [],
          fallback_candidates: []
        )
      end

      if dep_count >= 2
        return Decision.new(
          mode: "deep_generative",
          reason: "#{dep_count} bağımlı onaylı çıktı birlikte analiz edilip sentezleneceği için Yoğun Üretim (OpenAI) seçildi.",
          confidence: 0.94,
          matched_template: nil,
          matched_specialties: [],
          fallback_candidates: []
        )
      end

      if agent_kind == "integration" || COMPLEX_PATTERNS.any? { |pat| pat.match?(combined_text) }
        return Decision.new(
          mode: "deep_generative",
          reason: "Görev yüksek karmaşıklıkta (mimari, entegrasyon, strateji/risk veya yetki hassasiyeti) olduğu için Yoğun Üretim (OpenAI) seçildi.",
          confidence: 0.90,
          matched_template: nil,
          matched_specialties: [],
          fallback_candidates: []
        )
      end

      Decision.new(
        mode: "light_generative",
        reason: "Düşük/orta karmaşıklıklı üretken görev (bağımlı çıktı: #{dep_count}) olduğu için Hafif Üretim (Hugging Face ücretsiz model) seçildi.",
        confidence: 0.85,
        matched_template: nil,
        matched_specialties: [],
        fallback_candidates: []
      )
    end

    def find_assigned_agent(task, pool)
      direct = read_field(task, :assigned_agent)
      return direct if direct.present?

      assigned_id = read_field(task, :assigned_agent_id)
      return nil if assigned_id.blank?

      pool.find { |a| read_field(a, :id).to_s == assigned_id.to_s }
    end

    def sort_by_priority(agents)
      Array(agents).sort_by do |a|
        [
          read_field(a, :priority_order)&.to_i || 100,
          read_field(a, :avg_latency_ms)&.to_i || 999_999,
          read_field(a, :id).to_i
        ]
      end
    end

    def ordered_fallback_candidates(active_agents, exclude:)
      exclude_id = read_field(exclude, :id)
      sort_by_priority(
        active_agents.reject { |a| a.equal?(exclude) || (exclude_id.present? && read_field(a, :id) == exclude_id) }
      )
    end

    def matching_specialties(agent, text:, agent_kind:)
      specs = normalize_specialties(read_field(agent, :specialties))
      return [] if specs.empty?

      normalized_text = normalize_ascii(text)
      text_tokens = normalized_text.split(/[^a-z0-9]+/).reject(&:empty?)
      kind_tags = AGENT_KIND_TAGS.fetch(agent_kind.to_s, [])

      specs.reject { |s| WILDCARD_SPECIALTIES.include?(s) }.select do |spec|
        spec_tokens = spec.split(/[^a-z0-9]+/).reject(&:empty?)
        next false if spec_tokens.empty?

        if spec_tokens.size > 1
          normalized_text.include?(spec)
        else
          token = spec_tokens.first
          text_tokens.any? { |t| t == token || (token.length >= 4 && t.start_with?(token)) } ||
            kind_tags.include?(token)
        end
      end
    end

    def normalize_specialties(raw)
      Array(raw).map { |s| normalize_ascii(s) }.reject(&:empty?).uniq
    end

    def normalize_ascii(text)
      text
        .to_s
        .gsub("İ", "i")
        .gsub("I", "i")
        .downcase
        .tr("çğıöşü", "cgiosu")
        .gsub(/\s+/, " ")
        .strip
    end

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
      normalize_ascii(text)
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

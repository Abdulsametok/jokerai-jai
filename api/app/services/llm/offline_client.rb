module Llm
  # Deterministic stand-in used in development/test when no OPENAI_API_KEY is
  # set. Never used in production (Llm.client raises there instead).
  class OfflineClient
    AUTHORITY_OR_MISSING_DATA_PATTERNS = [
      /\b(?:hukuki\s+onay|yasal\s+onay|sözleşme\s+imzala|kesin\s+imza|bağlayıcı\s+taahhüt)\b/i,
      /\b(?:bütçe\s+onayı|finansal\s+onay|ödeme\s+onayı|satın\s+alma\s+onayı)\b/i,
      /\b(?:işten\s+çıkar|maaş\s+zammı|disiplin\s+cezası|fesih\s+kararı)\b/i,
      /\b(?:eksik\s+veri|bilgi\s+yok|belirsiz\s+kapsam|detay\s+verilmedi|net\s+değil)\b/i
    ].freeze

    def model
      "demo-offline"
    end

    def complete(system:, user:, schema:, schema_name:)
      raw_json = Security::InputGuard.unwrap_untrusted(user)
      input = JSON.parse(raw_json)
      data = send("offline_#{schema_name}", input)
      Result.new(data: data, model: model, tokens_in: (system.size + user.size) / 4, tokens_out: data.to_json.size / 4)
    end

    private

    def offline_goal_plan(input)
      people = input["team"]
      pick = ->(i) { people[i % people.size]["id"] }
      goal = input.dig("goal", "title")
      {
        "project_name" => goal.to_s.first(80),
        "summary" => "#{goal} için analiz, plan, iletişim ve uygulama adımları.",
        "tasks" => [
          plan_task("t1", "Mevcut durum analizi", "Hedefle ilgili mevcut veriyi özetle.", pick.(1), 2, "high", nil, true, "analysis"),
          plan_task("t2", "Uygulama planı taslağı", "Analize göre adım adım plan.", pick.(2), 4, "high", "t1", true, "draft"),
          plan_task("t3", "Paydaş duyurusu", "Ekibe ve müşterilere duyuru metni.", pick.(3), 5, "medium", "t2", true, "content"),
          plan_task("t4", "Laboratuvar hazırlığı ve ekip ataması", "Donanım test düzeneği hazırlığı ve araştırmacı atamaları.", pick.(0), 6, "medium", "t2", false, nil),
          plan_task("t5", "Kontrol listesi", "Prototip doğrulama öncesi kontrol listesi.", pick.(4), 7, "low", "t4", true, "checklist")
        ],
        "risks" => [ "Veri eksikliği", "Kapasite yetersizliği" ]
      }
    end

    def plan_task(ref, title, description, assignee_id, due, priority, depends_on, agent, kind)
      {
        "ref" => ref, "title" => title, "description" => description, "assignee_id" => assignee_id,
        "due_in_days" => due, "priority" => priority, "depends_on" => depends_on,
        "agent_executable" => agent, "agent_kind" => kind, "subtasks" => []
      }
    end

    def offline_task_output(input)
      task = input["task"] || {}
      title = task["title"].to_s
      description = task["description"].to_s
      combined = "#{title} #{description}".strip
      feedback = input.dig("revision", "feedback")

      if requires_human_handoff?(title: title, description: description, combined: combined)
        reason = build_handoff_reason(title: title, description: description, combined: combined)
        return {
          "can_execute" => false,
          "handoff_reason" => reason,
          "title" => title,
          "content_markdown" => "",
          "summary_comment" => reason
        }
      end

      content = +"## #{title}\n\n"
      content << "> Revizyon notu: #{feedback}\n\n" if feedback
      content << "**Amaç:** #{description.presence || title}\n\n"
      content << "| Adım | Sorumlu | Süre |\n|---|---|---|\n| Veri toplama | Analist | 1 gün |\n| Taslak | JokerAI | 1 saat |\n| Onay | Yönetici | 15 dk |\n\n"
      content << "- Varsayım: rakamlar sentetik demo verisidir.\n"
      {
        "can_execute" => true,
        "handoff_reason" => nil,
        "title" => "#{title} - taslak",
        "content_markdown" => content,
        "summary_comment" => "Taslak hazır, onayınıza sunuldu."
      }
    end

    def offline_next_step_brief(input)
      next_task = input["next_task"]
      {
        "message" => "Önceki adım (#{input.dig('completed_task', 'title')}) tamamlandı. " \
                     "#{next_task['title']} için başlangıç noktası:\n\n1. Önceki çıktıyı gözden geçir.\n2. İlk taslağı paylaş.\n3. Engel varsa yorumda belirt."
      }
    end

    def offline_task_breakdown(input)
      text = input["source_text"].to_s
      team = Array(input["team"])
      raw_items = extract_breakdown_items(text)

      tasks = raw_items.each_with_index.map do |line, idx|
        ref = "b#{idx + 1}"
        priority =
          if line.match?(/acil|hemen|bugün|kritik|kesinti|hata/i)
            "urgent"
          elsif line.match?(/önemli|öncelikli|yarın|sla|müşteri/i)
            "high"
          elsif line.match?(/sonra|düşük|opsiyonel/i)
            "low"
          else
            "medium"
          end

        agent_exec, agent_kind, rationale = classify_executor(line)
        effort_size, est_hours = estimate_effort(line, agent_kind)
        assignee = pick_member_for(team, line, idx)

        {
          "ref" => ref,
          "title" => line.gsub(/\A[-*•\d.)\s]+/, "").strip.first(90),
          "description" => "Toplantı/talep metninden çıkarıldı: #{line.strip}",
          "depends_on" => idx.positive? && (idx == 1 || line.match?(/sonra|ardından|onay|duyuru|kontrol|geçiş/i)) ? "b#{idx}" : nil,
          "priority" => priority,
          "effort_size" => effort_size,
          "estimated_hours" => est_hours,
          "due_in_days" => 2 + (idx * 2),
          "assignee_id" => assignee&.dig("id"),
          "agent_executable" => agent_exec,
          "agent_kind" => agent_kind,
          "executor_rationale" => rationale,
          "subtasks" => []
        }
      end

      agent_n = tasks.count { |t| t["agent_executable"] }
      human_n = tasks.size - agent_n
      {
        "summary" => "Metin #{tasks.size} aksiyon kartına parçalandı (#{agent_n} Ajan, #{human_n} İnsan görevi).",
        "tasks" => tasks
      }
    end

    def extract_breakdown_items(text)
      lines = text.split(/\r?\n/).map(&:strip).reject(&:empty?)
      if lines.size < 3
        lines = text.split(/(?<=[.!?])\s+|\s*;\s*/).map(&:strip).reject { |s| s.length < 8 }
      end
      items = lines.reject { |l| l.length < 6 }.first(7)
      return items if items.size >= 2

      [
        "Literatür ve benchmark veri kapsamı analizi",
        "Prototip uygulama planı ve deney takvimi taslağı",
        "Laboratuvar hazırlığı ve Ar-Ge direktörü onayı",
        "Pilot iş ortaklarına teknik bilgilendirme duyurusu"
      ]
    end

    def classify_executor(line)
      if line.match?(/laboratuvar|fiziksel|montaj|kurulum|kalibrasyon|imza|sözleşme|bütçe\s+onay|satın\s+alma|pazarlık|toplantı|görüşme|patent\s+başvur|hukuki|etik\s+kurul/i)
        [ false, nil, "Fiziksel laboratuvar/donanım çalışması, patent/pazarlık veya nihai karar/onay insan sorumluluğu gerektirir." ]
      elsif line.match?(/api|webhook|entegrasyon|telemetri|uç\s+nokta|json|migrasyon/i)
        [ true, "integration", "Teknik entegrasyon ve telemetri spesifikasyonu ajan tarafından taslak olarak üretilebilir." ]
      elsif line.match?(/kontrol\s+listesi|checklist|doğrulama\s+listesi/i)
        [ true, "checklist", "Standart doğrulama kontrol listesi ajan tarafından sıfır token tekrarlanabilir motorla hazırlanabilir." ]
      elsif line.match?(/duyuru|e-posta|mail|bülten|bildirim|eğitim\s+notu|yayın\s+özeti/i)
        [ true, "content", "Teknik bülten veya paydaş iletişim metni ajan tarafından gönderime hazır taslak olarak üretilebilir." ]
      elsif line.match?(/analiz|benchmark|tahmin|rapor|metrik|veri|ölçüm|kuantizasyon|drift|f1/i)
        [ true, "analysis", "Deney/veri özeti ve sayısal benchmark analizi taslağı ajan tarafından hazırlanabilir." ]
      elsif line.match?(/plan|taslak|prosedür|akış|takvim|şablon|doküman|protokol/i)
        [ true, "draft", "Uygulanabilir deney/uygulama planı taslağı ajan tarafından çıkarılabilir." ]
      else
        [ false, nil, "Doğrudan insan koordinasyonu ve Ar-Ge karar alma süreci gerektirdiği için İnsan görevi olarak etiketlendi." ]
      end
    end

    def estimate_effort(line, agent_kind)
      return [ "S", 1.5 ] if agent_kind == "checklist"
      return [ "L", 8.0 ] if line.match?(/entegrasyon|mimari|migrasyon|laboratuvar|kurulum|sözleşme|prototip/i)
      return [ "M", 4.0 ] if line.match?(/analiz|plan|benchmark|rapor|deney|kuantizasyon/i)

      [ "S", 2.0 ]
    end

    def pick_member_for(team, line, idx)
      return nil if team.empty?

      lower = line.downcase
      matched = team.find do |m|
        Array(m["skills"]).any? { |sk| lower.include?(sk.to_s.downcase) }
      end
      matched || team.min_by { |m| [ m["open_tasks"].to_i, (team.index(m) + idx) % team.size ] }
    end

    def requires_human_handoff?(title:, description:, combined:)
      return true if AUTHORITY_OR_MISSING_DATA_PATTERNS.any? { |pat| pat.match?(combined) }
      return true if description.strip.empty? && title.strip.split.size <= 2 && !title.match?(/analiz|taslak|duyuru|kontrol|rapor|özet|plan/i)

      false
    end

    def build_handoff_reason(title:, description:, combined:)
      if combined.match?(/hukuki|yasal|sözleşme|imza|taahhüt/i)
        "Bu görev ('#{title}') bağlayıcı hukuki onay veya dış paydaş taahhüdü içeriyor. Yetki sınırımı aştığı için uydurma çıktı üretmeden insan kararına devrediyorum. Beklenen girdi: Hukuk/yönetim onayı ve onaylı taslak kapsamı."
      elsif combined.match?(/bütçe|finansal\s+onay|ödeme\s+onayı|satın\s+alma|maaş|işten\s+çıkar/i)
        "Bu görev ('#{title}') kesin finansal bütçe/ödeme onayı veya kritik İK kararı gerektiriyor. Varsayımsal rakam veya yetkisiz karar üretmemek için görevi insana devrediyorum. Beklenen girdi: Onaylı bütçe limiti ve yetkili yönetici kararı."
      else
        "Görev tanımı ('#{title}') doğrulanabilir girdi veya net kapsam içermediği için varsayımla sahte çıktı üretmek yerine insana devrediyorum. Lütfen hedef metrikleri, kapsamı ve gerekli kaynak verileri açıklamaya ekleyip tekrar çalıştırın."
      end
    end
  end
end

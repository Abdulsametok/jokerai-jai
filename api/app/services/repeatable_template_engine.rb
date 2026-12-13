# Deterministic, zero-token artifact generator for repeatable tasks.
# Reuses previously approved project templates when available or renders
# structured operational checklists and routine status summaries without
# invoking any external LLM API.
class RepeatableTemplateEngine
  MODEL_NAME = "repeatable-engine".freeze

  def initialize(task, decision:)
    @task = task
    @decision = decision
  end

  def call
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    data = build_output
    duration_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round

    run = AgentRun.create!(
      kind: "execute",
      model: MODEL_NAME,
      tokens_in: 0,
      tokens_out: 0,
      cost_usd: 0.0,
      duration_ms: duration_ms,
      status: "ok",
      execution_mode: "repeatable",
      decision_reason: @decision.reason,
      confidence_score: @decision.confidence,
      user: @task.assignee,
      goal: @task.project.goal,
      task: @task
    )

    [ data, run ]
  end

  private

  def build_output
    if @decision.matched_template.present?
      render_from_approved_template(@decision.matched_template)
    elsif @task.agent_kind == "checklist" || @task.title.to_s.match?(/kontrol\s+listesi|checklist/i)
      render_checklist_template
    else
      render_routine_summary_template
    end
  end

  def render_from_approved_template(template)
    source_title = template[:task_title] || template[:title] || "Onaylı Şablon"
    source_content = template[:content].to_s.strip
    owner = @task.assignee&.name || "Proje Ekibi"
    due = @task.due_on&.strftime("%d.%m.%Y") || "Belirtilmedi"

    markdown = +<<~MD
      ## #{@task.title}

      > **Tekrarlanabilir Şablon:** Bu çıktı, aynı projede daha önce onaylanan *"#{source_title}"* çıktısı temel alınarak sıfır LLM maliyetiyle uyarlandı.

      | Alan | Değer |
      |---|---|
      | Proje | #{@task.project.name} |
      | Sorumlu | #{owner} |
      | Hedef Tarih | #{due} |
      | Tarih | #{Date.current.strftime("%d.%m.%Y")} |

      #{@task.description.present? ? "### Görev Kapsamı\n\n#{@task.description}\n\n" : ""}#{subtask_section}### Uyarlanan Onaylı Çıktı

      #{source_content}
    MD

    {
      "can_execute" => true,
      "handoff_reason" => nil,
      "title" => "#{@task.title} (Onaylı Şablon)",
      "content_markdown" => markdown.strip,
      "summary_comment" => "Aynı projedeki onaylı '#{source_title}' şablonu tekrar kullanılarak sıfır token maliyetiyle hazırlandı. Güncel kapsamı kontrol edip onaylayabilirsiniz."
    }
  end

  def render_checklist_template
    owner = @task.assignee&.name || "Operasyon Sorumlusu"
    due = @task.due_on&.strftime("%d.%m.%Y") || "Belirtilmedi"
    subtasks = @task.subtasks.map(&:title)

    items =
      if subtasks.any?
        subtasks.map { |s| "- [ ] #{s} — **Sorumlu:** #{owner}" }.join("\n")
      else
        <<~ITEMS.strip
          - [ ] Görev kapsamı ve öncelikli gereksinimler doğrulandı — **Sorumlu:** #{owner}
          - [ ] İlgili ekip üyeleri ve bağımlı birimler bilgilendirildi — **Sorumlu:** #{owner}
          - [ ] Operasyonel test / pilot doğrulama tamamlandı — **Sorumlu:** #{owner}
          - [ ] Risk ve geri dönüş (rollback) planı gözden geçirildi — **Sorumlu:** Proje Yöneticisi
          - [ ] Son kontrol ve yönetici onayı alındı — **Sorumlu:** Proje Yöneticisi
        ITEMS
      end

    markdown = <<~MD
      ## #{@task.title}

      **Proje:** #{@task.project.name} · **Sorumlu:** #{owner} · **Son Tarih:** #{due}

      #{@task.description.present? ? "**Amaç:** #{@task.description}\n\n" : ""}### Kontrol Maddeleri

      #{items}

      ### Kontrol Takvimi

      | Aşama | Kontrol Zamanı | Sorumlu |
      |---|---|---|
      | Hazırlık doğrulaması | Başlangıç | #{owner} |
      | Uygulama kontrolü | Son tarih öncesi (T-1 gün) | #{owner} |
      | Nihai onay | Teslim anı | Proje Yöneticisi |

      _Not: Standart kontrol listesi şablonu deterministik motor tarafından (0 token) üretilmiştir._
    MD

    {
      "can_execute" => true,
      "handoff_reason" => nil,
      "title" => "#{@task.title} - Kontrol Listesi",
      "content_markdown" => markdown.strip,
      "summary_comment" => "Standart kontrol listesi şablonu 0 token ile üretildi. Maddelerin görev kapsamına uygunluğunu doğrulayıp onaylayabilirsiniz."
    }
  end

  def render_routine_summary_template
    owner = @task.assignee&.name || "Proje Ekibi"
    due = @task.due_on&.strftime("%d.%m.%Y") || Date.current.strftime("%d.%m.%Y")
    project_tasks = @task.project.tasks.top_level
    total = project_tasks.count
    done = project_tasks.where.not(completed_at: nil).count
    open_count = total - done

    markdown = <<~MD
      ## #{@task.title}

      **Proje:** #{@task.project.name} · **Tarih:** #{Date.current.strftime("%d.%m.%Y")} · **Sorumlu:** #{owner} · **Son Tarih:** #{due}

      #{@task.description.present? ? "### Özet Kapsamı\n\n#{@task.description}\n\n" : ""}### Proje İlerleme Özeti

      | Metrik | Değer |
      |---|---|
      | Toplam Ana Görev | #{total} |
      | Tamamlanan Görev | #{done} |
      | Açık Görev | #{open_count} |
      | Tamamlanma Oranı | #{total.zero? ? 0 : ((done.to_f / total) * 100).round}% |

      #{subtask_section}### Standart Aksiyonlar

      - [ ] Açık görevlerin son tarihleri gözden geçirildi
      - [ ] Bloklanan veya onay bekleyen işler yöneticiye iletildi
      - [ ] Bir sonraki dönem öncelikleri doğrulandı

      _Not: Rutin rapor şablonu canlı proje metrikleriyle deterministik motor tarafından (0 token) oluşturuldu._
    MD

    {
      "can_execute" => true,
      "handoff_reason" => nil,
      "title" => "#{@task.title} - Standart Rapor",
      "content_markdown" => markdown.strip,
      "summary_comment" => "Rutin rapor şablonu güncel proje metrikleriyle 0 token kullanılarak hazırlandı. Onayınıza sunulmuştur."
    }
  end

  def subtask_section
    subtasks = @task.subtasks.map(&:title)
    return "" if subtasks.empty?

    list = subtasks.map { |s| "- [ ] #{s}" }.join("\n")
    "### Alt Görevler\n\n#{list}\n\n"
  end
end

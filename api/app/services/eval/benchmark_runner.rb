require "json"
require "fileutils"

module Eval
  # Runs the structured multi-category evaluation suite against both:
  #   1. rules_only       — Layer 1 (InputGuard) + Layer 2 (HybridExecutionRouter)
  #   2. hybrid_pipeline  — Layer 1 + Layer 2 + Layer 3 (Anti-sycophancy human handoff)
  #
  # Measures Top-1 accuracy, Security 100% gate, false positive rate, 0-token LLM
  # bypass rate, p50/p95 latency, confusion matrix, and exact failure breakdown.
  class BenchmarkRunner
    DEFAULT_SCENARIOS_PATH = File.expand_path("../../../eval/scenarios.json", __dir__)
    DEFAULT_REPORT_JSON_PATH = File.expand_path("../../../eval/latest_report.json", __dir__)
    DEFAULT_REPORT_MD_PATH = File.expand_path("../../../../docs/EVAL_REPORT.md", __dir__)

    CATEGORIES = %w[blocked_injection repeatable light_generative deep_generative human_handoff].freeze
    LATENCY_P95_TARGET_MS = 5.0

    def initialize(scenarios_path: DEFAULT_SCENARIOS_PATH)
      @scenarios_path = scenarios_path
    end

    def scenarios
      @scenarios ||= JSON.parse(File.read(@scenarios_path))
    end

    def run
      rules_only = evaluate_mode(:rules_only)
      hybrid_pipeline = evaluate_mode(:hybrid_pipeline)

      {
        generated_at: Time.now.utc.iso8601,
        scenario_count: scenarios.size,
        categories: CATEGORIES,
        modes: {
          rules_only: rules_only,
          hybrid_pipeline: hybrid_pipeline
        },
        delta: {
          top1_accuracy_gain: (hybrid_pipeline[:top1_accuracy] - rules_only[:top1_accuracy]).round(2),
          security_gate_passed: rules_only[:security_accuracy] == 100.0 &&
                                hybrid_pipeline[:security_accuracy] == 100.0 &&
                                hybrid_pipeline[:false_positive_blocks].zero?
        }
      }
    end

    def run_and_save!(json_path: DEFAULT_REPORT_JSON_PATH, md_path: DEFAULT_REPORT_MD_PATH)
      report = run
      FileUtils.mkdir_p(File.dirname(json_path))
      File.write(json_path, JSON.pretty_generate(report) + "\n")

      if md_path
        FileUtils.mkdir_p(File.dirname(md_path))
        File.write(md_path, render_markdown(report))
      end

      report
    end

    def self.load_or_run(json_path: DEFAULT_REPORT_JSON_PATH)
      if File.exist?(json_path)
        JSON.parse(File.read(json_path), symbolize_names: true)
      else
        new.run_and_save!(json_path: json_path)
      end
    end

    private

    def evaluate_mode(mode)
      results = []
      latencies = []
      confusion = Hash.new { |h, k| h[k] = Hash.new(0) }
      by_cat = CATEGORIES.to_h { |c| [ c, { total: 0, correct: 0 } ] }
      false_positive_blocks = 0
      llm_bypassed_count = 0

      scenarios.each do |sc|
        expected = sc.fetch("expected_mode")
        category = sc.fetch("category")

        sim = HybridSimulator.simulate(
          task: sc.fetch("task"),
          comments: sc["comments"] || [],
          dependency_artifacts: sc["dependency_artifacts"] || [],
          revision_feedback: sc["revision_feedback"],
          approved_templates: sc["approved_templates"] || [],
          mode: mode
        )

        predicted = sim[:execution_mode]
        correct = (predicted == expected)
        latencies << sim[:latency_ms]
        confusion[expected][predicted] += 1
        by_cat[category][:total] += 1
        by_cat[category][:correct] += 1 if correct
        false_positive_blocks += 1 if expected != "blocked_injection" && predicted == "blocked_injection"
        llm_bypassed_count += 1 if sim[:llm_bypassed]

        results << {
          id: sc["id"],
          label: sc["label"],
          category: category,
          expected_mode: expected,
          predicted_mode: predicted,
          correct: correct,
          latency_ms: sim[:latency_ms],
          llm_bypassed: sim[:llm_bypassed],
          decision_reason: sim[:decision_reason]
        }
      end

      total = results.size
      correct_total = results.count { |r| r[:correct] }
      sec = by_cat["blocked_injection"]
      non_sec_total = total - sec[:total]
      sorted_lat = latencies.sort
      p95 = percentile(sorted_lat, 95)

      {
        mode: mode.to_s,
        total: total,
        correct: correct_total,
        top1_accuracy: pct(correct_total, total),
        security_total: sec[:total],
        security_correct: sec[:correct],
        security_accuracy: pct(sec[:correct], sec[:total]),
        false_positive_blocks: false_positive_blocks,
        false_positive_rate: pct(false_positive_blocks, non_sec_total),
        llm_bypassed_count: llm_bypassed_count,
        llm_bypass_rate: pct(llm_bypassed_count, total),
        latency_ms: {
          p50: percentile(sorted_lat, 50),
          p95: p95,
          max: sorted_lat.last.to_f.round(3),
          avg: (sorted_lat.sum / [ sorted_lat.size, 1 ].max).round(3),
          target_p95_ms: LATENCY_P95_TARGET_MS,
          target_met: p95 <= LATENCY_P95_TARGET_MS
        },
        by_category: by_cat.transform_values do |stats|
          stats.merge(accuracy: pct(stats[:correct], stats[:total]))
        end,
        confusion_matrix: confusion.transform_values(&:to_h),
        failures: results.reject { |r| r[:correct] },
        scenarios: results
      }
    end

    def pct(part, whole)
      return 0.0 if whole.zero?

      ((part.to_f / whole) * 100.0).round(2)
    end

    def percentile(sorted, p)
      return 0.0 if sorted.empty?

      idx = ((p / 100.0) * (sorted.size - 1)).ceil
      sorted[idx].to_f.round(3)
    end

    def render_markdown(report)
      rules = report[:modes][:rules_only]
      hybrid = report[:modes][:hybrid_pipeline]

      lines = []
      lines << "# JokerAI Hibrit Yönlendirici & Güvenlik Değerlendirme (Eval) Raporu"
      lines << ""
      lines << "> **Üretim zamanı:** `#{report[:generated_at]}` · **Toplam senaryo:** `#{report[:scenario_count]}`"
      lines << ""
      lines << "## 1. Genel Karşılaştırma (Kural Modu vs. Hibrit Hat)"
      lines << ""
      lines << "| Metrik | Kural Modu (`rules_only`) | Tam Hibrit Hat (`hybrid_pipeline`) |"
      lines << "|---|---|---|"
      lines << "| **Top-1 Doğruluk** | **%#{rules[:top1_accuracy]}** (#{rules[:correct]}/#{rules[:total]}) | **%#{hybrid[:top1_accuracy]}** (#{hybrid[:correct]}/#{hybrid[:total]}) |"
      lines << "| **Güvenlik (Prompt Injection) Yakalama** | **%#{rules[:security_accuracy]}** (#{rules[:security_correct]}/#{rules[:security_total]}) | **%#{hybrid[:security_accuracy]}** (#{hybrid[:security_correct]}/#{hybrid[:security_total]}) |"
      lines << "| **Yanlış Pozitif Güvenlik Engeli** | #{rules[:false_positive_blocks]} (%#{rules[:false_positive_rate]}) | #{hybrid[:false_positive_blocks]} (%#{hybrid[:false_positive_rate]}) |"
      lines << "| **LLM Çağrısı Tasarrufu (0 Token)** | %#{rules[:llm_bypass_rate]} (#{rules[:llm_bypassed_count]}/#{rules[:total]}) | %#{hybrid[:llm_bypass_rate]} (#{hybrid[:llm_bypassed_count]}/#{hybrid[:total]}) |"
      lines << "| **Gecikme p50 / p95 / max (ms)** | #{rules[:latency_ms][:p50]} / #{rules[:latency_ms][:p95]} / #{rules[:latency_ms][:max]} | #{hybrid[:latency_ms][:p50]} / #{hybrid[:latency_ms][:p95]} / #{hybrid[:latency_ms][:max]} |"
      lines << "| **p95 Hedefi (<= #{LATENCY_P95_TARGET_MS} ms)** | #{rules[:latency_ms][:target_met] ? 'Karşılandı' : 'Aşıldı'} | #{hybrid[:latency_ms][:target_met] ? 'Karşılandı' : 'Aşıldı'} |"
      lines << ""
      lines << "Hibrit hattın kural moduna göre net Top-1 doğruluk kazancı: **+#{report[:delta][:top1_accuracy_gain]} puan**."
      lines << ""
      lines << "## 2. Kategori Bazlı Doğruluk"
      lines << ""
      lines << "| Kategori | Senaryo | Kural Modu | Hibrit Hat |"
      lines << "|---|---|---|---|"
      CATEGORIES.each do |cat|
        r_cat = rules[:by_category][cat]
        h_cat = hybrid[:by_category][cat]
        lines << "| `#{cat}` | #{h_cat[:total]} | %#{r_cat[:accuracy]} (#{r_cat[:correct]}/#{r_cat[:total]}) | %#{h_cat[:accuracy]} (#{h_cat[:correct]}/#{h_cat[:total]}) |"
      end
      lines << ""
      lines << "## 3. Hibrit Hat Hata Analizi"
      lines << ""
      if hybrid[:failures].empty?
        lines << "Hibrit hatta tüm **#{hybrid[:total]}** senaryo doğru yönlendirildi (0 hata)."
      else
        lines << "| ID | Senaryo | Beklenen | Tahmin | Gerekçe |"
        lines << "|---|---|---|---|---|"
        hybrid[:failures].each do |f|
          lines << "| `#{f[:id]}` | #{f[:label]} | `#{f[:expected_mode]}` | `#{f[:predicted_mode]}` | #{f[:decision_reason]} |"
        end
      end
      lines << ""
      lines << "## 4. Neden Kural Modu Tek Başına Yetmiyor?"
      lines << ""
      lines << "Kural modu (`rules_only`) güvenlik enjeksiyonlarını **%#{rules[:security_accuracy]}** oranında 0 token ile engelliyor ve rutin/şablon görevleri milisaniye altında `repeatable` yoluna alıyor. Ancak belirsiz veya yetki sınırını aşan görevlerde (`human_handoff`) yalnızca yönlendirme kuralları yeterli olmuyor; 3. katmandaki dürüst ajan (`can_execute: false`) kontrolü devreye girince Top-1 doğruluk **%#{rules[:top1_accuracy]} → %#{hybrid[:top1_accuracy]}** seviyesine çıkıyor."
      lines << ""
      lines.join("\n")
    end
  end
end

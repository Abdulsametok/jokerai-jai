namespace :eval do
  desc "Run the 56-scenario hybrid router & security evaluation benchmark and generate reports"
  task run: :environment do
    runner = Eval::BenchmarkRunner.new
    report = runner.run_and_save!

    rules = report[:modes][:rules_only]
    hybrid = report[:modes][:hybrid_pipeline]

    puts "=== JokerAI Eval Benchmark (#{report[:scenario_count]} scenarios) ==="
    puts "Rules-only     Top-1: #{rules[:top1_accuracy]}% (#{rules[:correct]}/#{rules[:total]}) | Security: #{rules[:security_accuracy]}% | p95: #{rules[:latency_ms][:p95]}ms"
    puts "Hybrid-pipeline Top-1: #{hybrid[:top1_accuracy]}% (#{hybrid[:correct]}/#{hybrid[:total]}) | Security: #{hybrid[:security_accuracy]}% | p95: #{hybrid[:latency_ms][:p95]}ms"
    puts "0-Token LLM Bypass Rate: #{hybrid[:llm_bypass_rate]}% (#{hybrid[:llm_bypassed_count]}/#{hybrid[:total]})"
    puts "Reports saved to api/eval/latest_report.json and docs/EVAL_REPORT.md"

    unless report[:delta][:security_gate_passed]
      abort("EVAL GATE FAILED: Security accuracy must be 100% with 0 false positive blocks!")
    end
  end
end

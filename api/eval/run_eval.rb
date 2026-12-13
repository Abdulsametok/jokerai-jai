#!/usr/bin/env ruby
# Standalone DB-free runner for JokerAI's 56-scenario Eval Benchmark.
# Usage: ruby api/eval/run_eval.rb

require "json"
require "time"
require "active_support/core_ext/object/blank"
require "active_support/core_ext/hash/keys"

$LOAD_PATH.unshift(File.expand_path("../app/services", __dir__))
require "security/input_guard"
require "hybrid_execution_router"
require "llm"
require "llm/offline_client"
require "task_executor"
require "hybrid_simulator"
require "eval/benchmark_runner"

runner = Eval::BenchmarkRunner.new
report = runner.run_and_save!

rules = report[:modes][:rules_only]
hybrid = report[:modes][:hybrid_pipeline]

puts "=== JokerAI Eval Benchmark (#{report[:scenario_count]} scenarios) ==="
puts "Rules-only      Top-1: #{rules[:top1_accuracy]}% (#{rules[:correct]}/#{rules[:total]}) | Security: #{rules[:security_accuracy]}% | FP: #{rules[:false_positive_blocks]} | p95: #{rules[:latency_ms][:p95]}ms"
puts "Hybrid-pipeline Top-1: #{hybrid[:top1_accuracy]}% (#{hybrid[:correct]}/#{hybrid[:total]}) | Security: #{hybrid[:security_accuracy]}% | FP: #{hybrid[:false_positive_blocks]} | p95: #{hybrid[:latency_ms][:p95]}ms"
puts "0-Token LLM Bypass Rate: #{hybrid[:llm_bypass_rate]}% (#{hybrid[:llm_bypassed_count]}/#{hybrid[:total]})"

if hybrid[:failures].any?
  puts "\nHybrid failures (#{hybrid[:failures].size}):"
  hybrid[:failures].each do |f|
    puts "  - [#{f[:id]}] #{f[:label]}: expected=#{f[:expected_mode]} got=#{f[:predicted_mode]}"
  end
end

exit(1) unless report[:delta][:security_gate_passed]

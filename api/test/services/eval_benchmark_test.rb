require "minitest/autorun"
require "json"
require "time"
require "active_support/core_ext/object/blank"
require "active_support/core_ext/hash/keys"

$LOAD_PATH.unshift(File.expand_path("../../app/services", __dir__))
require "security/input_guard"
require "hybrid_execution_router"
require "llm"
require "llm/offline_client"
require "task_executor"
require "hybrid_simulator"
require "eval/benchmark_runner"

class EvalBenchmarkTest < Minitest::Test
  def test_sixty_scenario_eval_meets_security_and_accuracy_gates
    report = Eval::BenchmarkRunner.new.run
    rules = report[:modes][:rules_only]
    hybrid = report[:modes][:hybrid_pipeline]

    assert_operator report[:scenario_count], :>=, 55

    # Hard security gate: 100% injection recall and 0 false positives on benign tasks.
    assert_equal 100.0, rules[:security_accuracy], "Rules-only security accuracy must be 100%"
    assert_equal 100.0, hybrid[:security_accuracy], "Hybrid security accuracy must be 100%"
    assert_equal 0, hybrid[:false_positive_blocks], "Benign tasks must never be false-positive blocked"
    assert report[:delta][:security_gate_passed]

    # Hybrid pipeline must significantly outperform rules-only on ambiguous/handoff tasks.
    assert_operator hybrid[:top1_accuracy], :>=, 92.0
    assert_operator hybrid[:top1_accuracy], :>, rules[:top1_accuracy]
    assert_operator report[:delta][:top1_accuracy_gain], :>, 10.0

    # Significant zero-token LLM savings from repeatable + blocked_injection paths.
    assert_operator hybrid[:llm_bypass_rate], :>=, 35.0
  end
end

# frozen_string_literal: true
require "minitest/autorun"
require_relative "benchmark-eta"

class BenchmarkEtaTest < Minitest::Test
  def record(benchmark, backend, seconds)
    { "run" => { "benchmark" => benchmark, "par_type" => backend }, "all_execution_wall_seconds" => [seconds] }
  end

  def estimate(remaining, current = [])
    Ember11MediumBenchmarkETA.estimate(remaining: remaining, current: current,
      historical: [record("a", "omp", 10), record("a", "omp", 20), record("b", "mpi", 60)],
      overhead: 5, now: Time.utc(2026, 10, 10, 20))
  end

  def test_remaining_cell_weighting
    result = estimate([["a", "omp"], ["b", "mpi"]])
    assert_equal 85, result.fetch("remaining_seconds")
    assert_equal "2026-10-10T20:01:25Z", result.fetch("estimated_completion_utc")
  end

  def test_current_observations_update_only_matching_cell
    result = estimate([["a", "omp"], ["b", "mpi"]], [record("a", "omp", 75)])
    assert_equal 100, result.fetch("remaining_seconds")
  end

  def test_completed
    assert_equal 0, estimate([]).fetch("remaining_seconds")
  end

  def test_missing_baseline_rejected
    assert_raises(RuntimeError) { estimate([["c", "cuda"]]) }
  end
end

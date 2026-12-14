# frozen_string_literal: true

require "yaml"
require "json"
require "time"

# Operational forecast only. Nothing here influences measured results,
# eligibility, benchmark arguments, or retry decisions.
module Ember11MediumBenchmarkETA
  module_function

  def mean(values)
    values.sum.to_f / values.size
  end

  def cell(record)
    record.fetch("run").values_at("benchmark", "par_type")
  end

  def execution_seconds(record)
    record.fetch("all_execution_wall_seconds", []).sum.to_f
  end

  def estimate(remaining:, current:, historical:, overhead:, now: Time.now)
    prior = historical.group_by { |row| cell(row) }
    observed = current.group_by { |row| cell(row) }
    raise "Missing historical coverage" unless remaining.all? { |key| prior.key?(key) }
    seconds = remaining.sum do |key|
      samples = observed.fetch(key, []).map { |row| execution_seconds(row) }
      baseline = mean(prior.fetch(key).map { |row| execution_seconds(row) })
      # Three prior-equivalent observations stabilize the early forecast.
      expected_execution = (samples.sum + 3 * baseline) / (samples.size + 3)
      expected_execution + overhead
    end
    {
      "remaining_programs" => remaining.size, "remaining_seconds" => seconds.round,
      "estimated_completion_utc" => (now + seconds).utc.iso8601,
      "rough_completion_range_utc" => [now + seconds * 0.7, now + seconds * 1.4].map { |time| time.utc.iso8601 },
      "assumed_overhead_seconds_per_program" => overhead.round(2),
      "method" => "Remaining benchmark/backend cells weighted by this campaign's observed execution wall times, shrunk toward the Opus 5.5 cell means; fixed historical orchestration/build overhead. The range is heuristic, not a statistical confidence interval."
    }
  end

  def from_run(run, results)
    historical_root = "/home/petert/llm_para_local_evaluation/20261006-opus55-validation"
    historical_campaign = "/home/petert/llm_para_campaigns/20261002-142720-opus55-medium/evaluation"
    historical = Dir[File.join(historical_root, "benchmark/*/benchmark_metadata.yaml")].map { |path| YAML.safe_load_file(path) }
    prior_run = YAML.safe_load_file(File.join(historical_root, "benchmark/benchmark_run_metadata.yaml"))
    prior_report = JSON.parse(File.read(File.join(historical_campaign, "benchmark-completion-review.json")))
    elapsed = Time.parse(prior_report.fetch("completed_at")) - Time.parse(prior_run.fetch("invocations").first.fetch("started_at"))
    overhead = [0, (elapsed - historical.sum { |row| execution_seconds(row) }) / historical.size].max
    plan = File.join(run, "benchmark-campaign")
    selected = %w[unchanged-ids.txt corrected-ids.txt].flat_map { |name| File.readlines(File.join(plan, name), chomp: true).reject(&:empty?) }
    raise "Unexpected completed ID" unless (results.keys - selected).empty?
    runs = YAML.safe_load_file(File.join(run, "evaluation_manifest.yaml")).fetch("runs")
    remaining = (selected - results.keys).map { |id| runs.fetch(id).values_at("benchmark", "par_type") }
    current = results.keys.map { |id| YAML.safe_load_file(File.join(run, "benchmark", id, "benchmark_metadata.yaml")) }
    estimate(remaining: remaining, current: current, historical: historical, overhead: overhead)
  end
end

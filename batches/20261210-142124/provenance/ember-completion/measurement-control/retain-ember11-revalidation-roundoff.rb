# frozen_string_literal: true
require "json"
require "digest"
require "fileutils"
require "time"

evaluation = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation"
workspace = JSON.parse(File.read(File.join(evaluation, "measurement-campaign.json"))).fetch("scratch_root")
gate_path = File.join(evaluation, "revalidation-completion-review.json")
gate = JSON.parse(File.read(gate_path))
raise "Scientific revalidation not passed" unless gate.fetch("verification") == "passed" && gate.fetch("native_scientific_validation_passed") == 68
ids = gate.fetch("non_hash_results_differing_ids")
raise "Unexpected informational comparison scope" unless ids.sort == (2..4).map { |r| "nbody_muse-ember-1.1-oc-medium_hybrid_r#{r}" }
rows = ids.map do |id|
  sources = %w[validation-run-observer-v3 corrected-validation-run].map { |run| File.join(workspace, run, "validation", id, "validation_out_stdout.log") }
  values = sources.map do |path|
    text = File.read(path).split("=== RESULTS ===").fetch(1).split("=== END RESULTS ===").first
    text.lines.filter_map do |line|
      match = line.match(/\A(Sum|Min|Max|Sample\[\d+\]): (\S+)/)
      [match[1], Float(match[2])] if match
    end.to_h
  end
  raise "Result field set differs" unless values[0].keys == values[1].keys
  differences = values[0].map do |key, original|
    corrected = values[1].fetch(key)
    delta = (corrected - original).abs
    { "field" => key, "absolute_difference" => delta, "relative_to_larger_magnitude" => delta / [original.abs, corrected.abs, Float::MIN].max }
  end
  { "id" => id, "stdout_sha256" => sources.map { |path| Digest::SHA256.file(path).hexdigest },
    "max_absolute_reported_result_difference" => differences.map { |entry| entry.fetch("absolute_difference") }.max,
    "max_relative_reported_result_difference" => differences.map { |entry| entry.fetch("relative_to_larger_magnitude") }.max,
    "differences" => differences }
end
report = { "checked_at" => Time.now.utc.iso8601, "classification" => "informational_cross_run_floating_point_differences",
  "scientific_revalidation_gate_sha256" => Digest::SHA256.file(gate_path).hexdigest, "rows" => rows,
  "policy" => "Both source versions passed the unchanged scientific validation, including full-array checks. Cross-run bitwise equality and ResultHash are not additional validation criteria. These observations cause no exclusion or rerun.",
  "program_executions" => 0, "script_sha256" => Digest::SHA256.file(__FILE__).hexdigest }
destination = File.join(evaluation, "revalidation-roundoff-inspection.json")
raise "Roundoff inspection already exists" if File.exist?(destination)
File.write(destination, JSON.pretty_generate(report) + "\n")
FileUtils.cp(__FILE__, File.join(evaluation, "measurement-control"))
puts JSON.pretty_generate(report.except("rows").merge("rows" => rows.map { |row| row.except("differences", "stdout_sha256") }))

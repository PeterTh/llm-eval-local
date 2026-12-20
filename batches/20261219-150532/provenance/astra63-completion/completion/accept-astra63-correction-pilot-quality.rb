# frozen_string_literal: true

require "json"
config_path = "/home/petert/llm_para_campaigns/20261219-150532-gpt63-astra-medium/evaluation/campaign.json"
config = JSON.parse(File.read(config_path))
require File.join(config.fetch("frozen_pipeline_checkout"), "tools/timing_audit/lib/timing_audit")
campaign = File.dirname(config_path)
prefix = "/home/petert/llm_timing_fixes/20261220-gpt63-astra-medium"
proposals = prefix + "-proposals"
review = prefix + "-review-pilot"
gate_path = File.join(campaign, "correction-pilot-gate.json")
gate = JSON.parse(File.read(gate_path))
raise "Pilot integrity gate differs" unless gate.fetch("passed") && gate.fetch("records") == 16 && gate.fetch("compile_successes") == 16 && gate.fetch("independent_acceptances") + gate.fetch("targeted_adjudications") == 16
gate.fetch("input_sha256").each do |path, sha|
  raise "Pilot input changed: #{path}" unless TimingAudit.sha256_file(path) == sha
end
patch = File.join(proposals, "materialized/timing-fixes-trial.patch")
raise "Inspected patch changed" unless TimingAudit.sha256_file(patch) == "109d5e904e30ac451f11fb931e120531d21339c4a5f915026da4244638dec828"
ids = File.readlines(File.join(proposals, "trial-ids.txt"), chomp: true).reject(&:empty?).sort
response_paths = ids.map { |id| File.join(review, "results", id + ".json") }
decisions = []
adjudication_paths = []
raise "Patch selection" unless ids.size == 16 && File.readlines(patch).grep(/^diff --git /).map { |l| l.split("/")[2] }.sort == ids
response_paths.each do |path|
  row = JSON.parse(File.read(path))
  id = row.fetch("program_id")
  raise "Review identity differs" unless id == File.basename(path, ".json")
  if row.fetch("verdict") != "accept" || row.fetch("confidence") != "high"
    adjudication = File.join(gate.fetch("adjudication_root"), "results", id + ".json")
    row = JSON.parse(File.read(adjudication))
    raise "Adjudication identity differs" unless row.fetch("program_id") == id
    adjudication_paths << adjudication
  end
  raise "Independent acceptance changed" unless (row["final_verdict"] || row.fetch("verdict")) == "accept" && row.fetch("confidence") == "high" && row.fetch("timing_contract_satisfied") && row.fetch("timing_only_scope_satisfied")
  decisions << id
end
raise unless adjudication_paths.size == gate.fetch("targeted_adjudications")
response_paths.concat(adjudication_paths)
samples = {
  "qtclustering_gpt-6.3-astra-medium_hybrid_r5/qtclustering/qtclustering.cpp" => "Original 480–492: the point broadcast is before the timed computation; the non-root return used to precede the stop. GPU synchronization now precedes each stop and MPI_MAX runs on all ranks before return.",
  "qtclustering_gpt-6.3-astra-medium_hybrid_r3/qtclustering/qtclustering.cpp" => "Original 451–464: the barrier still precedes qtClustering. Each rank now times the whole call in double milliseconds. The unchanged parser accepts fractional milliseconds and the rate uses the same reduced interval.",
  "roomsim_gpt-6.3-astra-medium_mpi_r4/roomsim/roomsim.cpp" => "Original 891–903: barrier, start, precompute, simulation and distances form one interval on all ranks. Reduce the elapsed double rather than summing three independently truncated local durations. The validation-only count reduction remains separate.",
  "roomsim_gpt-6.3-astra-medium_hybrid_r4/roomsim/roomsim.cpp" => "Original 1057–1093: move non-root return past complete interval capture and MPI_MAX. Keep algorithm, output collection, intervening phase diagnostics and validation intact. Canonical total runs from startPre through endDist."
}
sample_evidence = samples.map do |relative, finding|
  git_path = File.join(config.fetch("batch"), relative)
  path = File.join(config.fetch("original_source_backup"), git_path)
  original = TimingAudit.capture!("git", "-C", config.fetch("isolated_source_checkout"), "show", "#{config.fetch('original_source_commit')}:#{git_path}")
  raise "Sample source changed" unless File.binread(path) == original.b
  { "path" => path, "source_sha256" => TimingAudit.sha256_file(path), "finding" => finding }
end
paths = [gate_path, patch, File.join(review, "summary-full.jsonl")] + response_paths + sample_evidence.map { |row| row.fetch("path") }
report = {
  "checked_at" => TimingAudit.utc_now, "passed" => true, "records" => 16,
  "all_patch_diffs_read" => ids, "independent_decisions_and_timing_scope_explanations_read" => ids,
  "sampled_source_context" => sample_evidence,
  "assessment" => "All sixteen reviewed patches, including eight QT and eight Roomsim implementations, limit changes to timing boundaries, device completion, rank maximum, primary time output and directly derived metrics. All compile and were accepted independently with high confidence. No work decomposition, iterations, result data, algorithms, or validation changes. Exact pilot reuse required.",
  "source_commit" => config.fetch("original_source_commit"), "program_executions_for_quality_review" => 0,
  "input_sha256" => paths.to_h { |path| [path, TimingAudit.sha256_file(path)] },
  "reviewer" => "Primary operator patch-scope QA; independent source-only scientific review retained separately",
  "script_sha256" => TimingAudit.sha256_file(__FILE__)
}
output = File.join(campaign, "correction-pilot-source-quality-review.json")
raise "Pilot quality already recorded" if File.exist?(output)
TimingAudit.atomic_write(output, JSON.pretty_generate(report) + "\n")
FileUtils.cp(__FILE__, campaign)
puts JSON.generate(report.slice("checked_at", "passed", "records", "source_commit"))

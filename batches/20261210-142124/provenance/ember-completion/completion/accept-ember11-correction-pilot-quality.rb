# frozen_string_literal: true

require "json"
config_path = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation/campaign.json"
config = JSON.parse(File.read(config_path))
require File.join(config.fetch("frozen_pipeline_checkout"), "tools/timing_audit/lib/timing_audit")
campaign = File.dirname(config_path)
prefix = "/home/petert/llm_timing_fixes/20261213-muse-ember11-opencode-medium"
proposals = prefix + "-proposals"
review = prefix + "-review-pilot"
gate_path = File.join(campaign, "correction-pilot-gate.json")
gate = JSON.parse(File.read(gate_path))
raise "Pilot integrity gate differs" unless gate.fetch("passed") && gate.fetch("records") == 16 && gate.fetch("compile_successes") == 16 && gate.fetch("independent_acceptances") == 16 && gate.fetch("targeted_adjudications") == 0
gate.fetch("input_sha256").each do |path, sha|
  raise "Pilot input changed: #{path}" unless TimingAudit.sha256_file(path) == sha
end
patch = File.join(proposals, "materialized/timing-fixes-trial.patch")
raise "Inspected patch changed" unless TimingAudit.sha256_file(patch) == "35f61b8cef7baf9563a830a4972ba79f934f63d0bb7e54f021fb43860d365fba"
ids = File.readlines(File.join(proposals, "trial-ids.txt"), chomp: true).reject(&:empty?).sort
response_paths = ids.map { |id| File.join(review, "results", id + ".json") }
response_paths.each do |path|
  row = JSON.parse(File.read(path))
  raise "Independent acceptance changed" unless row.fetch("verdict") == "accept" && row.fetch("confidence") == "high" && row.fetch("timing_contract_satisfied") && row.fetch("timing_only_scope_satisfied")
end
samples = {
  "floydwarshall_muse-ember-1.1-oc-medium_hybrid_r4/floydwarshall/floydwarshall.cpp" => "Original370-465 and535-585: start moves before initial pivot production/communication/upload; existing numerical OpenMP barriers remain, and the removed master/barrier block served only the old timestamp. Per-device completion and result copies precede the stop; the new collective reduces complete rank intervals.",
  "cholesky_muse-ember-1.1-oc-medium_mpi_r4/cholesky/cholesky.cpp" => "Original375-435 and full diff: unchanged failure handling and upper-zero loop; endpoint is conservatively widened over existing cleanup, with a matching all-rank duration maximum. No computation is added, removed or altered.",
  "roomsim_muse-ember-1.1-oc-medium_hybrid_r1/roomsim/roomsim.cpp" => "Original1295-1365,1080-1135 and existing GPU completion sites: three complete phase intervals retain their computation. Added phase MPI_MAX reductions feed the existing sum, which is an allowed sum of sequential phase maxima; LP64 duration types match MPI_LONG.",
  "spmv_muse-ember-1.1-oc-medium_hybrid_r1/spmv/spmv.cpp" => "Original410-450: requested iteration loop, selected kernels and device completion are unchanged. Only the complete elapsed double is reduced; the prior static work-count evidence remains evidence for the unchanged computational loop.",
  "stencil3d_muse-ember-1.1-oc-medium_hybrid_r5/stencil3d/stencil3d.cpp" => "Original405-435: both existing stream synchronizations now precede the stop. Complete local seconds are reduced on the unchanged Cartesian communicator; no stencil or halo work changes.",
  "unstructured_muse-ember-1.1-oc-medium_hybrid_r1/unstructured/unstructured.cpp" => "Original477-505: existing computeStream completion moves before the endpoint, then complete elapsed milliseconds are reduced. The kernel loop, ping-pong state, input and result copies are unchanged."
}
sample_evidence = samples.map do |relative, finding|
  git_path = File.join(config.fetch("batch"), relative)
  path = File.join(config.fetch("isolated_source_checkout"), git_path)
  original = TimingAudit.capture!("git", "-C", config.fetch("isolated_source_checkout"), "show", "#{config.fetch('original_source_commit')}:#{git_path}")
  raise "Sample source changed" unless File.binread(path) == original.b
  { "path" => path, "source_sha256" => TimingAudit.sha256_file(path), "finding" => finding }
end
paths = [gate_path, patch, File.join(review, "summary-full.jsonl")] + response_paths + sample_evidence.map { |row| row.fetch("path") }
report = {
  "checked_at" => TimingAudit.utc_now, "passed" => true, "records" => 16,
  "all_patch_diffs_read" => ids, "independent_decisions_and_timing_scope_explanations_read" => ids,
  "sampled_source_context" => sample_evidence,
  "assessment" => "All pilot diffs are restricted to timestamp boundaries, elapsed-duration capture, completion ordering, MPI aggregation or directly derived timing output. All sixteen compile and independently accept/high. No algorithm, input, iteration, numerical result or validation edits. Proceed with exact pilot evidence reuse.",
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

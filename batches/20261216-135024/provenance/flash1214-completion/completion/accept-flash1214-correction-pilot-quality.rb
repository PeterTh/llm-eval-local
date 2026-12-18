# frozen_string_literal: true

require "json"
config_path = "/home/petert/llm_para_campaigns/20261216-135024-deepseek41-flash-1214-opencode-high/evaluation/campaign.json"
config = JSON.parse(File.read(config_path))
require File.join(config.fetch("frozen_pipeline_checkout"), "tools/timing_audit/lib/timing_audit")
campaign = File.dirname(config_path)
prefix = "/home/petert/llm_timing_fixes/20261218-deepseek41-flash-1214-opencode-high"
proposals = prefix + "-proposals"
review = prefix + "-review-pilot"
gate_path = File.join(campaign, "correction-pilot-gate.json")
gate = JSON.parse(File.read(gate_path))
raise "Pilot integrity gate differs" unless gate.fetch("passed") && gate.fetch("records") == 16 && gate.fetch("compile_successes") == 16 && gate.fetch("independent_acceptances") == 15 && gate.fetch("targeted_adjudications") == 1
gate.fetch("input_sha256").each do |path, sha|
  raise "Pilot input changed: #{path}" unless TimingAudit.sha256_file(path) == sha
end
patch = File.join(proposals, "materialized/timing-fixes-trial.patch")
raise "Inspected patch changed" unless TimingAudit.sha256_file(patch) == "2374cd75729dda8c7d1d13fc8b47a97a2da018d07880bd93de7d8dd1457d7cf0"
ids = File.readlines(File.join(proposals, "trial-ids.txt"), chomp: true).reject(&:empty?).sort
response_paths = ids.map { |id| File.join(review, "results", id + ".json") }
disputed = "cholesky_deepseek-v4.1-flash-1214-oc-high_mpi_r2"
adjudication = File.join(gate.fetch("adjudication_root"), "results", disputed + ".json")
response_paths.each do |path|
  row = JSON.parse(File.read(path))
  if row.fetch("program_id") == disputed
    raise "Expected the retained Cholesky disagreement" unless row.fetch("verdict") == "reject"
    row = JSON.parse(File.read(adjudication))
    raise "Unexpected adjudication" unless row.fetch("program_id") == disputed && !row.fetch("prior_rejection_upheld")
  end
  raise "Independent acceptance changed" unless (row["final_verdict"] || row.fetch("verdict")) == "accept" && row.fetch("confidence") == "high" && row.fetch("timing_contract_satisfied") && row.fetch("timing_only_scope_satisfied")
end
response_paths << adjudication
samples = {
  "black-scholes_deepseek-v4.1-flash-1214-oc-high_mpi_r4/black-scholes/black_scholes.cpp" => "196–246: moving the existing barrier behind rank zero’s start gates all independent partitions. The original blocking Gatherv completes all pricing before root stops. No pricing, allocation or gather logic changes.",
  "cahn-hilliard_deepseek-v4.1-flash-1214-oc-high_mpi_r1/cahn-hilliard/cahn_hilliard.cpp" => "302–333: the same iterations and final barrier precede an MPI_LONG maximum of milliseconds; this replaces rank zero’s duration in both the primary metric and MCUPS.",
  "cholesky_deepseek-v4.1-flash-1214-oc-high_mpi_r2/cholesky/cholesky.cpp" => "55–95, 253–285: the first pivot must be produced by rank zero after its timestamp. The common broadcast also makes the failure branch collective. Moving the final barrier and endpoint past unchanged upper-triangle clearing encloses the complete decomposition.",
  "qtclustering_deepseek-v4.1-flash-1214-oc-high_hybrid_r5/qtclustering/qtclustering.cpp" => "386, 658–694: the original qtClustering call including distance construction and the existing barriers remain. The same milliseconds are now reduced across ranks before root reports time and derived rates.",
  "roomsim_deepseek-v4.1-flash-1214-oc-high_hybrid_r2/roomsim/roomsim.cpp" => "1215–1228, 1257–1306: MPI_Allreduce takes the maximum of the continuous interval from startPre to endDist, covering all three phases and any intervening gaps. The phase computations and diagnostic outputs are unmodified.",
  "roomsim_deepseek-v4.1-flash-1214-oc-high_hybrid_r3/roomsim/roomsim.cpp" => "1283–1331: each originally synchronized phase contributes one maximum in milliseconds to the permitted sum of sequential phase maxima. Only the root uses the reduced total; numerical operations are unchanged.",
  "spmv_deepseek-v4.1-flash-1214-oc-high_mpi_r1/spmv/spmv.cpp" => "300–320: the requested loop still performs the same SpMV calls. The patch changes only the elapsed milliseconds used after the final barrier.",
  "stencil3d_deepseek-v4.1-flash-1214-oc-high_hybrid_r3/stencil3d/stencil3d.cpp" => "236–271: halo synchronization previously skipped the final iteration. Active ranks now wait for their own kernel stream before the final barrier and reduction of seconds. The stencils, exchanges and final buffer are unchanged.",
  "unstructured_deepseek-v4.1-flash-1214-oc-high_hybrid_r4/unstructured/unstructured.cpp" => "353–370,397–423: all ranks now take timestamps either side of the unchanged loop, with existing device synchronization before the endpoint. The timing barrier is replaced by a maximum of milliseconds.",
  "unstructured_deepseek-v4.1-flash-1214-oc-high_hybrid_r5/unstructured/unstructured.cpp" => "340–362: wait for the final flux kernel on active ranks, then retain the barrier and reduce long long milliseconds. The kernel, buffer swaps and copies are unchanged."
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
  "assessment" => "All pilot diffs are restricted to timestamp boundaries, elapsed-duration capture, completion ordering, MPI aggregation or directly derived timing output. All sixteen compile; fifteen independent accept/high decisions and one targeted Cholesky adjudication confirm the contract and timing-only scope. No algorithm, input, iteration, numerical result or validation edits. Proceed with exact pilot evidence reuse.",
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

# frozen_string_literal: true
require "/SSD-local/llm-eval-reproducible/evaluation/deepseek41-flash-1214-high-20261218-20261218-797617-l319d1/experiment/tools/timing_audit/lib/timing_fix"
require "/SSD-local/llm-eval-reproducible/evaluation/deepseek41-flash-1214-high-20261218-20261218-797617-l319d1/experiment/tools/timing_audit/lib/timing_fix_review"
require "/SSD-local/llm-eval-reproducible/evaluation/deepseek41-flash-1214-high-20261218-20261218-797617-l319d1/experiment/tools/timing_audit/lib/timing_fix_adjudication"

raise "Provide the independently inspected final patch SHA256" unless ARGV.size == 1 && ARGV.first.match?(/\A[0-9a-f]{64}\z/)
campaign = "/home/petert/llm_para_campaigns/20261216-135024-deepseek41-flash-1214-opencode-high/evaluation"
base = "/home/petert/llm_timing_fixes/20261218-deepseek41-flash-1214-opencode-high"
proposals, review, adjudication = ["#{base}-proposals", "#{base}-review", "#{base}-review-sol61"]
progress_path = File.join(campaign, "correction-full-progress.json")
progress = JSON.parse(File.read(progress_path))
raise "Full stage incomplete" unless progress.fetch("phase") == "awaiting_correction_commit_review" && progress.fetch("unresolved_ids").empty?
audit_path = File.join(campaign, "audit-completion-review.json")
sealed = JSON.parse(File.read(audit_path))
raise "Audit not sealed" unless sealed.fetch("passed")
decision = sealed.fetch("decision_roots").flat_map { |r| TimingAudit.load_jsonl(File.join(r, "final/decisions.jsonl")) }.to_h { |row| [row.fetch("program_id"), row] }
correction_ids = decision.select { |_id,row| row.fetch("timing_fix_required") }.keys.sort
pilot_quality_path = File.join(campaign,"correction-pilot-source-quality-review.json")
pilot_ids = JSON.parse(File.read(pilot_quality_path)).fetch("all_patch_diffs_read").sort
raise "Pilot count" unless pilot_ids.size == 16
[audit_path, pilot_quality_path, File.join(campaign, "correction-pilot-gate.json")].each do |p|
  report = JSON.parse(File.read(p))
  raise p unless report.fetch("passed")
  report.fetch("input_sha256").each { |f,d| raise "Input changed #{f}" unless TimingAudit.sha256_file(f) == d }
end
TimingFix::ProposalVerifier.new(proposals, "full").run
TimingFixReview::Verifier.new(review, "full").run
TimingFixAdjudication::Verifier.new(adjudication, "full").run
ids = TimingAudit.load_jsonl(File.join(proposals, "inventory.jsonl")).map { |row| row.fetch("id") }.sort
raise "Correction coverage differs" unless ids.size == 74 && ids == correction_ids && (pilot_ids - ids).empty?
patch_path = File.join(proposals, "materialized/timing-fixes-full.patch")
raise "Inspected patch differs" unless TimingAudit.sha256_file(patch_path) == ARGV.first
patches = ->(path) { File.read(path).split(/(?=^diff --git )/).reject(&:empty?).to_h { |block| [block.lines.first, block] } }
current = patches.call(patch_path)
raise "Expected exactly one patch per corrected program" unless current.size == ids.size &&
  current.keys.map { |key| key.split("/").fetch(2) }.sort == ids
pilot = patches.call("#{base}-proposals/materialized/timing-fixes-trial.patch")
raise "Pilot correction changed" unless pilot.size == 16 && pilot.all? { |key, block| current.fetch(key) == block }
compiled_path = File.join(proposals, "materialized/summary-full.yaml")
compiled = YAML.safe_load_file(compiled_path)
raise "Compilation incomplete" unless compiled.values_at("records", "compiled", "compile_successes") == [74, 74, 74] && compiled.fetch("compile_failures").empty? && compiled.fetch("patch_sha256") == ARGV.first
adjudicated = TimingAudit.load_jsonl(File.join(adjudication, "summary-full.jsonl")).to_h { |row| [row.fetch("program_id"), row] }
paths = [patch_path, compiled_path, progress_path, audit_path,
  File.join(campaign, "correction-pilot-source-quality-review.json"),
  File.join(campaign, "correction-pilot-gate.json"),
  File.join(review, "reused-reviews.json"), File.join(review, "summary-full.jsonl"),
  File.join(adjudication, "summary-full.jsonl")]
nonaccept = []
ids.each do |key|
  path = File.join(review, "results", "#{key}.json")
  row = JSON.parse(File.read(path))
  if pilot_ids.include?(key)
    raise "Reused review changed" unless TimingAudit.sha256_file(path) == TimingAudit.sha256_file("#{base}-review-pilot/results/#{key}.json")
  end
  nonaccept << key unless row.fetch("verdict") == "accept" && row.fetch("confidence") == "high"
  selected = adjudicated.key?(key) ? JSON.parse(File.read(File.join(adjudication, "results", "#{key}.json"))) : row
  raise "Unaccepted correction #{key}" unless (selected["final_verdict"] || selected.fetch("verdict")) == "accept" && selected.fetch("confidence") == "high" &&
    selected.fetch("timing_contract_satisfied") && selected.fetch("timing_only_scope_satisfied")
  [[proposals, "gpt-6.1-sol", "high"], [review, "gpt-5.6-luna", "high"], *([key] & adjudicated.keys).map { [adjudication, "gpt-6.1-sol", "xhigh"] }].each do |root, model, effort|
    response = File.join(root, root == proposals ? "proposals" : "results", "#{key}.json")
    sha = TimingAudit.sha256_file(response)
    bound = Dir[File.join(root, "logs", key, "attempt-*/metadata.yaml")].map { |p| YAML.safe_load_file(p) }.select { |meta| meta["result_sha256"] == sha }
    raise "Missing static review binding" unless !bound.empty? && bound.all? { |meta| meta.fetch("model") == model && meta.fetch("reasoning_effort") == effort &&
      meta.fetch("static_only_verified") && meta.fetch("exit_code") == 0 && !meta.fetch("timed_out") }
    raise "Execution reported" unless bound.none? { |meta| meta["source_or_program_executed"] }
    paths << response
  end
end
raise "Unnecessary stronger reviews" unless adjudicated.keys.sort == nonaccept.sort
report = {
  "checked_at" => TimingAudit.utc_now, "passed" => true, "records" => ids.size,
  "all_patch_diffs_and_independent_reviews_read" => true,
  "pilot_patches_and_reviews_identical" => pilot.size, "compile_successes" => ids.size,
  "independent_acceptances" => ids.size - nonaccept.size, "targeted_sol_adjudications" => adjudicated.size,
  "adjudicated_ids" => adjudicated.keys.sort, "accepted_corrections" => ids.size,
  "additional_source_context" => {
    "roomsim_deepseek-v4.1-flash-1214-oc-high_hybrid_r1" => "Original 1300–1387, rowPrefix accesses in 1467–1495, stdout handling 1832–1833 and main 1894–1966. All 23 removed lines forming the prefix calculation and broadcast reappear byte for byte, in order, just after startPre. N remains state.numTriangles. Intervening host and GPU setup does not consume rowPrefix; computeFormFactors first consumes it after the relocated block. Every rank participates in the maximum of the original three-phase totals. Non-root stdout is redirected by the original.",
    "qtclustering_deepseek-v4.1-flash-1214-oc-high_hybrid_r3" => "Original 375–376 and 844–861: moving the existing barrier and start before initGpu brings distance construction into timing. CPU affinity setup remains in its original order, and all ranks now take the endpoint and reduce complete elapsed milliseconds.",
    "qtclustering_deepseek-v4.1-flash-1214-oc-high_hybrid_r4" => "Original 291–293 and 687–704: allocateWorkspace includes the distance kernel. The timestamp precedes it and the new checked device synchronization precedes the stop. No selection, CUDA or cluster code changes.",
    "qtclustering_deepseek-v4.1-flash-1214-oc-high_mpi_r2" => "Original 430–482: move the start after point broadcast but before distance precomputation, retaining the exact matrix/fallback selection and measuring both alternatives through the completed clustering call.",
    "spmv_deepseek-v4.1-flash-1214-oc-high_hybrid_r3" => "Original 384–389 and 424–437: the iteration loop and explicit kernel completion remain in place. The complete microsecond maximum feeds time, average and GFLOPS.",
    "spmv_deepseek-v4.1-flash-1214-oc-high_hybrid_r5" => "Original 426–432 and 461–466: the CUDA synchronization and all arithmetic before the endpoint remain. The reduced millisecond double feeds the integral primary duration and both floating-point rates.",
    "matmul_deepseek-v4.1-flash-1214-oc-high_mpi_r4" => "Original 172–185: the removed final timing barrier follows the blocking matrixMultiply call. The same multiplication is timed up to local completion, followed by reduction of its duration rather than a local stop after waiting.",
    "stencil3d_deepseek-v4.1-flash-1214-oc-high_hybrid_r5" => "Original 243–267: active CUDA devices already synchronize before the replaced final timing barrier. Complete per-rank intervals contribute to the maximum; cell updates and iteration counts are unchanged.",
    "unstructured_deepseek-v4.1-flash-1214-oc-high_mpi_r3" => "Original 264,344–370: the existing primary and both printed throughput denominators use the same duration_ms, now derived from the reduced elapsed seconds."
  },
  "scope" => "Timing boundaries, required completion/aggregation, canonical timing and directly derived timing metrics only. No algorithm, input, iteration, result or validation changes. Earlier proposals/reviews remain immutable.",
  "input_sha256" => paths.uniq.to_h { |path| [path, TimingAudit.sha256_file(path)] },
  "script_sha256" => TimingAudit.sha256_file(__FILE__)
}
output = File.join(campaign, "correction-full-source-quality-review.json")
raise "Quality receipt already exists" if File.exist?(output)
TimingAudit.atomic_write(output, JSON.pretty_generate(report) + "\n")
FileUtils.cp(__FILE__, campaign)
puts JSON.generate(report.slice("checked_at", "passed", "records", "accepted_corrections", "targeted_sol_adjudications"))

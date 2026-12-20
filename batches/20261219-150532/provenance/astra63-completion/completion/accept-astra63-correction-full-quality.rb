# frozen_string_literal: true
require "/SSD-local/llm-eval-reproducible/evaluation/gpt63-astra-medium-20261220-20261220-2270066-s9ssnr/observer-pipeline-v3/tools/timing_audit/lib/timing_fix"
require "/SSD-local/llm-eval-reproducible/evaluation/gpt63-astra-medium-20261220-20261220-2270066-s9ssnr/observer-pipeline-v3/tools/timing_audit/lib/timing_fix_review"
require "/SSD-local/llm-eval-reproducible/evaluation/gpt63-astra-medium-20261220-20261220-2270066-s9ssnr/observer-pipeline-v3/tools/timing_audit/lib/timing_fix_adjudication"

raise "Provide the independently inspected final patch SHA256" unless ARGV.size == 1 && ARGV.first.match?(/\A[0-9a-f]{64}\z/)
campaign = "/home/petert/llm_para_campaigns/20261219-150532-gpt63-astra-medium/evaluation"
base = "/home/petert/llm_timing_fixes/20261220-gpt63-astra-medium"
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
raise "Correction coverage differs" unless ids.size == 18 && ids == correction_ids && (pilot_ids - ids).empty?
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
raise "Compilation incomplete" unless compiled.values_at("records", "compiled", "compile_successes") == [18, 18, 18] && compiled.fetch("compile_failures").empty? && compiled.fetch("patch_sha256") == ARGV.first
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
  "roomsim_gpt-6.3-astra-medium_hybrid_r2" => "Original 975–1027: the corrected total covers all ranks from start through the final gathered distances. The CUDA sync, copies, MPI gather, output and validation remain in place. MPI_MAX precedes host staging cleanup and non-root return.",
  "roomsim_gpt-6.3-astra-medium_mpi_r1" => "Original 894–919: reduce the complete interval through precompute, simulation and distances. The validation-only sum of nonzero entries is unchanged. The primary total and its directly derived rates use the reduced interval."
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

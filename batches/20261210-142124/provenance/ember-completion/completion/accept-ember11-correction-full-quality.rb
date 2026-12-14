# frozen_string_literal: true
require "/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q/observer-pipeline-v2/tools/timing_audit/lib/timing_fix"
require "/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q/observer-pipeline-v2/tools/timing_audit/lib/timing_fix_review"
require "/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q/observer-pipeline-v2/tools/timing_audit/lib/timing_fix_adjudication"

raise "Provide the independently inspected final patch SHA256" unless ARGV.size == 1 && ARGV.first.match?(/\A[0-9a-f]{64}\z/)
campaign = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation"
base = "/home/petert/llm_timing_fixes/20261213-muse-ember11-opencode-medium"
proposals, review, adjudication = ["#{base}-proposals-revision1", "#{base}-review-revision1", "#{base}-review-revision1-sol61"]
id = "cahn-hilliard_muse-ember-1.1-oc-medium_mpi_r3"
revision_path = File.join(campaign, "correction-revision-1.json")
revision = JSON.parse(File.read(revision_path))
raise "Revision incomplete" unless revision.fetch("passed") && revision.fetch("unresolved_ids").empty? &&
  revision.fetch("unchanged_proposals") == 67 && revision.fetch("reused_independent_reviews") == 67 && revision.fetch("prior_evidence_unchanged")
TimingFix::ProposalVerifier.new(proposals, "full").run
TimingFixReview::Verifier.new(review, "full").run
TimingFixAdjudication::Verifier.new(adjudication, "full").run
ids = TimingAudit.load_jsonl(File.join(proposals, "inventory.jsonl")).map { |row| row.fetch("id") }.sort
raise "Correction coverage differs" unless ids.size == 68 && ids == TimingAudit.load_jsonl(File.join("#{base}-proposals", "inventory.jsonl")).map { |row| row.fetch("id") }.sort
patch_path = File.join(proposals, "materialized/timing-fixes-full.patch")
raise "Inspected patch differs" unless TimingAudit.sha256_file(patch_path) == ARGV.first
patches = ->(path) { File.read(path).split(/(?=^diff --git )/).reject(&:empty?).to_h { |block| [block.lines.first, block] } }
current = patches.call(patch_path)
old = patches.call("#{base}-proposals/materialized/timing-fixes-full.patch")
raise "Patch path set changed" unless current.keys == old.keys
changed = current.keys.select { |key| current.fetch(key) != old.fetch(key) }
raise "More than the flagged correction changed" unless changed.size == 1 && changed.first.include?("/#{id}/")
pilot = patches.call("#{base}-proposals/materialized/timing-fixes-trial.patch")
raise "Pilot correction changed" unless pilot.size == 16 && pilot.all? { |key, block| current.fetch(key) == block }
compiled_path = File.join(proposals, "materialized/summary-full.yaml")
compiled = YAML.safe_load_file(compiled_path)
raise "Compilation incomplete" unless compiled.values_at("records", "compiled", "compile_successes") == [68, 68, 68] && compiled.fetch("compile_failures").empty? && compiled.fetch("patch_sha256") == ARGV.first
adjudicated = TimingAudit.load_jsonl(File.join(adjudication, "summary-full.jsonl")).to_h { |row| [row.fetch("program_id"), row] }
paths = [patch_path, compiled_path, revision_path,
  File.join(campaign, "correction-full-operator-scope-review.json"),
  File.join(campaign, "correction-pilot-source-quality-review.json"),
  File.join(campaign, "correction-pilot-gate.json"),
  File.join(review, "reused-reviews.json"), File.join(review, "summary-full.jsonl"),
  File.join(adjudication, "summary-full.jsonl")]
nonaccept = []
ids.each do |key|
  path = File.join(review, "results", "#{key}.json")
  row = JSON.parse(File.read(path))
  if key != id
    raise "Reused review changed" unless TimingAudit.sha256_file(path) == TimingAudit.sha256_file("#{base}-review/results/#{key}.json")
  end
  nonaccept << key unless row.fetch("verdict") == "accept" && row.fetch("confidence") == "high"
  selected = adjudicated.key?(key) ? JSON.parse(File.read(File.join(adjudication, "results", "#{key}.json"))) : row
  raise "Unaccepted correction #{key}" unless (selected["final_verdict"] || selected.fetch("verdict")) == "accept" && selected.fetch("confidence") == "high" &&
    selected.fetch("timing_contract_satisfied") && selected.fetch("timing_only_scope_satisfied")
  [[review, "gpt-5.6-luna", "high"], *([key] & adjudicated.keys).map { [adjudication, "gpt-6.1-sol", "xhigh"] }].each do |root, model, effort|
    response = File.join(root, "results", "#{key}.json")
    sha = TimingAudit.sha256_file(response)
    bound = Dir[File.join(root, "logs", key, "attempt-*/metadata.yaml")].map { |p| YAML.safe_load_file(p) }.select { |meta| meta["result_sha256"] == sha }
    raise "Missing static review binding" unless !bound.empty? && bound.all? { |meta| meta.fetch("model") == model && meta.fetch("reasoning_effort") == effort &&
      meta.fetch("static_only_verified") && meta.fetch("exit_code") == 0 && !meta.fetch("timed_out") }
    paths << response
  end
end
raise "Unnecessary stronger reviews" unless adjudicated.keys.sort == nonaccept.sort
report = {
  "checked_at" => TimingAudit.utc_now, "passed" => true, "records" => 68,
  "all_patch_diffs_and_independent_reviews_read" => true,
  "pilot_patches_and_reviews_identical" => 16, "compile_successes" => 68,
  "initial_independent_acceptances" => 67, "initial_targeted_sol_adjudications" => 1,
  "revision_reused_independent_reviews" => 67, "revision_new_independent_reviews" => 1,
  "revision_targeted_sol_adjudications" => adjudicated.size,
  "revised_id" => id, "accepted_corrections" => 68,
  "additional_source_context" => {
    "roomsim_muse-ember-1.1-oc-medium_hybrid_r5" => "Original initialization563-635, initGpu701-755, computeFormFactors924-964 and main1255-1340 inspected. Unchanged RNG-offset preparation moves after startPre; its sole consumer is computeFormFactors afterward, and intervening GPU setup does not use it. The complete elapsed total includes GPU completion and the final distance gather.",
    "cahn-hilliard_muse-ember-1.1-oc-medium_mpi_r1" => "Original duration and both throughput output paths checked: existing throughput uses durationMs, now derived from maxElapsedSeconds; no analogous leftover local denominator.",
    "unstructured_muse-ember-1.1-oc-medium_mpi_r3" => "Original484-515 inspected: primary duration and all derived metrics use the corrected duration_ms.",
    "black-scholes_muse-ember-1.1-oc-medium_hybrid_r1" => "Original187-207 and345-432 inspected. generateLocalOptionsSoA constructs input parameters only; pricing kernel/transfers and both stream completions remain timed. Targeted Sol adjudication resolves Luna input-generation confusion without widening the numerical workload."
  },
  "scope" => "Timing boundaries, required completion/aggregation, canonical timing and directly derived timing metrics only. No algorithm, input, iteration, result or validation changes. Earlier proposals/reviews remain immutable.",
  "input_sha256" => paths.uniq.to_h { |path| [path, TimingAudit.sha256_file(path)] },
  "script_sha256" => TimingAudit.sha256_file(__FILE__)
}
output = File.join(campaign, "correction-full-source-quality-review.json")
raise "Quality receipt already exists" if File.exist?(output)
TimingAudit.atomic_write(output, JSON.pretty_generate(report) + "\n")
FileUtils.cp(__FILE__, campaign)
puts JSON.generate(report.slice("checked_at", "passed", "records", "accepted_corrections", "revision_targeted_sol_adjudications"))

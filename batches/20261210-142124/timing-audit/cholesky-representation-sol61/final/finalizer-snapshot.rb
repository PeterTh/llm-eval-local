# frozen_string_literal: true

require "json"
config_path = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation/campaign.json"
config = JSON.parse(File.read(config_path))
require File.join(config.fetch("frozen_pipeline_checkout"), "tools/timing_audit/lib/timing_audit")
campaign = File.dirname(config_path)
primary = "/home/petert/llm_timing_audit/20261213-muse-ember11-opencode-medium"
root = primary + "-cholesky-representation-sol61"
id = "cholesky_muse-ember-1.1-oc-medium_hybrid_r3"
inspection_path = File.join(campaign, "audit-completion-before-quality-finalization.json")
report = JSON.parse(File.read(inspection_path))
raise "Unexpected unresolved selection" unless report.fetch("unresolved").map { |r| r.fetch("program_id") } == [id]
report.fetch("input_sha256").each do |path, sha|
  raise "Earlier audit changed: #{path}" unless TimingAudit.sha256_file(path) == sha
end
manifest_path = File.join(root, "manifest.yaml")
manifest = YAML.safe_load_file(manifest_path)
binding = manifest.fetch("representation_reconciliation")
binding.fetch("input_sha256").each do |path, sha|
  raise "Representation context changed: #{path}" unless TimingAudit.sha256_file(path) == sha
end
raise "Wrong review identity" unless binding.fetch("model") == "gpt-6.1-sol" && binding.fetch("effort") == "xhigh" && binding.fetch("blind_to_target_verdicts")
TimingAudit::AuditRunner.new(output_dir: root, scope: "full", jobs: 1, model: "gpt-6.1-sol", effort: "xhigh")
TimingAudit::AuditVerifier.new(root, "full").run
result_path = File.join(root, "results", id + ".json")
result = JSON.parse(File.read(result_path))
raise "Representation question remains unresolved" unless result.fetch("verdict") == "valid" && result.fetch("confidence") == "high" && result.fetch("issue_categories") == ["none"]
accepted = Dir[File.join(root, "logs", id, "attempt-*/metadata.yaml")].map { |path| YAML.safe_load_file(path) }
  .select { |row| row["result_sha256"] == TimingAudit.sha256_file(result_path) }
raise "Unbound review response" unless !accepted.empty? && accepted.all? { |row|
  row.fetch("model") == "gpt-6.1-sol" && row.fetch("reasoning_effort") == "xhigh" && row.fetch("static_only_verified") }
streams = Dir[File.join(root, "logs/**/events.jsonl")]
streams.each { |path| TimingAudit.verify_static_events!(path) }
prior_path = File.join(primary, "final/decisions.jsonl")
prior = TimingAudit.load_jsonl(prior_path).find { |row| row.fetch("program_id") == id }
inventory = TimingAudit.load_jsonl(File.join(root, "inventory.jsonl"))
raise "Targeted source differs" unless inventory.size == 1 && inventory.first.fetch("id") == id && inventory.first.fetch("source_digest") == prior.fetch("source_digest")
record = inventory.first
source_file = record.fetch("source_files").find { |file| file.fetch("path") == "cholesky/cholesky.cpp" }
source_path = File.join(config.fetch("isolated_source_checkout"), source_file.fetch("git_path"))
raise "Checked target source changed" unless TimingAudit.sha256_file(source_path) == source_file.fetch("sha256")
decision = prior.merge(
  "supplemental_verdict" => "valid",
  "supplemental_reason" => "Source-verified published compute-only Cholesky precedent and complete implicit-zero triangular representation",
  "final_verdict" => "valid", "final_confidence" => "high", "final_issue_categories" => ["none"],
  "decision_basis" => "sol_6_1_source_grounded_representation_reconciliation",
  "timing_fix_required" => false, "timing_review_required" => false
).merge(result.slice("timing_only_fix_possible", "minimal_fix", "timed_region", "semantic_equivalence_basis", "notes", "evidence"))
final = File.join(root, "final")
raise "Targeted overlay already finalized" if File.exist?(final)
TimingAudit.atomic_write(File.join(final, "decisions.jsonl"), TimingAudit.dump_jsonl([decision]))
TimingAudit.atomic_write(File.join(final, "correction-ids.txt"), "")
TimingAudit.atomic_write(File.join(final, "review-ids.txt"), "")
metadata = {
  "created_at" => TimingAudit.utc_now, "records" => 1, "final_verdict_counts" => { "valid" => 1 },
  "roots" => { "primary" => primary, "priority_review" => primary + "-priority", "adjudication" => root },
  "source_commit" => manifest.fetch("generated_source").fetch("commit"),
  "manifest_sha256" => TimingAudit.sha256_file(manifest_path), "response_sha256" => TimingAudit.sha256_file(result_path),
  "decisions_sha256" => TimingAudit.sha256_file(File.join(final, "decisions.jsonl")),
  "prior_decisions_sha256" => TimingAudit.sha256_file(prior_path), "original_reviews_unchanged" => true,
  "finalizer_sha256" => TimingAudit.sha256_file(__FILE__),
  "source_quality_check" => "Primary operator read target source 320-675 plus lower-only factor/solve kernels109-130 and214-234, and verified the historical event-stop/download/zeroing boundary. The completed lower factor is unchanged by output-only zero materialization. No missing numerical factor entries or new policy exception was identified.",
  "policy" => "Same-source targeted review overlays the retained non-timing-fixable concern. No program, validation result, benchmark settings or historical result changed."
}
TimingAudit.atomic_write(File.join(final, "metadata.yaml"), YAML.dump(metadata))
FileUtils.cp(__FILE__, File.join(final, "finalizer-snapshot.rb"))
roots = report.fetch("decision_roots") + [root]
resolved = {}
roots.each do |audit|
  TimingAudit.load_jsonl(File.join(audit, "final/decisions.jsonl")).each do |row|
    old = resolved[row.fetch("program_id")]
    raise "Different source in overlay" if old && old.fetch("source_digest") != row.fetch("source_digest")
    resolved[row.fetch("program_id")] = row
  end
end
unresolved = resolved.values.select { |row| row.fetch("final_verdict") == "ambiguous" || row.fetch("final_confidence") != "high" ||
  (row.fetch("final_verdict") == "invalid" && !row.fetch("timing_only_fix_possible")) }
raise "Unexpected resolved inventory" unless resolved.size == 115 && unresolved.empty?
report["decision_roots"] = roots
report["unresolved"] = unresolved
report["verdicts"] = resolved.values.map { |row| row.fetch("final_verdict") }.tally
report["corrections_by_benchmark"] = resolved.values.select { |row| row.fetch("final_verdict") == "invalid" }.group_by { |row| row.fetch("benchmark") }.transform_values(&:size)
report["source_grounded_resolutions"] = [{ "program_id" => id, "prior_verdict" => "invalid", "resolved_verdict" => "valid",
  "review_root" => root, "source_quality_check" => metadata.fetch("source_quality_check"),
  "interpretation" => "Complete numerical lower factor is timed; dense upper-zero representation is materialized only for output/validation. Retain this distinction without modifying the program." }]
report["reviews"] << { "root" => root, "model" => "gpt-6.1-sol", "effort" => "xhigh", "responses" => 1,
  "retained_attempts" => streams.size, "prohibited_tool_events" => 0, "manifest_sha256" => TimingAudit.sha256_file(manifest_path) }
[inspection_path, manifest_path, result_path, File.join(final, "metadata.yaml"), File.join(final, "decisions.jsonl"), source_path].each do |path|
  report.fetch("input_sha256")[path] = TimingAudit.sha256_file(path)
end
report["input_sha256"].merge!(binding.fetch("input_sha256"))
report["checked_at"] = TimingAudit.utc_now
report["passed"] = false
report["decision"] = "Representation concern resolved; preserve the original inspection. Seal the combined inventory only after the remaining mandatory pilot-followup bindings pass."
output = File.join(campaign, "audit-completion-after-representation-review.json")
raise "Post-reconciliation report already exists" if File.exist?(output)
TimingAudit.atomic_write(output, JSON.pretty_generate(report) + "\n")
FileUtils.cp(__FILE__, campaign)
puts JSON.pretty_generate(report.slice("checked_at", "integrity_checks_passed", "unique_programs", "verdicts", "unresolved", "source_grounded_resolutions"))

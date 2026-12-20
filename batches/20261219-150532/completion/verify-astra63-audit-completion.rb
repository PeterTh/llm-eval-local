# frozen_string_literal: true

config_path = "/home/petert/llm_para_campaigns/20261219-150532-gpt63-astra-medium/evaluation/campaign.json"
require "json"
config = JSON.parse(File.read(config_path))
require File.join(config.fetch("frozen_pipeline_checkout"), "tools/timing_audit/lib/timing_audit")
require File.join(config.fetch("frozen_pipeline_checkout"), "lib/local_evaluation")
campaign = File.dirname(config_path)
primary = "/home/petert/llm_timing_audit/20261220-gpt63-astra-medium"
policy_path = File.join(campaign, "review-policy.json")
policy = JSON.parse(File.read(policy_path))
raise "Wrong review policy" unless policy.fetch("policy") == "luna_first_uncertainty_or_disagreement_v1"
policy.fetch("retained_results").merge(policy.fetch("method_files")).each do |path, sha|
  raise "Pinned review evidence changed: #{path}" unless TimingAudit.sha256_file(path) == sha
end
progress = JSON.parse(File.read(File.join(campaign, "audit-full-progress.json")))
raise "Review not completed" unless progress.fetch("phase") == "awaiting_correction_review"
qt_plan_path = File.join(primary + "-qtclustering-sol61", "adjudication-plan-full.json")
qt_plan = JSON.parse(File.read(qt_plan_path))
raise "QT review policy differs" unless qt_plan.fetch("policy") == policy.fetch("policy")
models = {
  primary => ["gpt-5.6-luna", "high"], "#{primary}-priority" => ["gpt-5.6-luna", "high"],
  "#{primary}-sol61" => ["gpt-6.1-sol", "xhigh"], "#{primary}-qtclustering" => ["gpt-5.6-luna", "high"],
  "#{primary}-qtclustering-sol61" => ["gpt-6.1-sol", "xhigh"]
}
reports = models.map do |root, (model, effort)|
  TimingAudit::AuditRunner.new(output_dir: root, scope: "full", jobs: 1, model: model, effort: effort)
  verifier = TimingAudit::AuditVerifier.new(root, "full")
  ids = TimingAudit.load_jsonl(File.join(root, "inventory.jsonl")).map { |r| r.fetch("id") }.sort
  if root == "#{primary}-qtclustering-sol61"
    # QT retains the complete immutable inventory but invokes only the selected
    # uncertain subset; do not turn an empty escalation set into blanket review.
    selection_path = File.join(root, "adjudication-selection.jsonl")
    raise "QT selection binding differs" unless TimingAudit.sha256_file(selection_path) == qt_plan.fetch("selection_sha256")
    selected = TimingAudit.load_jsonl(selection_path).map { |r| r.fetch("program_id") }
    raise "QT selection outside inventory" unless (selected - ids).empty?
    ids = (selected | qt_plan.fetch("retained_results").keys).sort
  end
  paths = Dir[File.join(root, "results/*.json")].sort
  raise "Incomplete/extra review responses: #{root}" unless paths.map { |p| File.basename(p, ".json") }.sort == ids
  paths.each do |path|
    response = JSON.parse(File.read(path))
    id = response.fetch("program_id")
    verifier.verify_result!(id, response)
    accepted = Dir[File.join(root, "logs", id, "attempt-*/metadata.yaml")].filter_map do |metadata_path|
      row = YAML.safe_load_file(metadata_path)
      row if row["result_sha256"] == TimingAudit.sha256_file(path)
    end
    raise "Unbound review: #{id}" if accepted.empty?
    raise "Wrong model/effort/static policy: #{id}" unless accepted.all? { |r|
      r.fetch("model") == model && r.fetch("reasoning_effort") == effort && r.fetch("static_only_verified") == true
    }
  end
  streams = Dir[File.join(root, "logs/**/events.jsonl")]
  streams.each { |path| TimingAudit.verify_static_events!(path) }
  { "root" => root, "model" => model, "effort" => effort, "responses" => paths.size,
    "retained_attempts" => streams.size, "prohibited_tool_events" => 0,
    "manifest_sha256" => TimingAudit.sha256_file(File.join(root, "manifest.yaml")) }
end
inputs = { policy_path => TimingAudit.sha256_file(policy_path), qt_plan_path => TimingAudit.sha256_file(qt_plan_path) }
decisions = {}
overlap_changes = []
decision_roots = [primary, "#{primary}-qtclustering"]
decision_roots.each do |root|
  path = File.join(root, "final/decisions.jsonl")
  inputs[path] = TimingAudit.sha256_file(path)
  TimingAudit.load_jsonl(path).each do |row|
    id = row.fetch("program_id")
    if decisions.key?(id)
      prior = decisions.fetch(id)
      raise "Same-ID source digest mismatch: #{id}" unless prior.fetch("source_digest") == row.fetch("source_digest")
      if prior.fetch("final_verdict") != row.fetch("final_verdict")
        overlap_changes << { "program_id" => id, "primary_verdict" => prior.fetch("final_verdict"),
          "boundary_verdict" => row.fetch("final_verdict"), "primary_categories" => prior.fetch("final_issue_categories"),
          "boundary_categories" => row.fetch("final_issue_categories"), "boundary_basis" => row.fetch("decision_basis") }
      end
    end
    decisions[id] = row
  end
end
validation = config.fetch("validation_run")
completion_path = File.join(validation, "validation-completion-review.json")
completion = JSON.parse(File.read(completion_path))
raise "Native validation changed" unless completion.fetch("validation_results_sha256") ==
  TimingAudit.sha256_file(File.join(validation, "validation/all_validation_results.yaml"))
native = LocalEvaluation::ValidationPipeline.new(run_dir: validation).send(:load_results)
expected = native.values.select { |r| r.output_comparison && (%w[mpi hybrid].include?(r.par_type) || r.benchmark == "qtclustering") }.map(&:id_string).sort
raise "Combined audit coverage differs" unless decisions.keys.sort == expected
quality_path = File.join(campaign, "pilot-source-quality-review.json")
quality = JSON.parse(File.read(quality_path))
followups = quality.fetch("mandatory_followup_ids").map do |id|
  first = JSON.parse(File.read(File.join(primary, "results", id + ".json")))
  raise "Unexpected pilot follow-up" unless id == "spmv_gpt-6.3-astra-medium_mpi_r2"
  # This selected pilot was valid with explicit MPI_MAX. Its stated follow-up is the
  # separately bound source + compiled work-count review, not a 2nd timing verdict.
  raise "Unexpected first verdict" unless first.values_at("verdict","confidence") == ["valid","high"]
  independent_path = File.join(campaign, "spmv-review/spmv-work-count-full/reviews", id + ".json")
  second = JSON.parse(File.read(independent_path))
  raise "SpMV work-count follow-up missing" unless second.values_at("id","finding","reviewer_model","benchmark_runs","program_executions","program_changes","compilation") ==
    [id,"no_work_count_omission_identified","gpt-6-luna",0,0,0,0] && second.fetch("primary_quality_check").fetch("passed")
  inputs[independent_path] = TimingAudit.sha256_file(independent_path)
  final = decisions.fetch(id)
  { "program_id" => id, "first_verdict" => first.fetch("verdict"), "independent_work_count_finding" => second.fetch("finding"),
    "final_verdict" => final.fetch("final_verdict"), "decision_basis" => final.fetch("decision_basis"),
    "needs_source_grounded_completion_check" => true }
end
unresolved = decisions.values.select { |r| r.fetch("final_verdict") == "ambiguous" || r.fetch("final_confidence") != "high" ||
  (r.fetch("final_verdict") == "invalid" && !r.fetch("timing_only_fix_possible")) }
inputs[completion_path] = TimingAudit.sha256_file(completion_path)
inputs[quality_path] = TimingAudit.sha256_file(quality_path)
report = {
  "checked_at" => TimingAudit.utc_now, "passed" => false,
  "integrity_checks_passed" => true, "decision_roots" => decision_roots,
  "unique_programs" => decisions.size, "reviews" => reports, "input_sha256" => inputs,
  "verdicts" => decisions.values.map { |r| r.fetch("final_verdict") }.tally,
  "corrections_by_benchmark" => decisions.values.select { |r| r.fetch("final_verdict") == "invalid" }.group_by { |r| r.fetch("benchmark") }.transform_values(&:size),
  "unresolved" => unresolved, "overlay_verdict_changes" => overlap_changes,
  "pilot_mandatory_followups" => followups, "source_only" => true,
  "qt_review_policy" => qt_plan.fetch("policy"),
  "decision" => "Integrity report only. Read the required compiled work-count followup and resolve any source-grounded disagreement, ambiguity or cross-audit verdict difference before sealing an accepted correction inventory."
}
output = File.join(campaign, "audit-completion-before-quality-finalization.json")
raise "Completion inspection already exists" if File.exist?(output)
TimingAudit.atomic_write(output, JSON.pretty_generate(report) + "\n")
FileUtils.cp(__FILE__, campaign)
puts JSON.pretty_generate(report)

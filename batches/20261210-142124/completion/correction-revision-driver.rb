# frozen_string_literal: true
$stdout.sync = true
require "/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q/observer-pipeline-v2/tools/timing_audit/lib/timing_fix_revision"
require "/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q/observer-pipeline-v2/tools/timing_audit/lib/timing_fix_materializer"
require "/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q/observer-pipeline-v2/tools/timing_audit/lib/timing_fix_adjudication"
require "/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q/observer-pipeline-v2/tools/timing_audit/bin/timing_fix_review_reuse"

campaign = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation"
base = "/home/petert/llm_timing_fixes/20261213-muse-ember11-opencode-medium"
old = { "proposals" => "#{base}-proposals", "review" => "#{base}-review", "adjudication" => "#{base}-review-sol61" }
current = { "proposals" => "#{base}-proposals-revision1", "review" => "#{base}-review-revision1", "adjudication" => "#{base}-review-revision1-sol61" }
id = "cahn-hilliard_muse-ember-1.1-oc-medium_mpi_r3"
phase = "verify_prior_evidence"
checkpoint = lambda do |extra = {}|
  TimingAudit.atomic_write(File.join(campaign, "correction-revision-progress.json"), JSON.pretty_generate({
    "updated_at" => TimingAudit.utc_now, "pid" => Process.pid, "phase" => phase,
    "driver_sha256" => TimingAudit.sha256_file(__FILE__)
  }.merge(extra)) + "\n")
end
begin
  checkpoint.call
  raise "Revision already exists" if current.values.any? { |root| File.exist?(root) }
  progress = JSON.parse(File.read(File.join(campaign, "correction-full-progress.json")))
  raise "Full review not finished" unless progress.fetch("phase") == "awaiting_correction_commit_review" && progress.fetch("unresolved_ids").empty?
  TimingFix::ProposalVerifier.new(old.fetch("proposals"), "full").run
  TimingFixReview::Verifier.new(old.fetch("review"), "full").run
  TimingFixAdjudication::Verifier.new(old.fetch("adjudication"), "full").run
  inventory = TimingAudit.load_jsonl(File.join(old.fetch("proposals"), "inventory.jsonl"))
  ids = inventory.map { |row| row.fetch("id") }.sort
  raise "Correction selection changed" unless ids.size == 68 && ids.include?(id)
  unchanged_ids = ids - [id]
  reviews = TimingAudit.load_jsonl(File.join(old.fetch("review"), "summary-full.jsonl")).to_h { |row| [row.fetch("program_id"), row] }
  adjudications = TimingAudit.load_jsonl(File.join(old.fetch("adjudication"), "summary-full.jsonl")).to_h { |row| [row.fetch("program_id"), row] }
  ids.each do |key|
    selected = adjudications[key] || reviews.fetch(key)
    raise "Unresolved previous correction #{key}" unless (selected["final_verdict"] || selected.fetch("verdict")) == "accept" && selected.fetch("confidence") == "high"
  end
  fingerprints = old.values.flat_map { |root| Dir[File.join(root, "**", "*")].select { |path| File.file?(path) } }.sort.to_h do |path|
    raise "Symlink in retained evidence" if File.symlink?(path)
    [path, TimingAudit.sha256_file(path)]
  end
  proposal_path = File.join(old.fetch("proposals"), "proposals", "#{id}.json")
  proposal = JSON.parse(File.read(proposal_path))
  raise "Unexpected old proposal" unless proposal.fetch("edits").size == 2 &&
    proposal.fetch("edits").first.fetch("new_text").include?("MPI_Reduce(&durationMs, &maxDurationMs, 1, MPI_LONG, MPI_MAX, 0, MPI_COMM_WORLD)") &&
    proposal.fetch("notes").include?("performance calculation remains unchanged")
  record = inventory.find { |row| row.fetch("id") == id }
  source = File.join(YAML.safe_load_file(File.join(old.fetch("proposals"), "manifest.yaml")).fetch("generated_source").fetch("root"),
    record.fetch("source_prefix"), "cahn-hilliard/cahn_hilliard.cpp")
  source_text = File.read(source)
  raise "Original throughput path changed" unless source_text.include?("const double seconds = std::chrono::duration<double>(end - start).count();") &&
    source_text.include?("double mcups = (seconds > 0.0) ? cellUpdates / seconds / 1e6 : 0.0;")
  scope = {
    "checked_at" => TimingAudit.utc_now, "status" => "one_proposal_requires_derived_timing_revision", "program_id" => id,
    "finding" => "The proposed MPI_MAX fixes the canonical millisecond duration, but seconds and the printed MCellUpdates/s remain rank-local. The initial Luna acceptance explicitly treats that throughput as outside the canonical label. Both the canonical timing and directly derived throughput must use the same maximum complete per-rank duration.",
    "required_revision" => "Reduce a sufficiently precise complete local duration with MPI_MAX; derive both the existing canonical millisecond output and existing throughput from that same reduced duration. Keep labels, computation, workload, result output and validation unchanged. Do not lose the original sub-millisecond precision of the throughput denominator.",
    "patch_sha256" => TimingAudit.sha256_file(File.join(old.fetch("proposals"), "materialized/timing-fixes-full.patch")),
    "prior_proposal_sha256" => TimingAudit.sha256_file(proposal_path),
    "source_sha256" => TimingAudit.sha256_file(source),
    "prior_review_sha256" => TimingAudit.sha256_file(File.join(old.fetch("review"), "results", "#{id}.json")),
    "non_timing_behavior_changed" => false, "program_executed" => false
  }
  scope_path = File.join(campaign, "correction-full-operator-scope-review.json")
  raise "Operator receipt already exists" if File.exist?(scope_path)
  TimingAudit.atomic_write(scope_path, JSON.pretty_generate(scope) + "\n")
  feedback = [{ "program_id" => id, "prior_proposal_sha256" => scope.fetch("prior_proposal_sha256"),
    "feedback" => scope.fetch("finding") + "\nRequired revision: " + scope.fetch("required_revision") }]
  feedback_path = File.join(campaign, "correction-revision-feedback.json")
  raise "Feedback already exists" if File.exist?(feedback_path)
  TimingAudit.atomic_write(feedback_path, JSON.pretty_generate(feedback) + "\n")
  FileUtils.cp_r(old.fetch("proposals"), current.fetch("proposals"))
  fingerprints.each do |path, sha|
    next unless path.start_with?(old.fetch("proposals") + "/")
    copied = current.fetch("proposals") + path.delete_prefix(old.fetch("proposals"))
    raise "Cloned evidence differs" unless TimingAudit.sha256_file(copied) == sha
  end
  phase = "revise_single_proposal"
  checkpoint.call
  TimingFixRevision::Runner.new(output_dir: current.fetch("proposals"), scope: "full", jobs: 1,
    model: "gpt-6.1-sol", effort: "high", feedback_path: feedback_path).run
  TimingFix::ProposalVerifier.new(current.fetch("proposals"), "full").run
  unchanged_ids.each do |key|
    relative = File.join("proposals", "#{key}.json")
    raise "Unrelated proposal changed" unless TimingAudit.sha256_file(File.join(old.fetch("proposals"), relative)) == TimingAudit.sha256_file(File.join(current.fetch("proposals"), relative))
  end
  phase = "compile_revised_sources"
  checkpoint.call
  TimingFixMaterializer.run(output_dir: current.fetch("proposals"), scope: "full", jobs: 4)
  phase = "reuse_unchanged_reviews"
  checkpoint.call
  TimingFixReview::InventoryBuilder.new(proposal_root: current.fetch("proposals"), output_dir: current.fetch("review"), scope: "full").run
  TimingFixReviewReuse.run(source: old.fetch("review"), destination: current.fetch("review"), model: "gpt-5.6-luna", effort: "high", only_ids: unchanged_ids)
  phase = "independent_revised_review"
  checkpoint.call
  TimingFixReview::Runner.new(output_dir: current.fetch("review"), scope: "full", jobs: 1, model: "gpt-5.6-luna", effort: "high").run
  phase = "targeted_revised_adjudication"
  checkpoint.call
  TimingFixAdjudication::InventoryBuilder.new(review_root: current.fetch("review"), output_dir: current.fetch("adjudication")).run
  TimingFixAdjudication::Runner.new(output_dir: current.fetch("adjudication"), scope: "full", jobs: 1, model: "gpt-6.1-sol", effort: "xhigh").run
  revised_reviews = TimingAudit.load_jsonl(File.join(current.fetch("review"), "summary-full.jsonl"))
  revised_adjudications = TimingAudit.load_jsonl(File.join(current.fetch("adjudication"), "summary-full.jsonl")).to_h { |row| [row.fetch("program_id"), row] }
  unresolved = revised_reviews.reject do |row|
    selected = revised_adjudications[row.fetch("program_id")] || row
    (selected["final_verdict"] || selected.fetch("verdict")) == "accept" && selected.fetch("confidence") == "high"
  end.map { |row| row.fetch("program_id") }
  fingerprints.each { |path, sha| raise "Prior evidence changed: #{path}" unless TimingAudit.sha256_file(path) == sha }
  raise "Revised review incomplete" unless revised_reviews.map { |row| row.fetch("program_id") }.sort == ids
  receipt = {
    "schema_version" => 1, "completed_at" => TimingAudit.utc_now, "passed" => unresolved.empty?,
    "program_id" => id, "prior_roots" => old, "evidence_roots" => current,
    "operator_scope_review_sha256" => TimingAudit.sha256_file(scope_path),
    "feedback_sha256" => TimingAudit.sha256_file(feedback_path),
    "revised_proposal_sha256" => TimingAudit.sha256_file(File.join(current.fetch("proposals"), "proposals", "#{id}.json")),
    "prior_evidence_files" => fingerprints.size, "prior_evidence_unchanged" => true,
    "prior_evidence_tree_sha256" => Digest::SHA256.hexdigest(JSON.generate(fingerprints)),
    "unchanged_proposals" => unchanged_ids.size, "reused_independent_reviews" => unchanged_ids.size,
    "new_independent_reviews" => 1, "new_adjudications" => revised_adjudications.size,
    "unresolved_ids" => unresolved, "accepted_corrections" => ids.size - unresolved.size,
    "reuse_receipt_sha256" => TimingAudit.sha256_file(File.join(current.fetch("review"), "reused-reviews.json")),
    "driver_sha256" => TimingAudit.sha256_file(__FILE__),
    "policy" => "Only the flagged Cahn-Hilliard timing proposal is revised and freshly reviewed. Other proposals and literal-prompt-bound Luna reviews are preserved verbatim. Only nonaccepting or uncertain reviews receive Sol adjudication; an existing such review needs fresh adjudication because its compiled-patch context changes. All prior evidence remains unchanged. Compilation is repeated; no generated program or scientific observation is executed."
  }
  TimingAudit.atomic_write(File.join(campaign, "correction-revision-1.json"), JSON.pretty_generate(receipt) + "\n")
  raise "Revised correction unresolved: #{unresolved.join(', ')}" unless unresolved.empty?
  phase = "awaiting_correction_commit_review"
  checkpoint.call("unresolved_ids" => [], "evidence_roots" => current, "accepted_corrections" => ids.size)
rescue Exception => error
  stopped_phase = phase
  phase = "stopped"
  checkpoint.call("stopped_phase" => stopped_phase, "error" => "#{error.class}: #{error.message}")
  raise
end

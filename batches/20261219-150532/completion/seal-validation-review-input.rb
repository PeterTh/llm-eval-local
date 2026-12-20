# frozen_string_literal: true

# Add the standard downstream provenance fields to the supervisor's completion
# report, retaining its exact original bytes. No scientific result is changed.
require "json"
require "fileutils"
require "digest"
require "open3"
require "time"

config_path = "/home/petert/llm_para_campaigns/20261219-150532-gpt63-astra-medium/evaluation/campaign.json"
config = JSON.parse(File.read(config_path))
campaign = File.dirname(config_path)
root = config.fetch("validation_run")
require File.join(config.fetch("frozen_pipeline_checkout"), "lib/local_evaluation")
require File.join(campaign, "astra63-evidence-mirror")
progress = JSON.parse(File.read(File.join(campaign, "validation-progress.json")))
raise "Validation not complete" unless progress.fetch("phase") == "awaiting_validation_review"
state, = Open3.capture2("systemctl", "--user", "show", config.fetch("validation_service"), "--property=ActiveState", "--value")
raise "Validation still active" if %w[active activating reloading].include?(state.strip)
output = File.join(campaign, "validation-review-input-seal.json")
raise "Already sealed" if File.exist?(output)
manifest = LocalEvaluation::Manifest.new(root)
manifest.verify_input_revisions!
pipeline = LocalEvaluation::ValidationPipeline.new(run_dir: root)
results = pipeline.send(:load_results)
raise "Validation coverage differs" unless results.keys.sort == manifest.runs.keys.sort && results.size == 220
results.each do |id, row|
  raise "Validation artifact changed: #{id}" unless pipeline.send(:validation_artifacts_intact?, id, manifest.runs.fetch(id), row)
end
errors = Dir[File.join(root, "validation/**/infrastructure_error.log")]
raise "Unresolved infrastructure errors" unless errors.empty?
paths = [root, campaign].map { |dir| File.join(dir, "validation-completion-review.json") }
bytes = File.binread(paths.first)
raise "Supervisor reports differ" unless paths.all? { |path| File.binread(path) == bytes }
report = JSON.parse(bytes)
raise "Completion counts differ" unless report.fetch("completed") == results.size && report.fetch("passed") == results.values.count(&:output_comparison)
result_path = File.join(root, "validation/all_validation_results.yaml")
extended = report.merge(
  "validation_results_sha256" => Digest::SHA256.file(result_path).hexdigest,
  "infrastructure_errors" => errors,
  "supervisor_completion_sha256" => Digest::SHA256.hexdigest(bytes),
  "downstream_provenance_fields_sealed_at" => Time.now.utc.iso8601)
paths.each do |path|
  original = path.sub(/\.json\z/, "-supervisor-original.json")
  raise "Original report archive already exists" if File.exist?(original)
  File.binwrite(original, bytes)
  LocalEvaluation.atomic_write(path, JSON.pretty_generate(extended) + "\n")
end
retention = File.join(campaign, "evidence-retention.json")
old_retention = File.join(campaign, "evidence-retention-before-review-seal.json")
raise "Mirror receipt archive already exists" if File.exist?(old_retention)
FileUtils.cp(retention, old_retention)
mirror = Astra63EvidenceMirror.new(root, config.fetch("evidence_mirror"))
mirror.sync
LocalEvaluation.atomic_write(retention, JSON.pretty_generate(mirror.verify) + "\n")
receipt = {
  "sealed_at" => Time.now.utc.iso8601, "completed" => results.size,
  "original_completion_sha256" => Digest::SHA256.hexdigest(bytes),
  "sealed_completion_sha256" => Digest::SHA256.file(paths.first).hexdigest,
  "validation_results_sha256" => extended.fetch("validation_results_sha256"),
  "scientific_results_changed" => false, "program_executions" => 0,
  "explanation" => "Retain the supervisor report unchanged as a separate original and add the standard native SpMV/timing-review completion provenance fields, verified from the completed validation artifacts."
}
File.write(output, JSON.pretty_generate(receipt) + "\n")
puts JSON.pretty_generate(receipt)

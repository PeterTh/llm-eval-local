# frozen_string_literal: true
$stdout.sync = true
require "json"
require "open3"
require "fileutils"
require "digest"
require "time"

ENV["PATH"] = "/home/petert/.local/bin:/usr/local/cuda/bin:/usr/local/bin:/usr/bin:/bin"
campaign = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation"
config_path = File.join(campaign, "campaign.json")
config = JSON.parse(File.read(config_path))
workspace = config.fetch("scratch_root")
original = config.fetch("validation_run")
successor = File.join(workspace, "validation-run-observer-v3")
old_pipeline = config.fetch("frozen_pipeline_checkout")
new_pipeline = File.join(workspace, "observer-pipeline-v3")
evidence = File.join(campaign, "corrected-observer-validation-reuse")
new_mirror = "/home/petert/llm_para_local_evaluation/20261213-muse-ember11-opencode-medium-validation-observer-v3"
commit = "b5a56770671ec141317ee6efc0ebc411cf5dec0a"
raise "Method successor already exists" if [successor, new_pipeline, evidence, new_mirror].any? { |path| File.exist?(path) }
raise "Unexpected predecessor" unless original == File.join(workspace, "validation-run-observer-v2")
raise "Generation account active" if system("pgrep", "-u", "llmtest", out: File::NULL)
old_review_path = File.join(original, "validation-completion-review.json")
old_review = JSON.parse(File.read(old_review_path))
raise "Original completion differs" unless old_review.values_at("completed", "passed") == [220, 211] && old_review.fetch("infrastructure_errors").empty?
old_integrity = <<~'RUBY'
  require File.join(ARGV.fetch(0), "lib/local_evaluation")
  root = ARGV.fetch(1)
  manifest = LocalEvaluation::Manifest.new(root)
  manifest.verify_input_revisions!
  pipeline = LocalEvaluation::ValidationPipeline.new(run_dir: root)
  results = pipeline.send(:load_results)
  results.each do |id, result|
    raise "Inconsistent prior artifacts: #{id}" unless pipeline.send(:validation_artifacts_intact?, id, manifest.runs.fetch(id), result)
  end
  puts JSON.generate("ids" => results.keys.sort, "passed" => results.values.count(&:output_comparison),
    "manifest_sha256" => LocalEvaluation.sha256_file(manifest.path),
    "results_sha256" => LocalEvaluation.sha256_file(File.join(root, "validation/all_validation_results.yaml")))
RUBY
stdout, stderr, status = Open3.capture3("/usr/bin/ruby", "-e", old_integrity, old_pipeline, original)
raise "Original validation integrity failed: #{stdout} #{stderr}" unless status.success?
old_check = JSON.parse(stdout)
raise "Original set differs" unless old_check.fetch("ids").size == 220 && old_check.fetch("passed") == 211 &&
  old_check.fetch("results_sha256") == old_review.fetch("validation_results_sha256")
capture = lambda do |*args|
  out, err, result = Open3.capture3(*args)
  raise "Command failed: #{args.first}: #{err}" unless result.success?
  out
end
repository = "/home/petert/llm_eval/experiment"
raise "Pinned method missing" unless capture.call("git", "-C", repository, "rev-parse", "HEAD").strip == commit
capture.call("git", "clone", "--shared", "--no-checkout", repository, new_pipeline)
capture.call("git", "-C", new_pipeline, "checkout", "--detach", commit)
require File.join(new_pipeline, "lib/local_evaluation")
pilot_path = File.join(campaign, "corrected-observer-pilot/pilot.json")
pilot = JSON.parse(File.read(pilot_path))
raise "Observer pilot differs" unless pilot.fetch("id") == "cholesky_muse-ember-1.1-oc-medium_mpi_r4" && pilot.dig("result", "passed") &&
  pilot.fetch("captured_rows") == 513 && pilot.fetch("elements") == 263169 && pilot.fetch("method_sha256") == ValidationAudit::NativeFullArray.methods
tests_path = File.join(campaign, "corrected-observer-host-regression-tests.log")
raise "Regression gate differs" unless File.read(tests_path).include?("557 runs, 3424 assertions, 0 failures, 0 errors, 0 skips")
run_lock = LocalEvaluation::RunLock.new(original)
host_lock = LocalEvaluation::HostPerformanceLock.new
begin
  before = LocalEvaluation::Manifest.new(original)
  after = LocalEvaluation::Manifest.create(experiments_root: before.data.fetch("experiments_root"), run_dir: successor, benchmarks_root: before.benchmarks_root)
  %w[experiments_root benchmarks_root experiment_repository benchmark_repository resource_profiles batches run_count runs].each do |key|
    raise "Unexpected input change: #{key}" unless before.data.fetch(key) == after.data.fetch(key)
  end
  %w[hostname ruby cmake cc_path cc cxx_path cxx nvcc_path nvcc mpi gpus].each do |key|
    raise "Toolchain changed: #{key}" unless before.data.fetch("environment").fetch(key) == after.data.fetch("environment").fetch(key)
  end
  old_files, new_files = [before, after].map { |manifest| manifest.data.fetch("pipeline_source").fetch("files") }
  changed = (old_files.keys | new_files.keys).select { |key| old_files[key] != new_files[key] }.sort
  expected = %w[tools/validation_audit/full_array_adapters.rb tools/validation_audit/native_full_array_validation.rb]
  raise "Unexpected method change: #{changed}" unless changed == expected
  raise "Method checkout not frozen" unless after.data.dig("script_repository", "commit") == commit && !after.data.dig("script_repository", "dirty")
  revisions = after.verify_input_revisions!
  FileUtils.mkdir_p(evidence, mode: 0700)
  FileUtils.cp(__FILE__, evidence)
  [tests_path, config_path, old_review_path].each { |path| FileUtils.cp(path, File.join(evidence, "prior-" + File.basename(path))) }
  hashes_for = lambda do |root|
    Dir[File.join(root, "**/*")].select { |path| File.file?(path) }.sort.to_h do |path|
      raise "Symlink in retained validation" if File.symlink?(path)
      [path.delete_prefix(root + "/"), LocalEvaluation.sha256_file(path)]
    end
  end
  FileUtils.mkdir_p(File.join(successor, "validation"))
  reference_hashes = hashes_for.call(File.join(original, "validation/reference"))
  FileUtils.cp_r(File.join(original, "validation/reference"), File.join(successor, "validation/reference"), preserve: true)
  raise "Reference artifacts changed" unless hashes_for.call(File.join(successor, "validation/reference")) == reference_hashes
  receipts = old_check.fetch("ids").map.with_index do |id, index|
    source, target = [original, successor].map { |root| File.join(root, "validation", id) }
    hashes = hashes_for.call(source)
    FileUtils.cp_r(source, target, preserve: true)
    raise "Copied artifacts differ: #{id}" unless hashes_for.call(target) == hashes
    path = File.join(target, "validation_metadata.yaml")
    metadata = LocalEvaluation.load_yaml(path)
    raise "Prior manifest binding differs" unless metadata.fetch("manifest_sha256") == old_check.fetch("manifest_sha256")
    metadata["manifest_sha256"] = LocalEvaluation.sha256_file(after.path)
    metadata["imported_validation"] = {
      "run_dir" => original, "manifest_sha256" => old_check.fetch("manifest_sha256"), "metadata_sha256" => hashes.fetch("validation_metadata.yaml"),
      "reason" => "Provenance-only manifest rebinding after adding the exact timing-corrected Cholesky binary observer. All existing validation executions, dispositions and original method receipts remain unchanged."
    }
    LocalEvaluation.atomic_yaml(path, metadata)
    copied = hashes_for.call(target)
    raise "Scientific evidence changed: #{id}" unless copied.except("validation_metadata.yaml") == hashes.except("validation_metadata.yaml")
    puts "Reused #{index + 1}/220 validation records" if ((index + 1) % 25).zero? || index == 219
    { "id" => id, "original_artifacts_sha256" => hashes, "rebound_metadata_sha256" => copied.fetch("validation_metadata.yaml") }
  end
  FileUtils.cp(File.join(original, "validation/all_validation_results.yaml"), File.join(successor, "validation/all_validation_results.yaml"), preserve: true)
  pipeline = LocalEvaluation::ValidationPipeline.new(run_dir: successor)
  results = pipeline.send(:load_results)
  raise "Imported complete set differs" unless results.keys.sort == old_check.fetch("ids") && results.values.count(&:output_comparison) == 211
  results.each do |id, result|
    raise "Imported artifacts no longer intact: #{id}" unless pipeline.send(:validation_artifacts_intact?, id, after.runs.fetch(id), result)
  end
  raise "Original manifest changed" unless LocalEvaluation.sha256_file(before.path) == old_check.fetch("manifest_sha256")
  raise "Original results changed" unless LocalEvaluation.sha256_file(File.join(original, "validation/all_validation_results.yaml")) == old_check.fetch("results_sha256")
  receipts.each { |record| raise "Original artifact changed" unless hashes_for.call(File.join(original, "validation", record.fetch("id"))) == record.fetch("original_artifacts_sha256") }
  completion = old_review.merge(
    "checked_at" => Time.now.utc.iso8601, "validation_executions_completed_at" => old_review.fetch("checked_at"),
    "manifest_sha256" => LocalEvaluation.sha256_file(after.path), "input_revisions" => revisions,
    "timing_review_started" => true, "benchmarking_started" => false,
    "original_completion_path" => old_review_path, "original_completion_sha256" => LocalEvaluation.sha256_file(old_review_path),
    "observations_reexecuted" => 0, "reuse_evidence" => File.join(evidence, "reuse.json"))
  [File.join(successor, "validation-completion-review.json"), File.join(campaign, "measurement-validation-completion-review.json")].each do |path|
    raise "Completion already exists" if File.exist?(path)
    LocalEvaluation.atomic_write(path, JSON.pretty_generate(completion) + "\n")
  end
  report = {
    "recorded_at" => Time.now.utc.iso8601, "original_run" => original, "successor_run" => successor,
    "source_commit" => after.data.dig("experiment_repository", "commit"), "original_validation_review" => old_check,
    "original_pipeline" => before.data.fetch("pipeline_source"), "successor_pipeline" => after.data.fetch("pipeline_source"),
    "successor_manifest_sha256" => LocalEvaluation.sha256_file(after.path), "changed_method_files" => changed,
    "imported_complete_records" => receipts, "observations_reexecuted" => 0, "program_source_changes" => 0, "benchmark_runs" => 0,
    "pilot_sha256" => LocalEvaluation.sha256_file(pilot_path), "reference_artifacts_sha256" => reference_hashes,
    "policy" => "All220 original validation results, including9 failures, are retained without execution. Only metadata's manifest binding is updated in the successor. Original evidence, audit inputs, source and validation reports remain unchanged."
  }
  LocalEvaluation.atomic_write(File.join(evidence, "reuse.json"), JSON.pretty_generate(report) + "\n")
  current_config = config.merge(
    "previous_validation_run" => original, "previous_evidence_mirror" => config.fetch("evidence_mirror"),
    "validation_run" => successor, "evidence_mirror" => new_mirror, "pipeline_commit" => commit,
    "pipeline_source_sha256" => after.data.dig("pipeline_source", "sha256"), "frozen_pipeline_checkout" => new_pipeline,
    "observer_reuse_evidence" => File.join(evidence, "reuse.json"),
    "parent_configuration" => config_path, "parent_configuration_sha256" => LocalEvaluation.sha256_file(config_path))
  LocalEvaluation.atomic_write(File.join(campaign, "measurement-campaign.json"), JSON.pretty_generate(current_config) + "\n")
  require File.join(campaign, "ember11-evidence-mirror")
  mirror = EmberEvidenceMirror.new(successor, new_mirror)
  mirror.sync
  LocalEvaluation.atomic_write(File.join(evidence, "successor-evidence-retention.json"), JSON.pretty_generate(mirror.verify) + "\n")
  patch = capture.call("git", "-C", new_pipeline, "diff", config.fetch("pipeline_commit"), commit, "--", *expected)
  File.write(File.join(evidence, "method-change.patch"), patch)
  puts JSON.generate("passed" => true, "reused_records" => 220, "valid" => 211, "original_failures" => 9,
    "new_pipeline_commit" => commit, "new_pipeline_sha256" => current_config.fetch("pipeline_source_sha256"),
    "successor" => successor, "programs_executed" => 0)
ensure
  host_lock.close
  run_lock.close
end

require "json"
require "open3"
require "fileutils"
require "digest"
require "time"

$stdout.sync = true
ENV["PATH"] = "/home/petert/.local/bin:/usr/local/cuda/bin:/usr/local/bin:/usr/bin:/bin"
campaign = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation"
config_path = File.join(campaign, "campaign.json")
config = JSON.parse(File.read(config_path))
workspace = config.fetch("scratch_root")
original = config.fetch("validation_run")
successor = File.join(workspace, "validation-run-observer-v2")
old_pipeline = config.fetch("frozen_pipeline_checkout")
new_pipeline = File.join(workspace, "observer-pipeline-v2")
evidence = File.join(campaign, "observer-root-row-resume")
new_mirror = "/home/petert/llm_para_local_evaluation/20261213-muse-ember11-opencode-medium-validation-observer-v2"
commit = "abefd13c636e889e7a22a9f5fcb33d47ffbaa1de"
raise "Resume already prepared" if [successor, evidence, new_mirror].any? { |path| File.exist?(path) }
raise "Unexpected original run" unless original == File.join(workspace, "validation-run")
out, status = Open3.capture2("pgrep", "-u", "llmtest")
raise "Generation account active" unless status.exitstatus == 1 && out.empty?
state, = Open3.capture2("systemctl", "--user", "show", config.fetch("validation_service"), "--property=ActiveState", "--value")
raise "Validation active" if %w[active activating reloading].include?(state.strip)
old_review = <<~'RUBY'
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
stdout, stderr, status = Open3.capture3("/usr/bin/ruby", "-e", old_review, old_pipeline, original)
raise "Original validation integrity failed: #{stdout} #{stderr}" unless status.success?
old_check = JSON.parse(stdout)
raise "Original complete set differs" unless old_check.fetch("ids").size == 53 && old_check.fetch("passed") == 50
require File.join(new_pipeline, "lib/local_evaluation")
pilot = JSON.parse(File.read(File.join(campaign, "observer-root-row-pilot/pilot.json")))
raise "Pilot gate differs" unless pilot.fetch("id") == "cholesky_muse-ember-1.1-oc-medium_mpi_r4" &&
  pilot.dig("result", "passed") && pilot.fetch("captured_rows") == 513 && pilot.fetch("elements") == 263169 &&
  pilot.fetch("method_sha256") == ValidationAudit::NativeFullArray.methods
tests_path = File.join(campaign, "observer-root-row-host-regression-tests.log")
raise "Regression gate differs" unless File.read(tests_path).include?("555 runs, 3400 assertions, 0 failures, 0 errors, 0 skips")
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
  expected = %w[tools/validation_audit/full_array_adapters.rb tools/validation_audit/full_array_capture.rb tools/validation_audit/full_array_observer.py tools/validation_audit/native_full_array_validation.rb]
  raise "Unexpected pipeline change: #{changed}" unless changed == expected
  raise "Frozen observer method differs" unless after.data.dig("script_repository", "commit") == commit && !after.data.dig("script_repository", "dirty")
  after.verify_input_revisions!
  FileUtils.mkdir_p(evidence, mode: 0700)
  FileUtils.cp(__FILE__, File.join(evidence, "resume.rb"))
  FileUtils.cp(tests_path, File.join(evidence, "regression-tests.log"))
  %w[campaign.json validation-progress.json validation-launch-gate.json validation-launch.json initial-evidence-retention.json].each do |name|
    path = File.join(campaign, name)
    FileUtils.cp(path, File.join(evidence, "initial-" + name)) if File.file?(path)
  end
  directory_hashes = lambda do |directory|
    Dir[File.join(directory, "**/*")].select { |path| File.file?(path) }.sort.to_h do |path|
      raise "Symlink in retained validation: #{path}" if File.symlink?(path)
      [path.delete_prefix(directory + "/"), LocalEvaluation.sha256_file(path)]
    end
  end
  FileUtils.mkdir_p(File.join(successor, "validation"))
  FileUtils.cp_r(File.join(original, "validation/reference"), File.join(successor, "validation/reference"), preserve: true)
  receipts = old_check.fetch("ids").map do |id|
    source, target = [original, successor].map { |root| File.join(root, "validation", id) }
    hashes = directory_hashes.call(source)
    FileUtils.cp_r(source, target, preserve: true)
    raise "Copied artifacts changed: #{id}" unless directory_hashes.call(target) == hashes
    path = File.join(target, "validation_metadata.yaml")
    metadata = LocalEvaluation.load_yaml(path)
    raise "Original manifest binding differs" unless metadata.fetch("manifest_sha256") == old_check.fetch("manifest_sha256")
    metadata["manifest_sha256"] = LocalEvaluation.sha256_file(after.path)
    metadata["imported_validation"] = { "run_dir" => original, "manifest_sha256" => old_check.fetch("manifest_sha256"),
      "metadata_sha256" => hashes.fetch("validation_metadata.yaml"),
      "reason" => "Rebind only the manifest after an exact-binary observer addition. Reuse complete validation and original method receipts without source changes or repeated execution." }
    LocalEvaluation.atomic_yaml(path, metadata)
    copied = directory_hashes.call(target)
    raise "Scientific evidence changed: #{id}" unless copied.except("validation_metadata.yaml") == hashes.except("validation_metadata.yaml")
    { "id" => id, "original_artifacts_sha256" => hashes, "rebound_metadata_sha256" => copied.fetch("validation_metadata.yaml") }
  end
  FileUtils.cp(File.join(original, "validation/all_validation_results.yaml"), File.join(successor, "validation/all_validation_results.yaml"), preserve: true)
  pipeline = LocalEvaluation::ValidationPipeline.new(run_dir: successor)
  results = pipeline.send(:load_results)
  raise "Imported complete set differs" unless results.keys.sort == old_check.fetch("ids")
  results.each do |id, result|
    raise "Imported result no longer intact: #{id}" unless pipeline.send(:validation_artifacts_intact?, id, after.runs.fetch(id), result)
  end
  raise "Original manifest changed" unless LocalEvaluation.sha256_file(before.path) == old_check.fetch("manifest_sha256")
  raise "Original result set changed" unless LocalEvaluation.sha256_file(File.join(original, "validation/all_validation_results.yaml")) == old_check.fetch("results_sha256")
  receipts.each { |record| raise "Original artifact changed" unless directory_hashes.call(File.join(original, "validation", record.fetch("id"))) == record.fetch("original_artifacts_sha256") }
  report = { "recorded_at" => Time.now.utc.iso8601, "original_run" => original, "successor_run" => successor,
    "source_commit" => after.data.dig("experiment_repository", "commit"), "original_validation_review" => old_check,
    "original_pipeline" => before.data.fetch("pipeline_source"), "successor_pipeline" => after.data.fetch("pipeline_source"),
    "successor_manifest_sha256" => LocalEvaluation.sha256_file(after.path), "changed_method_files" => changed,
    "imported_complete_records" => receipts, "pending_records" => 167, "program_source_changes" => 0, "benchmark_runs" => 0,
    "pilot_sha256" => LocalEvaluation.sha256_file(File.join(campaign, "observer-root-row-pilot/pilot.json")),
    "policy" => "Original immutable evidence and the incomplete observer attempt are preserved. Reuse all 53 completed validations, including three ordinary failures; continue only pending observations." }
  LocalEvaluation.atomic_write(File.join(evidence, "resume.json"), JSON.pretty_generate(report) + "\n")
  config.merge!("previous_validation_run" => original, "previous_evidence_mirror" => config.fetch("evidence_mirror"),
    "validation_run" => successor, "evidence_mirror" => new_mirror, "pipeline_commit" => commit,
    "pipeline_source_sha256" => after.data.dig("pipeline_source", "sha256"), "frozen_pipeline_checkout" => new_pipeline,
    "observer_resume_evidence" => File.join(evidence, "resume.json"))
  config["observer_resume_history"] = Array(config["observer_resume_history"]) + [File.join(evidence, "resume.json")]
  [campaign, successor].each { |dir| LocalEvaluation.atomic_write(File.join(dir, "campaign.json"), JSON.pretty_generate(config) + "\n") }
  require File.join(workspace, "ember11-evidence-mirror")
  mirror = EmberEvidenceMirror.new(successor, new_mirror)
  mirror.sync
  LocalEvaluation.atomic_write(File.join(evidence, "initial-successor-evidence-retention.json"), JSON.pretty_generate(mirror.verify) + "\n")
  diff, err, status = Open3.capture3("git", "-C", new_pipeline, "diff", "31d3299", commit, "--", *expected)
  raise "Could not retain method patch: #{err}" unless status.success?
  File.write(File.join(evidence, "method-change.patch"), diff)
ensure
  host_lock.close
  run_lock.close
end
log = File.join(campaign, "validation-driver.log")
command = ["systemd-run", "--user", "--collect", "--unit=#{config.fetch('validation_service')}",
  "--description=Muse Ember 1.1 validation with source-bound streamed-row observation",
  "--property=Type=exec", "--property=WorkingDirectory=#{new_pipeline}",
  "--property=StandardOutput=append:#{log}", "--property=StandardError=append:#{log}",
  "--setenv=PATH=/home/petert/.local/bin:/usr/local/cuda/bin:/usr/local/bin:/usr/bin:/bin",
  "/usr/bin/ruby", File.join(workspace, "ember11-validation-driver.rb"), config_path]
raise "Resume launch failed" unless system(*command)
launch = { "resumed_at" => Time.now.utc.iso8601, "unit" => config.fetch("validation_service"), "command" => command,
  "imported_completed_records" => 53, "pending_records" => 167, "pipeline_commit" => commit,
  "campaign_sha256" => Digest::SHA256.file(config_path).hexdigest }
File.write(File.join(evidence, "launch.json"), JSON.pretty_generate(launch) + "\n")
puts JSON.pretty_generate(launch.except("command"))

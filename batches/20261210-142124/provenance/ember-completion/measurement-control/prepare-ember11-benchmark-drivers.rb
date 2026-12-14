# frozen_string_literal: true
require "json"
require "yaml"
require "digest"
require "fileutils"
require "open3"
require "time"

campaign = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation"
config = JSON.parse(File.read(File.join(campaign, "measurement-campaign.json")))
root = config.fetch("scratch_root")
method_root = config.fetch("frozen_pipeline_checkout")
method_commit = config.fetch("pipeline_commit")
evidence = File.join(campaign, "measurement-control")
previous = "/home/petert/llm_para_campaigns/20261123-155235-gpt62-astra-sol-medium/evaluation"
old_root = "/tmp/gpt62-medium-evaluation-20261125-ozfKL7"
old_prefix = "/home/petert/llm_timing_fixes/20261125-gpt62-astra-sol-medium"
validation = JSON.parse(File.read(File.join(campaign, "measurement-validation-completion-review.json")))
raise "Validation coverage differs" unless validation.values_at("completed", "passed") == [220, 211] && validation.fetch("infrastructure_errors").empty?
audit = JSON.parse(File.read(File.join(campaign, "audit-completion-review.json")))
raise "Audit incomplete" unless audit.fetch("passed") && audit.fetch("unresolved").empty? && audit.fetch("verdicts").fetch("invalid") == 68
spmv = JSON.parse(File.read(File.join(campaign, "spmv-review/spmv-work-count-full/completion.json")))
raise "SpMV review incomplete" unless spmv.fetch("status") == "complete" && spmv.fetch("population") == 19 && spmv.fetch("new_failures").empty?
helper = "tools/timing_audit/bin/benchmark_validation_batch.rb"
native, err, status = Open3.capture3("git", "-C", method_root, "show", "#{method_commit}:#{helper}")
raise "Native orchestration mismatch" unless status.success? && native == File.binread(File.join(method_root, helper)) &&
  Digest::SHA256.hexdigest(native) == "79feea6e6bfaa7e7a4cb6c0a604f5e7ac9899537522ddedae3294528bb77889f"
bound = native.dup
{
  'require_relative "../../../lib/local_evaluation"' => "require #{File.join(method_root, 'lib/local_evaluation').inspect}",
  'require_relative "../lib/timing_audit"' => "require #{File.join(method_root, 'tools/timing_audit/lib/timing_audit').inspect}",
  'require_relative "../lib/external_validation_exclusions"' => "require #{File.join(method_root, 'tools/timing_audit/lib/external_validation_exclusions').inspect}"
}.each do |before, after|
  raise "Dependency binding missing" unless bound.scan(before).size == 1
  bound = bound.sub(before, after)
end
mapping = {
  "#{old_root}/observer-pipeline-v5" => method_root,
  old_root => root, previous => campaign,
  "/home/petert/llm_para_local_evaluation/20261125-gpt62-astra-sol-medium-validation-observer-v5" => config.fetch("validation_run"),
  "/home/petert/llm_para_local_evaluation/20261125-gpt62-astra-sol-medium-corrected" => File.join(root, "corrected-validation-run"),
  old_prefix => "/home/petert/llm_timing_fixes/20261213-muse-ember11-opencode-medium",
  "gpt-6.2-astra-medium" => "muse-ember-1.1-oc-medium",
  "Astra 6.2 and Sol 6.2 Medium" => "Muse Ember 1.1 OpenCode Medium",
  "Gpt62MediumBenchmarkETA" => "Ember11MediumBenchmarkETA",
  "llm-gpt62-medium" => "llm-muse-ember11",
  "20261125.service" => "20261213.service", "20261125.timer" => "20261213.timer",
  'benchmark-monitor-20261125"' => 'benchmark-monitor-20261213"',
  "47be0ba66ec17d7ecc2e8c3cf2fb4cb1810378658553b5a698617f436a3b3571" => validation.fetch("validation_results_sha256"),
  '"validation_failed" => 1' => '"validation_failed" => 9',
  '"validation-completion-review.json"' => '"measurement-validation-completion-review.json"'
}
pattern = Regexp.union(mapping.keys.sort_by { |key| -key.size })
names = %w[canary-driver.rb benchmark-driver.rb verify-benchmark-records.rb benchmark-eta.rb benchmark-monitor.rb
  test-benchmark-eta.rb start-benchmark-monitor.rb promote-corrections.rb local-evaluation-driver.rb]
prepared = names.to_h do |name|
  input = File.join(previous, name)
  before = File.binread(input)
  after = before.gsub(pattern) { |key| mapping.fetch(key) }.gsub(/\b439\b/, "211")
  if %w[canary-driver.rb benchmark-driver.rb].include?(name)
    # Mirroring occurs only after the stage exits, never during measurements.
    after = after.sub('$stdout.sync = true', '$stdout.sync = true' + "\nrequire #{File.join(root, 'ember11-benchmark-evidence').inspect}")
    tail = "  raise\nend\n"
    raise "Stage cleanup anchor missing" unless after.end_with?(tail)
    retention = "  raise\nensure\n  EmberBenchmarkEvidence.retain(run: run, destination: #{config.fetch('evidence_mirror').inspect},\n" +
      "    receipt: File.join(campaign, #{name.sub('-driver.rb', '-evidence-retention.json').inspect}))\nend\n"
    after = after.delete_suffix(tail) + retention
  end
  raise "Old campaign identity remains in #{name}" if after.match?(/20261123-155235|20261125-gpt62|llm-gpt62|Gpt62MediumBenchmarkETA|gpt-6\.2-astra-medium|observer-pipeline-v5/)
  [name, { "input" => input, "before" => before, "after" => after }]
end
prepared["benchmark-orchestration.rb"] = { "input" => File.join(method_root, helper), "before" => native, "after" => bound }
mirror_path = "/tmp/ember11-benchmark-evidence.rb"
prepared["ember11-benchmark-evidence.rb"] = { "input" => mirror_path, "before" => File.binread(mirror_path), "after" => File.binread(mirror_path) }
prepared.each_key do |name|
  raise "Driver already exists: #{name}" if File.exist?(File.join(root, name)) || File.exist?(File.join(evidence, name))
end
records = prepared.map do |name, item|
  output = File.join(root, name)
  File.binwrite(output, item.fetch("after"))
  out, err, result = Open3.capture3("ruby", "-c", output)
  raise "Syntax failure #{name}: #{out}#{err}" unless result.success?
  FileUtils.cp(output, File.join(evidence, name))
  { "name" => name, "template" => item.fetch("input"), "template_sha256" => Digest::SHA256.hexdigest(item.fetch("before")),
    "runtime" => output, "evidence" => File.join(evidence, name), "adapted_sha256" => Digest::SHA256.hexdigest(item.fetch("after")) }
end
out, err, result = Open3.capture3("ruby", File.join(root, "test-benchmark-eta.rb"))
raise "ETA regression failure: #{out}#{err}" unless result.success?
File.write(File.join(evidence, "benchmark-eta-tests.log"), out + err)
receipt = {
  "prepared_at" => Time.now.utc.iso8601, "valid_programs" => 211, "timing_corrections" => 68,
  "native_spmv_review_sha256" => Digest::SHA256.file(File.join(campaign, "spmv-review/spmv-work-count-full/completion.json")).hexdigest,
  "orchestration_source_commit" => method_commit, "orchestration_source_sha256" => Digest::SHA256.hexdigest(native),
  "execution_snapshot_sha256" => Digest::SHA256.hexdigest(bound), "mapping" => mapping, "drivers" => records,
  "policy" => "Reuse established native procedure, all44 sizes/iterations/timeouts/resources and four reusable canaries. Only locations, profile/count/provenance bindings change. Compact evidence is mirrored after each stage exits, without affecting measurements. No historical performance re-execution.",
  "script_sha256" => Digest::SHA256.file(__FILE__).hexdigest
}
File.write(File.join(campaign, "benchmark-driver-template-reuse.json"), JSON.pretty_generate(receipt) + "\n")
FileUtils.cp(__FILE__, evidence)
puts JSON.pretty_generate(receipt.reject { |key, _| key == "mapping" })

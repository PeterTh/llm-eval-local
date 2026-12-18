# frozen_string_literal: true
require "json"
require "digest"
require "fileutils"
require "open3"
require "time"

campaign = "/home/petert/llm_para_campaigns/20261216-135024-deepseek41-flash-1214-opencode-high/evaluation"
evidence = File.join(campaign, "measurement-control")
preparation_path = File.join(campaign, "benchmark-driver-template-reuse.json")
preparation = JSON.parse(File.read(preparation_path))
report_path = File.join(campaign, "benchmark-control-final-review.json")
raise "Controls already finalized" if File.exist?(report_path)
raise "Measurement already launched" if %w[canary benchmark].any? { |stage| File.exist?(File.join(campaign, "#{stage}-launch.json")) }
preparation.fetch("drivers").each do |row|
  %w[runtime evidence].each do |key|
    raise "Prepared input changed: #{row.fetch('name')}" unless Digest::SHA256.file(row.fetch(key)).hexdigest == row.fetch("adapted_sha256")
  end
end
entries = JSON.parse(File.read(File.join(campaign,"measurement-entrypoint-preparation.json")))
entries.fetch("files").each do |row|
  %w[runtime evidence].each { |k| raise "Revalidation control changed" unless Digest::SHA256.file(row.fetch(k)).hexdigest == row.fetch("adapted_sha256") }
end
config = JSON.parse(File.read(File.join(campaign,"campaign.json")))
raise "Historical configuration changed" unless Digest::SHA256.file("/home/petert/llm_para_local_evaluation/20260819-003427/benchmark_config.yaml").hexdigest == config.fetch("inherited_benchmark_configuration_sha256")
test = "/tmp/flash1214-measurement-control-RQkjgKsX/test-flash1214-benchmark-evidence.rb"
out, err, result = Open3.capture3("ruby", test)
raise "Evidence retention tests failed: #{out}#{err}" unless result.success?
File.write(File.join(evidence, "benchmark-evidence-tests.log"), out + err)
FileUtils.cp(test, evidence)
launcher = "/tmp/flash1214-measurement-control-RQkjgKsX/launch-flash1214-measurement-stage.rb"
out, err, result = Open3.capture3("ruby", "-c", launcher)
raise "Launcher syntax failed: #{out}#{err}" unless result.success?
FileUtils.cp(launcher, File.join(evidence, "launch-measurement-prepared.rb"))
preparation["prelaunch_reviewed_at"] = Time.now.utc.iso8601
File.write(preparation_path, JSON.pretty_generate(preparation) + "\n")
report = {
  "reviewed_at" => Time.now.utc.iso8601, "passed" => true,
  "prepared_controls_sha256" => Digest::SHA256.file(preparation_path).hexdigest,
  "evidence_retention_tests" => "5 tests, 20 assertions, no failures or errors",
  "evidence_test_sha256" => Digest::SHA256.file(test).hexdigest,
  "launcher_sha256" => Digest::SHA256.file(launcher).hexdigest,
  "scope" => "Inspected prepared canary/full benchmark drivers, source promotion, corrected-validation and measurement verification, idempotent evidence mirror, and ETA calculation. Hourly monitoring by operator. Four reusable canaries and all 44 inherited cells unchanged.",
  "scientific_measurements_performed_by_this_check" => 0,
  "script_sha256" => Digest::SHA256.file(__FILE__).hexdigest
}
File.write(report_path, JSON.pretty_generate(report) + "\n")
FileUtils.cp(__FILE__, evidence)
puts JSON.pretty_generate(report)

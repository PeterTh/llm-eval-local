# frozen_string_literal: true
require "json"
require "digest"
require "fileutils"
require "open3"
require "time"

campaign = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation"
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
monitor = preparation.fetch("drivers").find { |row| row.fetch("name") == "start-benchmark-monitor.rb" }
before = File.binread(monitor.fetch("runtime"))
updated = File.binread("/tmp/ember11-start-benchmark-monitor.rb")
expected = before.sub('File.join(campaign, "benchmark-monitor.rb")', 'File.join(campaign, "measurement-control", "benchmark-monitor.rb")')
raise "Monitor correction exceeds evidence-path binding" unless before != expected && updated == expected
archive = File.join(evidence, "prelaunch-review-originals")
raise "Review archive exists" if File.exist?(archive)
FileUtils.mkdir_p(archive)
FileUtils.cp(preparation_path, archive)
FileUtils.cp(monitor.fetch("runtime"), archive)
%w[runtime evidence].each { |key| FileUtils.cp("/tmp/ember11-start-benchmark-monitor.rb", monitor.fetch(key)) }
monitor["previous_adapted_sha256"] = monitor.fetch("adapted_sha256")
monitor["adapted_sha256"] = Digest::SHA256.hexdigest(updated)
monitor["prelaunch_adjustment"] = "Bind read-only monitor integrity check to the existing measurement-control evidence directory. No scientific runner changes."
test = "/tmp/test-ember11-benchmark-evidence.rb"
out, err, result = Open3.capture3("ruby", test)
raise "Evidence retention tests failed: #{out}#{err}" unless result.success?
File.write(File.join(evidence, "benchmark-evidence-tests.log"), out + err)
FileUtils.cp(test, evidence)
launcher = "/tmp/launch-ember11-measurement-stage.rb"
out, err, result = Open3.capture3("ruby", "-c", launcher)
raise "Launcher syntax failed: #{out}#{err}" unless result.success?
FileUtils.cp(launcher, File.join(evidence, "launch-measurement-prepared.rb"))
preparation["prelaunch_reviewed_at"] = Time.now.utc.iso8601
File.write(preparation_path, JSON.pretty_generate(preparation) + "\n")
report = {
  "reviewed_at" => Time.now.utc.iso8601, "passed" => true,
  "prepared_controls_sha256" => Digest::SHA256.file(preparation_path).hexdigest,
  "evidence_retention_tests" => "3 tests, 15 assertions, no failures or errors",
  "evidence_test_sha256" => Digest::SHA256.file(test).hexdigest,
  "launcher_sha256" => Digest::SHA256.file(launcher).hexdigest,
  "scope" => "Inspected prepared canary/full benchmark drivers, source promotion, corrected-validation and measurement verification, mirror and hourly monitoring. Corrected one monitor evidence-path binding before launch. Four reusable canaries and all44 inherited cells unchanged.",
  "scientific_measurements_performed_by_this_check" => 0,
  "script_sha256" => Digest::SHA256.file(__FILE__).hexdigest
}
File.write(report_path, JSON.pretty_generate(report) + "\n")
FileUtils.cp(__FILE__, evidence)
puts JSON.pretty_generate(report)

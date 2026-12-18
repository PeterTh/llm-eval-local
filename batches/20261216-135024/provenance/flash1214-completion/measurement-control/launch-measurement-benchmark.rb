# frozen_string_literal: true
require "json"
require "yaml"
require "digest"
require "open3"
require "fileutils"
require "time"

stage = ARGV.fetch(0)
raise "Invalid stage" unless ARGV.size == 1 && %w[revalidation canary benchmark].include?(stage)
campaign = "/home/petert/llm_para_campaigns/20261216-135024-deepseek41-flash-1214-opencode-high/evaluation"
config = JSON.parse(File.read(File.join(campaign, "campaign.json")))
root = config.fetch("scratch_root")
evidence = File.join(campaign, "measurement-control")
read = ->(name) { JSON.parse(File.read(File.join(campaign, name))) }
quality = read.call("correction-full-source-quality-review.json")
raise "Full correction quality not accepted" unless quality.fetch("passed") && quality.fetch("accepted_corrections") == 74
quality.fetch("input_sha256").each { |path, sha| raise "Correction evidence changed" unless Digest::SHA256.file(path).hexdigest == sha }
commit = read.call("correction-commit.json")
raise "Correction count differs" unless commit.fetch("corrections") == 74
raise "Wrong source or pipeline" unless commit.fetch("original_commit") == config.fetch("original_source_commit") && config.fetch("pipeline_commit") == "fbb2a10e20b770368047e2994f5ca4595fecc5b6"
raise "Frozen campaign config changed" unless Digest::SHA256.file(File.join(campaign, "campaign.json")).hexdigest == read.call("measurement-entrypoint-preparation.json").fetch("configuration_sha256")
case stage
when "revalidation"
  gate_name = "correction-commit.json"
  progress = read.call("correction-full-progress.json")
  raise "Correction review incomplete" unless progress.fetch("phase") == "awaiting_correction_commit_review" && progress.fetch("unresolved_ids").empty?
  reused = read.call("validation-completion-review.json")
  raise "Original validation not retained" unless reused.values_at("completed", "passed", "source_commit", "infrastructure_errors") == [220, 216, config.fetch("original_source_commit"), []] && Digest::SHA256.file(File.join(config.fetch("validation_run"),"validation/all_validation_results.yaml")).hexdigest == reused.fetch("validation_results_sha256")
  prior_unit = "llm-flash1214-correction-full-20261218.service"
when "canary"
  gate_name = "revalidation-completion-review.json"
  gate = read.call(gate_name)
  raise "Revalidation incomplete" unless gate.fetch("verification") == "passed" && gate.fetch("native_scientific_validation_passed") == 74
  publication = read.call("source-correction-push.json")
  raise "Corrected sources not retained upstream" unless publication.fetch("published_commit") == commit.fetch("corrected_commit")
  prior_unit = "llm-flash1214-revalidation-20261218.service"
when "benchmark"
  gate_name = "benchmark-canary-gate.json"
  gate = read.call(gate_name)
  raise "Canary gate failed" unless gate.fetch("quality_gate") == "passed" && gate.fetch("completed") == 4 && gate.fetch("failures").empty?
  prior_unit = "llm-flash1214-canary-20261218.service"
end
if stage != "revalidation"
  preparation = read.call("benchmark-driver-template-reuse.json")
  preparation.fetch("drivers").each do |item|
    %w[runtime evidence].each do |key|
      raise "Prepared benchmark dependency changed" unless Digest::SHA256.file(item.fetch(key)).hexdigest == item.fetch("adapted_sha256")
    end
  end
end
state, = Open3.capture2("systemctl", "--user", "show", prior_unit, "--property=ActiveState", "--value")
raise "Prior service active" if %w[active activating reloading].include?(state.strip)
raise "Generation account active" if system("pgrep", "-u", "llmtest", out: File::NULL)
driver = File.join(root, "#{stage}-driver.rb")
raise "Runtime driver differs" unless Digest::SHA256.file(driver).hexdigest == Digest::SHA256.file(File.join(evidence, File.basename(driver))).hexdigest
unit = "llm-flash1214-#{stage}-20261218.service"
receipt = File.join(campaign, "#{stage}-launch.json")
log = File.join(campaign, "#{stage}-driver.log")
raise "Stage already launched" if File.exist?(receipt) || File.exist?(log)
launcher_snapshot = File.join(evidence, "launch-measurement-#{stage}.rb")
raise "Launch snapshot already exists" if File.exist?(launcher_snapshot)
FileUtils.cp(__FILE__, launcher_snapshot)
raise "Launch failed" unless system("systemd-run", "--user", "--collect", "--unit=#{unit}",
  "--description=DeepSeek V4.1 Flash 1214 #{stage} with established validation and sizes", "--property=WorkingDirectory=#{root}",
  "--setenv=PATH=/home/petert/.local/bin:/usr/local/cuda/bin:/usr/local/bin:/usr/bin:/bin",
  "--property=StandardOutput=append:#{log}", "--property=StandardError=append:#{log}", "/usr/bin/ruby", driver)
out, result = Open3.capture2("systemctl", "--user", "show", unit,
  "-p", "ActiveState", "-p", "SubState", "-p", "InvocationID", "-p", "ExecMainStartTimestamp", "-p", "MainPID", "-p", "LimitNOFILE")
raise "Service inspection failed" unless result.success?
properties = out.lines.to_h { |line| line.strip.split("=", 2) }
raise "Service not active" unless properties.fetch("ActiveState") == "active"
report = {
  "launched_at" => Time.now.utc.iso8601, "unit" => unit, "properties" => properties,
  "gate_path" => File.join(campaign, gate_name), "gate_sha256" => Digest::SHA256.file(File.join(campaign, gate_name)).hexdigest,
  "driver_sha256" => Digest::SHA256.file(driver).hexdigest,
  "launcher_sha256" => Digest::SHA256.file(__FILE__).hexdigest, "launcher_snapshot" => launcher_snapshot,
  "scope" => stage == "revalidation" ? "Exactly 74 timing-corrected implementations" : "New DeepSeek 1214 batch only: 216 validated programs, four reusable canaries",
  "method_commit" => config.fetch("pipeline_commit"), "cpu_policy" => config.fetch("cpu_policy"),
  "storage" => "Working data/builds on SSD; compact evidence in home",
  "measurement_policy" => "Unchanged numerical rules, resources and historical sizes/iterations. Preserve ordinary failures; target-recover only confirmed infrastructure issues. No historical performance re-execution."
}
File.write(receipt, JSON.pretty_generate(report) + "\n")
puts JSON.pretty_generate(report)

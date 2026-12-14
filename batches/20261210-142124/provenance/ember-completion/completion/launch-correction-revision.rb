# frozen_string_literal: true
require "json"
require "open3"
require "fileutils"
require "digest"
require "time"

campaign = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation"
control = "/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q/correction-control"
progress_path = File.join(campaign, "correction-full-progress.json")
progress = JSON.parse(File.read(progress_path))
raise "Prior correction review incomplete" unless progress.fetch("phase") == "awaiting_correction_commit_review" && progress.fetch("unresolved_ids").empty?
state, = Open3.capture2("systemctl", "--user", "show", "llm-muse-ember11-correction-full-20261213.service", "--property=ActiveState", "--value")
raise "Prior service active" if %w[active activating reloading].include?(state.strip)
cli = JSON.parse(File.read(File.join(campaign, "audit-pilot-launch.json")))
raise "Review CLI changed" unless File.realpath("/home/petert/.local/bin/codex") == cli.fetch("review_cli_path") &&
  Digest::SHA256.file(cli.fetch("review_cli_path")).hexdigest == cli.fetch("review_cli_sha256")
unit = "llm-muse-ember11-correction-revision1-20261213.service"
receipt = File.join(campaign, "correction-revision-launch.json")
log = File.join(campaign, "correction-revision-driver.log")
raise "Already launched" if File.exist?(receipt) || File.exist?(log)
%w[correction-revision-driver.rb launch-correction-revision.rb].each do |name|
  source = File.join(__dir__, name)
  [campaign, control].each { |root| FileUtils.cp(source, File.join(root, name)) unless File.realpath(source) == File.join(root, name) }
end
driver = File.join(control, "correction-revision-driver.rb")
raise "Launch failed" unless system("systemd-run", "--user", "--collect", "--unit=#{unit}",
  "--description=Muse Ember 1.1 single timing-derived-output revision", "--property=WorkingDirectory=#{control}",
  "--setenv=PATH=/home/petert/.local/bin:/usr/local/cuda/bin:/usr/local/bin:/usr/bin:/bin",
  "--property=StandardOutput=append:#{log}", "--property=StandardError=append:#{log}", "/usr/bin/ruby", driver)
out, status = Open3.capture2("systemctl", "--user", "show", unit,
  "-p", "ActiveState", "-p", "SubState", "-p", "InvocationID", "-p", "ExecMainStartTimestamp", "-p", "MainPID")
raise "Inspection failed" unless status.success?
properties = out.lines.to_h { |line| line.strip.split("=", 2) }
raise "Revision not active" unless properties.fetch("ActiveState") == "active"
report = {
  "launched_at" => Time.now.utc.iso8601, "unit" => unit, "properties" => properties,
  "prior_progress_sha256" => Digest::SHA256.file(progress_path).hexdigest,
  "driver_sha256" => Digest::SHA256.file(driver).hexdigest,
  "revised_program_id" => "cahn-hilliard_muse-ember-1.1-oc-medium_mpi_r3", "unchanged_proposals" => 67,
  "proposal_model" => "gpt-6.1-sol", "proposal_effort" => "high", "proposal_workers" => 1,
  "review_model" => "gpt-5.6-luna", "review_effort" => "high", "review_workers" => 1,
  "adjudication_model" => "gpt-6.1-sol", "adjudication_effort" => "xhigh",
  "adjudication_selection" => "Nonaccepting or uncertain independent reviews only; changed compiled-patch context requires rebinding any such earlier adjudication",
  "model_workers_source_only" => true, "program_executed" => false, "prior_evidence_preserved" => true
}
File.write(receipt, JSON.pretty_generate(report) + "\n")
puts JSON.pretty_generate(report)

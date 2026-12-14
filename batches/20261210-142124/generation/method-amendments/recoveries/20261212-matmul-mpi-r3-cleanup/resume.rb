require "json"
require "fileutils"
require "digest"
require "open3"
require "time"

root = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium"
m = JSON.parse(File.read(File.join(root, "campaign.json")))
id = "matmul_muse-ember-1.1-oc-medium_mpi_r3"
recovery = File.join(root, "recoveries/20261212-matmul-mpi-r3-cleanup")
raise "Recovery already recorded" if File.exist?(recovery)
raise "Wrong active observation" unless File.read(File.join(root, "active-run-ids.txt")).strip == id
progress = JSON.parse(File.read(File.join(root, "progress.json")))
raise "Unexpected failure" unless progress["status"] == "needs_review" && progress["completed"] == 114 && progress.fetch("error").start_with?("RuntimeError: Post-run cleanup exceeded 2.0s;")
raise "Stop requested" if [root, m.fetch("queue_root")].any? { |dir| File.exist?(File.join(dir, "STOP")) }
lock = File.open("/tmp/local-evaluation-#{Process.uid}-performance.lock", "a")
raise "Another native workload is active" unless lock.flock(File::LOCK_EX | File::LOCK_NB)
state, result = Open3.capture2("systemctl", "--user", "show", m.fetch("generation_unit"), "-p", "ActiveState", "--value")
raise "Service is not failed" unless result.success? && state.strip == "failed"
require File.join(m.fetch("working_directory"), "tools/generation_campaign")
driver = GenerationCampaign.new(root)
driver.ensure_account_idle!
records = Dir[File.join(root, "observations/*.json")].sort
raise "Unexpected retained count" unless records.size == 114
retained = records.to_h { |path| [File.basename(path), Digest::SHA256.file(path).hexdigest] }
directory = File.join(m.fetch("persistent_results"), id)
hashes = Dir[File.join(directory, "**/*")].select { |path| File.file?(path) }.to_h { |path| [path.delete_prefix(directory + "/"), Digest::SHA256.file(path).hexdigest] }
baseline = JSON.parse(File.read(File.join(root, "preflight-gate.json"))).fetch("preflights").first
profile = m.fetch("models").fetch(id.split("_")[1])
report = OpenCodeGenerationObservation.read(directory, model: profile.fetch("model"), effort: profile.fetch("reasoning_effort"), version: m.fetch("opencode_version"), timeout_seconds: m.fetch("per_run_timeout_seconds"), baseline: baseline)
raise "Completed observation is not intact" unless report.fetch("outcome") == "completed" && report.fetch("usage_complete") && report.fetch("raw_total_seconds") == 791.2
FileUtils.mkdir_p(recovery, mode: 0700)
FileUtils.cp(__FILE__, File.join(recovery, "resume.rb"))
FileUtils.cp(File.join(root, "progress.json"), File.join(recovery, "original-progress.json"))
FileUtils.cp(File.join(m.fetch("queue_root"), "progress.json"), File.join(recovery, "original-queue-progress.json"))
File.write(File.join(recovery, "original-log-tail.txt"), File.readlines(File.join(m.fetch("queue_root"), "generation.log")).last(45).join)
File.write(File.join(recovery, "retained-observation-sha256.json"), JSON.pretty_generate(retained) + "\n")
File.write(File.join(recovery, "completed-attempt-sha256.json"), JSON.pretty_generate(hashes) + "\n")
driver.cleanup_after_run!(id)
driver.observation(id, baseline: baseline)
retained.each { |name, sha| raise "Accepted observation changed" unless Digest::SHA256.file(File.join(root, "observations", name)).hexdigest == sha }
hashes.each { |name, sha| raise "Completed attempt changed" unless Digest::SHA256.file(File.join(directory, name)).hexdigest == sha }
File.write(File.join(recovery, "disposition.json"), JSON.pretty_generate({
  "recorded_at" => Time.now.utc.iso8601, "id" => id,
  "classification" => "post_run_cleanup_guard_exceeded_then_account_cleared",
  "original_error" => progress.fetch("error"),
  "decision" => "Account verified empty; retain completed generation unchanged and continue. No model retry, time adjustment, policy change or guard extension.",
  "retained_observations" => 115, "prior_observations_unchanged" => 114,
  "source_commit" => m.fetch("source_commit") }) + "\n")
driver.snapshot("running")
driver.ensure_account_idle!
lock.close
raise "Resume failed" unless system("systemctl", "--user", "start", m.fetch("generation_unit"))
receipt = { "resumed_at" => Time.now.utc.iso8601, "unit" => m.fetch("generation_unit"), "retained_observations" => 115, "no_generation_rerun" => true }
File.write(File.join(recovery, "resume.json"), JSON.pretty_generate(receipt) + "\n")
puts JSON.pretty_generate(receipt)

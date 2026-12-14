require "json"
require "fileutils"
require "digest"
require "open3"
require "time"

root = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium"
m = JSON.parse(File.read(File.join(root, "campaign.json")))
id = "cahn-hilliard_muse-ember-1.1-oc-medium_hybrid_r5"
recovery = File.join(root, "recoveries/20261213-cahn-hybrid-r5-provider-503")
raise "Recovery already recorded" if File.exist?(recovery)
raise "Wrong active observation" unless File.read(File.join(root, "active-run-ids.txt")).strip == id
progress = JSON.parse(File.read(File.join(root, "progress.json")))
raise "Unexpected failure" unless progress["status"] == "needs_review" && progress["completed"] == 210 && progress["error"] == "OpenCodeHarness::Invalid: Session contains a terminal error"
raise "Stop requested" if [root, m.fetch("queue_root")].any? { |dir| File.exist?(File.join(dir, "STOP")) }
lock = File.open("/tmp/local-evaluation-#{Process.uid}-performance.lock", "a")
raise "Another native workload is active" unless lock.flock(File::LOCK_EX | File::LOCK_NB)
state, result = Open3.capture2("systemctl", "--user", "show", m.fetch("generation_unit"), "-p", "ActiveState", "--value")
raise "Service is not failed" unless result.success? && state.strip == "failed"
m.fetch("files").each do |relative, sha|
  raise "Frozen method changed: #{relative}" unless Digest::SHA256.file(File.join(m.fetch("working_directory"), relative)).hexdigest == sha
end
require File.join(m.fetch("working_directory"), "tools/generation_campaign")
driver = GenerationCampaign.new(root)
driver.ensure_account_idle!
records = Dir[File.join(root, "observations/*.json")].sort
raise "Unexpected retained count" unless records.size == 210
raise "Affected attempt was already accepted" if File.exist?(File.join(root, "observations", id + ".json"))
retained = records.to_h { |path| [File.basename(path), Digest::SHA256.file(path).hexdigest] }
directory = File.join(m.fetch("persistent_results"), id)
session = JSON.parse(File.read(File.join(directory, "opencode-session.txt")))
errors = session.fetch("messages").filter_map { |message| message.dig("info", "error") }
raise "Not the observed provider failure" unless errors.size == 1 && errors.first["name"] == "APIError" && errors.first.dig("data", "statusCode") == 503 && errors.first.dig("data", "isRetryable") == true && errors.first.dig("data", "message") == "Upstream request failed: Endpoint is unavailable."
baseline = JSON.parse(File.read(File.join(root, "preflight-gate.json"))).fetch("preflights").first
begin
  driver.observation(id, baseline: baseline)
  raise "Unexpected accepted observation"
rescue OpenCodeHarness::Invalid => error
  raise unless error.message == "Session contains a terminal error"
end
cleanup = JSON.parse(File.read(File.join(root, "cleanup", id + ".json")))
raise "Cleanup incomplete" unless cleanup.fetch("verified_empty")
files = Dir[File.join(directory, "**/*")].select { |path| File.file?(path) }
raise "Unexpectedly large failed attempt" unless files.sum { |path| File.size(path) } < 16 * 1024 * 1024
hashes = files.to_h { |path| [path.delete_prefix(directory + "/"), Digest::SHA256.file(path).hexdigest] }
model = m.fetch("models").fetch(id.split("_")[1]).fetch("model")
access = driver.go_access(model)
raise "Model route/quota is not currently allowed" unless access.fetch("allowed")
FileUtils.mkdir_p(recovery, mode: 0700)
FileUtils.cp(__FILE__, File.join(recovery, "retry.rb"))
FileUtils.cp(File.join(root, "progress.json"), File.join(recovery, "original-progress.json"))
FileUtils.cp(File.join(m.fetch("queue_root"), "progress.json"), File.join(recovery, "original-queue-progress.json"))
FileUtils.cp(File.join(root, "cleanup", id + ".json"), File.join(recovery, "original-cleanup.json"))
File.write(File.join(recovery, "original-log-tail.txt"), File.readlines(File.join(m.fetch("queue_root"), "generation.log")).last(35).join)
File.write(File.join(recovery, "retained-observation-sha256.json"), JSON.pretty_generate(retained) + "\n")
File.write(File.join(recovery, "access-before-retry.json"), JSON.pretty_generate(access) + "\n")
destination = File.join(recovery, id)
FileUtils.mv(directory, destination)
hashes.each { |name, sha| raise "Preserved attempt changed" unless Digest::SHA256.file(File.join(destination, name)).hexdigest == sha }
retained.each { |name, sha| raise "Accepted observation changed" unless Digest::SHA256.file(File.join(root, "observations", name)).hexdigest == sha }
File.write(File.join(recovery, "disposition.json"), JSON.pretty_generate({
  "recorded_at" => Time.now.utc.iso8601, "id" => id, "classification" => "retryable_provider_endpoint_unavailable",
  "error_name" => "APIError", "status_code" => 503, "retryable" => true,
  "message" => errors.first.dig("data", "message"), "session_id" => session.dig("info", "id"),
  "decision" => "Preserve the interrupted provider-failed attempt and retry only this unaccepted observation under the user's standing infrastructure-recovery authority. No source-quality selection.",
  "retained_observations_unchanged" => 210, "source_commit" => m.fetch("source_commit"),
  "failed_attempt_sha256" => hashes, "retry_limit" => "One fresh retry now; if provider failure recurs, pause for availability/backoff rather than looping unboundedly." }) + "\n")
driver.ensure_account_idle!
lock.close
raise "Resume failed" unless system("systemctl", "--user", "start", m.fetch("generation_unit"))
receipt = { "resumed_at" => Time.now.utc.iso8601, "unit" => m.fetch("generation_unit"),
  "targeted_retry" => id, "retained_observations_unchanged" => 210, "source_commit" => m.fetch("source_commit") }
File.write(File.join(recovery, "resume.json"), JSON.pretty_generate(receipt) + "\n")
puts JSON.pretty_generate(receipt)

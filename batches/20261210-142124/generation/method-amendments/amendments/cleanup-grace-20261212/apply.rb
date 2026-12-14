require "json"
require "fileutils"
require "digest"
require "open3"
require "time"

root = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium"
repo = "/home/petert/llm_eval/experiment"
setup = "/home/petert/llm_para_campaigns/20261212-muse-ember11-cleanup-grace-check-v2"
id = "black-scholes_muse-ember-1.1-oc-medium_omp_r4"
m = JSON.parse(File.read(File.join(root, "campaign.json")))
check = JSON.parse(File.read(File.join(setup, "setup-check.json")))
raise "Qualification failed" unless check.dig("tests", "failures") == 0 && check.dig("tests", "errors") == 0 && check.dig("tests", "skips") == 0 && check["inferences_launched"] == 0
def checked(*args)
  out, err, status = Open3.capture3(*args)
  raise "Command failed: #{args.first}: #{err.lines.first}" unless status.success?
  out
end
pids, status = Open3.capture2("pgrep", "-u", "llmtest")
raise "Evaluation account busy" unless status.exitstatus == 1 && pids.empty?
raise "Service is not failed" unless checked("systemctl", "--user", "show", m.fetch("generation_unit"), "-p", "ActiveState", "--value").strip == "failed"
raise "Stop requested" if [root, m.fetch("queue_root")].any? { |path| File.exist?(File.join(path, "STOP")) }
lock = File.open("/tmp/local-evaluation-#{Process.uid}-performance.lock", "a")
raise "Another native workload is active" unless lock.flock(File::LOCK_EX | File::LOCK_NB)
progress = JSON.parse(File.read(File.join(root, "progress.json")))
raise "Unexpected failure" unless progress["completed"] == 132 && progress["status"] == "needs_review" && progress.fetch("error").start_with?("RuntimeError: Post-run cleanup exceeded 2.0s;")
raise "Wrong active attempt" unless File.read(File.join(root, "active-run-ids.txt")).strip == id
revision = checked("git", "-C", repo, "rev-parse", "HEAD").strip
raise "Qualification revision differs" unless revision == check.fetch("source_commit")
old = m.fetch("source_commit")
raise "Unexpected previous method" unless old == "2bf6c3c21357d1a2f32629d6880532854127d032"
changed = checked("git", "-C", repo, "diff", "--name-only", old, revision).lines.map(&:strip)
raise "Unexpected amendment scope" unless changed.sort == %w[README.md lib/generation_cleanup.rb test/test_generation_cleanup.rb].sort
m.fetch("files").each do |relative, sha|
  raise "Existing frozen source changed: #{relative}" unless Digest::SHA256.file(File.join(m.fetch("working_directory"), relative)).hexdigest == sha
end
records = Dir[File.join(root, "observations/*.json")].sort
raise "Unexpected retained count" unless records.size == 132
retained = records.to_h { |path| [File.basename(path), Digest::SHA256.file(path).hexdigest] }
directory = File.join(m.fetch("persistent_results"), id)
hashes = Dir[File.join(directory, "**/*")].select { |path| File.file?(path) }.to_h { |path| [path.delete_prefix(directory + "/"), Digest::SHA256.file(path).hexdigest] }
a = File.join(root, "amendments/cleanup-grace-20261212")
raise "Already amended" if File.exist?(a)
FileUtils.mkdir_p(a, mode: 0700)
%w[campaign.json preflight-review.json regression-tests.log setup-check.json progress.json].each { |name| FileUtils.cp(File.join(root, name), File.join(a, "before-#{name}")) }
queue = m.fetch("queue_root")
queue_path = File.join(queue, "queue.json")
FileUtils.cp(queue_path, File.join(a, "before-queue.json"))
FileUtils.cp(File.join(queue, "progress.json"), File.join(a, "before-queue-progress.json"))
FileUtils.cp(__FILE__, File.join(a, "apply.rb"))
File.write(File.join(a, "method.patch"), checked("git", "-C", repo, "diff", old, revision))
File.write(File.join(a, "original-log-tail.txt"), File.readlines(File.join(queue, "generation.log")).last(38).join)
File.write(File.join(a, "retained-observation-sha256.json"), JSON.pretty_generate(retained) + "\n")
File.write(File.join(a, "completed-attempt-sha256.json"), JSON.pretty_generate(hashes) + "\n")
changed.each do |relative|
  contents = checked("git", "-C", repo, "show", "#{revision}:#{relative}")
  [m.fetch("working_directory"), File.join(root, "method")].each { |destination| File.write(File.join(destination, relative), contents) }
  m.fetch("files")[relative] = Digest::SHA256.hexdigest(contents)
end
check.fetch("files").each { |relative, sha| raise "Qualification source differs: #{relative}" unless m.fetch("files").fetch(relative) == sha }
receipt = { "recorded_at" => Time.now.utc.iso8601, "from_commit" => old, "to_commit" => revision,
  "scope" => changed, "reason" => "Two completed observations exceeded the two-second post-run process reaping guard, then cleared. Allow at most five seconds; empty accounts still proceed immediately and the verified-empty postcondition is unchanged.",
  "original_error" => progress.fetch("error"),
  "unchanged" => "Model, effort, pinned CLI, prompt, task inputs/capabilities/isolation, token limit, four-hour generation budget and all recorded generation times.",
  "retained_observations" => 132, "completed_attempt_reused_without_rerun" => id,
  "qualification" => check.slice("checked_at", "tests", "inferences_launched") }
File.write(File.join(a, "receipt.json"), JSON.pretty_generate(receipt) + "\n")
FileUtils.cp_r(setup, File.join(a, "setup"))
FileUtils.cp(File.join(setup, "regression-tests.log"), root)
FileUtils.cp(File.join(setup, "setup-check.json"), root)
m["source_commit"] = revision
m["method_amendments"] = [*m.fetch("method_amendments"), receipt]
File.write(File.join(root, "campaign.json"), JSON.pretty_generate(m) + "\n")
q = JSON.parse(File.read(queue_path))
q["source_commit"] = revision
File.write(queue_path, JSON.pretty_generate(q) + "\n")
require File.join(m.fetch("working_directory"), "tools/opencode_campaign_queue")
driver = GenerationCampaign.new(root)
baseline = JSON.parse(File.read(File.join(root, "preflight-gate.json"))).fetch("preflights").first
records.each do |path|
  driver.observation(File.basename(path, ".json"), baseline: baseline)
  raise "Accepted observation changed" unless Digest::SHA256.file(path).hexdigest == retained.fetch(File.basename(path))
end
driver.cleanup_after_run!(id)
report = driver.observation(id, baseline: baseline)
raise "Completed attempt/accounting differs" unless report.fetch("outcome") == "completed" && report.fetch("usage_complete") && report.fetch("raw_total_seconds") == 1294.63
hashes.each { |relative, sha| raise "Completed attempt changed" unless Digest::SHA256.file(File.join(directory, relative)).hexdigest == sha }
File.write(File.join(a, "completed-attempt-admission.json"), JSON.pretty_generate(report) + "\n")
FileUtils.mv(File.join(root, "preflight-review.json"), File.join(a, "original-preflight-review.json"))
OpenCodeCampaignQueue.new(queue).review_preflight(root, m, driver)
driver.snapshot("running")
driver.ensure_account_idle!
lock.close
checked("systemctl", "--user", "start", m.fetch("generation_unit"))
resumed = { "resumed_at" => Time.now.utc.iso8601, "unit" => m.fetch("generation_unit"),
  "retained_observations" => 133, "source_commit" => revision, "no_generation_rerun" => true }
File.write(File.join(a, "resume.json"), JSON.pretty_generate(resumed) + "\n")
puts JSON.pretty_generate(resumed)

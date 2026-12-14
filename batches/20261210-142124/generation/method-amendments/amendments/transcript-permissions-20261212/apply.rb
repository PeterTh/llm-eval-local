require "json"
require "fileutils"
require "digest"
require "open3"
require "time"
require "shellwords"
require "tmpdir"

root = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium"
repo = "/home/petert/llm_eval/experiment"
setup = "/home/petert/llm_para_campaigns/20261212-muse-ember11-transcript-permissions-check"
id = "unstructured_muse-ember-1.1-oc-medium_omp_r2"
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
raise "Unexpected service state" unless checked("systemctl", "--user", "show", m.fetch("generation_unit"), "-p", "ActiveState", "--value").strip == "failed"
raise "Stop requested" if [root, m.fetch("queue_root")].any? { |path| File.exist?(File.join(path, "STOP")) }
lock = File.open("/tmp/local-evaluation-#{Process.uid}-performance.lock", "a")
raise "Another native workload is active" unless lock.flock(File::LOCK_EX | File::LOCK_NB)
revision = checked("git", "-C", repo, "rev-parse", "HEAD").strip
raise "Qualification revision differs" unless revision == check.fetch("source_commit")
old = m.fetch("source_commit")
raise "Unexpected previous method" unless old == "2009c4f4ee0350b87ac5930bd236dbf1ec879e3b"
changed = checked("git", "-C", repo, "diff", "--name-only", old, revision).lines.map(&:strip)
raise "Unexpected amendment scope" unless changed.sort == %w[lib/opencode_transcript_capture.rb test/test_opencode_transcript_capture.rb].sort
m.fetch("files").each do |relative, sha|
  raise "Existing frozen source changed: #{relative}" unless Digest::SHA256.file(File.join(m.fetch("working_directory"), relative)).hexdigest == sha
end
records = Dir[File.join(root, "observations/*.json")].sort
raise "Unexpected retained count" unless records.size == 54
retained = records.to_h { |path| [File.basename(path), Digest::SHA256.file(path).hexdigest] }
result = File.join(m.fetch("persistent_results"), id)
receipt_path = File.join(result, "opencode-transcript.txt")
raise "Unexpected receipt permissions" unless (File.lstat(receipt_path).mode & 0777) == 0600
source_files = Dir[File.join(result, "**/*")].select { |path| File.file?(path) && path != receipt_path }
hashes = source_files.to_h { |path| [path.delete_prefix(result + "/"), Digest::SHA256.file(path).hexdigest] }
a = File.join(root, "amendments/transcript-permissions-20261212")
queue = m.fetch("queue_root")
queue_path = File.join(queue, "queue.json")
if File.exist?(a)
  raise "Already amended" unless ARGV == ["--resume-before-mode-repair"] && !File.exist?(File.join(a, "receipt-permission-repair.json")) && !File.exist?(File.join(a, "receipt.json"))
  raise "Manifest changed since snapshot" unless File.binread(File.join(a, "before-campaign.json")) == File.binread(File.join(root, "campaign.json"))
  raise "Retained records changed" unless JSON.parse(File.read(File.join(a, "retained-observation-sha256.json"))) == retained
  FileUtils.mv(File.join(a, "apply.rb"), File.join(a, "apply-first-attempt.rb"))
else
  raise "Unexpected resume argument" unless ARGV.empty?
  FileUtils.mkdir_p(a, mode: 0700)
  %w[campaign.json preflight-review.json regression-tests.log setup-check.json progress.json].each { |name| FileUtils.cp(File.join(root, name), File.join(a, "before-#{name}")) }
  FileUtils.cp(queue_path, File.join(a, "before-queue.json"))
  FileUtils.cp(File.join(queue, "progress.json"), File.join(a, "before-queue-progress.json"))
end
FileUtils.cp(__FILE__, File.join(a, "apply.rb"))
mode_helper = "/tmp/repair_ember11_transcript_receipt_mode.rb"
FileUtils.cp(mode_helper, a)
File.write(File.join(a, "method.patch"), checked("git", "-C", repo, "diff", old, revision))
File.write(File.join(a, "retained-observation-sha256.json"), JSON.pretty_generate(retained) + "\n")
stage = Dir.mktmpdir(".ember11-receipt-permission-", "/home/petert")
File.chmod(0711, stage)
staged_receipt = File.join(stage, File.basename(receipt_path))
raise "Staging must preserve the inode on the same filesystem" unless File.stat(stage).dev == File.stat(receipt_path).dev
begin
  File.rename(receipt_path, staged_receipt)
  mode_repair = JSON.parse(checked("su", "-", "llmtest", "--shell=/bin/bash", "-c", Shellwords.join(["ruby", mode_helper, staged_receipt])))
  mode_repair["canonical_path"] = receipt_path
  mode_repair["note"] = "Receipt alone temporarily renamed on the same filesystem for its owner to chmod; historical-result directory access remained restricted."
ensure
  File.rename(staged_receipt, receipt_path) if File.exist?(staged_receipt) && !File.exist?(receipt_path)
  Dir.rmdir(stage) if Dir.empty?(stage)
end
File.write(File.join(a, "receipt-permission-repair.json"), JSON.pretty_generate(mode_repair) + "\n")
hashes.each { |relative, sha| raise "Completed attempt changed" unless Digest::SHA256.file(File.join(result, relative)).hexdigest == sha }
hashes["opencode-transcript.txt"] = mode_repair.fetch("sha256")
File.write(File.join(a, "completed-attempt-sha256.json"), JSON.pretty_generate(hashes) + "\n")
changed.each do |relative|
  contents = checked("git", "-C", repo, "show", "#{revision}:#{relative}")
  [m.fetch("working_directory"), File.join(root, "method")].each { |destination| File.write(File.join(destination, relative), contents) }
  m.fetch("files")[relative] = Digest::SHA256.hexdigest(contents)
end
check.fetch("files").each { |relative, sha| raise "Qualification source differs: #{relative}" unless m.fetch("files").fetch(relative) == sha }
receipt = { "recorded_at" => Time.now.utc.iso8601, "from_commit" => old, "to_commit" => revision,
  "scope" => changed, "reason" => "Publish transcript and integrity receipt with controller-readable 0644 permissions; protected temporary copies remain 0600.",
  "unchanged" => "Model, effort, pinned CLI, prompt, inputs, capabilities, isolation, output limit and task budget.",
  "retained_observations" => 54, "completed_attempt_reused_without_rerun" => id,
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
report = driver.observation(id, baseline: baseline)
raise "Completed attempt/accounting differs" unless report.fetch("outcome") == "completed" && report.fetch("usage_complete") && report["transcript_capture"]
cleanup = JSON.parse(File.read(File.join(root, "cleanup", id + ".json")))
raise "Cleanup incomplete" unless cleanup.fetch("verified_empty")
File.write(File.join(a, "completed-attempt-admission.json"), JSON.pretty_generate(report) + "\n")
FileUtils.mv(File.join(root, "preflight-review.json"), File.join(a, "original-preflight-review.json"))
OpenCodeCampaignQueue.new(queue).review_preflight(root, m, driver)
driver.snapshot("running")
lock.close
# The failed transient unit still exists. Starting it directly preserves its
# command/properties; reset-failed would unload it and require recreation.
checked("systemctl", "--user", "start", m.fetch("generation_unit"))
File.write(File.join(a, "resume.json"), JSON.pretty_generate({ "resumed_at" => Time.now.utc.iso8601,
  "unit" => m.fetch("generation_unit"), "retained_observations" => 55, "source_commit" => revision,
  "no_new_inference_for_completed_attempt" => true }) + "\n")
puts JSON.pretty_generate(receipt)

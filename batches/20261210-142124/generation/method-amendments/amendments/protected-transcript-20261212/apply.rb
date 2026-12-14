require "json"
require "fileutils"
require "digest"
require "open3"
require "time"

root = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium"
repo = "/home/petert/llm_eval/experiment"
setup = "/home/petert/llm_para_campaigns/20261212-muse-ember11-transcript-fix"
id = "unstructured_muse-ember-1.1-oc-medium_omp_r2"
manifest_path = File.join(root, "campaign.json")
manifest = JSON.parse(File.read(manifest_path))
check = JSON.parse(File.read(File.join(setup, "setup-check.json")))
raise "Qualification failed" unless check.dig("tests", "failures") == 0 && check.dig("tests", "errors") == 0 && check.dig("tests", "skips") == 0 && check["inferences_launched"] == 0
def checked(*args)
  out, err, status = Open3.capture3(*args)
  raise "Command failed: #{args.first}: #{err.lines.first}" unless status.success?
  out
end
pids, status = Open3.capture2("pgrep", "-u", "llmtest")
raise "Evaluation account busy" unless status.exitstatus == 1 && pids.empty?
lock = File.open("/tmp/local-evaluation-#{Process.uid}-performance.lock", "a")
raise "Another native workload is active" unless lock.flock(File::LOCK_EX | File::LOCK_NB)
raise "Campaign active" if checked("systemctl", "--user", "show", manifest.fetch("generation_unit"), "-p", "ActiveState", "--value").strip == "active"
revision = checked("git", "-C", repo, "rev-parse", "HEAD").strip
raise "Qualification revision differs" unless revision == check.fetch("source_commit")
old = manifest.fetch("source_commit")
raise "Unexpected previous method" unless old == "b0555d37eece765c47299a966c5bd1beb8c7291e"
changed = checked("git", "-C", repo, "diff", "--name-only", old, revision).lines.map(&:strip)
expected = %w[README.md lib/opencode_generation_observation.rb lib/opencode_transcript_capture.rb test/test_opencode_transcript_capture.rb tools/opencode_observation.rb]
raise "Unexpected amendment scope" unless changed.sort == expected.sort
amendment = File.join(root, "amendments/protected-transcript-20261212")
recovery = File.join(root, "recoveries/20261212-missing-transcript")
raise "Already amended" if File.exist?(amendment) || File.exist?(recovery)
FileUtils.mkdir_p([amendment, recovery], mode: 0700)
%w[campaign.json preflight-review.json regression-tests.log setup-check.json progress.json].each do |name|
  FileUtils.cp(File.join(root, name), File.join(amendment, "before-#{name}"))
end
queue = manifest.fetch("queue_root")
queue_path = File.join(queue, "queue.json")
FileUtils.cp(queue_path, File.join(amendment, "before-queue.json"))
FileUtils.cp(File.join(queue, "progress.json"), File.join(amendment, "before-queue-progress.json"))
FileUtils.cp(__FILE__, File.join(amendment, "apply.rb"))
File.write(File.join(amendment, "method.patch"), checked("git", "-C", repo, "diff", old, revision))
manifest.fetch("files").each do |relative, sha|
  raise "Existing frozen source changed: #{relative}" unless Digest::SHA256.file(File.join(manifest.fetch("working_directory"), relative)).hexdigest == sha
end
records = Dir[File.join(root, "observations/*.json")].sort
raise "Unexpected retained count" unless records.size == 54
retained = records.to_h { |path| [File.basename(path), Digest::SHA256.file(path).hexdigest] }
File.write(File.join(amendment, "retained-observation-sha256.json"), JSON.pretty_generate(retained) + "\n")
original = File.join(manifest.fetch("persistent_results"), id)
raise "Expected missing transcript" if File.exist?(File.join(original, "output.txt"))
native = JSON.parse(File.read(File.join(original, "opencode-process.txt")))
raise "Unexpected native outcome" unless native["exit_status"] == 0 && native["term_signal"].nil?
files = Dir[File.join(original, "**/*")].select { |path| File.file?(path) }
raise "Unexpected large attempt" unless files.sum { |path| File.size(path) } < 4 * 1024 * 1024
hashes = files.to_h { |path| [path.delete_prefix(original + "/"), Digest::SHA256.file(path).hexdigest] }
destination = File.join(recovery, id)
FileUtils.mv(original, destination)
hashes.each { |relative, sha| raise "Preserved attempt changed" unless Digest::SHA256.file(File.join(destination, relative)).hexdigest == sha }
FileUtils.cp(File.join(root, "cleanup", id + ".json"), File.join(recovery, "original-cleanup.json"))
File.write(File.join(recovery, "disposition.json"), JSON.pretty_generate({
  "recorded_at" => Time.now.utc.iso8601, "id" => id,
  "classification" => "infrastructure_transcript_capture_loss",
  "native_generation_completed" => true, "required_transcript_missing" => true,
  "retained_original" => destination, "sha256" => hashes,
  "decision" => "Targeted retry under the user's standing infrastructure-recovery approval; no source-quality selection and no other observation repeated.",
  "recovery_limit" => "The native metadata projection omits conversational/tool text, and private native state was cleaned after collection. Do not synthesize a replacement transcript." }) + "\n")
changed.each do |relative|
  contents = checked("git", "-C", repo, "show", "#{revision}:#{relative}")
  [manifest.fetch("working_directory"), File.join(root, "method")].each do |destination_root|
    File.write(File.join(destination_root, relative), contents)
  end
  manifest.fetch("files")[relative] = Digest::SHA256.hexdigest(contents)
end
check.fetch("files").each { |relative, sha| raise "Qualification source differs: #{relative}" unless manifest.fetch("files").fetch(relative) == sha }
receipt = { "recorded_at" => Time.now.utc.iso8601, "from_commit" => old, "to_commit" => revision,
  "scope" => changed, "reason" => "Protect verbatim native CLI output outside the model mount namespace while preserving the original live log; restore missing/changed workspace logs only after the agent stops.",
  "unchanged" => "Model, effort, pinned CLI binary, stock prompt/adapter, task inputs, capabilities, isolation, output limit and task budget.",
  "retained_observations" => 54, "targeted_retry" => id,
  "qualification" => check.slice("checked_at", "tests", "inferences_launched") }
File.write(File.join(amendment, "receipt.json"), JSON.pretty_generate(receipt) + "\n")
FileUtils.cp_r(setup, File.join(amendment, "setup"))
FileUtils.cp(File.join(setup, "regression-tests.log"), root)
FileUtils.cp(File.join(setup, "setup-check.json"), root)
manifest["source_commit"] = revision
manifest["method_amendments"] = [*manifest.fetch("method_amendments", []), receipt]
File.write(manifest_path, JSON.pretty_generate(manifest) + "\n")
queue_data = JSON.parse(File.read(queue_path))
queue_data["source_commit"] = revision
File.write(queue_path, JSON.pretty_generate(queue_data) + "\n")
require File.join(manifest.fetch("working_directory"), "tools/opencode_campaign_queue")
driver = GenerationCampaign.new(root)
baseline = JSON.parse(File.read(File.join(root, "preflight-gate.json"))).fetch("preflights").first
records.each do |path|
  retained_id = File.basename(path, ".json")
  driver.observation(retained_id, baseline: baseline)
  raise "Retained observation changed" unless Digest::SHA256.file(path).hexdigest == retained.fetch(File.basename(path))
end
review_path = File.join(root, "preflight-review.json")
FileUtils.mv(review_path, File.join(amendment, "original-preflight-review.json"))
OpenCodeCampaignQueue.new(queue).review_preflight(root, manifest, driver)
lock.close
checked("systemctl", "--user", "reset-failed", manifest.fetch("generation_unit"))
checked("systemctl", "--user", "start", manifest.fetch("generation_unit"))
File.write(File.join(amendment, "resume.json"), JSON.pretty_generate({ "resumed_at" => Time.now.utc.iso8601,
  "unit" => manifest.fetch("generation_unit"), "retry_id" => id, "retained_observations" => 54,
  "source_commit" => revision, "hourly_timer" => manifest.fetch("monitor_timer") }) + "\n")
puts JSON.pretty_generate(receipt)

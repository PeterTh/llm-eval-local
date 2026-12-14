require "json"
require "digest"
require "open3"
require "fileutils"
require "time"
root = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium"
m = JSON.parse(File.read(File.join(root, "campaign.json")))
a = File.join(root, "amendments/protected-transcript-20261212")
raise "Resume already recorded" if File.exist?(File.join(a, "resume.json"))
raise "Wrong method" unless m["source_commit"] == "2009c4f4ee0350b87ac5930bd236dbf1ec879e3b"
def checked(*args)
  out, err, status = Open3.capture3(*args)
  raise "Command failed: #{err}" unless status.success?
  out
end
pids, status = Open3.capture2("pgrep", "-u", "llmtest")
raise "Evaluation account busy" unless status.exitstatus == 1 && pids.empty?
raise "Unit exists; inspect instead of launching twice" unless checked("systemctl", "--user", "show", m.fetch("generation_unit"), "-p", "LoadState", "--value").strip == "not-found"
raise "Stop marker present" if [root, m.fetch("queue_root")].any? { |p| File.exist?(File.join(p, "STOP")) }
lock = File.open("/tmp/local-evaluation-#{Process.uid}-performance.lock", "a")
raise "Native workload active" unless lock.flock(File::LOCK_EX | File::LOCK_NB)
m.fetch("files").each do |relative, sha|
  raise "Method changed: #{relative}" unless Digest::SHA256.file(File.join(m.fetch("working_directory"), relative)).hexdigest == sha
end
retained = JSON.parse(File.read(File.join(a, "retained-observation-sha256.json")))
raise "Wrong retained count" unless retained.size == 54
retained.each do |name, sha|
  raise "Retained observation changed" unless Digest::SHA256.file(File.join(root, "observations", name)).hexdigest == sha
end
id = "unstructured_muse-ember-1.1-oc-medium_omp_r2"
raise "Retry already has canonical data" if File.exist?(File.join(m.fetch("persistent_results"), id))
runner = File.join(m.fetch("working_directory"), "tools/opencode_campaign_queue.rb")
command = ["systemd-run", "--user", "--unit=#{m.fetch('generation_unit')}", "--description=Serial Ember generation with protected transcript capture",
  "--property=Type=exec", "--property=WorkingDirectory=#{m.fetch('working_directory')}",
  "--setenv=PATH=/home/petert/.local/bin:/usr/local/cuda/bin:/usr/local/bin:/usr/bin:/bin",
  "--property=StandardOutput=append:#{m.fetch('queue_root')}/generation.log",
  "--property=StandardError=append:#{m.fetch('queue_root')}/generation.log",
  "/usr/bin/ruby", runner, "run", m.fetch("queue_root")]
lock.close
checked(*command)
receipt = { "resumed_at" => Time.now.utc.iso8601, "unit" => m.fetch("generation_unit"),
  "retry_id" => id, "retained_observations" => 54, "source_commit" => m.fetch("source_commit"),
  "hourly_timer" => m.fetch("monitor_timer"), "command" => command,
  "note" => "reset-failed unloaded the previous transient unit; it was recreated with the same queue and execution settings." }
File.write(File.join(a, "resume.json"), JSON.pretty_generate(receipt) + "\n")
FileUtils.cp(__FILE__, File.join(a, "resume.rb"))
puts JSON.pretty_generate(receipt.slice("resumed_at", "unit", "retry_id", "retained_observations", "source_commit"))

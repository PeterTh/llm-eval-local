require "json"
require "fileutils"
require "digest"
require "open3"
require "time"

root = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium"
repo = "/home/petert/llm_eval/experiment"
setup = "/home/petert/llm_para_campaigns/20261210-muse-ember11-preparation-event-fix"
manifest_path = File.join(root, "campaign.json")
manifest = JSON.parse(File.read(manifest_path))
check = JSON.parse(File.read(File.join(setup, "setup-check.json")))
raise "Qualification failed" unless check.dig("tests", "failures") == 0 && check.dig("tests", "errors") == 0 && check.dig("tests", "skips") == 0 && check["inferences_launched"] == 0
def checked(*args)
  out, err, status = Open3.capture3(*args)
  raise "Command failed: #{err}" unless status.success?
  out
end
pids, status = Open3.capture2("pgrep", "-u", "llmtest")
raise "Evaluation account busy" unless status.exitstatus == 1 && pids.empty?
revision = checked("git", "-C", repo, "rev-parse", "HEAD").strip
raise "Qualification revision differs" unless revision == check.fetch("source_commit")
old = manifest.fetch("source_commit")
raise "Already amended" unless old == "a1ddb7a21133b0d4d5a2972a056a26edc17ff976"
changed = checked("git", "-C", repo, "diff", "--name-only", old, revision).lines.map(&:strip)
expected = %w[README.md lib/opencode_generation_observation.rb lib/opencode_generation_recovery.rb test/test_opencode_generation.rb tools/opencode_observation.rb]
raise "Unexpected amendment scope" unless changed.sort == expected.sort
amendment = File.join(root, "amendments/event-collector-timeout-20261210")
raise "Amendment already exists" if File.exist?(amendment)
FileUtils.mkdir_p(amendment)
FileUtils.cp(manifest_path, File.join(amendment, "original-campaign.json"))
File.write(File.join(amendment, "method.patch"), checked("git", "-C", repo, "diff", old, revision))
manifest.fetch("files").each do |relative, sha|
  raise "Existing frozen source changed: #{relative}" unless Digest::SHA256.file(File.join(manifest.fetch("working_directory"), relative)).hexdigest == sha
end
changed.each do |relative|
  contents = checked("git", "-C", repo, "show", "#{revision}:#{relative}")
  [manifest.fetch("working_directory"), File.join(root, "method")].each do |destination|
    File.write(File.join(destination, relative), contents)
  end
  manifest.fetch("files")[relative] = Digest::SHA256.hexdigest(contents)
end
check.fetch("files").each { |relative, sha| raise "New qualification differs: #{relative}" unless manifest.fetch("files").fetch(relative) == sha }
receipt = { "recorded_at" => Time.now.utc.iso8601, "from_commit" => old, "to_commit" => revision,
  "scope" => changed, "reason" => "Remove the passive SSE collector idle-read timeout and automatic reconnect; admit hash-bound recovery from complete native accounting events and no-retry SDK invocation evidence.",
  "unchanged" => "Model, effort, binary, stock prompt/adapter, task inputs, tools, isolation, output limit and task budget. Original completed observation is reused; no inference is repeated.",
  "qualification" => check.slice("checked_at", "tests", "inferences_launched") }
File.write(File.join(amendment, "receipt.json"), JSON.pretty_generate(receipt) + "\n")
FileUtils.cp(__FILE__, File.join(amendment, "apply.rb"))
FileUtils.cp_r(setup, File.join(amendment, "setup"))
FileUtils.cp(File.join(setup, "regression-tests.log"), root)
FileUtils.cp(File.join(setup, "setup-check.json"), root)
manifest["source_commit"] = revision
manifest["method_amendments"] = [receipt]
File.write(manifest_path, JSON.pretty_generate(manifest) + "\n")
unit = "llm-ember11-oc-preflight-continuation-20261210-142124.service"
command = ["systemd-run", "--user", "--unit=#{unit}", "--property=Type=exec",
  "--property=WorkingDirectory=#{manifest.fetch('working_directory')}", "--property=LimitNOFILE=1048576:1048576",
  "--setenv=PATH=/home/petert/.local/bin:/usr/local/cuda/bin:/usr/local/bin:/usr/bin:/bin",
  "--property=StandardOutput=append:#{root}/preflight.log", "--property=StandardError=append:#{root}/preflight.log",
  "/usr/bin/flock", "-n", "/tmp/local-evaluation-#{Process.uid}-performance.lock", "/usr/bin/ruby",
  File.join(manifest.fetch("working_directory"), "tools/generation_campaign.rb"), "preflight", root]
puts checked(*command)
File.write(File.join(amendment, "continuation.json"), JSON.pretty_generate({ "unit" => unit, "launched_at" => Time.now.utc.iso8601, "command" => command }) + "\n")
puts JSON.pretty_generate(receipt)

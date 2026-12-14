require "json"
require "fileutils"
require "open3"
require "shellwords"
require "digest"
require "time"

campaign = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium"
queue = "/home/petert/llm_para_campaigns/20261210-151307-opencode-go-queue"
id = "nbody_muse-ember-1.1-oc-medium_hybrid_r1"
progress = JSON.parse(File.read(File.join(campaign, "progress.json")))
raise "Active observation changed" unless progress["active_id"] == id && progress["completed"] == 39
record = File.join(campaign, "diagnostics/20261211-nbody-hybrid-r1-harness-hang")
archive_root = "/SSD-local/llm-eval-reproducible/petert/ember11-harness-hang-20261211"
raise "Evidence already exists" if File.exist?(record) || File.exist?(archive_root)
FileUtils.mkdir_p(record, mode: 0700)
FileUtils.mkdir_p(archive_root, mode: 0700)
FileUtils.cp(__FILE__, File.join(record, "capture.rb"))
FileUtils.cp("/tmp/inspect_ember11_active_state.rb", File.join(record, "inspect.rb"))
out, err, status = Open3.capture3("su", "-", "llmtest", "--shell=/bin/bash", "-c", "ruby /tmp/inspect_ember11_active_state.rb")
File.write(File.join(record, "read-only-state.jsonl"), out)
raise "Inspection failed: #{err.lines.first}" unless status.success?
out, status = Open3.capture2("ps", "-u", "llmtest", "-o", "pid,ppid,etime,time,pcpu,rss,stat,comm", "--sort=pid")
raise "Process inspection failed" unless status.success?
File.write(File.join(record, "processes.txt"), out)
state = "/tmp/opencode-observation-20261211-198205-nukk98/private"
spec = JSON.parse(File.read(File.join(File.dirname(state), "spec.json")))
raise "Observation identity changed" unless spec["id"] == id
names = %w[prepared.json opencode-config.txt opencode-events.txt server.log data/opencode/log/opencode.log data/opencode/opencode.db data/opencode/opencode.db-wal data/opencode/opencode.db-shm]
archive = File.join(archive_root, "native-state-without-credentials.tar.gz")
command = Shellwords.join(["tar", "-czf", "-", "-C", state, *names])
File.open(archive, "wb", 0600) do |file|
  Open3.popen3("su", "-", "llmtest", "--shell=/bin/bash", "-c", command) do |input, output, error, wait|
    input.close
    error_reader = Thread.new { error.read }
    IO.copy_stream(output, file)
    result = wait.value
    message = error_reader.value
    raise "Native evidence archive failed: #{message.lines.first}" unless result.success?
  end
end
workspace = spec.fetch("workspace")
sources = Dir[File.join(workspace, "**/*")].select do |path|
  relative = path.delete_prefix(workspace + "/")
  File.file?(path) && relative !~ %r{(?:\A|/)(?:build[^/]*|\.git)(?:/|\z)} &&
    (relative == "output.txt" || relative.match?(/\.(?:cpp|cu|h|hpp|cuh)\z/) || File.basename(path) == "CMakeLists.txt")
end
hashes = sources.to_h do |path|
  relative = path.delete_prefix(workspace + "/")
  target = File.join(record, "partial-output", relative)
  FileUtils.mkdir_p(File.dirname(target))
  FileUtils.cp(path, target)
  [relative, { "sha256" => Digest::SHA256.file(target).hexdigest, "bytes" => File.size(target) }]
end
receipt = { "recorded_at" => Time.now.utc.iso8601, "id" => id, "completed" => 39,
  "status" => "apparent_harness_hang_awaiting_operator_disposition",
  "evidence" => "Pending bash tool; shell is a zombie with no active benchmark descendants; OpenCode main thread busy; authenticated local health request timed out; native message/event state unchanged since 16:28 UTC.",
  "native_archive" => { "path" => archive, "bytes" => File.size(archive), "sha256" => Digest::SHA256.file(archive).hexdigest,
    "scope" => names, "credentials_excluded" => true, "snapshot_note" => "Read-only live diagnostic snapshot; not a completion or usage-recovery assertion." },
  "partial_source_and_transcript" => hashes,
  "actions" => "No process termination, model reinvocation, source edit, clock adjustment or harness change. Awaiting user decision between a targeted infrastructure retry and retaining an agent-system timeout." }
File.write(File.join(record, "receipt.json"), JSON.pretty_generate(receipt) + "\n")
puts JSON.pretty_generate(receipt.slice("recorded_at", "id", "status", "native_archive", "actions"))

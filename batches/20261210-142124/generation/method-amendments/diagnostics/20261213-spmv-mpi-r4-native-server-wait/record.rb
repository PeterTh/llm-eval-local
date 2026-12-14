require "json"
require "fileutils"
require "open3"
require "time"
require "shellwords"

root = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium"
id = "spmv_muse-ember-1.1-oc-medium_mpi_r4"
progress = JSON.parse(File.read(File.join(root, "progress.json")))
raise "Observation changed" unless progress["status"] == "running" && progress["active_id"] == id
destination = File.join(root, "diagnostics/20261213-spmv-mpi-r4-native-server-wait")
raise "Diagnostic already recorded" if File.exist?(destination)
FileUtils.mkdir_p(destination, mode: 0700)
FileUtils.cp(__FILE__, File.join(destination, "record.rb"))
FileUtils.cp(File.join(root, "progress.json"), File.join(destination, "progress.json"))
processes, status = Open3.capture2("ps", "-u", "llmtest", "-o", "pid,ppid,stat,etime,time,pcpu,rss,comm")
raise "Process inspection failed" unless status.success?
File.write(File.join(destination, "processes.txt"), processes)
args = ["ruby", "/tmp/inspect_ember11_live.rb", "/tmp/opencode-observation-20261213-1072460-hnf564/spec.json", "1072568"]
output, error, status = Open3.capture3("su", "-", "llmtest", "--shell=/bin/bash", "-c", Shellwords.join(args))
File.write(File.join(destination, "bounded-health-and-native-state.txt"), output + error)
File.write(File.join(destination, "receipt.json"), JSON.pretty_generate({
  "recorded_at" => Time.now.utc.iso8601, "id" => id, "inspection_exit_status" => status.exitstatus,
  "status" => "Observed native server unresponsiveness; attempt remains running under its original budget.",
  "action" => "Read-only bounded diagnostics only. No process signal, source edit, retry or elapsed-time adjustment.",
  "precedent" => "N-body/hybrid r1 recovered after a similar quiet interval and was retained without retry.",
  "next_check" => "Recheck around 2026-12-13 03:50 UTC before deciding on any intervention." }) + "\n")
puts destination

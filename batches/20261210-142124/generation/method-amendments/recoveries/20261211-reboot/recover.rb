#!/usr/bin/env ruby
# frozen_string_literal: true
require "json"
require "digest"
require "fileutils"
require "open3"
require "shellwords"
require "time"
$stdout.sync = true

ROOT = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium"
RECOVERY = File.join(ROOT, "recoveries/20261211-reboot")
ID = "roomsim_muse-ember-1.1-oc-medium_omp_r1"
MANIFEST = JSON.parse(File.read(File.join(ROOT, "campaign.json")))
QUEUE = MANIFEST.fetch("queue_root")
RUNTIME = MANIFEST.fetch("working_directory")
UNIT = MANIFEST.fetch("generation_unit")
require File.join(RUNTIME, "tools/generation_campaign")

def checked(*args)
  out, err, status = Open3.capture3(*args)
  raise "Command failed (#{args.first}): #{err.lines.first}" unless status.success?
  out
end

def write_json(name, value)
  target = File.join(RECOVERY, name)
  raise "Refusing to overwrite #{target}" if File.exist?(target)
  File.write(target, JSON.pretty_generate(value) + "\n")
end

def account_idle!
  out, status = Open3.capture2("pgrep", "-u", "llmtest")
  raise "Evaluation account is busy" unless status.exitstatus == 1 && out.empty?
end

def settings
  Dir["/sys/devices/system/cpu/cpufreq/policy*"].sort.to_h do |path|
    [File.basename(path), %w[scaling_driver scaling_governor scaling_min_freq scaling_max_freq].to_h do |key|
      [key, File.read(File.join(path, key)).strip]
    end]
  end
end

def verify_snapshot!
  MANIFEST.fetch("files").each do |relative, digest|
    raise "Frozen method changed: #{relative}" unless Digest::SHA256.file(File.join(RUNTIME, relative)).hexdigest == digest
  end
  MANIFEST.fetch("benchmark_files").each do |relative, digest|
    path = File.join(MANIFEST.fetch("runtime_root"), "benchmarks", relative)
    raise "Sequential input changed: #{relative}" unless Digest::SHA256.file(path).hexdigest == digest
  end
  raise "Pinned executable changed" unless Digest::SHA256.file(MANIFEST.fetch("opencode_binary")).hexdigest == MANIFEST.fetch("opencode_binary_sha256")
end

def verify_completed!
  driver = GenerationCampaign.new(ROOT)
  baseline = JSON.parse(File.read(File.join(ROOT, "preflight-gate.json"))).fetch("preflights").first
  records = Dir[File.join(ROOT, "observations/*.json")].sort
  raise "Unexpected completed count" unless records.size == 10
  records.map do |path|
    id = File.basename(path, ".json")
    report = driver.observation(id, baseline: baseline)
    raise "Completed observation not reusable: #{id}" unless report["outcome"] == "completed" && report["usage_complete"]
    cleanup = JSON.parse(File.read(File.join(ROOT, "cleanup", "#{id}.json")))
    raise "Missing previous cleanup: #{id}" unless cleanup["verified_empty"]
    { "id" => id, "observation_sha256" => Digest::SHA256.file(path).hexdigest,
      "source_sha256" => Dir[File.join(MANIFEST.fetch("persistent_results"), id, "**/*")].sort.select do |file|
        File.file?(file) && (file.match?(/\.(?:cpp|cu|h|hpp|c|cuh)\z/) || File.basename(file) == "CMakeLists.txt")
      end.to_h { |file| [file.delete_prefix(MANIFEST.fetch("persistent_results") + "/"), Digest::SHA256.file(file).hexdigest] } }
  end
end

begin
mode = ARGV.fetch(0)
raise "Expected prepare or resume" unless %w[prepare resume].include?(mode)
account_idle!
state = checked("systemctl", "--user", "show", UNIT, "-p", "ActiveState", "--value").strip
raise "Campaign is already active" if %w[active activating].include?(state)
lock = File.open("/tmp/local-evaluation-#{Process.uid}-performance.lock", "a")
raise "Another native workload is active" unless lock.flock(File::LOCK_EX | File::LOCK_NB)
queue_lock = File.open(File.join(QUEUE, "queue.lock"), "a")
raise "Queue is active" unless queue_lock.flock(File::LOCK_EX | File::LOCK_NB)
verify_snapshot!
completed = verify_completed!
cpu = settings
raise "Unexpected CPU policy" unless cpu.size == 256 && cpu.values.all? do |p|
  p.values_at("scaling_governor", "scaling_min_freq", "scaling_max_freq") == %w[performance 2000000 2000000]
end

if mode == "prepare"
  raise "Recovery already exists" if File.exist?(RECOVERY)
  FileUtils.mkdir_p(RECOVERY, mode: 0700)
  FileUtils.cp(__FILE__, File.join(RECOVERY, "recover.rb"))
  %w[progress.json campaign.json active-run-ids.txt].each { |name| FileUtils.cp(File.join(ROOT, name), File.join(RECOVERY, "before-#{name}")) }
  FileUtils.cp(File.join(QUEUE, "progress.json"), File.join(RECOVERY, "before-queue-progress.json"))
  FileUtils.cp(File.join(QUEUE, "queue.json"), File.join(RECOVERY, "before-queue.json"))
  write_json("completed-verified.json", completed)
  write_json("host.json", {
    "checked_at" => Time.now.utc.iso8601, "boot_id" => File.read("/proc/sys/kernel/random/boot_id").strip,
    "boot_started" => checked("uptime", "-s").strip, "kernel" => checked("uname", "-r").strip,
    "cpu_policies" => cpu,
    "cpu_policy_authority" => "User confirmed on 2026-12-11 that 2.0/2.0 GHz is intentional and was the actual experimental setting; no frequency changes were made.",
    "ssd" => JSON.parse(checked("findmnt", "-J", "-T", "/SSD-local", "-o", "TARGET,SOURCE,FSTYPE,OPTIONS")),
    "gpus" => checked("nvidia-smi", "--query-gpu=index,name,uuid,pci.bus_id,driver_version,power.limit", "--format=csv"),
    "user_lingering" => checked("loginctl", "show-user", "petert", "-p", "Linger").strip })

  workspace = File.join(MANIFEST.fetch("workspace"), ID)
  raise "Unexpected canonical partial output" if File.exist?(File.join(MANIFEST.fetch("persistent_results"), ID))
  allowed = %w[common/hash.hpp common/results_output.hpp output.txt roomsim/CMakeLists.txt roomsim/roomsim.cpp]
  files = Dir[File.join(workspace, "**/*")].select { |p| File.file?(p) }.sort
  raise "Unexpected interrupted contents" unless files.map { |p| p.delete_prefix(workspace + "/") } == allowed
  raise "Unexpected large interrupted contents" unless files.sum { |p| File.size(p) } < 8 * 1024 * 1024
  hashes = files.to_h { |p| [p.delete_prefix(workspace + "/"), { "sha256" => Digest::SHA256.file(p).hexdigest, "bytes" => File.size(p) }] }
  rows = File.readlines(File.join(workspace, "output.txt")).filter_map { |line| JSON.parse(line) rescue nil }
  terminal = rows.select { |r| r["type"] == "step_finish" }.last
  raise "Potentially completed observation; investigate before retrying" unless terminal.dig("part", "reason") == "tool-calls" && rows.last["type"] == "reasoning"
  leftovers = Dir["/tmp/opencode-observation-*/spec.json"].select do |p|
    JSON.parse(File.read(p))["workspace"] == workspace
  end
  raise "Private native state survived; preserve it before retrying" unless leftovers.empty?
  destination = File.join(RECOVERY, "interrupted-output")
  FileUtils.mv(workspace, destination)
  hashes.each do |relative, info|
    raise "Archived partial changed" unless Digest::SHA256.file(File.join(destination, relative)).hexdigest == info.fetch("sha256")
  end
  write_json("interruption.json", {
    "recorded_at" => Time.now.utc.iso8601, "id" => ID, "classification" => "host_outage_interruption",
    "completed_observations_preserved" => completed.size,
    "partial_output" => destination, "files" => hashes,
    "session_id" => rows.last["sessionID"], "last_event_at" => Time.at(rows.last.fetch("timestamp") / 1000.0).utc.iso8601(3),
    "completed_accounting_events" => rows.count { |r| r["type"] == "step_finish" },
    "native_private_state" => "No corresponding /tmp state survives the reboot; full request accounting/completion cannot be recovered.",
    "disposition" => "Retain partial original evidence outside canonical results and rerun only this host-interrupted observation from the unchanged sequential input. No completed observation is repeated; not classified as a model failure." })
  puts "Preserved interrupted output and verified all ten completed observations."

  probe = ["ruby", File.join(RUNTIME, "tools/check_generation_filesystem.rb"), MANIFEST.fetch("opencode_binary"), "muse-ember-1.1-oc-medium"]
  out, err, status = Open3.capture3("su", "-", "llmtest", "--shell=/bin/bash", "-c", Shellwords.join(probe))
  File.write(File.join(RECOVERY, "isolation-probe.log"), out + err)
  raise "Zero-inference isolation probe failed; inspect retained log" unless status.success?
  isolation = JSON.parse(out.lines.last)
  raise "Unexpected probe scope" unless isolation["inferences_launched"] == 0 && isolation["cuda_probe"] == "cuda=7" && isolation.fetch("hybrid_probe").lines.size == 2
  access_command = ["ruby", File.join(RUNTIME, "tools/opencode_go_access.rb"), "opencode-go/muse-ember-1.1-free", MANIFEST.fetch("opencode_auth_file")]
  access = JSON.parse(checked("su", "-", "llmtest", "--shell=/bin/bash", "-c", Shellwords.join(access_command)))
  raise "Free route unavailable" unless access["available"] && access["free_only"]
  write_json("access.json", access)
  account_idle!
  write_json("ready.json", { "checked_at" => Time.now.utc.iso8601, "inferences_launched" => 0,
    "completed_observations_verified" => completed.size, "source_commit" => MANIFEST.fetch("source_commit"),
    "frozen_method_and_input_verified" => true, "isolation" => isolation,
    "cpu_policy" => "performance; min=max=2000000 kHz, user-confirmed intended setting",
    "next_observation" => ID })
  puts "Post-reboot isolation, MPI/OpenMP, CUDA and subscription-access checks passed."
else
  raise "Recovery not qualified" unless File.file?(File.join(RECOVERY, "ready.json"))
  raise "Already resumed" if File.exist?(File.join(RECOVERY, "resume.json"))
  raise "Completed results changed since recovery" unless JSON.parse(File.read(File.join(RECOVERY, "completed-verified.json"))) == completed
  raise "Partial workspace still present" if File.exist?(File.join(MANIFEST.fetch("workspace"), ID))
  raise "Stop marker present" if [ROOT, QUEUE].any? { |p| File.exist?(File.join(p, "STOP")) }
  runner = File.join(RUNTIME, "tools/opencode_campaign_queue.rb")
  command = ["systemd-run", "--user", "--unit=#{UNIT}", "--description=Resumed serial Ember generation after host outage",
    "--property=Type=exec", "--property=WorkingDirectory=#{RUNTIME}",
    "--setenv=PATH=/home/petert/.local/bin:/usr/local/cuda/bin:/usr/local/bin:/usr/bin:/bin",
    "--property=StandardOutput=append:#{QUEUE}/generation.log", "--property=StandardError=append:#{QUEUE}/generation.log",
    "/usr/bin/ruby", runner, "run", QUEUE]
  queue_lock.close
  lock.close
  checked(*command)
  monitor = MANIFEST.fetch("monitor_unit").delete_suffix(".service")
  monitor_command = ["systemd-run", "--user", "--unit=#{monitor}", "--description=Hourly low-perturbation Ember campaign status",
    "--on-active=1h", "--on-unit-active=1h", "--timer-property=AccuracySec=1min", "--property=Type=oneshot",
    "--property=StandardOutput=append:#{ROOT}/hourly-monitor.log", "--property=StandardError=append:#{ROOT}/hourly-monitor.log",
    "/usr/bin/ruby", runner, "status", QUEUE]
  checked(*monitor_command)
  write_json("resume.json", { "resumed_at" => Time.now.utc.iso8601, "unit" => UNIT,
    "queue_root" => QUEUE, "preserved_completed" => completed.size, "retried_id" => ID,
    "generation_command" => command, "monitor_command" => monitor_command,
    "monitor_note" => "Hourly detached status recorder plus active assistant checks; recorder does not wake the assistant.",
    "recovery_script_sha256" => Digest::SHA256.file(__FILE__).hexdigest })
  puts "Detached generation and hourly status timer resumed."
end
ensure
  queue_lock&.close unless queue_lock&.closed?
  lock&.close unless lock&.closed?
end

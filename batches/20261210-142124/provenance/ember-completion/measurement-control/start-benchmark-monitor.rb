# frozen_string_literal: true
require "json"
require "open3"
require "fileutils"
require "digest"
require "time"

campaign = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation"
scratch = __dir__
unit = "llm-muse-ember11-benchmark-monitor-20261213"
receipt = File.join(campaign, "benchmark-monitor-launch.json")
raise "Monitor already configured" if File.exist?(receipt)
launch = JSON.parse(File.read(File.join(campaign, "benchmark-launch.json")))
state, status = Open3.capture2("systemctl", "--user", "show", launch.fetch("unit"), "--property=ActiveState", "--value")
raise "Benchmark service is not active" unless status.success? && state.strip == "active"
driver = File.join(scratch, "benchmark-monitor.rb")
raise "Monitor source differs" unless Digest::SHA256.file(driver).hexdigest == Digest::SHA256.file(File.join(campaign, "measurement-control", "benchmark-monitor.rb")).hexdigest
log = File.join(campaign, "benchmark-monitor.log")
raise "Monitor timer launch failed" unless system("systemd-run", "--user", "--unit=#{unit}",
  "--description=Hourly read-only Muse Ember 1.1 OpenCode Medium benchmark status and ETA",
  "--on-active=1h", "--on-unit-active=1h", "--timer-property=AccuracySec=1min",
  "--property=WorkingDirectory=#{scratch}", "--property=StandardOutput=append:#{log}",
  "--property=StandardError=append:#{log}", "/usr/bin/ruby", driver)
raise "Initial monitor failed" unless system("/usr/bin/ruby", driver)
report = {
  "created_at" => Time.now.utc.iso8601, "timer" => "#{unit}.timer",
  "interval_seconds" => 3600, "driver_sha256" => Digest::SHA256.file(driver).hexdigest,
  "policy" => "Read-only recorded-state checks and ETA. Timer does not wake the assistant, run benchmarks, retry failures or change sources. Active assistant watch handles completion and exceptional states."
}
File.write(receipt, JSON.pretty_generate(report) + "\n")
FileUtils.cp(__FILE__, File.join(campaign, File.basename(__FILE__)))
puts JSON.pretty_generate(report)

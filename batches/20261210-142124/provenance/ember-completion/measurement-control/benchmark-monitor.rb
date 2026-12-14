# frozen_string_literal: true

# Lightweight hourly status only: no builds, generated executions or retries.
require "json"
require "yaml"
require "time"
require "open3"
require "fileutils"
require_relative "benchmark-eta"

campaign = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation"
run = "/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q/validation-run-observer-v3"
unit = "llm-muse-ember11-benchmark-20261213.service"
timer = "llm-muse-ember11-benchmark-monitor-20261213.timer"
progress = JSON.parse(File.read(File.join(campaign, "benchmark-progress.json")))
results_path = File.join(run, "benchmark/benchmark_full_results.yaml")
results = File.file?(results_path) ? YAML.safe_load(File.read(results_path), aliases: true) : {}
output, command_status = Open3.capture2e("systemctl", "--user", "show", unit,
  "--property=ActiveState", "--property=SubState", "--property=Result")
raise "Cannot inspect benchmark service: #{output}" unless command_status.success?
service = output.lines.to_h { |line| line.strip.split("=", 2) }
report_path = File.join(campaign, "benchmark-completion-review.json")
health = if progress.fetch("phase") == "stopped"
           "needs_review"
         elsif File.file?(report_path) && JSON.parse(File.read(report_path)).fetch("verification") == "passed"
           "complete"
         elsif !%w[active activating].include?(service.fetch("ActiveState"))
           "unexpected_stop"
         else
           "running"
         end
status = {
  "checked_at" => Time.now.utc.iso8601, "monitor_health" => health,
  "expected" => 211, "completed" => results.size,
  "successful" => results.count { |_id, record| record.first == true },
  "failed_ids" => results.filter_map { |id, record| id unless record.first == true },
  "eta" => Ember11MediumBenchmarkETA.from_run(run, results),
  "driver_progress" => progress, "service" => service,
  "policy" => "Hourly recorded-state check only; no program reruns, source edits or automatic recovery"
}
if ARGV == ["--dry-run"]
  puts JSON.pretty_generate(status)
  exit
end
raise "Only --dry-run is supported" unless ARGV.empty?
temporary = File.join(campaign, "benchmark-monitor-status.json.tmp.#{Process.pid}")
File.write(temporary, JSON.pretty_generate(status) + "\n")
File.rename(temporary, File.join(campaign, "benchmark-monitor-status.json"))
history = File.join(campaign, "benchmark-monitor-observations")
FileUtils.mkdir_p(history)
File.write(File.join(history, "#{Time.now.utc.strftime('%Y%m%dT%H%M%SZ')}.json"), JSON.pretty_generate(status) + "\n")
puts JSON.pretty_generate(status)
system("systemctl", "--user", "stop", timer) unless health == "running"

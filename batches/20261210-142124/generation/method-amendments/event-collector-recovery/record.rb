require "json"
require "digest"
require "open3"
require "fileutils"
require "time"
require "/home/petert/llm_eval/experiment/lib/opencode_generation_observation"

root = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium"
directory = "/home/petert/llm_para_experiments/20261210-142124/black-scholes_muse-ember-1.1-oc-medium_omp_r1"
path = File.join(directory, OpenCodeGenerationRecovery::FILENAME)
raise "Recovery already exists" if File.exist?(path)
out, err, status = Open3.capture3("su", "-", "llmtest", "--shell=/bin/bash", "-c", "ruby /tmp/ember11-export-recovery.rb")
raise "Export failed: #{err}" unless status.success?
record = JSON.parse(out).merge("schema_version" => 1, "reason" => "event_collector_read_timeout",
  "decision" => "retain_completed_native_observation", "recorded_at" => Time.now.utc.iso8601,
  "run_id" => File.basename(directory), "session_id" => "ses_d9faa4696ffeRjA1uAqahIcrXe",
  "opencode_version" => OpenCodeHarness::VERSION, "binary_sha256" => OpenCodeHarness::BINARY_SHA256,
  "metadata_sha256" => OpenCodeGenerationRecovery::METADATA.to_h { |name| [name, Digest::SHA256.file(File.join(directory, name)).hexdigest] },
  "retry_evidence" => "Pinned 1.19.3 LLM.run logs each stream invocation. SessionRetry re-enters it; AI SDK maxRetries defaults to zero. Exactly one stream within each of 26 completed assistant messages; native log has no errors. No scheduled retry wait occurred.",
  "unchanged" => "All original source, transcript, native session, partial SSE events, process receipts and timing remain byte-identical. No additional inference.")
File.write(path, JSON.pretty_generate(record) + "\n")
report = OpenCodeGenerationObservation.read(directory, model: "opencode-go/muse-ember-1.1-free", effort: "medium")
target = File.join(root, "event-collector-recovery")
FileUtils.mkdir_p(target)
FileUtils.cp(__FILE__, File.join(target, "record.rb"))
FileUtils.cp("/tmp/ember11-export-recovery.rb", File.join(target, "export.rb"))
File.write(File.join(target, "verification.json"), JSON.pretty_generate(report) + "\n")
puts JSON.pretty_generate(report.slice("id", "outcome", "total_seconds", "retry_count", "total_tokens", "usage_complete", "event_collection_recovery"))

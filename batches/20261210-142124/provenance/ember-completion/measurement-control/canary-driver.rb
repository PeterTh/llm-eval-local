# frozen_string_literal: true

$stdout.sync = true
require "/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q/ember11-benchmark-evidence"
require "/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q/benchmark-orchestration"

scratch = "/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q"
campaign = "/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation"
run = "/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q/validation-run-observer-v3"
phase = "verify_revalidation"
checkpoint = lambda do |extra = {}|
  LocalEvaluation.atomic_write(File.join(campaign, "canary-progress.json"), JSON.pretty_generate({
    "updated_at" => Time.now.utc.iso8601, "pid" => Process.pid, "phase" => phase,
    "driver_sha256" => LocalEvaluation.sha256_file(__FILE__)
  }.merge(extra)) + "\n")
end
begin
  checkpoint.call
  review = JSON.parse(File.read(File.join(campaign, "revalidation-completion-review.json")))
  raise "Revalidation gate not passed" unless review.fetch("verification") == "passed" && review.fetch("native_scientific_validation_passed") == YAML.safe_load_file("/home/petert/llm_timing_fixes/20261213-muse-ember11-opencode-medium-final/manifest.yaml").fetch("record_count")
  raise "Resolved timing gate not passed" unless JSON.parse(File.read(File.join(campaign, "audit-completion-review.json"))).fetch("passed")
  phase = "prepare_inherited_configuration"
  checkpoint.call
  BenchmarkValidationBatch.prepare(run_dir: run,
    baseline_config: "/home/petert/llm_para_local_evaluation/20260819-003427/benchmark_config.yaml",
    corrections: "/home/petert/llm_timing_fixes/20261213-muse-ember11-opencode-medium-final",
    corrected_validation: "/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q/corrected-validation-run",
    original_backup: File.join(scratch, "original-backup"), canary_model: "muse-ember-1.1-oc-medium")
  phase = "preflight"
  checkpoint.call
  native_driver = File.join(scratch, "local-evaluation-driver.rb")
  raise "Preflight failed" unless system(RbConfig.ruby, native_driver, "preflight", "--run-dir=#{run}")
  phase = "reusable_canaries"
  checkpoint.call
  raise "Canary execution failed" unless system(RbConfig.ruby, native_driver, "benchmark", "--run-dir=#{run}",
    "--ids-file=#{run}/benchmark-campaign/canary-ids.txt")
  phase = "verify_canaries"
  checkpoint.call
  raise "Canary verification failed" unless system(RbConfig.ruby, File.join(scratch, "verify-benchmark-records.rb"), "canary")
  phase = "awaiting_canary_inspection"
  checkpoint.call
rescue Exception => error
  stopped_phase = phase
  phase = "stopped"
  checkpoint.call("stopped_phase" => stopped_phase, "error" => "#{error.class}: #{error.message}")
  raise
ensure
  EmberBenchmarkEvidence.retain(run: run, destination: "/home/petert/llm_para_local_evaluation/20261213-muse-ember11-opencode-medium-validation-observer-v3",
    receipt: File.join(campaign, "canary-evidence-retention.json"))
end

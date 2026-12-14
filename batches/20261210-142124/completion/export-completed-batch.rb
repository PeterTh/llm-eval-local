# frozen_string_literal: true

# Compact evidence export only; execute after the benchmark service has exited.
require 'json'
require 'open3'
require 'fileutils'
require 'digest'
require 'time'

evaluation = '/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation'
campaign = File.dirname(evaluation)
config = JSON.parse(File.read(File.join(evaluation, 'measurement-campaign.json')))
scratch = config.fetch('scratch_root')
root = File.join(scratch, 'artifact')
batch_id = '20261210-142124'
batch = File.join(root, 'batches', batch_id)
native = File.join(scratch, 'validation-run-observer-v3')
audit = '/home/petert/llm_timing_audit/20261213-muse-ember11-opencode-medium'
fixes = '/home/petert/llm_timing_fixes/20261213-muse-ember11-opencode-medium'
report = JSON.parse(File.read(File.join(evaluation, 'benchmark-completion-review.json')))
raise 'Benchmark completion not verified' unless report.fetch('verification') == 'passed' &&
  report.fetch('completed') == 211 && report.fetch('all_records_reconciled') && report.fetch('timing_fixed_records') == 68
state, status = Open3.capture2('systemctl', '--user', 'show', 'llm-muse-ember11-benchmark-20261213.service', '--property=ActiveState', '--value')
raise 'Measurements still active' unless status.success? && !%w[active activating deactivating].include?(state.strip)
gate = JSON.parse(File.read(File.join(evaluation, 'release-export-check.json')))
raise 'Prepared export not checked' unless gate.fetch('passed')
gate.fetch('helper_sha256').each do |path, digest|
  raise "Checked export helper changed: #{path}" unless Digest::SHA256.file(path).hexdigest == digest
end
raise 'Batch already exported; inspect partial export instead of replacing it' if File.exist?(batch)
validation = JSON.parse(File.read(File.join(evaluation, 'measurement-validation-completion-review.json')))
raise 'Original validation changed' unless validation.fetch('completed') == 220 && validation.fetch('passed') == 211 &&
  validation.fetch('validation_results_sha256') == Digest::SHA256.file(File.join(native, 'validation/all_validation_results.yaml')).hexdigest

require File.join(scratch, 'observer-pipeline-v3/tools/timing_audit/bin/export_validation_audit')
require File.join(scratch, 'benchmark-export')
require File.join(root, 'tools/export_opencode_supplement')
require File.join(root, 'tools/export_observer_continuations')
ValidationAuditExport.run(run_dir: native, output_dir: batch, primary: audit,
  priority: audit + '-priority', adjudication: audit + '-sol61')
OpenCodeSupplement.run(root: root, home: '/home/petert', phase: 'audit', batch_id: batch_id)
TimingCorrectionExport.run(batch_dir: batch, proposal_root: fixes + '-proposals-revision1',
  review_root: fixes + '-review-revision1', adjudication_root: fixes + '-review-revision1-sol61',
  final_root: fixes + '-final', validation_run: File.join(scratch, 'corrected-validation-run'),
  original_source: File.join(scratch, 'original-backup'),
  audit_selection: File.join(batch, 'timing-audit/resolved-selection.json'))
BenchmarkBatchExport.run(run_dir: native, batch_dir: batch,
  conditional_decisions: File.join(batch, 'timing-audit/conditional-decisions.jsonl'))
raise 'Native aggregation failed' unless system(RbConfig.ruby, File.join(scratch, 'local-evaluation-driver.rb'), 'aggregate', "--run-dir=#{native}")
raise 'Aggregate import failed' unless system(RbConfig.ruby, File.join(root, 'tools/import_batch_aggregate.rb'), "--native-run=#{native}", "--batch=#{batch_id}")

# Preserve the exact completed, source-bound static reviews; never ask models again.
spmv_preflight = JSON.parse(File.read(File.join(evaluation, 'release-input-preflight.json')))
spmv_source = spmv_preflight.fetch('spmv_export')
spmv_receipt = File.join(spmv_source, 'export.json')
raise 'SpMV preflight changed' unless Digest::SHA256.file(spmv_receipt).hexdigest == spmv_preflight.fetch('spmv_export_sha256')
spmv = JSON.parse(File.read(spmv_receipt))
raise 'Native SpMV scope differs' unless spmv.fetch('population') == 19 && spmv.fetch('remaining').zero? && spmv.fetch('new_failures').empty?
spmv.fetch('files_sha256').each do |relative, digest|
  raise 'Unsafe SpMV evidence name' if relative.start_with?('/') || relative.split('/').any? { |part| ['', '.', '..'].include?(part) }
  source = File.join(spmv_source, relative)
  raise 'SpMV evidence changed' unless File.file?(source) && !File.symlink?(source) && Digest::SHA256.file(source).hexdigest == digest
end
destination = File.join(batch, 'validation/spmv-work-count')
raise 'SpMV destination already present' if File.exist?(destination)
FileUtils.cp_r(spmv_source, destination)
summary_path = File.join(batch, 'summary.json')
summary = JSON.parse(File.read(summary_path))
summary['native_spmv_review'] = { 'population' => 19, 'new_failures' => [],
  'export' => 'validation/spmv-work-count/export.json', 'export_sha256' => Digest::SHA256.file(File.join(destination, 'export.json')).hexdigest }
TimingAudit.atomic_write(summary_path, JSON.pretty_generate(summary) + "\n")
OpenCodeSupplement.run(root: root, home: '/home/petert', phase: 'complete', batch_id: batch_id)
ObserverContinuationsExport.run(root: root, evaluation: evaluation, batch_id: batch_id,
  phases: { 'observer-root-row-resume' => 'resume.json', 'corrected-observer-validation-reuse' => 'reuse.json' })

receipt = {
  'exported_at' => Time.now.utc.iso8601, 'batch' => batch_id, 'records' => 220,
  'benchmarks' => report.fetch('completed'), 'successful' => report.fetch('successful'),
  'corrections' => 68, 'release_workspace' => root,
  'completion_report_sha256' => Digest::SHA256.file(File.join(evaluation, 'benchmark-completion-review.json')).hexdigest,
  'driver_sha256' => Digest::SHA256.file(__FILE__).hexdigest,
  'policy' => 'Compact completed evidence only. Combined scoring, native release verification, winner analyses, pricing/site integration, size and site checks, and publication remain separate required gates.'
}
TimingAudit.atomic_write(File.join(evaluation, 'batch-export.json'), JSON.pretty_generate(receipt) + "\n")
puts JSON.pretty_generate(receipt)

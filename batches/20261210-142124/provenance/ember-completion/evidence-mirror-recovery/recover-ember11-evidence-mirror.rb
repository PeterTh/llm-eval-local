# frozen_string_literal: true
require 'json'
require 'fileutils'
require 'digest'
require 'time'
require 'open3'

evaluation = '/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation'
workspace = '/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q'
native = File.join(workspace, 'validation-run-observer-v3')
destination = '/home/petert/llm_para_local_evaluation/20261213-muse-ember11-opencode-medium-validation-observer-v3'
completion = File.join(evaluation, 'benchmark-completion-review.json')
gate = JSON.parse(File.read(completion))
raise 'Benchmark not reconciled' unless gate.fetch('verification') == 'passed' && gate.fetch('completed') == 211 && gate.fetch('all_records_reconciled')
state, status = Open3.capture2('systemctl', '--user', 'show', 'llm-muse-ember11-benchmark-20261213.service', '--property=ActiveState', '--value')
raise 'Measurements active' unless status.success? && state.strip == 'inactive'
target = File.join(evaluation, 'evidence-mirror-recovery')
raise 'Recovery already attempted; inspect evidence' if File.exist?(target)
FileUtils.mkdir_p(target)
%w[ember11-benchmark-evidence-idempotent.rb test-ember11-benchmark-evidence-idempotent.rb].each do |name|
  FileUtils.cp(File.join('/tmp', name), File.join(target, name))
end
FileUtils.cp(__FILE__, File.join(target, File.basename(__FILE__)))
FileUtils.cp(File.join(workspace, 'ember11-benchmark-evidence.rb'), File.join(target, 'previous-mirror.rb'))
log, test_status = Open3.capture2e(RbConfig.ruby, File.join(target, 'test-ember11-benchmark-evidence-idempotent.rb'))
File.write(File.join(target, 'tests.log'), log)
raise "Recovery tests failed: #{log}" unless test_status.success?
puts log
require File.join(target, 'ember11-benchmark-evidence-idempotent')
before = Digest::SHA256.file(completion).hexdigest
report = EmberBenchmarkEvidence.retain(run: native, destination: destination,
  receipt: File.join(evaluation, 'benchmark-evidence-retention.json'))
raise 'Completion evidence changed' unless Digest::SHA256.file(completion).hexdigest == before
receipt = {
  'recovered_at' => Time.now.utc.iso8601, 'passed' => true,
  'cause' => 'An identical canary-selection copy was already read-only (0444); the earlier copy helper attempted to overwrite it.',
  'resolution' => 'Verify and reuse identical existing extras; reject mismatches. Base compact evidence synchronized and all selected bytes checked. Original measurement helpers and scientific records unchanged.',
  'completion_sha256' => before,
  'retention_receipt_sha256' => Digest::SHA256.file(File.join(evaluation, 'benchmark-evidence-retention.json')).hexdigest,
  'compact_files' => report.fetch('files').size,
  'compact_bytes' => report.fetch('bytes'),
  'extra_files' => report.fetch('extra_campaign_files').size,
  'extra_bytes' => report.fetch('extra_bytes'),
  'generated_program_executions' => 0, 'benchmark_retries' => 0,
  'helper_sha256' => Digest::SHA256.file(File.join(target, 'ember11-benchmark-evidence-idempotent.rb')).hexdigest
}
File.write(File.join(target, 'completion.json'), JSON.pretty_generate(receipt) + "\n")
puts JSON.pretty_generate(receipt)

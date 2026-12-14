# frozen_string_literal: true
require 'json'
require 'yaml'
require 'digest'
require 'fileutils'
require 'time'

evaluation = '/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation'
config = JSON.parse(File.read(File.join(evaluation, 'measurement-campaign.json')))
native = File.join(config.fetch('scratch_root'), 'validation-run-observer-v3/benchmark')
expected = {
  'matmul_muse-ember-1.1-oc-medium_omp_r5' => 48,
  'nbody_muse-ember-1.1-oc-medium_omp_r1' => 30,
  'nbody_muse-ember-1.1-oc-medium_omp_r4' => 30
}
records = expected.map do |id, limit|
  root = File.join(native, id)
  path = File.join(root, 'benchmark_metadata.yaml')
  data = YAML.safe_load_file(path, aliases: true)
  executions = data.fetch('executions')
  raise "Unexpected failure shape: #{id}" unless data.fetch('success') == false && data.fetch('timeout_seconds') == limit &&
    executions.size == 1 && executions.first.values_at('repetition', 'success', 'exit_code', 'timed_out', 'output_truncated') == ['warmup', false, 124, true, false] &&
    data.fetch('metrics').empty?
  stderr = File.join(root, 'benchmark_warmup_stderr.log')
  raise "Additional runtime error: #{id}" unless File.read(stderr).strip == "Command timed out after #{limit} seconds."
  { 'id' => id, 'classification' => 'benchmark_warmup_timeout', 'limit_seconds' => limit,
    'wall_seconds_including_termination_grace' => executions.first.fetch('wall_seconds'),
    'metadata_sha256' => Digest::SHA256.file(path).hexdigest, 'stderr_sha256' => Digest::SHA256.file(stderr).hexdigest,
    'retry' => false, 'disposition' => 'retain_native_benchmark_failure' }
end
report = { 'checked_at' => Time.now.utc.iso8601, 'records' => records,
  'policy' => 'Ordinary warmup timeouts under unchanged inherited limits; no infrastructure error in the recorded stderr. Keep native failures, do not repeat or alter measurements. Remaining campaign continues.',
  'program_executions' => 0, 'script_sha256' => Digest::SHA256.file(__FILE__).hexdigest }
directory = File.join(evaluation, 'benchmark-failure-reviews')
FileUtils.mkdir_p(directory)
destination = File.join(directory, 'initial-warmup-timeouts.json')
raise 'Timeout review already recorded' if File.exist?(destination)
File.write(destination, JSON.pretty_generate(report) + "\n")
FileUtils.cp(__FILE__, directory)
puts JSON.pretty_generate(report.except('records').merge('ids' => records.map { |row| row.fetch('id') }))

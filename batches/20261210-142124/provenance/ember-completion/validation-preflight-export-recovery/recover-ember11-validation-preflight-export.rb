# frozen_string_literal: true
require 'json'
require 'yaml'
require 'digest'
require 'fileutils'
require 'time'

evaluation = '/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation'
workspace = '/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q'
reuse_path = File.join(evaluation, 'corrected-observer-validation-reuse/reuse.json')
reuse = JSON.parse(File.read(reuse_path))
previous = File.join(workspace, 'validation-run-observer-v2')
successor = File.join(workspace, 'validation-run-observer-v3')
raise 'Wrong continuation' unless reuse.fetch('original_run') == previous && reuse.fetch('successor_run') == successor
sha = ->(path) { Digest::SHA256.file(path).hexdigest }
raise 'Reused validation changed' unless [previous, successor].all? { |r| sha.call(File.join(r, 'validation/all_validation_results.yaml')) == 'fb3d0e1fcb7548038d23bbfc43967d16368e749f32f92f75bf91810f6199f615' }
source = File.join(previous, 'validation/preflight.yaml')
raise 'Original preflight changed' unless sha.call(source) == 'caccc544a212352a7b32438b0851b237b72ee472b5bc4771d6f9eb84b358bd82'
preflight = YAML.safe_load_file(source, aliases: true)
raise 'Wrong original source commit' unless preflight.dig('input_revisions', 'experiments', 'commit') == 'a58bc9dd2ca63ddbb71223d63b0769c93fbe7e81'
batch = File.join(workspace, 'artifact/batches/20261210-142124')
existing = Dir[File.join(batch, '**', '*')].select { |p| File.file?(p) }.map { |p| p.delete_prefix(batch + '/') }.sort
expected = %w[provenance/evaluation_manifest.yaml provenance/evaluation_manifest.yaml.sha256 provenance/preflight.yaml]
raise 'Partial export has progressed; inspect before recovery' unless existing == expected.sort
existing.each do |relative|
  native = relative.delete_prefix('provenance/')
  raise "Partial evidence differs: #{relative}" unless sha.call(File.join(batch, relative)) == sha.call(File.join(successor, native))
end
recovery = File.join(evaluation, 'validation-preflight-export-recovery')
backup = File.join(workspace, 'partial-export-before-validation-preflight-retention')
raise 'Recovery already attempted' if File.exist?(recovery) || File.exist?(backup)
targets = [File.join(successor, 'validation/preflight.yaml'),
  '/home/petert/llm_para_local_evaluation/20261213-muse-ember11-opencode-medium-validation-observer-v3/validation/preflight.yaml']
raise 'A destination already contains a validation preflight' if targets.any? { |p| File.exist?(p) }
FileUtils.mkdir_p(recovery)
FileUtils.cp(__FILE__, File.join(recovery, File.basename(__FILE__)))
targets.each { |p| FileUtils.cp(source, p, preserve: true) }
FileUtils.mv(batch, backup)
receipt = {
  'recorded_at' => Time.now.utc.iso8601, 'passed' => true,
  'cause' => 'The zero-execution v2-to-v3 continuation reused every original validation record but omitted the original validation-stage preflight file required by the native exporter.',
  'resolution' => 'Retain the actual v2 validation preflight verbatim, including its original timestamps and method paths; it is not a new v3 validation execution. Preserve the three-file incomplete export on SSD and resume the checked native exporter.',
  'source' => source, 'source_sha256' => sha.call(source), 'targets' => targets,
  'continuation_receipt_sha256' => sha.call(reuse_path),
  'partial_export_backup' => backup,
  'partial_export_sha256' => existing.to_h { |p| [p, sha.call(File.join(backup, p))] },
  'generated_program_executions' => 0, 'benchmark_retries' => 0, 'model_invocations' => 0
}
File.write(File.join(recovery, 'completion.json'), JSON.pretty_generate(receipt) + "\n")
puts JSON.pretty_generate(receipt)

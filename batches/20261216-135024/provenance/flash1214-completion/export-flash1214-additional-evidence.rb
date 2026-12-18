# frozen_string_literal: true
require 'json'
require 'yaml'
require 'digest'
require 'fileutils'
require 'time'

evaluation = '/home/petert/llm_para_campaigns/20261216-135024-deepseek41-flash-1214-opencode-high/evaluation'
workspace = '/SSD-local/llm-eval-reproducible/evaluation/deepseek41-flash-1214-high-20261218-20261218-797617-l319d1'
batch = File.join(workspace, 'artifact/batches/20261216-135024')
destination = File.join(batch, 'provenance/flash1214-completion')
raise 'Additional evidence already exported' if File.exist?(destination)
raise 'Native export missing' unless File.file?(File.join(evaluation, 'batch-export.json'))
sha = ->(path) { Digest::SHA256.file(path).hexdigest }
quality = JSON.parse(File.read(File.join(evaluation, 'correction-full-source-quality-review.json')))
raise 'Correction quality incomplete' unless quality.fetch('passed') && quality.fetch('accepted_corrections') == 74
quality.fetch('input_sha256').each { |p,d| raise "Quality binding changed: #{p}" unless sha.call(p) == d }

pending = {}
retain = lambda do |path, relative|
  raise "Unsafe source: #{path}" unless File.file?(path) && !File.symlink?(path) && File.size(path) < 10 * 1024 * 1024
  raise "Unsafe evidence path: #{relative}" if relative.start_with?('/') || relative.split('/').any? { |part| ['', '.', '..'].include?(part) }
  raise "Unexpected evidence extension: #{relative}" unless %w[.rb .json .jsonl .yaml .log .txt .md].include?(File.extname(relative))
  raise "Duplicate logical evidence: #{relative}" if pending.key?(relative)
  pending[relative] = { 'source' => path, 'bytes' => File.binread(path) }
end
%w[campaign.json validation-completion-review.json measurement-entrypoint-preparation.json
  validation-review-input-seal.json validation-completion-review-supervisor-original.json
  benchmark-control-final-review.json benchmark-driver-template-reuse.json benchmark-canary-gate.json
  benchmark-completion-review.json benchmark-launch.json source-correction-push.json revalidation-completion-review.json
  audit-completion-before-quality-finalization.json pilot-root-gating-followup.json
  verify-flash1214-audit-completion.rb seal-flash1214-audit-completion.rb
  correction-full-source-quality-review.json correction-pilot-source-quality-review.json
  accept-flash1214-correction-full-quality.rb accept-flash1214-correction-pilot-quality.rb
  release-export-check.json release-input-preflight.json batch-export.json].each do |name|
  retain.call(File.join(evaluation, name), "completion/#{name}")
end
%w[measurement-control benchmark-failure-reviews].each do |folder|
  Dir[File.join(evaluation, folder, '*')].sort.each do |p|
    retain.call(p, "#{folder}/#{File.basename(p)}") if File.file?(p)
  end
end
Dir[File.join(evaluation, 'audit-retry-*')].sort.each do |folder|
  %w[prior-progress.json activation.json retry.json retry.rb recovery.json citation-only/result-schema.json].each do |name|
    p = File.join(folder, name)
    retain.call(p, "timing-audit/#{File.basename(folder)}/#{name}") if File.file?(p)
  end
end
campaign = File.dirname(evaluation)
%w[audit-generation-completion.rb completion-audit.json source-retention-push.json].each do |name|
  retain.call(File.join(campaign, name), "generation/#{name}")
end
Dir[File.join(campaign, 'recoveries', '*', '{disposition,receipt}.json')].sort.each do |p|
  retain.call(p, "generation/recoveries/#{File.basename(File.dirname(p))}/#{File.basename(p)}")
end
pricing = File.join(File.dirname(evaluation), 'pricing')
%w[pricing-reference.json request-context-summary.json go-model.json openrouter-endpoints.json
  flash1214-pricing-accounting.rb test-flash1214-pricing-accounting.rb tests.log fetch-flash1214-public-pricing.rb pricing.md].each do |name|
  retain.call(File.join(pricing, name), "pricing/#{name}")
end
retain.call(__FILE__, 'export-flash1214-additional-evidence.rb')
# Deduplicate against the native export as well as within this supplement.
known = {}
Dir[File.join(batch, '**', '*')].sort.each do |p|
  next unless File.file?(p) && !File.symlink?(p)
  known[sha.call(p)] ||= p.delete_prefix(batch + '/')
end
entries = {}
bytes_added = 0
files_added = 0
pending.each do |relative, record|
  digest = Digest::SHA256.hexdigest(record.fetch('bytes'))
  artifact_path = known[digest]
  unless artifact_path
    target = File.join(destination, relative)
    FileUtils.mkdir_p(File.dirname(target))
    File.binwrite(target, record.fetch('bytes'))
    artifact_path = target.delete_prefix(batch + '/')
    known[digest] = artifact_path
    bytes_added += record.fetch('bytes').bytesize
    files_added += 1
  end
  entries[relative] = { 'sha256' => digest,
    'bytes' => record.fetch('bytes').bytesize, 'artifact_path' => artifact_path }
end
receipt = { 'schema_version' => 1, 'exported_at' => Time.now.utc.iso8601, 'files' => entries,
  'unique_new_files' => files_added, 'unique_new_bytes' => bytes_added,
  'policy' => 'Compact source-bound operator quality, timing review recoveries, current measurement controls, archival recoveries and pricing arithmetic. Exact duplicate bytes reference the existing batch copy; no generated source trees, binaries, full transcripts or array dumps.' }
File.write(File.join(destination, 'index.json'), JSON.pretty_generate(receipt) + "\n")
entries.each_value { |r| raise 'Retained bytes differ' unless sha.call(File.join(batch, r.fetch('artifact_path'))) == r.fetch('sha256') }
File.write(File.join(evaluation, 'additional-evidence-export.json'), JSON.pretty_generate({
  'completed_at' => Time.now.utc.iso8601, 'index_sha256' => sha.call(File.join(destination, 'index.json')),
  'unique_new_files' => files_added, 'unique_new_bytes' => bytes_added,
  'logical_files' => entries.size, 'program_executions' => 0 }) + "\n")
puts JSON.pretty_generate({ 'logical_files' => entries.size, 'unique_new_files' => files_added, 'unique_new_bytes' => bytes_added })

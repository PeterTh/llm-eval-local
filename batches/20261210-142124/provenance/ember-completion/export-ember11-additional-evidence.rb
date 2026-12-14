# frozen_string_literal: true
require 'json'
require 'yaml'
require 'digest'
require 'fileutils'
require 'time'

evaluation = '/home/petert/llm_para_campaigns/20261210-142124-muse-ember11-opencode-medium/evaluation'
workspace = '/SSD-local/llm-eval-reproducible/evaluation/muse-ember11-medium-20261213-20261213-1552240-22ag5q'
batch = File.join(workspace, 'artifact/batches/20261210-142124')
destination = File.join(batch, 'provenance/ember-completion')
raise 'Additional evidence already exported' if File.exist?(destination)
raise 'Native export missing' unless File.file?(File.join(evaluation, 'batch-export.json'))
sha = ->(path) { Digest::SHA256.file(path).hexdigest }
quality = JSON.parse(File.read(File.join(evaluation, 'correction-full-source-quality-review.json')))
raise 'Correction quality incomplete' unless quality.fetch('passed') && quality.fetch('accepted_corrections') == 68
quality.fetch('input_sha256').each { |p,d| raise "Quality binding changed: #{p}" unless sha.call(p) == d }
revision = JSON.parse(File.read(File.join(evaluation, 'correction-revision-1.json')))
raise 'Revision not accepted' unless revision.fetch('passed') && revision.fetch('prior_evidence_unchanged') && revision.fetch('unchanged_proposals') == 67
scope_path = File.join(evaluation, 'correction-full-operator-scope-review.json')
raise 'Operator scope binding changed' unless sha.call(scope_path) == revision.fetch('operator_scope_review_sha256')
scope = JSON.parse(File.read(scope_path))
id = revision.fetch('program_id')
raise 'Unexpected revised ID' unless id == 'cahn-hilliard_muse-ember-1.1-oc-medium_mpi_r3'
previous = revision.fetch('prior_roots')
current = revision.fetch('evidence_roots')
raise 'Original proposal changed' unless sha.call(File.join(previous.fetch('proposals'), 'proposals', "#{id}.json")) == scope.fetch('prior_proposal_sha256')
raise 'Original review changed' unless sha.call(File.join(previous.fetch('review'), 'results', "#{id}.json")) == scope.fetch('prior_review_sha256')
raise 'Revised proposal changed' unless sha.call(File.join(current.fetch('proposals'), 'proposals', "#{id}.json")) == revision.fetch('revised_proposal_sha256')
raise 'Review reuse receipt changed' unless sha.call(File.join(current.fetch('review'), 'reused-reviews.json')) == revision.fetch('reuse_receipt_sha256')

pending = {}
retain = lambda do |path, relative|
  raise "Unsafe source: #{path}" unless File.file?(path) && !File.symlink?(path) && File.size(path) < 10 * 1024 * 1024
  raise "Unsafe evidence path: #{relative}" if relative.start_with?('/') || relative.split('/').any? { |part| ['', '.', '..'].include?(part) }
  raise "Unexpected evidence extension: #{relative}" unless %w[.rb .json .jsonl .yaml .log .txt .md].include?(File.extname(relative))
  raise "Duplicate logical evidence: #{relative}" if pending.key?(relative)
  pending[relative] = { 'source' => path, 'bytes' => File.binread(path) }
end
revision_reconstruction = {}
%w[proposals review adjudication].each do |stage|
  directory = stage == 'proposals' ? 'proposals' : 'results'
  old = Dir[File.join(previous.fetch(stage), directory, '*.json')].sort
  fresh = Dir[File.join(current.fetch(stage), directory, '*.json')].sort
  changed, reused = old.partition do |p|
    replacement = File.join(current.fetch(stage), directory, File.basename(p))
    !File.file?(replacement) || sha.call(p) != sha.call(replacement)
  end
  if stage != 'adjudication'
    raise "Unexpected revision scope: #{stage}" unless changed.map { |p| File.basename(p, '.json') } == [id] && reused.size == 67 && old.map { |p| File.basename(p) } == fresh.map { |p| File.basename(p) }
  end
  changed.each do |p|
    key = File.basename(p, '.json')
    retain.call(p, "revision-history/#{stage}/superseded/#{File.basename(p)}")
    Dir[File.join(previous.fetch(stage), 'logs', key, 'attempt-*', 'metadata.yaml')].sort.each do |metadata|
      retain.call(metadata, "revision-history/#{stage}/attempts/#{key}/#{File.basename(File.dirname(metadata))}.yaml")
    end
  end
  %w[manifest.yaml summary-full.jsonl environment-evidence.yaml].each do |name|
    p = File.join(previous.fetch(stage), name)
    retain.call(p, "revision-history/#{stage}/#{name}") if File.file?(p)
  end
  inventory = File.readlines(File.join(previous.fetch(stage), 'inventory.jsonl')).map { |line| JSON.parse(line) }
  revision_reconstruction[stage] = {
    'unchanged_ids' => reused.map { |p| File.basename(p, '.json') },
    'superseded_ids' => changed.map { |p| File.basename(p, '.json') },
    'original_inventory_order' => inventory.map { |r| r.fetch('id') },
    'superseded_inventory_rows' => inventory.select { |r| changed.any? { |p| File.basename(p, '.json') == r.fetch('id') } },
    'recipe' => 'Reconstruct the initial stage from the final native export, replacing only the listed superseded results and inventory rows. Unchanged proposal/review bytes are retained once.'
  }
end
retain.call(File.join(current.fetch('review'), 'reused-reviews.json'), 'revision-history/reused-reviews.json')
Dir[File.join(current.fetch('proposals'), 'revisions', '**', '*')].sort.each do |p|
  next unless File.file?(p)
  relative = p.delete_prefix(File.join(current.fetch('proposals'), 'revisions') + '/')
  retain.call(p, "revision-history/requests/#{relative}")
end
%w[measurement-campaign.json measurement-validation-completion-review.json measurement-entrypoint-preparation.json
  benchmark-control-final-review.json benchmark-driver-template-reuse.json benchmark-canary-gate.json
  benchmark-completion-review.json benchmark-launch.json source-correction-push.json
  revalidation-completion-review.json revalidation-roundoff-inspection.json
  correction-full-source-quality-review.json correction-full-operator-scope-review.json correction-pilot-source-quality-review.json
  correction-revision-1.json correction-revision-feedback.json correction-revision-launch.json
  correction-revision-driver.rb launch-correction-revision.rb commit-corrections-revision1.rb
  accept-ember11-correction-full-quality.rb accept-ember11-correction-pilot-quality.rb
  release-export-check.json release-export-overlay-amendment.json release-input-preflight.json
  spmv-observer-binding-preflight.json generation-method-history-control-preparation.json
  batch-export.json].each { |name| retain.call(File.join(evaluation, name), "completion/#{name}") }
%w[measurement-control benchmark-failure-reviews evidence-mirror-recovery validation-preflight-export-recovery].each do |folder|
  Dir[File.join(evaluation, folder, '*')].sort.each do |p|
    retain.call(p, "#{folder}/#{File.basename(p)}") if File.file?(p)
  end
end
pricing = File.join(File.dirname(evaluation), 'pricing')
%w[pricing-reference.json request-context-summary.json go-model.json openrouter-endpoints.json
  ember11-pricing-accounting.rb test-ember11-pricing-accounting.rb tests.log fetch-ember11-public-pricing.rb pricing.md].each do |name|
  retain.call(File.join(pricing, name), "pricing/#{name}")
end
retain.call(__FILE__, 'export-ember11-additional-evidence.rb')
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
  entries[relative] = { 'source' => record.fetch('source'), 'sha256' => digest,
    'bytes' => record.fetch('bytes').bytesize, 'artifact_path' => artifact_path }
end
receipt = { 'schema_version' => 1, 'exported_at' => Time.now.utc.iso8601, 'files' => entries,
  'unique_new_files' => files_added, 'unique_new_bytes' => bytes_added,
  'revision_reconstruction' => revision_reconstruction,
  'policy' => 'Compact source-bound operator quality, superseded timing decisions, current measurement controls, archival recoveries and pricing arithmetic. Exact duplicate bytes reference the existing batch copy; no generated source trees, binaries, full transcripts or array dumps.' }
File.write(File.join(destination, 'index.json'), JSON.pretty_generate(receipt) + "\n")
entries.each_value { |r| raise 'Retained bytes differ' unless sha.call(File.join(batch, r.fetch('artifact_path'))) == r.fetch('sha256') }
File.write(File.join(evaluation, 'additional-evidence-export.json'), JSON.pretty_generate({
  'completed_at' => Time.now.utc.iso8601, 'index_sha256' => sha.call(File.join(destination, 'index.json')),
  'unique_new_files' => files_added, 'unique_new_bytes' => bytes_added,
  'logical_files' => entries.size, 'program_executions' => 0 }) + "\n")
puts JSON.pretty_generate({ 'logical_files' => entries.size, 'unique_new_files' => files_added, 'unique_new_bytes' => bytes_added })

# frozen_string_literal: true
require 'csv'
require 'json'
require 'digest'
require 'open3'

# Reproduce with full Git history; does not execute generated programs.
root = File.expand_path('../..', __dir__)
baseline_commit = '60013ce62788e0ecf577d31ec185b3f2295c6dc2'
prior_csv, status = Open3.capture2('git', '-C', root, 'show', "#{baseline_commit}:release/scored_results.csv")
raise 'Fetch full Git history for the baseline release' unless status.success?
raise 'Baseline differs' unless Digest::SHA256.hexdigest(prior_csv) == '39ef720db45815f69ca06fe309779321f414d1659282e0820da901e7e2e7ab21'
current_path = File.join(root, 'release/scored_results.csv')
prior = CSV.parse(prior_csv, headers: true).map(&:to_h)
current = CSV.read(current_path, headers: true).map(&:to_h)
id = ->(r) { "#{r.fetch('benchmark')}_#{r.fetch('model')}_#{r.fetch('par_type')}_r#{r.fetch('run')}" }
by_id = current.to_h { |r| [id.call(r), r] }
raise 'Duplicate release IDs' unless by_id.size == current.size
changes = prior.filter_map do |row|
  now = by_id.fetch(id.call(row))
  fields = (row.keys | now.keys).reject { |key| key == 'overall_score' || row[key] == now[key] }
  raise "Historical observation changed: #{id.call(row)} #{fields}" unless fields.empty?
  { 'id' => id.call(row), 'previous_score' => Integer(row.fetch('overall_score')),
    'current_score' => Integer(now.fetch('overall_score')) } if row['overall_score'] != now['overall_score']
end
new_rows = current.select { |r| r.fetch('model') == 'deepseek-v4.1-flash-1214-oc-high' }
raise 'Unexpected population' unless prior.size == 9680 && current.size == 9900 && new_rows.size == 220
groups = ->(rows) { rows.select { |r| r['benchmark_success'] == 'true' }.group_by { |r| "#{r.fetch('benchmark')}/#{r.fetch('par_type')}" }.transform_values { |v| v.sort_by { |r| [Float(r.fetch('benchmark_median_time')), id.call(r)] } } }
before = groups.call(prior)
after = groups.call(current)
flash1214 = groups.call(new_rows)
pack = ->(r) { { 'id' => id.call(r), 'median_ms' => Float(r.fetch('benchmark_median_time')),
  'times_ms' => r.fetch('benchmark_times').split(';').map { |v| Float(v) }, 'timing_fixed' => r['timing_fixed'] == 'true' } }
cells = after.sort.to_h.transform_values.with_index do |rows, index|
  cell = after.keys.sort[index]
  old = before.fetch(cell).first
  best = flash1214.fetch(cell).first
  { 'previous_winner' => pack.call(old), 'current_winner' => pack.call(rows.first),
    'best_flash1214' => pack.call(best), 'best_flash1214_rank' => rows.index(best) + 1,
    'flash1214_over_previous_median' => Float(best.fetch('benchmark_median_time')) / Float(old.fetch('benchmark_median_time')),
    'new_winner' => id.call(old) != id.call(rows.first) }
end
new_winners = cells.values.select { |v| v.fetch('new_winner') }.map { |v| v.fetch('current_winner').fetch('id') }
raise 'Winner review scope differs' unless cells.size == 44 && new_winners == ['spmv_deepseek-v4.1-flash-1214-oc-high_hybrid_r4']
catalog = JSON.parse(File.read(File.join(root, 'release/catalog.json')))
campaigns = catalog.fetch('campaigns').to_h { |c| [c.fetch('id'), c] }
inputs = {}
peers = after.fetch('spmv/hybrid').first(4).map do |r|
  campaign = campaigns.fetch(r.fetch('source_batch'))
  path = campaign.fetch('benchmark_records').sub('*/*.jsonl', 'spmv/hybrid.jsonl')
  evidence = File.join(root, path)
  inputs[path] = Digest::SHA256.file(evidence).hexdigest
  record = File.foreach(evidence).map { |line| JSON.parse(line) }.find { |v| v.fetch('id') == id.call(r) }
  values = pack.call(r)
  samples = record.fetch('metrics').map { |m| Float(m.fetch('time')) }
  raise 'SpMV sample mismatch' unless record.fetch('success') && record.fetch('args') == %w[-n 18000 -s 40 -i 50000] &&
    samples.size == 5 && samples == values.fetch('times_ms') && samples.sort[2] == values.fetch('median_ms') &&
    record.fetch('timing_fixed') == values.fetch('timing_fixed')
  values.merge('source_path' => r.fetch('source_path'),
    'source_commit' => r['corrected_source_commit'] || campaign.fetch('source_commit'),
    'original_commit' => campaign.fetch('source_commit'))
end
context = { 'schema_version' => 1, 'created_at' => catalog.fetch('generated_at'),
  'baseline_commit' => baseline_commit, 'baseline_scored_csv_sha256' => Digest::SHA256.hexdigest(prior_csv),
  'scored_csv_sha256' => Digest::SHA256.file(current_path).hexdigest,
  'spmv_hybrid_peers' => peers, 'benchmark_inputs' => inputs,
  'prior_observations' => prior.size, 'new_observations' => new_rows.size,
  'prior_observation_fields_unchanged_except_score' => true,
  'historical_score_changes' => changes, 'new_winner_ids' => new_winners, 'cells' => cells,
  'new_profile_mean_score' => new_rows.sum { |r| Integer(r.fetch('overall_score')) }.fdiv(new_rows.size),
  'measurement_scope' => 'Only the new campaign. Same inherited sizes, iterations, resource profiles and timeouts; no historical re-execution. Post-maintenance host state and intentional 2.0 GHz CPU limits; historical performance equivalence is not asserted.',
  'review_decision' => 'One hybrid SpMV winner. Review the two Flash 1214 leaders alongside the prior winner; no additional diagnostic measurements.' }
target = File.join(root, 'analysis/notes/2026-12-18-flash1214-opencode-winner-context.json')
File.write(target, JSON.pretty_generate(context) + "\n")
puts JSON.generate({ prior_unchanged: prior.size, new_observations: new_rows.size,
  score_changes: changes.size, new_winners: new_winners.size, cells: cells.size })

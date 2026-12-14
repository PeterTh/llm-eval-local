# frozen_string_literal: true
require 'csv'
require 'json'
require 'digest'
require 'open3'

# Reproduce with full Git history; does not execute generated programs.
root = File.expand_path('../..', __dir__)
baseline_commit = '0e9dadde26950012e3e62d861df6518d8d3ddfb6'
prior_csv, status = Open3.capture2('git', '-C', root, 'show', "#{baseline_commit}:release/scored_results.csv")
raise 'Fetch full Git history for the baseline release' unless status.success?
raise 'Baseline differs' unless Digest::SHA256.hexdigest(prior_csv) == '871483ac609efffad8eede3006244b28c49fdea7ca4282b4e2c12650da1e8bb2'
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
new_rows = current.select { |r| r.fetch('model') == 'muse-ember-1.1-oc-medium' }
raise 'Unexpected population' unless prior.size == 9460 && current.size == 9680 && new_rows.size == 220
groups = ->(rows) { rows.select { |r| r['benchmark_success'] == 'true' }.group_by { |r| "#{r.fetch('benchmark')}/#{r.fetch('par_type')}" }.transform_values { |v| v.sort_by { |r| [Float(r.fetch('benchmark_median_time')), id.call(r)] } } }
before = groups.call(prior)
after = groups.call(current)
ember = groups.call(new_rows)
pack = ->(r) { { 'id' => id.call(r), 'median_ms' => Float(r.fetch('benchmark_median_time')),
  'times_ms' => r.fetch('benchmark_times').split(';').map { |v| Float(v) }, 'timing_fixed' => r['timing_fixed'] == 'true' } }
cells = after.sort.to_h.transform_values.with_index do |rows, index|
  cell = after.keys.sort[index]
  old = before.fetch(cell).first
  best = ember.fetch(cell).first
  { 'previous_winner' => pack.call(old), 'current_winner' => pack.call(rows.first),
    'best_ember' => pack.call(best), 'best_ember_rank' => rows.index(best) + 1,
    'ember_over_previous_median' => Float(best.fetch('benchmark_median_time')) / Float(old.fetch('benchmark_median_time')),
    'new_winner' => id.call(old) != id.call(rows.first) }
end
new_winners = cells.values.select { |v| v.fetch('new_winner') }.map { |v| v.fetch('current_winner').fetch('id') }
raise 'Winner review needed' unless new_winners.empty?
catalog = JSON.parse(File.read(File.join(root, 'release/catalog.json')))
context = { 'schema_version' => 1, 'created_at' => catalog.fetch('generated_at'),
  'baseline_commit' => baseline_commit, 'baseline_scored_csv_sha256' => Digest::SHA256.hexdigest(prior_csv),
  'scored_csv_sha256' => Digest::SHA256.file(current_path).hexdigest,
  'prior_observations' => prior.size, 'new_observations' => new_rows.size,
  'prior_observation_fields_unchanged_except_score' => true,
  'historical_score_changes' => changes, 'new_winner_ids' => new_winners, 'cells' => cells,
  'new_profile_mean_score' => new_rows.sum { |r| Integer(r.fetch('overall_score')) }.fdiv(new_rows.size),
  'measurement_scope' => 'Only the new campaign. Same inherited sizes, iterations, resource profiles and timeouts; no historical re-execution. Post-maintenance host state and intentional 2.0 GHz CPU limits; historical performance equivalence is not asserted.',
  'review_decision' => 'No current cell winners changed; existing 44 winner reviews remain applicable. No new individual reviews or diagnostic benchmark runs.' }
target = File.join(root, 'analysis/notes/2026-12-14-ember11-opencode-winner-context.json')
File.write(target, JSON.pretty_generate(context) + "\n")
puts JSON.generate({ prior_unchanged: prior.size, new_observations: new_rows.size,
  score_changes: changes.size, new_winners: new_winners.size, cells: cells.size })

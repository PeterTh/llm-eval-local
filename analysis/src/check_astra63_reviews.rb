# frozen_string_literal: true
require 'json'
require 'digest'
root = File.expand_path('../..', __dir__)
context = JSON.parse(File.read(File.join(root, 'analysis/notes/2026-12-20-astra63-medium-winner-context.json')))
reviews = context.fetch('reviews')
raise 'Review coverage differs' unless reviews.size == 10 && reviews.keys.sort == context.fetch('new_winner_ids').sort
winners = JSON.parse(File.read(File.join(root, 'release/winners.json')))
winners.select { |row| row.fetch('id').include?('_gpt-6.3-astra-medium_') }.each do |row|
  review = reviews.fetch(row.fetch('id'))
  raise 'Reviewed measurements changed' unless row.fetch('times_ms') == review.fetch('times_ms') && row.fetch('median_ms') == review.fetch('median_ms')
end
reviews.each do |id, review|
  raise 'Unexpected review' unless review.fetch('id') == id && review.fetch('top').first.fetch('id') == id
  raise 'Incomplete group' unless review.fetch('top').size == 3 && review.fetch('median_ms') < review.fetch('previous').fetch('median_ms')
  file = File.join(root, review.fetch('note_path'))
  note = File.read(file)
  raise 'Wrong review title' unless note.lines.first.chomp == "# `#{id}`"
  ['Scope', 'Finding', 'Close-group comparison', 'Correctness and timing', 'Interpretation'].each do |section|
    raise 'Missing review section' unless note.include?("\n## #{section}\n\n")
  end
  raise 'Obsolete filler' if note.match?(/^## (Non-decisions|Limits and release decision|Scope and evidence)$/)
  (review.fetch('top') + [review.fetch('previous')]).each do |peer|
    pin = context.fetch('source_pins').fetch(peer.fetch('id'))
    raise 'Peer source pin changed' unless pin.fetch('commit') == peer.fetch('source_commit') && pin.fetch('path') == peer.fetch('source_path') && !pin.fetch('files').empty?
    raise 'Peer median differs' unless peer.fetch('times_ms').sort[2] == peer.fetch('median_ms')
  end
  note.scan(/\[[^\]]*\]\(([^)]+)\)/).flatten.each do |link|
    next if link.start_with?('https:', '#')
    target = File.expand_path(link.split('#', 2).first, File.dirname(file))
    raise 'Broken review link' unless target.start_with?(root + '/') && File.file?(target)
  end
end
context.fetch('benchmark_inputs').each do |relative, digest|
  raise 'Review input changed' unless Digest::SHA256.file(File.join(root, relative)).hexdigest == digest
end

notes = File.join(root, 'analysis/notes')
probe_file = File.join(notes, '2026-12-20-astra63-medium-outlier-probes.json')
raise 'Outlier diagnostics changed' unless Digest::SHA256.file(probe_file).hexdigest == context.fetch('diagnostics_sha256')
main = JSON.parse(File.read(probe_file))
extra = main.fetch('scale_expression_followup')
raise 'Incomplete diagnostics' unless main.fetch('successful') && main.fetch('experiments').size == 3 &&
  extra.fetch('successful') && extra.fetch('experiments').size == 1
[main, extra].each do |report|
  report.fetch('experiments').each do |probe|
    raise 'Diagnostic input changed' unless probe.fetch('source_pin') == context.fetch('source_pins').fetch(probe.fetch('id'))
    raise 'Unexpected diagnostic scope' unless probe.fetch('runs').size == 8 &&
      probe.fetch('checks').map { |check| check.fetch('variant') }.sort == %w[disabled normal]
    if report.equal?(main)
      outputs = probe.fetch('checks').map { |row| row.fetch('stdout')[/=== RESULTS ===.*?=== END RESULTS ===/m] }
      raise 'Diagnostic comparison failed' unless probe.fetch('identical_check_results') && outputs.first && outputs.uniq.size == 1
    else
      raise 'Scale-expression comparison failed' unless probe.fetch('checked_values') == 1031 &&
        probe.fetch('maximum_relative_change') <= 2e-15
    end
    %w[normal disabled].each do |variant|
      rows = probe.fetch('runs').select { |row| row.fetch('variant') == variant }
      raise 'Wrong sample sequence' unless rows.map { |r| r.fetch('sample') } == ['warmup', 1, 2, 3]
      raise 'Wrong diagnostic median' unless rows.drop(1).map { |r| r.fetch('time_ms') }.sort[1] == probe.fetch('median_ms').fetch(variant)
    end
  end
end

phases = JSON.parse(File.read(File.join(notes, '2026-12-20-astra63-roomsim-phases.json')))
peers = reviews.fetch('roomsim_gpt-6.3-astra-medium_mpi_r3').fetch('top')
peers.each do |row|
  entry = phases.fetch('programs').fetch(row.fetch('id'))
  raise 'Roomsim input changed' unless Digest::SHA256.file(File.join(root, entry.fetch('input'))).hexdigest == entry.fetch('input_sha256')
  totals = entry.fetch('samples').map { |r| Integer(r.fetch('phase_lines').last.split[-2]) }
  raise 'Phase total differs' unless totals == row.fetch('times_ms')
end

# Reproduce the analytical counts in the Unstructured reviews (no halo work).
def reachable(n, step)
  return 2 * step * (step + 1) if step <= n / 2
  gap = [0, n - step].max
  n * n - 2 * gap * (gap - 1)
end
raise 'Hybrid wavefront count' unless (1..4000).sum { |s| reachable(7000, s) } == 42_531_004_000
raise 'Hybrid rectangle count' unless (1..4000).sum { |s| [7000, 2 * s].min**2 } == 81_691_169_000
raise 'CUDA wavefront count' unless (1..3400).sum { |s| reachable(2500, s) } == 13_443_750_000
raise 'CUDA triangle then full count' unless (1..3400).sum { |s| s <= 1250 ? reachable(2500, s) : 2500**2 } == 14_742_710_000
n = 2500
count = 0.step(n - 1, 8).sum do |x|
  0.step(n - 1, 32).sum do |y|
    distance = [x, [n - x - 8, 0].max].min + [y, [n - y - 32, 0].max].min
    [3400 - distance, 0].max * [n - x, 8].min * [n - y, 32].min
  end
end
raise 'CUDA tile count' unless count == 13_562_320_000
puts 'Astra 6.3: 10 reviews, pinned comparisons, four paired diagnostics and analytical update counts verified.'

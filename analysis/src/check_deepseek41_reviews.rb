# frozen_string_literal: true
require 'json'
require 'csv'
require 'digest'
root = File.expand_path('../..', __dir__)
context = JSON.parse(File.read(File.join(root, 'analysis/notes/2026-10-23-deepseek41-opencode-winner-context.json')))
reviews = context.fetch('reviews')
winners = JSON.parse(File.read(File.join(root, 'release/winners.json')))
selected = winners.select { |r| r.fetch('id').include?('_deepseek-v4.1-flash-oc-high_') }
raise 'DeepSeek winner review scope differs' unless selected.map { |r| r.fetch('id') }.sort == reviews.keys.sort
selected.each do |winner|
  id = winner.fetch('id')
  review = reviews.fetch(id)
  raise 'Reviewed measurement changed' unless review.fetch('times_ms') == winner.fetch('times_ms') && review.fetch('median_ms') == winner.fetch('median_ms')
  note = File.read(File.join(root, review.fetch('note_path')))
  raise 'Review title differs' unless note.lines.first.chomp == "# `#{id}`"
  ['Scope', 'Finding', 'Close-group comparison', 'Correctness and timing', 'Interpretation'].each do |section|
    raise "Missing #{section}" unless note.include?("\n## #{section}\n\n")
  end
  raise 'Obsolete review filler' if note.match?(/^## (Non-decisions|Limits and release decision|Scope and evidence)$/)
  (review.fetch('top') + [review.fetch('previous')]).each do |peer|
    pin = context.fetch('source_pins').fetch(peer.fetch('id'))
    raise 'Review source pin differs' unless pin.fetch('commit') == peer.fetch('source_commit') && pin.fetch('path') == peer.fetch('source_path')
    raise 'Review peer median differs' unless peer.fetch('times_ms').sort[2] == peer.fetch('median_ms')
  end
  note.scan(/\[[^\]]*\]\(([^)]+)\)/).flatten.each do |link|
    next if link.start_with?('https:', '#')
    target = File.expand_path(link.split('#', 2).first, File.dirname(File.join(root, review.fetch('note_path'))))
    raise 'Broken review link' unless target.start_with?(root + '/') && File.file?(target)
  end
end
context.fetch('benchmark_inputs').each do |relative, digest|
  raise 'Review benchmark evidence changed' unless Digest::SHA256.file(File.join(root, relative)).hexdigest == digest
end
puts "DeepSeek winner reviews verified: #{reviews.size}; measurement vectors, source pins and context agree."

# Check the December review against its own snapshot so a later winner can
# supersede it without discarding the original comparison.
flash = JSON.parse(File.read(File.join(root, 'analysis/notes/2026-12-18-flash1214-opencode-winner-context.json')))
peers = flash.fetch('spmv_hybrid_peers')
leader = 'spmv_deepseek-v4.1-flash-1214-oc-high_hybrid_r4'
raise 'Flash 1214 winner changed' unless flash.fetch('new_winner_ids') == [leader] && peers.first.fetch('id') == leader &&
  peers.size == 4 && peers == peers.sort_by { |peer| peer.fetch('median_ms') }
raise 'Flash 1214 comparison omitted the previous winner' unless flash.fetch('cells').fetch('spmv/hybrid').fetch('previous_winner').fetch('id') == peers[2].fetch('id')
campaigns = JSON.parse(File.read(File.join(root, 'release/catalog.json'))).fetch('campaigns').to_h { |c| [c.fetch('id'), c] }
measurements = flash.fetch('benchmark_inputs').flat_map do |relative, digest|
  path = File.join(root, relative)
  raise 'SpMV comparison input changed' unless Digest::SHA256.file(path).hexdigest == digest
  File.foreach(path).map { |line| JSON.parse(line) }
end.to_h { |row| [row.fetch('id'), row] }
peers.each do |peer|
  measurement = measurements.fetch(peer.fetch('id'))
  samples = measurement.fetch('metrics').map { |m| m.fetch('time') }
  raise 'SpMV review vector changed' unless samples == peer.fetch('times_ms') && samples.size == 5 && samples.sort[2] == peer.fetch('median_ms')
  batch = campaigns.fetch(measurement.fetch('batch'))
  key = measurement.fetch('timing_fixed') ? 'corrected_source_commit' : 'source_commit'
  raise 'SpMV review source pin changed' unless batch.fetch(key) == peer.fetch('source_commit') &&
    batch.fetch('source_commit') == peer.fetch('original_commit') && measurement.fetch('source_path') == peer.fetch('source_path')
end
puts "Flash 1214 hybrid SpMV: #{peers.size} review vectors and source pins verified."

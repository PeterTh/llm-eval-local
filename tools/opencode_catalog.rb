# frozen_string_literal: true

require 'digest'
require 'json'
require 'time'

# Go may change the edition behind an unchanged route. Keep one public model
# description and one checked, time-stamped admission per retained observation.
module OpenCodeCatalog
  module_function

  def profile_model(route, contract)
    if contract
      # OpenCode Go reused its Flash route. A versioned profile also requires
      # the snapshot identity, checked against every admission in verify!.
      raise 'Unexpected versioned Go profile' unless route == 'opencode-go/deepseek-v4.1-flash' &&
        contract.fetch('canonical_id') == 'deepseek/deepseek-v4.1-flash-1214' &&
        contract.fetch('release_date') == '2026-12-14'
      return 'deepseek-v4.1-flash-1214'
    end

    { 'opencode-go/claude-haiku-5-5' => 'claude-haiku-5.5',
      'opencode-go/beam-free' => 'beam-1.0',
      'opencode-go/muse-ember-1.1-free' => 'muse-ember-1.1' }.fetch(route) { route.split('/', 2).last }
  end

  def export(directory, campaign, observations)
    catalog = nil
    receipts = observations.sort_by { |row| row.fetch('id') }.map do |row|
      id = row.fetch('id')
      raise 'Unsafe observation ID' unless id.match?(/\A[a-zA-Z0-9_.-]+\z/)
      bytes = File.binread(File.join(directory, 'quota', "#{id}.json"))
      admission = JSON.parse(bytes)
      raise 'Route not admitted' unless admission.fetch('available') == true && admission.fetch('allowed') == true &&
        admission.fetch('model') == row.fetch('model')
      current = admission.fetch('catalog').slice('id', 'canonical_id', 'release_date', 'recommended_api', 'limit')
      catalog ||= current
      raise 'Go model changed during generation' unless current == catalog
      { 'id' => id, 'checked_at' => admission.fetch('checked_at'), 'receipt_sha256' => Digest::SHA256.hexdigest(bytes) }
    end
    report = { 'schema_version' => 1, 'catalog' => catalog, 'admissions' => receipts }
    verify!(campaign, observations, report)
    report
  end

  def verify!(campaign, observations, report)
    contract = campaign.fetch('go_catalog_contract')
    ids = observations.map { |row| row.fetch('id') }.sort
    routes = observations.map { |row| row.fetch('model') }.uniq
    raise 'Unexpected Go route count' unless routes.size == 1 && routes.first.start_with?('opencode-go/')
    catalog = { 'id' => routes.first.split('/', 2).last,
                'canonical_id' => contract.fetch('canonical_id'), 'release_date' => contract.fetch('release_date'),
                'recommended_api' => contract.fetch('recommended_api'),
                'limit' => { 'context' => contract.fetch('context'), 'output' => contract.fetch('output') } }
    raise 'Go model edition differs' unless report.fetch('schema_version') == 1 && report.fetch('catalog') == catalog
    records = report.fetch('admissions')
    raise 'Go admission coverage differs' unless ids.uniq == ids && records.map { |r| r.fetch('id') } == ids
    records.each do |row|
      Time.iso8601(row.fetch('checked_at'))
      raise 'Malformed Go admission receipt hash' unless row.fetch('receipt_sha256').match?(/\A[0-9a-f]{64}\z/)
    end
    true
  end
end

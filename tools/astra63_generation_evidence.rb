# frozen_string_literal: true

require 'bigdecimal'
require_relative 'artifact_common'
require_relative 'codex_usage_records'

# Compact native evidence only. No sessions are reread and no programs or models
# are invoked. The standard native exporters own validation and measurements.
module Astra63GenerationEvidence
  BATCH = '20261219-150532'
  ORIGINAL = 'e571930ccc0ec4192ca2ac8179850f063e795ad4'
  PROFILES = %w[gpt-6.3-astra-medium].freeze
  module_function

  def safe_relative!(name)
    raise 'Unsafe evidence path' if name.empty? || Pathname.new(name).absolute? ||
      name.split('/').any? { |part| %w[. ..].include?(part) }
    name
  end

  def sha(path)
    raise "Non-regular evidence: #{path}" unless File.file?(path) && !File.symlink?(path)
    Digest::SHA256.file(path).hexdigest
  end

  def verify_observations!(observations, rows, completion, usage)
    raise 'Wrong original completion' unless completion.fetch('source_commit') == ORIGINAL &&
      completion.fetch('observations') == 220 && completion.fetch('normal_generation_exits') == 220 &&
      completion.values_at('model', 'effort') == ['gpt-6.3-astra', 'medium'] &&
      completion.fetch('generation_timeouts').empty? && completion.fetch('verified_codex_catalog_and_session_bindings') == 220
    ids = observations.map { |row| row.fetch('id') }
    raise 'Generation scope differs' unless ids.size == 220 && ids.uniq.size == 220 &&
      ids.sort == rows.keys.sort && ids.sort == usage.keys.sort
    raise 'Accepted sessions not unique' unless observations.map { |row| row.fetch('session_id') }.uniq.size == 220
    counts = Hash.new(0)
    observations.each do |observation|
      id = observation.fetch('id')
      profile = "#{observation.fetch('model')}-#{observation.fetch('reasoning_effort')}"
      record = usage.fetch(id)
      row = rows.fetch(id)
      raise "Wrong accepted observation: #{id}" unless PROFILES.include?(profile) &&
        observation.fetch('outcome') == 'completed' && observation.fetch('version') == '0.171.0' &&
        record.fetch('batch') == BATCH && record.fetch('session_id') == observation.fetch('session_id') &&
        record.fetch('session_cwd') == observation.fetch('session_cwd') &&
        record.fetch('cli_version') == observation.fetch('version') &&
        record.fetch('transcript_sha256') == observation.fetch('sha256').fetch('output.txt') &&
        record.fetch('legacy_reported_tokens') == observation.fetch('legacy_reported_tokens') &&
        row.fetch('model') == profile
      isolation = observation.fetch('filesystem_isolation')
      raise "Isolation differs: #{id}" unless isolation.fetch('policy') == 'observation-mount-allowlist-v1' &&
        isolation.dig('preflight', 'passed') && isolation.dig('preflight', 'operator_home_visible') == false &&
        isolation.dig('preflight', 'other_observations_visible') == false
      catalog = observation.fetch('model_catalog')
      raise "Catalog identity differs: #{id}" unless catalog.fetch('model') == observation.fetch('model') &&
        catalog.fetch('effort') == 'medium' && catalog.fetch('definitions_modified') == false
      counters = record.fetch('usage')
      expected = {
        'input_tokens' => counters.fetch('input_tokens'), 'cached_tokens' => counters.fetch('cached_input_tokens'),
        'output_tokens' => counters.fetch('output_tokens'), 'total_tokens' => counters.fetch('total_tokens'),
        'reasoning_output_tokens' => counters.fetch('reasoning_output_tokens'),
        'cache_write_input_tokens' => counters.fetch('cache_write_input_tokens'),
        'legacy_reported_tokens' => record.fetch('legacy_reported_tokens'),
        'total_time' => observation.fetch('total_seconds')
      }
      expected.each do |key, value|
        raise "Aggregate differs: #{id}/#{key}" unless Float(row.fetch(key)) == value
      end
      raise "Usage provenance differs: #{id}" unless row.fetch('token_usage_source') == record.fetch('source') &&
        row.fetch('token_usage_session_id') == record.fetch('session_id')
      counts[profile] += 1
    end
    raise 'Profile population differs' unless counts == PROFILES.to_h { |profile| [profile, 220] }
    raise 'Final token total differs' unless usage.values.sum { |row| row.fetch('usage').fetch('total_tokens') } ==
      completion.fetch('exact_usage').fetch('total_tokens')
  end

  def verify_requests!(requests, usage, observations, audit, reference)
    by_id = observations.to_h { |row| [row.fetch('id'), "#{row.fetch('model')}-#{row.fetch('reasoning_effort')}"] }
    raise 'Request scope differs' unless requests.size == usage.size &&
      requests.map { |row| row.fetch('run_id') }.sort == usage.keys.sort
    raise 'Wrong selected pricing' unless reference.fetch('status') == 'Standard pricing consistent with prior Astra policy' &&
      reference.fetch('selected') == { 'provider' => 'OpenAI', 'service_tier' => 'default',
        'pricing_tier' => 'standard', 'background_discount' => false } &&
      reference.fetch('profiles').keys.sort == PROFILES.sort &&
      reference.fetch('context_threshold_input_tokens') == 272_000 &&
      audit.fetch('context_threshold_input_tokens') == 272_000
    costs = PROFILES.to_h { |profile| [profile, BigDecimal('0')] }
    counts = Hash.new(0)
    maxima = Hash.new(0)
    profile_totals = PROFILES.to_h { |profile| [profile, Hash.new(0)] }
    requests.each do |row|
      id = row.fetch('run_id')
      original = usage.fetch(id)
      profile = by_id.fetch(id)
      raise "Request provenance differs: #{id}" unless row.fetch('batch') == BATCH &&
        row.fetch('session_id') == original.fetch('session_id') &&
        row.fetch('session_sha256') == original.fetch('session_sha256') &&
        row.fetch('exact_final_record_sha256') == Digest::SHA256.hexdigest(JSON.generate(original)) &&
        row.fetch('total_usage') == original.fetch('usage')
      entries = row.fetch('requests')
      raise "Request count differs: #{id}" unless entries.size == row.fetch('request_count') && !entries.empty?
      identifiers = entries.map { |entry| entry.fetch('response_id_sha256') }
      raise "Duplicate request identity: #{id}" unless identifiers.uniq.size == identifiers.size &&
        identifiers.all? { |identifier| identifier.match?(/\A[0-9a-f]{64}\z/) }
      totals = Hash.new(0)
      maximum = 0
      entries.each do |entry|
        counters = entry.fetch('usage')
        CodexUsage.validate_usage!(counters)
        raise 'Request counters incomplete' unless counters.keys.sort == original.fetch('usage').keys.sort
        counters.each { |key, value| totals[key] += value; profile_totals.fetch(profile)[key] += value }
        input = counters.fetch('input_tokens')
        cached = counters.fetch('cached_input_tokens')
        raise 'Unexpected long-context request or cache write' unless input <= 272_000 &&
          counters.fetch('cache_write_input_tokens').zero?
        rates = reference.fetch('profiles').fetch(profile).fetch('short_rates_usd_per_million')
        costs[profile] += ((input - cached) * BigDecimal(rates.fetch('input').to_s) +
          cached * BigDecimal(rates.fetch('cached_input').to_s) +
          counters.fetch('output_tokens') * BigDecimal(rates.fetch('output').to_s)) / 1_000_000
        maximum = [maximum, input].max
      end
      raise "Request sum/max differs: #{id}" unless totals == original.fetch('usage') &&
        maximum == row.fetch('max_request_input_tokens')
      counts[profile] += entries.size
      maxima[profile] = [maxima[profile], maximum].max
    end
    PROFILES.each do |profile|
      expected = audit.fetch('profiles').fetch(profile)
      raise "Request audit differs: #{profile}" unless counts.fetch(profile) == expected.fetch('requests') &&
        maxima.fetch(profile) == expected.fetch('max_request_input_tokens') &&
        profile_totals.fetch(profile) == expected.fetch('total_usage') &&
        expected.dig('by_context_tier', 'long', 'requests').zero?
      summary = reference.fetch('profiles').fetch(profile).fetch('cost_summary')
      raise "Standard cost differs: #{profile}" unless costs.fetch(profile) == BigDecimal(summary.fetch('total_usd')) &&
        ((costs.fetch(profile) / 220) - BigDecimal(summary.fetch('mean_usd_per_observation'))).abs < BigDecimal('1e-30')
    end
    { 'requests' => counts.values.sum, 'requests_by_profile' => counts,
      'standard_cost_totals_usd' => costs.transform_values { |cost| cost.to_s('F') } }
  end

  def retain(campaign:, root:, rows:, copy:, json:, jsonl:, write:)
    completion = JSON.parse(File.read(File.join(campaign, 'completion-audit.json')))
    observations = Dir[File.join(campaign, 'observations/*.json')].sort.map { |path| JSON.parse(File.read(path)) }
    usage_path = File.join(campaign, 'codex-usage.jsonl')
    usage = CodexUsageRecords.load_records(usage_path)
    receipt = JSON.parse(File.read(File.join(campaign, 'usage-recovery.json')))
    raise 'Usage recovery differs' unless receipt == completion.fetch('exact_usage') &&
      receipt.fetch('records') == 220 && receipt.fetch('unavailable').empty? &&
      receipt.fetch('interrupted_request_usage_uncertain').empty? && receipt.fetch('sha256') == sha(usage_path)
    verify_observations!(observations, rows, completion, usage)
    cleanup = Dir[File.join(campaign, 'cleanup/*.json')].sort.map { |path| JSON.parse(File.read(path)) }
    raise 'Cleanup scope differs' unless cleanup.map { |row| row.fetch('id') }.sort == rows.keys.sort &&
      cleanup.all? { |row| row.fetch('verified_empty') }

    pricing = File.join(campaign, 'pricing')
    audit_path = File.join(pricing, 'request-context-audit.json')
    request_path = File.join(pricing, 'codex-request-usage.jsonl')
    reference_path = File.join(pricing, 'pricing-reference.json')
    audit = JSON.parse(File.read(audit_path))
    reference = JSON.parse(File.read(reference_path))
    raise 'Request audit binding differs' unless audit.fetch('observations') == 220 &&
      audit.fetch('generation_complete_before_session_inspection') &&
      audit.fetch('no_measurements_active_during_inspection') && audit.fetch('final_usage_sha256') == sha(usage_path) &&
      audit.fetch('request_usage_sha256') == sha(request_path) && audit.fetch('request_usage_bytes') == File.size(request_path)
    reference.fetch('input_sha256').each { |path, digest| raise "Pricing input changed: #{path}" unless sha(path) == digest }
    reference.fetch('sources').each do |name, source|
      safe_relative!(name)
      raise "Frozen pricing source changed: #{name}" unless sha(File.join(pricing, name)) == source.fetch('sha256')
    end
    options = JSON.parse(File.read(File.join(pricing, 'pricing-options.json')))
    scenarios = JSON.parse(File.read(File.join(pricing, 'cost-scenarios.json')))
    PROFILES.each do |profile|
      selected = reference.fetch('profiles').fetch(profile)
      raise "Selected Standard rates differ: #{profile}" unless selected.fetch('short_rates_usd_per_million') ==
        options.fetch('standard_rates_usd_per_million').fetch(profile) && selected.fetch('cost_summary') ==
        scenarios.fetch('costs').fetch(profile).fetch('standard')
    end
    verified_requests = verify_requests!(LocalEvalArtifact.read_jsonl(request_path), usage, observations, audit, reference)

    destination = File.join(root, 'metadata/codex-usage', BATCH + '.jsonl')
    FileUtils.mkdir_p(File.dirname(destination))
    raise 'Existing exact usage differs' if File.exist?(destination) && sha(destination) != sha(usage_path)
    FileUtils.cp(usage_path, destination)
    jsonl.call('generation/observations.jsonl', observations)
    jsonl.call('generation/cleanup.jsonl', cleanup)
    selected = lambda do |directory, names, optional: false|
      names.each do |name|
        relative = safe_relative!([directory, name].reject(&:empty?).join('/'))
        source = File.join(campaign, relative)
        next if optional && !File.exist?(source)
        sha(source)
        copy.call(source, "generation/#{relative}")
      end
    end
    selected.call('', %w[campaign.json run-ids.txt preflight-ids.txt preflight-review.json completion.json
      completion-audit.json usage-recovery.json model-catalog.json model-catalog.json.receipt.json])
    selected.call('', %w[preflight-gate.json preflight-usage-recovery.json preflight-launch.json run-launch.json
      audit-generation-completion.rb source-retention-push.json source-retention-sha256.json], optional: true)
    selected.call('preparation', %w[regression-tests.json regression-tests.log model-access.json filesystem-preflight.json
      features.json tooling-commit.json catalog.json prepare-catalog.rb prepare-campaign.rb
      controller.rb run.rb monitor.rb launch.rb])
    selected.call('pricing', %w[pricing-reference.json pricing-options.json cost-scenarios.json request-context-audit.json
      codex-request-usage.jsonl read-request-usage.rb test-request-usage.rb codex_usage.rb prepare-reader.rb
      audit-request-context.rb retain-pricing-sources.rb compute-cost-scenarios.rb preparation.json tests.log
      astra-model.md pricing.md])

    manifest = JSON.parse(File.read(File.join(campaign, 'campaign.json')))
    raise 'Campaign identity differs' unless manifest.fetch('campaign_id') == BATCH && manifest.fetch('expected_runs') == 220 &&
      manifest.fetch('models').keys.sort == PROFILES.sort && manifest.fetch('harness') == 'codex' &&
      manifest.fetch('codex_version') == '0.171.0' && manifest.dig('delegation', 'native') == false
    reusable = {}
    LocalEvalArtifact.regular_files(root).each do |path|
      relative = LocalEvalArtifact.relative_path(root, path)
      next unless relative.start_with?('method/') || relative.match?(%r{\Abatches/[^/]+/(?:method|generation/(?:method|runtime-method)|timing-corrections/method|benchmark/method)/})
      reusable[sha(path)] ||= relative
    end
    layout = manifest.fetch('files').to_h do |name, digest|
      source = File.join(campaign, 'method', safe_relative!(name))
      raise "Generation method changed: #{name}" unless sha(source) == digest
      relative = reusable[digest]
      unless relative
        stored = "generation/method/#{name.gsub('/bin/', '/commands/')}"
        copy.call(source, stored)
        relative = "batches/#{BATCH}/#{stored}"
        reusable[digest] = relative
      end
      [name, relative]
    end
    json.call('generation/method-layout.json', layout)
    { 'records' => 220, 'exact_counters_verified' => 220, 'provider_capacity_retries' => 0,
      'pricing' => 'generation/pricing/pricing-reference.json',
      'request_context_evidence' => 'generation/pricing/request-context-audit.json' }.merge(verified_requests)
  end
end

# frozen_string_literal: true
require "json"
require "digest"
require "fileutils"
require "time"

module Ember11Pricing
  RATES = { "input" => 70, "cached_input" => 2, "output" => 350 }.freeze
  BATCH = "20261210-142124"
  PROFILE = "muse-ember-1.1-oc-medium"
  ORIGINAL = "a58bc9dd2ca63ddbb71223d63b0769c93fbe7e81"
  module_function

  def cost_nanodollars(tokens, rates = RATES)
    keys = %w[input_tokens cached_input_tokens cache_write_input_tokens output_tokens]
    raise "Invalid token counts" unless keys.all? { |key| tokens.fetch(key).is_a?(Integer) && tokens.fetch(key) >= 0 }
    raise "Cached tokens exceed input" unless tokens.fetch("cached_input_tokens") <= tokens.fetch("input_tokens")
    raise "Unexpected cache writes require pricing review" unless tokens.fetch("cache_write_input_tokens").zero?
    raise "Invalid comparison rates" unless %w[input cached_input output].all? { |key| rates.fetch(key).is_a?(Integer) && rates.fetch(key) >= 0 }
    (tokens.fetch("input_tokens") - tokens.fetch("cached_input_tokens")) * rates.fetch("input") +
      tokens.fetch("cached_input_tokens") * rates.fetch("cached_input") + tokens.fetch("output_tokens") * rates.fetch("output")
  end

  def retain(campaign:, retrieval:)
    output = File.join(campaign, "pricing")
    raise "Pricing already retained" if File.exist?(output)
    manifest = JSON.parse(File.read(File.join(campaign, "campaign.json")))
    completion = JSON.parse(File.read(File.join(campaign, "completion.json")))
    raise "Generation not complete" unless completion.values_at("campaign_id", "observations", "source_commit") == [BATCH, 220, ORIGINAL]
    parser = File.join(campaign, "method/lib/opencode_generation_observation.rb")
    raise "Frozen accounting parser changed" unless Digest::SHA256.file(parser).hexdigest == manifest.fetch("files").fetch("lib/opencode_generation_observation.rb")
    require parser
    public = JSON.parse(File.read(File.join(retrieval, "retrieval.json")))
    public.fetch("sources").each do |row|
      raise "Public pricing source changed" unless Digest::SHA256.file(File.join(retrieval, row.fetch("name"))).hexdigest == row.fetch("sha256")
    end
    raise "Review newly available comparison endpoints" unless public.fetch("openrouter_endpoints").empty?
    go = public.fetch("go_ember_models")
    raise "Unexpected Go alias" unless go.size == 1 && go.first.values_at("id", "canonical_id") == ["muse-ember-1.1-free", "meta/muse-ember-1.1"]
    raise "Go promotion changed" unless go.first.dig("cost", "text") == { "input" => { "price" => 0, "cache" => { "read" => 0 } }, "output" => { "price" => 0 } }
    ids = File.readlines(File.join(campaign, "run-ids.txt"), chomp: true).sort
    raise "Unexpected scope" unless ids.size == 220 && ids.uniq == ids
    records = ids.map do |id|
      observation = JSON.parse(File.read(File.join(campaign, "observations", "#{id}.json")))
      raise "Wrong model/effort" unless observation.values_at("model", "reasoning_effort") == ["opencode-go/muse-ember-1.1-free", "medium"]
      source = File.join(manifest.fetch("persistent_results"), id, "opencode-session.txt")
      sha = Digest::SHA256.file(source).hexdigest
      raise "Native session changed" unless sha == observation.fetch("sha256").fetch("opencode-session.txt")
      session = JSON.parse(File.read(source))
      steps = session.fetch("messages").flat_map { |message| message.fetch("parts") }.select { |part| part["type"] == "step-finish" }
      raise "Missing or duplicate request counters" if steps.empty? || steps.map { |part| part.fetch("id") }.uniq.size != steps.size
      usage = steps.map { |part| OpenCodeGenerationObservation.normalize_usage(part.fetch("tokens")) }
      totals = usage.first.keys.to_h { |key| [key, usage.sum { |row| row.fetch(key) }] }
      raise "Native accounting differs" unless totals == observation.fetch("token_counts")
      maximum = usage.map { |row| row.fetch("input_tokens") }.max
      raise "Request exceeds advertised context" unless maximum.positive? && maximum <= 1_048_576
      observed_cost = cost_nanodollars(totals)
      { "id" => id, "session_id" => observation.fetch("session_id"), "native_session_sha256" => sha,
        "token_counts" => totals, "request_count" => steps.size, "maximum_request_input_tokens" => maximum,
        "maximum_request_output_tokens" => usage.map { |row| row.fetch("output_tokens") }.max,
        "requests_above_272000_tokens" => usage.count { |row| row.fetch("input_tokens") > 272000 },
        "cache_write_input_tokens" => totals.fetch("cache_write_input_tokens"),
        "usage_complete" => observation.fetch("usage_complete"), "generation_outcome" => observation.fetch("outcome"),
        "comparison_cost_nanodollars" => observation.fetch("usage_complete") ? observed_cost : nil,
        "observed_cost_lower_bound_nanodollars" => observed_cost }
    end
    complete, partial = records.partition { |row| row.fetch("usage_complete") }
    raise "Partial usage scope changed" unless complete.size == 219 && partial.map { |row| row.fetch("id") } == ["qtclustering_muse-ember-1.1-oc-medium_omp_r2"]
    counts = complete.first.fetch("token_counts").keys.to_h { |key| [key, complete.sum { |row| row.fetch("token_counts").fetch(key) }] }
    total = complete.sum { |row| row.fetch("comparison_cost_nanodollars") }
    raise "Cost aggregation differs" unless total == cost_nanodollars(counts)
    summary = {
      "schema_version" => 2, "checked_at" => Time.now.utc.iso8601, "source_batch" => BATCH, "source_commit" => ORIGINAL,
      "programs" => records.size, "complete_programs" => complete.size, "incomplete_programs" => partial.size,
      "pricing_context_policy" => "flat_context", "input_limit_tokens" => 1_048_576,
      "requests" => records.sum { |row| row.fetch("request_count") },
      "maximum_request_input_tokens" => records.map { |row| row.fetch("maximum_request_input_tokens") }.max,
      "maximum_request_output_tokens" => records.map { |row| row.fetch("maximum_request_output_tokens") }.max,
      "requests_above_272000_tokens" => records.sum { |row| row.fetch("requests_above_272000_tokens") },
      "cache_write_input_tokens" => 0, "complete_observation_token_counts" => counts,
      "comparison_cost_nanodollars" => total, "mean_complete_task_cost_usd" => total.fdiv(219 * 1_000_000_000),
      "partial_usage" => partial.map { |row| row.slice("id", "token_counts", "observed_cost_lower_bound_nanodollars") },
      "records" => records, "checker_sha256" => Digest::SHA256.file(__FILE__).hexdigest,
      "native_accounting_parser_sha256" => Digest::SHA256.file(parser).hexdigest,
      "method" => "Exact native per-request counters, including compaction. Input includes cache; output includes reasoning. The genuine timeout retains observed lower bounds and no full-task cost estimate. Flat regular API rates are distinct from the temporary free Go offer and subscription billing. No inference or scientific program execution."
    }
    reference = {
      "schema_version" => 1, "checked_at" => summary.fetch("checked_at"), "pricing_as_of" => "2026-12-13",
      "profile" => PROFILE, "pricing_model_id" => "meta/muse-ember-1.1",
      "source_urls" => public.fetch("sources").map { |row| row.fetch("url") }, "sources" => public.fetch("sources"),
      "selection_policy" => "Published regular non-batch Meta API list rates; temporary zero-price promotions are excluded from API-equivalent comparisons, as for the earlier free Go campaign. OpenRouter listed no endpoints at retrieval. Historical profile rates remain frozen.",
      "selected" => { "provider_name" => "Meta", "name" => "Muse Ember 1.1 regular API", "tag" => "meta/standard",
        "rates_nanodollars_per_token" => RATES, "rates_usd_per_million" => { "input" => 0.07, "cached_input" => 0.002, "output" => 0.35 },
        "context_length" => 1_048_576, "long_context_premium" => false },
      "comparison_policy" => "API-equivalent estimate, not actual subscription expenditure; the OpenCode route and direct API may differ in serving configuration.",
      "go_promotion" => { "route" => "opencode-go/muse-ember-1.1-free", "temporary_free_offer" => true,
        "input_usd_per_million" => 0, "cached_input_usd_per_million" => 0, "output_usd_per_million" => 0,
        "paid_fallback_used" => false, "source_url" => "https://opencode.ai/inference/go/v1/models" },
      "request_context_summary_sha256" => Digest::SHA256.hexdigest(JSON.pretty_generate(summary) + "\n")
    }
    FileUtils.mkdir_p(output)
    File.write(File.join(output, "request-context-summary.json"), JSON.pretty_generate(summary) + "\n", mode: "wx")
    File.write(File.join(output, "pricing-reference.json"), JSON.pretty_generate(reference) + "\n", mode: "wx")
    File.write(File.join(output, "go-model.json"), JSON.pretty_generate(go.first) + "\n", mode: "wx")
    FileUtils.cp(File.join(retrieval, "openrouter-endpoints.json"), output)
    FileUtils.cp(__FILE__, output)
    puts JSON.pretty_generate(summary.reject { |key, _| key == "records" })
  end
end

if $PROGRAM_NAME == __FILE__
  raise "Usage: CAMPAIGN RETRIEVAL" unless ARGV.size == 2
  Ember11Pricing.retain(campaign: ARGV[0], retrieval: ARGV[1])
end

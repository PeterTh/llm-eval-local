# frozen_string_literal: true
require "json"
require "digest"
require "fileutils"
require "time"

module Flash1214Pricing
  RATES = { "input" => 35, "cached_input" => 1, "output" => 220 }.freeze
  BATCH = "20261216-135024"
  PROFILE = "deepseek-v4.1-flash-1214-oc-high"
  ORIGINAL = "6215da45fd8c9e4d4860f5d395d056b80e63041b"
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

  MODEL = "deepseek/deepseek-v4.1-flash-1214"
  def candidate(row, totals, n, max_input, max_output, max_context)
    pricing = row.fetch("pricing")
    prices = [pricing, *pricing.fetch("overrides", [])].map do |r|
      price = pricing.merge(r)
      [price.fetch("prompt"), price["input_cache_read"] || price.fetch("prompt"), price.fetch("completion")].map { |token| Rational(token.to_s) }
    end
    raise "Negative rate" if prices.flatten.any?(&:negative?)
    rates = prices.min_by { |x,y,z| (totals.fetch("input_tokens") - totals.fetch("cached_input_tokens"))*x +
        totals.fetch("cached_input_tokens")*y + totals.fetch("output_tokens")*z }
    input, cache, out = rates
    price = (totals.fetch("input_tokens") - totals.fetch("cached_input_tokens"))*input +
      totals.fetch("cached_input_tokens")*cache + totals.fetch("output_tokens")*out
    exclusions = []
    exclusions << "different model" unless row.fetch("model_id") == MODEL
    exclusions << "unavailable" unless row.fetch("status").zero?
    exclusions << "batch" if row.values_at("tag","service_tier").join(" ").match?(/batch/i)
    exclusions << "short context" if row.fetch("context_length") < max_context || (row["max_prompt_tokens"] && row["max_prompt_tokens"] < max_input)
    exclusions << "short output" if row["max_completion_tokens"] && row["max_completion_tokens"] < max_output
    row.slice("name","model_id","provider_name","tag","service_tier","status","quantization","context_length","max_prompt_tokens",
      "max_completion_tokens","pricing","supports_implicit_caching").merge(
        "rates_per_million"=>%w[input cached_input output].zip(rates.map { |r| (r*1_000_000).to_f }).to_h,
        "estimated_mean_cost_usd"=>(price/n).to_f, "eligible"=>exclusions.empty?, "exclusions"=>exclusions,
        "uses_lower_bound_for_time_varying_rates"=>(prices.size > 1))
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
    router = JSON.parse(File.read(File.join(retrieval,"openrouter-endpoints.json"))).fetch("data")
    raise "Mismatched router" unless router.fetch("id") == MODEL && router.fetch("endpoints") == public.fetch("openrouter_endpoints")
    go = public.fetch("go_deepseek_models")
    raise "Unexpected Go alias" unless go.size == 1 && go.first.values_at("id", "canonical_id","release_date") == ["deepseek-v4.1-flash", MODEL,"2026-12-14"]
    raise "Go snapshot differs" unless JSON.parse(File.read(File.join(retrieval, "go-models.json"))).fetch("data").include?(go.first)
    ids = File.readlines(File.join(campaign, "run-ids.txt"), chomp: true).sort
    raise "Unexpected scope" unless ids.size == 220 && ids.uniq == ids
    records = ids.map do |id|
      observation = JSON.parse(File.read(File.join(campaign, "observations", "#{id}.json")))
      raise "Wrong model/effort" unless observation.values_at("model", "reasoning_effort") == ["opencode-go/deepseek-v4.1-flash", "high"]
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
      raise "Request exceeds advertised context" unless maximum.positive? && maximum <= 1_000_000
      raise "Output limit" unless usage.all? { |u| u["output_tokens"] <= 384_000 }
      observed_cost = cost_nanodollars(totals)
      { "id" => id, "session_id" => observation.fetch("session_id"), "native_session_sha256" => sha,
        "token_counts" => totals, "request_count" => steps.size, "maximum_request_input_tokens" => maximum,
        "maximum_request_context_tokens" => usage.map { |row| row.fetch("input_tokens") + row.fetch("output_tokens") }.max,
        "maximum_request_output_tokens" => usage.map { |row| row.fetch("output_tokens") }.max,
        "requests_above_272000_tokens" => usage.count { |row| row.fetch("input_tokens") > 272000 },
        "cache_write_input_tokens" => totals.fetch("cache_write_input_tokens"),
        "usage_complete" => observation.fetch("usage_complete"), "generation_outcome" => observation.fetch("outcome"),
        "comparison_cost_nanodollars" => observation.fetch("usage_complete") ? observed_cost : nil,
        "observed_cost_lower_bound_nanodollars" => observed_cost }
    end
    complete, partial = records.partition { |row| row.fetch("usage_complete") }
    raise "Partial usage scope changed" unless complete.size == 220 && partial.empty?
    counts = complete.first.fetch("token_counts").keys.to_h { |key| [key, complete.sum { |row| row.fetch("token_counts").fetch(key) }] }
    total = complete.sum { |row| row.fetch("comparison_cost_nanodollars") }
    raise "Cost aggregation differs" unless total == cost_nanodollars(counts)
    summary = {
      "schema_version" => 2, "checked_at" => Time.now.utc.iso8601, "source_batch" => BATCH, "source_commit" => ORIGINAL,
      "programs" => records.size, "complete_programs" => complete.size, "incomplete_programs" => partial.size,
      "pricing_context_policy" => "flat_context", "input_limit_tokens" => 1_000_000,
      "requests" => records.sum { |row| row.fetch("request_count") },
      "maximum_request_context_tokens" => records.map { |row| row.fetch("maximum_request_context_tokens") }.max,
      "maximum_request_input_tokens" => records.map { |row| row.fetch("maximum_request_input_tokens") }.max,
      "maximum_request_output_tokens" => records.map { |row| row.fetch("maximum_request_output_tokens") }.max,
      "requests_above_272000_tokens" => records.sum { |row| row.fetch("requests_above_272000_tokens") },
      "cache_write_input_tokens" => 0, "complete_observation_token_counts" => counts,
      "comparison_cost_nanodollars" => total, "mean_complete_task_cost_usd" => total.fdiv(complete.size * 1_000_000_000),
      "partial_usage" => partial.map { |row| row.slice("id", "token_counts", "observed_cost_lower_bound_nanodollars") },
      "records" => records, "checker_sha256" => Digest::SHA256.file(__FILE__).hexdigest,
      "native_accounting_parser_sha256" => Digest::SHA256.file(parser).hexdigest,
      "method" => "Exact native per-request counters, including compaction. Input includes cache; output includes reasoning. All 220 tasks have complete native counters. This is an API cost estimate, not the subscription bill or Go quota consumption. No inference or scientific program execution."
    }
    raise "Native counters no longer match completion" unless counts.fetch("total_tokens") == 196_055_894 && records.map { |r| r.fetch("session_id") }.uniq.size == 220
    candidates = router.fetch("endpoints").map do |r|
      candidate(r, counts, complete.size, *summary.values_at("maximum_request_input_tokens","maximum_request_output_tokens","maximum_request_context_tokens"))
    end
    eligible = candidates.select { |r| r.fetch("eligible") }.sort_by { |r| r.fetch("estimated_mean_cost_usd") }
    selected = eligible.fetch(0).dup
    raise "Price winner requires inspection" unless selected.fetch("tag") == "modelrun/fp4" && !selected.fetch("uses_lower_bound_for_time_varying_rates") &&
      selected.fetch("rates_per_million") == RATES.transform_values { |v| v.fdiv(1000) } && selected.fetch("supports_implicit_caching") &&
      selected.fetch("estimated_mean_cost_usd") == summary.fetch("mean_complete_task_cost_usd") &&
      selected.fetch("estimated_mean_cost_usd") < eligible.fetch(1).fetch("estimated_mean_cost_usd")
    selected.merge!("rates_nanodollars_per_token" => RATES, "rates_usd_per_million" => selected.fetch("rates_per_million"), "long_context_premium" => false)
    snapshot = public.fetch("sources").find { |r| r.fetch("name") == "openrouter-endpoints.json" }
    reference = {
      "schema_version"=>1, "checked_at"=>summary.fetch("checked_at"), "pricing_as_of"=>snapshot.fetch("retrieved_at")[0,10],
      "profile"=>PROFILE, "model"=>"deepseek-v4.1-flash-1214", "pricing_model_id"=>MODEL, "currency"=>"USD","unit"=>"per_million_tokens",
      "source_urls"=>public.fetch("sources").map { |r| r.fetch("url") }, "sources"=>public.fetch("sources"),
      "endpoint_response_sha256"=>snapshot.fetch("sha256"),
      "complete_cost_observations"=>complete.size, "incomplete_cost_observations"=>partial.size,
      "complete_observation_mean_tokens"=>counts.slice("input_tokens","cached_input_tokens","output_tokens").transform_values { |v| v.fdiv(complete.size) },
      "selection_policy"=>"Lowest live, non-batch OpenRouter cost for the complete observed mix on the matching 1214 edition, with limits covering all requests. Missing cache prices use the prompt rate. Even the cheapest time window for each variable-price competitor is more expensive than the selected flat endpoint.",
      "selected"=>selected, "candidates"=>candidates,
      "comparison_policy"=>"API-equivalent estimate, not the subscription charge or quota consumption. OpenCode Go and the ModelRun FP4 endpoint may use different serving configurations. Historical rates remain frozen.",
      "go_route"=>go.first.slice("id","name","canonical_id","release_date"), "paid_fallback_used"=>false,
      "request_context_summary_sha256"=>Digest::SHA256.hexdigest(JSON.pretty_generate(summary) + "\n")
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
  Flash1214Pricing.retain(campaign: ARGV[0], retrieval: ARGV[1])
end

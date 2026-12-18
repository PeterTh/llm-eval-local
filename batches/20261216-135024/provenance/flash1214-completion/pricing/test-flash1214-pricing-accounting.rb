# frozen_string_literal: true
require "minitest/autorun"
require_relative "flash1214-pricing-accounting"

class Flash1214PricingTest < Minitest::Test
  def counters(**values)
    { "input_tokens" => 1000, "cached_input_tokens" => 800, "cache_write_input_tokens" => 0,
      "output_tokens" => 100, "reasoning_output_tokens" => 75 }.merge(values.transform_keys(&:to_s))
  end

  def test_inclusive_output_does_not_double_count_reasoning
    assert_equal 29_800, Flash1214Pricing.cost_nanodollars(counters)
  end

  def test_published_million_token_rates
    assert_equal 35_000_000, Flash1214Pricing.cost_nanodollars(counters(input_tokens: 1_000_000, cached_input_tokens: 0, output_tokens: 0))
    assert_equal 1_000_000, Flash1214Pricing.cost_nanodollars(counters(input_tokens: 1_000_000, cached_input_tokens: 1_000_000, output_tokens: 0))
    assert_equal 220_000_000, Flash1214Pricing.cost_nanodollars(counters(input_tokens: 0, cached_input_tokens: 0, output_tokens: 1_000_000))
  end

  def test_invalid_or_unpriced_inputs_fail_closed
    assert_raises(RuntimeError) { Flash1214Pricing.cost_nanodollars(counters(cache_write_input_tokens: 1)) }
    assert_raises(RuntimeError) { Flash1214Pricing.cost_nanodollars(counters(cached_input_tokens: 1001)) }
    assert_raises(RuntimeError) { Flash1214Pricing.cost_nanodollars(counters(input_tokens: -1)) }
    assert_raises(RuntimeError) { Flash1214Pricing.cost_nanodollars(counters(output_tokens: 1.5)) }
  end

  def test_additive_integer_cost
    one = counters
    two = one.transform_values { |value| value * 2 }
    assert_equal 2 * Flash1214Pricing.cost_nanodollars(one), Flash1214Pricing.cost_nanodollars(two)
  end
  def test_selection_bounds_and_cache_fallback
    row={"pricing"=>{"prompt"=>"0.00000004","completion"=>"0.0000003"},"model_id"=>Flash1214Pricing::MODEL,
      "status"=>0,"context_length"=>1500,"max_completion_tokens"=>150,"tag"=>"x","service_tier"=>nil}
    candidate=->(r){Flash1214Pricing.candidate(r,counters,1,1000,100,1100)}
    assert_equal 0.00007, candidate.call(row)["estimated_mean_cost_usd"]
    assert_equal 0.000038, candidate.call(row.merge("pricing"=>row["pricing"].merge("input_cache_read"=>"0")))["estimated_mean_cost_usd"]
    assert candidate.call(row)["eligible"]
    [{"model_id"=>"prior"},{"status"=>1},{"context_length"=>1099},{"max_completion_tokens"=>99},{"service_tier"=>"batch"}].each do |change|
      refute candidate.call(row.merge(change))["eligible"]
    end
  end
end

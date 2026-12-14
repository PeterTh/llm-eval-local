# frozen_string_literal: true
require "minitest/autorun"
require_relative "ember11-pricing-accounting"

class Ember11PricingTest < Minitest::Test
  def counters(**values)
    { "input_tokens" => 1000, "cached_input_tokens" => 800, "cache_write_input_tokens" => 0,
      "output_tokens" => 100, "reasoning_output_tokens" => 75 }.merge(values.transform_keys(&:to_s))
  end

  def test_inclusive_output_does_not_double_count_reasoning
    assert_equal 50_600, Ember11Pricing.cost_nanodollars(counters)
  end

  def test_published_million_token_rates
    assert_equal 70_000_000, Ember11Pricing.cost_nanodollars(counters(input_tokens: 1_000_000, cached_input_tokens: 0, output_tokens: 0))
    assert_equal 2_000_000, Ember11Pricing.cost_nanodollars(counters(input_tokens: 1_000_000, cached_input_tokens: 1_000_000, output_tokens: 0))
    assert_equal 350_000_000, Ember11Pricing.cost_nanodollars(counters(input_tokens: 0, cached_input_tokens: 0, output_tokens: 1_000_000))
  end

  def test_invalid_or_unpriced_inputs_fail_closed
    assert_raises(RuntimeError) { Ember11Pricing.cost_nanodollars(counters(cache_write_input_tokens: 1)) }
    assert_raises(RuntimeError) { Ember11Pricing.cost_nanodollars(counters(cached_input_tokens: 1001)) }
    assert_raises(RuntimeError) { Ember11Pricing.cost_nanodollars(counters(input_tokens: -1)) }
    assert_raises(RuntimeError) { Ember11Pricing.cost_nanodollars(counters(output_tokens: 1.5)) }
  end

  def test_additive_integer_cost
    one = counters
    two = one.transform_values { |value| value * 2 }
    assert_equal 2 * Ember11Pricing.cost_nanodollars(one), Ember11Pricing.cost_nanodollars(two)
  end
end

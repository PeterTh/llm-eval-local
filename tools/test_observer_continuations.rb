# frozen_string_literal: true
require 'minitest/autorun'
require_relative 'observer_continuations'

class ObserverContinuationsTest < Minitest::Test
  def setup
    @root = File.expand_path('..', __dir__)
    @campaign = JSON.parse(File.read(File.join(@root, 'release/catalog.json'))).fetch('campaigns').find { |c| c['id'] == '20261123-155235' }
    @index = JSON.parse(File.read(File.join(@root, @campaign.fetch('observer_continuations'))))
  end

  def verify
    ObserverContinuations.verify(root: @root, campaign: @campaign, index: @index)
  end

  def test_complete_deduplicated_chain
    assert_equal 4, @index.fetch('phases').size
    assert_equal 5, @index.fetch('method_layouts').size
    assert verify
  end

  def test_native_original_key_names_preserve_the_same_graph_binding
    pipeline = { 'sha256' => 'a' * 64, 'files' => {} }
    original = { 'original_run' => '/immutable/first', 'original_pipeline' => pipeline }
    initial = { 'initial_run' => '/immutable/first', 'initial_pipeline' => pipeline }
    expected = ['/immutable/first', pipeline]
    assert_equal expected, ObserverContinuations.initial_binding(original)
    assert_equal expected, ObserverContinuations.initial_binding(initial)
    assert_equal expected, ObserverContinuations.initial_binding(initial.merge(original))
    assert_raises(RuntimeError) { ObserverContinuations.initial_binding(initial.merge(original).merge('original_run' => '/other')) }
    assert_raises(RuntimeError) { ObserverContinuations.initial_binding({}) }
    assert_raises(KeyError) { ObserverContinuations.initial_binding(original.except('original_pipeline')) }
  end

  def test_tampered_receipt_and_unsafe_paths_fail
    binding = @index.fetch('phases').values.first.fetch('receipt')
    binding['sha256'] = '0' * 64
    assert_raises(RuntimeError) { verify }
    binding['path'] = '../escape.json'
    assert_raises(RuntimeError) { verify }
  end

  def test_source_and_final_method_are_bound
    @campaign['source_commit'] = '0' * 40
    assert_raises(RuntimeError) { verify }
  end
end

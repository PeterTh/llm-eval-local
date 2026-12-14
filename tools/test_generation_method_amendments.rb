# frozen_string_literal: true
require 'minitest/autorun'
require 'tmpdir'
require_relative 'generation_method_amendments'

class GenerationMethodAmendmentsTest < Minitest::Test
  def setup
    @tmp = Dir.mktmpdir('generation-method-amendments-', '/tmp')
    @root = File.join(@tmp, 'artifact')
    @campaign = File.join(@tmp, 'campaign')
    @batch = '20261210-142124'
    @declaration = { 'from_commit' => 'a' * 40, 'to_commit' => 'b' * 40, 'scope' => ['helper.rb'], 'reason' => 'Infrastructure recovery' }
    @before = { 'campaign_id' => @batch, 'source_commit' => 'a' * 40, 'models' => { 'example' => 'medium' },
      'per_run_timeout_seconds' => 14400, 'files' => { 'helper.rb' => sha('old'), 'same.rb' => sha('same') } }
    @current = Marshal.load(Marshal.dump(@before)).merge('source_commit' => 'b' * 40, 'method_amendments' => [@declaration],
      'files' => { 'helper.rb' => sha('new'), 'same.rb' => sha('same') })
    write(@root, 'method/old.rb', 'old')
    write(@root, 'method/new.rb', 'new')
    write(@root, 'method/same.rb', 'same')
    write(@campaign, 'campaign.json', JSON.generate(@current))
    write(@campaign, 'amendments/recovery/before-campaign.json', JSON.generate(@before))
    write(@campaign, 'amendments/recovery/receipt.json', JSON.generate(@declaration))
    write(@campaign, 'amendments/recovery/method.patch', 'retained patch')
    write(@campaign, 'recoveries/reboot/receipt.json', '{}')
    write(@campaign, 'recoveries/reboot/interrupted-output/program', "\x7fELF\0binary")
  end

  def teardown
    FileUtils.remove_entry(@tmp)
  end

  def sha(bytes)
    Digest::SHA256.hexdigest(bytes)
  end

  def write(root, relative, bytes)
    path = File.join(root, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, bytes)
  end

  def export
    GenerationMethodAmendments.export(root: @root, campaign: @campaign, repository: '/unused-because-deduplicated', batch_id: @batch)
  end

  def verify(index)
    GenerationMethodAmendments.verify(root: @root, batch_id: @batch, current: @current, index: index)
  end

  def test_deduplicates_method_bytes_and_preserves_receipts_without_binaries
    index = export
    assert verify(index)
    assert_equal 'method/old.rb', index.fetch('amendments').first.fetch('method_files').fetch('helper.rb').fetch('path')
    assert_equal 4, index.fetch('unique_new_files')
    assert_equal 0, index.fetch('binaries')
    refute index.fetch('supporting_evidence').keys.any? { |name| name.include?('interrupted-output') }
    assert_raises(RuntimeError) { export }
  end

  def test_rejects_experiment_or_budget_changes
    @current['per_run_timeout_seconds'] = 3600
    assert_match(/Experiment controls changed/, assert_raises(RuntimeError) { GenerationMethodAmendments.verify_transition!(@before, @current, @declaration, []) }.message)
    @current['per_run_timeout_seconds'] = 14400
    @current['models'] = { 'another' => 'high' }
    assert_raises(RuntimeError) { GenerationMethodAmendments.verify_transition!(@before, @current, @declaration, []) }
  end

  def test_rejects_scope_or_revision_changes
    declaration = @declaration.merge('scope' => ['another.rb'])
    after = @current.merge('method_amendments' => [declaration])
    assert_match(/scope differs/, assert_raises(RuntimeError) { GenerationMethodAmendments.verify_transition!(@before, after, declaration, []) }.message)
    assert_raises(RuntimeError) { GenerationMethodAmendments.verify_transition!(@before.merge('source_commit' => 'c' * 40), @current, @declaration, []) }
  end

  def test_rejects_modified_historical_files_receipts_and_paths
    index = export
    write(@root, 'method/old.rb', 'changed')
    assert_match(/evidence changed/, assert_raises(RuntimeError) { verify(index) }.message)
    write(@root, 'method/old.rb', 'old')
    index.fetch('amendments').first.fetch('receipt')['path'] = '../escape.json'
    assert_match(/Unsafe/, assert_raises(RuntimeError) { verify(index) }.message)
  end

  def test_rejects_missing_historical_method_or_declaration
    index = export
    index.fetch('amendments').first.fetch('method_files').delete('helper.rb')
    assert_match(/coverage differs/, assert_raises(RuntimeError) { verify(index) }.message)
    index['amendments'] = []
    assert_raises(RuntimeError) { verify(index) }
  end
end

# frozen_string_literal: true
require 'minitest/autorun'
require 'tmpdir'
require_relative 'current_release'

class NativeSpmvVerificationTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir('native-spmv-verification-', '/tmp')
    @release = CurrentRelease.allocate
    @release.instance_variable_set(:@root, @root)
    @id = 'spmv_example_mpi_r1'
    @base = 'batches/20261105-131145'
    @campaign = { 'id' => '20261105-131145', 'source_commit' => 'a' * 40,
      'manifest' => "#{@base}/provenance/evaluation_manifest.yaml" }
    @original = { @id => { 'metadata' => { 'benchmark' => 'spmv',
      'stages' => LocalEvalArtifact::VALIDATION_STAGES.to_h { |stage| [stage, true] } },
      'log_sha256' => { 'validation_out_stdout.log' => 'b' * 64 } } }
    write(@campaign.fetch('manifest'), "manifest\n")
    @files = {}
    add('authorization.json', {})
    add("bindings/#{@id}.json", {})
    add("reviews/#{@id}.json", { 'id' => @id, 'finding' => 'no_work_count_omission_identified',
      'source' => { 'source_commit' => 'a' * 40, 'source_path' => "20261105-131145/#{@id}" },
      'binding_sha256' => @files.fetch("bindings/#{@id}.json") })
    add('native-spmv-inventory.json', { 'validation_manifest_sha256' => digest(@campaign.fetch('manifest')),
      'rows' => [{ 'id' => @id, 'source_commit' => 'a' * 40, 'source_path' => "20261105-131145/#{@id}",
        'validation_stdout_sha256' => 'b' * 64 }] })
    add('completion.json', { 'inventory_sha256' => @files.fetch('native-spmv-inventory.json'),
      'authorization_sha256' => @files.fetch('authorization.json'),
      'review_sha256' => { @id => @files.fetch("reviews/#{@id}.json") } })
    @report = { 'status' => 'complete', 'full_scope_accounted_for' => true, 'evidence_verified' => true,
      'population' => 1, 'new_failures' => [], 'remaining' => 0, 'files_sha256' => @files }
    %w[program_executions compilation benchmark_runs program_changes binaries generated_source_copies complete_disassembly_dumps].each do |key|
      @report[key] = 0
    end
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def write(relative, bytes)
    file = File.join(@root, relative)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, bytes)
  end

  def digest(relative)
    Digest::SHA256.file(File.join(@root, relative)).hexdigest
  end

  def add(name, data)
    relative = "#{@base}/validation/spmv-work-count/#{name}"
    write(relative, JSON.generate(data))
    @files[name] = digest(relative)
  end

  def verify
    relative = 'validation/spmv-work-count/export.json'
    write("#{@base}/#{relative}", JSON.generate(@report))
    summary = { 'native_spmv_review' => { 'export' => relative, 'export_sha256' => digest("#{@base}/#{relative}"),
      'population' => 1, 'new_failures' => [] } }
    @release.verify_native_spmv!(@campaign, @original, summary)
  end

  def test_complete_source_bound_static_evidence
    verify
    @report['program_executions'] = 1
    assert_match(/scope differs/, assert_raises(RuntimeError) { verify }.message)
  end

  def test_rejects_missing_review_coverage_and_changed_sources
    @original['spmv_another_omp_r1'] = @original.fetch(@id)
    assert_raises(RuntimeError) { verify }
    @original.delete('spmv_another_omp_r1')
    @campaign['source_commit'] = 'c' * 40
    assert_match(/identity differs/, assert_raises(RuntimeError) { verify }.message)
  end

  def test_rejects_tampered_and_unsafe_evidence
    write("#{@base}/validation/spmv-work-count/bindings/#{@id}.json", 'changed')
    assert_match(/evidence changed/, assert_raises(RuntimeError) { verify }.message)
    @files['../escape.json'] = 'd' * 64
    @files.delete("bindings/#{@id}.json")
    assert_match(/Unsafe/, assert_raises(RuntimeError) { verify }.message)
  end

  def continuation_fixture
    before = { 'root' => '/immutable/old-method', 'sha256' => '1' * 64, 'files' => {} }
    after = { 'root' => '/immutable/new-method', 'sha256' => '2' * 64, 'files' => {} }
    write(@campaign.fetch('manifest'), YAML.dump({ 'pipeline_source' => after }))
    previous_sha = 'c' * 64
    results_sha = 'd' * 64
    original_run = '/immutable/original-validation'
    metadata = @original.fetch(@id).fetch('metadata')
    metadata['manifest_sha256'] = digest(@campaign.fetch('manifest'))
    metadata['imported_validation'] = { 'manifest_sha256' => previous_sha, 'metadata_sha256' => 'e' * 64, 'run_dir' => original_run }
    inventory = { 'validation_manifest_sha256' => previous_sha, 'validation_results_sha256' => results_sha,
      'validation_run' => original_run, 'rows' => [{ 'id' => @id, 'source_commit' => 'a' * 40,
        'source_path' => "20261105-131145/#{@id}", 'validation_stdout_sha256' => 'b' * 64,
        'validation_record' => { 'metadata_sha256' => 'e' * 64, 'run_dir' => original_run },
        'source_files' => { 'spmv/spmv.cpp' => { 'sha256' => 'f' * 64 } } }] }
    add('native-spmv-inventory.json', inventory)
    completion = { 'inventory_sha256' => @files.fetch('native-spmv-inventory.json'),
      'authorization_sha256' => @files.fetch('authorization.json'),
      'review_sha256' => { @id => @files.fetch("reviews/#{@id}.json") } }
    add('completion.json', completion)
    @reuse = { 'source_commit' => @campaign.fetch('source_commit'), 'original_run' => original_run,
      'original_pipeline' => before, 'successor_run' => '/immutable/successor-validation', 'successor_pipeline' => after,
      'successor_manifest_sha256' => digest(@campaign.fetch('manifest')),
      'original_validation_review' => { 'manifest_sha256' => previous_sha, 'results_sha256' => results_sha, 'ids' => [@id] },
      'observations_reexecuted' => 0, 'program_source_changes' => 0, 'benchmark_runs' => 0,
      'imported_complete_records' => [{ 'id' => @id, 'original_artifacts_sha256' => {
        'validation_metadata.yaml' => 'e' * 64, 'validation_out_stdout.log' => 'b' * 64, 'source/spmv/spmv.cpp' => 'f' * 64 } }] }
    @reuse_path = "#{@base}/provenance/observer-continuations/reuse.json"
    @campaign['observer_continuations'] = "#{@base}/provenance/observer-continuations/index.json"
    @continuation = { 'batch' => @campaign.fetch('id'), 'phases' => {}, 'method_layouts' => {
      before.fetch('sha256') => { 'commit' => '1' * 40, 'files' => {} },
      after.fetch('sha256') => { 'commit' => '2' * 40, 'files' => {} } } }
    store_continuation
  end

  def store_continuation
    write(@reuse_path, JSON.generate(@reuse))
    binding = { 'path' => @reuse_path, 'sha256' => digest(@reuse_path) }
    @continuation['phases'] = { 'reuse' => { 'receipt' => binding, 'files' => { 'reuse.json' => binding } } }
    write(@campaign.fetch('observer_continuations'), JSON.generate(@continuation))
  end

  def test_accepts_byte_bound_review_evidence_under_zero_execution_observer_continuation
    continuation_fixture
    verify
    assert_equal 'c' * 64, JSON.parse(File.read(File.join(@root, @base, 'validation/spmv-work-count/native-spmv-inventory.json'))).fetch('validation_manifest_sha256')
  end

  def test_rejects_repeated_executions_or_changed_source_in_continuation
    continuation_fixture
    @reuse['observations_reexecuted'] = 1
    store_continuation
    assert_match(/scope differs/, assert_raises(RuntimeError) { verify }.message)
    @reuse['observations_reexecuted'] = 0
    @reuse.fetch('imported_complete_records').first.fetch('original_artifacts_sha256')['source/spmv/spmv.cpp'] = '0' * 64
    store_continuation
    assert_match(/source changed/, assert_raises(RuntimeError) { verify }.message)
  end

  def test_rejects_missing_continuation_or_different_validation_outputs
    continuation_fixture
    @reuse.fetch('imported_complete_records').first.fetch('original_artifacts_sha256')['validation_out_stdout.log'] = '0' * 64
    store_continuation
    assert_match(/log changed/, assert_raises(RuntimeError) { verify }.message)
    @campaign.delete('observer_continuations')
    assert_raises(KeyError) { verify }
  end

  def test_rejects_changed_previous_metadata_and_import_population
    continuation_fixture
    @original.fetch(@id).fetch('metadata').fetch('imported_validation')['metadata_sha256'] = '0' * 64
    assert_match(/metadata differs/, assert_raises(RuntimeError) { verify }.message)
    @original.fetch(@id).fetch('metadata').fetch('imported_validation')['metadata_sha256'] = 'e' * 64
    @reuse.fetch('imported_complete_records') << @reuse.fetch('imported_complete_records').first.dup
    store_continuation
    assert_match(/scope differs/, assert_raises(RuntimeError) { verify }.message)
  end
end

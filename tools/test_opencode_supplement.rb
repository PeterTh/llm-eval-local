# frozen_string_literal: true
require "minitest/autorun"
require_relative "export_opencode_supplement"

class OpenCodeSupplementTest < Minitest::Test
  def test_shared_go_route_distinguishes_the_original_and_december_editions
    route = 'opencode-go/deepseek-v4.1-flash'
    contract = { 'canonical_id' => 'deepseek/deepseek-v4.1-flash-1214', 'release_date' => '2026-12-14' }
    assert_equal 'deepseek-v4.1-flash', OpenCodeCatalog.profile_model(route, nil)
    assert_equal 'deepseek-v4.1-flash-1214', OpenCodeCatalog.profile_model(route, contract)
    assert_raises(RuntimeError) { OpenCodeCatalog.profile_model('opencode-go/beam-free', contract) }
    assert_raises(RuntimeError) { OpenCodeCatalog.profile_model(route, contract.merge('release_date' => '2026-09-10')) }
    assert_raises(RuntimeError) { OpenCodeCatalog.profile_model(route, contract.merge('canonical_id' => 'deepseek/deepseek-v4.1-flash')) }
  end

  def test_versioned_go_route_requires_one_consistent_admission_per_observation
    Dir.mktmpdir('opencode-catalog-', '/tmp') do |dir|
      quota = File.join(dir, 'quota')
      Dir.mkdir(quota)
      observations = %w[one two].map { |id| { 'id' => id, 'model' => 'opencode-go/flash' } }
      contract = { 'canonical_id' => 'vendor/flash-1214', 'release_date' => '2026-12-14',
                   'recommended_api' => 'chat-completions', 'context' => 1000, 'output' => 500 }
      campaign = { 'go_catalog_contract' => contract }
      catalog = contract.except('context', 'output').merge('id' => 'flash', 'limit' => contract.slice('context', 'output'))
      data = { 'catalog' => catalog, 'allowed' => true, 'available' => true, 'model' => 'opencode-go/flash',
               'checked_at' => '2026-12-16T13:50:44Z', 'usage' => 'not public' }
      observations.each { |r| File.write(File.join(quota, r.fetch('id') + '.json'), JSON.generate(data)) }
      report = OpenCodeCatalog.export(dir, campaign, observations)
      assert_equal catalog, report.fetch('catalog')
      refute_includes JSON.generate(report), 'not public'
      assert_raises(RuntimeError) { OpenCodeCatalog.verify!(campaign, observations, report.merge('admissions' => [])) }
      assert_raises(RuntimeError) { OpenCodeCatalog.verify!(campaign, observations, report.merge('catalog' => catalog.merge('canonical_id' => 'vendor/flash'))) }
      catalog['canonical_id'] = 'vendor/flash'
      File.write(File.join(quota, 'two.json'), JSON.generate(data))
      assert_raises(RuntimeError) { OpenCodeCatalog.export(dir, campaign, observations) }
    end
  end

  def test_overlay_inventory_can_be_bound_through_the_checked_manifest
    Dir.mktmpdir('opencode-overlay-', '/tmp') do |source|
      FileUtils.mkdir_p(File.join(source, 'final'))
      %w[inventory.jsonl final/metadata.yaml final/decisions.jsonl].each do |name|
        File.write(File.join(source, name), "fixture #{name}\n")
      end
      inventory = File.join(source, 'inventory.jsonl')
      manifest_path = File.join(source, 'manifest.yaml')
      manifest = { 'generated_source' => { 'commit' => 'a' * 40 },
        'artifacts' => { 'inventory_sha256' => LocalEvalArtifact.sha256(inventory) } }
      File.write(manifest_path, YAML.dump(manifest))
      report = { 'input_sha256' => %w[manifest.yaml final/metadata.yaml final/decisions.jsonl].to_h do |name|
        path = File.join(source, name)
        [path, LocalEvalArtifact.sha256(path)]
      end }
      assert_equal manifest, OpenCodeSupplement.verify_decision_overlay!(source, report, 'a' * 40)
      assert_raises(RuntimeError) { OpenCodeSupplement.verify_decision_overlay!(source, report, 'b' * 40) }
      report['input_sha256'][inventory] = '0' * 64
      assert_raises(RuntimeError) { OpenCodeSupplement.verify_decision_overlay!(source, report, 'a' * 40) }
      report['input_sha256'].delete(inventory)
      File.write(inventory, "changed\n")
      assert_raises(RuntimeError) { OpenCodeSupplement.verify_decision_overlay!(source, report, 'a' * 40) }
      File.write(inventory, "fixture inventory.jsonl\n")
      manifest['artifacts'].delete('inventory_sha256')
      File.write(manifest_path, YAML.dump(manifest))
      assert_raises(RuntimeError) { OpenCodeSupplement.verify_decision_overlay!(source, report, 'a' * 40) }
      report['input_sha256'][manifest_path] = LocalEvalArtifact.sha256(manifest_path)
      assert_raises(RuntimeError) { OpenCodeSupplement.verify_decision_overlay!(source, report, 'a' * 40) }
      report['input_sha256'][inventory] = LocalEvalArtifact.sha256(inventory)
      assert_equal manifest, OpenCodeSupplement.verify_decision_overlay!(source, report, 'a' * 40)
    end
  end

  def test_original_and_amended_method_manifests_bind_their_own_bytes
    initial = { "README.md" => "initial method", "same.rb" => "unchanged" }
    amended = initial.merge("README.md" => "advertised output limits", "new.rb" => "new helper")
    original_manifest = initial.transform_values { |bytes| Digest::SHA256.hexdigest(bytes) }
    current_manifest = amended.transform_values { |bytes| Digest::SHA256.hexdigest(bytes) }
    assert_equal initial, OpenCodeSupplement.checked_method_bytes(original_manifest) { |name| initial.fetch(name) }
    assert_equal amended, OpenCodeSupplement.checked_method_bytes(current_manifest) { |name| amended.fetch(name) }
    assert_raises(RuntimeError) { OpenCodeSupplement.checked_method_bytes(current_manifest) { |name| initial.fetch(name, "") } }
  end

  def test_generation_method_paths_must_stay_relative
    ["../secret", "/absolute"].each do |name|
      assert_raises(RuntimeError) { OpenCodeSupplement.checked_method_bytes({ name => Digest::SHA256.hexdigest("bytes") }) { "bytes" } }
    end
  end

  def record(id, benchmark, backend, valid: true)
    stages = LocalEvalArtifact::VALIDATION_STAGES.to_h { |stage| [stage, true] }
    stages["output_comparison"] = valid
    { "id" => id, "metadata" => { "benchmark" => benchmark, "par_type" => backend, "stages" => stages } }
  end

  def test_campaign_pins_are_distinct_and_default_is_backwards_compatible
    original = OpenCodeSupplement.configuration(OpenCodeSupplement::DEFAULT_BATCH)
    luna = OpenCodeSupplement.configuration("20261018-224015")
    assert_equal "352c09d57e14ef93744aa8cc741ff52884079e5f", original.fetch("original")
    assert_equal "fd64978a13b9a4f3ac6a5e368972316d0c159aa1", luna.fetch("original")
    assert_equal "20261019-luna6-opencode", luna.fetch("audit_id")
    assert_equal "luna6-opencode-medium", luna.fetch("suffix")
    deepseek = OpenCodeSupplement.configuration("20261019-134042")
    assert_equal "40ad0bc6da259d4584e75b8f23f43c77e9751b24", deepseek.fetch("original")
    assert_equal "20261023-deepseek41-opencode", deepseek.fetch("audit_id")
    haiku = OpenCodeSupplement.configuration("20261025-170040")
    assert_equal "24648e59045c3e8d7280119627a7bccde1da4f2f", haiku.fetch("original")
    assert_equal "20261028-haiku55-opencode", haiku.fetch("audit_id")
    assert_equal "haiku55-opencode-medium", haiku.fetch("suffix")
    beam = OpenCodeSupplement.configuration("20261025-170121")
    assert_equal "74652eee82e2473660a7e75f3ad5d77fd0e3759c", beam.fetch("original")
    assert_equal "20261030-beam10-opencode", beam.fetch("audit_id")
    assert_equal "beam10-opencode-medium", beam.fetch("suffix")
    assert_equal "request-context-verification.json", beam.fetch("context_summary")
    assert_equal "audit-completion-final-replica-review.json", beam.fetch("audit_report")
    assert_equal %w[supplemental-communication-20261031 replicated-work-luna-20261101
      replicated-work-extra-luna-20261101 replicated-work-sol61-20261101 replicated-broadcast-luna-20261101], beam.fetch("supplemental_audits")
    assert_equal %w[replicated-work-final-20261101 replicated-broadcast-final-20261101], beam.fetch("decision_overlays")
    assert_equal "final-replica-correction-selection-20261101.json", beam.fetch("replica_selection")
    ember = OpenCodeSupplement.configuration('20261210-142124')
    assert_equal 'a58bc9dd2ca63ddbb71223d63b0769c93fbe7e81', ember.fetch('original')
    assert_equal '20261213-muse-ember11-opencode-medium', ember.fetch('audit_id')
    assert_equal %w[cholesky-representation-sol61], ember.fetch('supplemental_audits')
    assert_equal %w[cholesky-representation-sol61], ember.fetch('decision_overlays')
    assert_nil ember['replica_selection']
    flash1214 = OpenCodeSupplement.configuration('20261216-135024')
    assert_equal '6215da45fd8c9e4d4860f5d395d056b80e63041b', flash1214.fetch('original')
    assert_equal '20261218-deepseek41-flash-1214-opencode-high', flash1214.fetch('audit_id')
    refute_equal deepseek.fetch('original'), flash1214.fetch('original')
    assert_nil haiku["context_summary"]
    assert_nil haiku["audit_report"]
    assert_nil haiku["supplemental_audits"]
    assert_nil haiku["decision_overlays"]
    assert_raises(RuntimeError) { OpenCodeSupplement.configuration("../unknown") }
  end

  def test_audit_scope_is_valid_mpi_hybrid_and_all_backend_qt_without_duplicates
    records = [record("a", "nbody", "mpi"), record("b", "nbody", "hybrid"),
      record("c", "qtclustering", "omp"), record("d", "qtclustering", "mpi"),
      record("e", "qtclustering", "cuda"), record("f", "nbody", "omp"),
      record("g", "nbody", "mpi", valid: false), record("h", "qtclustering", "cuda", valid: false)]
    assert_equal %w[a b c d e], OpenCodeSupplement.audit_scope(records.reverse)
  end

  def test_reference_source_is_verified_by_reconstructable_pins_without_exporting_a_copy
    Dir.mktmpdir('opencode-reference-', '/tmp') do |source|
      assert_nil OpenCodeSupplement.verify_reference_boundary!(source, {})
      bytes = 'reference code'
      File.write(File.join(source, 'sequential-reference.cpp'), bytes)
      manifest = { 'reference_boundary' => { 'commit' => 'a' * 40, 'path' => 'roomsim/roomsim.cpp', 'sha256' => Digest::SHA256.hexdigest(bytes) } }
      OpenCodeSupplement.verify_reference_boundary!(source, manifest)
      assert_raises(KeyError) { OpenCodeSupplement.verify_reference_boundary!(source, {}) }
      altered = Marshal.load(Marshal.dump(manifest))
      altered['reference_boundary']['path'] = '../roomsim.cpp'
      assert_raises(RuntimeError) { OpenCodeSupplement.verify_reference_boundary!(source, altered) }
      altered['reference_boundary']['path'] = '/roomsim.cpp'
      assert_raises(RuntimeError) { OpenCodeSupplement.verify_reference_boundary!(source, altered) }
      altered['reference_boundary']['path'] = 'roomsim/roomsim.cpp'
      altered['reference_boundary']['commit'] = 'unpinned'
      assert_raises(RuntimeError) { OpenCodeSupplement.verify_reference_boundary!(source, altered) }
      File.write(File.join(source, 'sequential-reference.cpp'), bytes + 'changed')
      assert_raises(RuntimeError) { OpenCodeSupplement.verify_reference_boundary!(source, manifest) }
    end
  end
end

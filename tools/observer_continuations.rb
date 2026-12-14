# frozen_string_literal: true
require_relative 'artifact_common'

module ObserverContinuations
  module_function

  def initial_binding(receipt)
    values = %w[initial original].filter_map do |prefix|
      next unless receipt.key?("#{prefix}_run") || receipt.key?("#{prefix}_pipeline")
      [receipt.fetch("#{prefix}_run"), receipt.fetch("#{prefix}_pipeline")]
    end
    raise 'Missing or conflicting observer origin' unless values.size.positive? && values.uniq.size == 1
    values.first
  end

  def verify(root:, campaign:, index:)
    raise 'Observer continuation batch differs' unless index.fetch('batch') == campaign.fetch('id')
    check_file = lambda do |binding|
      relative = binding.fetch('path')
      raise 'Unsafe continuation path' if relative.start_with?('/') || relative.split('/').any? { |part| ['', '.', '..'].include?(part) }
      path = File.join(root, relative)
      raise 'Continuation evidence changed' unless File.file?(path) && !File.symlink?(path) && LocalEvalArtifact.sha256(path) == binding.fetch('sha256')
      path
    end
    previous = nil
    known_runs = {}
    index.fetch('phases').each_value do |phase|
      phase.fetch('files').each_value { |binding| check_file.call(binding) }
      receipt = JSON.parse(File.read(check_file.call(phase.fetch('receipt'))))
      raise 'Continuation source differs' unless receipt.fetch('source_commit') == campaign.fetch('source_commit')
      # A compatibility pilot may be superseded by a successor imported from
      # the same original run. Bind that branch, not an invented linear chain.
      initial, initial_pipeline = initial_binding(receipt)
      known_runs[initial] = initial_pipeline if known_runs.empty?
      raise 'Broken observer continuation graph' unless known_runs.fetch(initial) == initial_pipeline
      successor = receipt.fetch('successor_run')
      raise 'Duplicate observer successor' if known_runs.key?(successor)
      known_runs[successor] = receipt.fetch('successor_pipeline')
      [initial_pipeline, receipt.fetch('successor_pipeline')].each do |pipeline|
        layout = index.fetch('method_layouts').fetch(pipeline.fetch('sha256'))
        raise 'Incomplete observer method' unless layout.fetch('commit').match?(/\A[0-9a-f]{40}\z/) && layout.fetch('files').keys.sort == pipeline.fetch('files').keys.sort
        layout.fetch('files').each do |name, binding|
          check_file.call(binding)
          raise 'Observer method differs' unless binding.fetch('sha256') == pipeline.fetch('files').fetch(name)
        end
      end
      previous = receipt
    end
    raise 'Missing continuation chain' unless previous
    manifest = LocalEvalArtifact.load_yaml(File.join(root, campaign.fetch('manifest')))
    raise 'Final observer method differs' unless previous.fetch('successor_pipeline') == manifest.fetch('pipeline_source')
    true
  end

  # Static reviews remain bound to the original validated executable/output.
  # Accept a later manifest only with a checked, zero-execution import receipt;
  # never rewrite the review or relax its original evidence hashes.
  def verify_validation_reuse(root:, campaign:, index:, inventory:, records:)
    verify(root: root, campaign: campaign, index: index)
    manifest_sha = LocalEvalArtifact.sha256(File.join(root, campaign.fetch('manifest')))
    receipts = index.fetch('phases').values.filter_map do |phase|
      receipt = JSON.parse(File.read(File.join(root, phase.fetch('receipt').fetch('path'))))
      receipt if receipt.dig('original_validation_review', 'manifest_sha256') == inventory.fetch('validation_manifest_sha256') &&
        receipt['successor_manifest_sha256'] == manifest_sha
    end
    raise 'Missing or ambiguous reviewed-validation continuation' unless receipts.size == 1
    receipt = receipts.first
    previous = receipt.fetch('original_validation_review')
    imports = receipt.fetch('imported_complete_records')
    imported = imports.to_h { |row| [row.fetch('id'), row] }
    raise 'Reviewed-validation continuation scope differs' unless receipt.fetch('source_commit') == campaign.fetch('source_commit') &&
      %w[observations_reexecuted program_source_changes benchmark_runs].all? { |key| receipt.fetch(key) == 0 } &&
      previous.fetch('results_sha256') == inventory.fetch('validation_results_sha256') &&
      previous.fetch('ids').sort == records.keys.sort && imported.keys.sort == records.keys.sort && imports.size == imported.size
    inventory.fetch('rows').each do |row|
      id = row.fetch('id')
      record = records.fetch(id)
      imported_record = imported.fetch(id)
      hashes = imported_record.fetch('original_artifacts_sha256')
      metadata = record.fetch('metadata')
      provenance = metadata.fetch('imported_validation')
      raise "Reviewed-validation metadata differs: #{id}" unless metadata.fetch('manifest_sha256') == manifest_sha &&
        provenance.fetch('manifest_sha256') == inventory.fetch('validation_manifest_sha256') &&
        provenance.fetch('metadata_sha256') == hashes.fetch('validation_metadata.yaml') &&
        provenance.fetch('metadata_sha256') == row.fetch('validation_record').fetch('metadata_sha256') &&
        provenance.fetch('run_dir') == receipt.fetch('original_run') &&
        provenance.fetch('run_dir') == row.fetch('validation_record').fetch('run_dir') &&
        provenance.fetch('run_dir') == inventory.fetch('validation_run')
      row.fetch('source_files').each do |name, source|
        raise "Reviewed-validation source changed: #{id}/#{name}" unless hashes.fetch("source/#{name}") == source.fetch('sha256')
      end
      record.fetch('log_sha256').each do |name, digest|
        raise "Reviewed-validation log changed: #{id}/#{name}" unless hashes.fetch(name) == digest
      end
      raise "Reviewed-validation output changed: #{id}" unless hashes.fetch('validation_out_stdout.log') == row.fetch('validation_stdout_sha256')
    end
    true
  end
end

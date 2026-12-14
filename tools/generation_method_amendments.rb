# frozen_string_literal: true
require_relative 'artifact_common'
require 'open3'
require 'time'

# Infrastructure-method history with unchanged experiment controls. Method bytes
# are content-deduplicated against the retained final method and older batches.
module GenerationMethodAmendments
  ALLOWED_MANIFEST_CHANGES = %w[source_commit files method_amendments generation_unit monitor_unit monitor_timer queue_root monitor_note].freeze
  module_function

  def safe_relative!(name)
    raise 'Unsafe method-amendment path' if name.empty? || Pathname.new(name).absolute? || name.split('/').any? { |part| ['', '.', '..'].include?(part) }
    name
  end

  def verify_transition!(before, after, declaration, earlier)
    raise 'Method-amendment revision differs' unless declaration.fetch('from_commit').match?(/\A[0-9a-f]{40}\z/) &&
      declaration.fetch('to_commit').match?(/\A[0-9a-f]{40}\z/) &&
      before.fetch('source_commit') == declaration.fetch('from_commit') && after.fetch('source_commit') == declaration.fetch('to_commit') &&
      before.fetch('method_amendments', []) == earlier && after.fetch('method_amendments') == earlier + [declaration]
    changed = (before.keys | after.keys).select { |key| before[key] != after[key] }
    raise 'Experiment controls changed across infrastructure amendment' unless (changed - ALLOWED_MANIFEST_CHANGES).empty?
    prior_files, next_files = [before, after].map { |manifest| manifest.fetch('files') }
    paths = (prior_files.keys | next_files.keys).select { |name| prior_files[name] != next_files[name] }.sort
    raise 'Method-amendment scope differs' unless paths == declaration.fetch('scope').sort && paths.uniq == paths
    paths.each { |name| safe_relative!(name) }
    true
  end

  def verify(root:, batch_id:, current:, index:)
    raise 'Method-amendment batch differs' unless index.fetch('schema_version') == 1 && index.fetch('batch') == batch_id && current.fetch('campaign_id') == batch_id
    check = lambda do |binding|
      relative = safe_relative!(binding.fetch('path'))
      file = File.join(root, relative)
      raise 'Method-amendment evidence changed' unless File.file?(file) && !File.symlink?(file) && LocalEvalArtifact.sha256(file) == binding.fetch('sha256')
      file
    end
    declarations = current.fetch('method_amendments')
    entries = index.fetch('amendments')
    raise 'Method-amendment coverage differs' unless entries.size == declarations.size && !entries.empty?
    before = entries.map { |entry| JSON.parse(File.read(check.call(entry.fetch('before_campaign')))) }
    entries.each_with_index do |entry, number|
      declaration = declarations.fetch(number)
      raise 'Method-amendment declaration differs' unless JSON.parse(File.read(check.call(entry.fetch('receipt')))) == declaration
      verify_transition!(before.fetch(number), before.fetch(number + 1, current), declaration, declarations.take(number))
      files = before.fetch(number).fetch('files')
      raise 'Historical method coverage differs' unless entry.fetch('method_files').keys.sort == files.keys.sort
      entry.fetch('method_files').each do |name, binding|
        safe_relative!(name)
        check.call(binding)
        raise 'Historical method digest differs' unless binding.fetch('sha256') == files.fetch(name)
      end
    end
    index.fetch('supporting_evidence').each_value { |binding| check.call(binding) }
    true
  end

  def export(root:, campaign:, repository:, batch_id:)
    raise 'Unsafe generation batch' unless batch_id.match?(/\A\d{8}-\d{6}\z/)
    current = JSON.parse(File.read(File.join(campaign, 'campaign.json')))
    declarations = current.fetch('method_amendments')
    raise 'No generation amendments' if declarations.empty?
    base = "batches/#{batch_id}/generation/method-amendments"
    raise 'Method amendments already exported' if File.exist?(File.join(root, base))
    reusable = {}
    LocalEvalArtifact.regular_files(root).each do |file|
      relative = LocalEvalArtifact.relative_path(root, file)
      next unless relative.start_with?('method/') || relative.match?(%r{\Abatches/[^/]+/(?:method|generation/(?:method|runtime-method)|timing-corrections/method|benchmark/method)/})
      reusable[LocalEvalArtifact.sha256(file)] ||= relative
    end
    new_files = {}
    store = lambda do |relative, bytes, digest = nil|
      safe_relative!(relative)
      actual = Digest::SHA256.hexdigest(bytes)
      raise 'Historical method bytes differ' if digest && actual != digest
      stored = reusable[actual]
      unless stored
        stored = "#{base}/#{relative}"
        file = File.join(root, stored)
        raise 'Method evidence destination exists' if File.exist?(file)
        FileUtils.mkdir_p(File.dirname(file))
        File.binwrite(file, bytes)
        reusable[actual] = stored
        new_files[stored] = bytes.bytesize
      end
      { 'path' => stored, 'sha256' => actual }
    end
    retain = lambda do |file|
      raise 'Not compact regular method evidence' unless File.file?(file) && !File.symlink?(file) && File.size(file) < 1_048_576
      relative = file.delete_prefix(campaign + '/')
      safe_relative!(relative)
      raise 'Method evidence outside campaign' unless file.start_with?(campaign + '/')
      store.call(relative, File.binread(file))
    end
    receipts = Dir[File.join(campaign, 'amendments/*/receipt.json')].to_h do |file|
      declaration = JSON.parse(File.read(file))
      [declaration.fetch('to_commit'), file]
    end
    before_paths = declarations.map do |declaration|
      directory = File.dirname(receipts.fetch(declaration.fetch('to_commit')))
      paths = %w[before-campaign.json original-campaign.json].map { |name| File.join(directory, name) }.select { |file| File.file?(file) }
      raise 'Ambiguous prior generation manifest' unless paths.size == 1
      paths.first
    end
    before = before_paths.map { |file| JSON.parse(File.read(file)) }
    entries = declarations.each_with_index.map do |declaration, number|
      prior = before.fetch(number)
      verify_transition!(prior, before.fetch(number + 1, current), declaration, declarations.take(number))
      revision = declaration.fetch('from_commit')
      layout = prior.fetch('files').to_h do |name, digest|
        safe_relative!(name)
        binding = if reusable[digest]
          { 'path' => reusable.fetch(digest), 'sha256' => digest }
        else
          bytes, error, status = Open3.capture3('git', '-C', repository, 'show', "#{revision}:#{name}")
          raise "Historical method unavailable: #{name}: #{error}" unless status.success?
          store.call("method/#{revision}/#{name.gsub('/bin/', '/commands/')}", bytes, digest)
        end
        [name, binding]
      end
      { 'receipt' => retain.call(receipts.fetch(declaration.fetch('to_commit'))),
        'before_campaign' => retain.call(before_paths.fetch(number)), 'method_files' => layout }
    end
    supporting = {}
    directories = Dir[File.join(campaign, 'amendments/*'), File.join(campaign, 'recoveries/*'), File.join(campaign, 'diagnostics/*')] +
      [File.join(campaign, 'event-collector-recovery')]
    directories.select { |directory| File.directory?(directory) }.sort.each do |directory|
      # Only direct operational text/metadata and setup qualification. Never
      # descend into interrupted outputs, workspaces, binary or transcript trees.
      candidates = Dir[File.join(directory, '*'), File.join(directory, 'setup/*')]
      candidates.sort.each do |file|
        next unless File.file?(file) && %w[.json .jsonl .rb .patch .txt .log].include?(File.extname(file))
        supporting[file.delete_prefix(campaign + '/')] = retain.call(file)
      end
    end
    index = { 'schema_version' => 1, 'batch' => batch_id, 'exported_at' => Time.now.utc.iso8601,
      'amendments' => entries, 'supporting_evidence' => supporting,
      'unique_new_files' => new_files.size, 'unique_new_bytes' => new_files.values.sum,
      'binaries' => 0, 'generated_source_copies' => 0, 'full_transcript_copies' => 0,
      'exporter_sha256' => LocalEvalArtifact.sha256(__FILE__) }
    verify(root: root, batch_id: batch_id, current: current, index: index)
    File.write(File.join(root, base, 'index.json'), JSON.pretty_generate(index) + "\n")
    index
  end
end

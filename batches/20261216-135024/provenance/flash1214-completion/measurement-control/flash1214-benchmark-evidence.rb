# frozen_string_literal: true
require "/home/petert/llm_para_campaigns/20261216-135024-deepseek41-flash-1214-opencode-high/evaluation/flash1214-evidence-mirror"

# Add the native campaign's bounded text-only provenance to the existing mirror.
# No source/build directory or arbitrary filename is eligible for this addition.
module Flash1214BenchmarkEvidence
  EXTRA_PATHS = %w[canary-ids.txt unchanged-ids.txt corrected-ids.txt excluded-validation-ids.txt
    correction-evidence/corrections.jsonl correction-evidence/correction-ids.txt runner-snapshot.rb].freeze
  module_function

  def retain(run:, destination:, receipt:)
    mirror = Flash1214EvidenceMirror.new(run, destination)
    mirror.sync
    extras = EXTRA_PATHS.filter_map do |relative|
      path = File.join(run, "benchmark-campaign", relative)
      next unless File.exist?(path)
      raise "Unsafe campaign evidence" unless File.file?(path) && !File.symlink?(path) && File.size(path) <= 16 * 1024 * 1024
      target = File.join(destination, "benchmark-campaign", relative)
      FileUtils.mkdir_p(File.dirname(target))
      sha = Digest::SHA256.file(path).hexdigest
      if File.exist?(target) || File.symlink?(target)
        raise "Existing campaign evidence differs or is unsafe" unless File.file?(target) &&
          !File.symlink?(target) && Digest::SHA256.file(target).hexdigest == sha
      else
        FileUtils.cp(path, target, preserve: true)
      end
      raise "Campaign evidence copy differs" unless Digest::SHA256.file(target).hexdigest == sha
      [File.join("benchmark-campaign", relative), { "sha256" => sha, "bytes" => File.size(path) }]
    end.to_h
    report = mirror.verify.merge("extra_campaign_files" => extras,
      "extra_bytes" => extras.values.sum { |row| row.fetch("bytes") },
      "retention_policy" => "Base compact evidence plus seven explicitly named text-only native campaign files; binaries and source/build workspaces stay on SSD.")
    raise "No receipt directory" unless File.directory?(File.dirname(receipt))
    File.write(receipt, JSON.pretty_generate(report) + "\n")
    report
  end
end

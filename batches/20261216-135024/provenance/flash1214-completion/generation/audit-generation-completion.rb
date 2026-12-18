require "json"
require "digest"
require "open3"
require "fileutils"
require "time"

$stdout.sync = true
root = "/home/petert/llm_para_campaigns/20261216-135024-deepseek41-flash-1214-opencode-high"
m = JSON.parse(File.read(File.join(root, "campaign.json")))
completion = JSON.parse(File.read(File.join(root, "completion.json")))
progress = JSON.parse(File.read(File.join(root, "progress.json")))
raise "Generation incomplete" unless progress.fetch("status") == "complete" && completion.fetch("observations") == 220
raise "Audit already recorded" if File.exist?(File.join(root, "completion-audit.json"))
repository = File.dirname(m.fetch("persistent_results"))
batch = m.fetch("campaign_id")
commit = completion.fetch("source_commit")
git = lambda do |*args|
  out, err, status = Open3.capture3("git", "-C", repository, *args)
  raise "Git #{args.first}: #{err}" unless status.success?
  out
end
raise "Source HEAD changed" unless git.call("rev-parse", "HEAD").strip == commit
ids = File.readlines(File.join(root, "run-ids.txt"), chomp: true).sort
raise "Wrong observation set" unless ids.size == 220 && ids.uniq == ids
records = Dir[File.join(root, "observations/*.json")].sort
raise "Metadata scope differs" unless records.map { |path| File.basename(path, ".json") } == ids
before = records.to_h { |path| [File.basename(path), Digest::SHA256.file(path).hexdigest] }
require File.join(m.fetch("working_directory"), "tools/generation_campaign")
driver = GenerationCampaign.new(root)
driver.ensure_account_idle!
raise "Wrong generation source" unless m.fetch("source_commit") == "fbb2a10e20b770368047e2994f5ca4595fecc5b6" && git.call("rev-parse", commit+"^").strip == m.fetch("initial_generated_source_commit")
baseline = JSON.parse(File.read(File.join(root, "preflight-gate.json"))).fetch("preflights").first
reports = ids.map do |id|
  result = driver.observation(id, baseline: baseline)
  cleanup = JSON.parse(File.read(File.join(root, "cleanup", id + ".json")))
  raise "Cleanup unverified: #{id}" unless cleanup.fetch("verified_empty")
  q=JSON.parse(File.read(File.join(root, "quota", id+".json")))
  raise "Route or release differs" unless q["allowed"] && q["model"]=="opencode-go/deepseek-v4.1-flash" && q.dig("catalog","canonical_id")=="deepseek/deepseek-v4.1-flash-1214" && q.dig("catalog","release_date")=="2026-12-14"
  result
end
raise "Reused sessions" unless reports.map{|o|o.fetch("session_id")}.uniq.size==220
before.each { |name, sha| raise "Metadata changed: #{name}" unless Digest::SHA256.file(File.join(root, "observations", name)).hexdigest == sha }
entries = git.call("ls-tree", "-rlz", commit, "--", batch).split("\0").map do |line|
  metadata, path = line.split("\t", 2)
  mode, type, blob, size = metadata.split
  raise "Non-regular retained artifact: #{path}" unless %w[100644 100755].include?(mode) && type == "blob"
  raise "Unexpected path: #{path}" unless path.start_with?(batch + "/") && ids.include?(path.split("/")[1])
  raise "Unexpected retained extension: #{path}" unless %w[.txt .log .cpp .cu .h .hpp .inc].include?(File.extname(path))
  raise "Build/subrepository artifact: #{path}" if path.split("/").any? { |part| %w[build bin CMakeFiles .git].include?(part) }
  data = File.binread(File.join(repository, path))
  raise "Binary retained artifact: #{path}" if data.include?("\0") || data.start_with?("\x7fELF".b)
  raise "Git blob differs: #{path}" unless data.bytesize == size.to_i && Digest::SHA1.hexdigest("blob #{data.bytesize}\0" + data) == blob
  { "path" => path, "bytes" => data.bytesize, "git_blob" => blob, "sha256" => Digest::SHA256.hexdigest(data) }
end
raise "Source directory scope differs" unless entries.map { |entry| entry.fetch("path").split("/")[1] }.uniq.sort == ids
changes = git.call("diff-tree", "--no-commit-id", "--name-status", "-r", commit).lines.map { |line| line.chomp.split("\t", 2) }
raise "Commit includes other changes" unless changes.size == entries.size && changes.all? { |kind, path| kind == "A" && path.start_with?(batch + "/") }
timeouts = reports.select { |report| report.fetch("outcome") != "completed" }
raise "Unexpected non-completion" unless timeouts.empty?
raise "Unexpected accounting gap" unless reports.reject { |report| report.fetch("usage_complete") }.map { |report| report.fetch("id") } == timeouts.map { |report| report.fetch("id") }
hash_path = File.join(root, "source-retention-sha256.json")
File.write(hash_path, JSON.pretty_generate(entries) + "\n")
report = {
  "checked_at" => Time.now.utc.iso8601, "batch" => batch, "source_commit" => commit,
  "observations" => reports.size, "normal_generation_exits" => reports.count { |item| item.fetch("outcome") == "completed" },
  "generation_timeouts" => timeouts.map { |item| item.slice("id", "raw_total_seconds", "total_seconds", "usage_complete") },
  "retained_files" => entries.size, "retained_bytes" => entries.sum { |entry| entry.fetch("bytes") },
  "allowed_extensions" => entries.map { |entry| File.extname(entry.fetch("path")) }.uniq.sort,
  "binaries_symlinks_gitlinks" => false, "new_batch_only_commit" => true,
  "observation_metadata_hashes_verified" => true, "verified_empty_cleanup_records" => reports.size,
  "verified_release_admissions"=>reports.size, "canonical_id"=>"deepseek/deepseek-v4.1-flash-1214",
  "source_tree_sha256" => Digest::SHA256.file(hash_path).hexdigest,
  "completion_sha256" => Digest::SHA256.file(File.join(root, "completion.json")).hexdigest,
  "native_accounting" => {
    "records" => reports.size, "complete_records" => reports.count { |item| item.fetch("usage_complete") },
    "retained_total_tokens" => reports.sum { |item| item.fetch("total_tokens") },
    "raw_generation_seconds" => reports.sum { |item| item.fetch("raw_total_seconds") },
    "adjusted_generation_seconds" => reports.sum { |item| item.fetch("total_seconds") },
    "partial_record_ids" => timeouts.map { |item| item.fetch("id") },
    "policy" => "Native usage is complete for all normal completions."
  },
  "recovery_policy" => "Archived infrastructure-failed attempts remain separate; only affected unaccepted observations were retried.",
  "validation_started" => false, "benchmarking_started" => false
}
File.write(File.join(root, "completion-audit.json"), JSON.pretty_generate(report) + "\n")
FileUtils.cp(__FILE__, File.join(root, "audit-generation-completion.rb"))
puts JSON.pretty_generate(report)

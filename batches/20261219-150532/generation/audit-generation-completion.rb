require "json"
require "digest"
require "open3"
require "fileutils"
require "time"

$stdout.sync = true
root = "/home/petert/llm_para_campaigns/20261219-150532-gpt63-astra-medium"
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
raise "Wrong generation source" unless m.fetch("source_commit") == "5fcfedc9adb9e1297eeb63189dc5aa4881c84ffd" && git.call("rev-parse", commit+"^").strip == m.fetch("initial_generated_source_commit")
baseline = JSON.parse(File.read(File.join(root, "preflight-gate.json"))).fetch("preflights").first
reports = ids.map do |id|
  result = driver.observation(id, baseline: baseline)
  cleanup = JSON.parse(File.read(File.join(root, "cleanup", id + ".json")))
  raise "Cleanup unverified: #{id}" unless cleanup.fetch("verified_empty")
  raise "Unexpected model or effort: #{id}" unless result.values_at("model","reasoning_effort")==["gpt-6.3-astra","medium"] && result.dig("model_catalog","sha256")==m.dig("codex_model_catalog","sha256")
  raise "Unexpected session count: #{id}" unless result.fetch("archived_sessions").size==1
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
  # The pinned native transcript includes a UTF-8 rendering of an explicit
  # first-400-byte nvcc probe. Only this known, intact transcript is allowed.
  probe = path == batch + "/black-scholes_gpt-6.3-astra-medium_hybrid_r5/output.txt" &&
    Digest::SHA256.hexdigest(data) == "92cbc0e99e7a11c7ccf70b52eb4197733e1dd42e3644cdce9b95c5b71910c941" &&
    data.include?("cat /usr/lib/nvidia-cuda-toolkit/bin/nvcc | head -c 400") &&
    data.index("\x7fELF".b) == 29998 && data.rindex("\0")==30443 && data.dup.force_encoding("UTF-8").valid_encoding?
  raise "Binary retained artifact: #{path}" if (!probe && data.include?("\0")) || data.start_with?("\x7fELF".b)
  raise "Git blob differs: #{path}" unless data.bytesize == size.to_i && Digest::SHA1.hexdigest("blob #{data.bytesize}\0" + data) == blob
  { "path" => path, "bytes" => data.bytesize, "git_blob" => blob, "sha256" => Digest::SHA256.hexdigest(data) }
end
raise "Source directory scope differs" unless entries.map { |entry| entry.fetch("path").split("/")[1] }.uniq.sort == ids
changes = git.call("diff-tree", "--no-commit-id", "--name-status", "-r", commit).lines.map { |line| line.chomp.split("\t", 2) }
raise "Commit includes other changes" unless changes.size == entries.size && changes.all? { |kind, path| kind == "A" && path.start_with?(batch + "/") }
timeouts = reports.select { |report| report.fetch("outcome") != "completed" }
raise "Unexpected non-completion" unless timeouts.empty?
usage_path = File.join(root, "codex-usage.jsonl")
receipt = JSON.parse(File.read(File.join(root, "usage-recovery.json")))
usage = File.readlines(usage_path).map { |line| JSON.parse(line) }
raise "Exact usage selection differs" unless usage.size == 220 && usage.map { |row| row.fetch("run_id") }.sort == ids &&
  receipt.fetch("records") == 220 && receipt.fetch("sha256") == Digest::SHA256.file(usage_path).hexdigest &&
  receipt.fetch("unavailable").empty? && receipt.fetch("interrupted_request_usage_uncertain").empty? &&
  receipt.fetch("total_tokens") == usage.sum { |row| row.fetch("usage").fetch("total_tokens") }
by_id = reports.to_h { |row| [row.fetch("id"), row] }
usage.each do |row|
  original = by_id.fetch(row.fetch("run_id"))
  raise "Usage transcript binding differs" unless row.fetch("batch") == batch && row.fetch("session_id") == original.fetch("session_id") &&
    row.fetch("transcript_sha256") == original.fetch("sha256").fetch("output.txt")
end
raise "Session file hashes differ" unless usage.all?{|u| a=by_id.fetch(u.fetch("run_id")).fetch("archived_sessions").first; a["sha256"]==u.fetch("session_sha256") && a["path"]==u.fetch("session_path")}
raise "Pilot not reused" unless JSON.parse(File.read(root+"/preflight-codex-usage.jsonl"))==usage.find{|r|r.fetch("run_id")==m.fetch("preflight_ids").first}
raise "Unexpected launch list" unless %w[preflight run].flat_map{|p|File.readlines(root+"/"+p+".log").grep(/^Launching /).map{|line|line.split[1]}}==File.readlines(root+"/run-ids.txt",chomp:true)
raise "Dirty generated sources" unless git.call("status","--porcelain","--",batch).empty?
hash_path = File.join(root, "source-retention-sha256.json")
File.write(hash_path, JSON.pretty_generate(entries) + "\n")
report = {
  "checked_at" => Time.now.utc.iso8601, "batch" => batch, "source_commit" => commit,
  "observations" => reports.size, "normal_generation_exits" => reports.count { |item| item.fetch("outcome") == "completed" },
  "generation_timeouts" => timeouts.map { |item| item.slice("id", "raw_total_seconds", "total_seconds", "usage_complete") },
  "retained_files" => entries.size, "retained_bytes" => entries.sum { |entry| entry.fetch("bytes") },
  "allowed_extensions" => entries.map { |entry| File.extname(entry.fetch("path")) }.uniq.sort,
  "binaries_symlinks_gitlinks" => false, "new_batch_only_commit" => true,
  "transcript_probe"=>"Black-Scholes hybrid r5 printed the first 400 bytes of nvcc via head. The UTF-8 transcript is retained unchanged and verified by SHA256; no executable artifact is committed.",
  "observation_metadata_hashes_verified" => true, "verified_empty_cleanup_records" => reports.size,
  "verified_codex_catalog_and_session_bindings"=>reports.size, "model"=>"gpt-6.3-astra","effort"=>"medium", "exact_usage"=>receipt,
  "source_tree_sha256" => Digest::SHA256.file(hash_path).hexdigest,
  "completion_sha256" => Digest::SHA256.file(File.join(root, "completion.json")).hexdigest,
  "native_accounting" => {"records" => reports.size, "complete_records" => usage.size,
    "retained_total_tokens" => receipt.fetch("total_tokens"),
    "raw_generation_seconds" => reports.sum{|r|r.fetch("raw_total_seconds")}.round(3),
    "adjusted_generation_seconds" => reports.sum{|r|r.fetch("total_seconds")}.round(3),
    "policy"=>"Single-agent native Codex exact session accounting on the idle account."},
  "validation_started" => false, "benchmarking_started" => false
}
File.write(File.join(root, "completion-audit.json"), JSON.pretty_generate(report) + "\n")
FileUtils.cp(__FILE__, File.join(root, "audit-generation-completion.rb"))
puts JSON.pretty_generate(report)

# frozen_string_literal: true
require "json"
require "open3"
require "digest"
require "fileutils"
require "time"

campaign = "/home/petert/llm_para_campaigns/20261216-135024-deepseek41-flash-1214-opencode-high/evaluation"
repository = "/home/petert/llm_para_experiments"
receipt = File.join(campaign, "source-correction-push.json")
raise "Correction promotion already recorded" if File.exist?(receipt)
commit_report = JSON.parse(File.read(File.join(campaign, "correction-commit.json")))
validation = JSON.parse(File.read(File.join(campaign, "revalidation-completion-review.json")))
raise "Revalidation incomplete" unless validation.fetch("verification") == "passed" && validation.fetch("native_scientific_validation_passed") == commit_report.fetch("corrections")
original = commit_report.fetch("original_commit")
corrected = commit_report.fetch("corrected_commit")
capture = lambda do |*args|
  out, err, status = Open3.capture3(*args)
  raise "Command failed #{args.first}: #{err}" unless status.success?
  out
end
git = ->(*args) { capture.call("git", "-C", repository, *args) }
raise "Wrong generated-source branch" unless git.call("branch", "--show-current").strip == "claude"
raise "Wrong generated-source origin" unless git.call("remote", "get-url", "origin").strip == "git@github.com:PeterTh/llm-eval-generated.git"
raise "Tracked source changes need preservation" unless git.call("status", "--porcelain", "--untracked-files=no").empty?
untracked = git.call("ls-files", "--others", "--exclude-standard", "-z")
head = git.call("rev-parse", "HEAD").strip
raise "Unexpected source revision" unless [original, corrected].include?(head)
git.call("fetch", "origin")
remote = git.call("rev-parse", "origin/claude").strip
raise "Upstream changed outside this source correction" unless [original, corrected].include?(remote)
git.call("fetch", commit_report.fetch("source_root"), corrected)
raise "Correction parent changed" unless git.call("rev-parse", "#{corrected}^").strip == original
paths = git.call("diff", "--name-only", original, corrected).lines(chomp: true).sort
raise "Correction paths changed" unless paths == commit_report.fetch("changed_paths").sort
git.call("merge", "--ff-only", corrected) if head != corrected
raise "Untracked files changed" unless git.call("ls-files", "--others", "--exclude-standard", "-z") == untracked
raise "Tracked checkout dirty after promotion" unless git.call("status", "--porcelain", "--untracked-files=no").empty?
git.call("push", "origin", "claude") if remote != corrected
published = git.call("ls-remote", "origin", "refs/heads/claude").split.first
raise "Published revision differs" unless published == corrected
# The original benchmark checkout stays at its immutable original revision;
# its object alternates now expose the accepted correction for the later transition.
benchmark_source = File.join(__dir__, "generated")
raise "Benchmark source advanced prematurely" unless capture.call("git", "-C", benchmark_source, "rev-parse", "HEAD").strip == original
capture.call("git", "-C", benchmark_source, "cat-file", "-e", "#{corrected}^{commit}")
report = {
  "pushed_at" => Time.now.utc.iso8601, "original_commit" => original,
  "corrected_commit" => corrected, "published_commit" => published,
  "corrections" => commit_report.fetch("corrections"), "changed_paths" => paths,
  "revalidation_report_sha256" => Digest::SHA256.file(File.join(campaign, "revalidation-completion-review.json")).hexdigest,
  "untracked_paths_preserved_sha256" => Digest::SHA256.hexdigest(untracked),
  "isolated_original_benchmark_checkout_unchanged" => true,
  "driver_sha256" => Digest::SHA256.file(__FILE__).hexdigest
}
File.write(receipt, JSON.pretty_generate(report) + "\n")
FileUtils.cp(__FILE__, File.join(campaign, File.basename(__FILE__)))
puts JSON.pretty_generate(report.except("changed_paths"))

# frozen_string_literal: true
require "json"
require "digest"
require "open3"
require "fileutils"
require "time"

campaign = "/home/petert/llm_para_campaigns/20261216-135024-deepseek41-flash-1214-opencode-high/evaluation"
config = JSON.parse(File.read(File.join(campaign, "campaign.json")))
root = config.fetch("scratch_root")
evidence = File.join(campaign, "measurement-control")
raise "Measurement controls already exist" if File.exist?(evidence)
FileUtils.mkdir_p(evidence)
mapping = {}
templates = JSON.parse(File.read(File.join(campaign, "correction-driver-template-reuse.json"))).fetch("files")
records = %w[revalidation-driver.rb verify-revalidation-completion.rb].map do |name|
  template = File.join(campaign, name)
  before = File.binread(template)
  raise "Wrong driver" unless Digest::SHA256.hexdigest(before) == templates.find { |t| t.fetch("file") == name }.fetch("adapted_sha256")
  raise "Wrong method or validation" unless before.include?(config.fetch("frozen_pipeline_checkout")) && before.include?(config.fetch("validation_run"))
  after = before
  raise "Old method binding remains" if after.include?("observer-pipeline-v2") || after.include?("validation-run-observer-v2")
  output = File.join(root, name)
  raise "Runtime driver exists" if File.exist?(output)
  File.binwrite(output, after)
  out, err, status = Open3.capture3("ruby", "-c", output)
  raise "Syntax error: #{out}#{err}" unless status.success?
  FileUtils.cp(output, File.join(evidence, name))
  { "name" => name, "template" => template, "template_sha256" => Digest::SHA256.hexdigest(before),
    "runtime" => output, "evidence" => File.join(evidence, name), "adapted_sha256" => Digest::SHA256.hexdigest(after) }
end
report = {
  "prepared_at" => Time.now.utc.iso8601, "files" => records, "mapping" => mapping,
  "configuration_sha256" => Digest::SHA256.file(File.join(campaign, "campaign.json")).hexdigest,
  "policy" => "Use byte-identical frozen revalidation controls; no observer changes. Timing corrections, native numerical acceptance, resources and unaffected-record reuse remain unchanged.",
  "script_sha256" => Digest::SHA256.file(__FILE__).hexdigest
}
File.write(File.join(campaign, "measurement-entrypoint-preparation.json"), JSON.pretty_generate(report) + "\n")
FileUtils.cp(__FILE__, evidence)
puts JSON.pretty_generate(report)

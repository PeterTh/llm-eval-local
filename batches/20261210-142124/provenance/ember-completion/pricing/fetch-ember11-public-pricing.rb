# frozen_string_literal: true
require "json"
require "open3"
require "digest"
require "tmpdir"
require "time"

root = Dir.mktmpdir("ember11-public-pricing-", "/tmp")
sources = {
  "meta-model.html" => "https://dev.meta.ai/models/muse-ember",
  "meta-release.html" => "https://dev.meta.ai/resources/blog/build-with-muse-ember-1-1",
  "openrouter-endpoints.json" => "https://openrouter.ai/api/v1/models/meta/muse-ember-1.1/endpoints",
  "go-models.json" => "https://opencode.ai/inference/go/v1/models"
}
records = sources.map do |name, url|
  body, error, status = Open3.capture3("curl", "--fail", "--silent", "--show-error", "--location", "--max-time", "30",
    "--max-filesize", "10485760", url)
  raise "Public pricing fetch failed: #{url}: #{error}" unless status.success? && !body.empty?
  File.binwrite(File.join(root, name), body)
  { "name" => name, "url" => url, "bytes" => body.bytesize, "sha256" => Digest::SHA256.hexdigest(body), "retrieved_at" => Time.now.utc.iso8601 }
end
router = JSON.parse(File.read(File.join(root, "openrouter-endpoints.json"))).fetch("data")
raise "Unexpected OpenRouter model" unless router.fetch("id") == "meta/muse-ember-1.1"
go = JSON.parse(File.read(File.join(root, "go-models.json"))).fetch("data").select { |row| row.fetch("id").include?("ember") }
report = { "scratch_root" => root, "sources" => records, "openrouter_endpoints" => router.fetch("endpoints"), "go_ember_models" => go }
File.write(File.join(root, "retrieval.json"), JSON.pretty_generate(report) + "\n")
puts JSON.pretty_generate(report)

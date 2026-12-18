# frozen_string_literal: true
require "json"
require "open3"
require "digest"
require "tmpdir"
require "time"

root = Dir.mktmpdir("flash1214-public-pricing-", "/tmp")
sources = {
  "openrouter-endpoints.json" => "https://openrouter.ai/api/v1/models/deepseek/deepseek-v4.1-flash-1214/endpoints",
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
raise "Unexpected OpenRouter model" unless router.fetch("id") == "deepseek/deepseek-v4.1-flash-1214"
go = JSON.parse(File.read(File.join(root, "go-models.json"))).fetch("data").select { |row| row.fetch("id") == "deepseek-v4.1-flash" }
report = { "scratch_root" => root, "sources" => records, "openrouter_endpoints" => router.fetch("endpoints"), "go_deepseek_models" => go }
File.write(File.join(root, "retrieval.json"), JSON.pretty_generate(report) + "\n")
puts root

require "json"
require "open3"
require "time"
require "net/http"
root = "/tmp/opencode-observation-20261211-198205-nukk98/private"
def tail(path, bytes = 16000)
  File.open(path, "rb") { |f| f.seek([f.size - bytes, 0].max); f.read.lines.last(12) }
end
pid = 198315
env = File.binread("/proc/#{pid}/environ").split("\0").to_h { |entry| entry.split("=", 2) }
client = Net::HTTP.new("127.0.0.1", 4096, nil)
client.open_timeout = 2
client.read_timeout = 2
request = Net::HTTP::Get.new("/global/health")
request.basic_auth("opencode", env.fetch("OPENCODE_SERVER_PASSWORD"))
begin
  response = client.request(request)
  puts JSON.generate({ "local_health_http_status" => response.code })
rescue StandardError => e
  puts JSON.generate({ "local_health_error" => e.class.to_s })
end
puts JSON.generate({ "process_io" => File.read("/proc/#{pid}/io"),
  "process_stat" => File.read("/proc/#{pid}/stat") })
events = File.join(root, "opencode-events.txt")
if File.file?(events)
  rows = tail(events, 32000).filter_map { |line| JSON.parse(line) rescue nil }
  puts JSON.generate({ "events_bytes" => File.size(events), "events_modified_at" => File.mtime(events),
    "last_events" => rows.last(5).map { |r| { "received_at_ms" => r["received_at_ms"], "type" => r.dig("event", "type"),
      "status" => r.dig("event", "properties", "status"), "finish_reason" => r.dig("event", "properties", "part", "reason") } } })
end
logs = [File.join(root, "server.log"), *Dir[File.join(root, "data/opencode/log/*.log")]]
logs.each do |path|
  next unless File.file?(path)
  lines = tail(path).map do |line|
    line = line.scrub.gsub(/(?:Bearer\s+|sk-)[A-Za-z0-9._-]+/i, "[redacted]")
    line[0, 400]
  end
  puts JSON.generate({ "log" => path.delete_prefix(root + "/"), "bytes" => File.size(path), "modified_at" => File.mtime(path), "last_lines" => lines })
end
db = File.join(root, "data/opencode/opencode.db")
if File.file?(db)
  query = <<~SQL
    SELECT id, time_created, time_updated, json_extract(data,'$.role') AS role,
      json_extract(data,'$.time.completed') AS completed,
      json_extract(data,'$.finish') AS finish,
      json_extract(data,'$.error.name') AS error_name
    FROM message ORDER BY time_created DESC LIMIT 4;
    SELECT id, message_id, time_updated, json_extract(data,'$.type') AS type,
      json_extract(data,'$.tool') AS tool, json_extract(data,'$.state.status') AS tool_status,
      length(json_extract(data,'$.text')) AS text_length,
      length(json_extract(data,'$.state.output')) AS output_length
    FROM part ORDER BY time_updated DESC LIMIT 8;
  SQL
  out, err, status = Open3.capture3("sqlite3", "-readonly", "-json", db, query)
  puts "database_status=#{status.exitstatus}"
  puts(status.success? ? out : err.lines.first)
end

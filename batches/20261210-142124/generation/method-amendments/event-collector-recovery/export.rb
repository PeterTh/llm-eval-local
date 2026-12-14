require "json"
require "digest"
require "open3"
require "etc"

raise "Expected evaluation account" unless Process.uid == Etc.getpwnam("llmtest").uid
directory = "/tmp/opencode-observation-20261210-41303-s1w8z1/private/data/opencode"
database = File.join(directory, "opencode.db")
query = "SELECT id,aggregate_id,seq,type,data FROM event WHERE type='message.part.updated.1' AND json_extract(data,'$.part.type')='step-finish' ORDER BY seq"
output, error, status = Open3.capture3("sqlite3", "-readonly", "-json", database, query)
raise "Native export failed" unless status.success?
rows = JSON.parse(output).map { |row| row.merge("data" => JSON.parse(row.fetch("data"))) }
log = File.join(directory, "log/opencode.log")
lines = File.readlines(log, chomp: true)
streams = lines.select { |line| line.match?(/\bmessage=stream(?:\s|$)/) }
raise "Unexpected recovery scope" unless rows.size == 26 && streams.size == 26
raise "Unexpected fields in stream log" if streams.any? { |line| line.match?(/api.?key|authorization|bearer|password|secret/i) }
puts JSON.generate({ "native_accounting_events" => rows, "native_stream_log_lines" => streams,
  "native_log_error_count" => lines.count { |line| line.match?(/\blevel=(ERROR|FATAL)\b/) },
  "native_database_sha256" => Digest::SHA256.file(database).hexdigest,
  "native_database_wal_sha256" => Digest::SHA256.file(database + "-wal").hexdigest,
  "native_log_sha256" => Digest::SHA256.file(log).hexdigest })

require "json"
require "digest"

path = ARGV.fetch(0)
raise "Unexpected staging path" unless path.match?(%r{\A/home/petert/\.ember11-receipt-permission-[^/]+/opencode-transcript\.txt\z})
stat = File.lstat(path)
raise "Unexpected receipt owner/type/mode" unless stat.file? && stat.uid == Process.uid && (stat.mode & 0777) == 0600
before = Digest::SHA256.file(path).hexdigest
record = JSON.parse(File.read(path))
raise "Unexpected receipt identity" unless record["run_id"] == "unstructured_muse-ember-1.1-oc-medium_omp_r2"
File.chmod(0644, path)
raise "Receipt content changed" unless Digest::SHA256.file(path).hexdigest == before
puts JSON.generate({ "path" => path, "sha256" => before, "before_mode" => "0600", "after_mode" => "0644", "content_unchanged" => true })

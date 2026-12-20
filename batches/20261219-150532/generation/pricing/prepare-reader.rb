require "fileutils"
require "digest"
require "json"
require "open3"
require "time"
root=__dir__
raise if File.exist?(root+"/preparation.json")
lib="/home/petert/llm_para_campaigns/20261219-150532-gpt63-astra-medium/method/lib/codex_usage.rb"
FileUtils.cp(lib,root)
%w[read-request-usage.rb test-request-usage.rb codex_usage.rb].each{|name|File.chmod(0644,root+"/"+name)}
out,err,status=Open3.capture3("ruby",root+"/test-request-usage.rb","--seed","20261220")
File.write(root+"/tests.log",out+err,mode:"wx")
puts out,err
raise unless status.success? && out.include?("8 runs, 11 assertions, 0 failures, 0 errors, 0 skips")
template="/home/petert/llm_para_campaigns/20261123-155235-gpt62-astra-sol-medium/pricing"
report={"prepared_at"=>Time.now.utc.iso8601,"template"=>template,"tests_passed"=>true,"native_sessions_read"=>false,
 "template_sha256"=>%w[read-request-usage.rb test-request-usage.rb].to_h{|n|[n,Digest::SHA256.file(template+"/"+n).hexdigest]},
 "prepared_sha256"=>%w[read-request-usage.rb test-request-usage.rb codex_usage.rb tests.log].to_h{|n|[n,Digest::SHA256.file(root+"/"+n).hexdigest]},
 "changes"=>"Only the single Astra 6.3 profile, batch, fixture names and 220-record scope. The previous Astra profile must now be rejected. Counters and reconciliation unchanged.",
 "policy"=>"No session scan; use only the 220 completed observations and archived session paths pinned by the exact recovery, while idle."}
File.write(root+"/preparation.json",JSON.pretty_generate(report)+"\n",mode:"wx")
File.chmod(0711,root)

require "json"
require "time"
require "open3"
require "fileutils"
require "digest"
$stdout.sync=true
campaign="/home/petert/llm_para_campaigns/20261216-135024-deepseek41-flash-1214-opencode-high/evaluation"
config=JSON.parse(File.read(campaign+"/campaign.json"))
base="/home/petert/llm_timing_audit/20261218-deepseek41-flash-1214-opencode-high"
root=base+ARGV.fetch(0)
progress=campaign+"/audit-full-progress.json"
prior=JSON.parse(File.read(progress))
launch=JSON.parse(File.read(campaign+"/audit-full-launch.json"))
stage={"":"primary_full","-priority":"independent_review","-sol61":"sol61_adjudication","-qtclustering":"qtclustering_full"}
raise unless stage.keys.map(&:to_s).include?(ARGV[0]) && prior["phase"]=="stopped" && prior["stopped_phase"]==stage[ARGV[0].to_sym]
unit=launch.fetch("unit")
state,status=Open3.capture2("systemctl","--user","show",unit,"-p","ActiveState","--value")
raise unless status.success? && state.strip=="inactive"
raise unless File.realpath("/home/petert/.local/bin/codex")==launch["review_cli_path"] && Digest::SHA256.file(launch["review_cli_path"]).hexdigest==launch["review_cli_sha256"]
require File.join(config.fetch("frozen_pipeline_checkout"),"tools/timing_audit/lib/timing_audit")
driver=config["scratch_root"]+"/review-control/audit-full-driver-policy.rb"
raise unless TimingAudit.sha256_file(driver)==launch["driver_sha256"] && launch["driver_sha256"]==prior["driver_sha256"]
retained=Dir[base+"*/results/*.json"].to_h{|p|[p,TimingAudit.sha256_file(p)]}
ids=TimingAudit.load_jsonl(root+"/inventory.jsonl").map{|r|r["id"]}
verifier=TimingAudit::AuditVerifier.new(root,"full")
pending=ids.reject do |id|
  p=root+"/results/"+id+".json"
  File.file?(p) && verifier.verify_result!(id,JSON.parse(File.read(p)))
end
raise unless pending.sort==ARGV.drop(1).sort && pending.size.between?(1,10) && pending.all?{|id|prior["error"].include?(id+": RuntimeError: Invalid evidence line range")}
attempts=pending.flat_map{|id|Dir[root+"/logs/"+id+"/attempt-*/*"]}.to_h{|p|[p,TimingAudit.sha256_file(p)]}
raise if attempts.empty?
ret=campaign+"/audit-retry-"+Time.now.utc.strftime("%Y%m%dT%H%M%SZ")
Dir.mkdir(ret,0700)
FileUtils.cp(__FILE__,ret+"/retry.rb")
FileUtils.cp(progress,ret+"/prior-progress.json")
FileUtils.cp(campaign+"/audit-full-driver.log",ret+"/prior.log")
record={"started_at"=>TimingAudit.utc_now,"phase"=>prior["stopped_phase"],"reason"=>"Only unaccepted review responses with invalid citation-list syntax. No program runs. Original runner, prompts, schema and static requirements unchanged.","retained_sha256"=>retained,"prior_attempts_sha256"=>attempts,"resume_scope"=>pending,"prior"=>prior,"unit"=>unit,"driver_sha256"=>launch["driver_sha256"],"per_missing_limit"=>3}
TimingAudit.atomic_write(ret+"/retry.json",JSON.pretty_generate(record)+"\n")
cmd=["systemd-run","--user","--collect","--unit="+unit,"--description=DeepSeek 1214 resume static audit from missing responses","--property=WorkingDirectory="+File.dirname(driver),"--setenv=PATH=/home/petert/.local/bin:/usr/local/cuda/bin:/usr/local/bin:/usr/bin:/bin","--property=StandardOutput=append:"+campaign+"/audit-full-driver.log","--property=StandardError=append:"+campaign+"/audit-full-driver.log","/usr/bin/ruby",driver]
raise unless system(*cmd)
out,status=Open3.capture2("systemctl","--user","show",unit,"-p","ActiveState","-p","MainPID","-p","InvocationID")
raise unless status.success? && out.include?("ActiveState=active")
TimingAudit.atomic_write(ret+"/activation.json",JSON.pretty_generate({"launched_at"=>TimingAudit.utc_now,"properties"=>out,"command"=>cmd})+"\n")
puts ret, pending, out

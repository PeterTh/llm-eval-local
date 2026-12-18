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
record={"started_at"=>TimingAudit.utc_now,"phase"=>prior["stopped_phase"],"reason"=>"Only unaccepted review responses with invalid citation-list syntax. No program runs. Same runner, prompts, model and static requirements. Separate restricted schema makes the existing single-range citation requirement explicit for unaccepted responses. Unchanged canonical schema and final validator.","retained_sha256"=>retained,"prior_attempts_sha256"=>attempts,"resume_scope"=>pending,"prior"=>prior,"unit"=>unit,"driver_sha256"=>launch["driver_sha256"],"per_missing_limit"=>3}
TimingAudit.atomic_write(ret+"/retry.json",JSON.pretty_generate(record)+"\n")
ENV["PATH"]="/home/petert/.local/bin:/usr/local/cuda/bin:/usr/local/bin:/usr/bin:/bin"
model=ARGV[0]=="-sol61" ? "gpt-6.1-sol" : "gpt-5.6-luna"
effort=ARGV[0]=="-sol61" ? "xhigh" : "high"
TimingAudit::AuditRunner.new(output_dir:root,scope:"full",jobs:1,model:model,effort:effort,only_ids:pending)
stage_dir=ret+"/citation-only"
Dir.mkdir(stage_dir)
%w[manifest.yaml inventory.jsonl trial-ids.txt runner-snapshot.rb prompt-template.txt result-schema.json].each{|item|FileUtils.cp(root+"/"+item,stage_dir) if File.file?(root+"/"+item)}
%w[results logs].each{|n|Dir.mkdir(stage_dir+"/"+n)}
pending.each{|id|FileUtils.cp_r(root+"/logs/"+id,stage_dir+"/logs/"+id)}
schema=JSON.parse(File.read(root+"/result-schema.json"))
field=schema.fetch("properties").fetch("evidence").fetch("items").fetch("properties").fetch("lines")
raise unless field=={"type"=>"string"}
field["pattern"]="^[1-9][0-9]*(-[1-9][0-9]*)?$"
TimingAudit.atomic_write(stage_dir+"/result-schema.json",JSON.pretty_generate(schema)+"\n")
manifest=YAML.safe_load_file(root+"/manifest.yaml")
manifest["citation_only_retry"]={"original_manifest_sha256"=>TimingAudit.sha256_file(root+"/manifest.yaml"),"original_schema_sha256"=>manifest.dig("artifacts","result_schema_sha256"),"selected_ids"=>pending,"model"=>model,"effort"=>effort,"purpose"=>"Require existing citation syntax during response generation; no semantic change."}
manifest.fetch("artifacts")["result_schema_sha256"]=TimingAudit.sha256_file(stage_dir+"/result-schema.json")
TimingAudit.atomic_write(stage_dir+"/manifest.yaml",YAML.dump(manifest))
puts ret
TimingAudit::AuditRunner.new(output_dir:stage_dir,scope:"full",jobs:[pending.size,3].min,model:model,effort:effort,only_ids:pending,retries:3).run
pending.each do |id|
  from=stage_dir+"/results/"+id+".json"
  to=root+"/results/"+id+".json"
  raise if File.exist?(to)
  TimingAudit::AuditVerifier.new(stage_dir,"full").verify_result!(id,JSON.parse(File.read(from)))
  Dir[stage_dir+"/logs/"+id+"/attempt-*"].each do |src|
    dest=root+"/logs/"+id+"/"+File.basename(src)
    next if File.directory?(dest)
    md=YAML.safe_load_file(src+"/metadata.yaml")
    prev=YAML.safe_load_file(root+"/logs/"+id+"/attempt-01/metadata.yaml")
    raise unless md["prompt_sha256"]==prev["prompt_sha256"] && md["model"]==prev["model"] && md["reasoning_effort"]==prev["reasoning_effort"]
    FileUtils.cp_r(src,dest)
  end
  FileUtils.cp(from,to)
  verifier.verify_result!(id,JSON.parse(File.read(to)))
end
retained.merge(attempts).each{|p,h|raise "Evidence changed" unless TimingAudit.sha256_file(p)==h}
verifier.run(write_summary:false)
TimingAudit.atomic_write(ret+"/recovery.json",JSON.pretty_generate({"checked_at"=>TimingAudit.utc_now,"updated_schema_sha256"=>manifest.dig("artifacts","result_schema_sha256"),"verified_unchanged_files"=>retained.size+attempts.size,"standalone_schema"=>true,"original_manifest_and_validator_unchanged"=>true,"recovered"=>pending.to_h{|id|[id,TimingAudit.sha256_file(root+"/results/"+id+".json")]}})+"\n")
cmd=["systemd-run","--user","--collect","--unit="+unit,"--description=DeepSeek 1214 resume static audit from missing responses","--property=WorkingDirectory="+File.dirname(driver),"--setenv=PATH=/home/petert/.local/bin:/usr/local/cuda/bin:/usr/local/bin:/usr/bin:/bin","--property=StandardOutput=append:"+campaign+"/audit-full-driver.log","--property=StandardError=append:"+campaign+"/audit-full-driver.log","/usr/bin/ruby",driver]
raise unless system(*cmd)
out,status=Open3.capture2("systemctl","--user","show",unit,"-p","ActiveState","-p","MainPID","-p","InvocationID")
raise unless status.success? && out.include?("ActiveState=active")
TimingAudit.atomic_write(ret+"/activation.json",JSON.pretty_generate({"launched_at"=>TimingAudit.utc_now,"properties"=>out,"command"=>cmd})+"\n")
puts ret, pending, out

# frozen_string_literal: true
require "json"
require "time"
require "digest"
require "fileutils"
root = "/home/petert/llm_para_campaigns/20261219-150532-gpt63-astra-medium/evaluation"
scratch = "/SSD-local/llm-eval-reproducible/evaluation/gpt63-astra-medium-20261220-20261220-2270066-s9ssnr"
batch = "20261219-150532"
audit = "/home/petert/llm_timing_audit/20261220-gpt63-astra-medium"
read = ->(p) { JSON.parse(File.read(p)) }
sha = ->(p) { Digest::SHA256.file(p).hexdigest }
write = ->(p,d) { File.open(p, "wx") { |f| f.write(JSON.pretty_generate(d)+"\n") } }
pre = root+"/audit-completion-before-quality-finalization.json"
res = read.call(pre)
raise unless res["integrity_checks_passed"] && res["source_only"] && !res["passed"] &&
  res["unique_programs"] == 120 && res["verdicts"] == {"valid"=>102,"invalid"=>18} &&
  res["unresolved"] == [] && res["overlay_verdict_changes"] == [] &&
  res["decision_roots"] == [audit,audit+"-qtclustering"]
bound = res.fetch("input_sha256")
bound.each { |p,d| raise p unless sha.call(p) == d }
nat = root+"/validation-completion-review.json"
spmv = root+"/spmv-review/spmv-work-count-full/completion.json"
v = read.call(nat)
raise unless v.values_at("completed","passed","passing_mpi_hybrid","passing_qtclustering","source_commit") == [220,220,110,20,"e571930ccc0ec4192ca2ac8179850f063e795ad4"]
s = read.call(spmv)
raise unless s.values_at("population","remaining","evidence_verified","new_failures","full_scope_accounted_for") == [20,0,true,[],true]
id = "spmv_gpt-6.3-astra-medium_mpi_r2"
follow = res.fetch("pilot_mandatory_followups")
raise "Pilot scope" unless follow.size == 1 && follow.first.values_at("program_id","first_verdict","independent_work_count_finding","final_verdict","needs_source_grounded_completion_check") == [id,"valid","no_work_count_omission_identified","valid",true]
path = [batch,id,"spmv","spmv.cpp"].join("/")
src = scratch+"/original-backup/"+path
raise id unless sha.call(src) == sha.call(scratch+"/generated/"+path)
lines = File.readlines(src)
anchors={299=>"MPI_Barrier",300=>"MPI_Wtime",301=>"iterations",302=>"spmvCpu",303=>"MPI_Wtime",305=>"MPI_MAX",307=>"seconds"}
anchors.each { |n,str| raise "#{id}:#{n}" unless lines.fetch(n-1).include?(str) }
ref = root+"/spmv-review/spmv-work-count-full/reviews/"+id+".json"
wr = read.call(ref)
raise "Missing work-count check" unless wr.fetch("primary_quality_check").fetch("sampled_ids").include?(id) && wr.fetch("compiled_evidence").any? { |x| x["file"]=="host-assembly.txt" && x.fetch("excerpts").any? { |e| e.fetch("first_line")<=3354 && e.fetch("last_line")>=3394 && e.fetch("text").scan("MPI_Wtime").size==2 } }
inputs = [ref,audit+"/results/"+id+".json"]
records = [{"program_id"=>id,"path"=>path,"original_sha256"=>sha.call(src),"lines"=>anchors.keys,"review_sha256"=>inputs.to_h { |p| [p,sha.call(p)] },
  "source_check"=>"Timed local row computations follow MPI_Barrier, double MPI_MAX of elapsed durations reaches the printed value. Separate retained binary inspection confirms nested CSR, output row, and outer iteration branches 3384,3388,3392 between MPI_Wtime reads at 3354 and 3394.",
  "confirmed_verdict"=>"valid","work_count_finding"=>wr.fetch("finding")}]
retries = Dir[root+"/audit-retry-*/retry.json"].sort
raise unless retries.size == 1
recoveries = []
checks_done = retries.to_h do |p|
  d = read.call(p)
  files = d.fetch("retained_sha256").merge(d.fetch("prior_attempts_sha256"))
  files.each { |f,digest| raise f unless sha.call(f) == digest }
  rec = File.join(File.dirname(p),"recovery.json")
  recovery = read.call(rec)
  raise unless recovery["original_manifest_and_validator_unchanged"] && recovery.fetch("recovered").keys.sort == d.fetch("resume_scope").sort
  recoveries << rec
  [p,files.size]
end
now = Time.now.utc.iso8601(6)
fp = root+"/pilot-compiled-work-count-followup.json"
out = root+"/audit-completion-review.json"
copy = root+"/"+File.basename(__FILE__)
raise if [fp,out].any? { |p| File.exist?(p) }
FileUtils.cp(__FILE__,copy)
write.call(fp,{"checked_at"=>now, "source_commit"=>v.fetch("source_commit"),"source_only"=>true,
   "records"=>records,"agreed_with_final_decisions"=>true,"prior_artifact_checks"=>checks_done})
[pre,nat,spmv,fp,copy,*recoveries,*retries].each { |p| bound[p] = sha.call(p) }
follow.each { |r| r.merge!("needs_source_grounded_completion_check"=>false,"source_grounded_followup"=>fp) }
res.merge!("passed"=>true, "finalized_at"=>now,"quality_finalization"=>{
  "cross_audit_verdict_conflicts"=>[],"new_policy_decisions"=>[],"source_grounded_resolutions"=>[],
  "no_program_changes_or_execution"=>true,"compiled_work_count_confirmations"=>records.size,"finalizer_sha256"=>sha.call(copy)},
  "decision"=>"Accept the final audit inventory for a separate, reusable timing-only correction pilot. No changes to the validated source or measured programs at this stage.")
write.call(out,res)
puts JSON.generate(res.slice("passed","unique_programs","verdicts","quality_finalization"))

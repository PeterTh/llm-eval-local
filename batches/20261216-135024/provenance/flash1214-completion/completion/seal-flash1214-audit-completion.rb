# frozen_string_literal: true
require "json"
require "time"
require "digest"
require "fileutils"
root = "/home/petert/llm_para_campaigns/20261216-135024-deepseek41-flash-1214-opencode-high/evaluation"
scratch = "/SSD-local/llm-eval-reproducible/evaluation/deepseek41-flash-1214-high-20261218-20261218-797617-l319d1"
batch = "20261216-135024"
audit = "/home/petert/llm_timing_audit/20261218-deepseek41-flash-1214-opencode-high"
read = ->(p) { JSON.parse(File.read(p)) }
sha = ->(p) { Digest::SHA256.file(p).hexdigest }
write = ->(p,d) { File.open(p, "wx") { |f| f.write(JSON.pretty_generate(d)+"\n") } }
pre = root+"/audit-completion-before-quality-finalization.json"
res = read.call(pre)
raise unless res["integrity_checks_passed"] && res["source_only"] && !res["passed"] &&
  res["unique_programs"] == 119 && res["verdicts"] == {"valid"=>45,"invalid"=>74} &&
  res["unresolved"] == [] && res["overlay_verdict_changes"] == [] &&
  res["decision_roots"] == [audit,audit+"-qtclustering"]
bound = res.fetch("input_sha256")
bound.each { |p,d| raise p unless sha.call(p) == d }
nat = root+"/validation-completion-review.json"
spmv = root+"/spmv-review/spmv-work-count-full/completion.json"
v = read.call(nat)
raise unless v.values_at("completed","passed","passing_mpi_hybrid","passing_qtclustering","source_commit") == [220,216,109,20,"6215da45fd8c9e4d4860f5d395d056b80e63041b"]
s = read.call(spmv)
raise unless s.values_at("population","remaining","evidence_verified","new_failures","full_scope_accounted_for") == [20,0,true,[],true]
checks = {
  "black-scholes_deepseek-v4.1-flash-1214-oc-high_mpi_r4" => [
    {196=>"Partition",213=>"MPI_Barrier",214=>"auto start",217=>"blackScholes(",236=>"MPI_Gatherv",241=>"auto end",245=>"duration.count()"},
    "Disjoint option ranges can enter pricing immediately after each local timestamp. Gatherv ensures completion, not a common start; no post-start rank-zero dependency gates the other ranges. Root-local elapsed time is not sufficient."],
  "cahn-hilliard_deepseek-v4.1-flash-1214-oc-high_mpi_r1" => [
    {253=>"Decompose",302=>"MPI_Barrier",303=>"auto start",308=>"exchangeHalos",311=>"computeChemicalPotential",325=>"MPI_Barrier",326=>"auto end",330=>"duration.count()"},
    "The z slabs are complementary. Peer halo exchanges and chemical potential updates can begin independently of rank zero after the entry barrier. The final barrier ensures completion, but rank zero alone need not measure the longest interval."]
}
follow = res.fetch("pilot_mandatory_followups")
raise unless follow.map { |r| r.fetch("program_id") }.sort == checks.keys.sort
records = follow.map do |r|
  id = r.fetch("program_id")
  raise id unless r.values_at("first_verdict","independent_verdict","final_verdict","decision_basis","needs_source_grounded_completion_check") == ["invalid","invalid","invalid","sol_adjudication",true]
  bench = id.split("_")[0]
  path = [batch,id,bench,bench.tr("-","_")+".cpp"].join("/")
  src = scratch+"/original-backup/"+path
  raise id unless sha.call(src) == sha.call(scratch+"/generated/"+path)
  lines = File.readlines(src)
  anchors,note = checks.fetch(id)
  anchors.each { |n,str| raise "#{id}:#{n}" unless lines.fetch(n-1).include?(str) }
  digests = ["","-priority","-sol61"].to_h do |suffix|
    ref = audit+suffix+"/results/"+id+".json"
    raise ref unless read.call(ref).values_at("program_id","verdict") == [id,"invalid"]
    [ref,sha.call(ref)]
  end
  {"program_id"=>id,"path"=>path,"original_sha256"=>sha.call(src),"lines"=>anchors.keys,"review_sha256"=>digests,
   "source_check"=>note,"confirmed_verdict"=>"invalid","timing_only_fix_possible"=>true}
end
retries = Dir[root+"/audit-retry-*/retry.json"].sort
raise unless retries.size == 2
checks_done = retries.to_h do |p|
  d = read.call(p)
  files = d.fetch("retained_sha256").merge(d.fetch("prior_attempts_sha256"))
  files.each { |f,digest| raise f unless sha.call(f) == digest }
  [p,files.size]
end
rec = File.join(File.dirname(retries.last),"recovery.json")
raise unless read.call(rec)["original_manifest_and_validator_unchanged"]
now = Time.now.utc.iso8601(6)
fp = root+"/pilot-root-gating-followup.json"
out = root+"/audit-completion-review.json"
copy = root+"/"+File.basename(__FILE__)
raise if [fp,out].any? { |p| File.exist?(p) }
FileUtils.cp(__FILE__,copy)
write.call(fp,{"checked_at"=>now, "source_commit"=>v.fetch("source_commit"),"source_only"=>true,
   "records"=>records,"agreed_with_final_decisions"=>true,"prior_artifact_checks"=>checks_done})
[pre,nat,spmv,fp,copy,rec,*retries].each { |p| bound[p] = sha.call(p) }
follow.each { |r| r.merge!("needs_source_grounded_completion_check"=>false,"source_grounded_followup"=>fp) }
res.merge!("passed"=>true, "finalized_at"=>now,"quality_finalization"=>{
  "cross_audit_verdict_conflicts"=>[],"new_policy_decisions"=>[],"source_grounded_resolutions"=>[],
  "no_program_changes_or_execution"=>true,"root_gating_confirmations"=>records.size,"finalizer_sha256"=>sha.call(copy)},
  "decision"=>"Accept the final audit inventory for a separate, reusable timing-only correction pilot. No changes to the validated source or measured programs at this stage.")
write.call(out,res)
puts JSON.generate(res.slice("passed","unique_programs","verdicts","quality_finalization"))

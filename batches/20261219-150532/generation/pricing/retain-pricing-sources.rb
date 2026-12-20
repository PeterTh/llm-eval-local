require "digest"
require "time"
require "json"
require "fileutils"
base="/home/petert/llm_para_campaigns/20261219-150532-gpt63-astra-medium/pricing"
FileUtils.mkdir_p(base,mode:0700)
urls={"pricing.md"=>"https://developers.openai.com/api/docs/pricing.md","astra-model.md"=>"https://developers.openai.com/api/docs/models/gpt-6.3-astra.md"}
prices=File.read(__dir__+"/pricing.md")
model=File.read(__dir__+"/astra-model.md")
raise "Pricing evidence mismatch" unless model.include?("Model ID: `gpt-6.3-astra`") && model.include?("Above 272,000 input tokens") &&
 prices.include?("| gpt-6.3-astra | $8.00 | $40.00 | $0.40 | $10.00 | $20.00 | $16.00 | $60.00 | $0.80 | $20.00 | $40.00 |") &&
 prices.include?("272,000 input tokens, including cached input")
raise "Existing rates" if File.exist?(base+"/pricing-options.json")
sources=urls.to_h do |name,url|
  raise if File.exist?(base+"/"+name)
  FileUtils.cp(__dir__+"/"+name,base)
  [name,{"url"=>url,"sha256"=>Digest::SHA256.file(base+"/"+name).hexdigest,"bytes"=>File.size(base+"/"+name)}]
end
o={"schema_version"=>1,"retrieved_at"=>Time.now.utc.iso8601,"pricing_as_of"=>"2026-12-20","sources"=>sources,
  "status"=>"OpenAI Standard, consistent with prior Astra pricing; no subscription bill inferred",
  "standard_rates_usd_per_million"=>{"gpt-6.3-astra-medium"=>{"input"=>8,"cached_input"=>0.4,"output"=>40,"cache_write_30m"=>10,"cache_write_12h"=>20}},
  "context_threshold_input_tokens"=>272000,"long_context_rule"=>"For requests over 272,000 input tokens including cached input, apply 2x input and cache, 1.5x output to the full request.",
  "flex_available_for_these_models"=>false, "non_batch_options"=>{"standard"=>1.0},
  "policy"=>"Standard API-equivalent pricing, no background discount, one profile only; historical records unchanged.",
  "script_sha256"=>Digest::SHA256.file(__FILE__).hexdigest}
File.write(base+"/pricing-options.json",JSON.pretty_generate(o)+"\n",mode:"wx")
FileUtils.cp(__FILE__,base)
puts JSON.generate(o.slice("pricing_as_of","standard_rates_usd_per_million","context_threshold_input_tokens"))

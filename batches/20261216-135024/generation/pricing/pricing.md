# DeepSeek V4.1 Flash 1214 High in OpenCode: API-equivalent pricing

The 220 tasks cost an estimated $1.778425577 in total, or $0.008084 per task,
at the lowest live non-batch [OpenRouter rates for the 1214 edition](https://openrouter.ai/api/v1/models/deepseek/deepseek-v4.1-flash-1214/endpoints)
on 2026-12-18 UTC. ModelRun FP4 quoted $0.035 per million uncached input tokens,
$0.001 per million cached input tokens and $0.22 per million output tokens.
All requests fit its context and output limits. The comparison uses the observed
token mix, including the cache hits recorded by OpenCode. It estimates neither
the subscription bill nor how many cache hits a different provider would deliver.

The 4,025 requests, including compaction, have complete native counters:
9,569,832 uncached input, 180,746,357 cached input, no cache writes and 5,739,705
output tokens. The output count includes reasoning. The largest combined
request was 199,131 tokens; the longest output was 57,445 tokens.

The [Go catalog](https://opencode.ai/inference/go/v1/models) mapped
`opencode-go/deepseek-v4.1-flash` to `deepseek/deepseek-v4.1-flash-1214`
at admission. The comparison endpoint also identifies the December 14 edition,
but its serving configuration and quantization need not match Go's.

[Pricing evidence](pricing-reference.json) records all candidate rates and
selection criteria. The [request summary](request-context-summary.json)
binds the counters to each original native session.

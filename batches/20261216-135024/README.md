# DeepSeek V4.1 Flash 1214 High in OpenCode

The [December 14 edition](generation/model-admissions.json) generated 220 programs:
eleven benchmarks, four backends and five repetitions. All 220 built and passed
internal validation. Four failed external validation: N-body hybrid r2 and Roomsim
CUDA r2, CUDA r5 and OpenMP r2. All 216 eligible programs benchmarked successfully.

## Model and accounting

The OpenCode Go route `opencode-go/deepseek-v4.1-flash` also served the
[October campaign](../20261019-134042/README.md). Each admission in this batch
identifies the canonical model as `deepseek/deepseek-v4.1-flash-1214`.
The two profiles remain separate. [Native accounting and rates](generation/pricing/pricing.md)
cover all 4,025 requests, including compaction, across the 220 completed sessions.
The cost estimate is API-equivalent, not a subscription charge.

## Validation and timing

The [SpMV work-count check](validation/spmv-work-count/export.json) covers all
20 implementations. The [timing review](timing-audit/resolved-selection.json)
covers 109 validated MPI/hybrid programs and all 20 QT implementations, ten of
which overlap. Luna performed the initial checks and Sol 6.1 adjudicated
disagreements. All 74 [timing-only corrections](timing-corrections/README.md)
passed revalidation with identical numerical output.

- [Generated sources](https://github.com/PeterTh/llm-eval-generated/tree/6215da45fd8c9e4d4860f5d395d056b80e63041b/20261216-135024)
- [Timing-corrected sources](https://github.com/PeterTh/llm-eval-generated/tree/fe5713ca398f46eec59e6b4b53204f1496ecad40/20261216-135024)

## Measurements

All 44 cells use the established sizes, iteration counts, resource profiles and
timeouts. The [216 successful measurements](benchmark/summary.json) include the
four reusable preflights. Each measurement comprises one warm-up and five samples.
The post-maintenance host used the confirmed 2.0 GHz CPU limits. No earlier
program was rerun; historical performance equivalence is not assumed.

[Hybrid SpMV](../../analysis/notes/individual/spmv_deepseek-v4.1-flash-1214-oc-high_hybrid_r4.md)
is the one new cell winner. The [comparison snapshot](../../analysis/notes/2026-12-18-flash1214-opencode-winner-context.json)
checks the previous release against the combined scores. The [completion index](provenance/flash1214-completion/index.json)
locates measurement controls, source reviews, recovery receipts and pricing
evidence without duplicating build trees, source files or full agent transcripts.

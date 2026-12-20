# GPT-6.3 Astra Medium in Codex

All 220 programs passed external validation and benchmarking: 55 per backend,
with five measured executions after one warmup. The [summary](summary.json)
and [aggregate](aggregate/aggregate_results.csv) cover the full batch.
The [combined release](../../release/README.md) scores all profiles together.

## Generation and cost

[Generated sources](https://github.com/PeterTh/llm-eval-generated/tree/e571930ccc0ec4192ca2ac8179850f063e795ad4/20261219-150532)
are retained separately. The [generation records](generation/observations.jsonl)
and [exact usage](../../metadata/codex-usage/20261219-150532.jsonl) cover all
220 Medium tasks. The [request audit](generation/pricing/request-context-audit.json)
reconciles all 4,835 requests to 118,597,891 tokens. The
[Standard API comparison](generation/pricing/pricing-reference.json) totals
$139.327218 ($0.633306 per observation), not subscription billing.

## Validation, timing and performance

[Validation records](validation/records.jsonl) include the stage outcomes,
commands, output and provenance. The [SpMV work-count audit](validation/spmv-work-count/export.json)
covers all 20 implementations. [Observer evidence](provenance/observer-continuations/index.json)
records the additional Stencil3D output helper and the exact checks for
reusing completed validation results.

The [timing selection](timing-audit/resolved-selection.json) covers all 110 MPI
and hybrid implementations plus QT clustering on all four backends: 120 distinct
programs in total. Ten Roomsim and eight QT clustering programs have
[revalidated timing-only corrections](timing-corrections/README.md).
The [corrected sources](https://github.com/PeterTh/llm-eval-generated/tree/e46c43889e8b3b4cab28f74a8bb8b0b6b099406b/20261219-150532)
differ only in those 18 programs. Benchmark records carry both revisions where applicable.

The [benchmark configuration](benchmark/provenance/benchmark_config.yaml)
uses the same 44 problem sizes and iteration counts as the other campaigns.
The four Black–Scholes preflight results are included once. The
[review context](../../analysis/notes/2026-12-20-astra63-medium-winner-context.json)
links the ten new winners to their comparison groups; the
[explanatory probes](../../analysis/notes/2026-12-20-astra63-medium-outlier-probes.json)
are separate from all scored samples.

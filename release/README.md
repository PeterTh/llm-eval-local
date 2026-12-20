# Combined release: 2026-12-20

This is a reproducible view over twenty retained campaigns, not a second raw-data archive.
`catalog.json` declares the input locations, generated-source revisions and expected counts.
The original campaign remains unchanged in `data/`; the 660 Claude 5 runs remain in
`batches/20260901-162328/`; GPT-6 is under `batches/20260929-135931/`;
Opus 5.5 is under `batches/20261002-142720/`; Sol 6.1 medium and xhigh are under
`batches/20261006-204623/`; Haiku 5.5 is under `batches/20261012-111947/`;
Sonnet 5.5 is under `batches/20261014-212207/`; Sol 6.1 Medium in OpenCode is under
`batches/20261017-192226/`; Luna 6 Medium in OpenCode is under
`batches/20261018-224015/`; DeepSeek V4.1 Flash High in OpenCode is under
`batches/20261019-134042/`; Haiku 5.5 Medium in OpenCode is under
`batches/20261025-170040/`; Terra 6.1 Medium in Codex is under
`batches/20261028-200951/`; Beam 1.0 Medium in OpenCode is under
`batches/20261025-170121/`; Terra 6.1 XHigh in Codex is under
`batches/20261102-030935/`; Terra 6.1 Ultra in Codex is under
`batches/20261105-131145/`; Fable 5.1 Medium in Claude Code is under
`batches/20261011-092100/`; Astra and Sol 6.2 Medium in Codex are under
`batches/20261123-155235/`; Muse Ember 1.1 Medium in OpenCode is under
`batches/20261210-142124/`; DeepSeek V4.1 Flash 1214 High in OpenCode is under
`batches/20261216-135024/`; Astra 6.3 Medium in Codex is under
`batches/20261219-150532/`. Catalog-declared observation replacements join their
own validation, benchmark and generation evidence by exact run ID; untouched
observations retain their original records and source revisions.

The catalog's
`codex_usage_overlays` joins exact reported counters for all 1,980 GPT-5.6 runs from
`metadata/codex-usage/20260805-120633.jsonl`, preserving the original terminal
counter and session provenance. The GPT-6, Sol 6.1 and non-Ultra Terra 6.1 native
aggregates use the same exact usage evidence directly; all 1,540 rows are verified
against their recovered counters. The 220 Ultra observations bind unique-request
usage across parent and child sessions. Their parent tasks all completed; 49
observations retain interrupted-request uncertainty, so their recorded token
counts and API-equivalent costs are explicitly labeled as lower bounds.
OpenCode's 1,540 observations retain native request/session counters, including
compaction, and deduplicated effective-configuration records. Usage is complete
for 1,535 observations; four model-terminated sessions and one genuine task-budget
timeout retain explicit lower bounds and have no full-task cost estimate. Pricing-context
checks bind to the native session exports; provider retry waits are excluded from
generation duration.

This release includes GPT-6 validation, timing review and benchmarks.
The shared correction campaign at `corrections/20261001-gpt6-qt/` applies 81
revalidations and exactly 32 historical QT benchmark replacements. Initial GPT-6
validation observed 611 passes; two confirmed pre-existing defects failed corrected
revalidation, and eleven implementations fail supplemental external validation, giving
598 eligible programs. Original observations remain accessible. All 4,435 unrelated
historical benchmark records from the shared correction campaign are guarded unchanged.

The initial Claude 5 generation harness and campaign tooling are published at
[`fa046134`](https://github.com/PeterTh/llm-eval-experiment/tree/fa046134cf22a2cb3b8398567f2cf4115bceb021).
This is a post-campaign source snapshot, not a claim that the runs were launched
from that later commit. The catalog pins the generation script/helper; retained
manifests and the pipeline layout pin the actual evaluation method files by content.

- 10,120 programs, 46 model/effort/harness profiles, 220 programs each.
- 8,869 effectively validated programs and eligible benchmark attempts; 8,463 successful measurements.
- 1,538 timing-fixed programs (including two failed revalidations), with source history.
- 44 benchmark/backend cells, all with reviewed winners; 119 retained reviews total.

[Astra 6.3 Medium](../batches/20261219-150532/README.md) contributes 220
successful measurements, 18 with revalidated timing corrections. The
[comparison](../analysis/notes/2026-12-20-astra63-medium-winner-context.json)
covers ten new winners and verifies all 9,900 earlier observations outside
the jointly recalculated score. [Diagnostic comparisons](../analysis/notes/2026-12-20-astra63-medium-outlier-probes.json)
are excluded from scoring.

[DeepSeek V4.1 Flash 1214 High](../batches/20261216-135024/README.md) contributes
216 successful benchmarks, including 74 revalidated timing corrections. Four
external-validation failures remain in scoring. The
[comparison snapshot](../analysis/notes/2026-12-18-flash1214-opencode-winner-context.json)
checks all 9,680 prior observations and records 133 changes to joint scores.
[Hybrid SpMV](../analysis/notes/individual/spmv_deepseek-v4.1-flash-1214-oc-high_hybrid_r4.md)
has a new winner. [Native accounting](../batches/20261216-135024/generation/pricing/pricing.md)
covers all 220 tasks and distinguishes the 1214 edition from the earlier Flash route.

Muse Ember 1.1 Medium contributes 211 validation passes and 208 successful
benchmarks, including 68 timing-only corrections. Nine validation failures and
three benchmark warm-up timeouts remain in the dataset. Its genuine generation
timeout still produced a valid, successfully benchmarked program; only its
full-task cost is unavailable. No cell winners change. The
[comparison snapshot](../analysis/notes/2026-12-14-ember11-opencode-winner-context.json)
checks all 9,460 prior observations unchanged apart from joint scoring; the
[pricing note](../analysis/notes/2026-12-14-ember11-opencode-pricing.md) binds
regular API rates to exact native counters. The
[batch summary](../batches/20261210-142124/README.md) records its post-maintenance
measurement environment.

The [seven Sonnet 5 replacements](../batches/20260901-162328/replacements/20261025-isolated-sonnet5/README.md)
include six successful benchmarks and one retained numerical validation failure.
Two needed timing-only corrections. The [comparison snapshot](../analysis/notes/2026-10-25-sonnet5-replacement-context.json)
binds the replaced records and their source revisions.

DeepSeek V4.1 Flash High in OpenCode contributes 211 validated and successfully
benchmarked programs. Its 56 timing-only corrections retain source history;
nine validation failures remain in the dataset. Its CUDA SpMV winner is a practical tie with
the previous Luna result. The [comparison snapshot](../analysis/notes/2026-10-23-deepseek41-opencode-winner-context.json)
pins the preceding release and the unchanged evidence for all 7,480 prior observations.
The [Luna 6](../analysis/notes/2026-10-19-luna6-harness-comparison.md) and
[Sol 6.1 harness comparisons](../analysis/notes/2026-10-18-sol61-harness-comparison.md)
separate all-program outcomes from successful-only runtime comparisons.

Haiku 5.5 Medium in OpenCode contributes 219 validation passes and 217 successful
benchmarks, including 36 timing-only corrections. One numerical validation failure
and two benchmark warm-up timeouts remain in the dataset. It introduces no new
cell winners. The [Haiku harness comparison](../analysis/notes/2026-10-28-haiku55-harness-comparison.md)
compares its outcomes, generation cost and runtime distribution with Claude Code.

Terra 6.1 Medium and XHigh in Codex each contribute 220 validation passes and
220 successful benchmarks, with 26 and 22 timing-only corrections respectively.
Neither introduces new cell winners. Their
[Medium](../analysis/notes/2026-10-29-terra61-codex-winner-context.json) and
[XHigh comparison snapshots](../analysis/notes/2026-11-02-terra61-xhigh-codex-winner-context.json)
bind the preceding releases and unchanged observation evidence. The
[pricing note](../analysis/notes/2026-10-29-terra61-pricing.md) binds both profiles'
API-equivalent costs to exact native counters and request-context evidence.

Terra 6.1 Ultra contributes 219 validation passes and successful benchmarks,
including 22 timing-only corrections. One backend-classification failure remains
in the dataset. Its new Floyd–Warshall CUDA winner receives a
[close-group review](../analysis/notes/individual/floydwarshall_gpt-6.1-terra-ultra_cuda_r1.md).
The [comparison snapshot](../analysis/notes/2026-11-06-terra61-ultra-codex-winner-context.json)
binds unchanged evidence for all 8,580 prior observations. Ultra uses the same
frozen Terra pricing, with delegated usage and uncertainty described in the
[shared pricing note](../analysis/notes/2026-10-29-terra61-pricing.md).

Beam 1.0 Medium in OpenCode contributes 173 effectively validated programs and
142 successful benchmarks, with 45 timing-only corrections retained. Forty native
validation failures, seven supplemental external-validation failures and 31 benchmark failures
remain in the dataset. Eleven independent full-result replicas retain valid
local timing without source changes; this does not waive the single-primary-time
output contract. Beam introduces no new cell winners. The
[comparison snapshot](../analysis/notes/2026-10-30-beam10-opencode-winner-context.json)
verifies that 8,133 prior observations are unchanged except for joint scoring;
the other seven receive the approved external-validation exclusion.
The [pricing note](../analysis/notes/2026-10-30-beam10-opencode-pricing.md)
retains complete native accounting for 219 programs and one partial record.

Fable 5.1 Medium contributes 220 validation passes and successful benchmarks,
including 69 timing-only corrections. Its three new winners have individual
reviews, with limited explanatory diagnostics for the Cholesky and QT outliers.
The [comparison snapshot](../analysis/notes/2026-11-08-fable51-medium-winner-context.json)
binds unchanged observations for all 8,800 prior programs, and the
[pricing note](../analysis/notes/2026-11-08-fable51-pricing.md) describes native
accepted-attempt accounting and frozen rates.

Astra and Sol 6.2 Medium contribute 439 successful measurements from 440 programs,
with one original build failure and 24 timing-only corrections. Their nine new
cell winners have individual reviews; two temporary ablations explain the
Black–Scholes caching and Floyd–Warshall pruning outliers. The
[comparison snapshot](../analysis/notes/2026-11-25-gpt62-medium-winner-context.json)
binds all 9,020 prior observations unchanged apart from joint scoring. Exact
native usage and request-context checks support the
[Standard-price comparison](../analysis/notes/2026-11-25-gpt62-pricing.md).

The [supplemental correctness checks](../analysis/notes/2026-11-04-validation-strengthening.md),
[complete-array comparisons](../analysis/notes/2026-11-04-full-array-validation.md)
and [Unstructured boundary check](../analysis/notes/2026-11-01-unstructured-boundary-validation.md)
are part of current validation. Their 279 source-pinned exclusions affect eligibility,
not the immutable original validation or benchmark evidence. No performance
measurements were rerun for these checks.

`scored_results.csv` is the current analysis and website input. The unchanged historic
log-natural-break threshold procedure is applied to the joint successful-measurement
distribution. `historical_score_changes.csv` records older score changes and distinguishes
joint-threshold changes from affected QT timing-boundary replacements and external-validation exclusions.
The builder also reproduces all 4,620 old scores with the old thresholds as a regression
check. Previous QT observations stay immutable in `data/` and the Claude batch.

`winners.json` retains current winner IDs and comparisons to the original 4,620-run
campaign, five measurements, medians,
ratios, arguments and timing-fix flags. All current winners have individual notes under
`analysis/notes/individual/`; superseded winner notes are retained too. Small median
differences and coarse integer-millisecond timings are identified as practical ties
where appropriate, not treated as statistically established advantages.

Rebuild and check (Ruby standard library only):

```sh
ruby tools/current_release.rb --require-reviews
ruby tools/current_release.rb --check --require-reviews
ruby tools/test_current_release.rb
ruby tools/update_checksums.rb
ruby tools/verify_release.rb
```

`scoring_metadata.yaml` pins the builder, thresholds and retained campaign inputs.
Changes to raw input require an explicit rebuild; website publishing is gated on the
complete artifact verifier as well as the website test suite. See `analysis/README.md`
for regenerating the publication figures and `web/README.md` for a local preview.

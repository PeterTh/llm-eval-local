# LLM Autoparallelization Benchmark Data Repository

This repository contains extended validation, performance benchmarking, scoring,
and analysis artifacts for LLM-based parallelization, using the methodology first
introduced in the paper [**Evaluating the Parallelization Capabilities of
State-of-the-art Agentic Large Language Models**](https://doi.org/10.1007/978-3-032-35248-4_2)
presented at Euro-Par 2026.

It serves as the basis for (and contains the source of) the website

>  **https://peterth.github.io/llm-eval-local**

which enables convenient visualization, filtering and browsing of this dataset.

----

The LLM-generated programs are intentionally not duplicated here. They are retained
in [`llm-eval-generated`](https://github.com/PeterTh/llm-eval-generated) and are joined
to these records by run ID, source batch, repository commit, and staged-content
SHA-256 digest.

## What is retained

- immutable provenance, environment, preflight, calibration, and amendment records;
- all 9,680 current validation outcomes and scoped revalidations, including exact execution output;
- original benchmark outcomes, measured values and wall times, including results now excluded by external validation;
- the current eligible view: 8,433 validated programs and 8,027 successful measurements;
- raw diagnostic logs for failures, sequential references, and amended attempts;
- static MPI/hybrid timing audits, all-backend QT boundary audits,
  1,446 timing-fixed implementations, and scoped rerun comparisons;
- aggregate datasets, scoring inputs, audit records, and final scores;
- compact, provenance-bound Codex usage records for 1,980 GPT-5.6, 660 GPT-6, 1,100 GPT-6.1 and 440 GPT-6.2 runs;
- native OpenCode usage, shared effective configuration and request-context evidence for 1,320 runs
  (1,315 complete usage records and five explicit partial records);
- request-context pricing evidence for all 440 Haiku 5.5 runs across both harnesses;
- the exact final local-evaluation pipeline source snapshot; and
- reproducible analysis source and final publication tables/figures as they are added.

Build directories, binaries, compiler intermediates, copied program sources, repeated
successful build logs, and repeated successful benchmark stdout are excluded. See
[RETENTION.md](RETENTION.md) for the complete policy.

## Dataset layout

Structured per-run records are JSON Lines files partitioned by benchmark and backend:

```text
data/validation/records/<benchmark>/<backend>.jsonl
data/benchmark/records/<benchmark>/<backend>.jsonl
```

Each line is one record and contains its stable run ID. Timing-corrected benchmark
records carry `timing_fixed: true`, source links for both Git revisions, and the
immutable correction-amendment digest. Schemas are under
[`schemas/`](schemas/). Original canonical YAML and CSV outputs remain under their
respective phase directories.

The current combined release is under [`release/`](release/README.md): 9,680 scored
programs across 44 model/effort/harness profiles, using the same scoring procedure applied jointly to eighteen
campaigns. It includes Claude 5, GPT-6, Opus 5.5, Sol 6.1, Terra 6.1, Astra/Sol 6.2, Haiku 5.5, Sonnet 5.5, and Sol 6.1, Luna 6, DeepSeek V4.1 Flash, Haiku 5.5, Beam 1.0 and Muse Ember 1.1 in OpenCode, with timing-corrected measurements and
per-run source history. All 44 current cell winners have individual
analyses; superseded reviews are retained too (108 notes in total).
The website defaults to 31 profiles, retaining Sol 6.1's Medium/XHigh/OpenCode
comparisons; every profile remains available under “All.”

Codex cost estimates use recorded token counts from retained native sessions.
Terra Ultra includes parent and child requests; observations with interrupted
requests carry an explicit uncertainty flag and recorded-cost lower bound.
See [token recovery and cost accounting](analysis/README.md#gpt-56-scorecost-comparison).
The [Sol 6.1](analysis/notes/2026-10-18-sol61-harness-comparison.md) and
[Luna 6 harness comparisons](analysis/notes/2026-10-19-luna6-harness-comparison.md)
compare Codex and OpenCode using the same workload and exact native token counts.
The [Haiku 5.5 comparison](analysis/notes/2026-10-28-haiku55-harness-comparison.md)
compares Claude Code and OpenCode, including request-context pricing in both setups.

The original 4,620-program campaign is archived under `data/`, with its validation,
benchmarking and timing-audit counts in
[`data/release_summary.yaml`](data/release_summary.yaml). The combined release's
counts and provenance are in [`release/catalog.json`](release/catalog.json).

## Campaigns

| Campaign | Programs | Fully validated | Successful benchmarks |
| --- | ---: | ---: | ---: |
| [Original model set](data/release_summary.yaml) | 4,620 | 3,597 | 3,291 |
| [Claude 5: Fable, Opus, Sonnet](batches/20260901-162328/README.md) | 660 | 626 | 613 |
| [GPT-6: Sol, Luna, Astra](batches/20260929-135931/README.md) | 660 | 598 | 577 |
| [Opus 5.5 Medium](batches/20261002-142720/README.md) | 220 | 219 | 219 |
| [Sol 6.1 Medium and XHigh](batches/20261006-204623/README.md) | 440 | 439 | 439 |
| [Haiku 5.5 Medium](batches/20261012-111947/README.md) | 220 | 219 | 219 |
| [Sonnet 5.5 Medium](batches/20261014-212207/README.md) | 220 | 211 | 211 |
| [Sol 6.1 Medium in OpenCode](batches/20261017-192226/README.md) | 220 | 219 | 219 |
| [Luna 6 Medium in OpenCode](batches/20261018-224015/README.md) | 220 | 173 | 143 |
| [DeepSeek V4.1 Flash High in OpenCode](batches/20261019-134042/README.md) | 220 | 211 | 211 |
| [Haiku 5.5 Medium in OpenCode](batches/20261025-170040/README.md) | 220 | 219 | 217 |
| [Terra 6.1 Medium in Codex](batches/20261028-200951/README.md) | 220 | 220 | 220 |
| [Beam 1.0 Medium in OpenCode](batches/20261025-170121/README.md) | 220 | 173 | 142 |
| [Terra 6.1 XHigh in Codex](batches/20261102-030935/README.md) | 220 | 220 | 220 |
| [Terra 6.1 Ultra in Codex](batches/20261105-131145/README.md) | 220 | 219 | 219 |
| [Fable 5.1 Medium](batches/20261011-092100/README.md) | 220 | 220 | 220 |
| [Astra and Sol 6.2 Medium](batches/20261123-155235/README.md) | 440 | 439 | 439 |
| [Muse Ember 1.1 Medium in OpenCode](batches/20261210-142124/README.md) | 220 | 211 | 208 |

Counts include the [supplemental correctness checks](analysis/notes/2026-11-04-validation-strengthening.md),
[complete-array validation](analysis/notes/2026-11-04-full-array-validation.md)
and [Unstructured boundary check](analysis/notes/2026-11-01-unstructured-boundary-validation.md).
Original validation and measurement records remain retained; linked campaign summaries
describe their archived observations, while the table gives current eligibility.

All campaigns use the same reviewed benchmark sizes, iterations, timeouts and
resource profiles, with one warm-up and five measurements. Campaign records and
the [shared timing-correction evidence](corrections/20261001-gpt6-qt/README.md)
retain validation decisions, timing audits, scoped reruns and source revisions.

## Verify

Only Ruby's standard library is required:

```bash
ruby tools/verify_release.rb
```

This checks the release checksum manifest, source/configuration/amendment chains,
record schemas and counts, score distribution, evidence scope, forbidden artifact
patterns, repository size budgets, and a deterministic reconstruction of the combined
release. To rebuild the combined view after an intentional input update, use
`ruby tools/current_release.rb --require-reviews`, then regenerate analysis outputs
and checksums as described in [`analysis/README.md`](analysis/README.md).

## Provenance of the curated dataset

The dataset was exported using the following command:

```bash
ruby tools/export_run.rb \
  --run-dir=/home/petert/llm_para_local_evaluation/20260819-003427 \
  --replacement-run-dir=/home/petert/llm_para_local_evaluation/20260822-145159 \
  --pipeline-root=/home/petert/llm_eval/experiment \
  --baseline-root=/path/to/local-eval-2026-08-22-checkout \
  --timing-audit-root=/home/petert/llm_timing_audit/20260824-rubric2 \
  --timing-proposals-root=/home/petert/llm_timing_fixes/20260824-proposals1 \
  --timing-review-root=/home/petert/llm_timing_fixes/20260824-postfix-review1 \
  --timing-adjudication-root=/home/petert/llm_timing_fixes/20260824-postfix-adjudication1 \
  --timing-final-root=/home/petert/llm_timing_fixes/20260824-final1 \
  --replace

ruby analysis/src/timing_correction_analysis.rb
ruby tools/update_checksums.rb
ruby tools/verify_release.rb
```

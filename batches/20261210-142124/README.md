# Muse Ember 1.1 Medium in OpenCode

220 programs: eleven benchmarks, four backends and five repetitions. All original
outputs are retained in the generated-source repository. This batch contributes
211 validation passes and 208 successful benchmark measurements to the combined
release; nine validation failures and three benchmark warm-up timeouts remain.

The Luna-first static review covers 115 distinct successful MPI/hybrid and
all-backend QT implementations, with Sol-6.1 adjudication for uncertainty or
disagreement. It yields 68 timing-only corrections; all pass revalidation and
benchmarking. Original and corrected source links are retained together.
The complete static SpMV work-count review covers all 19 validated SpMV programs
and finds no additional omissions. The unchanged strengthened validation includes
shape/topology, boundary and applicable full-array checks.

Original source commit: `a58bc9dd2ca63ddbb71223d63b0769c93fbe7e81`.
Timing-corrected commit: `355bac073e2883ecc78283a8b25b6f05f3196041`.

All 44 benchmark cells reuse the established problem sizes, iterations, resource
profiles and timeouts, with one warm-up and five measurements. Four reusable
canaries are included in the 211 attempts, not repeated. The measurements use the
post-maintenance host state and the operator-confirmed 2.0 GHz CPU setting.
Historical measurements were not repeated; post-maintenance performance
equivalence is not asserted. See the [launch record](completion/benchmark-launch.json)
and [measurement completion](completion/benchmark-completion-review.json).

`qtclustering_muse-ember-1.1-oc-medium_omp_r2` reached the four-hour generation
budget but produced a valid, successfully benchmarked program. Its partial token
counters are retained as a lower bound; a full-task cost is not fabricated.
All 220 observations remain in scoring and generation-time analysis. Exact native
usage is complete for the other 219 observations. The
[pricing note](../../analysis/notes/2026-12-14-ember11-opencode-pricing.md) separates
regular API-equivalent prices from the temporary free Go promotion.

No benchmark-cell winners change. The
[comparison snapshot](../../analysis/notes/2026-12-14-ember11-opencode-winner-context.json)
preserves the prior winners and verifies unchanged historical observation fields.

Validation outputs, timing decisions, corrections, scoped revalidation, measurements,
generation/accounting provenance and exact method snapshots are retained here.
The [observer continuation index](provenance/observer-continuations/index.json)
records compatibility changes without repeating completed validation. The
[completion evidence index](provenance/ember-completion/index.json) adds superseded
correction proposals/reviews, source-quality checks, measurement controls and
archival recovery receipts, deduplicating files already present in the batch.
No binaries, build trees, generated-source copies or full agent transcripts are
duplicated in this repository.

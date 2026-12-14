# Timing-only corrections: 20261210-142124

68 accepted corrections; all 68 corrected programs passed
the unchanged five-stage validation and completed performance benchmarking.
The original validation, audit findings and historical scored release remain intact.
See [the correction report](final/report.md) and [registry](final/corrections.jsonl).

Original source commit: `a58bc9dd2ca63ddbb71223d63b0769c93fbe7e81`.
Corrected source commit: `355bac073e2883ecc78283a8b25b6f05f3196041`.
Every registry entry uses the established `timing_fixed`, `original_source_url`,
`corrected_source_url`, original/corrected commit/digest and issue-category fields.
These join by `program_id` to the [benchmark records](../benchmark/records/).
The website displays both commit-pinned source links for timing-corrected runs.
All 68 measurements are included in the combined release.

Exact proposals, independent decisions, compile outcomes, validation outputs,
method snapshots and compact attempt metadata are retained. Raw agent streams,
binaries, build trees, full generated sources and reproducible aggregate patches
are omitted. `proposal-snapshot-reconstruction.json` describes reconstruction
of omitted duplicate proposal snapshots; original manifests retain their hashes.
`method/layout.json` maps stored snapshots to their experiment-repository paths.
`validation-comparison.jsonl` additionally compares the exact numerical result
blocks with the original validation, excluding timing and performance output.
Byte identity is supplementary evidence, not a replacement for the unchanged
numerical validation criteria.

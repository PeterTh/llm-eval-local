# Revalidation of timing-only corrections: 20261216-135024

These records cover just the corrected implementations in the [full batch](../../README.md).
The [timing audit](../../timing-audit/resolved-selection.json) selected them for correction.
The [validation comparison](../validation-comparison.jsonl) preserves the numerical checks
against the original outputs.

Corrected-source commit: `fe5713ca398f46eec59e6b4b53204f1496ecad40`.
Validation: 74 records, 74 passing all five stages.
See [the summary](summary.json) for backend counts.

`validation/records.jsonl` retains each result's metadata, staging provenance,
exact execution output, commands, exit statuses, wall times, and source-log
hashes. Successful compiler output is omitted; failure diagnostics remain.
Original generated code, transcripts, binaries, and build trees are not copied.

Every artifact is covered by `checksums.sha256`. Exact method files are under
`method/`; `method/layout.json` maps their stored paths to the experiment-repo
paths needed to reconstruct a runnable checkout. This avoids modifying frozen
code merely to accommodate the artifact repository's flat snapshot layout.

# Muse Ember 1.1 Medium pricing

The API-equivalent comparison uses Meta's regular prices per million tokens:
$0.07 uncached input, $0.002 cached input, and $0.35 output. There is no
long-context surcharge. These rates were checked on 2026-12-13 UTC against
the [model page](https://dev.meta.ai/models/muse-ember) and
[release announcement](https://dev.meta.ai/resources/blog/build-with-muse-ember-1-1).
The OpenRouter endpoint listing was empty at retrieval.

The evaluated `opencode-go/muse-ember-1.1-free` route had a temporary zero-price
promotion. As with the preceding free Go campaign, that offer is retained as
access context rather than used as the model's API-equivalent comparison price.
No paid fallback or additional inference was used for this accounting.

Native request counters include compaction. Input includes cached tokens; output
includes reasoning, so neither is charged twice. All 8,158 recorded requests are
bound to the retained native sessions. The largest request input is 130,992 tokens,
and cache-write counters are zero. The 219 complete observations total
$3.664992842, or $0.016735127 per task. The genuine timeout
`qtclustering_muse-ember-1.1-oc-medium_omp_r2` retains partial usage and a recorded
cost lower bound of $0.010610712, not a complete-task cost estimate. It is not
excluded from validation or scoring by this accounting distinction.

`pricing-reference.json` records sources, retrieval hashes, rates and the Go
alias. `request-context-summary.json` retains per-program native-session bindings,
request counts, context maxima and exact token totals. The accounting helper and
focused tests reproduce the arithmetic without any model or generated-program run.

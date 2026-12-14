# Muse Ember 1.1 Medium: native accounting and API-equivalent cost

The comparison uses Meta's regular prices per million tokens: $0.07 uncached
input, $0.002 cached input and $0.35 output, with no long-context surcharge.
These rates were checked on 2026-12-13 against the
[model page](https://dev.meta.ai/models/muse-ember) and
[release announcement](https://dev.meta.ai/resources/blog/build-with-muse-ember-1-1).
OpenRouter listed no endpoints at retrieval.

The evaluated `opencode-go/muse-ember-1.1-free` route offered temporary free access.
As with Beam, promotional access is not used as the regular API-equivalent price.
This comparison is not subscription billing, and identical direct-API/Go serving
configurations are not established. No paid fallback was used.

Native counters include compaction. Input includes cached tokens; output includes
reasoning, so neither is counted twice. All 8,158 recorded requests are bound to
the retained sessions; maximum request input is 130,992 tokens and cache writes
are zero. The 219 complete observations cost $3.664992842 in total at these rates,
or $0.016735127 per task.

The genuine four-hour timeout `qtclustering_muse-ember-1.1-oc-medium_omp_r2`
retains 479,884 recorded tokens and a $0.010610712 recorded-cost lower bound,
not a full-task estimate. It passed validation and benchmarking and remains in
scores and generation-time statistics. Cost statistics use 219 complete tasks;
scores use all 220.

The [price reference](../../batches/20261210-142124/generation/pricing/pricing-reference.json)
and [request-context summary](../../batches/20261210-142124/generation/pricing/request-context-summary.json)
bind rates, sources, exact counters and sessions. The
[completion index](../../batches/20261210-142124/provenance/ember-completion/index.json)
locates the independent accounting helper, its tests and compact provider metadata.
`python analysis/src/all_models_score_vs_cost.py` regenerates the comparison using
these frozen rates; all earlier model prices remain unchanged.

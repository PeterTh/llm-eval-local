# `unstructured_gpt-6.3-astra-medium_omp_r2`

Date: 2026-12-20

## Scope

OpenMP Unstructured, 5,000 × 5,000 cells and 134 iterations. Median: 222.608 ms, versus 821 ms for the previous winner.

## Finding

The program stores **15,000 connectivity records instead of 25 million**. The square generator makes most cells in a row identical up to translation. Each row becomes a left endpoint, one long interior run and a right endpoint. A worker loads four relative neighbor offsets and a flow value per run, then processes the contiguous cells with an OpenMP SIMD loop.

A [paired diagnostic](../2026-12-20-astra63-medium-outlier-probes.json) expanded those runs to single-cell records, preserving their order, offsets, flow values and update code. The median rose from 211.638 to 1,185.331 ms. This measures the combined effect of more metadata and losing long vectorizable loops, not memory traffic alone.

## Close-group comparison

Astra r3 (241.345 ms) and r4 (259.287 ms) also compress consecutive cells into runs, with explicit counts of valid neighbors. The [previous Astra 6.2 winner](unstructured_gpt-6.2-astra-medium_omp_r4.md) already parallelized the updates and swapped buffers, but retained an index list for every cell. The strongest distinction is between representations, not between the two fastest Astra runs: r2's five times span 215.869–243.993 ms.

## Correctness and timing

A missing neighbor points back to the cell, contributing zero. Each step computes the new energy and accumulates absolute flux for every cell; the worksharing barrier precedes the buffer swap. The timer includes all 134 updates. The paired small outputs matched, as did full-size result hashes across both sets of diagnostic samples.

## Interpretation

The mesh is unstructured in its interface but regular in this input. Singleton records can represent irregular regions; the speed advantage relies on finding long runs. It should not be extrapolated to arbitrary connectivity.

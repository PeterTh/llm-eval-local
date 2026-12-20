# `roomsim_gpt-6.3-astra-medium_omp_r5`

Date: 2026-12-20

## Scope

OpenMP Roomsim, 5,120 triangles and 500 time steps. All five totals lie between 1,083 and 1,093 ms.

## Finding

The largest saving comes from deciding when **not** to traverse the octree. During precomputation, r5 uses the planes of the other triangles to set a conservative barycentric margin for each face. When both sampled endpoints clear their margins, their connecting segment stays inside those half-spaces. For a point near an edge, or when the bound is inconclusive, r5 still performs the ray test.

A [paired diagnostic](../2026-12-20-astra63-medium-outlier-probes.json) forced every ray through that test without removing the margin calculation. Median precomputation rose from 738 to 3,904 ms and the total from 1,097 to 4,264 ms. The change in precomputation alone accounts for almost the entire difference.

## Close-group comparison

Astra r1 (1,722 ms) and r3 (1,737 ms) speed up the traversal itself by testing packets of rays. The [former Sol 5.6 winner](roomsim_gpt-5.6-sol-low_omp_r1.md) exploits reciprocity, sampling a pair once and mirroring the result. Astra r5 instead samples the directed pairs separately. Its advantage is large even against the packet implementations.

## Correctness and timing

The program counts active pairs by row and advances a single seeded generator to give each task the right starting state. The geometry test does not skip random draws. The timer includes construction of the margins, propagation and distance computation. Both diagnostic variants produced identical check output on 320 triangles and the same full-size result hash in every sample.

## Interpretation

The useful property is the geometry of this room. On a mesh where many face pairs cannot be cleared by the plane test, paying for the margins as well as most of the traversals could be a poor trade.

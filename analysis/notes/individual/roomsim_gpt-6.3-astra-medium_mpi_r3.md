# `roomsim_gpt-6.3-astra-medium_mpi_r3`

Date: 2026-12-20

## Scope

MPI Roomsim, 5,120 triangles and 500 time steps. The new median is 3,303 ms, down from 4,326 ms.

## Finding

**The difference shows up before wave propagation.** The new octree groups eight siblings in parallel coordinate arrays. A ray is tested against all eight child boxes and traversal follows a bit mask of hits. The leaves also group triangle tests in packets. This replaces much of the per-candidate branching in the earlier traversal.

The [rank-zero phase reports](../2026-12-20-astra63-roomsim-phases.json) narrow down where to look. Median precomputation falls from 3,937 to 2,800 ms against the previous winner. Simulation actually rises from 375 to 495 ms and distance calculation remains at 7 ms. The packed traversal is a plausible contributor, not a separately measured kernel speedup.

## Close-group comparison

The [previous Astra 6.2 r3](roomsim_gpt-6.2-astra-medium_mpi_r3.md) and its r4 neighbor (4,329 ms) both use conventional recursive ray queries. Astra 6.3 r3 also precomputes the capped area-weight products and can exchange several time slices together when delays permit. Those changes do not explain the lead as well as the precomputation figures do.

## Correctness and timing

Each rank owns contiguous receiver rows. A prefix sum of active pairs positions the seeded generator at the correct point in the serial sample stream. The corrected timer starts after a barrier, covers precomputation, propagation, correlation and the final distance gather, then takes the maximum whole-interval time across ranks.

## Interpretation

The phase lines are local measurements, not maxima or additive parts of the scored median. Even so, the ranges for rank-zero precomputation are well separated: 2,785–2,807 ms here versus 3,913–3,942 ms for the previous winner.

# `cahn-hilliard_gpt-6.3-astra-medium_mpi_r1`

Date: 2026-12-20

## Scope

MPI Cahn–Hilliard, 256³ cells, 2,000 steps, 128 ranks. Median: 999 ms. The slowest of the five runs (1,025 ms) still beats the fastest r2 run (1,107 ms).

## Finding

Astra r1 never splits the contiguous X direction. It chooses an 8 × 16 partition in Y and Z, giving each rank 256 × 32 × 16 cells. The two ends of each X row are handled separately, leaving a long, uniform interior loop. A rank has at most four neighbors. Z faces are contiguous; Y faces use a vector datatype on send and a contiguous receive buffer.

Each stencil stage posts the face transfers and processes complete rows that do not need remote values. After the wait it finishes the deferred rows. It needs no X halo, padded X stride or separate loop over an X boundary box.

## Close-group comparison

Astra r2 (1,123 ms) penalizes X cuts but still chooses 2 × 8 × 8. The [previous Sol 6.2 winner](cahn-hilliard_gpt-6.2-sol-medium_mpi_r5.md) minimizes surface area for these equal-volume blocks and chooses 4 × 4 × 8 (1,292 ms). Both reuse persistent MPI requests and overlap interior work with communication. Their contiguous row lengths are 128 and 64 cells, respectively.

## Correctness and timing

Both stencil stages and their exchanges are inside the timer for every step. Concentration is updated in place only after the chemical potential has been computed: the second stencil reads neighboring potentials, not neighboring concentrations. A barrier precedes timing and the maximum elapsed rank time is reported.

## Interpretation

The winner actually cuts more total face area: 22 full-plane equivalents per exchange versus 15 and 13. The result favors keeping long contiguous rows and avoiding strided X faces on this host. It does not show that two-dimensional partitioning generally minimizes MPI cost.

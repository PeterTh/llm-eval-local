# `floydwarshall_gpt-6.3-astra-medium_mpi_r3`

Date: 2026-12-20

## Scope

MPI Floyd–Warshall, 8,192 vertices and 128 ranks. Median: 461 ms, versus 490 ms for Astra r4 and 543 ms for the previous winner.

## Finding

Each rank holds 64 complete rows of byte distances. A pivot owner snapshots 16 successive rows in dependency order and broadcasts the panel. Recipients then apply the 16 pivots to one local row before moving to the next, reusing that row while it is hot.

The AVX2 loop compares 32 candidate distances at once with a saturated byte add and unsigned minimum. A changed-lane mask avoids rewriting unchanged vectors and identifies exactly which 32-bit path entries need an update.

## Close-group comparison

Astra r4 uses almost the same vector update and path mask but chooses a width of nine here. Its panels stop at rank boundaries, so it makes eight broadcasts per owner instead of four: 1,024 rather than 512. Its five measurements span 473–610 ms, overlapping r3 at the low end. The [previous Sol 6.2 winner](floydwarshall_gpt-6.2-sol-medium_mpi_r4.md) distributes tiles in two dimensions, keeping unsigned distances and packing candidate distances and pivot order into 16-bit lanes.

## Correctness and timing

Initial distances cannot exceed 201 on this complete graph. Saturating a sum at 255 cannot turn it into an improvement. The owner applies earlier pivots before snapshotting each row, and panel rows skip only the prefix already applied and their own zero-diagonal pivot. The timer includes broadcasts and path updates and reports the maximum rank time.

## Interpretation

The compact rows and sparse path writes distinguish the leading pair. Larger panels reduce collective calls but increase serial work at the owner; the observed 29 ms gap does not establish a universally best panel width.

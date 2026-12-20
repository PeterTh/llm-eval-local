# `unstructured_gpt-6.3-astra-medium_hybrid_r5`

Date: 2026-12-20

## Scope

Hybrid Unstructured, 7,000 × 7,000 cells and 4,000 steps. Astra r5 and r4 finish in 1,009.42 and 1,015.49 ms; the previous best was 1,846.73 ms.

## Finding

The broad speedup comes from tracking **diagonal wavefronts**, not simply narrowing the rectangular grid. At step k the winner only updates a cell if its row distance to the nearest edge plus its column distance to the nearest edge is less than k. Because the four source cells are at the corners, everything outside those four expanding diamonds is still zero.

Across the measured steps, that rule admits 42.53 billion owned cell updates. The [Astra 6.2 winner](unstructured_gpt-6.2-astra-medium_hybrid_r2.md) already skipped untouched middle strips, but its Cartesian product of active rows and columns covers 81.69 billion. These counts exclude redundant halo work. No permanent removal of central rows explains this case: twice the step count exceeds the grid width.

## Close-group comparison

Both r5 and r4 exchange up to 16 rows of energy at a time and shrink the extra calculation region after each local step. The previous winner used eight. R4 tests whole tiles against the wavefront, whereas r5 tests cells. Their measured ranges overlap, so the 0.6% median gap is weak evidence for choosing one of those tests. R2 uses a different strip mapping and up to 32 rows per exchange (1,384.11 ms).

## Correctness and timing

Only energy feeds the recurrence. Each rank accumulates flux for its own cells and uses neighboring rows to advance the redundant region. The timed interval includes the staged MPI exchanges and final device synchronization; the result uses the maximum rank time. Host copies for reporting follow the timer.

## Interpretation

The measured advantage is consistent with the reduction in active area and fewer exchange rounds together. Neither the work count nor this comparison isolates the cost of communication.

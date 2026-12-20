# `floydwarshall_gpt-6.3-astra-medium_hybrid_r2`

Date: 2026-12-20

## Scope

Hybrid Floyd–Warshall, 10,240 vertices on four GPUs. The five times range from 69.691 to 70.855 ms.

## Finding

Astra r2 distributes 64 × 64 tiles cyclically across a 2 × 2 rank grid. Each pivot step closes the diagonal, updates the two panels and applies them to the interior. Each CUDA thread keeps an 8 × 2 output block in registers. Distances occupy one byte in storage and in transit, but the additions use integers.

The important scheduling choice is to finish the **next pivot row and column first**. Two sets of buffers let the next panel broadcasts proceed while a GPU finishes the previous interior. Updating the cross first gives the new diagonal and both new panels the dependencies they need.

## Close-group comparison

Astra r5 (81.299 ms) also uses 64-wide blocking and byte distances. It distributes complete block rows and hands off a full pivot row through shared host buffers on a single node. The [previous Opus 5.5 winner](floydwarshall_claude-opus-5.5-cc-medium_hybrid_r3.md) already uses lookahead, but with 32-wide pivots, a row distribution and separate path state. The new result cannot be attributed to overlap alone.

## Correctness and timing

Every pair has a direct edge of at most 201 and relaxation only decreases distances, so 255 is safe padding. The timed loop includes inter-rank exchanges, waits for the GPU and reports the maximum rank time. Host reconstruction of the distance matrix is for output and validation. Unlike Opus, neither of the two fastest Astra programs maintains the unreported path matrix.

## Interpretation

The lead is for the required distance result. A workload that also reconstructs routes would need additional state and updates. The comparison with r5, which makes the same output choice, still leaves an 11.291 ms advantage for the two-dimensional implementation.

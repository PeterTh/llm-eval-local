# `unstructured_gpt-6.3-astra-medium_cuda_r5`

Date: 2026-12-20

## Scope

CUDA Unstructured, 2,500 × 2,500 cells, 3,400 steps. The winning median is 727.8524 ms.

## Finding

**The useful test is how close a whole tile is to a corner.** All cells start at zero and the four sources are at corners. At step k a cell whose nearest corner is at least k edges away must still be zero. Astra r5 maps 32 × 8 tiles to the outer strips and rejects a tile when even its closest cell is out of reach. In a retained tile it updates every in-bounds cell, including a few extra zeros.

Counting those cells across the launches gives 13.56 billion updates. A full grid sweep each step would give 21.25 billion; the exact reachable set contains 13.44 billion. The coarse test captures most of the available saving without a separate reachability branch per cell.

## Close-group comparison

Astra r1 (791.6279 ms) and r2 (796.0005 ms) start with four triangular regions but switch to the full grid after step 1,250, when the regions could overlap. They update about 14.74 billion cells. The [previous Terra winner](unstructured_gpt-5.6-terra-low_cuda_r3.md) already uses the square topology rather than loading explicit neighbor lists, but sweeps the full grid at every step.

## Correctness and timing

Both energy buffers and cumulative flux start at zero. The reachable set only grows, so a newly reached cell has the correct old value. The update follows the original neighbor order and the device synchronizes before the timer stops. The later hash covers energy and flux.

## Interpretation

The lead is consistent with doing fewer updates. The count describes this generator and corner forcing; it is not evidence that the kernel can sustain the nominal full-grid update rate on a mesh with distributed sources.

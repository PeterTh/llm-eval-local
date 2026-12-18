# `spmv_deepseek-v4.1-flash-1214-oc-high_hybrid_r4`

Date: 2026-12-18

## Scope

Hybrid SpMV: 18,000 rows, 8.1 million nonzeros, 50,000 products on four GPUs.
Flash 1214 r4 has a median of 1,567 ms, or 31.34 µs per product.

## Finding

Each MPI rank keeps 4,500 rows on one GPU. Four OpenMP workers submit kernels
to separate nonblocking CUDA streams, each covering 1,125 rows. A warp reduces
one row, with eight warps per block. The input vector never changes, so one
stream can start its next product without waiting for the others. No two streams
write the same output rows.

## Close-group comparison

Flash 1214 r2 uses the same four-way split and 256-thread blocks. Its median is
1,605.068 ms, 2.4% above r4. The sample ranges overlap (1,580.752–1,614.245 ms
versus 1,564–1,584 ms). Unlike r4, r2 includes the local result copy to the
host in its timer. That copy happens only once, not once per product.

Both beat the [previous Sol 6.1 XHigh winner](spmv_gpt-6.1-sol-xhigh_hybrid_r4.md)
in all five measurements. Sol also assigns a warp to each row, but balances
partitions by work and batches 64 launches per CUDA Graph. Its median of
1,666.999 ms is 100 ms above r4.

## Correctness and timing

Each stream launches 50,000 kernels over its own slice, giving 50,000 complete
products across the four ranks. Validation and the work-count check passed.
The original timer already enclosed device synchronization and the final rank
barrier. The correction reports the maximum rank duration instead of rank zero's
local duration. The result copy and gather follow the timed interval.

## Interpretation

Two independent Flash implementations put the multi-stream design ahead of the
graph-based group here. The 6.0% lead over Sol spans different measurement dates
and host maintenance. These samples do not isolate the effect of streaming or
establish a clear advantage of r4 over r2.

# `black-scholes_gpt-6.3-astra-medium_cuda_r1`

Date: 2026-12-20

## Scope

CUDA Black–Scholes, 25 million prices. The five measurements span 0.401–0.402 ms, down from a median of 1.227 ms.

## Finding

**One division per price accounts for most of the gap.** Spot and strike scale together in this generator. Their ratio stays fixed, so the two terms in the price scale by the same factor. A first kernel prices the seven base contracts. A second writes every output as a base price times `1 + (0.1 / 7) * i`.

The order of operations matters on this GPU. Two [controlled comparisons](../2026-12-20-astra63-medium-outlier-probes.json) changed one expression at a time, keeping both kernels and their timing boundary:

| Expansion in Astra r1 | Diagnostic median |
| --- | ---: |
| Original | 0.402 ms |
| Global instead of block-local index for the lookup | 0.403 ms |
| Earlier scale expression, `1 + 0.1 * (i / 7.0)` | 1.206 ms |

The last expression divides a varying double by seven. The original divides two constants once and leaves a multiply-add in the expansion.

## Close-group comparison

The [previous Sol 6 winner](black-scholes_gpt-6-sol-medium_cuda_r3.md) already uses homogeneity and leaves the output on the GPU. It computes the seven prices per block and uses the division form in a grid-stride loop. Astra uses one table for the grid and 224-thread blocks, so every block begins at the same position in the seven-option cycle. The diagnostic nearly reproduces Sol's median without changing either of those design choices. Astra 6.2 r4 (2.819 ms) instead recovers probabilities from a table indexed by the rounded spot/strike ratio.

## Correctness and timing

The timer starts before either kernel and ends after device synchronization. All 25 million doubles are written; output mode copies them afterwards. The index substitution gave identical check results. Reordering the scale calculation changed the 1,031 paired check prices by at most 3.52 × 10⁻¹⁶ in relative terms.

## Interpretation

At 0.402 ms the 200 MB output alone represents about 498 GB/s of writes. This is a result for expanding a highly structured portfolio on the device, not for valuing 25 million unrelated contracts or returning them to the host.

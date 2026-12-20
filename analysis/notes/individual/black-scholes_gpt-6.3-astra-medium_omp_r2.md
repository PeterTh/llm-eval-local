# `black-scholes_gpt-6.3-astra-medium_omp_r2`

Date: 2026-12-20

## Scope

OpenMP Black–Scholes, 25 million options. The median fell from 18.623 to 15.422 ms.

## Finding

Astra splits the input by what varies. Each option stores just two doubles, spot and strike. Seven small records hold the volatility–time term and the two discount factors. Workers initialize contiguous slices of the price pairs under the same static schedule used for pricing.

That cuts both the input stream and the expensive math inside the loop. It does **not** collapse the calculation to seven prices: each iteration still takes a logarithm and evaluates both normal CDFs.

## Close-group comparison

Astra r3 (15.750 ms) and r1 (15.927 ms) use the same split. The [previous Opus 5.5 winner](black-scholes_claude-opus-5.5-cc-medium_omp_r3.md) already spread work across cores and first-touched its arrays in parallel, but read full option records and evaluated the discounts inside the pricing routine. Even the slowest r2 measurement (17.539 ms) was below the fastest Opus one (18.301 ms).

## Correctness and timing

The timer brackets the parallel pricing loop, including its closing barrier. The seven sets of constants are prepared before timing in r2. In r3 that preparation is timed, yet the medians are only 0.328 ms apart. Both paths price the complete array and passed external validation.

## Interpretation

The three nearby results support the value of the compact representation and shared terms together. The small gap within that group does not isolate a particular scheduling choice.

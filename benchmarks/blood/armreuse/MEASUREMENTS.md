# Paired release results on Apple M3 Max

[Performance report](README.md) · [Linked instructions](ASSEMBLY.md)

Every timing is a median. Each percentage is the median of the paired
changes within the same round. Negative means faster. The gap compares
Cinder to Clang, using Clang as the denominator. Each backend runs the
same Tungsten source. The two receiver tests have no Blood analog.
Append timings are per literal, including both writes in a pair as
separate appends. The suffix gives the literal width in bytes.
The main count excludes all repeat runs. Ties count as ties, even for
tests where an optimizer removes a loop. Zero-time denominators are
omitted from percentages, and raw measurements stay in the CSVs.

[Hashes](binaries.csv) identify the previous and current executables.
Controls use the prior release. The receiver tests and increment batches have no matching Blood run.

| Comparison | Faster | Tied | Slower |
|---|---:|---:|---:|
| Cinder vs Clang | 34 | 1 | 111 |
| Cinder vs Blood | 144 | 0 | 0 |
| Clang vs Blood | 144 | 0 | 0 |
| Cinder vs previous Cinder | 72 | 0 | 74 |
| Clang vs previous Clang | 55 | 2 | 89 |

## [results](results.csv) · 10 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| add-1024-1024 | ns | 8.2947 | -0.13% | 7.8258 | +0.70% | 20.226 | +8.19% | +6.93% |
| add-16384-16384 | ns | 46.917 | +0.15% | 46.735 | +0.08% | 174.65 | +1.72% | +1.85% |
| add-256-256 | ns | 7.5609 | +0.05% | 6.7729 | -0.31% | 13.147 | +12.55% | +11.60% |
| add-4096-4096 | ns | 16.894 | -0.56% | 17.067 | +1.50% | 42.745 | +3.54% | +1.23% |
| add-65536-65536 | ns | 172.95 | +0.16% | 176.51 | +1.20% | 736.03 | -0.75% | -3.07% |
| append | ms total | 1.339 | +8.26% | 1.1926 | -8.04% | 4.5226 | -1.13% | +7.97% |
| bits | ms total | 28.085 | +0.06% | 27.902 | -0.40% | 34.965 | -0.03% | +0.59% |
| buffer | ns total | 166 | +12.65% | 166 | 0.00% | 2.1165e+06 | 0.00% | 0.00% |
| bytes | ns total | 375 | -18.12% | 645.5 | 0.00% | 2.1594e+06 | -35.31% | -41.85% |
| collatz | ms total | 11.636 | -0.07% | 14.046 | +1.28% | 14.52 | -15.75% | -16.35% |
| div-1024-512 | ns | 79.197 | +0.49% | 80.574 | +0.58% | 153.44 | -2.78% | -1.50% |
| div-1024-63 | ns | 42.297 | +1.15% | 38.707 | +0.10% | 62.947 | +7.72% | +9.28% |
| div-1024-992 | ns | 4.2406 | -0.40% | 3.7762 | -0.07% | 30.954 | +14.51% | +12.89% |
| div-16384-16352 | ns | 4.5295 | +6.59% | 3.4898 | +0.02% | 303.28 | +20.03% | +25.13% |
| div-16384-63 | ns | 621.7 | -0.70% | 603.53 | -1.49% | 1160.8 | +1.32% | +1.59% |
| div-16384-8192 | ns | 2506.3 | +0.78% | 2373.3 | -0.12% | 19609 | +4.52% | +3.15% |
| div-256-128 | ns | 15.293 | -1.08% | 14.367 | +0.48% | 41.495 | +8.35% | +6.35% |
| div-4096-2048 | ns | 251.84 | -0.36% | 241.17 | -0.06% | 1518.1 | +4.21% | +3.88% |
| div-4096-4064 | ns | 3.851 | -1.14% | 3.1868 | -1.33% | 82.893 | +18.33% | +18.83% |
| div-4096-63 | ns | 163.2 | -0.01% | 155.24 | -0.13% | 286.98 | +4.81% | +4.82% |
| div-65536-32768 | ns | 26609 | -1.95% | 26456 | +0.63% | 3.0147e+05 | +7.22% | +1.54% |
| dot | ms total | 5.1074 | -1.36% | 5.1114 | +0.02% | 15.707 | +0.96% | -0.22% |
| factorial | ms total | 2.1819 | +0.95% | 2.1586 | +0.47% | 4.7215 | +1.75% | +1.08% |
| fib | ms total | 9.451 | +0.20% | 9.2554 | -0.63% | 36.859 | +0.34% | +2.13% |
| float | ms total | 0.15896 | -2.63% | 0.1639 | -0.65% | 28.959 | +0.14% | +0.19% |
| float_fma | ms total | 0.16233 | +0.09% | 0.1661 | +0.05% | 16.355 | +0.12% | -0.83% |
| float_method | ms total | 0.28131 | -0.02% | 0.27785 | -0.91% | 29.336 | -0.75% | +0.07% |
| format-1024-1024 | ns | 332.03 | +0.89% | 282.36 | +1.45% | 560.01 | +17.97% | +15.88% |
| format-16384-16384 | ns | 19896 | +2.28% | 19222 | +0.32% | 1.4527e+05 | +2.08% | +2.50% |
| format-256-256 | ns | 81.475 | +1.82% | 75.91 | +0.35% | 83.886 | +7.48% | +8.32% |
| format-4096-4096 | ns | 2121.9 | +2.75% | 1986.5 | -0.44% | 8726.3 | +4.10% | +7.97% |
| format-65536-65536 | ns | 1.4541e+05 | -0.85% | 1.4312e+05 | -0.32% | 2.3544e+06 | +2.58% | +1.77% |
| gather | ms total | 12.628 | +3.17% | 13.718 | -0.59% | 16.854 | -10.48% | -7.94% |
| idiv | ns total | 333 | +29.33% | 291 | +20.85% | 2.1795e+07 | +20.85% | +14.43% |
| increment | µs total | 1.062 | -36.99% | 1.6455 | -5.98% | 11050 | -2.46% | -35.62% |
| lcg | ns total | 250 | +100.00% | 166 | +304.88% | 3.329e+07 | +202.44% | +50.60% |
| map | ms total | 2.4387 | -0.23% | 2.6586 | -1.07% | 3.469 | -9.81% | -10.81% |
| mul-1024-1024 | ns | 84.07 | -0.64% | 82.061 | +0.34% | 179.54 | +6.26% | +4.00% |
| mul-1024-256 | ns | 30.305 | -0.53% | 27.103 | -0.06% | 61.487 | +14.70% | +12.55% |
| mul-1024-63 | ns | 11.176 | +0.04% | 10.93 | -1.09% | 19.221 | +0.89% | +2.00% |
| mul-1216-1216 | ns | 135.56 | -0.11% | 130.88 | +0.31% | 239.59 | +4.37% | +3.58% |
| mul-128-128 | ns | 7.0004 | +2.62% | 7.0067 | +0.40% | 16.235 | -1.33% | -0.25% |
| mul-1280-1280 | ns | 138.28 | -0.59% | 136.35 | -0.31% | 285.97 | +2.89% | +1.75% |
| mul-1344-1344 | ns | 155.39 | -0.66% | 153.65 | +0.98% | 311 | +5.00% | +2.36% |
| mul-1408-1408 | ns | 172.43 | -1.20% | 165.29 | +0.62% | 348.44 | +7.37% | +3.71% |
| mul-1472-1472 | ns | 180.56 | +0.97% | 173.19 | +0.11% | 378.34 | +3.43% | +3.28% |
| mul-1536-1536 | ns | 182.16 | +0.03% | 181.69 | 0.00% | 402.87 | +2.83% | +0.56% |
| mul-1600-1600 | ns | 214.32 | +0.21% | 201.81 | +0.38% | 427.98 | +5.52% | +6.58% |
| mul-16384-16384 | ns | 8117.2 | +0.92% | 7912.3 | +0.13% | 21171 | +2.62% | +2.18% |
| mul-16384-4096 | ns | 3491.8 | +0.19% | 3394.1 | +0.23% | 8676.8 | +4.09% | +2.70% |
| mul-16384-63 | ns | 77.106 | +0.73% | 76.501 | -0.06% | 166.62 | -0.95% | +0.44% |
| mul-1664-1664 | ns | 232.94 | +0.13% | 217.49 | +0.18% | 465.18 | +7.17% | +6.99% |
| mul-1728-1728 | ns | 235.86 | -0.94% | 227.41 | +0.38% | 484.6 | +5.40% | +4.86% |
| mul-1792-1792 | ns | 244.77 | -0.18% | 234.56 | -0.19% | 515.08 | +3.60% | +3.98% |
| mul-1856-1856 | ns | 270.11 | +0.52% | 259.39 | +0.83% | 549.51 | +4.58% | +4.84% |
| mul-1920-1920 | ns | 286.02 | -0.86% | 274.2 | +1.09% | 542.21 | +6.76% | +4.50% |
| mul-1984-1984 | ns | 281.11 | 0.00% | 268.65 | +0.20% | 612.04 | +5.01% | +4.98% |
| mul-2048-2048 | ns | 268.17 | -0.50% | 266.48 | +1.00% | 610.02 | +3.21% | +1.24% |
| mul-256-256 | ns | 9.2305 | +0.79% | 9.0354 | -0.07% | 26.848 | -2.40% | +0.63% |
| mul-32768-32768 | ns | 23929 | -2.84% | 22010 | -0.22% | 65153 | +7.30% | +8.03% |
| mul-4096-1024 | ns | 355.77 | +2.03% | 348.71 | +0.12% | 638.24 | +0.95% | +1.26% |
| mul-4096-4096 | ns | 858.56 | +0.40% | 832.24 | +0.08% | 2096.8 | +2.96% | +3.31% |
| mul-4096-63 | ns | 24.31 | -0.16% | 24.374 | +0.20% | 38.779 | +1.25% | +1.21% |
| mul-65536-65536 | ns | 44015 | -1.29% | 43601 | +0.68% | 1.9969e+05 | +2.46% | +0.02% |
| mul-8192-8192 | ns | 2661.5 | -0.20% | 2553.7 | +0.14% | 6705.2 | +4.20% | +2.86% |
| parse-1024-1024 | ns | 97.367 | +0.60% | 93.577 | +0.26% | 154.59 | +2.37% | +3.85% |
| parse-16384-16384 | ns | 7714.1 | -0.02% | 7416.4 | +0.44% | 24287 | +3.57% | +3.12% |
| parse-256-256 | ns | 25.873 | -0.72% | 22.991 | +1.10% | 27.274 | +16.35% | +14.51% |
| parse-4096-4096 | ns | 783.78 | -0.05% | 736.58 | -0.08% | 2306.3 | +5.43% | +4.71% |
| parse-65536-65536 | ns | 75964 | -0.17% | 74424 | -0.94% | 3.5992e+05 | +2.27% | +2.30% |
| pow5-1024-1024 | ns | 663 | -0.55% | 656.04 | +0.11% | 1216.5 | +2.26% | +0.04% |
| pow5-16384-16384 | ns | 58489 | +1.02% | 57001 | +0.02% | 1.5107e+05 | +2.49% | +2.76% |
| pow5-256-256 | ns | 87.921 | -0.39% | 77.016 | +0.40% | 164.27 | +13.77% | +14.29% |
| pow5-4096-4096 | ns | 6517.1 | +1.27% | 6084.3 | -0.35% | 15408 | +3.56% | +4.91% |
| read-1024-1024 | ns | 0.33072 | +0.04% | 0.34313 | +0.70% | 0.63488 | -2.93% | -2.09% |
| read-16384-16384 | ns | 0.33815 | +0.20% | 0.34065 | +1.44% | 0.66173 | -1.88% | -1.80% |
| read-4096-4096 | ns | 0.33024 | +0.04% | 0.34077 | +0.64% | 0.65155 | -2.01% | -2.40% |
| recursion | ms total | 13.907 | -0.71% | 14.56 | +1.09% | 15.69 | -4.76% | -5.17% |
| rem-1024-512 | ns | 81.614 | +2.29% | 71.877 | +0.20% | 149.97 | +10.54% | +14.07% |
| rem-1024-63 | ns | 17.5 | -0.85% | 15.44 | +0.12% | 53.126 | +13.13% | +13.33% |
| rem-1024-992 | ns | 15.207 | +0.12% | 14.562 | -0.12% | 29.91 | +5.83% | +5.77% |
| rem-16384-16352 | ns | 96.311 | -1.01% | 95.412 | +0.44% | 318.61 | +4.00% | +1.86% |
| rem-16384-63 | ns | 199.58 | +0.46% | 195.69 | +0.75% | 1125.5 | +1.33% | +1.82% |
| rem-16384-8192 | ns | 5126.1 | -0.09% | 5033.8 | +0.75% | 19518 | +3.22% | +3.07% |
| rem-256-128 | ns | 15.588 | +2.51% | 14.273 | -0.35% | 38.699 | +5.97% | +6.61% |
| rem-4096-2048 | ns | 468.44 | -0.43% | 454.63 | -0.43% | 1486 | +3.17% | +2.51% |
| rem-4096-4064 | ns | 30.791 | +2.31% | 29.502 | +1.66% | 82.396 | +5.21% | +5.30% |
| rem-4096-63 | ns | 50.166 | -0.30% | 50.199 | +0.48% | 266.59 | +1.60% | +0.58% |
| rem-65536-32768 | ns | 50956 | +1.25% | 44564 | -2.67% | 3.0218e+05 | +7.56% | +10.26% |
| render | ms total | 2.447 | +1.96% | 2.4624 | -0.21% | 3.0656 | -4.84% | -4.24% |
| scan | ms total | 0.051020 | +3.62% | 0.048082 | +2.18% | 7.42 | +2.10% | +2.19% |
| shl-1024-1024 | ns | 8.5378 | -0.02% | 7.6037 | -3.52% | 19.319 | +7.57% | +11.92% |
| shl-16384-16384 | ns | 32.956 | +0.08% | 31.47 | -0.19% | 125.6 | +4.15% | +4.93% |
| shl-256-256 | ns | 6.9965 | +0.04% | 5.897 | +0.33% | 13.799 | +19.03% | +18.58% |
| shl-4096-4096 | ns | 13.989 | 0.00% | 12.538 | +2.11% | 37.932 | +11.64% | +10.99% |
| shl-65536-65536 | ns | 121.88 | -1.71% | 117.69 | -0.53% | 513.63 | +2.30% | +1.96% |
| sieve | ms total | 6.1654 | +2.09% | 6.4511 | -6.28% | 7.0934 | -9.26% | -4.43% |
| square-1024-1024 | ns | 69.812 | -0.05% | 65.585 | -1.90% | 121.05 | +4.58% | +5.98% |
| square-1216-1216 | ns | 88.651 | +0.40% | 77.719 | +0.04% | 158.15 | +10.99% | +13.25% |
| square-128-128 | ns | 6.1025 | +1.22% | 6.4207 | +0.15% | 16.328 | -4.22% | -4.91% |
| square-1280-1280 | ns | 96.843 | +0.05% | 89.471 | -1.72% | 254.51 | +4.88% | +6.39% |
| square-1344-1344 | ns | 100.5 | +0.86% | 96.015 | +0.30% | 260.93 | +4.53% | +4.28% |
| square-16384-16384 | ns | 6059.8 | -0.11% | 5842.2 | -0.15% | 15705 | +2.30% | +2.10% |
| square-2048-2048 | ns | 205.26 | +3.09% | 193.27 | -1.91% | 439.58 | +3.12% | +5.50% |
| square-256-256 | ns | 7.806 | +0.21% | 7.2699 | -0.02% | 27.001 | +7.03% | +7.40% |
| square-32768-32768 | ns | 18279 | -0.25% | 18136 | -0.08% | 48509 | +1.74% | +1.61% |
| square-4096-4096 | ns | 635.61 | -0.46% | 630.21 | +1.00% | 1537.9 | +2.83% | +2.44% |
| square-65536-65536 | ns | 36523 | +0.50% | 37160 | +0.26% | 1.4797e+05 | -0.13% | -1.95% |
| square-8192-8192 | ns | 1980.9 | +0.26% | 1932.2 | +0.12% | 5015 | +1.77% | +2.17% |
| sub-1024-1024 | ns | 9.2701 | -0.16% | 8.4288 | +0.65% | 18.748 | +13.39% | +12.85% |
| sub-16384-16384 | ns | 47.544 | -0.94% | 47.07 | -0.16% | 237.93 | +2.92% | +2.00% |
| sub-256-256 | ns | 7.5358 | +0.08% | 6.9715 | +0.14% | 12.804 | +8.22% | +8.25% |
| sub-4096-4096 | ns | 18.697 | -0.15% | 17.927 | -0.54% | 60.017 | +4.40% | +4.20% |
| sub-65536-65536 | ns | 176.59 | +2.46% | 179.79 | +0.72% | 1063.1 | -2.35% | -1.99% |
| update | ms total | 8.9467 | -0.23% | 9.1736 | -3.50% | 11.458 | -4.83% | -3.99% |
| xor-1024-1024 | ns | 7.5581 | +0.15% | 7.568 | +0.30% | 14.758 | -0.10% | -0.23% |
| xor-16384-16384 | ns | 33.006 | -1.69% | 32.628 | +0.13% | 56.833 | +2.79% | +1.51% |
| xor-256-256 | ns | 6.9964 | +3.27% | 6.5812 | +0.27% | 11.75 | +4.16% | +6.39% |
| xor-4096-4096 | ns | 13.313 | -0.61% | 12.916 | +0.05% | 22.081 | +6.60% | +4.56% |
| xor-65536-65536 | ns | 113.93 | -0.03% | 116.91 | +2.37% | 276.48 | -0.42% | -2.19% |

## [flow](flow.csv) · 20 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| alternating | ns | 2.8492 | -0.33% | 2.515 | -0.01% | — | +16.73% | +16.45% |
| call | ns | 1.1187 | +0.13% | 1.1186 | -0.12% | 1.2584 | -0.01% | 0.00% |
| callback | ns total | 416 | -23.11% | 228.5 | +36.55% | 2.2373e+06 | +213.19% | +69.11% |
| capture | ns | 1.1202 | 0.00% | 1.1254 | +0.04% | 1.3982 | -0.67% | -0.59% |
| closed | ns | 1.3998 | -0.02% | 1.2585 | -0.12% | 1.6779 | +11.23% | +11.24% |
| dense | ns | 1.7023 | +2.29% | 2.5169 | +0.07% | 2.7964 | -30.44% | -32.00% |
| inline | ns total | 249 | -25.08% | 166 | +204.88% | 2.2372e+06 | +351.81% | +50.00% |
| mono | ns | 2.5178 | +0.08% | 2.3337 | +0.22% | — | +7.88% | +7.89% |
| select | ns | 1.3931 | -0.33% | 1.3991 | +0.10% | 1.6779 | +0.48% | +0.16% |
| sparse | ns | 0.8449 | +0.50% | 0.85061 | +0.13% | 1.4236 | -0.75% | -0.68% |
| table | ns | 2.1286 | -0.13% | 2.5168 | 0.00% | 2.7968 | -14.80% | -14.95% |

## [append](append.csv) · 20 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| append-1 | ns/append | 0.05875 | -3.85% | 0.061249 | -1.25% | 0.9276 | +0.95% | -3.95% |
| append-10 | ns/append | 0.63797 | -2.68% | 0.61901 | -1.39% | 1.3981 | +4.92% | +0.62% |
| append-23 | ns/append | 1.415 | -8.77% | 1.49 | +2.72% | 1.9865 | +6.05% | -3.07% |
| append-24 | ns/append | 1.5656 | +4.92% | 1.4721 | -0.42% | 3.0696 | -0.44% | +8.33% |
| append-40 | ns/append | 2.5505 | +0.65% | 2.5662 | +2.09% | 4.2248 | +3.62% | -2.10% |
| append-5 | ns/append | 0.31495 | -2.40% | 0.32922 | +6.78% | 1.1574 | +6.44% | -4.98% |
| append-6 | ns/append | 0.40427 | +2.35% | 0.37729 | +2.33% | 1.2129 | +1.17% | +8.57% |

## [pairs](pairs.csv) · 20 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| pair-1 | ns/append | 0.058698 | -10.44% | 0.06203 | +3.75% | 0.79052 | +2.57% | -5.78% |
| pair-10 | ns/append | 0.69292 | +5.74% | 0.62271 | -2.50% | 1.3698 | -1.54% | +6.40% |
| pair-23 | ns/append | 1.3982 | -4.67% | 1.4242 | -0.43% | 2.1433 | +2.11% | -5.27% |
| pair-24 | ns/append | 1.6027 | +8.03% | 1.5213 | +0.26% | 3.1279 | -4.90% | +1.32% |
| pair-40 | ns/append | 2.5958 | +0.56% | 2.6328 | +1.77% | 3.0961 | +0.78% | -1.04% |
| pair-5 | ns/append | 0.33547 | +3.51% | 0.32156 | +2.91% | 1.1324 | +2.81% | +3.27% |
| pair-6 | ns/append | 0.38187 | -4.65% | 0.36406 | -2.00% | 1.1684 | -0.89% | +6.83% |

## [alternating](alternating.csv) · 20 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| alternating-1 | ns/append | 0.064685 | -0.30% | 0.063698 | +0.84% | 0.95552 | -2.72% | -2.66% |

## [confirm](confirm.csv) · 30 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| div-1024-512 | ns | 79.67 | +1.85% | 80.575 | +0.03% | 154.97 | -2.16% | +0.27% |
| div-4096-2048 | ns | 251.76 | -0.53% | 237.28 | +0.08% | 1517.7 | +4.33% | +4.31% |
| dot | ms total | 5.0372 | -0.22% | 5.228 | +0.22% | 15.699 | +0.02% | -0.28% |
| format-1024-1024 | ns | 328.48 | -0.14% | 284.1 | +0.22% | 561.05 | +16.37% | +16.83% |
| increment | µs total | 1.062 | -33.32% | 1.749 | 0.00% | 11225 | -7.26% | -38.80% |
| map | ms total | 2.495 | +0.13% | 2.7966 | -0.06% | 3.5396 | -10.84% | -10.69% |
| mul-1024-63 | ns | 11.097 | -0.04% | 10.963 | +0.19% | 19.317 | +1.93% | +1.89% |
| mul-256-256 | ns | 9.2099 | +0.28% | 9.2184 | 0.00% | 26.664 | -0.05% | -0.02% |
| parse-256-256 | ns | 26.376 | +0.16% | 23.353 | +0.30% | 27.412 | +14.01% | +14.15% |
| pow5-256-256 | ns | 87.432 | -0.82% | 78.916 | -0.24% | 164.28 | +11.43% | +11.06% |
| rem-1024-512 | ns | 81.444 | +0.32% | 71.84 | -0.44% | 150.99 | +12.83% | +13.22% |
| shl-1024-1024 | ns | 8.6774 | +0.23% | 7.8958 | +1.52% | 19.313 | +10.50% | +9.22% |
| shl-256-256 | ns | 6.9944 | +0.10% | 5.8808 | -0.34% | 12.912 | +18.79% | +19.22% |
| shl-4096-4096 | ns | 13.883 | +0.15% | 12.497 | +0.14% | 37.678 | +11.20% | +11.12% |
| sieve | ms total | 6.4015 | +1.10% | 6.6267 | -0.13% | 7.0435 | -4.03% | -2.96% |
| square-128-128 | ns | 6.159 | -0.02% | 6.4368 | +0.03% | 16.289 | -4.21% | -4.34% |
| square-256-256 | ns | 7.7584 | +0.11% | 7.2351 | -0.09% | 27.119 | +7.42% | +7.39% |
| square-65536-65536 | ns | 36585 | +1.19% | 36241 | -1.45% | 1.4822e+05 | +0.56% | +0.45% |
| update | ms total | 8.9792 | +0.25% | 9.4123 | -0.42% | 11.544 | -5.12% | -4.63% |
| xor-1024-1024 | ns | 7.5383 | +0.03% | 7.5472 | -0.56% | 14.601 | -0.72% | -0.04% |
| xor-1088-1088 | ns | 8.9498 | -0.07% | 8.676 | +0.08% | 15.395 | +3.37% | +3.21% |
| xor-256-256 | ns | 6.8997 | -0.10% | 6.5694 | +0.02% | 11.801 | +6.27% | +5.70% |
| xor-960-960 | ns | 7.5567 | -0.15% | 7.5495 | -0.31% | 14.691 | -0.29% | -0.52% |

## [recheck](recheck.csv) · 30 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| add-1024-1024 | ns | 8.4055 | +0.50% | 7.8383 | +0.14% | 20.183 | +7.19% | +7.69% |
| append | ms total | 1.5421 | -5.17% | 1.5236 | +1.15% | 6.2815 | +1.78% | -3.02% |
| div-16384-16352 | ns | 4.4478 | +2.86% | 3.6534 | +0.11% | 305.38 | +16.69% | +20.13% |
| div-4096-4064 | ns | 3.921 | +0.06% | 3.3603 | +0.04% | 83.922 | +16.65% | +16.66% |
| div-65536-32768 | ns | 25941 | -0.35% | 24436 | -1.41% | 3.0183e+05 | +2.25% | +10.06% |
| format-256-256 | ns | 82.664 | +0.80% | 77.127 | +1.96% | 86.492 | +7.85% | +6.33% |
| mul-256-256 | ns | 9.1971 | -0.01% | 9.2367 | -0.08% | 26.773 | -0.13% | -0.01% |
| mul-65536-65536 | ns | 42819 | +1.91% | 41493 | -1.44% | 2.0069e+05 | +1.87% | +2.23% |
| rem-4096-4064 | ns | 31.241 | +1.04% | 29.462 | -0.15% | 82.329 | +5.09% | +6.91% |
| render | ms total | 2.4587 | +0.05% | 2.5714 | -0.17% | 3.1174 | -4.70% | -4.67% |
| sub-1024-1024 | ns | 9.517 | +0.04% | 8.4449 | +0.27% | 18.742 | +12.78% | +12.55% |

## [repeat-15](repeat-15.csv) · 100 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| alternating | ns | 2.9165 | +0.52% | 2.5177 | +0.04% | — | +15.15% | +16.44% |
| callback | ns total | 416 | -25.00% | 208 | +25.30% | 2.2372e+06 | +201.20% | +66.40% |
| inline | ns total | 250 | -24.92% | 166 | +204.88% | 2.2372e+06 | +407.32% | +50.30% |
| mono | ns | 2.5178 | -0.03% | 2.3347 | 0.00% | — | +7.88% | +7.85% |
| sparse | ns | 0.84458 | +0.16% | 0.85004 | +0.04% | 1.414 | -0.71% | -0.46% |

## [byte](byte.csv) · 100 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| append-1 | ns/append | 0.06156 | -0.57% | 0.05776 | -3.16% | 0.92594 | +0.20% | +4.58% |
| pair-1 | ns/append | 0.059582 | -1.44% | 0.059894 | +2.86% | 0.78938 | +3.83% | +1.05% |

## [long-byte](long-byte.csv) · 60 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| append-1 | ns/append | 0.072922 | +0.36% | 0.073073 | -0.88% | 0.94536 | +0.98% | +1.05% |
| pair-1 | ns/append | 0.074026 | +0.05% | 0.073667 | -1.91% | 0.80091 | +1.80% | -1.62% |

## [five](five.csv) · 60 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| append-5 | ns/append | 0.29151 | +0.17% | 0.29519 | -0.74% | 1.1186 | -1.10% | -0.63% |
| pair-5 | ns/append | 0.28946 | -2.34% | 0.28661 | -2.46% | 1.0807 | +1.98% | +1.81% |

## [wider](wider.csv) · 100 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| append-10 | ns/append | 0.64963 | -2.17% | 0.64396 | -1.92% | 1.4159 | +0.29% | +1.91% |
| append-24 | ns/append | 1.5623 | +1.81% | 1.5711 | -1.93% | 3.1558 | -0.96% | +0.65% |
| append-5 | ns/append | 0.33052 | +1.13% | 0.32646 | -3.98% | 1.1501 | -4.69% | +0.97% |
| append-6 | ns/append | 0.39344 | -1.58% | 0.39823 | +0.12% | 1.206 | -2.80% | -1.83% |
| pair-10 | ns/append | 0.65802 | -0.76% | 0.66073 | +1.56% | 1.3818 | -0.42% | -0.67% |
| pair-24 | ns/append | 1.5714 | +0.01% | 1.5707 | +2.03% | 3.1542 | +0.37% | -1.73% |
| pair-5 | ns/append | 0.32677 | +0.93% | 0.33193 | +0.46% | 1.1097 | -1.94% | -2.13% |
| pair-6 | ns/append | 0.3987 | -2.35% | 0.40682 | -0.10% | 1.1768 | -0.43% | -0.39% |

## [flow-4](flow-4.csv) · 20 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| dense | ns | 1.678 | 0.00% | 2.5168 | -0.38% | 2.7968 | -33.65% | -33.33% |
| sparse | ns | 0.83918 | -0.02% | 0.84053 | -0.13% | 1.2751 | -0.17% | -0.17% |
| table | ns | 2.146 | -0.03% | 2.5171 | +0.03% | 2.7968 | -14.71% | -14.72% |

## [flow-25](flow-25.csv) · 20 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| dense | ns | 1.8547 | -1.95% | 2.5168 | 0.00% | 2.7964 | -26.61% | -25.36% |
| sparse | ns | 0.94485 | -0.60% | 0.98673 | -0.99% | 3.2613 | -6.06% | -4.27% |
| table | ns | 2.1406 | +0.04% | 2.5168 | 0.00% | 2.7594 | -15.01% | -14.72% |

## [batches](batches.csv) · 100 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| borrowed | ns/batch | 74.768 | +0.79% | 69.74 | +0.61% | — | +6.59% | +8.13% |
| carry | ns/batch | 98.307 | 0.00% | 94.678 | +0.63% | — | +4.10% | +3.67% |
| fresh | ns/batch | 16.598 | 0.00% | 17.25 | +1.88% | — | -1.98% | -3.83% |

## [long-batches](long-batches.csv) · 100 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| borrowed | ns/batch | 80.559 | +1.01% | 75.391 | -0.08% | — | +7.70% | +7.38% |
| carry | ns/batch | 103.57 | -0.36% | 101.12 | +0.85% | — | +3.44% | +2.32% |
| fresh | ns/batch | 12.599 | -0.10% | 11.808 | +1.30% | — | +8.44% | +7.16% |

## [buffer](buffer.csv) · 60 rounds

| Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| buffer | ns total | 187 | 0.00% | 166 | 0.00% | 2.1702e+06 | 0.00% | 0.00% |
| bytes | ns total | 458 | -3.79% | 625 | 0.00% | 2.1702e+06 | -33.29% | -33.44% |

## [Cold increment](cold.csv) · 200 rounds

| Backend | Previous µs | Current µs | Change | Blood µs |
|---|---:|---:|---:|---:|
| cinder | 1.666 | 1.083 | -36.59% | 11222 |
| clang | 1.749 | 1.791 | +0.03% | 11222 |

## [Cold increment with equal launch names](cold-positions.csv) · 320 rounds

| Backend | Previous µs | Current µs | Change | Blood µs |
|---|---:|---:|---:|---:|
| cinder | 2.041 | 1.208 | -42.06% | 11312 |
| clang | 2 | 2.083 | +3.74% | 11312 |

## [Matched launch repeat](cold-repeat.csv) · 320 rounds

| Backend | Previous µs | Current µs | Change | Blood µs |
|---|---:|---:|---:|---:|
| cinder | 2 | 1.166 | -41.70% | 11211 |
| clang | 2 | 2.041 | 0.00% | 11211 |

## [Repeated fill into resident memory](resident.csv) · 120 rounds

Each time is ns per buffer clear, fill and size read. The buffer is reused.
Both versions use the same source with two fill calls.
Both versions call the guarded clear and size operations directly. [Hashes](resident-hashes.csv)

| Bytes | Backend | Before | After | Change |
|---:|---|---:|---:|---:|
| 64 | cinder | 6.5016 | 6.535 | +0.75% |
| 64 | clang | 4.7567 | 4.7575 | 0.00% |
| 4096 | cinder | 42.49 | 48.92 | +5.16% |
| 4096 | clang | 50.907 | 49.606 | -2.94% |
| 400000 | cinder | 4169.5 | 4272.6 | +1.07% |
| 400000 | clang | 4231.8 | 4267 | +0.51% |

## [Long resident 4096-byte fill](fill.csv) · 200 rounds

Times in ns per clear, fill and size read over 200000 iterations per launch.
The pilot is the [build before extra large-function alignment](fill-hashes.csv).

| Backend | Previous | Current | Change | Slower rounds |
|---|---:|---:|---:|---:|
| after_cinder | 49.874 | 48.904 | -1.89% | 92 |
| after_clang | 49.068 | 48.099 | -0.98% | 94 |
| pilot_cinder | 49.874 | 50.155 | +2.30% | 108 |

## [Long resident 64-byte fill](fill-small.csv) · 200 rounds

Times in ns per clear, fill and size read over 1000000 iterations per launch.
The pilot is the [16 KiB alignment threshold experiment](fill-small-hashes.csv).

| Backend | Previous | Current | Change | Slower rounds |
|---|---:|---:|---:|---:|
| after_cinder | 6.5033 | 6.5338 | +0.59% | 116 |
| after_clang | 4.7593 | 4.763 | +0.14% | 115 |
| pilot_cinder | 6.5033 | 6.5276 | +0.66% | 118 |

## [Cinder machine IR on and off](machine.csv) · 30 rounds

Both direct links use the same input and target. The control is the normal Cinder release build.
Change compares enabled with disabled, one operation in ns. All five versions agreed on the results.

| Operation | Disabled | Enabled | Change | Control | Clang | Blood |
|---|---:|---:|---:|---:|---:|---:|
| div-1024-512 | 79.18 | 79.864 | +0.74% | 80.887 | 80.657 | 151.08 |
| mul-1024-63 | 11.176 | 11.195 | +0.05% | 11.121 | 10.956 | 19.229 |
| mul-128-128 | 6.9954 | 6.9852 | -0.53% | 7.0055 | 6.9963 | 16.196 |
| mul-256-256 | 9.2329 | 9.2137 | +0.03% | 9.2397 | 9.2107 | 27.299 |
| parse-256-256 | 26.717 | 26.692 | +0.08% | 26.772 | 23.347 | 27.372 |
| pow5-256-256 | 92.054 | 91.685 | -1.39% | 90.499 | 82.794 | 165.76 |
| shl-1024-1024 | 8.6745 | 8.6749 | -0.23% | 8.705 | 7.9682 | 19.323 |
| square-128-128 | 6.1575 | 6.1585 | +0.59% | 6.1568 | 6.4363 | 16.471 |
| square-256-256 | 7.7639 | 7.8137 | +0.86% | 7.8063 | 7.2616 | 27.465 |
| xor-1024-1024 | 7.5967 | 7.5364 | -1.60% | 7.5586 | 7.561 | 14.834 |

## [Placement pilot](machine-before.csv) and final machine pass

Each change compares the machine pass enabled with disabled using the same layout policy.

| Case | Pilot | Final |
|---|---:|---:|
| div-1024-512 | -0.40% | +0.74% |
| mul-1024-63 | +2.64% | +0.05% |
| mul-128-128 | +4.14% | -0.53% |
| mul-256-256 | +3.00% | +0.03% |
| parse-256-256 | +0.61% | +0.08% |
| pow5-256-256 | +0.59% | -1.39% |
| shl-1024-1024 | -0.84% | -0.23% |
| square-128-128 | -0.04% | +0.59% |
| square-256-256 | -0.40% | +0.86% |
| xor-1024-1024 | +0.20% | -1.60% |

## [Size and alignment sweep](alignment-grid.csv) · 14 rounds

Threshold and alignment in bytes. Time in ns per operation. [Analysis](ASSEMBLY.md#moving-one-caller)

| Case | 8192-64 | 8192-128 | 16384-128 | 32768-128 | 16384-64 | 32768-64 | previous |
|---|---:|---:|---:|---:|---:|---:|---:|
| div-1024-992 | 4.3356 | 4.3357 | 4.3356 | 4.6158 | 4.3363 | 4.6158 | 4.3356 |
| div-16384-16352 | 4.3301 | 4.197 | 4.535 | 4.4759 | 4.1987 | 4.4845 | 4.3355 |
| div-4096-4064 | 3.9162 | 3.9164 | 3.9182 | 4.1922 | 3.9148 | 4.1439 | 3.9159 |
| mul-128-128 | 6.9951 | 7.2747 | 6.9953 | 6.9176 | 6.9987 | 6.9972 | 6.9932 |
| parse-256-256 | 26.638 | 26.801 | 26.974 | 26.569 | 26.626 | 26.738 | 26.243 |
| render | 3.0737 | 3.3532 | 3.0773 | 3.0751 | 3.3532 | 3.0736 | 3.0738 |

## [Size thresholds including the resident buffer](thresholds.csv) · 14 rounds

Threshold and alignment in bytes. Time in ns per operation. [Analysis](ASSEMBLY.md#moving-one-caller)

| Case | 4096-64 | 8192-64 | 12288-64 | 16384-64 | 24576-64 | 32768-64 | previous |
|---|---:|---:|---:|---:|---:|---:|---:|
| div-1024-992 | 4.3354 | 4.3358 | 4.3362 | 4.3362 | 4.3272 | 4.6156 | 4.3356 |
| div-16384-16352 | 4.2049 | 4.5602 | 4.339 | 4.3224 | 4.1963 | 4.8184 | 4.1975 |
| div-4096-4064 | 3.8939 | 3.8981 | 3.9153 | 3.8812 | 3.9167 | 4.1961 | 3.8694 |
| fill-64 | 6.4617 | 7.0047 | 6.5221 | 6.4537 | 6.4591 | 6.4477 | 6.3572 |
| mul-128-128 | 6.9951 | 6.959 | 6.9967 | 6.997 | 6.9964 | 6.9963 | 6.9935 |
| parse-256-256 | 26.932 | 25.972 | 26.596 | 26.337 | 26.87 | 26.451 | 26.471 |
| render | 3.0736 | 3.0735 | 3.0737 | 3.3471 | 3.2941 | 3.0737 | 3.0378 |

## Compiling an edit with Cinder

The object and executable matched in all eight [pairs](rebuild.csv). [Method](COMPILER.md)

| Measure | Full | Reuse | Change |
|---|---:|---:|---:|
| Wall time, ms | 1262.7 | 741.3 | -41.56% |
| Worker wall time, ms | 799 | 265.5 | -67.00% |
| Object generation, ms | 938.5 | 418 | -55.82% |
| Link and sign, ms | 103 | 103 | -0.48% |
| Recompiled functions | 3763 | 9 | -99.76% |

## Control comparisons

Each row below has a positive paired Cinder overhead outside the main count.
Repeats use the same [case sites](regions.csv) and [instructions](instructions.txt).
The switch controls have separate binaries for the two additional spacings.
The 960-bit and 1,088-bit XOR controls use the same caller as 1,024 bits,
with the different kernels shown below. A dash in a result table means
that the control had no corresponding program.

| Sample | Case | Gap | Clang wins | Suite and function |
|---|---|---:|---:|---|
| [confirm](confirm.csv) | div-1024-512 | +0.27% | 17/30 | `results _w:big_ops 0x28d0 / 0x1bd8` |
| [confirm](confirm.csv) | div-4096-2048 | +4.31% | 30/30 | `results _w:big_ops 0x28d0 / 0x1bd8` |
| [confirm](confirm.csv) | format-1024-1024 | +16.83% | 30/30 | `results _w:big_ops 0x44a8 / 0x2638` |
| [confirm](confirm.csv) | mul-1024-63 | +1.89% | 20/30 | `results _w:big_ops 0x15a8 / 0x8a0` |
| [confirm](confirm.csv) | parse-256-256 | +14.15% | 30/30 | `results _w:big_ops 0x3d5c / 0x232c` |
| [confirm](confirm.csv) | pow5-256-256 | +11.06% | 30/30 | `results _w:big_ops 0x3928 / 0x328c` |
| [confirm](confirm.csv) | rem-1024-512 | +13.22% | 30/30 | `results _w:big_ops 0x2db8 / 0x2030` |
| [confirm](confirm.csv) | shl-1024-1024 | +9.22% | 30/30 | `results _w:big_ops 0x34f0 / 0x2ffc` |
| [confirm](confirm.csv) | shl-256-256 | +19.22% | 30/30 | `results _w:big_ops 0x34f0 / 0x2ffc` |
| [confirm](confirm.csv) | shl-4096-4096 | +11.12% | 30/30 | `results _w:big_ops 0x34f0 / 0x2ffc` |
| [confirm](confirm.csv) | square-256-256 | +7.39% | 30/30 | `results _w:big_ops 0x1780 / 0x15b4` |
| [confirm](confirm.csv) | square-65536-65536 | +0.45% | 18/30 | `results _w:big_ops 0x1780 / 0x15b4` |
| [confirm](confirm.csv) | xor-1088-1088 | +3.21% | 24/30 | `results __bigint_bw_xor24` |
| [confirm](confirm.csv) | xor-256-256 | +5.70% | 30/30 | `results _w:big_ops 0x32a8 / 0x2b88` |
| [recheck](recheck.csv) | add-1024-1024 | +7.69% | 30/30 | `results _w:big_ops 0xbd8 / 0xcd8` |
| [recheck](recheck.csv) | div-16384-16352 | +20.13% | 30/30 | `results _w:big_ops 0x28d0 / 0x1bd8` |
| [recheck](recheck.csv) | div-4096-4064 | +16.66% | 30/30 | `results _w:big_ops 0x28d0 / 0x1bd8` |
| [recheck](recheck.csv) | div-65536-32768 | +10.06% | 21/30 | `results _w:big_ops 0x28d0 / 0x1bd8` |
| [recheck](recheck.csv) | format-256-256 | +6.33% | 29/30 | `results _w:big_ops 0x44a8 / 0x2638` |
| [recheck](recheck.csv) | mul-65536-65536 | +2.23% | 16/30 | `results _w:big_ops 0x15a8 / 0x8a0` |
| [recheck](recheck.csv) | rem-4096-4064 | +6.91% | 29/30 | `results _w:big_ops 0x2db8 / 0x2030` |
| [recheck](recheck.csv) | sub-1024-1024 | +12.55% | 30/30 | `results _w:big_ops 0x10c0 / 0x10d0` |
| [repeat-15](repeat-15.csv) | alternating | +16.44% | 99/100 | `flow _w:measure 0xb44 / 0x860` |
| [repeat-15](repeat-15.csv) | callback | +66.40% | 84/96 | `flow _w:measure 0xa8c / 0x2e8` |
| [repeat-15](repeat-15.csv) | inline | +50.30% | 74/100 | `flow _w:measure 0x98 / 0x11c` |
| [repeat-15](repeat-15.csv) | mono | +7.85% | 100/100 | `flow _w:measure 0xb04 / 0x80c` |
| [byte](byte.csv) | append-1 | +4.58% | 62/100 | `append _w:measure 0x5c / 0x1b4` |
| [byte](byte.csv) | pair-1 | +1.05% | 52/100 | `pairs _w:measure 0x60 / 0x1f4` |
| [long-byte](long-byte.csv) | append-1 | +1.05% | 31/60 | `append _w:measure 0x5c / 0x1b4` |
| [five](five.csv) | pair-5 | +1.81% | 34/60 | `pairs _w:measure 0x2dc / 0x2ec` |
| [wider](wider.csv) | append-10 | +1.91% | 58/100 | `append _w:measure 0x390 / 0x1fc` |
| [wider](wider.csv) | append-24 | +0.65% | 52/100 | `append _w:measure 0x500 / 0x240` |
| [wider](wider.csv) | append-5 | +0.97% | 52/100 | `append _w:measure 0x234 / 0x288` |
| [batches](batches.csv) | borrowed | +8.13% | 82/100 | `increment _w:borrowed` |
| [batches](batches.csv) | carry | +3.67% | 72/100 | `increment _w:borrowed` |
| [long-batches](long-batches.csv) | borrowed | +7.38% | 84/100 | `increment _w:borrowed` |
| [long-batches](long-batches.csv) | carry | +2.32% | 67/100 | `increment _w:borrowed` |
| [long-batches](long-batches.csv) | fresh | +7.16% | 96/100 | `increment _w:fresh` |
| [resident](resident.csv) | 64 | +37.10% | 120/120 | `resident _w:measure 0x80 / 0x124` |
| [fill](fill.csv) | 4096 | +1.03% | 105/200 | `resident _w:measure 0x80 / 0x124` |
| [fill-small](fill-small.csv) | 64 | +37.16% | 200/200 | `resident _w:measure 0x80 / 0x124` |
| [machine](machine.csv) | div-1024-512 | +0.49% | 18/30 | `results _w:big_ops 0x28d0 / 0x1bd8` |
| [machine](machine.csv) | mul-1024-63 | +1.50% | 23/30 | `results _w:big_ops 0x15a8 / 0x8a0` |
| [machine](machine.csv) | mul-128-128 | +0.72% | 21/30 | `results _w:big_ops 0x15a8 / 0x8a0` |
| [machine](machine.csv) | mul-256-256 | +1.35% | 17/30 | `results _w:big_ops 0x15a8 / 0x8a0` |
| [machine](machine.csv) | parse-256-256 | +14.74% | 30/30 | `results _w:big_ops 0x3d5c / 0x232c` |
| [machine](machine.csv) | pow5-256-256 | +9.66% | 29/30 | `results _w:big_ops 0x3928 / 0x328c` |
| [machine](machine.csv) | shl-1024-1024 | +10.38% | 29/30 | `results _w:big_ops 0x34f0 / 0x2ffc` |
| [machine](machine.csv) | square-256-256 | +7.59% | 30/30 | `results _w:big_ops 0x1780 / 0x15b4` |

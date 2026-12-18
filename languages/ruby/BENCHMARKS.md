# Tungsten Ruby across ten runtime configurations

On this Mac, **Tungsten took 5.70× as long as CRuby 4.0.10 without a
JIT and 17.67× as long as YJIT** across 26 shared workloads. The difference
depends heavily on the code. The gap to interpreted CRuby was 2.14× on
19 small kernels and 81.39× on seven mixed workloads. Treat those as
measurements of this suite. A single average hides where the VM spends time.

## Warmed execution

Each ratio is the geometric mean of **Tungsten time ÷ engine time**, giving
each workload equal weight. A value of 5× means the engine took one fifth
of Tungsten’s time. The pass range uses the same calculation within each
pass. The other columns use the median of the three process medians for
each workload. A Tungsten win means strictly less time on one of the 26,
with no significance threshold. Computing medians before taking ratios
can give an aggregate just outside the pass range, as for ZJIT.

| Engine | All 26 | Pass range | 19 kernels | 7 mixed | Tungsten wins |
| --- | ---: | ---: | ---: | ---: | ---: |
| TruffleRuby JVM | 42.64× | 36.26–54.31 | 30.71× | 103.95× | 1 |
| TruffleRuby native | 29.75× | 26.93–32.56 | 21.60× | 70.93× | 1 |
| CRuby 4.0.10 + YJIT | 17.67× | 15.82–18.49 | 8.52× | 127.93× | 0 |
| CRuby 4.0.10 + ZJIT | 11.71× | 10.29–11.67 | 5.39× | 95.93× | 0 |
| CRuby 4.0.9 | 6.31× | 5.48–8.43 | 2.35× | 92.31× | 2 |
| CRuby 4.0.10 | 5.70× | 5.18–5.95 | 2.14× | 81.39× | 3 |
| CRuby 3.4.8 | 5.64× | 5.16–5.98 | 2.20× | 72.12× | 3 |
| mruby 4.0.0 | 2.42× | 1.66–4.87 | 0.84× | 43.49× | 12 |
| JRuby 10.1.3.1 | 1.51× | 1.03–2.24 | 0.66× | 14.46× | 13 |
| Tungsten Ruby | 1.00× | 1.00–1.00 | 1.00× | 1.00× | — |

- **Integer loops were competitive with the CRuby interpreter.** Tungsten
  ran `stride` in 2.250 ms versus 3.293 ms, and `squares` in 1.236 ms
  versus 1.495 ms. Its third win, `affine`, was effectively a tie at
  3.198 vs 3.205 ms. It lost all 26 to YJIT.
- **The biggest gaps were outside those loops.** Allocating and walking
  a 511-node tree took 14.539 ms versus 0.040 ms on interpreted CRuby.
  Handling 40 exceptions in 200 calls took 8.505 ms versus 0.026 ms.
  The floating-point Mandelbrot calculation was the largest absolute
  difference at 87.889 vs 0.466 ms. Word counting and grouping orders
  both took over 140× as long.
- **One synthetic loop affects the leaders.** TruffleRuby JVM finished
  the fixed-stride counter in 42 ns in one pass, consistent with optimizing
  the loop away. Excluding `stride` changes the ratios for TruffleRuby JVM
  from 42.64× to 35.51×, native from 29.75× to 23.95×, YJIT from 17.67×
  to 18.08×, and interpreted CRuby from 5.70× to 6.20×.

## Launch time and memory

Launch is the median of five fresh `-e 'puts 42'` commands, measured in
the parent from launch through exit, including output capture. The filesystem
cache was left warm. Peak is the median maximum resident set size (RSS) of
the three shared-suite processes, measured by macOS `/usr/bin/time -l`
including startup and warmup. Lower is better for both.

| Engine | Launch (ms) | Range (ms) | Peak (MiB) | Range (MiB) |
| --- | ---: | ---: | ---: | ---: |
| mruby 4.0.0 | 5.7 | 4.3–12.3 | 38.4 | 37.8–39.9 |
| Tungsten Ruby | 28.3 | 22.6–49.1 | 1858.2 | 1319.8–1858.5 |
| TruffleRuby native | 44.1 | 42.0–407.9 | 767.2 | 738.0–781.8 |
| CRuby 4.0.10 + YJIT | 49.7 | 46.4–123.4 | 48.9 | 48.8–51.1 |
| CRuby 4.0.10 + ZJIT | 64.0 | 42.8–99.4 | 51.3 | 50.5–55.6 |
| CRuby 4.0.9 | 83.4 | 41.8–109.6 | 50.2 | 47.1–51.0 |
| CRuby 4.0.10 | 84.0 | 44.1–89.6 | 53.2 | 53.1–53.3 |
| CRuby 3.4.8 | 87.5 | 51.7–92.6 | 43.9 | 43.4–46.1 |
| JRuby 10.1.3.1 | 3604.6 | 2353.1–3805.1 | 841.9 | 840.6–861.5 |
| TruffleRuby JVM | 4663.9 | 4008.3–8619.4 | 1137.8 | 1132.7–1173.0 |

Tungsten started in 28.3 ms, second to mruby. It also had the highest peak
RSS at 1,858 MiB, about 35× CRuby 4.0.10. The third pass had lower resident
memory, but macOS reported a separate peak memory footprint of about
1,855 MiB for Tungsten on all three passes.

### Where memory grows

These were the seven largest Tungsten peaks when running **one workload per
process**. Columns are peak RSS in MiB after the specified number of
iterations. Each cell is one process. CRuby and YJIT use 4.0.10.

| Case | Tungsten ×1 | ×21 | ×121 | CRuby ×121 | YJIT ×121 |
| --- | ---: | ---: | ---: | ---: | ---: |
| trees | 18.3 | 175.5 | 960.9 | 18.3 | 19.2 |
| caller | 12.7 | 57.0 | 277.7 | 19.7 | 20.1 |
| rescue | 12.2 | 47.5 | 223.5 | 18.7 | 19.2 |
| backtrace | 12.1 | 44.4 | 205.6 | 18.7 | 19.5 |
| orders | 11.7 | 28.5 | 112.2 | 18.4 | 19.2 |
| words | 11.3 | 25.2 | 93.2 | 18.5 | 19.2 |
| sort | 13.8 | 26.4 | 89.4 | 20.2 | 21.0 |

The tree test alone grew by about 7.9 MiB per additional iteration between
21 and 121. Each iteration constructs 511 objects, returns an integer and
does not keep the tree. Investigate object lifetime and allocation in this
path first. The measurements show growth in peak memory but cannot by
themselves identify a leak. The peak for Mandelbrot after 121 iterations
was only 12.1 MiB despite its much longer execution time.

### Cross-check under load

The same isolated runs used process CPU time for the last 21 of 121
iterations to reduce scheduling noise. The 26-workload ratio to CRuby
was **4.32×** and to YJIT **14.60×**. Tree traversal including construction
took 12.748 vs 0.043 ms on CRuby. Exception handling took 5.416 vs 0.028 ms.
The gap on the mixed set was still 49.33× versus CRuby. These checks used
one process per case, so both clock and workload order differ from the main
experiment. Their times do not enter the rankings.

## Time to finish the whole suite

**YJIT finished the full shared workload process fastest.** TruffleRuby
JVM had the best warmed aggregate. These measure different costs. Here the
clock includes starting the process, compiling, running all 26 workloads
121 times each, checking results, writing output and exiting. Long workloads
contribute more time. There is no geometric weighting.

The following are medians from the three shared-suite `/usr/bin/time -l`
reports. CPU seconds include user and system time across threads, so
parallel JIT compilation can make CPU time exceed wall time. The hardware
counters cover the full process including the runtime.

| Engine | Wall (s) | CPU (s) | Billion instructions | Billion cycles |
| --- | ---: | ---: | ---: | ---: |
| CRuby 4.0.10 + YJIT | 1.09 | 1.08 | 17.99 | 3.33 |
| CRuby 4.0.10 + ZJIT | 1.70 | 1.64 | 26.65 | 4.70 |
| CRuby 3.4.8 | 2.80 | 2.78 | 36.78 | 8.44 |
| CRuby 4.0.9 | 2.82 | 2.81 | 31.13 | 8.74 |
| CRuby 4.0.10 | 3.14 | 3.02 | 32.12 | 9.18 |
| TruffleRuby native | 4.18 | 10.85 | 102.47 | 24.94 |
| TruffleRuby JVM | 13.63 | 26.78 | 214.54 | 71.72 |
| mruby 4.0.0 | 13.90 | 7.04 | 58.31 | 14.14 |
| Tungsten Ruby | 26.00 | 22.68 | 311.48 | 54.04 |
| JRuby 10.1.3.1 | 31.96 | 67.16 | 607.71 | 152.41 |

## How much warmup matters

Each of the five JIT configurations ran all 26 shared workloads once
more, this time for 1,021 iterations each. The table compares four
21-sample windows **within the same process**. Each cell is the geometric
mean of time in the 101–121 window divided by time in the indicated window.
Higher means faster. The last two columns identify the workload that
improved the most between 101–121 and 1,001–1,021.

| Engine | 1–21 | 101–121 | 501–521 | 1,001–1,021 | Largest gain | Factor |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| CRuby 4.0.10 + YJIT | 0.44× | 1.00× | 1.03× | 1.04× | caller | 1.45× |
| CRuby 4.0.10 + ZJIT | 0.56× | 1.00× | 0.98× | 1.00× | fib | 1.08× |
| TruffleRuby native | 0.16× | 1.00× | 1.67× | 2.05× | locals | 33.74× |
| TruffleRuby JVM | 0.17× | 1.00× | 1.25× | 1.30× | factorial | 3.76× |
| JRuby 10.1.3.1 | 0.48× | 1.00× | 3.42× | 6.04× | mandelbrot | 125.41× |

JRuby’s Mandelbrot time fell from 4.013 ms to 0.032 ms. The 100-warmup
comparison understates what JRuby and TruffleRuby can do on longer runs.
YJIT and ZJIT changed little in aggregate. These are single-process
sensitivity checks subject to scheduling and compilation effects. They
do not establish steady state, and the factors should not be multiplied
into the three-pass results.

## All workload medians

Times are **microseconds per invocation**, rounded for display. Lower is
faster. 4.0.10, 4.0.9 and 3.4.8 are CRuby without a JIT. YJIT and ZJIT use
4.0.10. TR-N and TR-J are TruffleRuby native and JVM. The last three rows
are separate from every aggregate.

| µs | Tungsten | 4.0.10 | YJIT | ZJIT | 4.0.9 | 3.4.8 | JRuby | TR-N | TR-J | mruby |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| calls | 1358 | 328 | 66.0 | 103 | 297 | 360 | 6072 | 41.5 | 5.58 | 840 |
| fib | 14674 | 3402 | 684 | 1063 | 3168 | 2998 | 1158 | 271 | 1015 | 7607 |
| sum | 4918 | 4575 | 352 | 710 | 3999 | 3470 | 42641 | 84.1 | 83.5 | 7265 |
| histogram | 1845 | 530 | 353 | 356 | 527 | 548 | 322 | 298 | 171 | 1044 |
| append | 1038 | 938 | 749 | 856 | 811 | 982 | 227 | 89.4 | 213 | 1323 |
| transform | 855 | 704 | 342 | 679 | 637 | 714 | 562 | 30.1 | 26.9 | 4911 |
| forward | 1827 | 523 | 100 | 141 | 515 | 534 | 5856 | 41.6 | 5.42 | 1082 |
| affine | 3198 | 3205 | 258 | 503 | 2965 | 3529 | 49048 | 48.4 | 45.2 | 5234 |
| squares | 1236 | 1495 | 125 | 229 | 1248 | 1607 | 22889 | 34.7 | 21.5 | 2867 |
| masks | 451 | 359 | 29.0 | 56.0 | 330 | 398 | 6754 | 40.8 | 6.83 | 933 |
| stride | 2250 | 3293 | 227 | 540 | 2892 | 2569 | 21986 | 0.333 | 0.542 | 9775 |
| locals | 4579 | 1417 | 151 | 396 | 1287 | 1505 | 9209 | 5.08 | 5.29 | 4305 |
| caller | 4850 | 1226 | 1033 | 1091 | 1027 | 1001 | 6908 | 10760 | 12730 | 1270 |
| append_value | 1158 | 506 | 229 | 315 | 483 | 476 | 196 | 184 | 95.2 | 2046 |
| index | 1212 | 437 | 118 | 190 | 373 | 463 | 172 | 27.8 | 34.2 | 1713 |
| sizes | 1850 | 366 | 124 | 388 | 349 | 452 | 150 | 83.0 | 44.0 | 2050 |
| parse | 1745 | 566 | 289 | 326 | 548 | 508 | 7330 | 490 | 329 | 3192 |
| decimal | 1079 | 486 | 275 | 284 | 472 | 408 | 4712 | 916 | 494 | 1272 |
| fields | 332 | 110 | 70.0 | 72.0 | 95.0 | 93.0 | 896 | 251 | 165 | 167 |
| trees | 14539 | 40.0 | 16.0 | 33.0 | 36.0 | 66.0 | 256 | 11.5 | 15.4 | 150 |
| mandelbrot | 87889 | 466 | 175 | 441 | 445 | 517 | 2315 | 13.1 | 12.0 | 829 |
| factorial | 38.0 | 12.0 | 8.00 | 10.0 | 10.0 | 18.0 | 50.0 | 36.1 | 11.3 | 28.2 |
| rescue | 8505 | 26.0 | 25.0 | 23.0 | 23.0 | 26.0 | 1074 | 1440 | 1175 | 23.0 |
| words | 9310 | 57.0 | 47.0 | 52.0 | 46.0 | 49.0 | 151 | 171 | 46.0 | 109 |
| orders | 9882 | 70.0 | 59.0 | 60.0 | 60.0 | 63.0 | 78.0 | 145 | 73.0 | 87.8 |
| sort | 2384 | 165 | 104 | 116 | 156 | 181 | 1828 | 52.0 | 84.0 | 399 |
| backtrace | 4887 | 224 | 156 | 151 | 166 | 167 | 3689 | 10255 | 43348 | — |
| regexp | 2246 | 40.0 | 32.0 | 33.0 | 39.0 | 38.0 | 274 | 116 | 40.5 | — |
| json | 603 | 11.0 | 10.0 | 11.0 | 10.0 | 11.0 | 193 | 837 | 519 | — |

The first 19 rows cover instance variable updates, recursive calls, integer
loops, hash and array counters, string appends, block transformations,
argument forwarding, locals, stack traces, mixed receivers and integer
parsing. The seven mixed workloads cover recursive allocation, floating
point, large integers, exceptions, word counts, order aggregation and
sorting. The additional rows measure location objects, log matching and
a JSON parse, filter and encode cycle. See the [guest source](bench_runtime.rb)
for the exact inputs and checksums.

## Measurement details

- **Host.** Apple M3 Max, 16 CPU cores, 64 GiB RAM, macOS 27.0.1, arm64.
  The host was shared and heavily loaded. Each pass ran the engines serially
  in a different order. The workloads ran in the same order within each
  process. The ranges describe these observations and are not confidence
  intervals.
- **Builds.** Tungsten Ruby targets Ruby 4.0.9. The runner used `--release`
  with Clang 23.1.7, including the integer and fused bytecode optimizations.
  CRuby 4.0.10 ran with both JITs disabled and with each enabled separately.
  CRuby 4.0.9 and 3.4.8 ran without a JIT. JRuby 10.1.3.1 ran with indy
  and JIT enabled. JRuby and TruffleRuby 33.0.1 JVM used the same Oracle
  GraalVM 25.0.1. The other TruffleRuby build was 33.0.1 native.
  Both use the version from the previous seven-workload comparison.
  mruby 4.0.0 used its default build.
- **Timing.** The [guest program](bench_runtime.rb) timed each invocation
  with a monotonic wall clock except on stock mruby, which used `Time.now`.
  Inputs such as log lines were prepared before the timed block. Each result
  was checked after timing. Loading, output and the outer result check are
  excluded. Every workload ran 121 times per process. The first 100 samples
  are retained for inspection and excluded from the score. The per-workload
  number is the median of three process medians, each based on 21 samples.
- **Coverage.** All 10 configurations ran the same 26 workloads. Nine ran
  three additional workloads in separate processes. Stock mruby lacks
  `caller_locations`, `Regexp` and `require`. Missing cases are excluded
  from the comparison for every engine. Across the main experiment,
  86,100 warmups and 18,081 scored samples matched the expected results.
- **Scope.** These short deterministic programs cover interpreter operations,
  allocation, numeric code and data processing. JITs can sometimes simplify
  a complete loop. Actual application performance depends on workload mix,
  libraries, I/O and how long the process runs. This comparison measures
  one Mac and makes no prediction about Linux, Rails or server throughput.

## How to reproduce

Use a release build of the Ruby guest CLI. From the repository root,
point the command names below at the desired installations. Run the driver
with CRuby. For JRuby and the JVM build of TruffleRuby, set `JAVA_HOME`
to the JDK used for the comparison. Use a new output directory per run.

```sh
mkdir -p build
TUNGSTEN_BACKEND=clang bin/tungsten -o build/tungsten-ruby --release languages/ruby/cli.w

ruby languages/ruby/bench_suite.rb build/ruby-engines \
  'tungsten=build/tungsten-ruby' \
  'cruby=ruby --disable-yjit --disable-zjit' \
  'yjit=ruby --yjit --disable-zjit' \
  'zjit=ruby --zjit --disable-yjit' \
  'target=ruby-4.0.9 --disable-yjit --disable-zjit' \
  'cruby34=ruby-3.4.8 --disable-yjit' \
  'jruby=jruby' 'truffle=truffleruby' 'jvm=truffleruby-jvm' 'mruby=mruby' \
  > build/ruby-engines.tsv

ruby languages/ruby/bench_suite.rb --report build/ruby-engines
```

The driver records the guest script, version strings, commands, pass order,
raw times and resource measurements. It checks the output and sample counts
and writes a TSV summary to stdout. Its ratio uses the first engine as the
numerator. Supply just the engines you have available. The resource monitor
uses macOS `/usr/bin/time -l` or GNU `/usr/bin/time -v`. The counts default
to `RUNS=3 WARMUP=100 SAMPLES=21 STARTS=5`. For a quick check set them
to `1 1 3 1`, respectively.

For the longer warmup experiment, run each JIT once with the 26 common
names from the configuration. Compare samples 101–121 with 1,001–1,021
within each workload. For a fresh-process memory check, supply one workload
and change the sample count to 1, 21 or 121.

```sh
ruby --yjit --disable-zjit languages/ruby/bench_runtime.rb 1021 0 \
  calls fib sum histogram append transform forward affine squares masks stride \
  locals caller append_value index sizes parse decimal fields trees mandelbrot \
  factorial rescue words orders sort > build/yjit-long.tsv

/usr/bin/time -l build/tungsten-ruby languages/ruby/bench_runtime.rb --cpu 121 0 caller
```

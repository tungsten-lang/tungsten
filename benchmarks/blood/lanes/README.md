# Remainder, wide XOR, integer rendering and table construction

On this Apple M3 Max, Cinder's 4,096-by-4,064-bit remainder went from
**33.75 to 31.78 ns**, and 128-by-128 went from **8.81 to 7.75 ns**.
The 65,536-bit XOR went from **138.19 to 117.79 ns**. Time to observe the width
and first byte of 800,000 decimal strings fell from **3.42 to 2.44 ms**.
Building a 4,096-entry squared-key map went from **140.63 to 123.17 µs**.
All six Cinder lookup loops stayed byte-for-byte identical to the baseline
across all seven table layouts.

[Full release measurements](MEASUREMENTS.md) · [Arithmetic machine code](kernels.txt) · [Table construction](build-all.csv) · [Rendering across decimal widths](render.csv)

## How to read the numbers

The baseline is a release build of the working tree immediately before
these changes. Clang compiles the same updated Tungsten sources as Cinder.
Blood uses its own compiler and standard library. Each cell is a median
of 12 runs unless specified. The speedup column uses the median of
baseline time divided by new time **in the same round**. A ratio above
one favors the new build. The main comparison rotates all four programs
through all four positions. Compare columns within rows because clock
speed varied over the session. Where a case also appears in the main
suite, the remainder table below uses the dedicated width sweep.

The [earlier report](../buckets/README.md) compared two local snapshots.
I rebuilt the newer one before editing. Against its predecessor, the
[4,096-by-4,064](pre-old-0.csv) and [128-by-128](pre-old-1.csv) remainders
lost all 12 rounds. [Squared-key construction](pre-tables.csv) also lost
all 12. The earlier 65,536-bit XOR and rendering losses were smaller in
a [fresh comparison](pre-old-main.csv). Large XOR split the rounds 6–6.
Clean HEAD predates both snapshots. Its separate [arithmetic](pre-control-0.csv),
[equal-width](pre-control-1.csv) and [primitive](pre-control-main.csv)
controls are for context only. In these pre-change files, `old_ns`
is the predecessor and `w_ns` is the snapshot being checked.

## Remainder

| Case (ns/op) | Before | Cinder | Clang | Blood | Speedup |
|---|---:|---:|---:|---:|---:|
| [128 % 128](equal.csv) | 8.81 | 7.75 | 6.61 | 15.90 | 1.14× |
| [128 % 96](balanced.csv) | 9.05 | 8.74 | 8.56 | 17.29 | 1.03× |
| [384 % 352](balanced.csv) | 11.24 | 11.37 | 11.59 | 19.39 | 0.99× |
| [512 % 480](balanced.csv) | 12.29 | 12.30 | 12.34 | 21.33 | 1.00× |
| [1,024 % 992](balanced.csv) | 15.61 | 15.07 | 14.50 | 26.69 | 1.02× |
| [4,096 % 4,064](balanced.csv) | 33.75 | 31.78 | 29.08 | 80.34 | 1.05× |
| [4,096 % 4,096](equal.csv) | 19.22 | 19.46 | 18.81 | 77.60 | 0.98× |
| [16,384 % 16,352](balanced.csv) | 99.67 | 97.95 | 94.35 | 310.20 | 1.02× |

The macOS ARM64 [two-limb path](../../../core/numeric/big_int.w#L1061) compares
the unsigned high words before calling the general remainder routine.
If `v_hi < u_hi` and `u_hi >> 1 < v_hi`, the magnitude of the dividend
is strictly between one and two times the divisor. The low words cannot
change that conclusion. The [subtraction helper](../../../core/numeric/big_int/limb_kernels.w#L1276)
already handles borrowing, a one-word result and demotion to a small integer.
Remainder takes its sign from the dividend. The divisor sign is now
computed only on the path that uses it.

For a short quotient the [ARM64 estimator](../../../core/runtime/bigint_div_fft_gmp.w#L3465)
can overestimate by up to four. As before, it removes two excess units
when even adding twice the divisor leaves a negative residue. It now keeps
the doubled divisor in registers and computes the final candidates for
one and two corrections independently. The carry from the first addition
selects the exact residue. This removes a serial addition from the critical
path without a data-dependent loop. Ambiguous estimates still require
checking the lower words. In the [multiply and subtract loop](../../../core/runtime/bigint_rt.w#L1359)
both source pairs in a block use the same incoming base. The divisor
loads the high pair first with a fixed offset. The dividend loads its low
pair first, then its high pair, then advances the pointer by 32 bytes.
This starts the borrow chain without waiting for an address update.

### Load order

I compared three load schedules with the original Cinder binary across
[14 widths](schedules.csv). The first trial fetched the high pair of
both inputs first. That increased the 512-by-480 time from 12.45 to
12.71 ns. Loading the low dividend pair first brought it to 12.48 ns
while improving 4,096 by 4,064 from 34.25 to 31.93 ns. Interleaving
that load with the multiplies took 12.53 and 32.21 ns respectively.
I kept the simpler low-pair-first schedule. This comparison uses four
Cinder builds. The main suite uses Clang and Blood as independent controls.

### Sensitivity to operands

Each default case cycles through four dividends with the same divisor.
At 4,096 by 4,064 bits all four require two corrections. At 512 by 480
the counts are 2, 1, 1, 2. At 128 by 96 they are 3, 2, 3, 3. Only two of
the 16 tested sets at that width ever need a third correction. The
equal-width generator always gives a quotient of one.

I repeated the comparison over 16 operand sets, including the original
set. Each set gets a median of 12 paired ratios. The range shows how
much the result depends on the inputs.

| Case | Faster sets out of 16 | Median speedup | Range |
|---|---:|---:|---:|
| [128 % 128](equal-seeds.csv) | 16 | 1.133× | 1.101–1.143× |
| [128 % 96](seeds.csv) | 16 | 1.032× | 1.026–1.037× |
| [512 % 480](seeds.csv) | 7 | 1.000× | 0.993–1.008× |
| [512 / 480](seeds.csv) | 9 | 1.000× | 0.985–1.009× |
| [4,096 % 4,064](seeds.csv) | 16 | 1.071× | 1.057–1.077× |

The 4,096-by-4,064 case improved in 11 of 12 initial rounds and all
16 [follow-up rounds](followup.csv). The [15-round comparison](backends.csv)
showed gains on both backends. Cinder went from 34.64 to 32.40 ns,
Clang from 32.57 to 29.62 ns. The gap to Clang widened on this size
even though elapsed time fell. In the same comparison the 128-by-96
case improved by 3.3% on Cinder and slowed by 6.9% on Clang. Clang
remained slightly ahead on that input.

The 512-by-480 case split the 16 repeat rounds evenly and the median
paired change was under 0.1%. Clang took 2.3% longer than its own
baseline on that case in the 15-round comparison.
Across 16 sets of dividends and divisors the median change was +0.03%
on Cinder, compared with a consistent 2% penalty when loading both
high pairs first. Against the [older build](prior.csv) that preceded
the short-quotient optimization, the 512-by-480 case improved from
20.56 to 12.45 ns, winning all 12 rounds. Against that same build
4,096 by 4,064 improved from 32.67 to 32.08 ns.

Equal-width 128-bit remainder also won all 16 [repeat rounds](equal-followup.csv)
at 7.87 versus 8.91 ns. At 4,096 by 4,096 bits the paired time rose
1.8% initially and 0.6% in the repeat. That case subtracts the divisor
directly, so the new multiply-and-subtract loop does not run.

## XOR

| Width (ns/op) | Before | Cinder | Clang | Blood | Speedup |
|---|---:|---:|---:|---:|---:|
| [256 bits](results.csv) | 9.70 | 9.78 | 10.03 | 11.87 | 0.99× |
| [1,024 bits](results.csv) | 11.39 | 9.76 | 8.85 | 14.89 | 1.16× |
| [4,096 bits](results.csv) | 16.94 | 14.77 | 13.64 | 23.08 | 1.15× |
| [16,384 bits](results.csv) | 36.77 | 35.09 | 34.06 | 56.98 | 1.05× |
| [65,536 bits](results.csv) | 138.19 | 117.79 | 116.30 | 281.66 | 1.18× |

For two positive operands of the same length, the [ARM64 bitwise kernel](../../../core/runtime/bigint_rt.w#L705)
selects XOR once when the length is a multiple of 16 limbs. It interleaves
paired loads from the two inputs, XORs four vectors at a time and advances
the pointers after 32 limbs. An initial 16-limb block enters halfway
through the loop. The other wide lengths use the existing overlapping
eight-limb loop. Both paths write the entire result. A zero high word still triggers
normalization. The 56-word XOR excerpt, 27-word multiply and subtract loop
and 44-word estimator matched instruction for instruction between the two
Tungsten backends.

## What the rendering test measures

The main [render loop](../kernels.w#L138) went from **3.42 to 2.44 ms**
for 800,000 integers starting at 131. Clang took 2.54 ms and Blood
took 3.37 ms. The [independent width test](render.rb) below repeats
that input range and adds five more with Ruby checking every sum.

The expression observes the size and first byte of each decimal string.
The compiler already recognized these uses and emitted calls to
`w_decimal_width_i64` and `w_decimal_byte_i64`. For magnitudes below
ten million, the [width routine](../../../core/runtime/strings.w#L686)
now uses independent comparisons with powers of ten. The [scale helper](../../../core/runtime/strings.w#L673)
extracts 1, 10, 100 or 1,000 from a packed constant and multiplies by
the appropriate power of 10,000. All 20 exponents stay inline. The first digit
needs no reduction modulo ten. Wider values retain the bit-length
estimate. A string that escapes still has to be produced.

| Starting integer (ms per 800,000) | Before | Cinder | Clang | Blood | Speedup |
|---|---:|---:|---:|---:|---:|
| [131](render.csv) | 3.44 | 2.45 | 2.57 | 3.38 | 1.39× |
| [9,600,000](render.csv) | 3.41 | 2.71 | 2.90 | 3.18 | 1.27× |
| [99,600,000](render.csv) | 3.47 | 3.13 | 3.26 | 4.04 | 1.11× |
| [1,234,567,890](render.csv) | 3.43 | 3.33 | 3.24 | 5.04 | 1.02× |
| [99,999,999,600,000](render.csv) | 3.40 | 3.34 | 3.29 | 5.03 | 1.02× |
| [1,234,567,890,123,456,789](render.csv) | 3.58 | 2.89 | 3.28 | 8.08 | 1.24× |

## Integer maps

Construction includes growing a new map, inserting 4,096 squared keys
or 5,120 crowded keys, then checking the size and one value. Each run
builds 128 maps. The [Tungsten](../buckets/build_tables.w) and
[Blood](build_tables.blood) programs use the same insertion order.
Each implementation uses its normal allocation and memory management.
The timer ends before process exit.

| Construction (µs/table) | Before | Cinder | Clang | Blood | Speedup |
|---|---:|---:|---:|---:|---:|
| [Squared keys](build-all.csv) | 140.63 | 123.17 | 77.04 | 21.83 | 1.14× |
| [Crowded](build-all.csv) | 144.66 | 126.50 | 81.43 | 22.45 | 1.15× |

On ARM64 the [writer](../../../core/runtime/hash_rt.w#L89) uses the incoming key for
the primary bucket. Only a collision calls the displacement routine.
The two candidate projections and 32-probe limit are unchanged. During a
[rebuild](../../../core/runtime/hash_rt.w#L324) the index starts empty and the
live rows are unique. An unaligned load tests eight control bytes at a time.
Trailing-zero count finds the first empty slot. The mirrored suffix covers
wraparound, and a mixed key switches subsequent rows to scalar probing.
Ordinary inserts can still encounter tombstones and duplicate keys.

### Lookups after construction

The hit tests look up existing keys. The mixed streams have about
50% misses. Setup finishes before the clock starts. Both change columns
compare Cinder with its baseline within each 12-round run. A negative
percentage means less time.

| 2 million lookups (ms) | Before | Cinder | Clang | Blood | Time change | Repeat change |
|---|---:|---:|---:|---:|---:|---:|
| [Regular hits](controls.csv) | 2.63 | 2.66 | 17.06 | 3.77 | +1.1% | [0.0%](controls-recheck.csv) |
| [Regular mixed](controls.csv) | 2.60 | 2.60 | 24.75 | 15.74 | +1.1% | [+0.2%](controls-recheck.csv) |
| [Permuted hits](permuted.csv) | 2.88 | 2.88 | 17.07 | 3.74 | +0.1% | [+0.9%](permuted-recheck.csv) |
| [Permuted mixed](permuted.csv) | 2.92 | 2.84 | 24.67 | 15.32 | -3.2% | [-0.8%](permuted-recheck.csv) |
| [Shared suffix hits](colliding.csv) | 3.02 | 2.99 | 17.42 | 3.77 | -0.9% | [+0.8%](colliding-recheck.csv) |
| [Shared suffix mixed](colliding.csv) | 2.97 | 2.99 | 24.96 | 15.35 | +0.1% | [+1.7%](colliding-recheck.csv) |
| [One alias, hits](aliased.csv) | 3.15 | 3.18 | 17.47 | 3.71 | +0.1% | [-1.9%](aliased-recheck.csv) |
| [One alias, mixed](aliased.csv) | 3.12 | 3.13 | 25.02 | 15.72 | +0.5% | [+0.2%](aliased-recheck.csv) |
| [128 aliases, hits](alias128.csv) | 3.62 | 3.66 | 17.29 | 3.68 | +0.5% | [-0.2%](alias128-recheck.csv) |
| [128 aliases, mixed](alias128.csv) | 4.15 | 4.19 | 25.44 | 15.75 | +0.6% | [-0.4%](alias128-recheck.csv) |
| [Crowded hits](alias1024.csv) | 3.81 | 3.88 | 17.52 | 5.31 | +0.9% | [+1.3%](alias1024-recheck.csv) |
| [Crowded mixed](alias1024.csv) | 3.79 | 3.79 | 27.20 | 16.82 | +0.5% | [-0.6%](alias1024-recheck.csv) |
| [Squared-key hits](scattered.csv) | 4.16 | 4.15 | 19.65 | 5.05 | -0.9% | [+0.4%](scattered-recheck.csv) |
| [Squared-key mixed](scattered.csv) | 4.16 | 4.19 | 26.59 | 18.16 | +0.1% | [-0.3%](scattered-recheck.csv) |

I compared all instruction words, including branch displacements, in
the ordinal, direct, shifted, partial, grouped and paired loops across
seven binaries. All 1,602 words match their respective baselines. See the earlier
[crowded loops](../buckets/loops.txt) and [squared-key comparison](../buckets/squared.txt).

In two 12-round runs with just the [old and new](tables.csv)
Cinder builds, squared-key construction fell from 144 to 121 µs and
[then](tables-recheck.csv) from 142 to 124 µs. The crowded case fell
from 144 to 123 µs and then from 145 to 126 µs. Building the
[permuted and shared-suffix maps](construction.csv) also took less time
in both the first run and its [repeat](construction-recheck.csv).

The median time change across the 14 lookup streams was +0.3% in the
first run and +0.1% in the second. Across both runs the paired changes
ranged from 3.2% faster to 1.7% slower.

Blood built a crowded table 104 µs faster and a squared-key table
101 µs faster than Cinder. Cinder won every round on the crowded and
squared-key hit and mixed streams, including their repeats. Dividing
the extra build time by the saving per lookup gives a rough break-even
of 145,000 crowded hits or 227,000 squared-key hits. With half misses
that falls to about 16,000 and 15,000 queries respectively. These estimates
combine separate timers and assume that the throughput at two million
lookups persists over shorter runs.

Blood's [reindexer](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/std/map/table.blood#L120-L156)
uses a cached 32-bit hash per entry. Its index grows from 16 slots to 32,
then by factors of four at these sizes. Tungsten [starts with eight](../../../core/runtime/hash_rt.w#L207),
[doubles](../../../core/runtime/hash_rt.w#L516) and recomputes a hash
for each row during a rebuild. It also maintains the extra lookup
directories. These differences suggest where to look for further
construction savings. The timings do not isolate their individual costs.

## Wider checks

| Release series | Cases | Faster than before | Faster than Clang | Faster than Blood |
|---|---:|---:|---:|---:|
| [Main](results.csv) | 120 | 66 | 21 | 111 |
| [Divisor 32 bits shorter](balanced.csv) | 28 | 17 | 5 | 28 |
| [Equal widths](equal.csv) | 28 | 13 | 0 | 28 |
| [One-word divisors](word.csv) | 48 | 32 | 5 | 45 |
| [Half-width divisors](divisors.csv) | 16 | 7 | 4 | 16 |

The counts include small differences in either direction. The suites
overlap. Each row counts cases where the median paired ratio exceeds 1.

In the 120-case sweep, rendering, the 4,096-by-4,064-bit remainder and
XOR at 1,024, 4,096 and 65,536 bits took over 5% less time. The largest
slowdown was 1.9% on 256-bit decimal parsing. The 256-bit XOR bypasses
the new loop. Clang still led Cinder in 99 main cases. Blood's largest
advantages included small decimal parses, appending to a buffer and
reading a low word from a BigInt.

The [longer CPU test](cpu.csv) also measured the same decimal observations
on six million integers. Elapsed time fell from 25.87 to 19.86 ms. Clang
took 19.12 ms and Blood 25.23 ms. The median paired reduction in process
CPU time was 21.5%. On the 16-million-query map control, paired changes
were below 1% in both elapsed and CPU time.

Longer paired checks cover [division and remainder](followup.csv),
[equal-width remainder](equal-followup.csv) and [other controls](controls-extra.csv)
over 16 rounds. A [15-round comparison](backends.csv) includes both
versions of Clang-generated Tungsten as well. Other controls include
[CPU time](cpu.csv), [peak memory](memory.csv), [guarded updates](guard.csv),
[fractional arithmetic](fractional.csv) and [add/subtract machine code](limbs.txt).

## Verification

* All three strict release builds printed `VERIFIED stage 1 .ll == stage 2 .ll`
  on clean `a3d7ef804`, the original working tree and the final sources.
  The Cinder suite passed all 169 checks. All 18 focused specs passed on
  both native backends. The hash test also passed with SIMD disabled.
* The [division fixtures](../../../spec/compiler/bigint_division_paths_spec.w)
  cover signs, carries, zero through four corrections, exact division,
  and adjacent quotients. The [bitwise tests](../../../spec/numeric/bigint_bitwise_spec.w)
  exercise half-blocks, overlapping tails, cancellation, and live inputs.
  The [hash fixtures](../../../spec/compiler/hash_group_probe_spec.w) check
  a wrapped cluster with and without an intervening symbol.
* The [decimal tests](../../../spec/compiler/decimal_observers_spec.w)
  compare all byte positions and signs against actual strings, including
  the signed 64-bit endpoints. The leading-byte observer, preallocated
  append, warm remainder and cold single-word remainder recorded zero
  allocations and zero buffer copies under test instrumentation.
* The portable BigInt, decimal and hash mutation specs passed under
  the interpreter and Ruby. The existing boundary scripts and
  [new full-value checks](edges.rb) compared 15,752 results against Ruby.
  The foreign-call registry passed. LLVM verified the Linux x86-64 and
  AArch64 runtime slices. Only this Apple M3 Max was timed.

## Reproduce the comparisons

Use the [Blood setup instructions](../README.md#reproduce) with Blood
0.0.22. These runs used Homebrew LLVM 23.1.7 on macOS 27.3.1. Keep an
absolute path in `BASELINE` for binaries from the previous sources.
For these measurements I used a snapshot of the working tree. Checking
out the clean commit alone gives different starting code.

Before editing, build the two variations of [the suite](../build.rb)
and the seven [lookup programs](../native/controls.rb) with `BASELINE`
unset, then save `w`, `llvm`, `divisors/{w,llvm}` and the seven
`<scenario>/cinder` files from `build/blood` under the same relative paths
in the baseline directory. Save a release build of
[build_tables.w](../buckets/build_tables.w) there as `tables`. On the
updated tree, run the following from the repository root.

```sh
bench=benchmarks/blood
out=build/lanes-run
mkdir -p "$out"
export BASELINE RUNS=12 MS=12 TUNGSTEN_INCREMENTAL=0
bin/tungsten build --strict --release --no-bits
ruby "$bench/build.rb" w llvm blood fma
DIVISORS=1 ruby "$bench/build.rb" w llvm blood fma
ruby "$bench/lanes/edges.rb"
python3 "$bench/memory.py" > "$out/memory.csv"
ruby "$bench/run.rb" > "$out/results.csv"
EQUAL=1 ruby "$bench/run.rb" > "$out/equal.csv"
BALANCED=1 ruby "$bench/run.rb" > "$out/balanced.csv"
DIVISORS=1 ruby "$bench/run.rb" > "$out/divisors.csv"
DIVISORS=1 WORD=1 ruby "$bench/run.rb" > "$out/word.csv"
BALANCED=1 MS=9 EXTRA_SEEDS=15 FILTER='^(div|rem)-512-|^rem-(128|4096)-' \
  ruby "$bench/run.rb" > "$out/seeds.csv"
EQUAL=1 MS=9 EXTRA_SEEDS=15 FILTER='^rem-128-' ruby "$bench/run.rb" > "$out/equal-seeds.csv"
BALANCED=1 MS=25 RUNS=16 FILTER='^(rem|div)-(128|192|256|384|512|768|1024|4096|16384)-' \
  ruby "$bench/run.rb" > "$out/followup.csv"
BALANCED=1 BASELINE_LLVM=1 MS=20 RUNS=15 FILTER='^(rem|div)-(128|256|512|1024|4096|16384)-' \
  ruby "$bench/run.rb" > "$out/backends.csv"
EQUAL=1 MS=23 RUNS=16 FILTER='^rem-(128|512|4096)-' ruby "$bench/run.rb" > "$out/equal-followup.csv"
MS=18 RUNS=16 FILTER='^(add-1024-1024|sub-1024-1024|mul-(1024-1024|1280-1280)|square-128-128|shl-4096-4096|xor-(1024-1024|4096-4096|65536-65536)|map|render)$' \
  ruby "$bench/run.rb" > "$out/controls-extra.csv"
python3 "$bench/native/cpu.py" > "$out/cpu.csv"
ruby "$bench/compare.rb" "$out" > "$out/MEASUREMENTS.md"
ruby "$bench/lanes/render.rb" > "$out/render.csv"
ruby "$bench/lanes/tables.rb" > "$out/build-all.csv"
ruby "$bench/native/controls.rb" > "$out/controls.csv"
PERMUTED=1 ruby "$bench/native/controls.rb" > "$out/permuted.csv"
COLLIDING=1 ruby "$bench/native/controls.rb" > "$out/colliding.csv"
ALIASED=1 ruby "$bench/native/controls.rb" > "$out/aliased.csv"
ALIASES=128 ruby "$bench/native/controls.rb" > "$out/alias128.csv"
ALIASES=1024 ruby "$bench/native/controls.rb" > "$out/alias1024.csv"
SCATTERED=1 ruby "$bench/native/controls.rb" > "$out/scattered.csv"
```

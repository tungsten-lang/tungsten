# Tungsten vs Blood on Apple M3 Max

**[ARM64 caller checks and cache measurements](armgate/README.md)** ·
**[Register allocation and short appends](armkeep/README.md)** ·
**[ARM64 paths](armpath/README.md)** ·
**[Frontend reuse, BigInt division, ARM64 loops and Myaku’s scheduler](armfront/README.md)** ·
**[Dependency-aware Cinder builds, ARM64 joins, cold increments and the linked code for every gap](armreuse/README.md)** ·
**[Cinder machine IR, BigInt division, reusable buffers and build costs](armmir/README.md)** ·
**[Short powers, decimal rendering, cache hits, word products and code placement](armnext/README.md)** ·
**[Tungsten and Cinder compared with Clang, LLVM, Blood, Rust and Go](armnext/ARCHITECTURE.md)** ·
**[Cinder shrink-wrapping, method returns, increments and arithmetic dispatch](armwrap/README.md)** ·
**[Cinder and Clang assembly, vector reductions, BigInt paths and loop layout](armgaps/README.md)** ·
**[BigInt squares, cold increments, uneven XORs, long shifts and code placement](limbpaths/README.md)** ·
**[Repeated BigInt increments, short shifts and byte-buffer reductions](byteshift/README.md)** ·
**[Uneven XOR widths, cold increments and the byte-array sieve](oddwidths/README.md)** ·
**[Clang arithmetic, decimal scratch space and Cinder sparse switch layout](codeplace/README.md)** ·
**[1,600-bit addition, counted increments, dispatch and sparse switch placement](addloops/README.md)** ·
**[CPU-specific loop alignment, BigInt squares, wide XOR and addition](loopgrid/README.md)** ·
**[Small BigInt products, XOR and Clang loop placement](smallwords/README.md)** ·
**[Five regression fixes and a controlled code alignment experiment](placement/README.md)** ·
**[Every margin against Blood, loop reductions and Ruby array views](margins/README.md)** ·
**[Small products, sparse switches and storage lifetimes against Blood dev](lifetimes/README.md)** ·
**[Clang shifts, cyclic reads, sparse switches and literal writes](clang6/README.md)** ·
**[Lessons from Blood after v0.0.22](clang6/UPSTREAM.md)** ·
**[1,024-bit decimal parsing and left shift through Clang](wide1024/README.md)** ·
**[256-bit decimal parsing, addition and subtraction](shortparse/README.md)** ·
**[Decimal parsing, cyclic reads, sparse switches, the sieve, buffer growth and shifts](edges/README.md)** ·
**[Single-class dispatch, one-byte appends and arithmetic](primary/README.md)** ·
**[Polymorphic calls, literal appends, loop constants and BigInt fixes](pic/README.md)** ·
**[Known callbacks, raw fields and guarded loop hoisting](specialize/README.md)** ·
**[Hash construction and wide arithmetic](dispatch/README.md)** ·
**[Blood and Tungsten calls, caches and control flow](dispatch/PRIMITIVES.md)** ·
[Remainder, wide XOR, integer rendering and table construction](lanes/README.md) ·
[Short quotient corrections and crowded integer lookups](buckets/README.md) ·
[Squares, left shifts, hash aliases and remainders](probing/README.md) ·
[1,024-bit addition, colliding lookups and division](hotpath/README.md) ·
[Irregular tables, word division and 1,024-bit multiplication](probes/README.md) ·
[Integer hash loops, regional registers and short division](regions/README.md) ·
[Cinder call loops, scheduling and BigInt results](allocated/README.md) ·
[Earlier loop, hash and BigInt benchmarks](tuned/README.md) ·
[Indexed loops, ownership and dot products](optimized/README.md) ·
[Earlier ARM64 analysis](native/README.md) ·
[Blood layouts, ownership and parallelism](native/BLOOD.md) ·
[First rerun after the ownership fix](after/README.md)
The original measurements and recommendations below describe the baseline.

**Tungsten's biggest opportunity is reclaiming short-lived BigInts.** In a
controlled 1,024-bit addition loop, returning each dead result to Tungsten's
existing recycler reduced peak memory from 156 MiB to 2.5 MiB and time from
73 to 23 ns per addition. Blood took 34 ns. This is a diagnostic change to the
benchmark only. Ordinary Tungsten programs still pay the higher cost in this loop.

Tungsten with Cinder led on growing Fibonacci and factorial, large balanced
products, wide division and decimal output. Blood led on small operands,
shifts, XOR, narrow quotients, map hits and string operations. On some loops
changing Tungsten's backend altered the result as much as changing language.

[All 136 comparisons and memory measurements](MEASUREMENTS.md) ·
[How to reproduce](#reproduce) · [Blood source](https://github.com/anomalyco/blood/tree/v0.0.22)

![Speed factors by operand width, with T for Tungsten and B for Blood](bigint.svg)

## What to try first

### 1. Track ownership across both arms of BigInt dispatch

The arithmetic loops select one of four inputs, compute a result, add its low
24 bits to a machine integer, and discard it. The 1,024-bit read-only control
takes 5.05 ns on Cinder versus 0.90 ns on Blood. That explains only a small
part of the 57.0 vs 28.7 ns addition difference in the main run.

In the emitted Tungsten IR, the tag guard branches to `__w_bigint_plus_src`
or `w_add`. Both write a shared result slot. The loop reads that value via
`__w_cast_i64_fast` and reaches the back edge without releasing it. The Clang
and Cinder builds both showed rising peak memory. Blood reported one allocation
per addition and kept peak memory flat. Its [BigInt addition](https://github.com/anomalyco/blood/blob/v0.0.22/std/bigint.blood#L94-L124)
allocates a new vector. This distinction between **allocation count and
retained memory** matters for the proposed fix.

The [separate memory experiment](memory.py) used its own dense operands,
balanced program order and eight samples per cell. The modified binary uses
`w_bigint_release_dead_raw` after observing a fresh result, following the
[existing native benchmark](../big_math/tungsten/native_lane.w#L64-L96).

| 500,000 operations at 1,024 bits | Cinder | Cinder with release | Blood |
|---|---:|---:|---:|
| Add, ns/op | 73.3 | 22.6 | 33.9 |
| XOR, ns/op | 56.8 | 24.3 | 26.3 |
| Multiply, ns/op | 393.9 | 322.1 | 310.9 |
| Add, peak MiB | 156.4 | 2.5 | 1.8 |

Start with [operator lowering](../../compiler/lib/lowering/ops.w#L3279)
and the [integer temporary pass](../../compiler/lib/ownership.w#L1515).
The arithmetic allowlist includes `w_add` but omits the typed source entry.
Inspect both the producer and the merged result's last reader. Test aliasing
(`x + 0`), a result retained in a collection, redefined operators, exceptions
and inline integer results before enabling any new automatic release.
Unconditional manual releases are unsafe for general operands. Use a bounded
memory check in addition to result parity. The control shows the potential
gain for these fixtures only.

### 2. Revisit the multiplication cutoff and single-word quotient case

* **The balanced product crossover is visible at 24 to 25 limbs.** At 1,536
  bits Cinder took 596 ns and Blood 540 ns. At 1,600 bits Cinder fell to
  345 ns and Blood took 564 ns. Cinder won all twelve rounds at every measured
  balanced width from there through 65,536 bits. At 4,096 bits it led by
  2.06×. Blood was 2.79× faster when the other factor was only 63 bits.
  [Tungsten's dispatcher](../../core/runtime/bigint_rt.w#L2370)
  uses schoolbook through 24 limbs, then stack scratch for equal sizes up to
  64. [Blood's threshold](https://github.com/anomalyco/blood/blob/v0.0.22/std/bigint.blood#L23-L31)
  is 20, subject to [shape checks](https://github.com/anomalyco/blood/blob/v0.0.22/std/bigint/arith.blood#L160-L213).
  Benchmark both algorithms on the **same** 16–25 limb inputs before changing
  the cutoff. Squaring needs its own tuning. Blood's square jumped from 223
  to 355 ns at 19 to 20 limbs, while Tungsten went from 197 to 208 ns.
* **Keep the division cache, and measure misses.** The [two-entry reciprocal
  cache](../../core/runtime/bigint_div_fft_gmp.w#L3177) can reward a fixed
  divisor. With otherwise identical indexing, Cinder's lead for 4,096 ÷
  2,048 bits was 4.29× with four copies of one divisor and 2.54× cycling
  through four different divisors. At 16,384 ÷ 8,192 bits those factors were
  7.18× and 4.07×. Cache reuse accounts for part of the lead.
* **When the quotient fits in a limb, try Blood's strategy.** For 4,096 ÷
  4,064 bits, Blood took 116 ns for the quotient and 114 ns for the remainder.
  Cinder took 212 and 353 ns, Clang 117 and 209 ns. Blood's
  [single-quotient-limb path](https://github.com/anomalyco/blood/blob/v0.0.22/std/bigint/arith.blood#L369-L440)
  normalizes the top words in registers and avoids fully normalizing the
  divisor. Test that path ahead of [general division](../../core/runtime/bigint_div_fft_gmp.w#L3366),
  with quotient correction, signed rounding and exact-division tests.
* **Keep Tungsten's wide conversion algorithms.** Blood reads decimal input
  [16 digits at a time](https://github.com/anomalyco/blood/blob/v0.0.22/std/bigint.blood#L409-L438)
  and [formats in groups of 18](https://github.com/anomalyco/blood/blob/v0.0.22/std/bigint.blood#L733-L756).
  Tungsten already has an [eight-digit reader and recursive parsing](../../core/runtime/bigint_rt.w#L4132)
  and a [scaled remainder tree](../../core/runtime/bigint_div_fft_gmp.w#L3417).
  Blood led 3.54× at 256-bit parsing. At 65,536 bits Cinder led 3.95× on
  parsing and 13.10× on formatting. Profile dispatch and allocation for small
  decimal inputs separately.

The growing loops give useful context. Computing Fibonacci(100,000) by repeated
addition took 21.57 vs 51.70 ms and computing 9,000! by repeated multiplication
took 3.10 vs 6.48 ms, Cinder then Blood. Both complete values matched Ruby.
These loops have different lifetimes and operand sizes from isolated arithmetic.
Blood explicitly constructs a BigInt from each factorial multiplier. Its counter
recorded 17,999 heap allocations. Tungsten accepts an inline word directly.

### 3. Separate collection access from backend optimization

| Median milliseconds for the entire loop | Cinder | Clang | Blood |
|---|---:|---:|---:|
| String byte sum, 40,960,000 bytes | 242.35 | 142.39 | 2.98 |
| Same sum over pre-extracted bytes | 17.30 | 2.97 | 2.97 |
| Typed array scan, 98,304,000 elements | 75.76 | 11.10 | 11.05 |
| Random array reads, 15 million | 23.31 | 18.59 | 22.79 |
| Integer map hits, 2 million | 18.75 | 23.11 | 5.00 |
| Decimal render and first byte, 800,000 integers | 20.93 | 19.03 | 4.94 |
| Dot product, 20,480,000 terms | 23.02 | 21.80 | 23.00 |

Tungsten emits [`w_fast_byte_at`](../../core/runtime/objects.w#L2442) per
ordinary string read. It handles storage modes, negative indices, bounds and
fallback dispatch. Blood exposes [a byte intrinsic](https://github.com/anomalyco/blood/blob/v0.0.22/std/text.blood#L28).
Investigate hoisting storage resolution and range checks out of proven linear
loops. A typed byte slice is especially useful for parsers. Tungsten's internal
[`w_string_bytes_view`](../../core/runtime/strings.w#L2319) actually **copies**
into a byte array. Blood borrows a slice. Both setup costs are excluded here.
The typed-byte and array scan results isolate a second opportunity in Cinder.
Compare reduction vectorization and invariant loads with Clang before changing
the array representation.

Blood's [generic map lookup](https://github.com/anomalyco/blood/blob/v0.0.22/std/map.blood#L444-L471)
tests 16 control bytes at once and checks the first candidate inline.
Tungsten's generated IR for `total += h[key]` goes through
[`w_index_raw_i64`](../../core/runtime/arrays.w#L1809), which tries an array
path first. Try targeting the [existing first-probe hash path](../../core/runtime/hash_rt.w#L231)
for a proven Hash receiver before redesigning the table. Retest misses,
string keys and mixed keys. This workload covers only successful integer hits.

### 4. Give developers visibility into generated work

The typed floating-point recurrence initially favored Cinder 1.76×. Tungsten
emitted `llvm.fmuladd.f64`. Blood's [ordinary multiply and add round separately](https://github.com/anomalyco/blood/blob/v0.0.22/std/math.blood#L301-L316).
With explicit `std.f64.fma` in Blood, medians were **21.59 vs 21.54 ms**.
The scaled integer checksums agree. This does not establish bitwise identical
floating-point results. In Tungsten, using `.to_f()` in the loop instead of a
machine cast took 184.76 ms, and the IR contained a cached method call and
a boxed addition. A diagnostic identifying the call and showing the typed
alternative would help without changing dynamic method semantics.

Two Blood features worth borrowing are [per-thread allocation and copy
counters](https://github.com/anomalyco/blood/blob/v0.0.22/std/perf.blood#L9-L24)
and [testable resource budgets](https://github.com/anomalyco/blood/blob/v0.0.22/docs/guide/perf.md#budgets-and-overflow).
For Tungsten, report allocations, recycler hits and live bytes alongside
timings. A second useful idea is Blood's explicit [wide multiply and
carry operations](https://github.com/anomalyco/blood/blob/v0.0.22/std/bits.blood#L78-L127).
Verify the emitted carry chains against Tungsten's tuned limb code before
considering these as public, portable numeric primitives.

## What was measured

I ran one benchmark process at a time on 24 December 2026 on a shared Apple
M3 Max with 64 GiB RAM, macOS arm64 (Darwin 27.3.0). CPU affinity, clock speed,
temperature and background load were uncontrolled. Treat small differences and
wide interquartile ranges cautiously. This measures hot loops on this machine,
excluding compilation and process startup. It says little about other CPUs,
concurrent programs or end-to-end applications.

* **Tungsten** `dd8801f710f14e2a7b0f2f858ed2a2a0579fdc90` from a clean local
  clone. The strict compiler build verified stage 1 and stage 2 LLVM IR identity.
  Both benchmark binaries used `--release`. The default [backend selection](../../compiler/lib/driver/link.w#L324)
  here is Cinder. Its build log reported `-O3 math=precise no-debug lto=thin`.
  The second build selected Homebrew Clang 23.1.7 for program and runtime.
  With the native runtime the [driver](../../compiler/lib/driver/link.w#L459)
  uses an object archive on the Clang path. The two backends have different link
  strategies. No manual frees, compiler changes or GC overrides in the primary comparison.
* **Blood** [v0.0.22](https://github.com/anomalyco/blood/releases/tag/v0.0.22),
  [source at 0d07ddcf](https://github.com/anomalyco/blood/tree/0d07ddcf89721ce27cff19f8a346029fc0f28937).
  I used the matching official Apple Silicon binary and bundled standard library,
  verified against the GitHub release asset SHA-256. It reported `blood 0.0.22
  (#609f4152, store vintage #97d9c993)`. Built with `--release --opt 3 --lto full`.
  The benchmark functions use `@overflow(wrap)` to match Tungsten machine arithmetic.
  Blood library routines keep their own overflow policies. The workloads use
  nonnegative values, mostly `i64` in Tungsten and `u64` in Blood, with signed
  remainder in both. Upper bounds keep both representations in range.
* **Timing** uses the programs' own monotonic clocks. The driver calibrates each
  BigInt case toward 15 ms on the fastest binary, caps work and temporary memory,
  and uses the same iteration count for all three. After warmup, each round
  shuffles the cases and runs one fresh process per binary per case. Twelve
  rounds cover every order twice. A separate 12-round follow-up measured
  22 through 31 limbs for multiplication and the explicit FMA control using
  the same harness. The table reports median times and the median of paired
  speed ratios, which can differ from dividing the two medians.
  The heat map marks factors under 1.10 as close for readability. This is a
  display convention. No significance test was applied.
* **Inputs and checks** use four seeded, dense positive integers per width and
  an odd right operand. Exact widths and leading bits ensure positive differences.
  Setup, input parsing and final I/O are outside the timers except for explicitly
  timed conversion workloads. For each matrix row, all four full results from each
  binary must match Ruby Integer before calibration. Each timing also checks the
  sum of low 24 bits, or length plus first byte for decimal output. The `read`
  control keeps indexing and observation only. Times include this overhead.
  The loops for Fibonacci, factorial and increment compare the complete integer
  with Ruby after timing. Other cases require identical checksums across all runs
  and implementations, with extra expectations for the sieve, byte sums,
  recursion and append length. The main and division CSV checksums are reduced modulo 1,000,000,007
  only after verification. Negative integers, sparse operands, parsing errors,
  changing input distributions and arithmetic beyond 65,536-bit inputs are
  outside the matrix.
* **Workload key** for [all timings](MEASUREMENTS.md). `lcg` is a masked multiply-add,
  `bits` shifts and XOR, `idiv` a dependent signed remainder by 1,000,000,007.
  `float` and `float_method` use the same recurrence with a cast or method on
  Tungsten, and the same conversion on Blood. In `float_fma`, Blood explicitly
  fuses the multiply and add, and Tungsten uses its original typed recurrence.
  `dot` changes one element per 4,096-element dot product.
  `scan` sums 65,536 XOR-adjusted values per pass,
  `gather` and `update` use pseudo-random indices over 65,536 elements, and
  `map` probes a prebuilt 4,096-key integer map (hits only). `bytes` and `buffer`
  sum an 8 KiB ASCII string 5,000 times via indexing or a pre-extracted byte buffer.
  `render` converts small integers to decimal and reads length and first byte.
  `append` grows a buffer by ten ASCII bytes per step. `recursion` is
  unmemoized Fibonacci. `sieve` includes allocation and counts primes below n.
  `collatz` totals steps for 1 through n. See the [Tungsten](kernels.w) and
  [Blood](kernels.blood) source for each loop.

## Reproduce

Run from the Tungsten root with a current compiler and Cinder built. Here the
compiler was built in a clean clone under `build/blood/tungsten`. Set
`TUNGSTEN` to the absolute path of that checkout's `bin/tungsten` or omit it
to use the checkout executing the scripts. The following is for a fresh
benchmark directory on Apple Silicon. An existing Blood installation can be
selected by setting `BLOOD` to its absolute executable path.

```sh
mkdir -p build/blood/toolchain
git clone --depth 1 --branch v0.0.22 https://github.com/anomalyco/blood.git build/blood/src
curl -fL https://github.com/anomalyco/blood/releases/download/v0.0.22/blood-0.0.22-macos-arm64.tar.gz -o build/blood/blood.tar.gz
echo 'c25990eff1787df0a1be04a66173f5f46c32d0c9c90766ec3b28a70d6f17d5c4  build/blood/blood.tar.gz' | shasum -a 256 -c - &&
  tar -xzf build/blood/blood.tar.gz -C build/blood/toolchain
ruby benchmarks/blood/build.rb
python3 benchmarks/blood/memory.py > build/blood/memory.csv
ruby benchmarks/blood/run.rb > build/blood/results.csv
DIVISORS=1 ruby benchmarks/blood/build.rb
DIVISORS=1 ruby benchmarks/blood/run.rb > build/blood/divisors.csv
ruby benchmarks/blood/summarize.rb build/blood > build/blood/MEASUREMENTS.md
ruby benchmarks/blood/chart.rb build/blood > build/blood/bigint.svg
```

`FILTER='^mul-' RUNS=6 MS=5 ruby benchmarks/blood/run.rb` runs just multiplication
with shorter sampling. Use the full default run for the chart. The Ruby builder
expands the same [operation list](build.rb) into straight-line loops so dispatch
is outside the matrix timers. Generated sources and executables stay in
`build/blood`. Raw data from this run are [main](results.csv),
[division control](divisors.csv) and [memory](memory.csv).

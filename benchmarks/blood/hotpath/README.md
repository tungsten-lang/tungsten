# 1,024-bit addition, integer lookups and division on Apple M3 Max

Cinder took **8.36 ns** per 1,024-bit addition in the longer
[paired run](followup.csv), down from 10.03 ns. It also passed Blood
on the [low-bit collision test](colliding.csv), completing two million hits in
**3.04 ms** against Blood’s 3.76 ms.
Keys that still alias after shifting remain more expensive for Tungsten.

With a 63-bit divisor and 1,024-bit dividend the [longer checks](div-recheck.csv)
measured 54.23 → 42.00 ns for division and 26.01 → 17.64 ns for remainder.
Clang still led in both. Cinder finished ahead of Clang for both
operations at 4,096 by 2,048 bits.

[All timings](MEASUREMENTS.md) · [Linked ARM64 code](assembly.txt) ·
[16-limb kernels](limbs.txt) · [Reproduction](#reproducing-the-run)

Each row compares release binaries on the same inputs within a round.
Time columns are medians. Speedups are medians of the per-round ratios.
Compare times within one table, as absolute times moved between runs.
Clang here compiles Tungsten's source and runtime. The earlier Cinder column
uses the working tree saved immediately before these changes, including
the [previous optimizations](../probes/README.md).

## Addition

| Case, ns per operation | Earlier Cinder | New Cinder | Clang | Blood | Earlier / new |
|---|---:|---:|---:|---:|---:|
| Add 256 | 8.37 | 7.91 | 6.94 | 14.05 | 1.06× |
| Add 1,024 | 10.03 | 8.36 | 7.80 | 20.22 | 1.20× |
| Subtract 1,024 | 10.60 | 10.63 | 8.88 | 20.18 | 1.00× |
| Multiply 1,024 | 88.47 | 88.29 | 80.78 | 175.84 | 1.01× |
| Multiply 1,280 | 140.98 | 140.18 | 133.57 | 284.33 | 1.01× |

The [earlier run](previous.csv) recorded 9.76 → 10.88 ns. The
[saved binaries](reproduce.csv) reproduced the slowdown at 9.61 → 10.68 ns.
An intervening rebuild of the working tree measured 9.89 ns in that run.
The clean [merge base](base.csv) at `105fd55c9` was already much slower
(40.98 ns). The recent loss was between two optimized builds.

The [layout check](addition.csv) holds arguments and operands fixed and
varies environment padding across eight sizes. Each sample does a million
additions. Medians were 9.77 ns before the original slowdown,
10.06 ns just before this patch and **8.39 ns** after it.
The new build won 96/96 comparisons with the older fast binary
and 96/96 with the immediate baseline. Padding perturbs process
layout, leaving linked instruction addresses fixed.

[Typed addition](../../../core/numeric/big_int.w) now applies the sign bits
of both views with masks and tests fixed widths directly. The
[16-limb function](../../../core/numeric/big_int/limb_kernels.w) takes
the three tagged values. Paired loads and stores include the header
offset. The final carry and signed length are written in the same function,
including a zero carry when recycling a buffer. The allocation-to-branch
sequence shrank from 17 instructions to five. Cinder and Clang emitted
identical machine words for the entire 48-instruction addition and
42-instruction subtraction kernels. The remaining gap includes caller and
allocation overhead.

The [multiplication layout control](layout.csv) measured
88.20 → 88.04 ns at 1,024 bits. No multiplication cutoffs changed.

The 128-bit square was more sensitive to this build. The primary run measured 7.27 → 7.53 ns.
The longer repeat measured 7.25 → 7.54 ns. The linked typed multiplication
function and both small allocation helpers had matching instructions
after resolving relocated addresses. The typed left shift and its
BigInt runtime function matched too. The 4,096-bit shift took
20.03 → 20.47 ns in the repeat, while the 1,024-bit shift was stable.
Layout remains a possible cause. The small loss on 16,384 by 8,192
division in the primary run did not recur in the longer run.

## Integer lookups

[The driver](../native/controls.rb) builds 4,096 entries before starting
the timer. The mixed stream misses about half the time. All scenarios
share the same value stream. The [earlier control](previous_hits.csv)
also measured the original low-bit collision case. The second series
repeats on the same binaries and includes a table with one extra
unqueried key.

| Case, ms for 2M lookups | Earlier Cinder | New Cinder | Clang | Blood | Earlier / new |
|---|---:|---:|---:|---:|---:|
| Regular hits | 2.65 | 2.63 | 17.42 | 3.77 | 1.01× |
| Regular mixed | 2.64 | 2.65 | 25.25 | 16.12 | 0.98× |
| Permuted hits | 2.91 | 2.89 | 17.56 | 3.81 | 1.00× |
| Permuted mixed | 2.93 | 2.90 | 25.48 | 15.77 | 1.01× |
| Colliding hits | 6.42 | 3.04 | 18.01 | 3.76 | 2.11× |
| Colliding mixed | 6.63 | 3.04 | 25.62 | 15.90 | 2.20× |
| Extra alias, hits | 6.39 | 6.39 | 18.04 | 3.78 | 1.00× |
| Extra alias, mixed | 6.62 | 6.67 | 25.73 | 16.15 | 0.99× |
| Squared keys, hits | 7.88 | 7.88 | 19.90 | 5.12 | 1.00× |
| Squared keys, mixed | 8.20 | 8.22 | 27.06 | 18.43 | 1.00× |

[Blood's Map.seek](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/std/map.blood#L375-L404)
mixes the key with a multiply and rotate, checks 16 aligned tag bytes with
NEON and defers overflow to a separate function. Tungsten's prior Cinder
loop needed two dependent multiplies with shifts and XORs, a control-byte
load and a search for the first matching tag or empty slot. These keys
collide in the low bits even though their full hashes spread out.

For keys `8193 + 16384*j` inserted in Gray-code order, the low 14 bits
are identical. At the first collision, [WHash](../../../core/runtime/hash_rt.w)
finds the common suffix of the current integer keys. It retries the
16-bit row directory once using the next bits. Only a collision-free
prefix can publish a shift. The directory still fits in unused value
capacity, and the shift occupies a spare header byte. The C layout check
confirmed byte offset 11 and a 40-byte header. No extra allocation is
needed. A second collision, deletion or noninteger key revokes the shift.

[Cinder](../../../bits/tungsten-cinder/lib/ll_a64_indexed.w) checks the
shift once when the regular and unshifted paths do not apply. The loop
checks the entire key before accepting a row. The linked regular, unshifted
and grouped loops match their earlier instruction sequences after branch
targets are normalized. The shifted loop adds one shift to the direct
loop. It has 26 static instructions versus 50 in the grouped version,
which includes conditional retries.

| Construction, ns/key | Permuted before | Permuted after | Colliding before | Colliding after |
|---|---:|---:|---:|---:|
| [Series 1](construction.csv) | 32.03 | 33.73 | 30.91 | 33.16 |
| [Series 2](construction-recheck.csv) | 31.98 | 33.69 | 31.24 | 33.25 |

[Construction](../probes/construction.w) includes 128 tables per
sample. With the first series' medians a 4,096-row colliding table needs
roughly 5,500 hits to recover its additional build cost. This estimate
depends on table shape and occupancy.

The [extra alias](aliased-recheck.csv) leaves the timed query stream
unchanged but invalidates the shifted directory. It isolates the remaining
grouped-probe cost. The [square-key control](scattered.csv) also changes
the query arithmetic, triggering a boxing check that prevents whole-loop
specialization. Blood still leads on hits in both cases. Check the
[regular](controls-recheck.csv), [permuted](permuted-recheck.csv),
[colliding](colliding-recheck.csv) and [square-key](scattered-recheck.csv)
repeat runs for variation.

## Division and remainder

These [16-round checks](div-recheck.csv) span a one-word divisor, a
divisor 32 bits shorter than the dividend and a half-width divisor.

| Case, ns per operation | Earlier Cinder | New Cinder | Clang | Blood | Earlier / new |
|---|---:|---:|---:|---:|---:|
| 1,024 ÷ 63 | 54.23 | 42.00 | 38.32 | 62.43 | 1.29× |
| 1,024 % 63 | 26.01 | 17.64 | 15.28 | 52.82 | 1.47× |
| 1,024 ÷ 992 | 10.25 | 9.01 | 7.58 | 30.54 | 1.14× |
| 1,024 % 992 | 20.75 | 19.90 | 17.11 | 27.26 | 1.05× |
| 1,024 ÷ 512 | 96.98 | 93.90 | 85.09 | 157.61 | 1.04× |
| 1,024 % 512 | 114.96 | 104.32 | 91.17 | 153.42 | 1.10× |
| 4,096 ÷ 63 | 175.50 | 160.05 | 157.13 | 281.83 | 1.09× |
| 4,096 % 63 | 59.21 | 52.27 | 50.24 | 266.57 | 1.13× |
| 4,096 ÷ 4,064 | 7.27 | 5.61 | 4.43 | 83.63 | 1.30× |
| 4,096 % 4,064 | 36.59 | 35.90 | 32.56 | 81.19 | 1.01× |
| 4,096 ÷ 2,048 | 291.69 | 285.54 | 300.50 | 1,510.84 | 1.02× |
| 4,096 % 2,048 | 528.81 | 513.14 | 526.57 | 1,505.82 | 1.02× |

### Which gains carry across backends?

The [five-program control](backends.csv) uses Clang 23.1.7 to compile
both the earlier and updated Tungsten sources. This separates changes
that benefit both backends from Cinder's relative gains. Cinder took less
time than before on 17/18 division and remainder shapes. The
paired Clang / Cinder ratio improved on 10/18. A ratio above one in
the last two columns means Cinder ran faster than Clang. See
[all five timings](MEASUREMENTS.md#both-backends-before-and-after) for
each operation.

| 15 rounds, median of case ratios | Cinder speedup | Clang speedup | Clang / Cinder before | Clang / Cinder after |
|---|---:|---:|---:|---:|
| One word, division | 1.10× | 1.04× | 0.93× | 0.98× |
| One word, remainder | 1.13× | 1.07× | 0.92× | 0.97× |
| 32 bits shorter, division | 1.23× | 1.12× | 0.76× | 0.81× |
| 32 bits shorter, remainder | 1.03× | 1.03× | 0.92× | 0.91× |
| Half width, division | 1.00× | 1.02× | 0.98× | 0.98× |
| Half width, remainder | 1.04× | 1.03× | 0.98× | 0.98× |

Each cell summarizes 1,024-, 4,096- and 16,384-bit dividends. The
median speedup and the two median backend ratios are computed separately.
The clearest relative improvements were word divisors and equal-limb
quotients. For a 1,024-bit dividend and 63-bit divisor, Cinder's median
time above Clang fell from about 25% to 9% for division and from 32% to
15% for remainder. Equal-limb remainder and half-width division showed
little relative change. The 16,384 by 8,192 division result varied by
less than 1% in the five-program run.

### What changed

* **Equal limb counts.** The [runtime](../../../core/runtime/bigint_div_fft_gmp.w)
  loads the top two limbs of each operand, performs unsigned division
  and corrects the estimate. A lower bound on the residual proves when
  the omitted low limbs cannot change the result. The caller can then
  apply the sign and return a tagged quotient. The general path handles
  smaller leading words and uncertain estimates. A two-limb remainder
  can now be returned without first creating a temporary BigInt.
* **Call overhead.** Previously Cinder spilled three arguments, built
  a frame and called the estimator. [Cinder's ARM64 emitter](../../../bits/tungsten-cinder/lib/ll_a64.w)
  keeps independent masks and offsets in the incoming registers and
  materializes trailing constants there. The wrapper now matches Clang's
  six instructions, down from 20. The typed caller still restores nine
  saved registers with individual loads. Clang uses paired restores.
* **One-word divisors.** Typed division and remainder reuse the
  thread-local workspace. The reciprocal and its powers share one
  cache-slot search. Misses still use the existing CPU-specific folding
  thresholds. Powers of two keep their separate path.
* **Half-width divisors.** The common positive path uses stack slots for
  results. Cached reciprocal reduction writes the final remainder directly
  into an exact-width buffer and retains the extra high word separately.
  If the correction limit is reached the runtime releases the buffer and
  retries through general division.

In the [isolated wrapper experiment](forward.csv), `old_ns` already
includes the runtime changes. Only Cinder changed. Both versions compiled
the same LLVM IR. The final executable matched the trial byte for byte.
Quotient speedups ranged from 1.06× to 1.10× across five widths. The
128-by-96-bit remainder took about 6% longer than in the intermediate
build, while still beating the original baseline.

| 12 rounds, Cinder vs earlier Cinder | Faster cases | Median speedup | Faster than Clang | Faster than Blood |
|---|---:|---:|---:|---:|
| 32 bits shorter, division | 14/14 | 1.14× | 0/14 | 14/14 |
| 32 bits shorter, remainder | 14/14 | 1.04× | 0/14 | 14/14 |
| One word, fixed and cycling, division | 24/24 | 1.09× | 5/24 | 22/24 |
| One word, fixed and cycling, remainder | 24/24 | 1.19× | 2/24 | 24/24 |
| Half width, fixed and cycling, division | 6/8 | 1.01× | 2/8 | 8/8 |
| Half width, fixed and cycling, remainder | 5/8 | 1.01× | 2/8 | 8/8 |

Counts include small differences. A few percent in one table can
reflect measurement variation. The [one-word follow-up](short.csv)
uses 16 rounds and equal work for fixed and cycling inputs. The two
word cases where Blood still led in the 12-round series were division
of 512-bit inputs by rotating 49- and 63-bit divisors.

## Checks and scope

* **Release runs.** Apple M3 Max, macOS 27.3.1, Clang 23.1.7 and
  [Blood v0.0.22](https://github.com/anomalyco/blood/tree/0d07ddcf89721ce27cff19f8a346029fc0f28937)
  with optimization level 3 and full LTO. Clang and Cinder used Tungsten
  `--release`. The primary suite has [120 rows](results.csv), plus
  [28 equal-limb](balanced.csv), [16 fixed and cycling](divisors.csv) and
  [48 one-word](word.csv) rows. Some shapes intentionally repeat. Program
  order rotates in blocks and each BigInt case checks full results before
  timing and checksums during timing. In the 120-case suite, Cinder
  improved on 76/120 and beat Blood on 110/120. Of the 22 division
  and remainder cases, 20/22 were quicker than the baseline. Counting
  small differences can overstate the strength of this result.
* **Controls.** [CPU time](cpu.csv), [peak memory](memory.csv),
  [guarded array updates](guard.csv) and [fractional dot products](fractional.csv)
  are separate checks. The first build showed a slowdown on BigInt
  increment with an unchanged instruction sequence. The final
  [16-round follow-up](followup.csv) measured 0.85 → 0.85 ms
  per 500,000 increments. No increment-specific change was retained.
* **Compiler.** Clean startup HEAD `7a6b03a36`, the clean merge-base
  control, the saved working tree and the final strict build all printed
  `VERIFIED stage 1 .ll == stage 2 .ll`. All 168 Cinder checks passed,
  along with the [wrapper checks](../../../bits/tungsten-cinder/spec/tail_wrapper_fixup_spec.w)
  and the ARM64 scalar driver at O0, O2, O3, alternative costs and
  disabled register promotion. LLVM verified the Linux ARM64 and x86-64
  runtime IR. Native timings and execution were on macOS ARM64 only.
* **Correctness.** Eleven focused specs passed on each native backend.
  Three semantic checks also passed on the Tungsten and Ruby interpreters.
  New cases cover [carry and lifetime](../../../spec/compiler/bigint_addsub_edges_spec.w),
  [mutations and misses](../../../spec/compiler/hash_group_probe_spec.w)
  and [signed division, correction and cache eviction](../../../spec/compiler/bigint_division_paths_spec.w).
  Independent Ruby comparisons covered [600 products and squares](../allocated/boundaries.rb)
  and 12,896 full division and remainder results across
  [equal](../regions/division.rb), [one-word](../probes/word.rb) and
  [half-width](half.rb) divisors. The warmed remainder and 36 cold
  single-word calls measured zero allocations and copies in the test build.

## Reproducing the run

Follow the [Blood setup](../README.md) and use the same harness for both
Tungsten builds. Before changing the source, use the earlier toolchain to
build and save `w`, `llvm`, `divisors/w`, `construction`, `bin/cinder` and
the Cinder lookup controls under an absolute `BASELINE` directory. Preserve
the directory names `controls`, `permuted`, `colliding`, `aliased` and
`scattered`. Each contains a `cinder` executable. Generate the two extra
lookup programs with the current [driver](../native/controls.rb) and
`--generate-only` if needed. Compile the old versions with the old core and
runtime. Run the following from the repository root, one command at a time.

```sh
bench=benchmarks/blood
out=build/blood/rerun
mkdir -p "$out"
export BASELINE RUNS=12 MS=12 TUNGSTEN_INCREMENTAL=0
bin/tungsten build --strict --release --no-bits
CINDER_SYMBOL_MAP="$out/symbols" ruby "$bench/build.rb" w llvm blood fma
DIVISORS=1 ruby "$bench/build.rb" w llvm blood fma
OBJDUMP=llvm-objdump ruby "$bench/native/inspect.rb" build/blood/w "$out/symbols" build/blood/llvm
ruby "$bench/allocated/boundaries.rb"
ruby "$bench/regions/division.rb"
ruby "$bench/probes/word.rb"
ruby "$bench/hotpath/half.rb"
ruby scripts/budgets/check.rb spec/compiler/bigint_division_paths_spec.w
ruby scripts/budgets/check.rb spec/compiler/bigint_shift_remainder_spec.w

ruby "$bench/native/controls.rb" > "$out/controls.csv"
PERMUTED=1 ruby "$bench/native/controls.rb" > "$out/permuted.csv"
COLLIDING=1 ruby "$bench/native/controls.rb" > "$out/colliding.csv"
ALIASED=1 ruby "$bench/native/controls.rb" > "$out/aliased.csv"
SCATTERED=1 ruby "$bench/native/controls.rb" > "$out/scattered.csv"
bin/tungsten --release -o "$out/build-map" "$bench/probes/construction.w"
ruby "$bench/probes/construction.rb" "$BASELINE/construction" "$out/build-map" > "$out/construction.csv"
ruby "$bench/optimized/fractional.rb" > "$out/fractional.csv"
CC=$(bin/commands/toolchain.sh cc) ruby "$bench/tuned/guard.rb" > "$out/guard.csv"
python3 "$bench/memory.py" > "$out/memory.csv"
BALANCED=1 ruby "$bench/run.rb" > "$out/balanced.csv"
DIVISORS=1 ruby "$bench/run.rb" > "$out/divisors.csv"
ruby "$bench/run.rb" > "$out/results.csv"
DIVISORS=1 WORD=1 ruby "$bench/run.rb" > "$out/word.csv"
python3 "$bench/native/cpu.py" > "$out/cpu.csv"

RUNS=16 MS=30 FILTER='^(square-128-128|square-256-256|shl-4096-4096|bytes|div-16384-8192|parse-1024-1024|increment|add-1024-1024|sub-1024-1024|add-256-256|xor-256-256|xor-65536-65536|shl-1024-1024|mul-1024-256|mul-1024-1024|mul-1280-1280|map)$' ruby "$bench/run.rb" > "$out/followup.csv"
DIVISORS=1 WORD=1 RUNS=16 MS=30 FILTER='^div-(512|1024)-(49|63)-(fixed|cycle)$' ruby "$bench/run.rb" > "$out/short.csv"
RUNS=16 MS=25 FILTER='^(div|rem)-(1024|4096)-(63|992|4064|512|2048)$' ruby "$bench/run.rb" > "$out/div-recheck.csv"
BASELINE_LLVM=1 RUNS=15 MS=18 FILTER='^((div|rem)-(1024|4096|16384)-(63|992|4064|16352|512|2048|8192)|add-1024-1024|increment)$' ruby "$bench/run.rb" > "$out/backends.csv"
ruby "$bench/compare.rb" "$out" > "$out/MEASUREMENTS.md"
```

For the optional layout control, supply an older executable as the first
argument to [layout.rb](../regions/layout.rb), followed by `$BASELINE/w` and
`build/blood/w`. Use `OP=add BITS=1024` for addition or `OP=mul BITS=1024`
for multiplication. The [lookup controls](../native/controls.rb) also
accept `--run-only` to repeat the measurements on the same binaries.

# Calls, guarded stores and BigInt arithmetic on Apple M3 Max

[All 136 primary cases](MEASUREMENTS.md) · [Machine code](assembly.txt) ·
[16-limb add and subtract](limbs.txt) · [Previous round](../tuned/README.md)

## Release results

Apple M3 Max, arm64 macOS 27.3.1, 64 GiB. Previous is the saved
Cinder release immediately preceding these changes. Clang 23.1.7 builds
the changed Tungsten code. Blood v0.0.22 at
[`0d07ddc`](https://github.com/anomalyco/blood/tree/0d07ddc) uses release
O3 and full LTO. Entries are medians of 12 interleaved runs on a shared
machine. Speedups use paired previous/current times.

| Workload | Unit | Previous | Cinder | Clang | Blood | Speedup |
|---|---|---:|---:|---:|---:|---:|
| 2M dense hits | ms | 2.56 | 2.59 | 2.81 | 3.68 | 0.99× |
| 500k increments starting at 2⁴⁰⁹⁶ | ms | 2.09 | 0.85 | 1.13 | 11.45 | 2.45× |
| 65,536 × 65,536 product | µs | 43.56 | 43.36 | 43.12 | 200.51 | 0.99× |
| 2M sparse hits | ms | 7.41 | 7.45 | 16.44 | 3.80 | 1.00× |
| 2M mixed lookups | ms | 7.67 | 7.63 | 25.43 | 16.22 | 1.01× |
| 10M indexed read-modify-writes | ms | 8.97 | 8.98 | 9.34 | 11.67 | 1.00× |
| 15M gathers | ms | 13.04 | 13.02 | 13.66 | 16.76 | 1.01× |
| 1,500 XOR scans of 65,536 words | ms | 7.86 | 7.87 | 7.92 | 7.92 | 1.00× |
| 5,000 integral-valued f64 dots | ms | 6.30 | 6.29 | 15.88 | 15.83 | 1.00× |
| 5,000 fractional f64 dots | ms | 15.33 | 15.36 | 15.93 | 15.90 | 1.00× |
| 1,024 by 992 remainder | ns | 31.41 | 31.44 | 30.35 | 27.34 | 0.99× |
| 4,096 by 4,064 remainder | ns | 57.62 | 57.35 | 55.65 | 82.42 | 1.01× |
| Conditional store, per visit | ns | 3.41 | 0.64 | 2.78 | 2.79 | 5.27× |

Across the [main](results.csv) and [divisor](divisors.csv) suites, Cinder
was faster on paired medians than Blood in 120 of 136 cases and Clang in
27. These are unweighted counts, including near ties, in a suite heavy
on BigInts. Only increment improved by over 5% on paired medians in
the primary suite. No case slowed by over 5%. The [hash controls](controls.csv),
[guarded stores](guard.csv),
[fractional dots](fractional.csv), [process CPU](cpu.csv) and
[peak RSS](memory.csv) measurements are separate.

## The three regressions

**Dense hits.** Cinder's function-wide slot ranking gave the loop
counter a stack slot. The old latch loaded it, incremented it, stored
it and loaded it again for the comparison. At O3 a short single-body
loop with calls can now borrow a callee-saved register idle in that loop.
Cinder protects the original occupant once, carries the value through
calls and the back edge, then writes the final value and restores the
occupant on exit. The initial test bypasses all of this on zero trips.
The dense latch now increments and compares x20. The old times ranged from 2.48 to 4.14 ms.
New Cinder ranged from 2.54 to 2.61 ms and won 5 of 12 runs.

A [separate 16M check](cpu.csv) put median kernel time at 31.87 ms
previously and 20.60 ms now. Median process CPU time including startup
was 34.66 and 23.38 ms. The allocator removes the observed spill. The
old binary sometimes ran equally fast in spite of it.

**Increment.** The ownership pass already marked eligible updates with
`w_bigint_loop_add`. Cinder now inlines the positive literal case for
steps 1 through 4,095. The success path checks tags, alignment, seed
aliasing, uniqueness, sign and carry. It writes just the low word.
A miss calls the original helper with all arguments intact. The release
helper skips work when an in-place update has no other intermediates.
An isolated early-release change took about 3.93 ns per update versus
4.19 previously. The inline path accounts for most of the improvement.

**Large multiplication.** The earlier 4% slowdown varied across reruns
of the two saved binaries. Splitting into nine parallel jobs made the
product slower here. The retained change keeps three jobs and reuses
the two dead differences after the join for the Karatsuba middle term.
For 1,024 limbs the scratch request falls from 98,048 to 66,048 bytes.
This is an allocation bound. The per-thread pool can retain a larger
buffer. Squares reuse the same layout. The small balanced split
uses 432 bytes of stack scratch, down from 640. After a full ARM64
block, a two-word tail now goes directly to the two-row multiply-add.
This avoids the general row dispatch in ten-limb leaves.

The [longer recheck](recheck.csv) rotates five executables through 15
rounds. Earlier is the build before the preceding optimization round.
The driver verifies each checksum against Ruby.

| Workload | Earlier | Previous | Cinder | Clang | Blood | Wins vs previous |
|---|---:|---:|---:|---:|---:|---:|
| 12M dense hits, ms | 17.28 | 21.63 | 15.49 | 16.76 | 21.61 | 14/15 |
| 5M increments, ms | 19.62 | 20.97 | 8.41 | 11.16 | 113.55 | 15/15 |
| 65,536 × 65,536 product, µs | 43.13 | 42.68 | 42.87 | 42.20 | 199.67 | 6/15 |

A separate [16-round follow-up](followup.csv) raises the calibration
target to 30 ms for BigInts. These times are ns per operation.

| Operation | Previous | Cinder | Clang | Blood | Wins vs previous |
|---|---:|---:|---:|---:|---:|
| 1,280 × 1,280 | 158.66 | 169.82 | 135.72 | 286.55 | 0/16 |
| 65,536 × 65,536 | 43,578.35 | 43,611.68 | 42,838.11 | 199,702.16 | 9/16 |
| 1,024 ÷ 992 | 39.09 | 38.90 | 33.32 | 30.39 | 11/16 |
| 16,384 ÷ 16,352 | 39.46 | 39.00 | 32.67 | 303.11 | 9/16 |

The 65,536-bit product was effectively tied on both longer checks.
The compact layout saves workspace. These results do not establish a
speedup in elapsed time. Division at 1,024 by 992 was within 1% of
the previous build in both the primary and follow-up runs.

The 1,280-bit product is sensitive to the run conditions. It improved
from 163.81 to 162.01 ns in the main run, then lost all 16 follow-up
pairs by about 7% on median time. A [two-binary check](counts.csv)
interleaved the same counts and operands. At 91,744 products Cinder
took 162.07 versus 163.66 ns previously. At 220,668 it took 160.80
versus 163.10 ns. Including a third count of 200,000, it won 44 of
48 pairs. Iteration count alone does not explain the reversal. Treat
the longer four-binary result as an unresolved risk.

## What the guard measures

The [fixture](../../../bits/tungsten-cinder/spec/fixtures/scalar.ll)
counts down, loads `v = data[i]`, and writes `a + v` only if `v < b`.
There is also a second comparison in the arithmetic. “Per element”
divides elapsed time by 4,194,304 visited words, including skipped
stores. This is a conditional store supplied as IR to both compilers.
The [ordinary indexed update](../kernels.w) always writes its element.

[Lowering](../../../compiler/lib/lowering.w) defaults inline typed
array bounds checks off in release. `TUNGSTEN_BOUNDS_CHECKS=1` can
request checks and [proven indices](../../../compiler/lib/lowering/method_call.w)
skip them. The fixture contains no bounds helper.

Clang and Blood use eight copies of the body, fixed-offset loads and
conditional negation. Both retain branches over the stores. The old
Cinder loop calculated each address, used one branch site and selected
between two arithmetic results. Unrolling it two, four or eight times
alone saved little. Cinder now uses CSEL on the destination address on
M3 Mach-O. On a false predicate it stores into private outgoing argument
space in this call-free loop. The array stays untouched, even when
read-only. There is still one machine store per visit.

The [predictability control](branches.csv) uses the same compiled
objects with different inputs. Values are ns per visited word.

| Store predicate | Previous | Cinder | Clang |
|---|---:|---:|---:|
| never | 0.622 | 0.643 | 0.849 |
| always | 0.620 | 0.636 | 0.847 |
| random | 3.435 | 0.646 | 2.788 |

The biggest benefit comes from unpredictable data. A predictable
branch was slightly cheaper in both constant-input controls.
These timings measure whole loops, without hardware misprediction
or execution port counters.

## Why the sparse benchmark favors Blood

The [control](../native/controls.rb) inserts 4,096 keys of the form
`8193 + 2*j`. Both tables have 8,192 slots. The [key replay](probes.rb)
finds 7–9 keys in each Blood home group with 4,096 distinct group and
fingerprint pairs. All hits can stop at the first candidate. Tungsten
also stops at its first candidate for 4,081 of 4,096 keys. Neither
table needs to traverse a second group on this set.

The [Blood probe](https://github.com/anomalyco/blood/blob/0d07ddc/std/map.blood#L380)
specializes for raw u64 pairs. The linked loop keeps table bases and
the multiplier in registers, uses one multiply and a rotate, and loads
one aligned 16-byte control group. It checks the empty mask only when
no tag matched. It still verifies bounds and the full key.
[Cinder](../../../bits/tungsten-cinder/lib/ll_a64.w) checks a generic
receiver, tries the dense ordinal, mixes the tagged key with two
dependent multiplications and shifts, reloads table fields, matches
tags and empty lanes together, validates the key and unboxes the value.
Both use NEON. The instruction differences and collision counts point
to cost per probe. They do not isolate the cost of each instruction.

The mixed stream reverses the result. Tungsten selects a safe index and
a tagged zero on misses, avoiding the unpredictable hit/miss branch.
A promising next specialization is a loop with a proven stable integer
table. Hoist its invariants and preserve the existing mixed lookup path.

## Where the remainder crossover occurs

The 4,096 by 4,064 result favors Tungsten with either backend.
Blood leads Cinder for every sampled dividend through 1,536 bits.
Cinder leads from 2,048 bits up. With a 1,024-bit dividend the divisor
also matters. Blood wins with 63 and 992 bits, while Cinder wins
with 512 bits. Each pair denotes dividend and divisor widths.

The [width sweep](remainder.csv) computes `a % b` with four dividends
and one fixed odd divisor 32 bits shorter. Both operands have the same
number of 64-bit limbs. The quotient fits in one limb. Each time below
is ns per operation including extraction of the low 24 result bits.

| Dividend bits | Divisor bits | Cinder | Clang | Blood |
|---:|---:|---:|---:|---:|
| 128 | 96 | 43.13 | 27.83 | 17.63 |
| 192 | 160 | 27.04 | 20.34 | 17.04 |
| 256 | 224 | 28.60 | 21.78 | 18.71 |
| 384 | 352 | 28.75 | 24.84 | 19.85 |
| 512 | 480 | 29.01 | 24.44 | 22.04 |
| 768 | 736 | 30.36 | 29.25 | 23.95 |
| 1,024 | 992 | 31.34 | 30.32 | 27.33 |
| 1,280 | 1,248 | 35.78 | 32.81 | 32.57 |
| 1,536 | 1,504 | 38.74 | 35.14 | 35.20 |
| 2,048 | 2,016 | 42.97 | 38.70 | 45.23 |
| 3,072 | 3,040 | 50.33 | 48.49 | 63.21 |
| 4,096 | 4,064 | 57.62 | 55.72 | 81.95 |
| 8,192 | 8,160 | 86.31 | 82.02 | 164.18 |
| 16,384 | 16,352 | 142.47 | 138.57 | 317.03 |

[Tungsten](../../../core/runtime/bigint_div_fft_gmp.w) normalizes only
the leading words and forms a three-by-two quotient estimate with a
two-limb reciprocal. It takes this route from three limbs up.
[Blood](https://github.com/anomalyco/blood/blob/0d07ddc/std/bigint/arith.blood#L373)
starts at two limbs, uses a two-by-one estimate and refines it with
the next divisor limb. Both can correct an overestimate. Both write
a fresh remainder. Blood pays less at small widths, especially the
two-limb case. Fixed setup, including reciprocal calculation, is a
likely contributor. The timings do not separately measure it.

In the [linked loops](assembly.txt), Blood uses 13 instructions per
limb including rebuilding the carry flag and a loop branch. Tungsten's
ARM64 subtract-multiply uses 26 per four limbs, paired loads and stores
and separate carry and borrow chains. This lower per-limb work outweighs
setup for longer operands. The crossover is specific to this operand
shape. A one-word divisor or a half-width divisor uses other paths.

## What the cost model covers

The [profile generator](../../../bits/tungsten-cinder/bench/schedule_profile.rb)
reads checked [offline timings](../tuned/schedule.csv). Cinder scores six
legal schedules each for plain and XOR sums, with single or paired NEON
loads and one, two or four groups of lookahead. It favors lower instruction
count and shorter live ranges within 2% of the fastest measured cost.
The measured M3 Mach-O profile picks one paired load followed by its
consumers. See [configuration](../../../bits/tungsten-cinder/README.md#measuring-arm64-loop-schedules).
This is a throughput model for these kernels. It does not assign
individual hardware ports or run microbenchmarks during a normal build.

## Verification and reproduction

The clean HEAD build and the changed strict build both verified stage 1
and stage 2 LLVM IR equality. The Cinder suite passed 167 checks. Four
standalone backend checks passed. The scalar driver passed at O0, O2
and O3, including read-only skipped stores, negative and zero trips
and a value needed again after a call loop. Sixteen focused Tungsten
specs passed on each of Cinder and Clang. The [boundary check](boundaries.rb)
compared 528 complete products and squares across Cinder, Clang and
Blood with Ruby. All matched. A separate forced-profile
check verified all six XOR schedules for lengths 0 through 1,023.
The 16-limb add and subtract bodies still match Clang at 42 instructions.

Follow the [release procedure](../optimized/README.md#validation-and-reproduction).
Save the preceding release in `$BASELINE` and the still earlier one in
`$PRE_REGRESSION` before replacing executables. The former includes
`w`, `divisors/w`, `controls/cinder` and `bin/cinder`. The latter needs
`w` and `controls/cinder`. They were local development builds without
separate commits. The additional measurements use these commands.

```sh
bench=benchmarks/blood
out="$PWD/build/allocated-report"
mkdir -p "$out"
export CC="$(bin/commands/toolchain.sh cc)"
ruby "$bench/tuned/guard.rb" > "$out/guard.csv"
ruby "$bench/allocated/branches.rb" > "$out/branches.csv"
ruby "$bench/allocated/probes.rb"
ruby "$bench/allocated/boundaries.rb"
ruby "$bench/allocated/counts.rb" > "$out/counts.csv"
REMAINDERS=1 RUNS=12 MS=12 ruby "$bench/run.rb" > "$out/remainder.csv"
ALLOCATED=1 ruby "$bench/tuned/recheck.rb" > "$out/recheck.csv"
RUNS=16 MS=30 FILTER='^(div-1024-992|mul-1280-1280|div-16384-16352|mul-65536-65536|map|increment)$' \
  ruby "$bench/run.rb" > "$out/followup.csv"
```

# Irregular lookups, small products and division on Apple M3 Max

The [original irregular lookup](../regions/README.md#why-the-hash-results-changed)
took nearly twice as long in Cinder as in Blood. In this rerun Cinder
takes **2.89 ms for two million hits**, down from 7.37 ms. Blood takes
3.83 ms. The key detail is that only the **insertion order** was
irregular. The low bits of the keys still identify unique entries.

[All paired timings](MEASUREMENTS.md) · [Linked ARM64 instructions and machine words](assembly.txt) · [Method and checks](#method-and-checks)

## Hash lookups

The [control driver](../native/controls.rb) builds each 4,096-entry
table before starting the clock. Every row uses the same pseudorandom
stream of values. The mixed stream has about half misses. Each timing
is a median of 12 rounds. The ratio is the median of paired ratios.

| Case, ms for 2M lookups | Earlier Cinder | New Cinder | Clang | Blood | Earlier / new |
|---|---:|---:|---:|---:|---:|
| Regular hits | 2.63 | 2.63 | 17.08 | 3.76 | 1.00× |
| Regular mixed | 2.63 | 2.63 | 25.16 | 15.98 | 1.00× |
| Permuted hits | 7.37 | 2.89 | 17.36 | 3.83 | 2.55× |
| Permuted mixed | 7.55 | 2.89 | 25.26 | 15.67 | 2.60× |
| Colliding hits | 7.57 | 6.34 | 17.61 | 3.77 | 1.19× |
| Colliding mixed | 7.75 | 6.59 | 25.35 | 15.62 | 1.17× |

### Where Blood saved time

[Blood's Map.seek](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/std/map.blood#L375-L404)
inlines the common case. It [multiplies and rotates](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/std/map.blood#L78-L87)
the key to choose an aligned group and a seven-bit tag. NEON compares
16 control bytes in one operation. For a hit, the code follows a
32-bit row index and checks the full key. The branch on an empty
match mask is predictable in the all-hit test. The mixed stream often
changes direction at that branch and checks the empty lanes too.

The previous Cinder code already compared 16 lanes. It lost the
regular-stride shortcut as soon as the insertion order changed.
Each probe then repeated receiver and layout checks, loaded pointers,
and ran the two dependent multiplications of SplitMix64. The
[linked loops](assembly.txt) show the extra operations. Clang retained
a call to `w_index_raw_i64` inside its loop. These observations explain
the different paths. The timings do not assign costs to individual
instructions or count branch mispredictions.

### Which path Cinder takes now

* [Regular](controls.csv) keys have the form `8193 + 2*j`, inserted
  in order. Cinder keeps the existing guarded ordinal lookup. Mixed
  lookups had a paired earlier / new ratio of 1.000×.
* [Permuted](permuted.csv) keys have the same domain and values, with
  Gray-code insertion order. Each key has a unique low 13-bit index
  in the 8,192-slot table. [WHash](../../../core/runtime/hash_rt.w)
  records a signed 16-bit row number there. The table grows before
  three-quarters occupancy, so the last quarter of value storage
  holds exactly two bytes per slot at no extra allocation. This works
  for integer-only ARM64 tables of capacity 16 through 32,768. A full
  key comparison rejects a missing key that aliases a live row.
* [Colliding](colliding.csv) keys use `8193 + 16384*j` with the same
  permutation. All their low-bit indices coincide. A collision or
  deletion revokes the directory, and mixed key types also disable
  integer probes. Rebuilding recomputes the proofs. The
  [loop emitter](../../../bits/tungsten-cinder/lib/ll_a64_indexed.w)
  hoists table bases, the capacity mask, and the two mixer constants
  on the NEON path. It retries beyond false tags and full groups,
  including wraparound and tombstones. Blood still wins on hits here.
  Cinder takes less than half Blood's time on the mixed stream.

The optimized loops accept only proven tagged-integer probes without
intervening mutation. If a hit needs general value conversion, Cinder
resumes the current iteration with the original loop variables, before
the lookup. It cannot reuse cached pointers after that conversion.
The [regression spec](../../../spec/compiler/hash_group_probe_spec.w)
covers that restart as well as low-bit aliases, a repeated tag at slot
63, growth and deletion.

### Construction cost

[Building 128 maps per sample](construction.csv) took 28.96 → 32.02 ns
per inserted key for the permutation, and 30.50 → 31.58 ns for the
colliding set. This [separate control](construction.w) includes one
size and one value observation per map. The directory adds writes
on insertion and rebuilding. For the permutation, dividing the
12.5 µs increase per map by the 2.24 ns saved per hit gives a
rough break-even near **5,600 lookups per map**. Write-heavy workloads
may lose time. This estimate applies to this table size and machine.

## Multiplication

| Case, ns per product | Earlier Cinder | New Cinder | Clang | Blood | Earlier / new |
|---|---:|---:|---:|---:|---:|
| 1,024 × 1,024 | 117.53 | 88.10 | 80.40 | 175.35 | 1.34× |
| 1,216 × 1,216 | 139.88 | 135.09 | 127.49 | 237.37 | 1.04× |
| 1,280 × 1,280 | 142.42 | 139.27 | 132.69 | 282.08 | 1.02× |
| 1,344 × 1,344 | 162.82 | 159.46 | 150.27 | 308.84 | 1.02× |
| 1,536 × 1,536 | 191.14 | 188.84 | 180.12 | 401.99 | 1.01× |

A 1,024-bit product has 16 limbs per operand. On this CPU it splits
into two eight-limb halves and normally needs three products. The
[fixed split](../../../core/runtime/bigint_rt.w) skips recursive
dispatch, odd-half handling and partial-block logic. Its full 8×8
kernel initializes directly from the first row, then carries the
remaining rows in registers. A zero difference skips the middle
product. Sign handling and the final carry still use the shared
Karatsuba join. The specialization is limited to macOS ARM64 with the
Apple M3 Max feature. It leaves the other multiplication thresholds
alone.

The [16-round rerun](followup.csv) put the 1,024-bit product at
99.75 → 87.27 ns. It won all 16 pairs, with Clang at 79.61 ns and
Blood at 174.03 ns. The earlier build varied considerably between
runs, so the 1.34× ratio in the primary table overstates the gain
seen in longer runs.

The [independent layout run](layout.csv) held inputs, the process name
and the number of products fixed. It varied unused environment padding
over eight layouts and rotated the three builds. The new build won
**96 of 96** comparisons against the immediately preceding Cinder
and **96 of 96** against the older build from before the reported
slowdown. Overall medians were 109.45 ns for the older build,
99.84 ns for the matched baseline and 86.96 ns for the new one.
The gap between the two reference builds changed direction with
padding. The new kernel kept the median between
86.73 and 87.75 ns in all eight layouts. The
[boundary tests](../../../spec/compiler/bigint_karatsuba_storage_spec.w)
cover all-ones, zero, isolated bits, equal halves and long carry chains.

## Division and remainder

| Case, ns per operation | Earlier Cinder | New Cinder | Clang | Blood | Earlier / new |
|---|---:|---:|---:|---:|---:|
| Divide 128 by 96 | 13.48 | 10.18 | 7.94 | 14.41 | 1.33× |
| Remainder 128 by 96 | 19.33 | 15.13 | 13.65 | 17.45 | 1.27× |
| Divide 1,024 by 992 | 14.42 | 10.24 | 7.94 | 30.39 | 1.41× |
| Remainder 1,024 by 992 | 24.99 | 20.58 | 18.22 | 26.81 | 1.22× |
| Divide 4,096 by 4,064 | 11.35 | 7.20 | 5.01 | 83.11 | 1.57× |
| Remainder 4,096 by 4,064 | 39.81 | 36.11 | 33.17 | 81.47 | 1.10× |
| Divide 16,384 by 16,352 | 16.66 | 7.21 | 5.68 | 302.81 | 2.32× |
| Remainder 16,384 by 16,352 | 129.90 | 127.05 | 123.40 | 313.94 | 1.03× |
| Divide 1,024 by 63 | 75.06 | 54.11 | 43.50 | 62.64 | 1.38× |
| Remainder 1,024 by 63 | 70.56 | 25.54 | 19.55 | 52.74 | 2.76× |
| Divide 4,096 by 63 | 264.94 | 173.40 | 164.19 | 288.65 | 1.52× |
| Remainder 4,096 by 63 | 232.64 | 58.37 | 53.00 | 265.80 | 3.98× |
| Divide 16,384 by 63 | 953.99 | 628.07 | 614.84 | 1,161.59 | 1.52× |
| Remainder 16,384 by 63 | 917.46 | 205.49 | 199.49 | 1,117.08 | 4.47× |

For equal limb counts, [the typed operators](../../../core/numeric/big_int.w)
pass the heap operands, common length and signs directly to the
[division runtime](../../../core/runtime/bigint_div_fft_gmp.w).
With a divisor leading word of at least 2³¹, the quotient is below
2³³. The estimate needs at most four corrections. Two limbs are exact.
For longer operands, a leading residue at least as large as the
quotient certifies the omitted lower words cannot change it. In that
case quotient-only calls avoid the residue slot and box directly into
an immediate integer. Ambiguous quotients still get a full subtraction
and correction. Small leading words still use normalization. Remainder
retains the smaller dividend as a shared value when possible.

In the [14-width sweep](balanced.csv) the divisor is 32 bits shorter
than the dividend. Cinder improved 28 of 28 paired medians, winning
168/168 quotient pairs and 167/168 remainder pairs. The median of
the per-size speedups was 1.45× for division and 1.20× for remainder.
Cinder beat Blood across all 28 cases. Clang led Cinder in all 28. Remainder still writes a result proportional to the operand
length. The 16,384-bit remainder speedup was 1.03×.

For a one-word divisor whose leading bit is clear, the wide division
path previously shifted each input word while carrying a serial
remainder. The first attempt at dividing by a scaled divisor was
faster on repeated inputs but lost time when the divisor changed.
The [runtime IR](word-ir.txt) shows why. The loop that builds eight
additional powers on a cache miss boxed its running residue at every
step, then converted it back to a machine integer. The
[allocation test](../../../spec/compiler/bigint_shift_remainder_spec.w)
observed up to eight heap allocations per call with inferred residues.
Keeping the residue explicitly typed as 64 bits reduced the peak to
zero, with zero copies, over 36 calls. The test supplies the operands
and chooses an immediate result. A larger result can still allocate.

On ARM64 set `s = clz(d)` and divide the original magnitude by
`D = d << s` using the existing full-width reduction. If
`A = Q*D + r`, then

```text
A / d = (Q << s) + floor(r / d)
A % d = r % d
```

Since `r < D`, the low digit fits in `s` bits. One in-place shift
of the quotient merges that digit. The [ARM64 loop](assembly.txt)
loads a pair of words before writing either, carries the high part to
the next pair and handles an odd last word separately. The first
scalar version of that shift lost time on changing divisors for
512- and 1,024-bit inputs. The paired version removes the repeated
address calculations and works from eight words up. A remainder needs
no shift or quotient buffer. The existing special cases for powers of
two and small divisors remain in place.

For a cached divisor the fold starts at 16 input words for quotient
and eight for remainder. After measuring uncached inputs from 16 to
64 words on this M3 Max, I chose 48 words for quotient and 20 for
remainder on this CPU. Other ARM64 profiles retain their 64-word
cold threshold. Below the threshold, a cache miss takes the linear
path through the normalized words. These checks happen before updating
the reciprocal cache. The [word sweep](word.csv) separates fixed and
cycling 49-, 63- and 64-bit divisors.

| Case, ns per operation | Earlier Cinder | New Cinder | Clang | Blood | Earlier / new |
|---|---:|---:|---:|---:|---:|
| Divide 512 by 63, cycling | 51.09 | 44.78 | 34.18 | 31.91 | 1.14× |
| Remainder 512 by 63, cycling | 51.61 | 34.64 | 27.37 | 27.97 | 1.49× |
| Divide 1,024 by 63, cycling | 76.75 | 73.85 | 60.03 | 65.40 | 1.04× |
| Remainder 1,024 by 63, cycling | 76.79 | 61.11 | 50.11 | 56.37 | 1.25× |
| Divide 4,096 by 63, cycling | 239.32 | 212.26 | 207.80 | 289.95 | 1.13× |
| Remainder 4,096 by 63, cycling | 242.97 | 98.84 | 95.94 | 269.71 | 2.45× |
| Divide 16,384 by 63, cycling | 921.92 | 672.28 | 668.55 | 1,166.17 | 1.37× |
| Remainder 16,384 by 63, cycling | 922.11 | 247.86 | 244.15 | 1,127.03 | 3.72× |

The 48 one-word cases cover four input widths and both operations.
Each cell below counts faster paired medians against the earlier
Cinder. A cycling run rotates four divisors through a two-entry cache.
Speedups are medians of the eight paired case ratios.

| Divisor bits | Fixed wins | Fixed speedup | Cycling wins | Cycling speedup |
|---|---:|---:|---:|---:|
| 49 | 8/8 | 1.82× | 8/8 | 1.37× |
| 63 | 8/8 | 1.68× | 8/8 | 1.31× |
| 64 | 5/8 | 1.00× | 5/8 | 1.17× |

In these 48 cases, Cinder led Blood in 36 and Clang in 2.
The [16 half-width cases](divisors.csv) changed little overall.
The median ratio was 1.003× and Cinder led Blood in
16 cases and Clang in 3.

The [longer small-input check](short.csv) used 16 more rounds for
the two widths where the first scalar shift had lost time. The new
Cinder won all 128 pairs against the matched baseline. Blood still
leads for these cycling divisors. For example, at 1,024 by 63 bits
Cinder takes 54.10 ns with one divisor and 73.41 ns with four.
Blood takes 62.34 and 64.64 ns, respectively.

| Case, ns per quotient | Earlier Cinder | New Cinder | Clang | Blood | Earlier / new |
|---|---:|---:|---:|---:|---:|
| 512 by 49, fixed | 44.70 | 40.72 | 26.20 | 31.43 | 1.11× |
| 512 by 49, cycle | 56.00 | 44.87 | 33.67 | 31.37 | 1.25× |
| 512 by 63, fixed | 43.80 | 39.78 | 26.22 | 31.21 | 1.10× |
| 512 by 63, cycle | 50.18 | 44.29 | 33.54 | 31.67 | 1.13× |
| 1,024 by 49, fixed | 74.65 | 54.24 | 43.74 | 62.59 | 1.38× |
| 1,024 by 49, cycle | 75.93 | 73.86 | 59.28 | 65.49 | 1.03× |
| 1,024 by 63, fixed | 75.49 | 54.10 | 43.63 | 62.34 | 1.40× |
| 1,024 by 63, cycle | 76.07 | 73.41 | 59.12 | 64.64 | 1.04× |

## Register allocation and other workloads

[Regional allocation](../../../bits/tungsten-cinder/lib/ll_a64_indexed.w)
now handles computed headers, switches, several backedges and loops
without calls. It ranks spilled integer and pointer slots, including
invariants and local temporaries, by estimated traffic saved. It
charges for transfers and extra exits. The shared search budget scales
with function size. Inline assembly and possible side entries disqualify
a region. In the [switch fixture](../../../bits/tungsten-cinder/spec/fixtures/scalar.ll)
the generated code borrows x21 once, carries the decremented counter
through both latches, and restores the original value on either exit
before outgoing PHI copies. The [C driver](../../../bits/tungsten-cinder/spec/fixtures/scalar.c)
checks the values after both exits.

Across [120 primary cases](results.csv), paired medians favored
Cinder over the earlier build in 82, over Clang in 20 and over
Blood in 108. The overall median earlier / new ratio was
1.003×. These counts include near ties. This suite gives BigInt
sizes much more weight than other workloads. The 92 division and
remainder controls above are separate runs.

| Case, ms per workload | Earlier Cinder | New Cinder | Clang | Blood | Earlier / new |
|---|---:|---:|---:|---:|---:|
| Dense table, 2M hits | 2.47 | 2.47 | 2.77 | 3.44 | 1.00× |
| 10M indexed updates | 8.81 | 8.82 | 9.31 | 11.38 | 1.00× |
| 5,000 integral-valued dots | 6.23 | 6.24 | 15.76 | 15.77 | 1.00× |
| 1,500 array scans | 7.72 | 7.71 | 7.79 | 7.77 | 1.00× |
| 5,000 byte scans | 0.39 | 0.39 | 2.16 | 2.15 | 0.99× |
| 5,000 fractional dots | 15.00 | 14.99 | 15.53 | 15.55 | 1.00× |

The [conditional store](guard.csv) took 0.638 ns per visit, versus
0.639 ns earlier, 2.768 ns for Clang and 2.776 ns for Blood.
The [fractional dot](fractional.csv) exercises ordered floating-point addition.

### Longer rerun

The [16-round follow-up](followup.csv) used a 30 ms calibration target
for BigInt. The dense lookup retained its fixed two million operations.
Here are the paired earlier / new ratios for the ten repeated cases.

| Case | Primary | Follow-up | Follow-up wins vs earlier Cinder |
|---|---:|---:|---:|
| 1,024 × 1,024 | 1.338× | 1.142× | 16/16 |
| 1,280 × 1,280 | 1.023× | 1.023× | 16/16 |
| 1,024 × 256 | 1.009× | 1.003× | 9/16 |
| 1,024-bit addition | 0.900× | 0.902× | 0/16 |
| 1,024-bit subtraction | 0.999× | 0.997× | 7/16 |
| 256-bit addition | 0.962× | 0.964× | 3/16 |
| 256-bit XOR | 0.998× | 0.994× | 5/16 |
| 1,024-bit left shift | 1.000× | 1.003× | 11/16 |
| 65,536-bit XOR | 0.996× | 0.980× | 6/16 |
| Dense table | 1.001× | 1.006× | 11/16 |

The linked `w_bigint_shl` and `__bigint_xor_raw` routines had the same
258 and 290 instructions, respectively, after normalizing addresses.
This comparison covers the routines themselves. It leaves differences
in caller layout, cache behavior and runtime allocation unresolved.

The [1,024-bit addition layout control](addition.csv) used one million
sums per run. Across eight layouts the earlier Cinder medians ranged
from 9.61 to 9.70 ns and the new ones from 10.60 to 10.70 ns.
The new Cinder lost all 96 pairs against the matched baseline
(9.65 → 10.67 ns overall). The [16-limb kernels](limbs.txt) match
the earlier Cinder and current Clang down to the machine words.
Both Cinder versions also emit the same instructions after address
normalization for both BigInt addition dispatchers,
`w_bigint_alloc_hot32_exact_raw` and `w_bigint_add16_equal_finish_raw`.
Changing process padding leaves the linked instruction addresses
relative to each other unchanged. This experiment does not isolate
the cause of the slowdown.

## Method and checks

All four builds ran on the same Apple M3 Max under macOS 27.3.1.
The pre-edit snapshot includes earlier uncommitted optimization work.
The benchmark target is a release build with native CPU selection.
A concurrent compiler and GC commit landed during the investigation.
For the final timings I rebuilt the earlier Cinder baseline against
the same frontend sources and unrelated runtime changes as the new
build. The Core trees differed in the two BigInt runtime files, the
typed BigInt operators and WHash. Clang 23.1.7 compiles the **updated
Tungsten** with the same runtime algorithms. Blood v0.0.22 uses
`--release --opt 3 --lto full`. The [runner](../run.rb) checks full
results before timing, rotates program order, and verifies checksums.
Short times and code layout are sensitive to system load. CPU and
memory comparisons are in [cpu.csv](cpu.csv) and [memory.csv](memory.csv).

* The clean builds before and after the concurrent commit, and the
  final strict build, reported `VERIFIED stage 1 .ll == stage 2 .ll`.
* All 168 Cinder checks, five ARM64 code generation specs and the
  scalar fixture at O0, O2, O3, alternate costs and disabled register
  promotion passed. The [16-limb addition and subtraction](limbs.txt)
  still use 42 instructions each with both backends.
* Sixteen focused release specs passed on each native backend. The
  two numeric specs also passed in the Tungsten and Ruby interpreters.
  The [product](../allocated/boundaries.rb), [balanced division](../regions/division.rb)
  and [one-word](word.rb) checks compared 600, 2,592 and 4,928 full
  results, respectively, against Ruby.
* LLVM verified the Linux ARM64 and x86-64 runtime IR. Only macOS
  ARM64 was timed.

To repeat the comparison, follow the [Blood setup](../README.md) and
preserve the reference binaries before installing the new toolchain.
`BASELINE` is an absolute directory with `w`, `divisors/w`, `bin/cinder`,
`controls/cinder`, `permuted/cinder`, `colliding/cinder` and
`construction`. Build each lookup scenario with its matching runtime
and no `BASELINE` for this first step. `PRE_REGRESSION` points at the
older multiplication build used by the layout check. From the repository
root, use a fresh output directory.

```sh
bench=benchmarks/blood
out=build/blood/rerun
mkdir -p "$out"
export BASELINE PRE_REGRESSION RUNS=12 MS=12 TUNGSTEN_INCREMENTAL=0
bin/tungsten build --strict --release --no-bits
ruby "$bench/build.rb" w llvm blood fma
DIVISORS=1 ruby "$bench/build.rb" w llvm blood fma
ruby "$bench/native/controls.rb" > "$out/controls.csv"
PERMUTED=1 ruby "$bench/native/controls.rb" > "$out/permuted.csv"
COLLIDING=1 ruby "$bench/native/controls.rb" > "$out/colliding.csv"
bin/tungsten --release -o "$out/build-map" "$bench/probes/construction.w"
ruby "$bench/probes/construction.rb" "$BASELINE/construction" "$out/build-map" > "$out/construction.csv"
ruby "$bench/allocated/boundaries.rb"
ruby "$bench/regions/division.rb"
ruby "$bench/probes/word.rb"
ruby scripts/budgets/check.rb spec/compiler/bigint_shift_remainder_spec.w
ruby "$bench/optimized/fractional.rb" > "$out/fractional.csv"
CC=$(bin/commands/toolchain.sh cc) ruby "$bench/tuned/guard.rb" > "$out/guard.csv"
python3 "$bench/memory.py" > "$out/memory.csv"
BALANCED=1 ruby "$bench/run.rb" > "$out/balanced.csv"
BITS=1024 ruby "$bench/regions/layout.rb" "$PRE_REGRESSION/w" "$BASELINE/w" build/blood/w > "$out/layout.csv"
OP=add BITS=1024 ruby "$bench/regions/layout.rb" "$PRE_REGRESSION/w" "$BASELINE/w" build/blood/w > "$out/addition.csv"
DIVISORS=1 ruby "$bench/run.rb" > "$out/divisors.csv"
ruby "$bench/run.rb" > "$out/results.csv"
DIVISORS=1 WORD=1 ruby "$bench/run.rb" > "$out/word.csv"
RUNS=16 MS=30 FILTER='^(add-1024-1024|sub-1024-1024|add-256-256|xor-256-256|xor-65536-65536|shl-1024-1024|mul-1024-256|mul-1024-1024|mul-1280-1280|map)$' ruby "$bench/run.rb" > "$out/followup.csv"
DIVISORS=1 WORD=1 RUNS=16 MS=30 FILTER='^div-(512|1024)-(49|63)-(fixed|cycle)$' ruby "$bench/run.rb" > "$out/short.csv"
python3 "$bench/native/cpu.py" > "$out/cpu.csv"
ruby "$bench/compare.rb" "$out" > "$out/MEASUREMENTS.md"
```

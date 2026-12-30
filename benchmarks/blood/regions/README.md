# Integer lookup loops, short division and regional registers

[All 136 primary cases](MEASUREMENTS.md) · [Linked ARM64 code](assembly.txt) ·
[Longer comparisons](followup.csv) · [Previous results](../allocated/README.md)

## Release results

Apple M3 Max, arm64 macOS 27.3.1, 64 GiB. Previous is the saved
Cinder release from the preceding round. Clang 23.1.7 compiles the
same updated Tungsten code. Blood v0.0.22 at
[`0d07ddc`](https://github.com/anomalyco/blood/tree/0d07ddc) uses
release O3 with full LTO. Entries are medians of 12 interleaved runs.
Speedups are medians of paired previous/current times. Lower times
are better.

| Workload | Unit | Previous | Cinder | Clang | Blood | Speedup |
|---|---|---:|---:|---:|---:|---:|
| 2M dense hits | ms | 2.56 | 2.48 | 2.76 | 3.49 | 1.03× |
| 2M sparse hits | ms | 7.45 | 2.64 | 16.53 | 3.77 | 2.83× |
| 2M mixed lookups | ms | 7.60 | 2.64 | 25.38 | 16.18 | 2.85× |
| 128 by 96 remainder | ns | 43.32 | 19.71 | 15.54 | 17.58 | 2.19× |
| 1,024 by 992 division | ns | 38.91 | 14.66 | 11.21 | 30.45 | 2.64× |
| 1,024 by 992 remainder | ns | 31.27 | 25.56 | 21.00 | 27.15 | 1.22× |
| 4,096 by 4,064 division | ns | 39.59 | 11.67 | 8.06 | 83.25 | 3.39× |
| 4,096 by 4,064 remainder | ns | 57.19 | 40.20 | 37.22 | 81.67 | 1.42× |
| 1,280 × 1,280 product | ns | 161.85 | 144.06 | 132.98 | 283.78 | 1.12× |
| 65,536 × 65,536 product | µs | 43.92 | 43.63 | 43.32 | 200.71 | 1.00× |
| 10M indexed updates | ms | 8.88 | 8.75 | 9.35 | 11.49 | 1.00× |
| Conditional store, per visit | ns | 0.645 | 0.643 | 2.788 | 2.795 | 1.01× |
| 5,000 integral-valued f64 dots | ms | 6.24 | 6.25 | 15.80 | 15.80 | 1.00× |
| 5,000 fractional f64 dots | ms | 15.36 | 15.36 | 15.84 | 15.81 | 1.00× |

Across [120 primary cases](results.csv) and [16 divisor controls](divisors.csv)
Cinder was faster on paired medians than Blood in 122 of 136 and Clang
in 25. Eight previous/current ratios exceeded 1.05 and none fell below
0.95. These counts include near ties in a BigInt-heavy suite on a
shared host. The [hash controls](controls.csv), [conditional stores](guard.csv),
[fractional dots](fractional.csv), [CPU time](cpu.csv),
[peak memory](memory.csv) and [longer five-way comparisons](recheck.csv)
are separate.

The [14-width remainder sweep](remainder.csv) improved over the previous
Cinder at all 14 widths and in 167 of 168 pairs. Blood still led through
768 bits (23.91 vs 24.18 ns), then Cinder led from 1,024 through 16,384 bits.
Clang led Cinder throughout. The divisor here is always 32 bits shorter.
General long division, fixed-width machine integers and one-limb divisors
have different costs.

## Investigating 1,280-bit multiplication

The [original longer trial](../allocated/README.md#the-three-regressions)
reported 158.66 → 169.82 ns. Before editing the code, I reran the
two saved releases. The [four-program rotation](rotate.csv) reproduced
157.42 → 169.41 ns, with the newer release losing 15 of 16 pairs. A
[two-program comparison](reproduce.csv) at three iteration counts gave
161.52 → 162.14 ns. In those two files only, `old` and `w` denote the
earlier and immediately preceding releases.

A 20-limb product splits into two ten-limb halves. The old fused ARM64
comparison and subtraction required multiples of four, so both differences
fell back to separate operations. The [new kernel](../../../core/runtime/bigint_rt.w)
handles every positive even half by starting with a pair when needed and
keeping the borrow alive through the four-word groups. The M3 Max small
split reserves 128 extra bytes around 432 bytes of stack workspace.
It aligns the workspace to 128 bytes only when the larger half has a
two-word tail after full groups of four. Keeping the address typed as
`i64` gives an ADD and an AND in the [linked code](assembly.txt).
Other targets keep the original scratch allocation. No crossover changed.

I compared [two alignment rules](scratch.csv) with 70,000 operations
per sample at four process layouts, eight runs each. These are median
ns per product. Both variants include the new difference kernel.

| Bits | Previous | Align all small splits | Align paired tails |
|---:|---:|---:|---:|
| 1,024 | 98.83 | 100.96 | 99.46 |
| 1,216 | 149.88 | 140.08 | 139.98 |
| 1,280 | 165.40 | 142.58 | 143.29 |
| 1,344 | 170.01 | 162.10 | 160.81 |
| 1,536 | 189.64 | 191.90 | 190.03 |

I kept the narrower rule. It preserved the gains for ten-word halves
and reduced the penalty at eight and twelve words.

The [layout test](layout.rb) holds inputs, iteration count (220,668)
and process name fixed. It varies unused environment padding from
0 to 112 bytes in 16-byte steps, shuffles the steps and rotates the
three binaries. The range below is over the eight medians. Each
median uses 12 measured runs after warmup.

| [1,280-bit product](layout.csv) | Overall ns | Range across layouts, ns |
|---|---:|---:|
| Earlier | 162.03 | 151.36–165.18 |
| Previous | 164.23 | 148.57–172.41 |
| Current | 144.13 | 143.73–145.32 |

The new release beat each earlier release in 95 of 96 pairs. The
experiment shows sensitivity to process layout. It cannot attribute
the full gain to alignment alone, or identify a specific CPU hazard.
Clang still leads at this width.

The [16 longer rounds](followup.csv) reproduced the earlier slow
timing on the previous release (169.47 ns). The new release took
143.95 ns and won all 16 pairs. Clang took 133.21 ns and Blood
283.37 ns. At 1,216 bits the median fell from 152.63 to 142.86 ns.
At 1,344 bits this run was effectively even at 164.01 and 163.69 ns.
The short increment control varied across runs. In the longer
5M-increment test it took 8.36 ms previously and 8.38 ms now.

A [20-round follow-up](long.csv) found a small remaining cost at
1,024 bits (100.27 → 100.96 ns, 4 wins). The [layout sweep at that
width](smaller.csv) agreed (100.85 → 101.96 ns, 20 of 96 wins).
At 1,344 bits the 20-round trial improved from 170.56 to 163.80 ns
and the [layout sweep](neighbor.csv) from 172.87 to 164.17 ns. The
gain there varies with the run conditions. The 65,536-bit XOR result
was even on longer runs, with 10 wins in 20 and a paired ratio of 1.002.

## Why the hash results changed

The sparse and mixed [controls](../native/controls.rb) use exactly
4,096 keys of the form `8193 + 2*j`. They land in an 8,192-slot table.
A separate [permuted control](permuted.csv) changes insertion order
with a Gray-code permutation. The keys, values and lookup stream stay
identical. The ordinary dense benchmark inserts keys starting at zero.

| 2M permuted lookups, ms | Previous backend | Cinder | Clang | Blood |
|---|---:|---:|---:|---:|
| All hits | 7.39 | 7.40 | 16.69 | 3.84 |
| Mixed | 7.55 | 7.57 | 25.37 | 15.75 |

For this new control the previous compiler processes the same new
frontend IR against the current runtime. Both Cinder medians are within
1% of its timing. The fast mixed path is intact, even without the
progression proof. Blood is still about 1.93× faster on irregular
all-hit tables. In the [4M regular recheck](recheck.csv), Cinder improved
over its previous release in all 15 rounds for each lookup pattern.

WHash already has dense key and value arrays in insertion order.
The [runtime](../../../core/runtime/hash_rt.w) now maintains a second
integer-table invariant in one spare flag bit. A set bit and at least
two entries certify a progression in tagged-word order with positive
power-of-two step. The first two keys establish its origin and step.
Append checks the next step. Overwrite keeps the original key.
A deletion, a different step or a noninteger key invalidates the proof.
Rebuild checks it again while reindexing. This uses the same space,
SplitMix hash, equality rules and insertion order as before.

[Cinder](../../../bits/tungsten-cinder/lib/ll_a64_indexed.w) can use this
property when a loop has one known integer lookup, a stable receiver
and otherwise pure integer work. After checking for a zero trip, the
generated code loads the value base, length, origin and shift once.
It rotates the key minus the origin right by the stride shift. This
computes the index and moves any off-stride bits above the possible
ordinal range. The unsigned range check also rejects negative offsets.
Two conditional selects provide a safe index and a tagged zero on a
miss. The value at index zero never needs conversion on that miss.

When a real hit requires conversion, Cinder writes back the original
loop inputs and resumes that iteration in the ordinary loop. No user
code runs while cached pointers are live. Irregular tables retain the
existing NEON match-or-empty probe and its scalar collision path. The
[regression](../../../spec/compiler/hash_group_probe_spec.w) uses explicit
tagged-key IR so that the type guard and mid-loop restart are exercised.

In the [linked code](assembly.txt), Clang calls `w_index_raw_i64` on
every visit. Blood keeps its bases live, multiplies and rotates, matches
16 control bytes and checks the candidate key. Cinder's progression
case has one value load and no control-byte or key loads in the loop.
The improvement depends on that table property. Construction is outside
the lookup timer.

## Division and remainder

These measurements use equal **limb counts**. The bit lengths differ
by 32. A magnitude quotient fits in one 64-bit word. For a leading
divisor word of at least 2³¹, the [runtime](../../../core/runtime/bigint_div_fft_gmp.w)
divides the leading words once and subtracts the product of the estimate
and the next divisor word. The estimate is below 2³³ and is at most four
too large. The ARM64 correction uses the carry from adding the divisor
back. Other targets have a portable implementation. Smaller leading
words use the normalized reciprocal with zero-extension at two limbs.

With two limbs this gives both results exactly. For longer operands,
the omitted fraction of the divisor times the estimate is less than the
estimate itself. A sufficiently large leading residue therefore certifies
the quotient. Otherwise the full subtract-multiply can correct by one.
Remainder requests perform that subtraction regardless of certification.

The first implementation still sent equal-length division through the
generic operand conversion and allocated a temporary magnitude for the
quotient. The final dispatcher keeps that word in scalar form, applies
the sign and uses the existing one-word result constructor. The generic
path now keeps its 32 bytes of workspace on the stack. A magnitude caller
that explicitly requested a quotient buffer still gets one.

## Cinder regions and scheduling

[Regional allocation](../../../bits/tungsten-cinder/lib/ll_a64_indexed.w)
works backwards from the loop latches, including nested loops and
conditional side exits. It ranks spilled integer and pointer PHIs by
estimated saved traffic and charges for saving the original occupant
and restoring it at each exit. A bounded single-entry region borrows only
callee-saved registers already saved by the enclosing function and unused
inside the region. Internal PHI copies use this mapping. Normal and early
exits restore the original mapping before the destination's PHIs run.
The [nested fixture](../../../bits/tungsten-cinder/spec/fixtures/scalar.ll)
keeps ten inputs live until a second loop. Its machine code borrows x22,
crosses the call without a spill and restores x22 on both exits.

The [profile](../../../bits/tungsten-cinder/lib/cpu.w) uses paired costs
per CPU and object format. The checked [integer sweep](integer.csv) on
this M3 Max measured the following times in ns per operation.

| Dependency | First form | Second form | M3 choice |
|---|---:|---:|---|
| Serial multiply-add | MADD 0.833 | MUL + ADD 1.116 | MADD |
| Four independent chains | MADD 0.277 | MUL + ADD 0.277 | MADD |
| Dependent address | Indexed LDR 1.524 | ADD + LDR 2.079 | Indexed LDR |
| Carry chain | Loads first 0.2785 | Interleaved 0.2780 | Loads first |

Pairs within 2% retain the prior schedule. The [branch calibration](../allocated/branches.csv)
favors a branch for invariant inputs and a private destination selected
with CSEL for variable inputs. These costs guide legal alternatives in
indexed loops and the shared integer recurrence helper. They do not
measure execution-port occupancy. Ordinary compilation runs no probes.
See [offline tuning](../../../bits/tungsten-cinder/README.md#integer-schedules-and-calls).

## Verification and reproduction

The clean HEAD and changed strict release builds both reported
`VERIFIED stage 1 .ll == stage 2 .ll`. The main benchmark source and
frontend IR matched the preceding release byte for byte. The
[16-limb add and subtract kernels](limbs.txt) still have 42 instructions
each in Cinder and Clang.

* 168 Cinder checks passed, plus the four ARM64 checks for scalar
  selection, assembly leaves, tail wrappers and callee saves. The
  [scalar driver](../../../bits/tungsten-cinder/spec/fixtures/scalar.c)
  passed at O0, O2 and O3, with alternate schedule costs and with
  `-fno-reg-promote`. A JIT test carries through eight limbs in both
  load orders.
* Sixteen focused release specs passed on each native backend. They
  cover [hash restart](../../../spec/compiler/hash_group_probe_spec.w),
  [quotient correction](../../../spec/numeric/bigint_balanced_spec.w)
  and [Karatsuba borrows](../../../spec/compiler/bigint_karatsuba_storage_spec.w).
  The balanced arithmetic and divmod specs also passed on the Tungsten
  and Ruby interpreters.
* The [division check](division.rb) compared 2,592 full results across
  both Tungsten backends with Ruby, including leading words on either
  side of 2³¹. The [product check](../allocated/boundaries.rb) compared
  528 full products and squares across both backends and Blood with Ruby.
  Timed runs use checksums. The main arithmetic driver also compares
  complete results before timing.

Follow the [release build and primary suite](../optimized/README.md#validation-and-reproduction)
and [supplementary controls](../allocated/README.md#verification-and-reproduction).
Here `$BASELINE` is the immediately preceding [allocated](../allocated/README.md)
release and `$PRE_REGRESSION` is the earlier [tuned](../tuned/README.md)
release. They are local snapshots without separate commits. Use absolute
paths and save the previous binaries before rebuilding. For this round
the additional checks and controls run from the checkout root.

```sh
bench=benchmarks/blood
out="$PWD/build/regions-report"
mkdir -p "$out"
ruby bits/tungsten-cinder/bench/integer_schedule.rb > "$out/integer.csv"
ruby bits/tungsten-cinder/bench/integer_profile.rb macho "$out/integer.csv" "$bench/allocated/branches.csv" > "$out/integer.tune"
ruby "$bench/allocated/boundaries.rb"
ruby "$bench/regions/division.rb"
PERMUTED=1 ruby "$bench/native/controls.rb" > "$out/permuted.csv"
ruby "$bench/regions/layout.rb" "$PRE_REGRESSION/w" "$BASELINE/w" build/blood/w > "$out/layout.csv"
BITS=1024 ruby "$bench/regions/layout.rb" "$PRE_REGRESSION/w" "$BASELINE/w" build/blood/w > "$out/smaller.csv"
BITS=1344 ruby "$bench/regions/layout.rb" "$PRE_REGRESSION/w" "$BASELINE/w" build/blood/w > "$out/neighbor.csv"
RUNS=20 MS=48 FILTER='^(mul-1024-1024|xor-65536-65536|mul-1344-1344)$' ruby "$bench/run.rb" > "$out/long.csv"
RUNS=16 MS=30 FILTER='^(div-1024-992|mul-1280-1280|div-16384-16352|mul-65536-65536|map|increment|rem-1024-992|mul-1216-1216|mul-1344-1344)$' \
  ruby "$bench/run.rb" > "$out/followup.csv"
```

Only this M3 Max was measured. Other CPU and OS profiles retain their
existing defaults unless supplied with their own measurements. The
portable division path and other hardware were not exercised here.

# What changed on the M3 Max

The original [Blood comparison](../README.md) exposed a lifetime bug.
With ordinary source expressions, 500,000 additions of 1,024-bit integers
now peak at **2.61 MiB**, down from **156.34 MiB**. The same test at 10,000
additions also peaked at 2.61 MiB. The application makes no release calls.
XOR dropped from 79.44 to 2.61 MiB and multiplication from 156.34 to 2.65 MiB.

All four binaries ran interleaved on the same M3 Max. The old Cinder binary
was rebuilt from Tungsten `dd8801f71`. New Cinder and Clang used the changed
compiler and runtime. Blood used the [v0.0.22 release](https://github.com/anomalyco/blood/tree/v0.0.22).
The [136 comparisons](MEASUREMENTS.md) include 12 paired rounds each. See
[main samples](results.csv), [divisor reuse](divisors.csv) and
[peak memory](memory.csv). Absolute timings changed between sessions, so
the gains below use the old binary **rerun in this session**.

## Selected results

BigInt times are ns per iteration, including reads and observation.
Collection times are ms per complete workload. Gains are medians of the
paired baseline time divided by new Cinder time. Rounding and pairing can
make these differ from ratios of the displayed medians.

| Workload | Old Cinder | New Cinder | New Clang | Blood | Gain |
|---|---:|---:|---:|---:|---:|
| Add 1,024 bits | 40.88 | 20.35 | 11.02 | 20.14 | 2.01× |
| Add 4,096 bits | 81.72 | 30.04 | 20.89 | 42.80 | 2.74× |
| Subtract 1,024 bits | 47.14 | 20.74 | 11.40 | 20.00 | 2.27× |
| Multiply 1,024 bits | 217.32 | 109.13 | 93.39 | 174.35 | 1.99× |
| Multiply 1,536 bits | 434.77 | 198.35 | 179.47 | 398.66 | 2.19× |
| Multiply 4,096 bits | 1,005.49 | 928.23 | 911.07 | 2,082.67 | 1.08× |
| Divide 4,096 by 4,064 bits | 152.85 | 41.40 | 33.67 | 82.94 | 3.72× |
| Remainder 4,096 by 4,064 bits | 249.43 | 79.71 | 74.26 | 81.11 | 3.13× |
| XOR 1,024 bits | 32.61 | 18.59 | 12.43 | 14.86 | 1.75× |
| Scan 98.3 million i64s | 54.42 | 7.97 | 7.75 | 7.81 | 6.82× |
| Sum 40.96 million string bytes | 173.12 | 0.388 | 2.16 | 2.16 | 449.39× |
| Sum the same bytes in a u8 array | 12.38 | 0.379 | 2.17 | 2.15 | 32.64× |
| Two million integer map hits | 13.62 | 7.01 | 15.59 | 3.57 | 1.94× |

The byte figures are a **hot 8 KiB range repeated 5,000 times**. Cinder
recognizes the straight-line range sum, validates the string storage and
bounds once per range, and uses NEON widening sums. This gain applies to
that reduction. Integer rendering followed by one byte read was unchanged
at about 15 ms, and Blood took 3.35 ms. The typed array setup and the
existing copy in `w_string_bytes_view` are outside the timers.

The integer map still takes about twice Blood's time. The new native path
uses a seven-bit fingerprint, a 16-byte NEON comparison and a full key
check. Dense insertion order is unchanged. The 15-byte mirror covers the
end of the probe table. Arm64 tables of capacity 16 or greater spend one
extra byte per slot plus that mirror. Mixed keys use ordinary equality and
linear probing. This timing only covers successful integer lookups.

Of 136 widths and workloads, 78 improved by over 5% in paired median.
The largest measured slowdown was about 3% on 1,024-bit decimal input.
Fibonacci and factorial were essentially unchanged. The test grid samples
more BigInt sizes than other operations, so a case count is a poor estimate
of whole-program speedup.

## Arithmetic decisions

- A guarded operator stores either the typed worker's result or the dynamic
  helper's result in one slot. The compiler used to add a sharing mark to
  the typed result. Releasing the slot then dropped only that extra mark.
  The ownership pass now recognizes both producers and the nonretaining
  integer casts. Reopening an operator disables that ownership assumption.
- [Same-input crossover samples](../crossover.csv) compare the in-band
  schoolbook kernel and one Karatsuba split with preallocated output.
  At 16 limbs the medians were 176.9 and 91.2 ns, and at 24 limbs they
  were 379.1 and 183.5 ns. Each split won all 12 pairs throughout 16–24.
  The standalone kernels also suggest gains at 10–15 limbs, but the initial
  end-to-end sweep at smaller sizes was mixed. The native M3 Max profile
  starts conservatively at 16. It leaves the original thresholds for other
  CPUs, asymmetric multiplication, recursive leaves and squaring. The
  stack scratch bounds are 640 bytes for a small split and 1,296 bytes for
  a 48–64 limb square.
- Equal-length division uses only the leading words to estimate the
  quotient. A sufficient leading remainder proves it exact. Otherwise
  a full subtract and possible add-back correct it. Signed rounding stays
  with the existing callers. Wider quotients still use the original
  algorithms. At 4,096 by 2,048 bits, new Cinder took 298 ns with one
  divisor and 543 ns cycling four, versus about 1,490 ns for Blood.

## Reproduction

Follow the [initial setup](../README.md#reproduce) to build the Blood
binaries. Preserve the baseline release binaries as `$BASELINE/w` and
`$BASELINE/divisors/w` before rebuilding the changed Tungsten programs.
Run the following from the repository root. The crossover driver checks
every output word against Ruby on four products at each width before timing.
The main driver checks complete arithmetic fixtures and timed checksums.
The four-program order rotates each round. Each program occupies every
position three times. Peak RSS uses separate processes, eight per cell.

```sh
export BASELINE="$PWD/build/gains/base"
export RUNS=12 MS=12
ruby benchmarks/blood/build.rb w llvm
DIVISORS=1 ruby benchmarks/blood/build.rb w llvm
python3 benchmarks/blood/memory.py > benchmarks/blood/after/memory.csv
DIVISORS=1 ruby benchmarks/blood/run.rb > benchmarks/blood/after/divisors.csv
ruby benchmarks/blood/run.rb > benchmarks/blood/after/results.csv
ruby benchmarks/blood/compare.rb > benchmarks/blood/after/MEASUREMENTS.md
bin/tungsten -o build/blood/crossover --release benchmarks/blood/crossover.w
ruby benchmarks/blood/crossover.rb build/blood/crossover > benchmarks/blood/crossover.csv
```

For test-only resource checks see [budget annotations](../../../scripts/budgets/README.md).

## Using the new paths

The compiler resolves `on macos && arm64 with apple_m3_max` when the
configured CPU is `apple-m3` and the local brand is Apple M3 Max. Cross
targets, generic builds and unavailable brand information keep the original
body. This is a measured compile-time profile. Builds do not time kernels.
The native, generic and Apple M5 IR checks selected split, schoolbook and
schoolbook respectively. Performance was measured only on the M3 Max.

The [BitOps methods](../../../core/bit_ops.w) accept unsigned 64-bit words.
They return ordinary two-element arrays in low-word-first order.

| Expression | Result |
|---|---|
| `BitOps.mul_wide_u64(a, b)` | Low and high words of the 128-bit product |
| `BitOps.add_carry_u64(a, b, carry)` | Wrapping sum and carry out |
| `BitOps.sub_borrow_u64(a, b, borrow)` | Wrapping difference and borrow out |

Any nonzero incoming carry or borrow means one. In an allocation-sensitive
loop, `mulhi(a, b) ## u64`, `addcarry(a, b)` and `subborrow(a, b)` expose
the high word or flag without constructing a pair. The
[word tests](../../../spec/numeric/word_pairs_spec.w) cover maximum words,
bit 63, incoming flags and low-word wrap on native, interpreted and Ruby
Tungsten.

## Verification and outstanding issue

The strict release build reported identical stage 1 and stage 2 IR.
The final compiler reproduced the measured main program's IR byte for byte
after the division-reopen safeguard. Sixteen focused native specs passed.
The separate [hash mutation spec](../../../spec/core/hash_mutation_spec.w)
failed at `hash.each.add.rejected` on both the baseline and changed trees,
compiled and interpreted. This existing iteration issue remains open.
The group-probe test covers wraparound, tombstones, overwrites, reinsertion,
negative keys and the mixed-key fallback.

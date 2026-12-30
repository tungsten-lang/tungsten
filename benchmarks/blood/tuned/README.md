# Cinder loop allocation, hash probes and BigInt arithmetic on M3 Max

Sparse hits recovered their earlier speed. Short left shifts and remainders
with a single-limb quotient beat both previous releases. Blood still has the
fastest sparse hits. Cinder wins on the same table with about half misses.

[All 136 primary cases](MEASUREMENTS.md) · [Machine code](assembly.txt) ·
[Limb kernels](limbs.txt) · [Previous release](../optimized/README.md) ·
[Blood internals](../native/BLOOD.md)

## Release results

Apple M3 Max, 64 GiB, arm64 macOS 27.3.1. Previous is the saved Cinder
release immediately before this work. Clang 23.1.7 uses the changed
Tungsten sources, including the runtime improvements. Blood v0.0.22
(`0d07ddc`) uses release O3 and full LTO. Each column is the median of
12 runs with rotating program order. Gain is the median of paired
previous/current Cinder time ratios. The machine was shared.

| Workload | Unit | Previous | Cinder | Clang | Blood | Gain |
|---|---|---:|---:|---:|---:|---:|
| 2M sparse integer hits | ms | 8.38 | 7.51 | 16.65 | 3.83 | 1.12× |
| 2M mixed hits and misses | ms | 8.67 | 7.77 | 25.83 | 16.49 | 1.12× |
| Left shift 256 bits by 13 | ns/op | 17.43 | 12.33 | 8.77 | 14.23 | 1.44× |
| Left shift 1,024 bits by 13 | ns/op | 17.27 | 13.20 | 9.44 | 20.72 | 1.31× |
| Left shift 4,096 bits by 13 | ns/op | 22.82 | 20.39 | 15.02 | 38.36 | 1.11× |
| Remainder 1,024 by 992 bits | ns/op | 54.75 | 32.31 | 31.18 | 27.81 | 1.68× |
| Remainder 4,096 by 4,064 bits | ns/op | 79.16 | 58.23 | 56.55 | 83.11 | 1.36× |
| Remainder 16,384 by 16,352 bits | ns/op | 178.78 | 145.71 | 142.52 | 329.68 | 1.24× |
| Guarded descending update | ns/element | 3.80 | 3.45 | 2.80 | 2.81 | 1.10× |
| 15M gathers | ms | 13.45 | 13.37 | 14.27 | 17.05 | 1.00× |
| 10M indexed updates | ms | 9.25 | 9.17 | 9.58 | 11.90 | 1.01× |
| 1,500 XOR scans of 65,536 words | ms | 8.31 | 8.21 | 8.62 | 8.13 | 1.03× |
| 5,000 integral-valued f64 dots | ms | 6.39 | 6.35 | 16.16 | 16.13 | 1.00× |
| 5,000 fractional f64 dots | ms | 15.47 | 15.42 | 16.03 | 16.03 | 1.00× |

In the [main](results.csv) and [divisor](divisors.csv) suites, Cinder
had a lower paired time than Blood on 123 of 136 cases and than Clang
on 24. The suite weights BigInt operations heavily. These counts include
near ties. Ten cases had previous/current ratios above 1.05 and three
fell below 0.95. The [map controls](controls.csv), [fractional dot](fractional.csv)
and [guarded loop](guard.csv) are separate. The [memory checks](memory.csv)
showed roughly 2.6 MiB peak RSS on Cinder for 500k additions, multiplications
or XORs at 1,024 bits.

### Did the regressions go away?

A [longer check](recheck.csv) rotated five binaries over 15 rounds including
the [older release](../native/README.md) from before the prior changes.
The Ruby driver checks each result against an independent calculation.
Times use the same units across each row.

| Workload | Older | Previous | Cinder | Clang | Blood |
|---|---:|---:|---:|---:|---:|
| 4M sparse hits, ms | 15.71 | 17.31 | 15.46 | 34.82 | 8.01 |
| 4M mixed lookups, ms | 56.81 | 18.52 | 16.60 | 54.84 | 34.94 |
| 256-bit shift, ns | 16.67 | 17.98 | 12.45 | 9.08 | 13.99 |
| 1,024-bit shift, ns | 17.26 | 17.50 | 13.54 | 9.58 | 20.88 |
| 1,024 by 992 remainder, ns | 54.69 | 54.65 | 33.03 | 31.31 | 28.35 |
| 4,096 by 4,064 remainder, ns | 74.50 | 78.16 | 57.84 | 55.83 | 82.65 |

The earlier small 1,024-bit remainder slowdown did not reproduce between
the two saved builds here. The current path beat both in every round.
The benefit depends on the operand shape. For example, 1,024 by 512
bits barely changed. On 1,024 by 992, an intermediate build with only
the copy removed took about 52 ns. Eliminating heap scratch accounted
for most of the remaining gain.

### Costs and remaining gaps

* Dense hits varied widely. The first 2M run took 3.65 vs 3.02 ms
  previously. At 12M, Cinder took 18.85 vs 17.88 ms and won 7 of 15
  pairs. The separate [CPU measurements](cpu.csv) at 16M also favor
  the previous build. The linked dense loop now spills its counter and
  keeps the random state in a register. Moving the unbox block next to
  the dense hit alone did not recover the difference reliably.
* In the [follow-up](followup.csv) 500k BigInt increments took 2.11 vs
  1.97 ms. All 12 pairs favored the previous build. The 82 instructions
  of `w_bigint_loop_add` and 33 around its call match after normalizing
  branch destinations. Code placement could matter. The cause remains
  open. The longer 65,536-bit multiply check also favored the previous
  build by about 4% on paired times. Repeated 16,384-bit XOR was flat.
* The 16-limb add and subtract leaves still match Clang word for word
  at 42 instructions each. Short shifts still trail Clang. The linked
  `w_bigint_shl` grew from 184 to 1,032 bytes with the inline fast path.

## What changed

[The local ARM64 allocator](../../../bits/tungsten-cinder/lib/ll_a64_indexed.w)
accepts short, single-entry indexed loops with up to six i64 PHIs, either
header direction, chained blocks, conditional stores and diamonds reduced
to selects. It leaves calls, unproven memory operations, more complex
joins and excess register pressure to ordinary lowering. The zero-trip
check precedes all hoisted reads. The allocator follows single-use producers
backwards from the next iteration's destination. It reuses that register
after its old value's last read and delays moves for cross-dependent updates.

[Dead-cycle elimination](../../../bits/tungsten-cinder/lib/ll_opt.w) walks
back from control flow and effects before assigning slots. It can remove
both halves of a dead PHI/update cycle while retaining volatile and atomic
accesses. In the guarded fixture this removed a multiply by 20,137 and a
dead accumulator. The loop went from five latch moves to two, and the stack
reload disappeared. The sum and XOR both write x3. The loop still performs
a conditional store and the function still saves registers at entry.
[The harness](guard.rb) gives Clang and both Cinder versions the same
[fixture IR](../../../bits/tungsten-cinder/spec/fixtures/scalar.ll).
[Blood](guard.blood) uses a Vec. Each trial processes 4,194,304 words
with a new seed and includes every stored word in the untimed checksum.

[Integer probes](../../../bits/tungsten-cinder/lib/ll_a64.w) use an
unsigned range proof to remove redundant box checks, then recognize the
actual packed integer argument. Full keys still decide collisions.
NEON requires both target support and SIMD enabled. CTZ needs CSSC,
otherwise Cinder emits RBIT and CLZ. The M3 Mach-O schedule loads both
hash multipliers from literals in a pair. Other targets retain their
constant materialization. Disabling SIMD or NEON selects scalar probing.

[Left shifts](../../../core/runtime/bigint_rt.w) by 1 through 63 on a
multi-limb magnitude determine the carry and exact result size first,
then fill the fresh buffer with the existing funnel kernel. Sign views
stay borrowed. [Remainder](../../../core/runtime/bigint_div_fft_gmp.w)
now keeps 32 bytes of temporary storage on the stack through the last
read. For equal limb counts of at least three, the subtract-multiply
kernel reads the dividend directly into a fresh result. The quotient
estimate, borrow correction and trimming still apply.

## Scheduling and autotuning

The [offline search](../../../bits/tungsten-cinder/bench/schedule.rb)
tested every dependency-safe permutation of two paired loads and four
independent vector additions. Of 720 permutations, 80 preserve both
load-before-use constraints for each pair. It also compared 12 schedules
with eight accumulators, grouped or interleaved loads, and separate LDR
or paired LDP. The [driver](../../../bits/tungsten-cinder/bench/schedule.c)
checks unsigned scalar answers, shuffles variants and alternates alignment
between 128-byte aligned and offset by eight bytes. Four trials produced
[8,832 samples](schedule.csv). Each covers 4,194,304 words.

| Median of trial medians, ns/word | Four pairs first | One pair then use |
|---|---:|---:|
| 32 KiB sum | 0.05752 | 0.05680 |
| 32 KiB XOR-sum | 0.08053 | 0.07987 |
| 512 KiB sum | 0.09602 | 0.09328 |
| 512 KiB XOR-sum | 0.09727 | 0.09519 |

The fastest six-instruction order changed across trials. Interleaving on
the larger buffer won three of four sum trials and all four XOR-sum
trials among those two paired schedules. Separate loads were competitive.
The [M3 reduction loop](../../../bits/tungsten-cinder/lib/ll_a64_loops.w)
keeps LDP and interleaves the consumers. One LDP of two Q registers reads
32 contiguous bytes in one architectural instruction. That alone says
nothing about physical ports or micro-ops. These measurements cover
elapsed time only. Independent accumulators provide scheduling freedom.
Gathered or conditional accesses cannot generally be widened safely.

Keep benchmarking opt-in. A normal compile should use deterministic target
defaults. A future tuning profile can store repeatable wins keyed by target
CPU, OS, ISA features and compiler version. Use exhaustive topological
orders only for small blocks, constrain memory dependencies, flags, live
registers and traps, and validate against multiple inputs and sizes. For
larger blocks, prune by estimated latency and register pressure. Finding a
new bit identity requires a separate equivalence check. Reordering a fixed
instruction set cannot invent a new operation, and passing sampled tests
alone cannot establish equivalence.

## Reproduction

Follow the [release procedure](../optimized/README.md#validation-and-reproduction)
through the fractional dot check. Save the preceding release in
`$BASELINE` first. The extra five-way comparison uses `$PRE_REGRESSION`
as the directory holding the older `w` and `controls/cinder` executables.
Both older snapshots were local development builds without separate commits.

```sh
bench=benchmarks/blood
out="$PWD/build/tuned-report"
mkdir -p "$out"
CC="$(bin/commands/toolchain.sh cc)" ruby "$bench/tuned/guard.rb" > "$out/guard.csv"
ruby "$bench/tuned/recheck.rb" > "$out/recheck.csv"
RUNS=12 MS=36 FILTER='^(increment|map|mul-65536-65536|xor-16384-16384|scan)$' \
  ruby "$bench/run.rb" > "$out/followup.csv"
for trial in 1 2 3 4; do
  ruby bits/tungsten-cinder/bench/schedule.rb > "$out/schedule-$trial.csv"
done
```

The archived schedule CSV adds a leading trial number. The follow-up
increases the calibration target for BigInts. Fixed-work cases retain
their original iteration counts in that file.

The clean HEAD and final strict builds both printed
`VERIFIED stage 1 .ll == stage 2 .ll`. Rebuilding the four timed Cinder
executables after the final allocator review reproduced them byte for
byte. The Cinder spec passed 166 examples, including cross-target
instruction checks. Four dedicated code generation specs passed.
The scalar C driver passed at O0, O2 and O3. Thirteen focused Tungsten
specs passed on both native backends, including
[shift and remainder edges](../../../spec/compiler/bigint_shift_remainder_spec.w)
and hash mutation. Only the M3 Max was timed.

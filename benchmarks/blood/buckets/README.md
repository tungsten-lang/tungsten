# ARM64 short division and crowded integer maps

On this Apple M3 Max, the 512-by-480-bit remainder dropped from **21.38 to
12.56 ns**. Cinder also passed Blood on two million successful lookups in
both crowded tables (**3.88 vs 5.29 ms**) and tables of squared keys
(**4.20 vs 5.13 ms**). The same loop handles both hits and misses.
The original regular-stride mixed test stayed at **2.64 ms**.

[All arithmetic and primitive measurements](MEASUREMENTS.md) · [Hash machine code](loops.txt) · [All three squared-key loops](squared.txt) · [Quotient machine code](quotient.txt)

Each time is a median of 12 release rounds unless indicated otherwise.
“Before” is the Cinder working tree immediately before this change. Clang
runs the same updated Tungsten sources and runtime. Blood runs its own
compiler and library. Speedups use the median of the before / after
ratio **within** a round. Absolute times varied with the session, so
compare columns within a row.

## Where the 512-bit time went

The earlier [16-round check](../probing/remainder.csv) had a small
slowdown at 512 bits. In a [fresh comparison](before-old.csv) with the
same two revisions it lost 10 of 12 rounds. The [clean merge base](before-control.csv)
predates both versions and was slower than either. These are separate
controls from the immediate before / after comparison below.

The divisor has 480 bits. Both operands occupy eight 64-bit limbs. The
leading-limb quotient estimate for the four standard dividends overshoots
by **2, 1, 1, 2**. The previous correction code branched after each
add-back. The second decision depended on which dividend was in the loop.
Other operand sets of the same size can take different paths.

[The ARM64 estimator](../../../core/runtime/bigint_div_fft_gmp.w#L3464)
keeps the no-correction exit. A negative residue needs one to four
corrections. It tries adding twice the leading divisor pair and uses
conditional selects to keep that adjustment only if the residue is still
negative. If doubling overflows, the estimate was at most one. One add
and a final carry-controlled add then finish the correction. The full
lower-limb check stays in place for uncertain estimates. Once a multi-limb
output is known to be necessary, the [allocator](../../../core/runtime/bigint_rt.w#L309)
can check the wide spare directly.

The new leaf is 44 instructions, up from 42. Every word of the new leaf
matches between Cinder and Clang. Gains here come from the shared
runtime. The [five-program comparison](backends.csv) includes the older
Clang build as a control. Its 512-by-480-bit remainder fell from 17.91
to 12.25 ns. In those same rounds Cinder fell from 20.76 to 12.54 ns.
No hardware branch-miss counts were collected.

| Workload (ns per operation) | Before | Cinder | Clang | Blood | Speedup |
|---|---:|---:|---:|---:|---:|
| [512 % 480](balanced.csv) | 21.38 | 12.56 | 12.33 | 21.71 | 1.69× |
| [512 / 480](balanced.csv) | 12.04 | 5.66 | 4.36 | 22.28 | 2.13× |
| [128 % 96](balanced.csv) | 11.99 | 9.21 | 8.14 | 17.72 | 1.29× |
| [256 % 224](balanced.csv) | 15.06 | 11.53 | 11.13 | 18.71 | 1.31× |
| [1,024 % 992](balanced.csv) | 19.92 | 15.99 | 14.79 | 27.18 | 1.24× |
| [4,096 % 4,064](balanced.csv) | 32.72 | 34.70 | 32.49 | 82.10 | 0.95× |
| [16,384 % 16,352](balanced.csv) | 105.71 | 101.34 | 99.39 | 316.75 | 1.04× |
| [512 % 512](equal.csv) | 12.26 | 11.45 | 10.91 | 19.29 | 1.07× |
| [512 / 512](equal.csv) | 5.31 | 5.30 | 3.90 | 14.47 | 1.00× |
| [128 % 128](equal.csv) | 8.37 | 8.95 | 7.80 | 16.14 | 0.93× |
| [4,096 % 4,096](equal.csv) | 19.97 | 19.55 | 18.58 | 78.94 | 1.02× |

Cinder improved on 12 of 14 quotient cases and 12 of 14 remainder cases
with a 32-bit width difference. Clang led on all 28. The
[16-round follow-up](followup.csv) measured 512-by-480-bit remainder at
**12.31 ns** against 20.36 before, 12.07 with Clang and 21.43 with Blood.
Against the [revision preceding the slowdown](prior.csv), the same
remainder fell from 20.80 to 12.64 ns and won all 12 rounds.

The [16 input sets](SEEDS.md) vary the four dividends and divisor
independently of the 12 timing repetitions. Cinder won **16 of 16**
on 512-by-480-bit remainder with a median 1.33× speedup across sets.
At 4,096 by 4,064 bits, sample zero always needed two corrections.
The earlier implementation had the same branch outcomes each time and
was faster on this sample. Over all 16 samples the new version won 5,
with a median paired time increase of 2.5%. Even on sample zero it
still beat the build from two revisions ago by 4%. The equal-width
128-bit remainder also slowed, by 5.7% in the [repeat](equal-followup.csv).

## Crowded and squared-key lookups

Each [control](../native/controls.rb) uses the same stream of two million
queries. Mixed means half hits and half misses. The crowded case inserts
4,096 keys in Gray-code order and adds 1,024 keys that collide after the
common suffix is removed. The squared case stores 4,096 distinct squares
with a common low suffix. Neither measurement includes construction.

| Workload (ms per two million queries) | Before | Cinder | Clang | Blood | Speedup |
|---|---:|---:|---:|---:|---:|
| [Crowded, hits](alias1024.csv) | 6.43 | 3.88 | 17.80 | 5.29 | 1.65× |
| [Crowded, mixed](alias1024.csv) | 7.26 | 3.87 | 27.71 | 17.16 | 1.88× |
| [Squared, hits](scattered.csv) | 6.57 | 4.20 | 19.81 | 5.13 | 1.57× |
| [Squared, mixed](scattered.csv) | 6.81 | 4.22 | 27.11 | 18.47 | 1.61× |
| [Regular stride, hits](controls.csv) | 2.63 | 2.65 | 17.05 | 3.80 | 1.00× |
| [Regular stride, mixed](controls.csv) | 2.64 | 2.64 | 25.34 | 16.31 | 0.99× |
| [Permuted, hits](permuted.csv) | 2.96 | 2.99 | 17.62 | 3.82 | 0.98× |
| [Permuted, mixed](permuted.csv) | 2.96 | 2.94 | 25.54 | 16.07 | 1.01× |
| [Shared suffix, hits](colliding.csv) | 3.07 | 3.07 | 17.96 | 3.80 | 1.01× |
| [Shared suffix, mixed](colliding.csv) | 3.05 | 3.05 | 25.53 | 15.79 | 1.00× |
| [One alias, hits](aliased.csv) | 3.20 | 3.24 | 17.77 | 3.82 | 0.99× |
| [One alias, mixed](aliased.csv) | 3.24 | 3.21 | 25.68 | 16.15 | 1.01× |
| [128 aliases, hits](alias128.csv) | 3.70 | 3.72 | 17.82 | 3.83 | 1.00× |
| [128 aliases, mixed](alias128.csv) | 4.29 | 4.30 | 25.74 | 16.12 | 1.00× |

The old directory kept individual ambiguous buckets until too many
rows needed the [grouped probe](loops.txt). Both workloads crossed that
limit. The [crowded](before-crowded.csv) and [squared](before-scattered.csv)
preflight runs used the previous two revisions. Each lookup then ran two dependent SplitMix64 multiplies and
searched 16 control bytes. [Blood's map](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/std/map.blood#L444-L474)
multiplies and rotates the integer hash, compares one aligned group and
checks the candidate key. [The linked programs](squared.txt) show this
sequence in Blood, a call to `w_index_raw_i64` in Clang and two independent
candidate loads in Cinder.

* [WHash](../../../core/runtime/hash_rt.w#L75) builds a pair of 16-bit
  directories only after the partial directory fails, for integer tables
  with capacity 256 through 32,768 on ARM64. Growth before 75% occupancy
  leaves enough unused space at the end of the existing key and value
  buffers for both. The allocation size and insertion order are unchanged.
* A tagged key has two possible slots from different bits of one wrapping
  multiply. A conflicting row moves to its other slot. After 32 placements
  without a vacancy, the runtime discards this index. The full table and
  control bytes remain valid. Deletion or a mixed key also cancels the
  paired index. Rebuilding may establish it again.
* [Cinder](../../../bits/tungsten-cinder/lib/ll_a64_indexed.w#L481) selects
  the loop once. It checks both full keys and loads one value. Empty slots
  map to an in-bounds row for the comparison. A miss selects tagged zero,
  and a non-immediate hit resumes ordinary conversion at that iteration.
  The crowded loop has 33 instructions versus 50 for the grouped version.
  Squaring the key adds one to both. The five pre-existing loop bodies
  match their earlier machine code except for branch destinations.

The [separate construction test](tables.csv) builds 128 tables per sample.
Comparing two immediate integer keys directly in the ordinary probe also
saves work when constructing a table. The crowded case fell from 158.66
to 145.92 µs per table. **Squared-key construction rose from 131.90 to
141.21 µs**. Dividing this extra time by the hit saving gives a rough
break-even near 7,900 successful lookups per table on this machine.
The [original construction controls](construction.csv) cover permuted
keys and shared suffixes without crowding.

The second series repeats [crowded](alias1024-recheck.csv),
[squared](scattered-recheck.csv), [regular](controls-recheck.csv),
[permuted](permuted-recheck.csv), [shared-suffix](colliding-recheck.csv),
[one-alias](aliased-recheck.csv), [128-alias](alias128-recheck.csv) and
[construction](tables-recheck.csv) checks. The hit speedups repeated at
1.65× for crowded keys and 1.56× for squared keys. For both series,
Cinder beat Blood in every round of these two hit tests and both
mixed tests. The paired ratio on regular-stride mixed queries was
1.001× in the repeat.

## Broader results

In the [120-case sweep](results.csv), Cinder beat the immediate baseline
in 53 cases, Clang in 20 and Blood in 108. Among the 99 BigInt cases,
Cinder beat Blood in 93 and Clang in five. Counting every fractional
difference as a win is sensitive to noise. Only three cases improved by
more than 5% and two slowed by more than 5% in this sweep. Rendering
and 65,536-bit XOR took 7.1% and 5.7% longer by paired ratio.
In the [16-round repeat](controls-extra.csv), rendering was
1.9% slower and 65,536-bit XOR was 6.0% slower. Both XOR routines had
the same instructions after ignoring
relocated calls and page addresses. No individual cause was established.

## Scope and verification

Hardware was Apple M3 Max on macOS 27.3.1, Homebrew Clang 23.1.7 and
[Blood v0.0.22](https://github.com/anomalyco/blood/tree/0d07ddcf89721ce27cff19f8a346029fc0f28937).
The [regular array update](guard.csv), [fractional loop](fractional.csv),
[one-word division](word.csv), [fixed and cycling divisors](divisors.csv),
[process memory](memory.csv) and [CPU samples](cpu.csv) use the existing
harness. Each big integer workload checks four full answers against Ruby
before timing and checks a checksum on every measured run.

* Strict release builds on clean `f40a6fdad`, the unmodified working tree
  and the final sources all printed `VERIFIED stage 1 .ll == stage 2 .ll`.
* All 169 Cinder suite cases passed. All 13 focused specs passed with both
  native backends. The hash probe spec also passed with SIMD disabled.
  The [code generation checks](../../../bits/tungsten-cinder/spec/cinder_spec.w)
  require both halfword loads in the paired loop.
* [Hash regressions](../../../spec/compiler/hash_group_probe_spec.w) cover
  both candidates, a three-key cycle, signed and boxed values, misses,
  compaction, growth past 32,768 slots and mixed keys.
  [Division tests](../../../spec/compiler/bigint_division_paths_spec.w)
  force zero through four corrections and overflow of the doubled divisor.
  The existing warm residue and cold word budget checks recorded zero
  allocations and copies. [Addition and subtraction machine code](limbs.txt)
  also matched between Cinder and Clang in the 16-limb check.
* Another 13,964 full results matched Ruby in the arithmetic boundary
  checks, including quotient and residue pairs on either side of the
  leading-word threshold.
* The portable BigInt and hash mutation specs passed in the interpreter and
  Ruby. LLVM verified both x86-64 and AArch64 Linux runtime slices. Those
  are IR checks only. All timings are local to this Mac.

## Repeating the focused measurements

Follow the [baseline setup](../probing/README.md#reproduction) and save a
release build of [build_tables.w](build_tables.w) as `$BASELINE/build_tables`
with the earlier runtime. Use the standard [build driver](../build.rb) for
the updated programs. The following commands run from the repository root.

```sh
bench=benchmarks/blood
out=build/bucket-run
mkdir -p "$out"
export BASELINE RUNS=12 MS=12 TUNGSTEN_INCREMENTAL=0
bin/tungsten build --strict --release --no-bits
ruby "$bench/build.rb" w llvm blood fma
BALANCED=1 ruby "$bench/run.rb" > "$out/balanced.csv"
EQUAL=1 ruby "$bench/run.rb" > "$out/equal.csv"
BALANCED=1 EXTRA_SEEDS=15 MS=9 FILTER='^(div|rem)-512-|^rem-4096-' \
  ruby "$bench/run.rb" > "$out/seeds.csv"
BALANCED=1 RUNS=16 MS=25 FILTER='^(rem|div)-(128|192|256|384|512|768|1024|4096|16384)-' \
  ruby "$bench/run.rb" > "$out/followup.csv"
BALANCED=1 BASELINE_LLVM=1 RUNS=15 MS=20 FILTER='^(rem|div)-(128|256|512|1024|4096|16384)-' \
  ruby "$bench/run.rb" > "$out/backends.csv"
ruby "$bench/native/controls.rb" > "$out/controls.csv"
ALIASES=1024 ruby "$bench/native/controls.rb" > "$out/alias1024.csv"
SCATTERED=1 ruby "$bench/native/controls.rb" > "$out/scattered.csv"
bin/tungsten --release -o "$out/build_tables" "$bench/buckets/build_tables.w"
ruby "$bench/buckets/build_tables.rb" "$BASELINE/build_tables" "$out/build_tables" > "$out/tables.csv"
```

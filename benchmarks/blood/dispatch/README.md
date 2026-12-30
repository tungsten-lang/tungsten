# Hash construction, wide arithmetic and dispatch on Apple M3 Max

[Calls, caches and control flow](PRIMITIVES.md) · [Full comparison](MEASUREMENTS.md) · [Arithmetic instructions](kernels.txt) · [Dispatch instructions](flow-code.txt)

**Squared-key construction fell from 125.07 to 35.76 µs per table** and the
crowded case from 126.49 to 49.74 µs. The [4,096-bit equal-width remainder](equal.csv)
fell from 19.81 to 18.71 ns. Cinder also matched or narrowly beat
Clang on 65,536-bit addition and subtraction. All 1,602 instruction words
in the six Cinder lookup loops remained byte-identical to the starting
binaries across seven layouts.

Each time is the median of 12 release runs unless indicated. Speedup is
the median of the old Cinder time divided by the new time **in the same
round**. Clang compiled the same final Tungsten sources. Blood used
its own library and a release build with full LTO. All three ran locally
on macOS 27.3.1 with Homebrew LLVM 23.1.7 available. The shared machine
had variable load, so compare columns within rows. A few percent on
one short run deserves a repeat.

The starting point was the local working tree from the
[prior round](../lanes/README.md). Clean HEAD `0755be77d` predates
these changes and much of that earlier work. In the
[pre-change comparison](pre-lanes.csv), `w_ns` is the starting build
and `old_ns` is its predecessor. The 4,096-bit remainder lost 11 of 16 rounds by a median paired 0.8% under variable load.
The [clean HEAD control](pre-head.csv) and
[earlier construction comparison](pre-build.csv) are separate from
the main benchmark. In the HEAD control, only `w_ns` uses clean HEAD.

## Construction and lookup

| Construction (µs/table) | Before | Cinder | Clang | Blood | Speedup |
|---|---:|---:|---:|---:|---:|
| [Squared keys](build-all.csv) | 125.07 | 35.76 | 32.19 | 21.72 | 3.50× |
| [Crowded](build-all.csv) | 126.49 | 49.74 | 43.57 | 22.66 | 2.54× |

The [timed operation](../buckets/build_tables.w) makes a fresh table,
inserts 4,096 squared keys or 5,120 crowded keys, reads its size and
looks up one entry. It runs 128 times per sample. All four programs
return the expected checksum. [The repeat](tables-recheck.csv)
measured the two Cinder versions alone and found 3.64× and 2.60×
speedups respectively.

| Construction (µs per table) | Cinder | Clang | Blood | Reserved Blood |
|---|---:|---:|---:|---:|
| [Squared keys](reserve.csv) | 35.27 | 31.62 | 21.79 | 15.74 |
| [Crowded](reserve.csv) | 49.86 | 43.50 | 22.37 | 17.74 |

The [capacity control](reserve.rb) repeats the test with 256 tables per
sample and a fourth program giving Blood the final count through
[Map.with_capacity](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/std/map.blood#L193). Tungsten infers 4,096
entries in both cases. Its starting 8,192 slots hold the second run's
additional 1,024 entries too. These numbers include allocating and
initializing storage. Explicit sizing cut Blood's median by another 28% and
21% respectively. Cinder still took 1.65× and 2.20× as long as Blood
with its default constructor in the four-way run.

* [Lowering](../../../compiler/lib/lowering/literals.w#L481) recognizes
  a fresh empty hash immediately followed by a zero-based counter and
  a constant-bound loop with a unit increment. It looks through at most
  16 statements for a key dependent on the counter. It skips small
  bounds and constant keys and caps the hint at 4,096 entries. This
  estimates cardinality. Repeated derived keys and early exits can
  overreserve up to 8,192 slots, roughly 168 KiB of table storage on
  arm64. Growth and duplicate-key semantics remain unchanged. The
  [ownership pass](../../../compiler/lib/ownership.w#L204) tracks the
  sized constructor as a fresh hash.
* The [Cinder expansion](../../../bits/tungsten-cinder/lib/lto.w#L1903)
  and [runtime](../../../core/runtime/hash_rt.w#L494) pass the original
  SplitMix result to an integer append helper after the first overwrite
  probe misses. Eight control bytes fit in one word. A potential tag
  match, full group, tombstone, stride proof, growth or pending GC flag
  takes the existing path. The caller checks iteration, freezing and the
  write barrier. A mirrored suffix makes a wrapped load safe.
* Keeping the tag and the hash in explicitly typed locals matters when
  the first probe and the append both consume them. In an intermediate
  build, the LLVM path boxed the full hash, then extracted it again.
  The [linked code](hash-code.txt) shows the conversion gone and all
  81 instructions in the append helper identical across both backends.
  [A paired Clang experiment](hash-unbox.csv) isolated a 3.85× gain on
  squared keys and 3.39× on crowded keys from keeping the words raw.
  That intermediate build is distinct from the starting baseline.
* Direct and shifted directories can add an unambiguous row. The paired
  directory can also move one displaced row to its unused alternate.
  All checks precede the first store. Longer displacements and ambiguous
  buckets retain the existing insertion path.
* Blood's [probe](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/std/map.blood#L296) checks an aligned group
  of 16 tags and carries the mixed hash, group and vacant position
  through to [placement](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/std/map.blood#L355). Tungsten still
  maintains extra lookup directories and the general index, and keeps
  the first overwrite probe. These are plausible remaining costs.
  The benchmark does not attribute a cycle count to each one.

| 2 million lookups (ms) | Before | Cinder | Clang | Blood | Time change | Repeat change |
|---|---:|---:|---:|---:|---:|---:|
| [Regular hits](controls.csv) | 2.64 | 2.66 | 17.24 | 3.81 | 0.0% | [-1.4%](controls-recheck.csv) |
| [Regular mixed](controls.csv) | 2.66 | 2.67 | 25.41 | 16.32 | +0.4% | [-0.1%](controls-recheck.csv) |
| [Permuted hits](permuted.csv) | 2.97 | 2.94 | 17.39 | 3.83 | +0.2% | [0.0%](permuted-recheck.csv) |
| [Permuted mixed](permuted.csv) | 2.91 | 3.00 | 25.31 | 16.02 | +1.5% | [-3.4%](permuted-recheck.csv) |
| [Shared suffix hits](colliding.csv) | 3.08 | 3.06 | 17.95 | 3.83 | -0.8% | [-1.7%](colliding-recheck.csv) |
| [Shared suffix mixed](colliding.csv) | 3.05 | 3.07 | 25.57 | 15.83 | +0.1% | [-0.4%](colliding-recheck.csv) |
| [One alias, hits](aliased.csv) | 3.18 | 3.22 | 17.80 | 3.84 | +0.6% | [+0.1%](aliased-recheck.csv) |
| [One alias, mixed](aliased.csv) | 3.21 | 3.19 | 25.44 | 16.21 | -0.7% | [0.0%](aliased-recheck.csv) |
| [128 aliases, hits](alias128.csv) | 3.79 | 3.77 | 17.74 | 3.89 | -1.1% | [0.0%](alias128-recheck.csv) |
| [128 aliases, mixed](alias128.csv) | 4.31 | 4.21 | 25.82 | 16.12 | -2.0% | [-1.9%](alias128-recheck.csv) |
| [Crowded hits](alias1024.csv) | 3.80 | 3.82 | 17.63 | 5.22 | +0.3% | [-0.2%](alias1024-recheck.csv) |
| [Crowded mixed](alias1024.csv) | 3.88 | 3.86 | 27.61 | 17.19 | -1.2% | [+2.3%](alias1024-recheck.csv) |
| [Squared-key hits](scattered.csv) | 4.17 | 4.22 | 19.73 | 5.07 | +1.2% | [+0.2%](scattered-recheck.csv) |
| [Squared-key mixed](scattered.csv) | 4.18 | 4.18 | 26.82 | 18.45 | -0.5% | [-1.7%](scattered-recheck.csv) |

Both passes used the [same query streams](../native/controls.rb) with
2 million lookups per row. Cinder led Blood in every stream in both
passes. The closest was 128 aliases with all hits.
The median paired change over the 14 streams was +0.05% in the first pass and -0.12% in the repeat. Individual changes across both passes ranged from -3.38% to +2.30%. [Raw loop comparison](lookup-code.csv) compares the ordinal,
direct, shifted, partial, grouped and paired loops in the linked ARM64
images, including their branches. [Construction of the permuted and
shared-suffix tables](construction.csv) is timed separately.

## BigInt

| Operand widths in bits (ns/op) | Before | Cinder | Clang | Blood | Speedup |
|---|---:|---:|---:|---:|---:|
| [256 + 256](results.csv) | 7.81 | 7.88 | 6.98 | 14.12 | 1.00× |
| [1,024 + 1,024](results.csv) | 8.41 | 8.44 | 7.86 | 20.26 | 1.00× |
| [4,096 + 4,096](results.csv) | 21.95 | 19.47 | 18.80 | 43.17 | 1.13× |
| [16,384 + 16,384](results.csv) | 72.26 | 49.31 | 48.19 | 176.14 | 1.46× |
| [65,536 + 65,536](results.csv) | 294.79 | 174.15 | 176.58 | 749.14 | 1.68× |
| [256 − 256](results.csv) | 8.95 | 9.21 | 8.09 | 12.72 | 0.97× |
| [1,024 − 1,024](results.csv) | 10.57 | 10.91 | 8.93 | 20.14 | 0.97× |
| [4,096 − 4,096](results.csv) | 24.13 | 21.05 | 18.26 | 59.87 | 1.15× |
| [16,384 − 16,384](results.csv) | 73.36 | 50.83 | 47.64 | 239.17 | 1.45× |
| [65,536 − 65,536](results.csv) | 298.97 | 177.28 | 181.99 | 1,053.31 | 1.68× |
| [128 % 128](equal.csv) | 8.01 | 7.54 | 6.70 | 16.12 | 1.06× |
| [256 % 256](equal.csv) | 11.19 | 9.78 | 9.22 | 15.82 | 1.14× |
| [512 % 512](equal.csv) | 11.44 | 10.10 | 9.21 | 19.15 | 1.13× |
| [1,024 % 1,024](equal.csv) | 12.98 | 11.16 | 10.39 | 23.34 | 1.16× |
| [4,096 % 4,096](equal.csv) | 19.81 | 18.71 | 17.87 | 79.12 | 1.06× |
| [16,384 % 16,384](equal.csv) | 69.51 | 47.67 | 47.85 | 313.70 | 1.45× |
| [128 % 96](balanced.csv) | 8.86 | 8.84 | 8.35 | 17.40 | 1.00× |
| [512 % 480](balanced.csv) | 12.36 | 12.48 | 12.25 | 21.55 | 1.00× |
| [4,096 % 4,064](balanced.csv) | 32.23 | 32.53 | 29.05 | 81.04 | 0.99× |
| [128 / 128](equal.csv) | 5.32 | 5.30 | 4.18 | 12.04 | 1.00× |
| [512 / 512](equal.csv) | 5.30 | 5.34 | 4.17 | 14.36 | 0.99× |
| [4,096 / 4,096](equal.csv) | 5.32 | 5.27 | 4.22 | 74.50 | 1.01× |
| [256 × 256](results.csv) | 24.62 | 24.72 | 18.95 | 27.36 | 0.99× |
| [1,024 × 256](results.csv) | 49.72 | 49.12 | 43.33 | 61.93 | 1.02× |
| [1,024 × 1,024](results.csv) | 89.05 | 89.47 | 82.14 | 177.27 | 1.00× |
| [1,280 × 1,280](results.csv) | 141.10 | 142.39 | 134.85 | 283.93 | 0.99× |
| [4,096 × 4,096](results.csv) | 926.22 | 925.37 | 903.18 | 2,102.81 | 1.00× |

On macOS ARM64 for equal lengths of two limbs or more, the
[typed remainder path](../../../core/numeric/big_int.w#L1072) can prove
a quotient of one from the high limbs. If `a_hi > b_hi` and
`(a_hi >> 1) < b_hi`, no lower limbs can change that result. The
right shift avoids overflow. A high-word tie or uncertain upper bound
still uses the general routine. Two limbs keep the fixed implementation.
Larger widths share [ordered subtraction](../../../core/numeric/big_int/limb_kernels.w#L1326)
with the wide subtraction dispatcher. The difference needs at most
the input width, takes the dividend's sign for remainder, and trims
and demotes on cancellation.

The [M3 Max loop](../../../core/runtime/bigint_rt.w#L1854) handles
eight limbs per iteration after peeling a prefix. Pair loads use fixed
offsets. Each block can start its next carry chain independently unless
the last two input words are complementary for addition or equal for
subtraction. In those two cases the incoming flag can change the next
carry or borrow. A non-flag-setting branch preserves the actual result.
The final return obeys the same rule. The new schedule uses the existing
CPU selector. Other machines retain the previous runtime schedule.

Cinder and Clang emit the [same 50 addition and 49 subtraction instruction
words](kernels.txt) in those kernels. Comparisons, allocation, sign handling,
result publication and calls into the kernels still differ. The remaining
end-to-end gap cannot be attributed to different instructions inside
these loops.

| Case | Faster sets out of 16 | Median speedup | Range |
|---|---:|---:|---:|
| [128 % 128](equal-seeds.csv) | 16 | 1.039× | 1.033–1.068× |
| [4,096 % 4,096](equal-seeds.csv) | 16 | 1.052× | 1.039–1.060× |
| [128 % 96](seeds.csv) | 8 | 1.001× | 0.994–1.006× |
| [512 % 480](seeds.csv) | 9 | 1.001× | 0.994–1.009× |
| [512 / 480](seeds.csv) | 11 | 1.001× | 0.993–1.016× |
| [4,096 % 4,064](seeds.csv) | 1 | 0.993× | 0.983–1.000× |

The equal-width 4,096-bit remainder won all 12 main rounds and
all 16 rounds of the longer repeat, which went from 19.69 to 18.67 ns.
Across 16 input sets the median paired speedup was 1.052×. The
4,096-by-4,064-bit case took about 0.7% longer across sets.

Each seed uses four dividends. The leading bits of the equal-width
workload force a quotient of one, which is exactly where the upper
bound helps. The input sweep changes the remaining bits. The signed
boundary tests also cover ties, ratios at and above two, and outputs
that shrink to immediate integers.

[Longer equal-width repeat](equal-followup.csv) · [32-bit offset repeat](followup.csv) ·
[Separate Clang baseline](backends.csv) · [Additional controls](controls-extra.csv)

## Breadth and tradeoffs

| Release series | Cases | Faster than before | Faster than Clang | Faster than Blood |
|---|---:|---:|---:|---:|
| [Main](results.csv) | 120 | 63 | 22 | 112 |
| [Divisor 32 bits shorter](balanced.csv) | 28 | 13 | 2 | 28 |
| [Equal widths](equal.csv) | 28 | 25 | 0 | 28 |
| [One-word divisors](word.csv) | 48 | 26 | 7 | 45 |
| [Half-width divisors](divisors.csv) | 16 | 10 | 3 | 16 |

These counts use paired median ratios, including tiny differences near
one. [All per-operation times and spreads](MEASUREMENTS.md) give a
better guide to significance. [Process CPU time](cpu.csv) and
[peak memory](memory.csv) are separate runs.

### Why a small multiply got slower during development

In the first build, before changing code placement, recursive calls and
two multiply sizes slowed down. The linked recursive function and the
general multiplication helper kept the same 17 and 168 instructions
respectively after removing end padding and normalizing branch addresses.
The multiply loop had moved to eight bytes before a 64-byte boundary.
This suggested a layout experiment. It does not identify a particular
fetch buffer or execution port.

| [Minimum alignment](placement.csv) | Previous placement | 16 B | 32 B | 64 B |
|---|---:|---:|---:|---:|
| 256 × 256 (ns) | 27.79 | 24.76 | 26.12 | 24.78 |
| 1,024 × 256 (ns) | 61.50 | 49.21 | 50.14 | 49.05 |
| Recursion (ms) | 16.68 | 14.00 | 14.01 | 14.06 |
| 1,024 + 1,024 (ns) | 8.35 | 8.40 | 8.94 | 8.40 |
| Sieve (ms) | 9.17 | 9.16 | 9.16 | 10.18 |

These are four Cinder links of the same intermediate program, with
12 rotated rounds. The [eight-round broad check](placement-main.csv)
found no loss over 3% with 16 B in which the original won six or more
rounds. The [equal-width check](placement-equal.csv) did find one such
loss. The 192-bit remainder rose from 8.95 to 10.05 ns. See the
[final comparison](equal.csv) for the net effect against the starting
build. The 32 B and 64 B choices each lost on other workloads.

The [Mach-O linker](../../../bits/tungsten-cinder/lib/macho64_exec.w#L1836)
now takes the minimum alignment from the [target profile](../../../bits/tungsten-cinder/lib/cpu.w#L326).
Only the M3 Max defaults to 16 bytes. Stronger alignment is preserved.
The linker keeps sections with alternate entry points intact. Use
`macho-text-align=4` in `CINDER_TUNE_FILE` for the old policy or 16,
32 or 64 to repeat the experiment. Unsupported values fall back to 4.
The ELF linker is unchanged. The [additional four-way run](further.csv)
checks the final binary against the starting build, Clang and Blood.

### Remaining costs in the final build

The main run and the [16-round repeat](controls-extra.csv) both show a
loss on 1,024-bit XOR. The repeat went from 9.85 to 10.57 ns, about
7% slower. The same-width subtraction rose from 10.62 to 10.88 ns
and the [256-bit subtraction repeat](further.csv) from 8.93 to 9.22 ns.
The 1,024-bit addition, square of a 128-bit value, 1,024-bit and
1,280-bit multiplies and integer rendering were within about 1% of the
starting build in the longer controls.

[Relinking the final IR](placement-final.csv) isolates the tradeoff.
Each trial used the starting binary, the final module linked with
a 4-byte or 16-byte floor, and a separate 16-byte build from source. The
fresh build had a different function order. Feeding Cinder the very
same module at the default setting and at 16 produced identical
symbol maps. Setting the knob to 13 reproduced the 4-byte map.

| Twelve-round median | Starting | 4 B | 16 B | Fresh 16 B |
|---|---:|---:|---:|---:|
| 1,024-bit XOR (ns) | 9.80 | 9.84 | 10.54 | 10.53 |
| 1,024-bit subtraction (ns) | 10.60 | 10.61 | 10.88 | 10.88 |
| 256-bit subtraction (ns) | 8.89 | 9.19 | 9.22 | 8.91 |
| 256-bit multiplication (ns) | 24.77 | 27.48 | 24.85 | 24.86 |
| 1,024 × 256 (ns) | 49.37 | 61.33 | 49.25 | 49.33 |
| Recursion (ms) | 14.04 | 16.64 | 14.22 | 13.91 |

I kept the 16-byte M3 Max setting because it avoided the larger
multiply and recursion losses. The XOR body itself retained the
same 279 instructions with branch targets normalized. No function
names or operand sizes are special-cased by the linker.

## Verification and reproduction

* Clean HEAD, starting tree and final strict release builds printed
  `VERIFIED stage 1 .ll == stage 2 .ll`. All 170 Cinder checks passed.
  Nineteen focused specs ran on both native backends, including the
  [capacity and insertion checks](../../../spec/compiler/hash_capacity_hint_spec.w),
  [carry chains](../../../spec/compiler/bigint_addsub_edges_spec.w)
  and [signed division cases](../../../spec/compiler/bigint_division_paths_spec.w).
  The hash group spec also passed with SIMD disabled.
* Five portable specs ran under both the interpreter and Ruby.
  The foreign-call contracts passed, and LLVM verified the x86-64
  and AArch64 Linux runtime slices. Only the M3 Max was timed.
* The differential scripts compared 19,784 complete values against Ruby,
  including 4,032 from [the new boundary checks](edges.rb).
  The prepared integer insert, warm remainder, cold word remainder
  and the tested decimal operations
  reported zero allocation and zero copies under test instrumentation.

Follow the [previous build and baseline steps](../lanes/README.md#reproduce-the-comparisons)
with the pre-change working binaries saved under `BASELINE`. Use
`benchmarks/blood/dispatch` for output, the same [build harness](../lanes/tables.rb)
for the default construction comparison and the existing release
drivers for all seven layouts. Run these additional commands serially from the checkout root.

```sh
bench=benchmarks/blood
out="$bench/dispatch"
ruby scripts/budgets/check.rb spec/compiler/hash_capacity_hint_spec.w
ruby "$out/edges.rb"
EQUAL=1 MS=9 RUNS=12 EXTRA_SEEDS=15 FILTER='^rem-(128|4096)-' ruby "$bench/run.rb" > "$out/equal-seeds.csv"
ruby "$bench/lanes/tables.rb" > "$out/build-all.csv"
ruby "$out/reserve.rb" > "$out/reserve.csv"
ruby "$out/flow.rb" > "$out/flow.csv"
CASE_SHIFT=4 ruby "$out/flow.rb" > "$out/flow-4.csv"
CASE_SHIFT=25 ruby "$out/flow.rb" > "$out/flow-25.csv"
ruby "$out/append.rb" > "$out/append.csv"
```

For the placement control, save a single release `match.ll` via
`TUNGSTEN_LL_DIR`. Set `TUNGSTEN_ROOT` to the checkout. Link that
same module with `bits/tungsten-cinder/bin/cinder compile -mcpu=native
-O3 --no-debug --lto`, setting `CINDER_TUNE_FILE` to a one-line file
containing the desired `macho-text-align` value. Use a separate output
path and `CINDER_SYMBOL_MAP` for each link. Keeping the IR fixed
controls for differences in function order between front-end builds.

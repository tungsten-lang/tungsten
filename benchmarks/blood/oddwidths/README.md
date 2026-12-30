# BigInt XOR, cold increments and the byte sieve on Apple M3 Max

[Full measurements](MEASUREMENTS.md) · [Executable hashes](binaries.csv) · [Previous release](../codeplace/README.md)

All programs are release builds. Cinder and Clang 23.1.7 compile the
same Tungsten source. Blood is the pinned dev build `82cf7ebee`.
The before columns use the saved [codeplace](../codeplace/README.md)
executables. Each change is the median percentage change in a paired
round, so negative numbers mean less time.

| Workload | Cinder before → after | Change | Clang before → after | Change | Blood |
|---|---:|---:|---:|---:|---:|
| XOR, 960 bits | 10.251 → 8.742 ns | −14.68% | 9.719 → 8.808 ns | −9.18% | 14.820 ns |
| XOR, 1,024 bits | 7.836 → 7.845 ns | +0.18% | 7.562 → 7.560 ns | +0.12% | 14.930 ns |
| XOR, 1,088 bits | 11.089 → 10.227 ns | −7.66% | 10.562 → 9.767 ns | −7.33% | 15.630 ns |
| Cold increment workload | 4.500 → 1.708 µs | −62.50% | 4.166 → 1.749 µs | −57.14% | 11,305 µs |
| Sieve, four million entries | 6.848 → 6.299 ms | −7.85% | 6.619 → 6.630 ms | +0.04% | 7.004 ms |

Cinder beat its starting build in 74 of 75 paired rounds at 960 bits
and all 75 at 1,088 bits. It was 0.59% ahead of Clang at 960 bits
and 4.70% behind at 1,088. The adjacent 1,024-bit case still uses
the existing 16-word kernel. The sieve took 4.89% less time than
Clang and 10.17% less than Blood. Cinder beat both in all 120
focused sieve rounds.

In the cold test, Tungsten reduces the 500,000 increments to one
checked addition. The time includes building the 4,097-bit starting
value. Clang improved in 209 of 210 rounds. Blood runs the literal
loop, which explains much of the gap between the languages.

### Did the slowdowns reproduce?

The [replay](replay-xor.csv) against the preceding addloops build
put Cinder 2.78% behind at 960 bits and 2.17% behind at 1,088.
Clang took [40.80% longer](replay-increment.csv) for cold increment.
Using those same older binaries as the comparison, Cinder now takes
[12.28% and 5.47% less time](recovery-xor.csv) and Clang takes
[42.65% less time](recovery-increment.csv) for cold increment.
Cinder's old sieve result was close enough to Blood to change direction
between runs. On [replay](replay-sieve.csv) the starting Cinder build
was already 2.17% faster than Blood.

The [short repeated test](batches.csv) showed a tradeoff. With 128
fresh seeds per process, Clang went from 84.63 to 87.89 ns per batch
(+5.79% paired), while Cinder improved 5.60%. With [8,192 fresh seeds](long-batches.csv)
Clang improved 4.32% and Cinder 4.86%. A fresh seed is built inside
each call. The short samples are especially sensitive to one-time costs.
The 100-round borrowed and carry checks stayed within 0.7% on both
backends.

## Wider comparison

Both Tungsten backends had a lower median paired time than Blood in
**144 of 144** main comparisons on this M3 Max. Clang beat Cinder in
118 of 146 comparisons, including the two extra receiver tests. The
suite comprises [120 core workloads](results.csv), [11 flow and
dispatch cases](flow.csv), and 15 [literal](append.csv), [paired](pairs.csv)
and [alternating](alternating.csv) append cases. Counts include small
margins and loops the compiler can reduce to a single operation.
They are specific to these workloads and implementations.

All seven [repeat cases](close.csv) still favored both backends over
Blood. The narrowest gap was 256-bit decimal formatting. Cinder
finished 0.74% ahead of Blood, winning 16 of 20 rounds. The
linear congruential generator showed no median change from the
prior release on the repeat. Some runs had zero elapsed ticks.

The separate [8 KiB buffer reduction](buffer.csv) did slow down.
Across 120 fresh processes per program, Cinder went from 208 to
333 ns total (+50.38% paired) and Clang from 500 to 625 ns (+17.24%).
With [64 KiB](wide-buffer.csv), Cinder went from 978.5 to 1,000 ns
(+4.19%) and Clang from 3,625 to 3,708 ns (+2.32%). Both Tungsten
backends sum the immutable bytes once and multiply by the repetition
count. This workload does not append bytes or use the new conditional
scan. The 92 instructions in Cinder's `w_array_byte_sum` were unchanged
after removing symbolic addresses. Clang kept the same 149 mnemonics
with different constant offsets. The cause of the added time remains
unresolved.

## Fast paths and controls

The disassembly retained the same sequences of instruction mnemonics
after excluding padding in `w_string_to_i_direct`, the single and
alternating receiver loop, `w_strbuf_try_fill` and
`w_strbuf_try_fill_pair` on both backends. Cinder's digit parser
retained all 905 non-padding instructions but moved 16 bytes within
a 64-byte line. These checks allow different operands and addresses.

| Workload | Rounds | Cinder change | Clang change |
|---|---:|---:|---:|
| Parse, 256 bits | 30 | +0.09% | +0.03% |
| Parse, 1,024 bits | 30 | −0.04% | +0.07% |
| Single class | 40 | −0.02% | +0.42% |
| Alternating classes | 40 | +0.30% | +0.10% |
| Append one byte, 400k | 80 | +0.75% | +1.55% |
| Append one byte, 4M | 160 | +0.46% | −1.73% |

The two receiver tests have no matching Blood program. Literal appends
use bulk fill, so the table in [Measurements](MEASUREMENTS.md)
gives time per logical byte. Cinder's 400k test was 7.26% slower in
the [first 20 rounds](append.csv), then nearly even with the previous
release after [60 more](append-repeat.csv). At four million bytes,
Cinder took 0.0588 ns per byte, Clang 0.0574 and Blood 0.9350. The
separate alternating literal test was 4.78% slower on Clang at 400k
and 0.35% slower at 4M.

Pooling the [25 shift rounds](shift.csv) with the [30 controls](controls.csv),
Clang took 0.51% longer at 256 bits and 2.56% longer at 1,024 bits.
Cinder's changes at both sizes were under 0.2%. The 256-bit and
4,096-bit XOR controls stayed within 0.5% on both backends.

## What changed

* [ARM64 BigInt kernels](../../../core/runtime/bigint_rt.w) dispatch XOR
  before entering the loop. For incomplete 16-word groups the first
  eight-word operation advances by 1–8 words. The next one may overlap
  it. Neither input is overwritten, and the final vector ends exactly
  at the requested length. Extracting the upper lane avoids reloading
  the high word from the output. A zero high word still triggers
  normalization, including a possible return to an inline integer.
  The separate M3 Max 16-word operation is unchanged.
  Disassembly of both releases showed two operation tests in the old
  inner loop. In the new loop the only branch is the backedge and the
  return sequence uses `ext.16b` and `fmov`.
* A shift of an inline integer by at least 64 bits can build its
  magnitude without the string, array and method dispatch in `<<`.
  The shared one-word constructor sizes the result from the actual
  carry. If the thread has no parked wide block and no pool it
  allocates the rounded capacity directly. Negative counts, oversized
  results and overloaded receivers retain their usual handling.
* [Cinder's ARM64 array loop](../../../bits/tungsten-cinder/lib/ll_a64_loops.w)
  uses two independent indices for groups of eight strided byte stores
  on the M3 schedule at O3. Both stride and byte must be invariant.
  The entry check precedes array header loads. A scalar loop handles
  the tail and operands outside the range where the group arithmetic
  is safe. The live index at exit can be larger than the bound.
* [Loop lowering](../../../compiler/lib/lowering/control_flow.w)
  recognizes a unit-step scan of a typed byte array where the only
  other statement is an equality test with no alternative arm.
  On ARM64 Cinder it can check 16 bytes with two unaligned word reads.
  Both the loop limit and the logical array size guard the reads.
  Per-word subtraction marks candidate zero bytes after XOR with the
  repeated search byte. A borrow can set additional bits after the
  first match. Only the first one is used. A complete miss advances
  by 16 and goes back to the loop test. On a hit, the ordinary scalar
  condition and body run at that index, and the next probe reads the
  array again. This matters for a sieve since marking multiples can
  change the very next candidate.

### What the trials showed

An [intermediate build](trial-xor.csv) eliminated the repeated
operation tests but still reloaded the last word. Cinder improved
at both widths while Clang's 960-bit case took 3.54% longer than
codeplace. The final kernel returns the lane directly. The two
builds also differ in placement, so the comparison cannot isolate
the cost of store forwarding.

The [first integrated byte scan](trial-sieve.csv) left the last byte
of a completely empty window to the scalar comparison. The generated
loop spilled the advanced index, reloaded it and read the byte again.
Cinder took 11.38% longer than codeplace. The final version tests the
combined masks directly and skips the scalar comparison on a complete
miss. Both versions used the strided stores. A dense input can still
pay for a wide read on every hit. The speedup here applies to the
measured sieve.

Keeping the wide constructor in the typed shift fallback grew Clang's
`w_bigint_shl` from 868 to 1,236 bytes. The [expanded build](expanded.csv)
took 7.05% longer on 256-bit shifts in one 30-round check. Calling the
general dispatch helper for demoted inputs restored the original size
while keeping the shortcut in `w_bit_shl`. The [direct comparison](typed-shift.csv)
of those two builds gave only a 0.38% difference at 256 bits and
[comparing with the starting release](shift.csv) gave 0.02%. These
results do not establish code size or alignment as the cause. The
smaller version also avoids duplicating the constructor.

## Measurement notes

The [core runner](../run.rb) and [flow runner](../dispatch/flow.rb)
execute separate release programs and rotate
their order. Ratios are computed within a round before taking their
median. Times are medians for each program separately, so ratios of
the printed times can differ from the paired percentages. Negative
changes mean less elapsed time. CPU load changed during the session.
Use paired changes within a run for comparisons. The [close-case
repeat](close.csv) includes the sieve, 256-bit parsing and formatting,
recursion and Collatz. It also includes every core case where either
backend came within 5% of Blood or took longer. A median slowdown
of at least 5% versus its previous release with at least seven losses
in ten rounds also qualifies a core case for this repeat.

The increment timer starts inside the program. It includes the operation
selection and construction of the starting value, and stops before
printing. The program computes `(1 << 4096) + 500000`. Tungsten reduces
the counted loop to a checked addition. The [batch driver](../addloops/increment.w)
also tests repeated calls, retaining the original seed when borrowed.
The calls to `w_bit_shl` and `w_bigint_loop_add` remain at the same
offsets (`0x16e0` and `0x1738`) in Clang's `other`. The old
`w_bit_shl` entry unconditionally branched to the general implementation.
The new entry recognizes both integer tags directly. The measurements
include first use of the allocator, so they cannot isolate the branch cost or identify
the cause of the original timing shift with identical IR. The cold
measurement does not give the cost of one arbitrary BigInt increment.
Blood's driver performs the loop and reports 500,002 allocations in
this case.

The [historical replays](replay-xor.csv) compare the saved
[codeplace](../codeplace/README.md) executables with their
[addloops](../addloops/README.md) predecessors. The recovery runs
use that same older release as a reference for the final binaries.
All benchmark programs and Blood executables stayed fixed. The
[checksums of the executables](binaries.csv) identify these releases
and both intermediate builds.

## Verification

The strict release builds of the clean starting commit `c689ca1bb`,
the starting working tree and the final tree all printed
`VERIFIED stage 1 .ll == stage 2 .ll`. The starting working tree
already contained the earlier performance work. Its installed compiler
and suite executables matched the saved codeplace release byte for byte.
I used the saved programs for paired timing because the starting
commit lacked earlier performance changes in the working tree.

* [XOR](../../../spec/numeric/bigint_wide_xor_spec.w) covers prefix
  overlap, high-word cancellation, sign handling, AND and OR.
  [Counted additions](../../../spec/numeric/bigint_counted_add_spec.w)
  use multiplication to check signed shifts, including spill into
  another word and shifts on allocation boundaries.
* [Byte loops](../../../spec/compiler/strided_byte_fill_spec.w) cover
  every lane, view offsets, a short tail, a mutation at the next
  index, multiple conditional arms and empty ranges.
  The [ARM64 test](../../../bits/tungsten-cinder/spec/scalar_peephole_spec.w)
  counts indexed stores and executes generated M3, M3 with unrolling
  disabled, and M5 code. It checks the value of every intervening byte
  and the final index for signed starts and large strides.
* Nine focused specs passed on each release backend. Six also passed
  on the interpreter and Ruby. Cinder's scalar, alignment and callee-save
  checks passed. The foreign call verifier checked 440 runtime declarations
  and 1,579 foreign targets.
* [Full-result checks](check.rb) compared 816 XORs and 53 sieve sizes
  against Ruby per driver, including Blood. A Cinder build targeting
  Apple M2 passed those checks on the M3 Max without the M3 store
  schedule. This tests code selection and correctness only.
  [Arithmetic checks](../codeplace/check.rb) verified 736 additional
  results on each Tungsten backend. [Ownership checks](../addloops/check.rb)
  verified 768 sums and eight loop counts on each, plus the seed and
  overflow guards in the emitted IR.

## Reproduction

Use the [suite setup](../README.md) and the [release build commands](../codeplace/README.md#reproduction)
for the math, flow, append and repeated increment drivers. Keep the
starting release directory before rebuilding. The [Blood dev build](../lifetimes/README.md#blood-build)
uses `82cf7ebee30e37de3a2156f218ef7cfb07cebfff`. The eight Blood
sources and package manifests were compared byte for byte with the
inputs to that build. The runs use the saved release executables.

Run these commands from the project root with the rebuilt suite in
`build/blood` and the earlier release in `$BASELINE`. They reproduce the
focused comparisons and the main matrix. The last command regenerates
the detailed tables from the saved CSVs in this directory.

```sh
export BASELINE BASELINE_LLVM=1 DISPATCH_BASELINE="$BASELINE"
suite=benchmarks/blood
report="$suite/oddwidths"
out=build/blood
dest=build/oddwidths-repeat
mkdir -p "$dest"
TUNGSTEN_BACKEND=cinder TUNGSTEN_LL_DIR="$dest" bin/tungsten --release \
  -o "$dest/scan" spec/compiler/strided_byte_fill_spec.w
"$dest/scan"
SCAN_IR="$dest/strided_byte_fill_spec.ll" ruby "$report/check.rb" "$out"
ruby "$suite/codeplace/check.rb" "$out"
ruby "$suite/addloops/batches.rb" "$BASELINE" "$out" > "$dest/batches.csv"
sed -e 's/kind == "fresh" ? 128 : 8192/8192/' -e 's/(0\.\.20)/(0..60)/' \
  "$suite/addloops/batches.rb" | ruby - "$BASELINE" "$out" > "$dest/long-batches.csv"
widths='^xor-(960|1024|1088)-'
WIDE_WIDTHS=1 RUNS=35 MS=18 FILTER="$widths" ruby "$suite/run.rb" > "$dest/xor.csv"
RUNS=100 FILTER='^increment$' ruby "$suite/run.rb" > "$dest/increment.csv"
RUNS=60 FILTER='^sieve$' ruby "$suite/run.rb" > "$dest/sieve.csv"
ruby "$suite/dispatch/flow.rb" --run-only > "$dest/flow.csv"
ruby "$suite/dispatch/append.rb" --run-only > "$dest/append.csv"
ruby "$suite/dispatch/append.rb" --run-only --pairs > "$dest/pairs.csv"
ruby "$suite/dispatch/append.rb" --run-only --alternating > "$dest/alternating.csv"
RUNS=120 FILTER='^buffer$' ruby "$suite/run.rb" > "$dest/buffer.csv"
(cd "$suite" && sed 's/"Tungsten-Blood. " \* 512/"Tungsten-Blood. " * 4096/' run.rb | \
  RUNS=60 FILTER='^buffer$' ruby -) > "$dest/wide-buffer.csv"
RUNS=10 MS=12 ruby "$suite/run.rb" > "$dest/results.csv"
OUTPUT="$dest" ruby "$suite/placement/repeat.rb"
RUNS=20 MS=19 FILTER="$(ruby "$report/summary.rb" --repeat-filter "$dest")" ruby "$suite/run.rb" > "$dest/close.csv"
WIDE_WIDTHS=1 RUNS=40 MS=23 FILTER="$widths" ruby "$suite/run.rb" > "$dest/confirm-xor.csv"
RUNS=110 FILTER='^increment$' ruby "$suite/run.rb" > "$dest/confirm-increment.csv"
RUNS=60 FILTER='^sieve$' ruby "$suite/run.rb" > "$dest/confirm-sieve.csv"
controls='^(parse-(256|1024)-|xor-(256|4096)-|shl-(256|1024)-)'
RUNS=25 MS=21 FILTER='^shl-(256|1024)-' ruby "$suite/run.rb" > "$dest/shift.csv"
RUNS=30 MS=17 FILTER="$controls" ruby "$suite/run.rb" > "$dest/controls.csv"
TRANSITIONS=8000000 ruby "$suite/dispatch/flow.rb" --run-only > "$dest/dispatch.csv"
ruby "$report/summary.rb" > "$dest/MEASUREMENTS.md"
```

The short increment comparison pools five 20-round runs. The longer
increment check changes only the number of repetitions and rounds in the
timing harness. Both runs execute the same release binaries. The
four-million-byte check uses `--long-byte` with each of the three
append modes, once in the first run and four more times in rotating
order in addition to the three repeats in `placement/repeat.rb`.
For replay and recovery use addloops as the reference and run 30
XOR rounds at 18 ms, 35 sieve rounds and 100 increment rounds.

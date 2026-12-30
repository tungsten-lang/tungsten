# CPU-specific loop alignment and BigInt arithmetic on Apple M3 Max

[All measurements](MEASUREMENTS.md) · [Earlier measurements](../smallwords/README.md) · [Arithmetic tests](../../../spec/numeric/bigint_wide_xor_spec.w) · [Cinder tests](../../../bits/tungsten-cinder/spec/loop_alignment_spec.w)

The largest gain was the **256-bit square**, down 23.0% on Cinder and
22.5% on Clang. The new kernel won all 30 rounds on both backends.
Cinder's 256-bit addition and Clang's 128-bit square each improved
in 29 of 30 rounds. Both backends beat Blood on every row below.

The [30-round comparison](targets.csv) shows median ns/op before and
after. Percentages are medians of the changes within each round, so
they can differ from the change between the two medians. Negative
means faster. The timer includes loading the next operand, producing
the result, observing its low bits and releasing temporaries.

| Operation | Cinder ns/op | Change | Clang ns/op | Change | Blood ns/op |
|---|---:|---:|---:|---:|---:|
| 128-bit square | 6.911 → 6.874 | +0.05% | 6.595 → 6.334 | −4.03% | 16.094 |
| 256-bit square | 10.536 → 8.120 | −22.97% | 9.247 → 7.173 | −22.48% | 26.686 |
| 256-bit add | 7.696 → 7.406 | −3.79% | 6.639 → 6.681 | +0.84% | 13.091 |
| 1,024-bit XOR | 9.942 → 8.470 | −14.57% | 8.890 → 7.715 | −12.43% | 14.594 |
| 4,096-bit XOR | 15.157 → 13.325 | −12.29% | 13.687 → 12.349 | −9.53% | 22.753 |
| 16,384-bit XOR | 35.395 → 33.818 | −4.35% | 34.231 → 32.989 | −3.62% | 56.589 |
| 65,536-bit XOR | 117.123 → 114.981 | −1.53% | 115.314 → 114.300 | −0.46% | 279.717 |

A separate [25-round comparison](recovery.csv) against the earlier
fast build found a 0.07% difference on Cinder's 256-bit add and 0.20%
on Clang's 128-bit square. Each won 12 of 25 rounds, effectively
recovering its previous speed. The 256-bit square and the three
previously slower XOR widths from 1,024 to 16,384 bits beat that
earlier build on both backends.

## Broader results and tradeoffs

Each backend recorded lower paired median time than Blood on **144
of 144 matched cases**. The count includes small differences and
loops a compiler can fold away. It excludes both dynamic receiver
tests, which have no equivalent Blood program here. In a separate
[30-round repeat](confirm.csv), Cinder took 2.86% less time than Blood
on 256-bit parsing, 1.33% less on formatting and 2.69% less on the sieve.

The table gives ns per operation or per logical byte, with paired
changes against the preceding release. Parsing pools the relevant
[targets](targets.csv), [recheck](recheck.csv) and [confirmation](confirm.csv)
rounds after normalizing each sample by its iteration count.
[Dispatch](flow-long.csv) used eight million calls per round.
[Appends](MEASUREMENTS.md#one-byte-appends) used four million bytes
per round and pooled 20 rounds with 60 repeats. This benchmark
reserves the buffer and observes it after the loop, allowing the
compiler to combine individual appends into bulk fills.

| Operation | Rounds | Cinder | Change | Clang | Change | Blood |
|---|---:|---:|---:|---:|---:|---:|
| 256-bit parse | 80 | 26.138 | +0.66% | 22.756 | −0.12% | 26.899 |
| 1,024-bit parse | 50 | 95.215 | +1.11% | 91.760 | +0.28% | 149.859 |
| Single-class dispatch | 20 | 2.784 | −0.21% | 2.729 | −0.06% | — |
| Alternating dispatch | 20 | 3.176 | −0.32% | 3.000 | +0.20% | — |
| One-byte append | 80 | 0.0503 | −1.22% | 0.0509 | −1.23% | 0.9013 |

Across 80 rounds of 256-bit addition, including the [nine-width
check](widths.csv), Cinder used 3.64% less time and Clang used 0.32%
more. At 128 and 192 bits both backends stayed within 0.3%. The
1,600-bit case took 2.14% longer on Cinder. Its [increment workload](confirm.csv)
also took 7.53% longer in the repeat, about 0.3 microseconds on a
roughly five-microsecond loop. The initial 256-bit Clang left-shift
loss fell to a 0.19% gain in that repeat.

## Checking the results after a concurrent change

The main run used `89226baf2` plus the local changes. A separate
change to BigInt division landed at `223c31e6f` after those timings.
We rebuilt both backends and ran [20 more paired rounds](current.csv)
against the same preceding release. The 256-bit square still took
22.74% less time on Cinder and 23.06% less on Clang. The 128-bit
square was within 0.33% on Cinder and improved 3.23% on Clang.
The 256-bit add improved 3.36% and 0.15% respectively. Both backends
retained gains for every measured XOR width from 1,024 to 65,536 bits.

In a separate 20-round check of the rebuilt programs, [parsing](parse-current.csv)
stayed within 0.6% at both widths. [Single-class and alternating
dispatch](flow-current.csv) stayed within 0.75%. A [single one-byte
append](byte-current.csv) took 0.46% more time on Cinder and 1.26%
less on Clang. Both backends kept the bulk fill.

An extra [high-bit sparse switch](flow-25-long.csv) took 7.76% longer
on Cinder at eight million transitions. The [rebuilt program](flow-25-current.csv)
was within 0.62% of the preceding release (1.265 ns versus 1.258 ns).
All 38 instructions in the Cinder loop matched across builds. Its start
moved from offset 48 modulo 64 to 0, then back to 48. In the rebuilt
[alignment control](flow-25-control.csv) both variants started at 48.
Eight-byte alignment took 1.67% less time on Cinder and 1.73% more on
Clang. These results suggest sensitivity to code placement, but do
not establish a penalty from the alignment policy itself.

## Where the time went

[Replaying the saved programs](reproduce.csv) reproduced the slowdown in
both Clang squares (+3.93% at 128 bits and +4.15% at 256 bits), Cinder
256-bit addition (+3.98%) and wide XOR (+1.59% to +4.32% on Clang and
+1.82% to +3.82% on Cinder). The two reference builds are the saved
executables from [smallwords](../smallwords/README.md) and, for
recovery, [placement](../placement/README.md). They include working-tree
changes outside Git HEAD.

* **128-bit square.** The [earlier placement experiment](../smallwords/README.md#placement-experiment)
  moved the loop while holding its instructions and call targets fixed.
  The penalty at the new offset matched the observed loss. The
  [Clang sweep](clang-align.csv) here varied the minimum alignment
  across the entire preceding program, keeping the IR fixed. Moving
  from four to eight bytes reduced time by 4.5% and 3.3% for the two
  squares. The larger floors gave no consistent extra benefit. The
  two-word arithmetic itself is unchanged.
* **256-bit square.** The [macOS ARM64 leaf](../../../core/numeric/big_int/limb_kernels.w)
  loads the four words with two paired loads. It accumulates six
  distinct off-diagonal products before doubling the cross terms, adds
  the four squares and writes eight words in four pairs. It publishes
  the normalized length of seven or eight words and returns the tagged
  result. This removes input reloads and a separate finishing call.
* **Wide XOR.** The [raw entry](../../../core/numeric/big_int_bitwise.w)
  and [typed operator](../../../core/numeric/big_int.w) send equal
  positive magnitudes wider than eight words to the same
  [ARM64 runtime function](../../../core/runtime/bigint_rt.w).
  It allocates from the existing pool, calls the vector kernel and
  publishes the size in one frame. Only a zero top word needs a
  normalization scan. The four-word path stays separate.
* **256-bit addition.** The two previous Cinder loops both started at
  offset 52 modulo 64. Caller alignment alone cannot explain the loss.
  The fixed-width dispatch in [BigInt addition](../../../core/numeric/big_int.w)
  now tests four words first, skipping two compare/branch pairs on
  that path. The new layout also moves the loop and its callees, so
  the end-to-end result combines those effects.

## Alignment policy and controls

The [Clang driver](../../../compiler/lib/driver/link.w) uses
`-falign-loops=8` for native release `-O3` on Apple M3 Max. Debug,
cross, lower optimization levels, other CPU targets and explicit
alignment options retain their own settings. [Cinder](../../../bits/tungsten-cinder/lib/cpu.w)
enables `macho-loop-align=8` for the same chip profile on ARM64
Mach-O at `-O3 --no-debug`. Four bytes is the default elsewhere.
The profile requires a compatible linker text alignment.

Cinder uses the register allocator's dominance checks to find natural
loop headers. Rotated and vectorized loops mark the actual branch
target after setup. At most one NOP precedes each header, and the
backedge skips it. The runtime archive and LTO object keys include
the complete tuning profile. Changing only this knob produced
different machine code for identical IR. Switching back reused the
previous LTO object and reproduced the binary byte for byte.

Linked loop starts in `big_ops` are shown modulo 64. The new Cinder
function grew from 34,176 to 34,288 bytes, with 28 more NOPs.
The executable file size was unchanged within each backend.
Clang can also realign other blocks when its loop floor
changes. These whole-program observations do not isolate one
particular instruction or hardware effect.

| Operation | Cinder 4 → 8 | Clang 4 → 8 |
|---|---:|---:|
| Multiply | 60 → 24 | 32 → 8 |
| Square | 32 → 0 | 4 → 0 |
| XOR | 4 → 8 | 16 → 16 |

The [Cinder layout trial](layout.csv) used 15 rounds and identical
program IR. Delaying alignment until after checking for a specialized
emitter left the entry guard on its previous boundary. This saved
64 bytes in the driver, but slowed 128-bit multiplication by 3.1% and
128-bit squaring by 3.8% against the preceding build. Aligning the
original header before guards as well as the rotated backedge brought
both within 0.2% of the preceding build and sped up 256-bit addition
by 2.7%. The pilot and rebuilt release binaries were byte-identical
and were timed independently.

The last two alignment tables compare the new arithmetic at four bytes
(`unaligned`) with eight bytes (`new`) alongside the preceding
saved release (`final`). The input IR matched byte for byte within
each backend. The [initial sweep](clang-align.csv) used 13 shuffled
rounds. Each [Cinder](cinder-align.csv) and [Clang](clang-control.csv)
control used 19 shuffled rounds, following full-value checks and a
warm-up. An earlier attempt at the controls ran under severe system
load and used the delayed Cinder layout. We repeated both complete
runs with the final release and matching four-byte controls.

With the final arithmetic held fixed, eight-byte alignment saved
3.96% and 4.21% on the two Clang squares. Clang's 1,024-bit XOR
improved 8.20% even though the caller loop kept the same offset
modulo 64. Other functions and branch targets moved too. On Cinder
all ten on/off differences were under 1%. The Cinder addition and
wide XOR gains survived with padding disabled.

## Verification

The clean checkout of `67b6129d3`, the starting working tree and both
builds at `89226baf2` and `223c31e6f` with the local changes all reported
`VERIFIED stage 1 .ll == stage 2 .ll`. The main build includes a
concurrent change to Cinder's TLS register allocation. Rebuilding
the selected layout produced the same arithmetic executable as
the earlier pilot. The call contract verifier checked 440 runtime
declarations and 1,578 foreign targets.

* Six specs ran on each of Cinder, Clang, the interpreter and Ruby.
  Twelve more native specs per backend covered direct arithmetic
  comparisons and reopened methods. The four-word square passed
  100,000 differential cases per backend. A separate local test
  compared the leaf and result header against one million products
  from a schoolbook reference using 128-bit intermediates.
* [Full-value checks](check.rb) exercise both signs, carry propagation,
  irregular widths, cancellation down to zero and the inline integer
  boundary. The IR checks cover the two wide XOR routes and the
  ten-product square with two paired input loads and four paired
  result stores.
* The [driver test](profiles.rb) checks Clang's native, explicit CPU,
  O2 and override flags. It changes only the profile contents in
  place and checks that Cinder reproduces the original program
  after switching from eight to four and back to eight bytes.
* [Cinder tests](../../../bits/tungsten-cinder/spec/loop_alignment_spec.w)
  cover the profile, opt-outs, conditional and unconditional branches,
  relocation offsets, a rotated call loop and a regular header. The
  acyclic fixture has a backward branch in source order. It must
  receive no loop alignment. Scalar fixtures passed at O0, O2 and O3.
  The linker warned that the fixtures targeted macOS 27.3.1 while
  the harness linked for 27.3.

## Reproduction

The machine was an Apple M3 Max running macOS with Homebrew Clang
23.1.7. Both Tungsten backends compiled the same source in release
mode. Clang here denotes Tungsten through LLVM and Clang. The
[Blood dev build](../lifetimes/README.md#blood-build) was pinned to
`82cf7ebee30e37de3a2156f218ef7cfb07cebfff`. We reused the release
binaries after comparing all eight source files and package manifests
byte for byte. The benchmark runs execute those programs anew.
The Mac switched to battery power during the study. Compare paired
times within each run and treat small differences cautiously.

Save the release executables, including the subdirectories for flow
and append tests, before changing the toolchain. Follow the
[driver setup](../README.md) and run from the repository root.

```sh
bin/tungsten build --strict --release --no-bits
report=benchmarks/blood/loopgrid
export TUNGSTEN_INCREMENTAL=0 TUNGSTEN_LL_DIR="$PWD/build/loopgrid/ir"
mkdir -p "$TUNGSTEN_LL_DIR"
ruby benchmarks/blood/build.rb w llvm
M3_MAX_IR="$TUNGSTEN_LL_DIR/match.ll" ruby "$report/check.rb"
ruby "$report/profiles.rb"
export BASELINE=/path/to/preceding-build BASELINE_LLVM=1
export DISPATCH_BASELINE="$BASELINE"
filter='^(square-(128-128|256-256)|xor-(256-256|1024-1024|4096-4096|16384-16384|65536-65536)|add-256-256|mul-(128-128|256-256)|parse-256-256)$'
RUNS=30 MS=20 FILTER="$filter" ruby benchmarks/blood/run.rb
BASELINE=/path/to/earlier-build RUNS=25 MS=20 FILTER="$filter" ruby benchmarks/blood/run.rb
RUNS=20 MS=16 FILTER="$filter" ruby benchmarks/blood/run.rb
RUNS=20 MS=18 FILTER='^parse-(256-256|1024-1024)$' ruby benchmarks/blood/run.rb
RUNS=10 MS=12 ruby benchmarks/blood/run.rb
filter='^(add-256-256|square-128-128|mul-128-128|xor-256-256|shl-256-256|format-256-256|sieve|increment|parse-(256-256|1024-1024))$'
RUNS=30 MS=22 FILTER="$filter" ruby benchmarks/blood/run.rb
FIXED_WIDTHS=1 RUNS=20 MS=14 FILTER='^add-' ruby benchmarks/blood/run.rb
```

For the alignment controls, use the same benchmark source and
release settings. Keep a separate executable and IR for each variant.

```sh
work=$(mktemp -d)
mkdir -p "$work/new" "$work/unaligned"
echo macho-loop-align=4 > "$work/off.tune"
cp build/blood/w build/blood/llvm "$work/new/"
CINDER_TUNE_FILE="$work/off.tune" TUNGSTEN_BACKEND=cinder \
  bin/tungsten --release -o "$work/unaligned/w" build/blood/match.w
TUNGSTEN_CLANG_OPT="-O3 -falign-loops=4" TUNGSTEN_BACKEND=clang \
  bin/tungsten --release -o "$work/unaligned/llvm" build/blood/match.w
for exe in w llvm
do
  TRIALS=19 ruby "$report/alignment.rb" "$work/unaligned/$exe" "$work/new/$exe" "$BASELINE/$exe"
done
```

For the five-way sweep, use the preceding sources and
`TUNGSTEN_CLANG_OPT="-O3 -falign-loops=$size"` at 4, 8, 16, 32 and
64 bytes, then pass the five binaries to `alignment.rb` in that order.
The default is 13 rounds.

Use the [dispatch drivers](../dispatch/README.md) for calls, branches
and literal writes. The high-bit control uses `CASE_SHIFT=25` and
`TRANSITIONS=8000000` with `flow.rb`. For its alignment comparison
set `DISPATCH_BASELINE` to the four-byte build.

Run `ruby benchmarks/blood/loopgrid/summary.rb`
to validate the saved CSVs and regenerate [the tables](MEASUREMENTS.md)
on standard output.

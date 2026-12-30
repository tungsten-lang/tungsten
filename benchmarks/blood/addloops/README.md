# 1,600-bit addition, counted increments and sparse switches

[Measurements, paired comparisons and raw samples](MEASUREMENTS.md)

We ran Tungsten with Cinder and with LLVM and Clang 23.1.7 against
Blood dev `82cf7ebee` on the same Apple M3 Max. All binaries used
release builds. Percentages report median changes in elapsed time
within paired rounds. Negative means faster. Timings are medians of the individual samples, so their
ratio can differ from the paired change. Concurrent CPU use was high
and varied substantially, especially during the intermediate build
controls. Compare programs in the same rounds. Small margins, cold
allocations and loops that can fold away deserve particular caution.

## Results

| Workload | Cinder before → final | Paired change | Clang before → final | Paired change | Blood |
|---|---:|---:|---:|---:|---:|
| Add 1,600 bits, ns | 13.89 → 12.87 | −7.08% | 13.40 → 11.96 | −11.12% | 26.19 |
| Increment 500,000 times, µs total | 5.416 → 5.458 | +1.66% | 6.291 → 3.500 | −44.30% | 12,506 |
| Parse 256 bits, ns | 29.25 → 29.39 | +0.46% | 25.47 → 25.40 | −0.86% | 30.24 |
| Append one byte, ns per byte | 0.0609 → 0.0614 | −0.28% | 0.0617 → 0.0608 | −0.72% | 0.9966 |

Across [90 rounds](MEASUREMENTS.md#focused-repeats), Cinder won
83 against the starting build on 1,600-bit addition. It also used
8.26% less time than [loopgrid](loopgrid-add.csv) and 6.17% less
than [smallwords](smallwords-add.csv) in direct comparisons.
At 256 and 1,536 bits the paired changes on Cinder were both
within 0.12%. The 320- and 1,088-bit additions also benefited
from the new variable-width path.

The increment result depends on what runs between measurements.
With five Cinder binaries in [balanced order](cold.csv), the final
build took **4.874 µs** against 5.208 µs for the starting build
(−6.63%, 160 wins in 200). It also used 7.93% less time than
loopgrid and 23.32% less than smallwords. With Blood and Clang
interleaved, it was **1.66% slower** than the starting build,
1.16% faster than [loopgrid](loopgrid-inc.csv) and 17.90%
faster than [smallwords](smallwords-inc.csv). The original loss
against smallwords is gone in both tests. The mixed run gives
no evidence of a consistent cold-start gain over the new baseline.

The [repeated function test](batches.csv) isolates a missed
optimization. With a fresh seed, each batch of about 500,000
increments fell from 1.588 ms to **123 ns** on Cinder and from
157 µs to 101 ns through Clang. The compiler can combine the
increments into a single operation. Borrowed seeds and long carry
chains already benefited from batching and improved by 10.75%
and 4.85% on Cinder.

The main comparison includes [120 core workloads](results.csv),
[nine flow cases](flow.csv), [seven literals](append.csv),
[seven pairs](pairs.csv) and [one alternating pair](alternating.csv).
Cinder used less time than Blood in **143 of 144**, and Tungsten
through Clang in **144 of 144**. Cinder took 0.80% longer than
Blood on the sieve. A [20-round repeat](close.csv) put it 0.94%
ahead. Formatting at 256 bits was also close, with a 0.12% lead
in that repeat. These counts include near ties and loops that
the compiler can eliminate completely.

Decimal parsing stayed within 0.7% on Cinder at both 256 and
1,024 bits. The single-byte literal, pair and alternating-byte
paths all kept the bulk fill. The table shows time per logical
byte over four million bytes, with 160 paired rounds. Across the
three forms Cinder's changes ranged from −0.28% to +1.41%.
Shorter runs of 400,000 bytes varied more, including +3.43% for
alternating bytes on Cinder and +7.92% for pairs through Clang.
The eight-million-call dispatch controls stayed within 0.4% on
Cinder and improved on Clang.

### Remaining costs

The high-bit sparse switch took **6.82% more time** on Cinder.
The [placement experiment](README.md#sparse-switch-placement) below found
that the effect depends on which bits drive the branches.

Cinder's 1,024-bit XOR was stable (−0.32%). Clang's took 7.55%
more time in 70 rounds. An [additional 20-round run](arithmetic-repeat.csv)
found the same direction (+7.00%). Clang's 65,536-bit formatting and
65,536-by-32,768-bit remainder also took longer in both the main run
and the repeat (+16.75% and +6.21% respectively in the repeat).
The large Cinder multiplication losses in the main run reversed
at both 32,768 and 65,536 bits. The wide arithmetic timings varied
substantially between runs. These measurements alone do not identify
a cause for the Clang losses.

## Reproducing the earlier results

The [previous measurements](../loopgrid/README.md) reported Cinder
taking 2.14% longer on 1,600-bit addition and 7.53% longer on the
increment run. The exact saved binaries gave a smaller [addition
difference](replay-widths.csv) of +0.63% over 30 rounds. The
[increment difference](replay-increment.csv) reversed to −14.70% over
40 rounds. The high-bit [sparse switch](replay-switch.csv) was
consistently slower, +11.04% here and +7.76% previously.

In the raw comparisons, `smallwords` is the earlier release,
`loopgrid` is its successor and `before` is a fresh build of the
working tree at the start of this investigation. The replay files
compare loopgrid with smallwords. The starting files compare before
with loopgrid. Files prefixed with either release name compare the
final build with that release directly. The early runs include the
arithmetic changes and precede the dispatch change. The late runs
include the explicit TLS lookup with Cinder folding it during
constant folding, after inlining. The final compiler folds it
before inlining and value numbering.

## What changed

### Equal-width addition

1,600 bits occupy 25 64-bit words. The 24-word kernel is unrolled.
At 25 words, Cinder used to enter an out-of-line function, select
the 32-word pool, call the allocator, unpack the tagged pointers
and call the carry kernel. This explains the discontinuity at 25
words even when code placement changes.

On Apple M3 Max, the [generic kernel](../../../core/numeric/big_int/limb_kernels.w)
now tail-branches to [a runtime helper](../../../core/runtime/bigint_rt.w)
that checks the thread-local pool and publishes the length in one
frame. A hit skips the allocation-class branches and the separate
allocator call. The existing carry kernel still does the arithmetic.
The spare word holds either zero or one, and only a carry contributes
to the logical length. This covers all variable positive equal widths
starting at five words. The fixed paths for 2, 3, 4, 8, 16 and 24
words are unchanged. The runtime exports the symbol on every target
so that a generic bootstrap runtime can link a CPU-specific caller.
Only the measured target selects it.

### Counted additions and ownership

The [standard increment workload](../run.rb) already combined the
500,000 increments. Its timer includes constructing `1 << 4096` and
the first allocation. The [ownership pass](../../../compiler/lib/ownership.w)
now recognizes two inline integers shifted directly into a private
accumulator with a single use and no intervening operations. Both
the update and release guards use the same ownership decision.
An aliased or borrowed seed stays protected. For a borrowed positive
multiword seed and a positive inline addend, the runtime adds into
new storage and propagates carries as necessary. The input stays
unchanged. A single-word left shift now writes the one or two
significant words directly after the zero prefix.

A [separate repeated test](increment.w) found a bigger difference.
With the seed created inside a function and a local integer bound,
the earlier chunking pass hid the constant increment from the later
loop reduction. The old program tested for overflow on every step.
[Lowering](../../../compiler/lib/lowering/control_flow.w) now fills
the pending sum directly for a private BigInt accumulator with a
positive literal step and an independent unit-stride signed 64-bit
counter. It checks for entry before subtracting, compares the
unsigned distance against the inline integer limit divided by the
step, and preserves the final counter. Large totals use the usual
overflow-checking loop. Captured state, extra observations and
reopened operators do not qualify for this shortcut.

The repeated test varies the count from 500,000 through 500,003,
checks the low bits and verifies the full original seed. The
borrowed and carry variants exercise ordinary and all-ones seeds.
Blood's standard driver performs an actual addition in every
iteration and reports 500,002 heap allocations. These loop timings
measure how well the implementation can remove repeated work.
Use the addition rows to compare the cost of individual additions.

### Dynamic calls

The [first eight-million-call run](early-switch-15.csv) exposed a
9.98% Clang slowdown for one receiver class and 20.56% for two.
The [two-million-call control](early-flow.csv) reproduced both.
The loop and cache lookup still had the same instruction sequence
and the same offsets modulo 64. A change of placement alone did
not establish the cause. The disassembly did show one unnecessary
indirect call to resolve the thread-local cache base per iteration.

Both [emitter paths](../../../compiler/lib/emitter/runtime_instructions.w)
now express that lookup with `llvm.threadlocal.address.p0` so LLVM
can move it. In the final linked Clang executable the lookup is at
`receiver_loop + 0x64`, before the backedge target at `+0x88`.
The [Cinder optimizer](../../../bits/tungsten-cinder/lib/ll_opt.w)
folds the intrinsic on the method-cache symbol back into its existing
constant-offset address calculation before inlining. Cinder biases x28 in the
prologue and passes it straight to the call site. The cache entries,
receiver tests, atomic reads and actual method calls stay dynamic.

Doing that during ordinary constant folding was too late. The
extra instruction could already affect inlining and value numbering.
In a [five-build comparison](cold-late.csv), that iteration (the
column named `final` in that file) took 3.87% more time on
increment than the arithmetic-only binary (`early`). Folding the
address before those passes reproduced the arithmetic-only Cinder
benchmark executable byte for byte while retaining the LLVM change.
We compared all eight Cinder binaries with the arithmetic-only
build and all eight Clang binaries with the late-fold build. Each
pair was byte-identical. The final runs timed them together.

In the final [eight-million-call test](switch-15.csv) the paired
changes for one and two receiver classes were +0.28% and +0.40%
on Cinder, −14.87% and −17.54% through Clang. In the shorter
[two-million-call test](flow.csv) they were −0.01% and −0.29%
on Cinder, −15.06% and −18.13% through Clang. Clang won all 20
long rounds for each receiver pattern. Cinder stayed within 0.4%
for both patterns at both lengths.

## Sparse switch placement

Cinder's seven-key switch has a 38-instruction loop. A miss takes
a short route through those instructions. The mask shift tests the
key modulo 64. A possible hit still needs the complete comparisons
because, for example, −57 and 71 share the low six bits of 7.

```asm
; Linked Cinder, measure + 0x2e0, high-bit variant
loop:
    ubfx  x14, x19, #25, #6
    lsr   x10, x27, x14
    tbz   w10, #0, miss
    ; comparisons, hit arms and branches to join
miss:
    mov   x21, #83
join:
    madd  x14, x19, x26, x21
    ubfx  x19, x14, #0, #31
    add   x20, x20, #1
    cmp   x20, x22
    b.lt  loop
```

These are the linked addresses of `ubfx` in the ordinary releases.
For each shift separately, the 38 words from `ubfx` through `b.lt`
were identical between builds.

| Binary | Start | Start modulo 64 |
|---|---:|---:|
| smallwords | `0x1001029b0` | 48 |
| loopgrid | `0x100102d00` | 0 |
| before | `0x100102b70` | 48 |
| arithmetic changes | `0x100102d00` | 0 |
| late fold | `0x100102ca0` | 32 |
| final | `0x100102d00` | 0 |

The [builder](build_offsets.rb) changes a private copy of Cinder.
It inserts 0, 2, …, 14 NOPs in the function prologue, outside the
timer. The [runner](switch.rb) checks the linked addresses, instruction
words and backedge and tests four initial states against a Ruby
reference. It shuffles the order of the 24 executables in each round.
Each sample measures four million dependent transitions. The [complete
sweeps](MEASUREMENTS.md#sparse-switch-placement) include two with the
starting compiler, one after the arithmetic changes, one with the
late fold and one with the final compiler. The three rows select
windows starting at bits 4, 15 and 25 of the same recurrence.

Across **112 paired rounds per bit window**, moving the loop from
offset 0 to 48 reduced elapsed time by 5.43% on high bits, 2.10% on
middle bits and 0.01% on low bits. Offset 48 beat zero on high bits
in 83 of 112 rounds. Moving from 0 to 32 saved 4.82% on high bits
and 0.35% on middle bits, and cost 0.09% on low bits. The same
instructions see different branch histories as the bit window
changes. The high-bit result is sensitive to placement, while the
low-bit result is close to flat.

Against the starting build at offset 48, the final build at offset
zero took **6.82% more time** on [high bits](switch-25.csv) and won
only two of the 20 rounds. The two releases took 1.431 and 1.529 ns
per transition respectively. Clang took 1.077 ns and Blood took
3.488 ns. Cinder's other changes over eight million transitions
were +1.55% on [middle bits](switch-15.csv) and +0.34% on
[low bits](switch-4.csv). The [intermediate binary at
32](late-switch-25.csv) split its high-bit comparison ten rounds
apiece.

Code placement explains part of the high-bit slowdown. The experiment
covers only one switch shape and the best position varies by input
and run. The production compiler keeps this CPU's eight-byte alignment.
Forcing a specific offset modulo 64 would add padding, require a
stronger alignment guarantee at link time and extrapolate beyond
the evidence here. No experimental padding ships.

## Checks and reproduction

On this Apple M3 Max, both the clean checkout of `3cc77c980` and the
starting worktree printed `VERIFIED stage 1 .ll == stage 2 .ll`.
The final strict build printed the same line. The final tree includes
the concurrent Cinder Mach-O TLS alignment change `07da4f4a7`.
Comparisons measure the complete binaries, so a small layout effect
cannot be uniquely attributed to the arithmetic edits.

* The [new arithmetic spec](../../../spec/numeric/bigint_counted_add_spec.w)
  covers signed shifts, carry chains, zero trips, final indices,
  observation of intermediate values and the boundary between a
  single batch and overflow fallback. [Ownership tests](../../../spec/compiler/loop_add_reuse_spec.w)
  protect borrowed values and aliases across the loop. The
  [generic differential test](../../../spec/compiler/bigint_addsub_equal_generic_source_c_differential_spec.w)
  checks sums, both subtraction orders and signed sizes on 85,500
  pairs per backend. It covers 5 through 25 words and 31 through 33.
* [Independent checks](check.rb) compare 768 full sums and eight
  increment counts per native backend with Ruby integers. The IR
  checks verify the fused add, ownership and release guards, as well
  as the guarded reduction and the original overflow fallback.
* The [switch test](../../../spec/compiler/case_switch_result_spec.w)
  covers hits, misses and keys displaced by ±64. The
  [emitter test](../../../spec/compiler/function_emit_ic_layout_spec.w)
  catches stale slot numbers. The [Cinder cache fixture](../../../bits/tungsten-cinder/spec/cinder_spec.w)
  tests direct and explicit thread-local addresses, a dynamic index
  and the loop-invariant code motion opt-out.
* Focused checks included 16 specs per native backend and six each
  through the interpreter and Ruby, the Cinder alignment, TLS,
  callee-save and scalar peephole checks, the cache fixture, the
  scalar selector proof, fast versus canonical bootstrap parsing
  and the foreign-call contract verifier.

The host runs macOS with Homebrew Clang 23.1.7. Clang denotes
Tungsten through LLVM and Clang, using the same source as Cinder.
The [Blood dev binaries](../lifetimes/README.md#blood-build) were
pinned to `82cf7ebee30e37de3a2156f218ef7cfb07cebfff`. We checked
all eight program sources and package manifests byte for byte
against the pinned inputs and ran the existing release binaries
again. The two dynamic receiver cases have no equivalent in this
Blood harness.

Save a copy of the initial release binaries and subdirectories from
`build/blood` before changing the compiler, including the repeated
increment program built below. Use the [main driver](../README.md)
and [dispatch setup](../dispatch/README.md) to build Blood and
the flow and append variants. Run from the repository root.

```sh
bin/tungsten build --strict --release --no-bits
report=benchmarks/blood/addloops
out="$PWD/build/blood"
export TUNGSTEN_INCREMENTAL=0 TUNGSTEN_LL_DIR="$out"
ruby benchmarks/blood/build.rb w llvm
for backend in cinder clang
do
  TUNGSTEN_BACKEND="$backend" bin/tungsten --release -o "$out/inc-$backend" "$report/increment.w"
done
M3_MAX_IR="$out/match.ll" BATCH_IR="$out/increment.ll" ruby "$report/check.rb" "$out"
export BASELINE=/path/to/saved-binaries BASELINE_LLVM=1
export DISPATCH_BASELINE="$BASELINE"
ruby "$report/batches.rb" "$BASELINE" "$out"
FIXED_WIDTHS=1 RUNS=30 MS=19 FILTER='^add-(1600|1536|1088|256|320)-' ruby benchmarks/blood/run.rb
FIXED_WIDTHS=1 RUNS=20 MS=15 FILTER='^add-' ruby benchmarks/blood/run.rb
FIXED_WIDTHS=1 RUNS=40 MS=26 FILTER='^add-(1600|1536|256)-' ruby benchmarks/blood/run.rb
RUNS=80 FILTER='^increment$' ruby benchmarks/blood/run.rb
RUNS=120 FILTER='^increment$' ruby benchmarks/blood/run.rb
RUNS=30 MS=19 FILTER='^(parse-(256|1024)-|shl-(256|4096)-|square-256-|xor-1024-)' ruby benchmarks/blood/run.rb
RUNS=40 MS=28 FILTER='^(parse-(256|1024)-|shl-256-|square-256-|xor-1024-)' ruby benchmarks/blood/run.rb
RUNS=10 MS=12 ruby benchmarks/blood/run.rb
for shift in 4 15 25
do
  CASE_SHIFT=$shift TRANSITIONS=8000000 ruby benchmarks/blood/dispatch/flow.rb --run-only
done
ruby benchmarks/blood/dispatch/flow.rb --run-only
ruby benchmarks/blood/dispatch/append.rb --run-only
ruby benchmarks/blood/dispatch/append.rb --run-only --pairs
ruby benchmarks/blood/dispatch/append.rb --run-only --alternating
OUTPUT="$out" ruby benchmarks/blood/placement/repeat.rb
ruby "$report/build_offsets.rb" "$out/variants"
LLVM_OBJDUMP=/opt/homebrew/opt/llvm/bin/llvm-objdump SAMPLES=24 ruby "$report/switch.rb" "$out/variants"
ruby "$report/summary.rb"
```

Repeat the three append commands with `--long-byte` to measure
four million bytes. For the byte check, run four more
sets of the three long-byte commands, rotating which comes first
and numbering each set of rounds consecutively.
The historical comparisons set `BASELINE` to
the respective saved build and use 25 rounds of 1,600-bit addition
and 60 rounds of increment. The final command validates the CSV
files stored alongside this report and writes the tables to stdout.

For the Cinder-only order control, give the five saved executables
to [cold.rb](cold.rb) in chronological order. Each randomized block
uses all five cyclic rotations after a warm-up block. Each sample
starts a fresh process, verifies the entire 4,097-bit result and
records the time inside the program, excluding launch and printing.

```sh
ruby "$report/cold.rb" "$smallwords/w" "$loopgrid/w" "$BASELINE/w" "$late/w" "$out/w"
```

The additional [20-round repeat](close.csv) includes the five
workloads near the boundary during the intermediate run and all
main-driver cases where either backend took at least 95% of Blood's
time in paired medians over all ten rounds. Its selection is
reproducible from `results.csv` and leaves the main counts intact.

```sh
filter=$(ruby "$report/summary.rb" --repeat-filter)
FILTER="$filter" RUNS=20 MS=20 ruby benchmarks/blood/run.rb
```

A separate [arithmetic repeat](arithmetic-repeat.csv) rechecks
the BigInt cases that took at least 5% more time on either backend
than at the start of this change in the main run.

```sh
RUNS=20 MS=20 FILTER='^(mul-(32768|65536)-|square-65536-|rem-65536-32768|format-65536-|pow5-256-|xor-1024-)' ruby benchmarks/blood/run.rb
```

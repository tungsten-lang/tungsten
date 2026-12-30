# Clang arithmetic and Cinder sparse switches on Apple M3 Max

[Paired measurements](MEASUREMENTS.md) · [Executable hashes](binaries.csv) ·
[Previous results](../addloops/README.md)

All times are for release binaries on the same Apple M3 Max.
Clang means the same Tungsten program compiled through LLVM and
Clang 23.1.7. Blood is the pinned dev release `82cf7ebee`.
The starting release is the final build from addloops.

## Results

| Operation | Cinder before → after | Change | Clang before → after | Change | Blood |
|---|---:|---:|---:|---:|---:|
| XOR, 1,024 bits | 8.65 → 7.80 ns | −9.77% | 8.60 → 7.57 ns | −12.33% | 14.83 ns |
| Decimal output, 65,536 bits | 155.81 → 140.33 µs | −10.19% | 151.93 → 137.78 µs | −9.51% | 2,347.47 µs |
| Remainder, 65,536 by 32,768 bits | 46.40 → 43.60 µs | −5.56% | 45.16 → 42.79 µs | −5.88% | 300.47 µs |
| Sparse switch, bits 25–30 | 1.393 → 1.215 ns | −11.70% | 0.969 → 0.942 ns | −2.39% | 3.166 ns |

The [25-round run](targets.csv) and [40-round confirmation](confirm.csv)
used identical programs with different calibration targets. Both
Tungsten backends beat their previous releases in every paired XOR
and large formatting round. Cinder won 56 of 65 remainder rounds
and Clang won 58.

Changes are medians of elapsed-time ratios within paired rounds,
with each round weighted equally. Negative means faster. The times
in the table are medians for each program separately. Their ratios
can differ from the paired changes. Programs ran in rotating order
and shared the same inputs and iteration count within a round.
Machine load varied considerably. Compare within the same run.

The high-bit loop won all 40 Cinder rounds over eight million
transitions per sample. It still took longer than Clang's loop.
The comparison pools the [first](switch-25.csv) and
[second](repeat-25.csv) 20-round sets. Using bits 4–9 instead
left Cinder essentially unchanged (−0.03%). Bits 15–20 improved
by 1.58% on Cinder.

The [120 core cases](results.csv), [nine comparable flow cases](flow.csv)
and 15 tests of [single literals](append.csv), [pairs](pairs.csv) and
[alternating bytes](alternating.csv)
gave Cinder **143 wins in 144** and Clang **144 in 144** against Blood.
The sieve took 0.44% longer on Cinder than on Blood, both in the main
comparison and in the [20-round repeat](close.csv). That margin is
small. The other four close comparisons kept their direction, including
256-bit decimal formatting, which favored Cinder by only 0.41% in the
repeat. Counts include near ties and recurrences a compiler can fold
away. They describe these workloads and this machine.

### Fast paths and controls

The first implementation made 1,024-bit formatting 5.68% slower
on Cinder in a [30-round check](pre-stack.csv). Avoiding the temporary
heap buffer at the leaves brought time down to 345.27 ns from the
starting release's 351.55 ns (−1.62% paired). Clang went from 308.97
to 290.10 ns (−5.81%). Across the [25](targets.csv) and
[30](controls.csv) rounds the 4,096-bit formatting time stayed
within 0.5% on both backends.

We disassembled the saved programs and compared the sequence of
instruction mnemonics with padding removed. Both backends retained
the same sequence in the direct integer parser entry, the dynamic
receiver loop and the one- and two-literal bulk fill routines. The
Cinder digit parser also retained all 905 non-padding instructions.
Some addresses moved. This check does not prove identical timings.

The two receiver workloads have no Blood equivalent here. The
dispatch controls switch between two instances of different classes
or reuse the same receiver for every call. Byte timings are per
logical byte. The compiler can bulk-fill the repeated literal.

| Operation | Cinder before → after | Change | Clang before → after | Change | Blood |
|---|---:|---:|---:|---:|---:|
| Parse, 256 bits | 27.04 → 26.53 ns | −1.79% | 23.18 → 23.12 ns | −0.03% | 27.57 ns |
| Parse, 1,024 bits | 98.75 → 98.20 ns | −0.49% | 94.07 → 94.18 ns | +0.29% | 154.45 ns |
| Single class | 2.843 → 2.841 ns | −0.29% | 2.379 → 2.379 ns | −0.04% | — |
| Alternating classes | 3.275 → 3.262 ns | −0.04% | 2.519 → 2.519 ns | +0.02% | — |
| Append one byte, 400k | 0.0558 → 0.0576 ns | +2.64% | 0.0566 → 0.0572 ns | +0.56% | 0.9215 ns |
| Append one byte, 4M | 0.0586 → 0.0579 ns | −0.55% | 0.0585 → 0.0582 ns | −0.89% | 0.9280 ns |

The one-byte append used the bulk fill in all runs. The main
20-round comparison suggested slower 24-byte pairs on Cinder and
10-byte appends on Clang. Across the original and [60 additional
rounds](append-repeat.csv) these changes were +1.56% and +1.99%.

### Neighboring sizes

The [width sweep](widths.csv) covers both sides of the three
arithmetic changes. For 511-word divisors the paired remainder
times were within 0.7% of the starting release. At 513, 640 and
767 words, Cinder saved 2.37%, 12.96% and 1.96% respectively.
Clang saved 6.56%, 9.95% and 1.37%. At 2,048 input words the
parallel decimal split reduced Cinder's time by 17.48% and
Clang's by 18.20%. At 4,096 words both changes were under 1%.

The exact-width XOR improved at a small cost for its neighbors.
Pooling the width sweep with a [40-round repeat](neighbors.csv),
Cinder took 2.56% longer for 15 words and 2.52% longer for 17 words,
about 0.25 ns each. Clang improved by 2.88% and 2.07% at those
widths. Neither neighbor executes the 16-word kernel. They still go
through the width check. The effect of that check alone was not
isolated from code placement.

### Other differences

* The 65,536-bit square was 9.50% slower on Cinder in the main
  comparison. In a [30-round repeat](square.csv) the difference
  narrowed to 1.08%, with 14 rounds favoring the new binary.
* The Clang increment case went from 3.46 to 4.33 µs total
  (+24.39%, [100 cold runs](increment.csv)). Cinder improved by
  6.31%. This timer includes initial construction of the 4,097-bit
  seed in a fresh process. The emitted IR for the entire `other`
  function was byte-identical before and after, including the
  guarded reduction to a single add. The [repeated batch check](batches.csv)
  times the same operation inside an already running process. With
  a fresh seed, Clang improved from 100.42 to 85.45 ns per batch
  (−13.21% paired). The borrowed and carry cases stayed within 0.03%
  on Clang. The cause of the cold difference remains unresolved.

## Did the earlier slowdowns reproduce?

We reran the original starting and ending binaries from addloops
before comparing the final version with that older starting release.
The [arithmetic replay](replay.csv) and [busier run](replay-busy.csv) showed
Clang XOR taking 11.66% and 12.59% longer. The high-bit switch cost
[7.99%](replay-switch.csv) and [8.89%](replay-switch-busy.csv) more on Cinder.
These agree in direction with the previous results.

The original Clang formatting loss of 16.75% did not reproduce.
Both replays favored the newer build by about 2.5%. Remainder cost
3.03% and 1.22% more, smaller than the previous 6.21%. The changes
here improve throughput. The timing data do not establish a single
cause for the earlier losses.

The [busy run](pre-stack-busy.csv) and [later confirmation](pre-stack-confirm.csv)
used the same intermediate arithmetic binaries before the small
product moved to the stack. Clang's paired change for large decimal
output ranged from −1.01% to −10.18% and remainder from −1.50%
to −6.83%. Both now exploit more cores, so competing work matters.
Those runs stay separate from the final timings.

Direct [arithmetic](recovery.csv) and [switch](recovery-switch.csv)
comparisons of the final build with the release **before addloops**
also favored the final build. Clang took 4.58% less time for XOR,
9.23% less for large formatting and 4.68% less for remainder.
Cinder's high-bit sparse switch took 5.37% less time in that
comparison, winning 19 of 20 rounds.

## What changed

### XOR at 1,024 bits

The generic assembly already used NEON. At exactly 16 words it
tested the operation and length, adjusted three base pointers and
entered halfway through a 32-word loop. Both the [typed
method](../../../core/numeric/big_int.w) and [raw
operator](../../../core/numeric/big_int_bitwise.w) now select one
128-byte block for two positive 16-word inputs on the M3 Max.
The leaf uses eight vector XORs and four paired vector stores.
A nonzero top word publishes a 16-word result directly. A zero
top word goes through the existing normalization and small-integer
conversion. Signed and unequal operands keep the general algorithm.

An early trial inlined four copies of the four-word operation.
Clang generated good code for that version. Cinder spilled the
vectors, and its time went up by 39% in the trial. With the single
leaf, the memory operations and vector work stay together.

### Decimal output at 65,536 bits

The [scaled decimal converter](../../../core/runtime/bigint_div_fft_gmp.w)
used one workspace for both halves of the fractional part. Once it
has multiplied by the power of ten and rounded both inputs, those
halves are independent. On the M3 Max, a split into 1,024 or 2,048
groups of 19 digits now runs the two halves through the existing
synchronous task runner. These are the levels reached at 1,024
through 4,095 input words. Each child writes its own output range,
reads the same powers and uses its own scratch space. The caller
joins both before reusing or freeing the buffer.

The extra scratch costs 8 or 16 KiB in the existing allocation,
plus 112 bytes of stack for the job descriptors. A child cannot
resubmit its own fractional split. Larger products already have
internal parallelism. We measured elapsed time. CPU time and energy
use remain unmeasured.

A release check caught a cost at the other end of this converter.
The first scaled conversion uses 16 input words. At the leaves
of the tree, the digit loop consumes the product in place and
never needs secondary workspace. When that product fits within 256
words, the M3 Max path now uses a bounded 2 KiB stack buffer and
skips both allocation and free. It checks the actual retained
reciprocal length. With 127 input words the product exactly fills
the buffer. Larger products still get heap storage.

### Remainder at 65,536 by 32,768 bits

For a normalized divisor used repeatedly with a dividend of twice
its width, the runtime caches a reciprocal. The remainder-only
path used a serial approximate upper product up to 767 divisor
words. On this CPU an equal-width multiply can split into three
[Karatsuba tasks](../../../core/runtime/bigint_rt.w) at 512 words.
The M3 Max now uses the existing full product from that boundary.
This does more arithmetic but can finish sooner. The split-off
low word, correction, verification and fallback logic all use the
existing full-product path. A cold divisor, a quotient request or
a different operand ratio can take a different path.

### Sparse switches in Cinder

The [AArch64 backend](../../../bits/tungsten-cinder/lib/ll_a64.w)
uses a 64-bit membership mask for sparse switches over small keys.
Previously an ordinary miss took a branch over all the comparisons
and case arms. An eligible loop now falls through from the bit test
to the default value and straight into the loop arithmetic. Possible
hits take a branch to the comparisons, which materialize the case
value and branch back to the shared loop body. They compare the full
key so negative keys and aliases displaced by 64 still work.

The transformation requires the existing M3 Mach-O scheduling policy
at optimization level 3. It checks for contiguous empty arms with
a single predecessor each, one constant-valued 64-bit join PHI, a
distinct destination register and a short arithmetic block ending
in a backedge. The bound keeps the test-bit branch local. Other
shapes retain the previous lowering.

The [layout experiment](MEASUREMENTS.md#sparse-layout-trial) used
the same input IR for the variants, four initial states, a warm-up,
then 24 shuffled rounds. Each program ran four million transitions
and all results had to agree. The high-bit stream was sensitive
to the location of the comparisons.

| Layout | High-bit time change vs original |
|---|---:|
| Immediately after the backedge and exit (`coldlatch`) | +6.82% |
| After the epilogue (`cmp-1`) | −15.01% |
| Local, 16-byte boundary (`cmp16`) | −13.86% |
| Local, 32-byte boundary (`cmp32`) | −5.12% |
| Local, 64-byte boundary (`cmp64`) | −8.49% |

The local 16-byte choice won all 24 high-bit rounds and kept the
branch close even in a large function. Alignment is relative to the
function's code buffer. In the final high-bit binary the test is at
offset `0x2e8`, the miss loads 83 at `0x2ec`, and the comparisons
start at `0x310`. Neither path executes the two padding instructions.
The linked loop address changed by 16 modulo 64 between this experiment
and the final build. The table measures the combined layout effect.
The low and middle bit streams have different periods and show a much
smaller response. The other columns in the [raw trial](placement.csv)
are the original layout (`base`), its predecessor (`older`) and an
early out-of-line comparison chain (`chain`).

## Verification

The clean checkout of `2842a8780`, the starting worktree and the
final strict release build all printed
`VERIFIED stage 1 .ll == stage 2 .ll`. The final tree also contained
the concurrent change `13b19cb42` to boxed eight-by-four-word
division. The three arithmetic workloads here do not use that
routine. Whole-binary measurements include any resulting changes
to code placement.

* The [XOR spec](../../../spec/numeric/bigint_wide_xor_spec.w)
  checks cancellation down through each vector group, intact inputs
  and a full-width refill for the typed and untyped entry points.
  The [decimal spec](../../../spec/compiler/decimal_groups_spec.w)
  exercises long interiors of zeros, distinct low groups, negative
  nines and carries near the first parallel split.
* The [division spec](../../../spec/compiler/bigint_division_paths_spec.w)
  constructs the expected product by shifting and subtracting.
  It covers positive and negative residues, exact multiples and
  warmed divisors on both sides of the 512-word boundary.
* The [Cinder test](../../../bits/tungsten-cinder/spec/scalar_peephole_spec.w)
  checks the emitted branch, default and comparison alignment for
  M3 and the fallback layout for M5. It runs both generated loops
  for 321 starting values and zero through six iterations, including
  signed aliases, 0, 63 and a 16-bit maximum result.
* Each native backend passed 13 focused release specs. Six specs
  also passed on the interpreter and on Ruby. The Cinder scalar,
  alignment and callee-save tests passed. The foreign-call contract
  verifier checked 440 declarations and 1,579 targets.
* [Independent full-result checks](check.rb) compare 736 values
  per native backend with Ruby integers. They include random
  15–17-word XORs, repeated normalized divisors of 511–768 words
  and decimal conversions from 16 to 2,049 words, including the
  127-word limit. A Cinder release targeting `--cpu apple-m2` also
  passed all 736 checks on the M3 Max. Its emitted IR excluded
  the M3-specific XOR function.
  The M2 target was a correctness check only.
* The [counted addition checks](../addloops/check.rb) verified
  768 full sums and eight loop counts per backend, plus ownership,
  reduction and overflow guards in the emitted IR.

## Reproduction

Save the starting `build/blood` executables including the flow and
append subdirectories and the two `inc-*` programs built below
before changing the sources. For the historical
comparison also save the release immediately before
[addloops](../addloops/README.md). Follow the [main driver](../README.md)
and [flow setup](../dispatch/README.md) to prepare the suites.
The [Blood dev build](../lifetimes/README.md#blood-build) was pinned to
`82cf7ebee30e37de3a2156f218ef7cfb07cebfff`. All eight Blood programs
and their package manifests were compared byte for byte with the
inputs to that build. The saved Blood binaries were executed again
in each comparison. [Binary hashes](binaries.csv) identify each release.

For the recovery rows, set both baselines to the saved predecessor
and use 24 arithmetic rounds at 24 ms and the bit-25 flow command.
For the replays, use the two unmodified releases in place of the
final and starting programs, with 20 rounds at 18 ms. For the first
busy replay use 18 rounds and the same switch command. The pre-stack
measurements use the intermediate build and the starting release.

Run from the project root. These commands write fresh measurements
to the build directory. The last command regenerates the report from
the CSVs alongside the report.

```sh
bin/tungsten build --strict --no-bits --release
export BASELINE=/path/to/starting-release BASELINE_LLVM=1
export DISPATCH_BASELINE="$BASELINE" TUNGSTEN_INCREMENTAL=0
suite=benchmarks/blood
report="$suite/codeplace"
out=build/blood
dest="$out/measurements"
mkdir -p "$dest"
TUNGSTEN_LL_DIR="$dest" ruby "$suite/build.rb" w llvm
for backend in cinder clang
do
  TUNGSTEN_LL_DIR="$dest" TUNGSTEN_BACKEND="$backend" bin/tungsten --release -o "$out/inc-$backend" "$suite/addloops/increment.w"
done
M3_MAX_IR="$dest/match.ll" BATCH_IR="$dest/increment.ll" ruby "$suite/addloops/check.rb" "$out"
ruby "$suite/addloops/batches.rb" "$BASELINE" "$out" > "$dest/batches.csv"
for group in flow flow-4 flow-25 append pairs alternating
do
  case "$group" in
    flow) input="$suite/dispatch/flow.w" ;;
    flow-*) input="$out/$group/flow.w" ;;
    *) input="$out/$group/literal.w" ;;
  esac
  for backend in cinder clang
  do
    TUNGSTEN_BACKEND="$backend" bin/tungsten --release -o "$out/$group/$backend" "$input"
  done
done
ruby "$report/check.rb" "$out"
targets='^(xor-1024-1024|format-65536-65536|rem-65536-32768)$'
mixed='^(format-(256|1024|4096|65536)-|rem-65536-32768|xor-1024-1024|parse-256-256)'
RUNS=25 MS=18 FILTER="$mixed" ruby "$suite/run.rb" > "$dest/targets.csv"
RUNS=40 MS=30 FILTER="$targets" ruby "$suite/run.rb" > "$dest/confirm.csv"
WIDE_WIDTHS=1 RUNS=15 MS=14 ruby "$suite/run.rb" > "$dest/widths.csv"
WIDE_WIDTHS=1 RUNS=40 MS=19 FILTER='^xor-(960|1088)-' ruby "$suite/run.rb" > "$dest/neighbors.csv"
controls='^(parse-(256|1024)-|xor-(256|4096)-|rem-(16384-8192|1024-512)|format-(256|1024|4096|16384)-)'
RUNS=30 MS=18 FILTER="$controls" ruby "$suite/run.rb" > "$dest/controls.csv"
RUNS=30 MS=25 FILTER='^parse-(256|1024)-' ruby "$suite/run.rb" > "$dest/parse.csv"
for batch in switch repeat
do
  for shift in 25 4 15
  do
    CASE_SHIFT=$shift TRANSITIONS=8000000 ruby "$suite/dispatch/flow.rb" --run-only > "$dest/$batch-$shift.csv"
  done
done
ruby "$suite/dispatch/flow.rb" --run-only > "$dest/flow.csv"
ruby "$suite/dispatch/append.rb" --run-only > "$dest/append.csv"
ruby "$suite/dispatch/append.rb" --run-only --pairs > "$dest/pairs.csv"
ruby "$suite/dispatch/append.rb" --run-only --alternating > "$dest/alternating.csv"
{
  ruby "$suite/dispatch/append.rb" --run-only --long-byte
  ruby "$suite/dispatch/append.rb" --run-only --long-byte --pairs | tail -n +2
  ruby "$suite/dispatch/append.rb" --run-only --long-byte --alternating | tail -n +2
} > "$dest/byte-long.csv"
OUTPUT="$dest" ruby "$suite/placement/repeat.rb"
for run in 0 1 2 3;do
  for variant in 0 1 2; do
    case $(((variant + run) % 3)) in
    0) opt= ;;
    1) opt=--pairs ;;
    2) opt=--alternating ;;
    esac
    ruby "$suite/dispatch/append.rb" --run-only --long-byte $opt | awk -F, -v r="$run" -v i="$variant" 'BEGIN {OFS=","} NR==1 { if(!r && !i) print; next } {$2 += r*20;print}'
  done
done > "$dest/byte-check.csv"
RUNS=10 MS=12 ruby "$suite/run.rb" > "$dest/results.csv"
RUNS=30 MS=22 FILTER='^square-65536-65536$' ruby "$suite/run.rb" > "$dest/square.csv"
RUNS=100 FILTER='^increment$' ruby "$suite/run.rb" > "$dest/increment.csv"
RUNS=20 MS=22 FILTER="$(ruby "$report/summary.rb" --repeat-filter)" ruby "$suite/run.rb" > "$dest/close.csv"
ruby "$report/summary.rb" > "$dest/MEASUREMENTS.md"
```

# BigInt squares, shifts, XOR and cold increments on Apple M3 Max

[All measurements](MEASUREMENTS.md) · [Placement experiment](PLACEMENT.md) · [Release hashes](references.csv) · [Previous run](../byteshift/README.md)

The five cases improved against the previous release. Moving the
callers alone reproduced most of the cold-increment loss on Cinder.
It did little to explain the other four losses.

## Five workloads

These are [40 paired rounds](newtree.csv) of the current rebuild against
the saved **byteshift** release. Times are medians. Each percentage is
the median of the changes in elapsed time within a round. Negative
means faster. Both backends compiled the same Tungsten source.

| Workload | Cinder before → after | Change | Clang before → after | Change | Blood |
|---|---:|---:|---:|---:|---:|
| 256-bit square, ns | 9.124 → 7.814 | −14.03% | 7.526 → 7.255 | −3.65% | 27.085 |
| Cold increment, µs total | 1.958 → 1.624 | −17.91% | 1.708 → 1.708 | 0.00% | 11,331 |
| 960-bit XOR, ns | 8.706 → 8.129 | −6.35% | 9.494 → 8.562 | −9.41% | 14.640 |
| 1,088-bit XOR, ns | 10.201 → 8.950 | −12.50% | 10.293 → 9.128 | −11.46% | 15.452 |
| 4,096-bit left shift by 13, ns | 17.993 → 16.357 | −9.27% | 14.219 → 13.381 | −5.83% | 38.044 |

The cold test starts its timer before operation selection, construction
of a 4,097-bit seed and first use of the allocator. Tungsten batches
500,000 source increments into a checked update. Blood runs the source
loop. The ratio measures the programs including this transformation.
The repeated driver measures a different workload.

### Which baseline?

[Replay](replay.csv) reproduced the reported losses with saved
executables. The [starting checkout](checkout.csv) already included
changes to Cinder and BigInt thread storage since byteshift. In
particular, its Cinder square was already 9.91% faster. The
[comparison against that checkout](newtree-current.csv) shows how much
changed during this task. Cinder and Clang cut square time by 5.58%
and 3.79%. Both improved at both uneven XOR widths and on the long shift.
Cold increments varied more, as described below.

A separate [40-round recovery run](newtree-recovery.csv) compares directly to
the older [oddwidths](../oddwidths/README.md) release, before the
regressions appeared. The Clang square and Cinder cold increment
effectively tied with that older release.

| Case | Cinder vs oddwidths | Clang vs oddwidths |
|---|---:|---:|
| 256-bit square | −5.72% | −0.06% |
| Cold increment | 0.00% | +2.37% |
| 960-bit XOR | −6.18% | −3.20% |
| 1,088-bit XOR | −12.16% | −6.34% |
| 4,096-bit left shift | −6.58% | −3.94% |

### Two builds and a cold-start check

A concurrent change to Cinder's stack slots and BigInt division
(`8fed95fec`) landed during the first release run. I saved those
executables, rebuilt with the updated checkout at `01e6bfb8d`, and
ran both complete suites. The [binary hashes](binaries.csv) show that
all Cinder drivers changed. The Clang and Blood executables matched
byte for byte. In the tables, **Original** is the first build of the
completed optimizations, labeled `final` in the CSVs. **Rebuilt** is
the current build, labeled `rebuilt` or `newtree`. Neither comparison
isolates the performance impact of that concurrent change.

The cold test is especially sensitive to layout and host load. The
original build was 12.15% faster than byteshift across 240 rounds, yet
21.72% slower in a separate [oddwidths comparison](cold-recovery.csv).
In another session the rebuilt cold test took 2.24% more time on Cinder
and 11.41% more on Clang than the starting checkout in 40 rounds.

To compare all builds under the same conditions, [cold.rb](cold.rb)
ran all ten Tungsten binaries and Blood in every round, balancing the
order within each group of eleven. In [275 rounds](cold.csv), Cinder
matched oddwidths at 1.624 µs, beat byteshift by 17.06% and beat the
starting checkout by 11.40%. Clang tied both historical releases by
paired median and beat the starting checkout by 4.63%. These absolute
times include work outside the addition itself.

## Wider comparison

Both Tungsten backends had lower paired median times than Blood on
**144 of 144 comparable main workloads** on both builds. On the rebuild,
Clang led Cinder in 118 of 146, Cinder led in 27 and one tied.
Two receiver-dispatch loops have no matching Blood program. The totals
count the [120 main workloads](rebuilt-results.csv) and 26 additional
cases once each. The latter cover [flow](rebuilt-flow.csv),
[appends](rebuilt-append.csv), [pairs](rebuilt-pairs.csv) and
[alternation](rebuilt-alternating.csv).
Small margins count, and some loops compile away. These measurements
describe the suite on this host and these compiler versions.

Both backends also led Blood in the [20-round repeats](rebuilt-close.csv)
of parsing, formatting, Collatz, recursion, the sieve and the linear
congruential generator. The narrowest margin in the repeats was 1.83%
on Cinder's 256-bit formatting.

### Checks on previously optimized operations

* [Decimal parsing](newtree-controls.csv) at 256 bits took 26.48 ns
  on Cinder and 23.14 ns on Clang, +0.12% and +0.43% in 30 rounds.
  The same run found no loss on four-word XOR, the case caught during
  development. Cinder took 0.12% less time and Clang took 2.48% less.
* [Single-class and alternating dispatch](rebuilt-flow.csv) stayed
  within 0.30%. At [four million bytes](rebuilt-long.csv), direct
  one-byte appends took 0.38% more time on Cinder and 0.61% less
  on Clang across 80 rounds. At [400,000 bytes](rebuilt-short.csv)
  the direct case took 3.92% and 3.10% less across 100 rounds
  including the main suite. Paired and alternating variants stayed
  within 1.95% at both lengths.
* The [128-call test](rebuilt-batches.csv) took 23.44 ns per fresh
  increment batch on Cinder and 18.23 ns on Clang, +1.37% and +3.68%
  in 100 paired rounds. At [8,192 calls](rebuilt-long-batches.csv)
  the changes were +1.40% and +0.79%, or 0.16 and 0.06 ns more per
  batch by difference of medians. The separate original-build
  [five-round Blood comparison](fresh-batches.csv) measured 10.42 ms
  per batch for the uncollapsed source loop.
* The 8 KiB [byte buffer](rebuilt-buffer.csv) median stayed at 166 ns total
  for both backends in 120 rounds. The repeated read-only sum reduces
  to a single pass and a multiply. The original build's
  [64 KiB run](wide-buffer.csv) also held its medians at 958 ns on
  Cinder and 916 ns on Clang.
* The [1,024-bit shift](newtree-controls.csv) took 2.71% less time
  on Cinder and 0.32% less on Clang. On the original build the
  [user CPU time](shift-cpu.csv) changes were −2.49% and −0.28%.
* [Disassembly](rebuilt-preserved.csv) confirmed matching mnemonic sequences
  for decimal conversion, receiver dispatch and the literal-fill
  helpers on both backends. This check excludes padding and does
  not compare operands, addresses or timing.

### Other changes

The original build's [width sweep](shift-widths.csv) flagged Clang shifts at 307 and
320 bits. [Thirty more rounds](near-byteshift.csv) measured +3.09%
and +2.97% against byteshift. Against the [starting checkout](near-checkout.csv)
the differences were −0.02% and +0.99%. Cinder improved at both widths
relative to byteshift. Neither width takes the grouped shift path.

The rebuild's short integer loops showed large swings. Cinder took
30.86% more time on the linear congruential generator in the main run,
14.43% more in 20 repeats and the same time in [120 repeats](rebuilt-short-loops.csv).
Integer division moved from +7.22% to −19.95%. These two loops
simplify to a few hundred nanoseconds of work, with a clock step of
roughly 42 ns. Clang's 120 repeats tied by paired median. These
measurements are poor predictors of sustained throughput.

## Implementation

### Square dispatch and ownership

Previously a self-product of an inferred big local entered general
multiplication, despite passing the same register twice. In the starting
Cinder executable, the general method saved ten registers in addition
to the frame pointer and link register. A chain of width checks led
to the four-limb assembly worker.

[Lowering](../../../compiler/lib/lowering/ops.w) now uses the protected
square path for a repeated local. One heap-tag check precedes the
header load. A switch reaches widths one through four directly.
[One shared dispatcher](../../../compiler/lib/emitter/artifact.w)
handles the larger fixed leaves. An immediate still reaches the dynamic
multiply entry, and two distinct inferred operands retain normal
multiplication. The tradeoff is larger caller code. The arithmetic
[driver function](functions.csv) in the original build grew by 1,760 bytes on Cinder and
640 bytes on Clang from the starting checkout. The fingerprints in
that table hash the disassembled mnemonic sequences only.

In the first trial, each fixed worker's result was marked shared with
itself. Releasing the previous iteration could no longer recycle its
storage. [Ownership analysis](../../../compiler/lib/ownership.w)
now records the fresh-result contract of the reserved workers.
The size argument stays a raw count. The [IR check](check.rb) rejects
sharing the fresh product and checks the release of its predecessor.

I also checked [peak resident memory](memory.csv) with macOS
`/usr/bin/time -l`. At one million squares the unrecycled trial used
83.3 MB per process. [Both rebuilt programs](rebuilt-memory.csv) used
2.61 MB, slightly below their usage at 4,000 squares. The repeated
increment programs stayed below 2.8 MB at 50,000 fresh batches.
Resident size is a coarse check for retention. The IR check verifies
the release itself.

The [interpreter](../../../compiler/lib/interpreter/expressions.w)
also omitted the `big` and `bignum` spellings from its promoting integer
hints. Squaring 140,737,488,355,327 in a `big` local wrapped at 64 bits
on clean HEAD. The result now agrees with Ruby and compiled code.

### Cold increment and byte sums

The [runtime](../../../core/runtime/bigint_rt.w) uses a zero-initialized
allocation on the empty-cache path for a one-word magnitude shifted by
at least 64 bits. Reused blocks still have their low words cleared, and
the size includes a high word only when bits spill into it.

The [Cinder byte reduction](../../../bits/tungsten-cinder/lib/ll_a64.w)
now compares the shifted type tag in one instruction. When the first
index is a constant zero, the end index is already the count. The
signed lower-bound test rejects empty and reversed ranges. The
array's view offset still participates in the address calculation.
This removed six instructions in the driver while keeping four
independent unsigned dot products. Relative to the function entry, the
cold seed and add calls moved back by 24 bytes. The placement experiment
explains why code in a different branch could matter.

### XOR and vector shifts

The first full run showed a new slowdown at 256 bits on Clang.
[Additional trials](PLACEMENT.md#follow-up-on-four-word-xor) found
that moving the 16-word code out of line penalized that width on
Cinder. The [raw XOR entry](../../../core/numeric/big_int_bitwise.w)
now checks for equal positive sizes once and selects the fixed leaves
inside that guard. Cinder inlines the entry into its exported wrapper.
Clang kept a tail branch across the module boundary, but shortened the
entry by two instructions. The M3 Max 16-word kernel returns the high
lane directly to check for cancellation.

The [ARM64 bitwise kernel](../../../core/runtime/bigint_rt.w) processes
complete eight-word groups until a partial-width XOR has 9–16 words
left. Two independent eight-word reads cover that window from opposite
ends. Overlapping stores agree because the destination is fresh. The
last vector supplies the high word, and the existing normalization
handles cancellation. The aligned large-width path remains separate.

On M3 Max, left shifts with a whole number of eight-limb groups use
the vector loop for long streams too. The first group splices in zero.
Subsequent groups load the overlapping carry stream eight bytes behind
the main input. Each high pair loads before the lower pair advances
the pointer, and stores use the same ordering. No load precedes the
input or touches a nonexistent extra word.

## Correctness

The strict clean bootstrap at `fe27dc741aa5`, the starting checkout and
both release builds printed `VERIFIED stage 1 .ll == stage 2 .ll`.
Fourteen focused specs passed on each backend, including the new
[shifted seeds and squares](../../../spec/numeric/bigint_shifted_square_spec.w),
expanded [XOR cancellation](../../../spec/numeric/bigint_wide_xor_spec.w)
and [byte-sum bounds](../../../spec/compiler/byte_sum_width_spec.w)
checks. The square spec also passed with automatic closed-world
optimization disabled and the specialization absent from the IR.

The numerical specs for squares, XORs and integer promotion passed on
both the interpreter and Ruby. An additional check,
[`int_overflow_modes_spec.w`](../../../spec/parity/int_overflow_modes_spec.w),
stopped on both engines at `Math.promote`. The interpreter reported
an unknown AST node and Ruby reported an undefined method. Both failures
reproduced in the clean baseline.

[check.rb](check.rb) compared 864 complete results per backend against
Ruby at widths up to 8,192 bits. It also inspected the IR for guarded
dispatch, ordinary multiplication of distinct operands, fixed XOR
paths and temporary release. Earlier suites verified 816 wide and
384 small XOR results, 53 sieve sizes, 736 arithmetic results, 768
sums and eight trip counts. Cinder's assembler,
alignment, peephole and callee-save checks and the foreign-call
contract verifier passed. An Apple M2 target build retained the generic
path and passed XOR and sieve checks on the M3 host. All timings here
are for the M3 Max.

## Reproduction

The host used LLVM Clang 23.1.7 and Blood dev
`82cf7ebee30e37de3a2156f218ef7cfb07cebfff`. The Blood sources and
package manifests matched the saved build. I reused the pinned Blood
[executables](binaries.csv) and ran fresh timings. The Clang column
uses Tungsten's LLVM backend on the same source as Cinder.
The host was shared. The benchmark rotates executable order and checks
results in every round. Each build's focused and broad timings use
the same binaries. The driver IR matched between builds, while
relinking changed the location of some runtime functions. The report
keeps trial data separate from release times.

Follow the [suite setup](../oddwidths/README.md#reproduction) and
[release driver build](../byteshift/README.md#verification-and-reproduction), preserving
the earlier binaries in a separate directory. Set `BASELINE` to that
directory. The main comparison uses the standard matrix. The focused
comparison adds the two uneven XOR widths to the selection in memory,
leaving the kernels, calibration and checks unchanged.

```sh
suite=benchmarks/blood
dest=build/limbpaths-repeat
mkdir -p "$dest"
export BASELINE BASELINE_LLVM=1 DISPATCH_BASELINE="$BASELINE"
ruby "$suite/limbpaths/check.rb" build/blood
(cd "$suite" && sed 's/^         matrix + workloads$/         matrix + workloads + [960,1088].map { |bits| make_case("xor",bits,bits) }/' run.rb \
  | RUNS=40 MS=18 FILTER='^(square-256-|xor-(960|1088)-|shl-4096-|increment$)' ruby -) > "$dest/targets.csv"
RUNS=10 MS=12 ruby "$suite/run.rb" > "$dest/results.csv"
FILTER="$(ruby "$suite/byteshift/summary.rb" --repeat-filter "$dest")" \
  RUNS=20 MS=19 ruby "$suite/run.rb" > "$dest/close.csv"
ruby "$suite/limbpaths/summary.rb"
```

The last command validates and summarizes the CSVs alongside the script.
To include IR checks, pass `check.rb` two additional directories. The
first holds the Cinder and Clang driver modules as `match.ll` and
`clang.ll` respectively. The second holds a `bigint_shifted_square_spec.ll`
in each of `cinder/` and `clang/`, generated with `TUNGSTEN_LL_DIR` and
`TUNGSTEN_INCREMENTAL=0` in release mode.

For the interleaved cold-start check, pass [cold.rb](cold.rb) five
release directories in order — oddwidths, byteshift, starting checkout,
original and rebuilt. Each directory needs the `w` and `llvm` drivers.
The last directory also supplies the Blood driver, `b`.

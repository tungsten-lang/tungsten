# Closing the small leads against Blood

[All measurements](MEASUREMENTS.md) · [Previous comparison](../lifetimes/README.md) · [Blood source](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff)

On an Apple M3 Max, the [25-round comparison](targets.csv) put both
Tungsten backends ahead on each of the 11 close workloads. [Before the
changes](before.csv), many pairs differed by less than 1% and some
changed order between runs. The [full results](MEASUREMENTS.md) count
every lead, including those below 5%. The full comparison counts 99
related integer widths, 21 general workloads, nine control-flow cases
and 15 literal append cases. Additional seeds, key positions, receiver
tests and longer repeats do not inflate those totals.

Both backends had lower paired median times than Blood on **144 of
144** primary cases. Four leads fell within 5% on at least one backend.
The narrowest was Cinder's 256-bit decimal formatting at 1.88% in the
main run and 0.815% in the [follow-up](followup.csv). Blood won one
individual sieve round against Cinder. These results are specific to
this machine, these programs and their inputs.

## Where the time went

Median milliseconds for the entire workload in the extended run.

| Workload | Cinder | Tungsten via Clang | Blood |
|---|---:|---:|---:|
| 1,500 masked scans over 65,536 words | 0.163 | 0.048 | 7.754 |
| 5,000 dot products | 6.212 | 5.175 | 15.749 |
| 25 million shift and XOR steps | 27.801 | 27.806 | 34.650 |
| Collatz through 150,000 | 11.744 | 13.909 | 14.480 |
| Sieve through four million | 6.786 | 6.573 | 6.959 |
| 15 million floating steps with explicit conversion | 0.164 | 0.164 | 16.652 |

The large gains have specific conditions. They say little about the
speed of a single arithmetic instruction or an observable memory read.

* [Read-only reductions](../../../compiler/lib/lowering/control_flow.w)
  can sum an unchanged byte interval once and multiply by the repeat
  count. A different rule handles a word combined with successive
  masks by XOR, AND or OR. [The runtime](../../../core/runtime/arrays.w)
  partitions the masks into aligned power-of-two intervals. With 1,500
  masks starting at zero it needs seven passes. Each low bit is set on
  exactly half the masks in an interval. The high bits are fixed.
  The scalar fallback preserves indexing behavior, including zero trips
  and the final values of both counters.
* [WIRE](../../../compiler/lib/wire_recurrences.w) composes raw affine
  updates by repeated squaring when only the final state is observed.
  This removes most steps in the generator, inline and known callback
  cases. The workload called `idiv` is an indexed modular recurrence.
  [Its helper](../../../core/runtime/objects.w) also tracks the index
  advance and rejects negative or potentially overflowing dividends.
  A changing state with a periodic floating input can skip complete
  periods only after the entire floating bit pattern repeats at the
  same phase. A partial final period still runs normally. A positive
  integer descent can group consecutive shifts by counting trailing
  zero bits and charging the corresponding number of steps.
* The ARM64 LLVM path can reduce a floating dot product in parallel
  after proving the rounded products and partial sums are exact integers,
  just as Cinder does. The original loop handles fractions, special
  values, unproven bounds and incompatible storage. No fast-math flag
  is needed. Parallel shift scheduling, eight-way strided byte stores
  and two-way parity unrolling are specific to the native M3 Max LLVM
  target. The target choice participates in the compiler cache key.
* [Cinder](../../../bits/tungsten-cinder/lib/ll_a64_indexed.w) can keep
  a loop-carried unary call result in x0, already the next argument.
  [If-conversion](../../../bits/tungsten-cinder/lib/ll_opt.w) selects
  the conditional XOR mask independently of the result. The final
  dependency is one XOR. In the [eight-million-step run](flow-long.csv)
  the plain no-inline call took 11% less time than the previous Cinder
  build and the conditional call took 16.5% less. Fusing a shift and
  mask into UBFX is legal only when sign-extension bits cannot survive.

## What held and what slowed

* [256-bit decimal parsing](recheck.csv) took 25.79 ns with Cinder,
  22.80 ns through Clang and 26.81 ns with Blood. Both Tungsten times
  were within 0.3% of their previous builds. Single-class and alternating
  [receiver dispatch](flow.csv) each changed by less than 0.2% on
  either backend.
* The [80-round append comparison](MEASUREMENTS.md#one-byte-appends-across-all-four-batches)
  includes the original trials. A single repeated byte at four million
  writes took 0.0497 ns per write with Cinder, 0.0495 ns through Clang
  and 0.8914 ns with Blood. Both Tungsten changes were under 1%.
  Shorter paired writes through Clang rose 4.63%.
* [Sparse switches](flow.csv) from bit 15 took 7.26% longer with Cinder
  than in the prior build, still 9.80% ahead of Blood. The longer
  [repeat](flow-long.csv) showed a 7.64% increase. The changes at bits
  [4](flow-4.csv) and [25](flow-25.csv) were −0.19% and +7.07%.
  Trying the LLVM-style deferred mask on Cinder cost another 2.5–11.3%
  in 16 paired trials per window, so Cinder retains its in-loop mask.
* [Three fixed-divisor cases](followup.csv) took 6.38–7.03% longer
  through Clang than in the saved build. These pairs have equal word
  counts and differ by 32 bits. The linked `big_ops` and typed division
  functions had identical disassemblies after normalizing target
  addresses. The caller moved by 452 bytes. This doesn't establish the
  cause. Cinder's 500,000 BigInt increments rose 15.73% in the main run
  and 3.215% on repeat. The 34 instructions around the guarded increment
  also matched apart from addresses. The follow-up retained a large
  lead over Blood in all four cases.

## Ruby views

[SharedArray](../../../implementations/ruby/lib/tungsten/runtime/arrays.rb)
keeps an offset and a logical length over shared Ruby storage. A nested
view retains its original interval when another view grows and detaches.
Writes remain visible through overlapping views. A copy owns separate
storage. Both `slice_view` and the runtime entry point take the same path,
including negative starts, clipped lengths, empty ranges, typed write
bounds and byte output.
The original [overlapping view test](../../../spec/compiler/contiguous_views_spec.w)
now passes on all four engines.

## Reading the results

The host ran macOS 27.3.1 and Homebrew LLVM 23.1.7. Clang means the
Tungsten LLVM backend. The Blood compiler and all eight Blood release
executables came from the [previous source build](../lifetimes/README.md#blood-build)
at `82cf7ebe`. The Blood inputs and package descriptors were checked
byte for byte. The old Tungsten binaries came from the previous working
tree. The generated Tungsten benchmark source was unchanged. Programs
run as separate processes in rotating order with the same input and trip
count per round. The runners check results before accepting times.
[Independent checks](check.rb) also cover small inputs, negative seeds,
division fallback, unaligned tails, and the actual LLVM fast paths.

A percentage is the median within-round change in elapsed time. Negative
means less time. The ranking uses the sign before rounding. In particular,
a small lead is not a claim of statistical significance. Some folded loops
take less than one clock tick. The CSVs retain zero readings and the
tables avoid reciprocals of those measurements. The two dynamic receiver
tests have no matched Blood program. Their deltas compare Tungsten builds.
An append is one logical write into reserved storage observed at the end.
The compiler can combine these writes into a single bulk fill.

## Reproduction

Use the [pinned Blood build](../lifetimes/README.md#blood-build) and
set `WORK` to its directory. For the five-way comparisons, save the
previous `build/blood` directory before rebuilding and set `BASELINE`
and `DISPATCH_BASELINE` to that copy and `BASELINE_LLVM=1`. The main
timing commands also work without older binaries.

An older installed Cinder can reject the new ARM64 floating instructions
when compiling the build driver. In that case, rebuild Cinder through
Clang first. The clean checkout at the start of this run and the final
strict build both reported `VERIFIED stage 1 .ll == stage 2 .ll`.

```sh
bench=benchmarks/blood
here="$bench/margins"
export BLOOD="$WORK/blood" BLOOD_STD_STORE="$WORK/std-store"
export LLVM_OBJDUMP="$(dirname "$(bin/commands/toolchain.sh cc)")/llvm-objdump"
bin/tungsten build --strict --release --no-bits
mkdir -p "$WORK/ir"
TUNGSTEN_LL_DIR="$WORK/ir" ruby "$bench/build.rb" w llvm blood fma
M3_MAX_IR="$WORK/ir/match.ll" ruby "$here/check.rb"  # native M3 Max
ruby "$bench/lifetimes/check.rb"
ruby "$bench/clang6/check.rb"
ruby "$bench/wide1024/check.rb"
RUNS=25 MS=30 FILTER='^(bits|buffer|bytes|collatz|dot|float_fma|float_method|idiv|lcg|scan|sieve)$' ruby "$bench/run.rb"
for shift in 4 15 25; do CASE_SHIFT=$shift ruby "$bench/dispatch/flow.rb"; done
TRANSITIONS=8000000 ruby "$bench/dispatch/flow.rb" --run-only
RUNS=20 MS=18 FILTER='^((parse|shl)-(256-256|1024-1024)|read-.*|mul-128-128|mul-256-256)$' ruby "$bench/run.rb"
for group in "" --pairs --alternating; do
  ruby "$bench/dispatch/append.rb" $group
  ruby "$bench/dispatch/append.rb" $group --run-only --long-byte
done
RUNS=10 MS=12 ruby "$bench/run.rb"
ruby "$here/repeat.rb"  # three more paired append batches, requires the baseline
RUNS=25 MS=20 FILTER='^(increment|div-1024-992|div-4096-4064|div-16384-16352|format-256-256|append)$' ruby "$bench/run.rb"
ruby "$here/summary.rb"  # regenerate the tables from the saved CSVs
```

# Single-class dispatch, one-byte appends and arithmetic

[All 146 cases and repeats](MEASUREMENTS.md) · [IR, assembly and machine code](code.md) · [Previous measurements](../pic/README.md)

Cinder recovered the single-class loss, sped up the two-class case and
beat Blood on individual alternating bytes on this M3 Max. A separate
optimization combines adjacent literal appends into a single checked fill.
The biggest arithmetic gain was multiplying a 1,024-bit value by a
256-bit value.

## How often did Tungsten win?

With a 5% margin, Cinder won **121 of 144** comparisons with Blood.
Another 15 were close and Blood won eight. Clang here means the same
Tungsten source compiled through LLVM and Clang.

| Work | Cases | Cinder ahead / close / behind | Clang ahead / close / behind |
|---|---:|---:|---:|
| Integer size sweep | 99 | 92 / 2 / 5 | 93 / 2 / 4 |
| General workloads | 21 | 13 / 6 / 2 | 9 / 11 / 1 |
| Calls and control flow | 9 | 2 / 6 / 1 | 1 / 7 / 1 |
| Reserved literal appends | 15 | 14 / 1 / 0 | 13 / 0 / 2 |
| All comparable | 144 | 121 / 15 / 8 | 116 / 20 / 8 |

The weighting matters. Outside the integer sweep, Cinder led in 29 of
45 cases. Counting only general workloads and calls gives **15 ahead,
12 close and 3 behind**. The sweep repeats related operations at many
widths, and the literals vary mostly by length. There are no whole-application
measurements here.

Blood's eight clear wins were the sparse switch, three BigInt reads,
256- and 1,024-bit decimal parsing, the sieve and growing a buffer with
ten-byte appends. In the [main run](results.csv), parsing 256 bits took
26.56 ns in Blood against 87.37 ns in Cinder. Reading a 4,096-bit value
and folding its low bits into a checksum took 0.60 vs 1.25 ns. Blood's
sparse switch took 1.29 vs 2.48 ns. Known callbacks and captured integers
were within 1% of each other.

## Dispatch

Each round of [flow](../dispatch/flow.rb) measures two million dependent
transitions. Times below are median ns per transition over 20 rounds.
Gain is the median of the within-round before/after ratios.

| Receiver | Cinder before → after | Gain | Rounds faster | Clang before → after |
|---|---:|---:|---:|---:|
| One class | 2.780 → 2.554 | 1.092× | 20/20 | 2.503 → 2.502 |
| Two alternating classes | 3.126 → 2.906 | 1.078× | 19/20 | 3.135 → 3.119 |

The [two-way cache](../pic/README.md) had cost about 1% for a single
class. The [paired reproduction](before-flow.csv) measured 3.078 → 3.105 ns.
Compared directly with [the earlier one-slot binaries](recovery-flow.csv),
the final code is 1.085× faster for one class and 2.780× faster for two.

Cinder computes the address of a frequently used thread-local cache
entry once per function. Receiver checks, atomic loads and both indirect
call sites remain in the loop. The [assembly](code.md#dynamic-calls)
shows which checks were combined. The Blood harness has no equivalent
open-ended dynamic send. The explicit two-way branch is a separate
control, about 1.50 ns in all three builds.

## One-byte appends

All rows measure 400,000 logical appends into reserved storage. Times are
ns per byte. The [driver](../dispatch/append.rb) checks the length and
three byte samples after timing.

| Loop | Cinder before → after | Gain | Clang after | Blood |
|---|---:|---:|---:|---:|
| Choose “a” or “b” on every trip | 1.075 → 0.792 | 1.347× | 1.765 | 0.851 |
| Two adjacent “a” writes, force scalar fallback | 0.746 → 0.403 | 1.844× | — | 0.791 |
| Two adjacent “a” writes, normal build | 0.476 → 0.051 | 9.293× | 0.051 | 0.709 |
| Repeat “a” | 0.049 → 0.051 | 0.994× | 0.049 | 0.831 |

* The first row measures an individual append with a data-dependent
  choice. Cinder keeps size and capacity in registers, publishes each
  write and refreshes both fields after growth. Clang calls the runtime
  each trip. A [separate inlining trial](code.md#three-ways-to-append-one-byte)
  was slower, so the compiler keeps that call.
* The [30-round diagnostic](scalar.csv) forces the original two writes
  to run by making the fill guard fail in a copy of the LLVM IR.
  The starting binary already emitted scalar writes. It varied considerably
  between runs, so compare timings within each row.
* The last two rows measure **bulk throughput**. When all work in a
  unit-step loop is appending literals to one buffer, lowering forms
  one pattern of up to 61 bytes, or five without the static slab.
  The runtime checks room for every byte and the trailing NUL.
  Insufficient space keeps the original loop, including growth. The
  two 40-byte literals exceed the limit and retain individual writes.
  Tungsten's StringBuffer maintains a terminator and ASCII flags.
  Blood uses its Bytes builder.

## Arithmetic

The [previous run](../pic/README.md#other-controls) flagged four small
losses. On [repetition](before.csv) the Clang fifth power still cost
about 2% more. Rectangular multiplication, 32,768-bit multiplication
and the 4,096-bit read were within 1% of the earlier Cinder binaries.
The improvements below compare directly against the starting tree.

Times are median ns per operation in [20 paired rounds](recheck.csv)
and [shift controls](controls.csv). Both operands are specified for
rectangular multiplication. Shift tests use a count of 13.

| Operation | Cinder before → after | Gain | Clang before → after | Gain | Blood |
|---|---:|---:|---:|---:|---:|
| Multiply 256 | 23.808 → 19.251 | 1.231× | 19.204 → 13.874 | 1.383× | 27.276 |
| Multiply 1,024 × 256 | 48.519 → 32.153 | 1.508× | 43.741 → 27.180 | 1.607× | 61.622 |
| Multiply 4,096 | 923.064 → 852.035 | 1.083× | 900.731 → 827.523 | 1.087× | 2,099.260 |
| Multiply 32,768 | 21,548.090 → 20,706.346 | 1.037× | 20,679.861 → 20,134.375 | 1.033× | 65,013.213 |
| Fifth power 256 | 143.841 → 134.746 | 1.068× | 113.940 → 103.560 | 1.104× | 161.910 |
| Read 4,096 | 1.593 → 1.262 | 1.261× | 1.104 → 1.104 | 1.000× | 0.640 |
| Remainder 4,096 × 4,064 | 32.988 → 30.753 | 1.070× | 29.436 → 29.720 | 0.990× | 81.792 |
| Shift 256 | 11.568 → 10.192 | 1.135× | 7.659 → 8.043 | 0.958× | 12.451 |
| Shift 1,024 | 12.324 → 11.265 | 1.094× | 8.551 → 8.642 | 0.983× | 18.474 |
| Shift 4,096 | 17.845 → 16.965 | 1.045× | 13.517 → 13.317 | 1.012× | 35.772 |

The [four-limb kernel](../../../core/runtime/bigint_rt.w#L2141) streams
one operand and keeps four columns in registers. The 256-bit fifth
power also ends in a rectangular product. The [recursive multiplier](../../../core/runtime/bigint_rt.w#L2409)
uses the existing fixed 16-limb split at eligible leaves. Both choices
are confined to the macOS ARM64 M3 Max profile. Other targets retain
their previous multiplication choices. The linked Cinder and Clang
kernels have the same 31 machine instructions.

For masked array indices, Cinder removes an impossible negative-index
branch and preserves the tag and upper-bound checks. The intermediate
build lost ground on 1,024- and 4,096-bit shifts. The [final shift](code.md#short-left-shifts)
uses a single unsigned check per range and skips single-limb allocation
logic for a proven multi-limb result. Both Cinder losses reversed.
The 256-bit Clang shift took about 4% longer in the repeat.
The 1,600-bit Clang multiply was 4.4% slower in the matrix and within 1%
in the repeat.

The [direct comparison with the pre-cache binaries](recovery.csv)
also put Cinder ahead on the rectangular product (1.505×), the
32,768-bit product (1.060×), fifth power (1.072×) and read (1.265×).
The mixed hash lookup control stayed flat against the starting build at
2.48 ms for two million operations, against 3.63 ms for Blood.
The growing append moved in opposite directions between the main run
and the repeat. Blood led in both.

## Verification and method

A clean tree at `0180db6e5`, the starting tree and the final strict build
all printed `VERIFIED stage 1 .ll == stage 2 .ll`. All 179
[Cinder checks](../../../bits/tungsten-cinder/spec/cinder_spec.w),
the assembly tests, 11 focused compiler fixtures, the
[WIRE](../../../scripts/test-typed-raw-wire.sh) and exact-ivar checks passed.
[Dispatch](../../../spec/compiler/polymorphic_inline_cache_spec.w),
[appends](../../../spec/compiler/short_literal_append_spec.w) and loop
constants ran on Cinder, Clang, the interpreter and Ruby. Both native
backends passed the [shift](../../../spec/compiler/bigint_shift_remainder_spec.w),
[product and scratch](../../../spec/compiler/bigint_karatsuba_storage_spec.w),
carry, borrow and reciprocal tests. The [differential check](arithmetic_check.rb)
verified every digit of 288 signed products and powers per backend
against Ruby.

The host was an Apple M3 Max on macOS 27.3.1 with LLVM 23.1.7 and
[Blood 0.0.22](https://github.com/anomalyco/blood/tree/0d07ddcf89721ce27cff19f8a346029fc0f28937).
All timing runs used release builds. Programs alternate execution order
within each round. The [matrix](../run.rb) verifies exact integer answers
before timing, then checks the timed checksums. The fixed divisor permits
reuse. One floating-point row uses explicit FMA in Blood to match the
fused operation Tungsten permits.

The machine paused during testing. The [interrupted series](interrupted/)
show large shifts in absolute time across all three programs. The tables
use complete fresh runs for flow, literals and the affected arithmetic
repeats. The matrix includes all ten
rounds. Recomputing the counts with only its first eight rounds, before
the interruption, gave the same totals on both backends. The 5% band is
a descriptive threshold. Individual cases near it can change between
runs, and it is not a statistical confidence interval.

## Reproduction

Follow the [Blood setup](../README.md#reproduce) and run from the checkout
root. For paired runs, `BASELINE` is an absolute directory with the two
starting Tungsten binaries `w` and `llvm` and copies of `{cinder,clang}`
in each of `flow`, `append`, `pairs` and `alternating`. Build the same
driver on both trees, including the new `--alternating` variant.
`EARLIER` is the same layout from before the two-way cache. For a fresh
comparison without either historical build, omit the baseline exports,
scalar diagnostic, historical runs and summary generation.

```bash
bin/tungsten build --strict --release --no-bits
bench=benchmarks/blood
out="$bench/primary"
export TUNGSTEN_INCREMENTAL=0
ruby "$bench/dispatch/flow.rb" --build-only
ruby "$bench/dispatch/append.rb" --build-only
mkdir -p build/blood/pair-ir
TUNGSTEN_LL_DIR="$PWD/build/blood/pair-ir" ruby "$bench/dispatch/append.rb" --pairs --build-only
ruby "$bench/dispatch/append.rb" --alternating --build-only
ruby "$bench/build.rb" w llvm blood fma
ruby "$out/arithmetic_check.rb"

export BASELINE BASELINE_LLVM=1 DISPATCH_BASELINE="$BASELINE"
ruby "$bench/dispatch/flow.rb" --run-only > "$out/flow.csv"
ruby "$bench/dispatch/append.rb" --run-only --alternating > "$out/alternating.csv"
ruby "$bench/dispatch/append.rb" --run-only --pairs > "$out/pairs.csv"
ruby "$bench/dispatch/append.rb" --run-only > "$out/append.csv"
ruby "$bench/dispatch/append.rb" --run-only > "$out/recheck-append.csv"
ruby "$out/scalar.rb" build/blood/pair-ir/literal.ll > "$out/scalar.csv"
RUNS=10 MS=12 ruby "$bench/run.rb" > "$out/results.csv"
FILTER='^(rem-1024-512|rem-4096-4064|pow5-256-256|mul-128-128|mul-256-256|mul-1024-256|mul-1024-1024|mul-4096-4096|mul-32768-32768|read-4096-4096|add-256-256|add-1024-1024|sub-256-256|sub-1024-1024|map|update|append)$' \
  RUNS=20 MS=20 ruby "$bench/run.rb" > "$out/recheck.csv"
FILTER='^(shl-1024-1024|shl-256-256|mul-4096-63|mul-1600-1600|shl-4096-4096)$' \
  RUNS=20 MS=22 ruby "$bench/run.rb" > "$out/controls.csv"
DISPATCH_BASELINE="$EARLIER" ruby "$bench/dispatch/flow.rb" --run-only > "$out/recovery-flow.csv"
FILTER='^(mul-1024-256|mul-32768-32768|pow5-256-256|read-4096-4096|add-1024-1024|mul-128-128|sub-1024-1024|rem-1024-512)$' \
  BASELINE="$EARLIER" RUNS=20 MS=22 ruby "$bench/run.rb" > "$out/recovery.csv"
ruby "$out/summary.rb" > "$out/MEASUREMENTS.md"
```

The `before` CSVs use the same historical commands with the starting
executables as the current programs. The adjacent comparison also
uses `DISPATCH_BASELINE="$EARLIER"` with `--pairs`.

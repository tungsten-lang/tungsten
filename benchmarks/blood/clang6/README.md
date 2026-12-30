# Shifts, cyclic reads, sparse cases and string building

[All timings and raw rounds](MEASUREMENTS.md) · [LLVM and ARM64](code.md) · [Blood upstream review](UPSTREAM.md)

**Clang took 11.95% less time at 256 bits and 2.67% less time at 576 bits**
for a BigInt left shift by 13 across 120 and 90 paired rounds,
respectively. At 1,024 bits Clang took 0.47% more time. Cinder improved
at all three widths.

Clang beat Blood in all 20 rounds on each of the six previously slower
cases. The largest change was in alternating literal writes, where
the compiler now fills the entire output pattern.

## Left shift by 13

The [30-round comparison](shifts.csv) used the starting and final
Tungsten binaries in each round. Times are medians in ns/op. Change is
the median percentage difference within rounds. A negative percentage
means less time. Ratios of the two time medians may differ from the
paired result. The win count compares Clang with its own starting build.

| Width | Cinder start → final | Change | Clang start → final | Change | Clang wins | Blood |
|---|---:|---:|---:|---:|---:|---:|
| 256 bits | 9.597 → 9.371 | −3.06% | 7.711 → 6.647 | −13.18% | 28/30 | 13.063 |
| 512 bits | 10.686 → 10.415 | −2.62% | 8.140 → 8.106 | −1.66% | 17/30 | 15.783 |
| 576 bits | 10.703 → 10.403 | −2.69% | 8.113 → 8.174 | −0.64% | 16/30 | 16.439 |
| 1,024 bits | 11.498 → 11.217 | −2.38% | 8.806 → 8.975 | +3.07% | 9/30 | 19.246 |

The original slowdowns came from a comparison with the build before the
[1,024-bit work](../wide1024/README.md). I checked against that same
earlier executable twice, first with the starting tree and then with
the final tree. The 576-bit issue reproduced in the new baseline. At
256 bits the sign of the original small difference varied between runs.

| Clang | [Start vs earlier, 20 rounds](before-shift.csv) | [Final vs earlier, 25 rounds](recovery.csv) | Earlier → final, ns | Final wins |
|---|---:|---:|---:|---:|
| 256 bits | −3.37% | −12.70% | 7.675 → 6.703 | 24/25 |
| 576 bits | +6.85% | −1.33% | 7.977 → 7.914 | 14/25 |
| 1,024 bits | −2.82% | −1.64% | 8.943 → 8.787 | 18/25 |

The [four-limb path](code.md#bigint-shifts) now computes the address
of the high limb independently of the sign of a borrowed view. The
ARM64 helper handles five through eight pairs without a loop. Longer
inputs walk backward eight pairs at a time.

In the [40-case boundary sweep](widths.csv), neither backend slowed by
over 5% on any width. The 256- and 576-bit Clang shifts improved by
6.88% and 2.28%. That sweep includes inputs 13 bits short of each limb
boundary to test shifts with no additional output word.

A [50-round repeat](controls.csv) and the [pooled controls](MEASUREMENTS.md#pooled-controls)
check the same binaries over different timing intervals. The pooled
change counts each round once across the main run, the boundary sweep
and the focused runs that include the width. It excludes the historical
baseline.

| Width | Clang change in repeat | Pooled Cinder change | Pooled Clang change | Clang wins |
|---|---:|---:|---:|---:|
| 256 bits | −5.21% | −2.84% | −11.95% | 110/120 |
| 576 bits | −3.18% | −2.57% | −2.67% | 57/90 |
| 1,024 bits | −0.42% | −2.53% | +0.47% | 57/120 |

The 576-bit improvement is smaller and less consistent. Clang won 16
of the first 30 rounds and 34 of 50 in the repeat. The 1,024-bit
results straddle zero. In the first 30 rounds Clang took 3.07% longer,
in the repeat it took 0.42% less time, and against the earlier build
it took 1.64% less time.

## The six previous Blood leads

Each row compares Clang with its starting build and with Blood over
20 rounds. A factor above one favors the new Clang build. The last
column counts rounds in which it beat Blood. These are ns per read,
switch or individual literal write.

| Operation | Clang start → final | Speedup | Cinder final | Blood | Clang vs Blood | Wins |
|---|---:|---:|---:|---:|---:|---:|
| Read 1,024 bits | 1.094 → 0.329 | 3.319× | 0.325 | 0.626 | 1.918× | 20/20 |
| Read 4,096 bits | 1.088 → 0.326 | 3.317× | 0.333 | 0.631 | 1.922× | 20/20 |
| Read 16,384 bits | 1.081 → 0.327 | 3.322× | 0.327 | 0.680 | 2.053× | 20/20 |
| Sparse switch | 2.729 → 1.290 | 2.124× | 1.175 | 1.426 | 1.106× | 20/20 |
| Two adjacent 40-byte literals | 10.284 → 2.217 | 4.622× | 2.286 | 3.066 | 1.349× | 20/20 |
| Alternating bytes | 1.940 → 0.062 | 28.511× | 0.057 | 0.941 | 15.247× | 20/20 |

The [reads](recheck.csv) visit the same four elements repeatedly.
The original loop decoded each boxed value every time. A guarded
stack copy lets Clang perform the reduction in seven instructions
per iteration. ARM64 Cinder already knew how to optimize this case.
The [two-literal](pairs.csv) and [alternating](alternating.csv) loops
now reserve the destination once and repeat a byte pattern. This
explains why the figures can be below a CPU cycle per logical write.

The [sparse switch](flow.csv) now rules out misses with a bit test.
Its advantage depends on the sequence of keys. The standard test
uses bits 15–20. Here are two other starting bits for the same six-bit
window, measured in ns per switch. The totals below exclude these
sensitivity checks.

| Window | Cinder | Clang | Blood | Clang wins vs Blood |
|---|---:|---:|---:|---:|
| [Bit 4](flow-4.csv) | 1.114 | 1.463 | 1.255 | 0/12 |
| [Bit 25](flow-25.csv) | 1.542 | 1.392 | 3.143 | 12/12 |

## Parsing, dispatch and one-byte writes

The [parser and shift controls](recheck.csv), [dynamic receivers](flow.csv)
and [four-million-write tests](byte-long.csv) are separate 20-round
runs. The columns use the same conventions as the shift table.

| Operation | Cinder start → final | Change | Clang start → final | Change | Clang wins | Blood |
|---|---:|---:|---:|---:|---:|---:|
| Parse 256 bits | 26.235 → 25.898 | −1.03% | 22.755 → 22.847 | +0.99% | 4/20 | 26.922 |
| Parse 1,024 bits | 95.280 → 95.677 | +0.18% | 92.769 → 92.573 | −0.39% | 13/20 | 151.963 |
| Shift 4,096 bits | 17.607 → 17.243 | −1.62% | 14.044 → 13.688 | −2.11% | 20/20 | 36.938 |
| Single class | 2.779 → 2.786 | +0.20% | 2.734 → 2.741 | +0.17% | 6/20 | — |
| Two classes | 3.213 → 3.185 | −0.73% | 3.417 → 3.425 | +0.23% | 7/20 | — |
| One repeated byte | 0.054 → 0.054 | −0.09% | 0.052 → 0.053 | −0.69% | 11/20 | 0.916 |
| Two adjacent bytes | 0.057 → 0.052 | −10.39% | 0.058 → 0.053 | −7.18% | 17/20 | 0.787 |
| Alternating bytes | 0.865 → 0.056 | −93.53% | 1.424 → 0.057 | −96.25% | 20/20 | 0.935 |

The one-byte cases take only about 20 microseconds for 400,000 writes.
I repeated each test in four more 20-round batches. The table pools
the original and repeat rounds with equal weight. It covers
[single writes](append-repeat.csv), [adjacent pairs](pairs-repeat.csv)
and [four million writes](byte-repeat.csv). The repeated single-byte
literal still compiles to a bulk fill. A pair of identical bytes can
now use that fill too.

| One-byte writes | Cinder ns | Change | Clang ns | Change | Clang wins | Blood ns |
|---|---:|---:|---:|---:|---:|---:|
| Single, 400,000 | 0.055 | −0.81% | 0.054 | +0.76% | 50/100 | 0.920 |
| Single, 4 million | 0.053 | −0.43% | 0.053 | −0.14% | 51/100 | 0.916 |
| Adjacent, 400,000 | 0.054 | −9.98% | 0.054 | −5.86% | 65/100 | 0.783 |
| Adjacent, 4 million | 0.053 | −6.77% | 0.053 | −7.18% | 83/100 | 0.784 |
| Alternating, 4 million | 0.057 | −93.51% | 0.058 | −96.21% | 100/100 | 0.936 |

The [three-way comparison](code.md#keeping-single-byte-appends-fast)
also measured a version where the shared fill helper stayed out of
line. Inlining it lets the compiler remove the tail checks when one
literal repeats.

## Full release comparison

Across the [144 comparable cases](MEASUREMENTS.md#comparisons-with-blood),
Clang won 126 and was close in 18. Cinder won 129 and was close in
15. The criterion is a median paired speed ratio above 1.05 for a win
or below 1/1.05 for a loss. Everything between those thresholds counts
as close. Neither backend lost by this measure in the standard suite.

The suite weights 99 integer cases separately. Among the 30 general
workloads and call or control-flow cases, Clang won 12 and Cinder won
17. The remaining cases were close. Different workloads or inputs can
change the ranking, as the extra sparse switches show.

For the [120 main cases](results.csv) the median absolute change
relative to the starting binaries was 0.4% on Cinder and 0.5% on
Clang. Two changes exceeded 5% in the slower direction on Cinder.
I repeated both in [30 additional rounds](products.csv).

| Multiply | Cinder main run | Cinder repeat, ns | Repeat change | Clang repeat change | Blood repeat, ns |
|---|---:|---:|---:|---:|---:|
| 128 bits | +5.41% | 14.288 → 15.065 | +5.72% | +0.16% | 16.331 |
| 256 bits | +5.95% | 17.130 → 17.888 | +4.96% | −0.26% | 26.603 |

Cinder took longer than its starting build in every repeat round on
both inputs. In the linked binaries, the non-branch instructions
apart from PC-relative addressing were unchanged in
`w_bigint_mul_builtin_exact`, `w_rt_bigint_mul_split_small`,
`w_rt_bigint_mul_dispatch` and `w_rt_bigint_mul_schoolbook_into`.
The functions moved. For example, `w_bigint_mul_builtin_exact`
starts at `0x10011f6a0`, previously `0x10011f250`. This comparison
does not establish why those timings changed.

## What these timings cover

Both Tungsten backends compiled the same source in release mode on an
Apple M3 Max running macOS 27.3.1. The comparison uses Homebrew LLVM 23.1.7 and
[Blood v0.0.22](https://github.com/anomalyco/blood/tree/0d07ddcf89721ce27cff19f8a346029fc0f28937).
The Blood compiler and inputs stayed fixed through all runs. Rebuilding
the six Blood executables after the source update produced identical
bytes. The [upstream review](UPSTREAM.md) covers subsequent
source changes separately.

The [integer driver](../build.rb) uses four inputs. Its read test converts
the low word of each input and accumulates a checksum. It measures a
repeating four-element cycle. It does not traverse every byte of a
16,384-bit integer. The [append tests](../dispatch/append.rb) time
construction of a string in a reserved buffer with no intervening
observations. This lets Tungsten replace entire eligible loops with
a repeated fill. Times are per logical write, including two writes per
iteration for adjacent literals. The [flow tests](../dispatch/flow.rb)
use two million transitions and check the final state with Ruby.
Blood has no matching dynamic receiver benchmark.

The [runner](../run.rb) verifies full results before timing integer
operations and checks each timed checksum. Each program runs separately.
The order rotates within each case. The starting baseline is the working
tree at the end of the [previous comparison](../wide1024/README.md),
including its uncommitted changes. The generated Tungsten driver was
byte-identical before and after. The checkout also received independent
BigInt division work (`28604df02`) during these runs. Treat the main
division timings as comparisons of complete builds. Clean HEAD at the
start (`88932d5a6`), the starting tree and the final strict build all printed
`VERIFIED stage 1 .ll == stage 2 .ll`.

## Regression coverage

* The [shift spec](../../../spec/compiler/bigint_shift_remainder_spec.w)
  compares signed views and stored negative lengths against multiplication,
  on both sides of a carry and across vector boundaries.
* The [loop spec](../../../spec/compiler/bounded_loops_spec.w) checks
  key 63, out-of-range aliases, nonzero backing offsets, modified arrays,
  mixed tags, negative starting indices, partial periods, nested loops,
  a non-unit stride and live values after a loop.
* The [append spec](../../../spec/compiler/short_literal_append_spec.w)
  checks wide patterns, embedded zeros, ASCII flags, empty and unequal
  branches, both phases, distinct receivers, growth and post-loop state.
  It also caught a separate bug on the clean starting commit. Concatenation can return
  a rope. Dynamic multiplication of that string by an integer used the
  numeric fallback and could return zero. The [runtime](../../../core/runtime/bigint_rt.w#L5592)
  now sends it to the existing string repeat implementation.
* Thirteen focused specs passed per native backend. Five also ran on
  each of the interpreter and Ruby engines. [WIRE checks](../../../scripts/test-typed-raw-wire.sh),
  ARM64 assembly checks and C call contract checks passed.
* The [driver checks](check.rb) cover 66 mixed-sign and partial reads
  and 24 odd and even append cases per backend. The existing
  [prefix and carry](../wide1024/check.rb), [arithmetic](../shortparse/arithmetic_check.rb)
  and [boundary](../edges/arithmetic_check.rb) checks verified 3,460
  full results and checksums per backend.
* The optional [ARM64 window check](funnel.c) places read-only inputs
  and writable outputs against guard pages at either end. It compares
  each word with a scalar calculation for 5 through 257 pairs and
  shifts from 1 to 63. All 63,756 runs passed. The harness checks
  that both linked drivers contain the exact tested instructions.

## Reproduction

Use the [toolchain setup](../README.md#reproduce) and run from the
checkout root. Before rebuilding, save `build/blood/{w,llvm}` and
`build/blood/{flow,append,pairs,alternating}/{cinder,clang}` under
matching names in a separate directory. Set `BASELINE` to that absolute
directory. For just the current three programs, leave the baseline
variables unset and omit the paired summary. Use a fresh output folder
to keep the recorded CSVs intact.

```sh
bench=benchmarks/blood
out=$(mktemp -d)
bin/tungsten build --strict --release --no-bits
ruby "$bench/dispatch/flow.rb" --build-only
ruby "$bench/dispatch/append.rb" --build-only
ruby "$bench/dispatch/append.rb" --build-only --pairs
ruby "$bench/dispatch/append.rb" --build-only --alternating
ruby "$bench/build.rb" w llvm blood fma
LLVM_OBJDUMP="$(dirname "$(bin/commands/toolchain.sh cc)")/llvm-objdump" ruby "$bench/wide1024/check.rb"
ruby "$bench/shortparse/arithmetic_check.rb"
ruby "$bench/edges/arithmetic_check.rb"
LLVM_OBJDUMP="$(dirname "$(bin/commands/toolchain.sh cc)")/llvm-objdump" ruby "$bench/clang6/check.rb"
if [ -n "$BASELINE" ]; then
  export BASELINE BASELINE_LLVM=1 DISPATCH_BASELINE="$BASELINE"
fi
SHIFT_PARSE_WIDTHS=1 RUNS=30 MS=35 FILTER='^shl-(256-256|512-512|576-576|1024-1024)$' \
  ruby "$bench/run.rb" > "$out/shifts.csv"
RUNS=20 MS=20 FILTER='^((parse|shl)-(256-256|1024-1024|4096-4096)|read-.*)$' \
  ruby "$bench/run.rb" > "$out/recheck.csv"
ruby "$bench/dispatch/flow.rb" --run-only > "$out/flow.csv"
ruby "$bench/dispatch/append.rb" --run-only --alternating > "$out/alternating.csv"
ruby "$bench/dispatch/append.rb" --run-only --pairs > "$out/pairs.csv"
ruby "$bench/dispatch/append.rb" --run-only > "$out/append.csv"
{
  ruby "$bench/dispatch/append.rb" --run-only --long-byte
  ruby "$bench/dispatch/append.rb" --run-only --long-byte --pairs | tail -n +2
  ruby "$bench/dispatch/append.rb" --run-only --long-byte --alternating | tail -n +2
} > "$out/byte-long.csv"
SHIFT_PARSE_WIDTHS=1 RUNS=10 MS=14 ruby "$bench/run.rb" > "$out/widths.csv"
RUNS=10 MS=12 ruby "$bench/run.rb" > "$out/results.csv"
SHIFT_PARSE_WIDTHS=1 RUNS=50 MS=28 FILTER='^shl-(256-256|576-576|1024-1024)$' \
  ruby "$bench/run.rb" > "$out/controls.csv"
RUNS=30 MS=26 FILTER='^mul-(128-128|256-256)$' ruby "$bench/run.rb" > "$out/products.csv"
for shift in 4 25; do
  (unset DISPATCH_BASELINE; CASE_SHIFT=$shift ruby "$bench/dispatch/flow.rb") > "$out/flow-$shift.csv"
done
```

Repeat the long-byte group four times for `byte-repeat.csv`. Repeat the
pairs and single literal commands four times each for `pairs-repeat.csv`
and `append-repeat.csv`. Concatenate each group with one header, adding
0, 20, 40 and 60 to the round column for successive invocations.
Each invocation has its own warm-up.

The historical comparison uses the saved binaries from before the
[previous change](../wide1024/README.md) as the baseline. On the starting
build, run 20 rounds with a 26 ms target for the two filters
`^shl-(256-256|576-576|1024-1024)$` (with `SHIFT_PARSE_WIDTHS=1`) and
`^(read-.*|parse-256-256|parse-1024-1024)$`. Repeat the flow, pairs
and long alternating append commands to complete the five starting tables.
On the final build, rerun the same historical shift comparison with
`RUNS=25 MS=25`. The other tables use the immediate starting binaries.

Regenerate [the measurement tables](MEASUREMENTS.md) from the recorded
CSVs with `ruby benchmarks/blood/clang6/summary.rb`. The script checks the
case counts, round numbers, iteration counts, times and presence of
checksums.

# Recovering 1,024-bit decimal parsing and left shift on Clang

[Measurements and raw rounds](MEASUREMENTS.md) · [LLVM IR and machine code](code.md) · [Previous run](../shortparse/README.md)

Tungsten compiled with Clang spent **3.64% less time parsing**
and **2.36% less time shifting left** on 1,024-bit integers in the
[20-round comparison](recheck.csv) with the starting build. Both
operations returned to roughly their earlier speeds. The parser scales
the first three digits and the middle eight digits of each 19-digit
group independently. The exported shift function enters the typed
implementation directly. ARM64 also handles five to seven adjacent
limb pairs with two overlapping vector blocks.

## Focused comparison

The times are medians in ns/op. The change column uses the median
of the final time divided by the starting time within each round,
minus one. A negative number means less time. The two statistics
can differ when CPU speed changes between rounds.

| Operation | Cinder start → final | Clang start → final | Clang change | Clang faster rounds | Blood |
|---|---:|---:|---:|---:|---:|
| Parse 1,024 bits | 117.192 → 115.250 | 113.798 → 111.009 | −3.64% | 16/20 | 183.863 |
| Shift 1,024 bits left by 13 | 14.136 → 14.076 | 10.812 → 10.600 | −2.36% | 15/20 | 23.807 |
| Parse 256 bits | 31.737 → 31.982 | 27.794 → 27.367 | −0.46% | 13/20 | 33.289 |
| Shift 256 bits left by 13 | 11.635 → 11.636 | 9.168 → 9.387 | +1.11% | 9/20 | 15.979 |
| Shift 4,096 bits left by 13 | 20.777 → 21.891 | 16.699 → 17.170 | −1.57% | 17/20 | 45.338 |

## Did the regressions disappear?

The two regressions date to different changes. Each row uses the same
saved pre-regression executable for both comparisons.

| Clang, 1,024 bits | Start vs earlier, 18 rounds | Final vs earlier, 25 rounds | Earlier → final in the second run | Final faster rounds |
|---|---:|---:|---:|---:|
| Parse | [+1.13%](before-parse.csv) | [−1.17%](recovery-parse.csv) | 110.286 → 110.368 ns | 18/25 |
| Shift left by 13 | [+2.01%](before-shift.csv) | [−0.87%](recovery-shift.csv) | 10.751 → 10.877 ns | 14/25 |

The paired gains against the earlier binaries are small. Comparing
the two independent time medians gives a difference of +0.07% for
parsing and +1.17% for shifting. These comparisons support recovery
to roughly the earlier speeds. The 14 shift wins in 25 rounds give
little evidence for an additional advantage over that build.

The parser comparison uses the binaries saved before the
[short decimal work](../shortparse/README.md). The shift comparison
uses those saved before the [256-bit shift work](../edges/README.md).
Only times from the same paired experiment should be compared.

The same [parser comparison](recovery-parse.csv) shows the 256-bit
optimization still saves 5.02% on Clang and 13.58% on Cinder over
the earlier build. Against the immediate starting build the paired
changes were −0.46% and −0.32% respectively.

## Dispatch and byte writes

The [receiver test](flow.csv) covers single-class and alternating
dispatch. Times are ns per call. Blood has no equivalent dynamic
receiver case in the suite.

| Receivers | Cinder start → final | Change | Clang start → final | Change |
|---|---:|---:|---:|---:|
| One class | 3.105 → 3.158 | +0.18% | 3.077 → 3.100 | +0.43% |
| Two alternating classes | 3.710 → 3.685 | +0.62% | 3.843 → 4.016 | +1.79% |

In a [second run](flow-repeat.csv) both dispatch cases changed by less
than 0.7% on both backends. The [linked caller loops](code.md#dispatch-and-byte-writes)
match the starting versions after accounting for relocated addresses.

The [first](byte-long.csv) and [second](byte-repeat.csv) four-million-byte
runs give 40 paired observations per case. Times below combine the two
runs in ns per byte. Repeating a literal allows bulk writes. Alternating
bytes keeps the individual writes observable. Blood remains faster than
Clang on the alternating case.

| Pattern | Cinder | Change | Clang | Change | Blood |
|---|---:|---:|---:|---:|---:|
| Repeated literal | 0.064 | +0.52% | 0.063 | −3.19% | 1.070 |
| Two adjacent literals | 0.074 | +3.93% | 0.072 | −1.17% | 0.951 |
| Alternating bytes | 1.113 | −0.68% | 1.848 | −1.25% | 1.171 |

## Short vector shifts

The [width sweep](widths.csv) checks 40 combinations of sizes and
operations, both with and without a new output limb for the shift.
The [20-round repeat](shift-repeat.csv) isolates the new NEON path
and neighboring widths. Shifting six to eight limbs uses the new
path. The four-limb fast path and the eight-pair loop remain in place.

| Left shift by 13 | Cinder start → final | Change | Clang start → final | Change | Blood |
|---|---:|---:|---:|---:|---:|
| 256 bits | 11.263 → 11.216 | −0.17% | 8.643 → 8.975 | +6.49% | 15.000 |
| 320 bits | 12.491 → 13.035 | +2.73% | 10.290 → 10.061 | −3.36% | 17.139 |
| 384 bits | 12.982 → 12.497 | −2.37% | 10.755 → 9.501 | −11.25% | 13.212 |
| 448 bits | 13.458 → 12.489 | −7.23% | 11.127 → 9.626 | −14.29% | 17.908 |
| 512 bits | 13.809 → 12.557 | −9.52% | 11.280 → 9.633 | −15.25% | 18.890 |
| 576 bits | 12.464 → 12.601 | +0.28% | 9.303 → 9.905 | +5.35% | 19.404 |
| 1,024 bits | 13.489 → 13.411 | −0.33% | 10.411 → 10.058 | −4.08% | 22.884 |

No case in the 40-case sweep slowed by more than 5%. In the repeat
above, Clang took more time at 256 and 576 bits. A [longer 30-round
check](boundary.csv) measured smaller slowdowns of 1.84% and 1.56%
respectively. Clang's 256-bit shift still took [8.83% less time](recovery-shift.csv)
than before the four-limb specialization. At 1,024 bits the longer
check confirmed the gain, with 2.62% less time and 25 wins in 30 rounds.

## Broader comparison

The [144 comparable cases](MEASUREMENTS.md#comparisons-with-blood)
include 99 integer cases across operand widths. Each case counts once.
Using a 1.05× threshold in either direction, Cinder beat Blood in 129
cases and was close in 15. Clang beat Blood in 119, was close in 19
and lost six. Blood led Clang on three cyclic BigInt reads, a sparse
switch, adjacent 40-byte literals and alternating one-byte appends.

Across the [120 main benchmarks](results.csv), the median absolute
change against the starting build was 0.6% on both backends. The
largest outlier was Cinder multiplying two 65,536-bit numbers at
+21.87%. A [20-round repeat](controls.csv) brought multiplication
and formatting within 1.1% but still showed +5.32% for Cinder squaring.
In a [longer 30-round run](large.csv) all three stayed within 1%
on both backends. The multiplication and squaring code can use
multiple cores, making those times sensitive to scheduling. The
measurements do not establish a persistent loss there.

## Verification

These release builds ran on an Apple M3 Max running
macOS 27.3.1 with Homebrew LLVM 23.1.7 and
[Blood 0.0.22](https://github.com/anomalyco/blood/tree/0d07ddcf89721ce27cff19f8a346029fc0f28937).
The drivers ran one at a time. Parsing and shifting use a single thread.
Large balanced products can run [three Karatsuba tasks](../../../core/runtime/bigint_rt.w#L2736)
via [dispatch_apply_f](../../../core/runtime/bigint_rt.w#L2967).

Clang and Cinder use the same Tungsten source. The four input strings
are in memory before timing. Arithmetic includes producing a result
and reading the low bits for the checksum. The driver validates all
four full results against Ruby before calibrating each integer case,
then checks the timed outputs and rotates program order.

Clean HEAD `f8397e6c2`, the starting working tree and the final strict
build all printed `VERIFIED stage 1 .ll == stage 2 .ll`. Timings use
the local starting tree, including its existing changes. The release
driver source matched the saved starting driver byte for byte.

* [Decimal tests](../../../spec/compiler/decimal_groups_spec.w#L44)
  cover uneven groups, both signs and the boundaries around 2¹⁰²⁴.
  They passed on both native backends, the interpreter and Ruby.
* [Shift tests](../../../spec/compiler/bigint_shift_remainder_spec.w#L53)
  cover 15, 16 and 17 limbs on each side of the carry threshold,
  including negative headers and shared views. Both shift directions
  exercise each overlap length, discarded bits and word offsets.
  Both native backends passed all 13 focused specs. The interpreter
  and Ruby each passed their five applicable specs. Both ARM64 assembly checks and the
  foreign-call contract verifier passed.
* [The release check](check.rb) exercises every possible three-digit
  prefix in both the seed and the loop. The optional linked-code
  assertion failed on the old extra jump and passed after the change.
  With the [short decimal checks](../shortparse/arithmetic_check.rb)
  and [shift checks](../edges/arithmetic_check.rb) the three scripts
  verified 3,460 full results and checksums per native backend.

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
if [ -n "$BASELINE" ]; then
  export BASELINE BASELINE_LLVM=1 DISPATCH_BASELINE="$BASELINE"
fi
FILTER='^((parse|shl|add|sub|mul)-(256-256|1024-1024|4096-4096)|append|map|sieve)$' \
  RUNS=20 MS=18 ruby "$bench/run.rb" > "$out/recheck.csv"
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
```

The historical checks require the saved parser and shift binaries in
`EARLIER_PARSE` and `EARLIER_SHIFT`. Run the same filters on the starting
build with `RUNS=18 MS=22` to produce `before-parse.csv` and
`before-shift.csv`. For the final build use the following commands.

```sh
BASELINE="$EARLIER_PARSE" RUNS=25 MS=28 FILTER='^parse-(256-256|1024-1024|4096-4096)$' \
  ruby "$bench/run.rb" > "$out/recovery-parse.csv"
BASELINE="$EARLIER_SHIFT" RUNS=25 MS=28 FILTER='^shl-(256-256|1024-1024|4096-4096)$' \
  ruby "$bench/run.rb" > "$out/recovery-shift.csv"
cp "$bench/wide1024/summary.rb" "$out/"
ruby "$out/summary.rb" > "$out/MEASUREMENTS.md"
```

### Additional repeats

Rerun the flow and append commands with the output names
`flow-repeat.csv`, `alternating-repeat.csv`, `pairs-repeat.csv`,
`append-repeat.csv` and `byte-repeat.csv` for the additional checks.
Keep the same starting baseline.

```sh
SHIFT_PARSE_WIDTHS=1 RUNS=20 MS=22 \
  FILTER='^shl-(256-256|320-320|384-384|448-448|512-512|576-576|1024-1024)$' \
  ruby "$bench/run.rb" > "$out/shift-repeat.csv"
RUNS=20 MS=22 \
  FILTER='^(append|format-65536-65536|mul-65536-65536|parse-1024-1024|parse-256-256|shl-1024-1024|shl-256-256|shl-4096-4096|square-65536-65536)$' \
  ruby "$bench/run.rb" > "$out/controls.csv"
RUNS=30 MS=48 FILTER='^(mul-65536-65536|square-65536-65536|format-65536-65536)$' \
  ruby "$bench/run.rb" > "$out/large.csv"
SHIFT_PARSE_WIDTHS=1 RUNS=30 MS=40 FILTER='^shl-(256-256|576-576|1024-1024)$' \
  ruby "$bench/run.rb" > "$out/boundary.csv"
ruby "$out/summary.rb" > "$out/MEASUREMENTS.md"
```

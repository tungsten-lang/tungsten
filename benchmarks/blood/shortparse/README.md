# Decimal parsing and fixed-width arithmetic

[All timings and raw rounds](MEASUREMENTS.md) · [LLVM IR and linked ARM64 code](code.md) · [Previous results](../edges/README.md)

In the 20-round repeat, Cinder parsed the 256-bit inputs in **26.28 ns**
against **27.15 ns** for Blood and **22.90 ns** for Tungsten through
Clang. Cinder beat Blood in all 20 rounds. The median paired advantage
was 1.039×, within this suite's 5% close band. The starting Cinder
binary took 30.425 ns.

Cinder's 256-bit subtraction and Clang's 256- and 1,024-bit additions
each improved in 20 of 20 rounds against the starting binaries.

## The three regressions

The [focused repeat](recheck.csv) compares the same Tungsten source
before and after these changes on each backend. Times are median
nanoseconds per operation. Gains are median within-round speedups.

| Operation | Cinder start → final | Cinder gain | Clang start → final | Clang gain | Blood |
|---|---:|---:|---:|---:|---:|
| Parse 256 bits | 30.425 → 26.277 | 1.156× | 24.148 → 22.899 | 1.052× | 27.150 |
| Subtract 256 bits | 8.591 → 8.026 | 1.070× | 7.220 → 7.150 | 1.003× | 12.789 |
| Add 256 bits | 7.498 → 7.436 | 1.002× | 6.952 → 6.604 | 1.047× | 14.530 |
| Add 1,024 bits | 8.355 → 8.328 | 1.001× | 8.083 → 7.786 | 1.038× | 20.042 |
| Shift 256 bits left by 13 | 9.714 → 9.705 | 1.000× | 7.573 → 7.643 | 0.992× | 12.937 |
| Shift 1,024 bits left by 13 | 11.677 → 11.666 | 1.001× | 9.306 → 9.032 | 1.034× | 19.603 |
| Parse 1,024 bits | 105.963 → 100.071 | 1.060× | 94.827 → 96.884 | 0.982× | 153.809 |
| Parse 4,096 bits | 796.202 → 778.304 | 1.022× | 748.360 → 748.201 | 1.001× | 2338.565 |

The [starting comparison](before.csv) reproduced the earlier losses.
The next table compares each affected operation directly against the
same saved **pre-regression** binaries. See the
[20-round run](recovery.csv) and [25-round repeat](recovery-long.csv). Each
percentage is the median change in elapsed time within a round.
A negative percentage means the newer binary took less time.

| Operation and backend | Start vs earlier | Final vs earlier, 20 rounds | Final vs earlier, 25 rounds |
|---|---:|---:|---:|
| Cinder subtract 256 bits | +3.8% | -3.0% | -3.6% |
| Clang add 256 bits | +4.4% | +0.3% | -0.3% |
| Clang add 1,024 bits | +3.5% | +0.8% | -0.1% |
| Clang shift 1,024 bits | +3.8% | +1.7% | +3.0% |

The two additions returned to within 1% of their pre-regression timings.
Subtraction beat its earlier time in both comparisons. The additional
1,024-bit Clang shift check improved against the starting tree but
remained 1.7–3.0% slower than the earlier binary. Clang also spent
about 2% more time parsing 1,024-bit values than at the start, while
Cinder gained 6% on that size.

## What changed

* The direct string path checks up to 32 bytes at a time. The decimal
  decoder forms pairs with one multiply and combines each 19-digit
  group without rechecking the digits. The benchmark mixes 77- and
  78-digit strings.
* Both signed-size tests now use conditional negation. Subtraction
  chooses the operand order from the high words and scans lower words
  only on a tie. A cleared high result still goes through normalization.
* The four- and eight-word add kernels write their own carry and
  length. Inlining the 24-word carry chain removes an extra pair of
  register saves in Clang's dispatcher. A first attempt to move the
  whole 24-word case out of line slowed Cinder at that width.

The [additional width sweep](widths.csv) covers all six fixed kernels and
three generic widths. It includes the two cases that slowed down in the
intermediate build. The 320-bit Clang subtraction instructions matched
the starting build after address normalization, so its timing change
alone does not establish an algorithmic cause.

| Operation | Cinder start → final | Cinder gain | Clang start → final | Clang gain | Blood |
|---|---:|---:|---:|---:|---:|
| Add 512 bits | 7.854 → 7.704 | 1.025× | 7.560 → 7.325 | 1.030× | 16.824 |
| Add 1,536 bits | 9.872 → 9.825 | 1.013× | 9.044 → 8.414 | 1.065× | 23.719 |
| Subtract 320 bits | 13.252 → 13.051 | 1.011× | 8.430 → 8.433 | 1.002× | 13.819 |

## Dispatch and byte appends

The [receiver tests](flow.csv) measure nanoseconds per dynamically
dispatched call. Blood has no comparable receiver test in this suite.

| Operation | Cinder start → final | Cinder gain | Clang start → final | Clang gain | Blood |
|---|---:|---:|---:|---:|---:|
| One receiver class | 2.851 → 2.864 | 0.997× | 2.821 → 2.826 | 1.000× | — |
| Two alternating classes | 3.280 → 3.259 | 1.001× | 3.508 → 3.518 | 1.000× | — |

Repeated literals can use a bulk fill. Alternating two bytes requires
one append per iteration. The [longer run](byte-long.csv) uses four
million appends per round, ten times the usual count. Times are in
nanoseconds per append. Adjacent writes count as two appends.

| Operation | Cinder start → final | Cinder gain | Clang start → final | Clang gain | Blood |
|---|---:|---:|---:|---:|---:|
| Repeated byte | 0.055 → 0.051 | 1.053× | 0.052 → 0.051 | 1.065× | 0.901 |
| Adjacent byte writes | 0.058 → 0.059 | 0.980× | 0.059 → 0.059 | 0.993× | 0.779 |
| Alternating bytes | 0.867 → 0.869 | 0.994× | 1.418 → 1.436 | 0.979× | 0.930 |

## Broader comparison

The [main suite](MEASUREMENTS.md) contributes 144 comparable cases.
A win takes a paired speed ratio over 1.05× in either direction.
The additional width sweep, longer runs and historical comparisons
are excluded from this tally.

| Group | Cinder wins / close / losses | Clang wins / close / losses |
|---|---:|---:|
| Integer size sweep, 99 cases | 97 / 2 / 0 | 96 / 0 / 3 |
| General workloads plus calls and control flow, 30 cases | 17 / 13 / 0 | 10 / 19 / 1 |
| Reserved appends, 15 cases | 15 / 0 / 0 | 13 / 0 / 2 |
| All 144 cases | **129 / 15 / 0** | **119 / 19 / 6** |

The two close Cinder integer cases were 256-bit parsing and formatting.
Blood's six clear wins against Clang were three cyclic BigInt reads,
sparse switch dispatch, alternating bytes and adjacent 40-byte appends.
The results are for these single-threaded kernels and this machine.
The integer and append cases dominate the total.

Relative to the starting binaries, Cinder had no loss beyond the 5%
band in the main suite. Clang's one such result was adjacent five-byte
appends. The initial run gave 0.913×. The [separate repeat](pairs-repeat.csv)
gave 1.075×, so that loss did not reproduce.

## Verification and reproduction

This run used an Apple M3 Max, macOS 27.3.1, LLVM 23.1.7 and
[Blood 0.0.22](https://github.com/anomalyco/blood/tree/0d07ddcf89721ce27cff19f8a346029fc0f28937).
"Clang" means the same Tungsten source compiled through the LLVM/Clang
backend. All three programs are release builds. Arithmetic timings include
producing the result, reading its low bits and accumulating a checksum.
The four decimal strings are already in memory. The timed region
excludes startup and input generation.

The [driver](../run.rb) checks complete arithmetic results against Ruby
before timing, checks timed answers across programs, shuffles workloads and
rotates program order. Control flow and append drivers also run a warmup.
We compare times within each round, then take the median of the ratios.
The median time columns are calculated separately. Small changes are
sensitive to code layout, clock speed and other work on the machine.

The clean build of `dbb05c042`, the starting working tree and the
final strict build all printed `VERIFIED stage 1 .ll == stage 2 .ll`.
The starting snapshot includes the local compiler and runtime changes
from the [preceding run](../edges/README.md). The **Earlier** binaries in
[before.csv](before.csv) and [recovery.csv](recovery.csv) are the same
pair saved before that work. The clean checkout serves as a bootstrap
check. Timings use the saved binaries so unrelated differences between
HEAD and the working tree stay out of the start-to-final comparison.

The [decimal tests](../../../spec/compiler/decimal_groups_spec.w) move
a digit through a five-group input, exercise carries near 2²⁵⁶ and check
non-digits on both sides of the scan boundaries. They ran on Cinder,
Clang, the interpreter and Ruby. Both native backends ran the
[arithmetic](../../../spec/compiler/bigint_addsub_edges_spec.w) and
[shift](../../../spec/compiler/bigint_shift_remainder_spec.w) tests,
including recycled buffers, signed headers, negated views, cancellation,
borrows and vector block boundaries. The 182 [Cinder checks](../../../bits/tungsten-cinder/spec/cinder_spec.w)
include both polarities of conditional negation and cases where folding
would lose a live value. Both ARM64 assembly checks and the foreign-call
contract verifier also passed. The [new full-value check](arithmetic_check.rb)
and [previous oracle](../edges/arithmetic_check.rb) verified 2,372 results
and their corresponding checksums on each native backend.

To reproduce, follow the [toolchain setup](../README.md#reproduce).
Use the checkout root. To compare two builds, save `build/blood/w`,
`build/blood/llvm` and each `{flow,append,pairs,alternating}/{cinder,clang}`
under the same names in a separate absolute directory named by
`BASELINE`. For a fresh three-way run leave the baseline variables unset
and skip the historical comparisons and the paired summary.

```sh
bench=benchmarks/blood
out="$bench/shortparse"
bin/tungsten build --strict --release --no-bits
ruby "$bench/dispatch/flow.rb" --build-only
ruby "$bench/dispatch/append.rb" --build-only
ruby "$bench/dispatch/append.rb" --pairs --build-only
ruby "$bench/dispatch/append.rb" --alternating --build-only
ruby "$bench/build.rb" w llvm blood fma
ruby "$out/arithmetic_check.rb"
ruby "$bench/edges/arithmetic_check.rb"

# For a paired run with the saved starting binaries
export BASELINE_LLVM=1 DISPATCH_BASELINE="$BASELINE"
FIXED_WIDTHS=1 RUNS=12 MS=14 ruby "$bench/run.rb" > "$out/widths.csv"
ruby "$bench/dispatch/flow.rb" --run-only > "$out/flow.csv"
ruby "$bench/dispatch/append.rb" --run-only --alternating > "$out/alternating.csv"
ruby "$bench/dispatch/append.rb" --run-only --pairs > "$out/pairs.csv"
ruby "$bench/dispatch/append.rb" --run-only > "$out/append.csv"
RUNS=10 MS=12 ruby "$bench/run.rb" > "$out/results.csv"
FILTER='^((parse|add|sub|shl|mul)-(256-256|1024-1024|4096-4096)|append|sieve|map)$' \
  RUNS=20 MS=18 ruby "$bench/run.rb" > "$out/recheck.csv"
```

For the historical comparison set `EARLIER` to the directory containing
the earlier `w` and `llvm`. Run the following command once with the
starting executables in `build/blood` using 15 rounds and saving
`before.csv`, then again as shown with the final executables.

```sh
FILTER='^(parse-256-256|add-256-256|sub-256-256|add-1024-1024|shl-1024-1024|shl-256-256|parse-1024-1024)$' \
  BASELINE="$EARLIER" BASELINE_LLVM=1 RUNS=20 MS=18 ruby "$bench/run.rb" > "$out/recovery.csv"
ruby "$out/summary.rb" > "$out/MEASUREMENTS.md"
```

The additional checks use the same release binaries. To include
them in the summary, run the following with both baseline directories
available.

```sh
{
  ruby "$bench/dispatch/append.rb" --run-only --long-byte
  ruby "$bench/dispatch/append.rb" --run-only --long-byte --pairs | tail -n +2
  ruby "$bench/dispatch/append.rb" --run-only --long-byte --alternating | tail -n +2
} > "$out/byte-long.csv"
ruby "$bench/dispatch/append.rb" --run-only --pairs > "$out/pairs-repeat.csv"
FILTER='^(parse-256-256|add-256-256|sub-256-256|add-1024-1024|shl-1024-1024)$' \
  BASELINE="$EARLIER" BASELINE_LLVM=1 RUNS=25 MS=32 ruby "$bench/run.rb" > "$out/recovery-long.csv"
ruby "$out/summary.rb" > "$out/MEASUREMENTS.md"
```

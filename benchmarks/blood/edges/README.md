# Decimal conversion, array reads, switches, the sieve and buffer growth

[Full results and raw rounds](MEASUREMENTS.md) · [LLVM IR and linked ARM64 code](code.md) · [Previous run](../primary/README.md)

The five gaps in the previous run covered eight
comparisons with Blood. On this M3 Max, Cinder now leads on all three
cyclic BigInt reads, 1,024-bit parsing, the sparse switch and the growing
buffer. The sieve is within 5%. Blood still wins on 256-bit parsing,
where Cinder cut the time by about two thirds and Clang took the lead.

Clang in these tables is the same Tungsten program compiled through
LLVM and Clang. The third program is written in Blood. We classify each
case by its median within-round ratio, counting leads greater than 1.05×.
Cases near the threshold can change categories between runs.

## Five gaps and the left shift

The tables show the [20-round repeat](recheck.csv), the
[additional arithmetic controls](arithmetic-repeat.csv) and
[control flow](flow.csv). Times are medians. Gains are the median of
paired starting time divided by final time, so they can differ slightly
from the quotient of the two printed columns.

### Nanoseconds per logical operation

| Work | Cinder start → final | Cinder gain | Clang start → final | Blood |
|---|---:|---:|---:|---:|
| Parse 256 bits | 91.822 → 30.724 | 2.997× | 63.037 → 24.329 | 27.539 |
| Parse 1,024 bits | 197.876 → 106.391 | 1.858× | 149.715 → 96.535 | 154.367 |
| Parse 4,096 bits | 999.899 → 800.039 | 1.247× | 902.423 → 753.625 | 2341.163 |
| Read 1,024 bits | 1.269 → 0.333 | 3.788× | 1.119 → 1.114 | 0.642 |
| Read 4,096 bits | 1.266 → 0.334 | 3.769× | 1.104 → 1.113 | 0.642 |
| Read 16,384 bits | 1.260 → 0.336 | 3.749× | 1.106 → 1.107 | 0.684 |
| Left shift 256 bits by 13 | 10.610 → 9.758 | 1.086× | 8.487 → 7.859 | 13.666 |
| Multiply two 256-bit values | 19.588 → 17.406 | 1.114× | 14.295 → 13.776 | 27.174 |
| Sparse switch | 2.755 → 1.354 | 2.023× | 2.754 → 2.761 | 1.443 |

* **Parsing** checks up to 16 bytes at once, groups validated digits in
  blocks of 19 and builds the first five words in registers. The compiler
  can release the temporary after the last use when the receiver proves
  it came from the String parser. An object returning a borrowed integer
  still uses the two-way cache and keeps its value alive.
* **Reads** cycle through four boxed integers and accumulate their low
  bits. Cinder decodes one complete period of a qualifying read-only
  loop into at most 256 bytes of stack storage. It checks the array,
  length and element types and keeps the ordinary loop for failed guards.
  This measures amortized throughput. Random indices in a large array
  would take the ordinary path.
* **Sparse switches** reject impossible keys with a register bit test.
  A set bit still requires full-width equality, including for keys that
  differ by a multiple of 64. The main benchmark takes six bits starting
  at bit 15 of each dependent value. Changing that choice to
  [bit 4](flow-4.csv) gave 1.152 ns in Cinder and 1.342 ns in Blood.
  [Bit 25](flow-25.csv) gave 1.791 and 3.450 ns respectively.
  Branch behavior depends strongly on the sequence of keys.
* **Left shifts** reuse both end words of a four-limb value. The
  [historical run](before-shift.csv) reproduced the Clang slowdown
  from 8.087 to 8.454 ns. Compared directly with those
  [earlier binaries](recovery-shift.csv), the final build took
  7.666 vs 8.175 ns on Clang and 9.774 vs 12.351 ns on Cinder.
  The [longer 25-round run](shift-long.csv) used 5,242,288 operations
  per sample. It measured 1.086× on Cinder and 1.092× on Clang
  versus the starting tree. The [longer historical comparison](recovery-long.csv)
  measured 1.257× and 1.057× respectively.
* **Multiplication** got slower in the [intermediate build](before-product.csv).
  The 256-bit Cinder result moved from 19.135 to 20.395 ns. The
  [product sign calculation](code.md#product-sign) now uses the sign bits
  of the two limb counts directly. The [final run](arithmetic-repeat.csv)
  beat the starting build in all 20 Cinder rounds. The
  [native tests](../../../spec/compiler/bigint_karatsuba_storage_spec.w)
  cover both signs and both operand orders.

### Milliseconds per complete workload

| Work | Cinder start → final | Cinder gain | Clang start → final | Blood |
|---|---:|---:|---:|---:|
| Build 20 MB from a 64-byte buffer | 4.332 → 1.342 | 3.257× | 14.126 → 1.339 | 2.867 |
| Sieve below four million | 8.705 → 6.996 | 1.245× | 7.245 → 7.146 | 7.167 |
| Two million mixed map lookups | 2.487 → 2.490 | 1.000× | 2.785 → 2.785 | 3.635 |
| 5,000 dot products of length 4,096 | 6.265 → 6.258 | 1.000× | 15.855 → 15.871 | 15.845 |

* The buffer starts with room for 64 bytes. It receives two million
  copies of a ten-byte literal. Tungsten can reserve room once and
  expand the pattern in place. This requires an unobserved repetition
  of a known pattern. A buffer whose contents are read between writes
  still needs the individual operations. The gain was 3.30× in the
  [matrix](results.csv) and 3.26× in the repeat for Cinder. Clang
  gained more than 10× in both runs.
* The byte sieve takes the new continue edge when the byte is already
  marked. Cinder checks that composing the two sets of PHI copies
  preserves the loop-carried state, aside from the counter increment.
  The other edge still marks multiples and counts primes.
* The hash and dot-product rows are controls. The former reads a
  4,096-key map, and the latter updates one element before each dot
  product.

## Dispatch and one-byte appends

[Dispatch](flow.csv) uses two million dependent calls. The
[alternating](alternating.csv), [repeated](append.csv) and
[adjacent](pairs.csv) loops each make 400,000 logical writes into
reserved storage. Units are ns per call or write. The Blood program
has no matching open-ended dynamic send.

| Work | Cinder start → final | Cinder gain | Clang start → final | Blood |
|---|---:|---:|---:|---:|
| Single receiver class | 2.816 → 2.824 | 1.001× | 2.781 → 2.773 | — |
| Two alternating classes | 3.231 → 3.218 | 1.001× | 3.463 → 3.464 | — |
| Alternate one-byte values | 0.873 → 0.881 | 0.995× | 1.431 → 1.436 | 0.942 |
| Repeat a single byte | 0.057 → 0.051 | 1.097× | 0.052 → 0.051 | 0.911 |
| Two adjacent one-byte writes | 0.057 → 0.057 | 1.018× | 0.058 → 0.057 | 0.791 |

The linked Cinder receiver loops have the same 800-byte size and
instructions after relocation. A first-way hit still skips the second
probe. The two dispatch tests were within 1% of their starting speed.
The alternating loop selects a byte on every iteration and publishes
each new size. Its paired time changed by about half a percent.
The other two loops measure bulk fill throughput. Their small absolute
times are sensitive to measurement noise.

## Scope of the comparison

With the 5% margin, Cinder led Blood in **128 of 144** comparable cases.
Fifteen were close and Blood led on 256-bit parsing. The same Tungsten
programs through Clang had **120 ahead, 18 close and six behind**.
Blood's wins there were three cyclic reads, the sparse switch, alternating
bytes and the two adjacent 40-byte writes. Dynamic sends, alternate
switch streams, repeats and historical comparisons are excluded.

The distribution matters. The integer sweep contributes 99 cases and
the reserved append tests contribute 15 more. Across the other **30**
general workloads and call/control-flow cases, Cinder led in **17** and
13 were close. Those include calls, known callbacks, captures, explicit
two-way branches, the sieve, integer division and the array scan. These
small, single-threaded kernels cannot predict whole-application performance
or performance on other CPUs.

### Smaller changes worth tracking

The [20-round controls](arithmetic-repeat.csv) show 256-bit subtraction
on Cinder taking 8.652 ns, up from 8.381 ns. Clang improved on that row
but lost about 4% on 256-bit addition. In the [focused repeat](recheck.csv)
Clang also lost about 3% on 1,024-bit addition and left shift. Cinder
was within 1% on those two rows. The mixed map and dot product were
within 1% on both backends.

## Verification

The clean checkout at `8dc2cee115`, the working tree at the start and the
final strict build all printed `VERIFIED stage 1 .ll == stage 2 .ll`.
The 181 [Cinder checks](../../../bits/tungsten-cinder/spec/cinder_spec.w),
both ARM64 assembly checks, 13 focused compiler fixtures, the
[WIRE checks](../../../scripts/test-typed-raw-wire.sh), five
[exact-ivar cases](../../../scripts/test-source-argc1-exact-ivar.sh)
and the foreign call contract check passed. Regenerating the checked-in
contract list recorded the two-way dispatch names and two existing
foreign targets, `w_tu_text_width` and `w_tu_triangle_2d`.

Both native backends, the interpreter and Ruby ran the new
[decimal](../../../spec/compiler/decimal_groups_spec.w) and
[loop](../../../spec/compiler/bounded_loops_spec.w) regressions plus
the append, dispatch and loop-constant tests. The radix test exposed a
pre-existing discrepancy in Ruby. Its String conversion now honors an
explicit base from 2 to 36. Both native backends also ran the shift,
reciprocal, carry/borrow and multiplication scratch tests.
The [independent arithmetic check](arithmetic_check.rb) compared every
digit of 468 decimal conversions and 208 signed shifts per native backend
against Ruby, including invalid suffixes and long runs of zeros.
The [product check](../primary/arithmetic_check.rb) compared another
288 signed products and fifth powers per backend. Each native backend
also ran the [four-limb differential](../../../spec/compiler/bigint_mul4_source_c_differential_spec.w)
on 100,000 inputs.

## How to reproduce

The host was an Apple M3 Max running macOS 27.3.1 with LLVM 23.1.7 and
[Blood 0.0.22](https://github.com/anomalyco/blood/tree/0d07ddcf89721ce27cff19f8a346029fc0f28937).
All times are from release builds on this machine. The [matrix](../run.rb)
checks full arithmetic answers before timing and compares all timed
checksums. It shuffles case order and rotates the executables. For
division the divisor is fixed. The FMA row uses explicit FMA in Blood.
The [control flow](../dispatch/flow.rb) and [literal](../dispatch/append.rb)
drivers discard a warmup round, rotate the programs and check each answer.

Follow the [toolchain setup](../README.md#reproduce). Run from the
checkout root. For a paired run, set `BASELINE` to an absolute directory
holding copies of the starting `build/blood/{w,llvm}` and
`{flow,append,pairs,alternating}/{cinder,clang}` under the same names.
`EARLIER` contains `w` and `llvm` from before the previous dispatch and
arithmetic pass. The first shift comparison used the starting programs
as the current binaries before rebuilding. The intermediate product
series used the last arithmetic command before changing the sign
calculation, with output saved as `before-product.csv`. The raw
historical series are included with this report. Skip the baseline exports,
historical comparisons and summary generation for a fresh three-way run.

```bash
bin/tungsten build --strict --release --no-bits
bench=benchmarks/blood
out="$bench/edges"
export TUNGSTEN_INCREMENTAL=0
ruby "$bench/dispatch/flow.rb" --build-only
ruby "$bench/dispatch/append.rb" --build-only
ruby "$bench/dispatch/append.rb" --pairs --build-only
ruby "$bench/dispatch/append.rb" --alternating --build-only
ruby "$bench/build.rb" w llvm blood fma
ruby "$out/arithmetic_check.rb"
ruby "$bench/primary/arithmetic_check.rb"

export BASELINE BASELINE_LLVM=1 DISPATCH_BASELINE="$BASELINE"
ruby "$bench/dispatch/flow.rb" --run-only > "$out/flow.csv"
ruby "$bench/dispatch/append.rb" --run-only --alternating > "$out/alternating.csv"
ruby "$bench/dispatch/append.rb" --run-only --pairs > "$out/pairs.csv"
ruby "$bench/dispatch/append.rb" --run-only > "$out/append.csv"
RUNS=10 MS=12 ruby "$bench/run.rb" > "$out/results.csv"
FILTER='^(read-.*|parse-256-256|parse-1024-1024|parse-4096-4096|append|sieve|shl-256-256|shl-1024-1024|shl-4096-4096|map|dot|mul-1024-1024|add-1024-1024|sub-1024-1024|rem-4096-4064)$' \
  RUNS=20 MS=18 ruby "$bench/run.rb" > "$out/recheck.csv"
FILTER='^(shl-256-256|shl-1024-1024|shl-4096-4096)$' \
  BASELINE="$EARLIER" RUNS=12 MS=12 ruby "$bench/run.rb" > "$out/recovery-shift.csv"
unset DISPATCH_BASELINE
for shift in 4 25; do
  CASE_SHIFT="$shift" ruby "$bench/dispatch/flow.rb" > "$out/flow-$shift.csv"
done
DISPATCH_BASELINE="$BASELINE" ruby "$bench/dispatch/append.rb" --run-only --pairs > "$out/pairs-repeat.csv"
FILTER='^(mul-256-256|sub-256-256|add-256-256|sub-65536-65536|mul-1024-256|mul-128-128|pow5-256-256)$' \
  RUNS=20 MS=24 ruby "$bench/run.rb" > "$out/arithmetic-repeat.csv"
RUNS=25 MS=38 FILTER='^shl-256-256$' ruby "$bench/run.rb" > "$out/shift-long.csv"
BASELINE="$EARLIER" RUNS=25 MS=38 FILTER='^shl-256-256$' ruby "$bench/run.rb" > "$out/recovery-long.csv"
ruby "$out/summary.rb" > "$out/MEASUREMENTS.md"
```

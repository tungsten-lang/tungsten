# Known callbacks, raw fields and guarded loop hoisting

[All 138 cases](MEASUREMENTS.md) · [LLVM IR and linked ARM64](code.md) · [Earlier Blood analysis](../dispatch/PRIMITIVES.md)

**A known callback now costs about the same as inline arithmetic.** On this
M3 Max, the stateless callback and the inline loop both took 1.108 ns per
iteration with Cinder. Blood's callback took 1.109 ns. With one captured
integer, all three measured 1.384 ns. The differences are below the
precision of this experiment. These runs use the original
[loop](../dispatch/flow.w) and [string runtime](../../../core/runtime/strings.w#L2009).

| Median time | Cinder before → now | Paired gain | Clang before → now | Paired gain | Blood |
|---|---:|---:|---:|---:|---:|
| Stateless callback, ns | 17.485 → 1.108 | 15.74× | 8.928 → 1.108 | 8.07× | 1.109 |
| One captured integer, ns | 18.873 → 1.384 | 13.62× | 9.530 → 1.384 | 6.88× | 1.384 |
| One-byte append, ns | 4.492 → 2.282 | 1.97× | 8.522 → 2.017 | 4.24× | 0.925 |
| Five-byte append, ns | 4.707 → 2.519 | 1.87× | 8.210 → 2.227 | 3.70× | 1.145 |
| Six-byte append, ns | 2.500 → 2.440 | 1.02× | 12.477 → 9.376 | 1.33× | 1.202 |
| Sieve, 4M elements, ms | 9.078 → 8.469 | 1.07× | 6.903 → 6.906 | 1.00× | 6.918 |
| Dot product, 5,000 passes, ms | 6.236 → 6.213 | 1.00× | 15.786 → 15.757 | 1.00× | 15.761 |
| Mixed map, 2M lookups, ms | 2.475 → 2.472 | 1.00× | 2.772 → 2.771 | 1.00× | 3.577 |

## What changed

* [Closure lowering](../../../compiler/lib/lowering/blocks.w#L645) checks
  the exact call sites, arity, assignments and uses across the enclosing
  function. For eligible single-expression blocks with up to four parameters,
  it substitutes the invocation directly or builds a private version of a
  top-level consumer with at most 32 statements. The original function
  remains callable with any closure.
  Arguments evaluate once in source order. Only explicit integer conversions
  allow the input to bypass its dynamic representation.
* A stateless specialization takes no closure or environment argument.
  An immutable machine integer can travel as a hidden scalar argument.
  An escaping stateless function keeps its identity and can use a null
  capture pointer. The compiler checks for implicit uses of the receiver
  and enclosing block, including through nested blocks. Mutable, reassigned
  or escaping callbacks and calls requiring arity adaptation keep ordinary
  closure semantics. The receiver cache is unchanged.
* [Raw field promotion](../../../compiler/lib/lowering/analysis.w#L761)
  follows the layout of a single-assignment raw view. Integer fields can
  stay in machine registers through local arithmetic, comparisons and
  stores. Mixed assignments and dynamic uses still require a boxed value.
  The short-string room check now uses an add and a signed compare. On
  Cinder, `w_strbuf_append` shrank from 800 to 240 bytes including padding.
  Both one- and five-byte literals won all 20 rounds on each backend.
  The six-byte case already used the out-of-line path. Blood's byte builder
  still has less work than Tungsten's string buffer, which maintains a
  terminator and text flags.
* [Cinder's loop pass](../../../bits/tungsten-cinder/lib/ll_opt.w#L3445)
  uses dominance to identify late preheaders. It repeats the entry test
  with initial values before moving mandatory, stable array header reads.
  A zero-trip loop touches neither field. It shares the data pointer and
  signed start across nested loops and folds the offset into the base.
  Possible aliasing stores, unknown calls, ordered accesses and conditional
  reads block this transformation. Unit-stride loops that the vectorizer
  handles retain their existing setup.
* In the sieve the marking loop dropped from eight instructions to five.
  Cinder beat the starting build in 9 of 10 rounds and 13 of 15
  [repeat rounds](recheck.csv). Its repeat median was 8.532 ms
  versus 6.898 ms for Clang and 6.928 ms
  for Blood. The [machine code](code.md#sieve) still loads a constant
  on every mark and takes an extra branch on the already-marked path.
  Dot product, gather, update, scan and map were all within 1% of the
  previous Cinder build by paired median in the repeat.

## Arithmetic controls

In an intermediate build Clang left the signed size check in a separate
function. The [disassembly](code.md#result-size-in-clang) showed the store
followed by a branch and a reload. The multiplication helper itself still
had the same 88 instructions after normalizing addresses.
In a [ten-round experiment](normalization.csv) forcing
[the normalization helper](../../../core/runtime/bigint_rt.w#L548) to
inline let Clang use the incoming size register again. A 128-bit product
fell from 12.83 to 11.16 ns on Clang and from 17.32 to 16.47 ns on Cinder.
The two columns ending in `_inline_ns` use the explicit directive.
It added 16,800 bytes to the intermediate Clang executable. The final
Clang executable is 2,259,704 bytes, slightly smaller than the original
2,262,552-byte baseline. Cinder's final executable is 2,515,744 bytes,
down from 2,548,768.

The final [15-round repeat](recheck.csv) compares against the saved
pre-change binaries. All times below are medians in ns per operation.

| Operation, bits | Cinder before → now | Clang before → now | Blood |
|---|---:|---:|---:|
| Multiply 128 × 128 | 17.186 → 16.395 | 11.187 → 11.163 | 16.310 |
| Remainder 1,024 by 512 | 104.807 → 108.095 | 90.564 → 90.010 | 145.196 |
| Subtract 256 | 9.181 → 8.881 | 8.060 → 8.359 | 12.800 |
| Subtract 1,024 | 10.849 → 10.582 | 8.886 → 9.169 | 20.023 |

Clang recovered its original small multiply time. The subtraction cases
went in opposite directions in all 25 rounds. Cinder gained about 3% and
Clang lost about 3–4%. The Cinder remainder cost was less consistent,
about 1% higher by paired median in the main run and 4% higher in the
repeat. Of the 84 instruction words in `w_rt_bigint_mod_half` and 403 in
its first callee, only 27 calls and four PC-relative address calculations
changed. Code placement or other callees could matter here. The comparison
doesn't establish the cause.

## Checks and reproduction

All times come from release builds on one Apple M3 Max running macOS
27.3.1 with Homebrew LLVM 23.1.7. Cinder and Clang compile the same
Tungsten programs. [Blood 0.0.22](https://github.com/anomalyco/blood/tree/0d07ddcf89721ce27cff19f8a346029fc0f28937)
uses its own library and release compiler with full LTO and optimization
level 3. This is a comparison with the saved pre-change **working tree**
binaries from the [previous round](../dispatch/README.md). Clean HEAD
at the start (`d1280e49a`) was a separate bootstrap and correctness control.
The working tree already included performance changes absent from HEAD.

The [flow](flow.csv) and [literal](append.csv) drivers warmed up once and
rotated order for 20 timed rounds. Each flow run used 2 million dependent
transitions and one of four seeds checked against Ruby. Blood has no
equivalent open receiver call in this test, so those two rows compare
only the Tungsten backends. Each literal run reserved space up front for
400,000 appends and checked the final length and three bytes. The general
`append` workload includes buffer growth.

The [main run](results.csv) used ten paired rounds for 120 workloads.
Each program ran once in each position per five rounds. The driver checked
four complete arithmetic results against Ruby before timing and validated
checksums during measurement. The [repeat](recheck.csv) used 15 rounds on
12 controls, including the sieve and the largest observed slowdowns.
Speedups use the median of within-round ratios. Individual time columns
show medians, so dividing them can give a slightly different answer.

The [Clang runtime archive key](../../../compiler/lib/driver/link.w#L368)
now includes the emitting compiler's digest. An earlier trial reused
an archive lowered before the field change. Rebuilding the original Clang
executable in an empty cache reproduced the baseline byte for byte.
The [loader](../../../compiler/lib/loader.w#L1779) also gives the same Core
file a single identity when a relative import meets an absolute autoload.
The relative path in the [field spec](../../../spec/compiler/view_field_var_spec.w)
and [reassigned closure](../../../spec/compiler/known_callback_spec.w)
both failed with the clean starting revision and the original working build.

The strict builds reported `VERIFIED stage 1 .ll == stage 2 .ll`.
All 171 Cinder checks passed. Sixteen additional compiler specs passed
on each native backend, including reassignments, array iterators,
field access, promotion, arithmetic and ownership.
The [callback](../../../spec/compiler/known_callback_spec.w) and
[guarded array](../../../spec/compiler/guarded_array_header_spec.w)
specs ran with Cinder, Clang, the interpreter and Ruby. The
[raw arithmetic spec](../../../spec/compiler/raw_view_arithmetic_spec.w)
targets the two native backends. [WIRE checks](../../../scripts/test-typed-raw-wire.sh)
check for absent dispatch and boxing, and for a null environment when an
independent closure escapes. Test-only counters reported zero allocations
and zero copies in the five callback probes and the raw field probe.
The [Cinder checks](../../../bits/tungsten-cinder/spec/cinder_spec.w#L5831)
exercise both the transformed graph and the cases that must stay untouched.

To reproduce, first run the two `--build-only` commands and the main build
on the previous working tree. Save `build/blood/{w,llvm}` and
`build/blood/{flow,append}/{cinder,clang}` under a separate `BASELINE`
directory with that structure. Export `BASELINE` as its absolute path.
Use the [Blood setup](../README.md#reproduce) and run the following on
the new tree. Omit `DISPATCH_BASELINE`, `BASELINE`
and `BASELINE_LLVM` for comparisons without the two old executables.

```sh
bin/tungsten build --strict --release --no-bits
bench=benchmarks/blood
export TUNGSTEN_INCREMENTAL=0
ruby "$bench/dispatch/flow.rb" --build-only
ruby "$bench/dispatch/append.rb" --build-only
ruby "$bench/build.rb" w llvm blood fma

export DISPATCH_BASELINE="$BASELINE"
ruby "$bench/dispatch/flow.rb" --run-only > flow.csv
ruby "$bench/dispatch/append.rb" --run-only > append.csv
BASELINE_LLVM=1 RUNS=10 MS=12 ruby "$bench/run.rb" > results.csv
FILTER='^(rem-1024-512|mul-65536-65536|pow5-256-256|mul-128-128|sub-256-256|sub-1024-1024|sieve|dot|map|update|gather|scan)$' \
  BASELINE_LLVM=1 RUNS=15 MS=20 ruby "$bench/run.rb" > recheck.csv

bash scripts/test-typed-raw-wire.sh
ruby scripts/budgets/check.rb spec/compiler/known_callback_spec.w
ruby scripts/budgets/check.rb spec/compiler/raw_view_arithmetic_spec.w
```

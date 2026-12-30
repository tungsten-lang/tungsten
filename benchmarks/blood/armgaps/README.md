# Where Cinder spends time on Apple M3 Max

[Linked ARM64 instructions](ASSEMBLY.md) · [Measurements and raw data](MEASUREMENTS.md) · [Executable and IR hashes](binaries.csv) · [Previous experiment](../limbpaths/README.md)

The largest sustained gap closed on the repeated XOR scan. Cinder
started at 3.30 times Clang's time and finished within 1% in the
[main comparison](results.csv). It also drew level on the dot product
and sparse switch. Cinder won 31 of 146 paired comparisons with Clang.
The median Cinder overhead across the cases fell from 3.76% to 3.32%.
Fifty-one gaps still exceed 5%, down from 55. Each case counts once,
regardless of duration.

Both Tungsten backends had lower paired times than Blood in all 144
comparable cases. That count includes tiny margins. In particular,
256-bit formatting favored Cinder by 1.45% within rounds, while the
separate medians were 126.04 ns for Cinder and 124.60 ns for Blood.
Treat that result as close. The two receiver tests have no matching
Blood implementation.

## Where the time went

These [arithmetic and array repeats](confirm.csv) and [control-flow
measurements](flow.csv) use 20 rounds each. The change column compares
Cinder against its previous release. Each gap is the extra time Cinder
took relative to the corresponding Clang build. Negative means faster.
All percentages use within-round pairs.

| Workload | Prior Cinder | Cinder | Change | Clang | Blood | Old gap | New gap |
|---|---:|---:|---:|---:|---:|---:|---:|
| XOR scan, µs total | 228.2 | 68.4 | -70.02% | 68.08 | 10,115 | +230.80% | +0.43% |
| Dot product, ms total | 8.28 | 6.799 | -17.36% | 7.086 | 21.2 | +20.70% | -0.52% |
| Sparse switch, ns | 1.686 | 1.252 | -25.52% | 1.261 | 2.156 | +34.26% | -1.00% |
| 256-bit shift, ns | 12.73 | 9.901 | -23.63% | 8.92 | 17.51 | +39.06% | +7.11% |
| 1,024-bit shift, ns | 15.09 | 12.21 | -20.00% | 11.28 | 26.53 | +32.13% | +7.25% |
| 4,096-bit shift, ns | 22.42 | 18.83 | -13.93% | 18.39 | 51.73 | +21.64% | +4.93% |
| 1,024 × 63 bits, ns | 21.97 | 17.62 | -20.36% | 15.37 | 26.36 | +43.53% | +14.36% |
| 4,096 × 63 bits, ns | 42.72 | 36.47 | -15.27% | 33.71 | 51.69 | +26.56% | +6.39% |
| 128 × 128 bits, ns | 10.65 | 9.559 | -10.50% | 9.622 | 21.56 | +10.92% | +0.10% |
| 256 × 256 bits, ns | 13.55 | 13.19 | -5.75% | 12.47 | 36.29 | +12.16% | +2.60% |
| 1,024 / 992 bits, ns | 7.053 | 6.698 | -5.28% | 5.187 | 41.17 | +34.14% | +27.71% |
| 4,096 / 4,064 bits, ns | 6.447 | 6.093 | -5.83% | 4.977 | 108.9 | +38.95% | +29.75% |
| 16,384 / 16,352 bits, ns | 7.328 | 6.536 | -9.90% | 5.369 | 400.1 | +38.01% | +28.15% |
| 256-bit fifth power, ns | 177.7 | 164.4 | -7.72% | 137.1 | 223 | +28.73% | +22.00% |
| 1,024-bit subtraction, ns | 14.23 | 14.26 | +0.29% | 11.57 | 25.64 | +22.56% | +22.93% |
| Alternating receivers, ns | 4.848 | 4.778 | -0.69% | 3.733 | — | +28.24% | +27.45% |

Three large differences remain visible in the linked instructions.

* In [short division](ASSEMBLY.md#equal-width-division), the operands
  differ by 32 bits but have the same limb count. Cinder reserves 224
  bytes and saves ten general registers plus the frame and link registers.
  Clang's fast path uses a conditional compare and a tail branch without
  a frame. Both reach the same quotient algorithm.
* In [1,024-bit subtraction](ASSEMBLY.md#1024-bit-subtraction), Cinder
  checks five widths in succession, then compares the high words twice.
  Clang partitions the six widths and tail-branches to the worker. Six
  cases fall below the threshold for Cinder's new table.
* For [alternating receivers](ASSEMBLY.md#two-way-method-cache), Cinder
  inlines both probes but still checks the result range before boxing.
  Clang proves the range from the callee's mask. The measured difference
  includes the callee and the surrounding loop.

Other gaps include 256-bit fifth powers (+22.00%) and 1,024-bit
formatting (+18.45%). Some results moved in the other direction. In the
repeats Cinder took 4.59% more time on 128-bit squares and 2.36% more on
256-bit squares. Clang took 3.44% more time on 256-bit multiplication.

## Previously optimized paths

* The [receiver tests](flow.csv) improved by 1.87% for one class and
  0.69% for alternating classes on Cinder. The [sparse switch](flow.csv)
  improved by 25.52%. Moving the key extraction to
  [bit 4](flow-4.csv) and [bit 25](flow-25.csv) gave 25.56% and 25.98%
  improvements. The dense switch remained within 1%.
* On the [main run](results.csv), Cinder's 256-bit parsing and mixed
  hash lookup changed by −0.35% and +0.20%. Both backends tied their
  prior times on the [8 KiB buffer](buffer.csv) in 100 rounds. The
  repeated read-only buffer sum becomes one pass and a multiplication.
* In [40 rounds of four million one-byte appends](long.csv), Cinder
  took 3.35% less time on the single literal, 0.01% less on the pair
  and 2.18% less on alternating bytes. The single literal loop becomes
  a bulk fill. A 7.45% loss on the one-byte pair in the initial short
  run fell to 0.45% in [80 rounds of 400,000 appends](short.csv). The
  single and alternating cases changed by +0.17% and −0.32% on Cinder.
  Clang's alternating case took 3.33% longer in that repeat.
* Both uneven XOR widths stayed within 1% of Cinder's previous release
  in the [20-round repeats](confirm.csv). The 4,096-bit shift improved
  by 13.93%.

## Code placement and first-call costs

The [linked code](ASSEMBLY.md#cold-entry-into-the-folded-loop) shows
why caller layout matters. A trial that shared only register inputs
left two identical immediate-value moves at the end of the function.
Reaching them crossed a 16 KiB page boundary after the first clock
read. In [100 rounds](before-entry.csv) the folded generator took
1,291 ns total, up 563% from its paired baseline. The final version
shares those moves locally too. The arithmetic helper is
[byte-identical across all four builds](layout.csv). That rules out a
change to the arithmetic itself. Other addresses changed as well, so
this does not isolate the cost of a page crossing. In the [final 100
rounds](folded.csv), Cinder took 250 ns total, still 25.30% slower than
the baseline. Clang took 41 ns. Timings come in roughly 42 ns steps.
Both backends fold 30 million iterations into just 25 steps.

For the counted increment, an inlining trial hurt carry propagation,
so the final caller keeps the update call. The [cold test](cold.csv)
starts a new process for each measurement and times the first allocation
and one batched update inside the driver. It verifies the complete
result of 500,000 source increments. The paired changes were −9.60%
on Cinder and +11.74% on Clang. In a second [400-round run](cold-repeat.csv),
Cinder took 7.90% longer (1.625 to 1.750 µs) and Clang took 5.17%
longer (1.708 to 1.791 µs). The direction flipped for Cinder. Clang
slowed in both comparisons. Its [47-instruction caller sequence](ASSEMBLY.md#cold-increment-layout)
changed only in the displacements of four calls.

The [separate comparison](latches.csv) uses identical
input IR before and after sharing the copies, and the very same Clang
executable as a control. Cinder improved 17.19% against that intermediate
build and Clang tied. This comparison isolates the effect of the Cinder
change from the earlier changes that affected both backends. The cause
of the Clang loss against the initial checkout remains unresolved.

Applying sharing to smaller functions and larger sets of copies
raised the cost of [128 fresh batches](before-batches.csv) by 27.09%.
The final rule limits sharing to short copy sequences in large functions.
Across [100 rounds](batches.csv), Cinder's fresh batches cost 3.02% more,
borrowed batches 0.37% less and carry batches 0.54% more. Clang stayed
within 1% in all three. The fixed release drivers also run
[8,192 batches per process](long-batches.csv) to separate first use
from steady throughput. Cinder changed by +0.54% on fresh batches,
+0.30% on borrowed batches and −0.06% on carry batches. The fresh
case is still 41.45% slower than Clang. Cinder spills the batch size
across the call and emits separate guards where Clang uses CCMN.

## What changed in the generated code

* **Array scans.** Both compilers already reduce the repeated XOR scan
  to a smaller sum. Cinder still ran the inner loop one word at a time.
  Its [ARM64 loop matcher](../../../bits/tungsten-cinder/lib/ll_a64_loops.w)
  now recognizes an invariant mask after a word operation. It broadcasts
  the mask and bias once, keeps four independent NEON sums and handles
  the last zero to seven words with scalar instructions. The arithmetic
  wraps at 64 bits.
* **Dot products.** The old checked loop reduced each eight-element
  group to a scalar before starting the next one. Four independent
  multiplies, paired loads, a tree of validation checks and two vector
  sums move the horizontal add out of the loop. The seed and count
  bounds still apply. Every rounded product must be integral and
  smaller than 2³⁰ in magnitude. If any lane fails, the pointers still
  address the first rejected group and the scalar loop resumes there
  in source order. This benchmark uses integer-valued doubles.
* **Switches.** The [WIRE pass](../../../compiler/lib/wire_recurrences.w)
  can defer the mask on sparse state machines when all observations
  depend only on the surviving low bits. A loop that never runs returns
  the original seed. [Cinder](../../../bits/tungsten-cinder/lib/ll_a64.w)
  keeps the common miss and the multiply-add together. The dense loop
  optimization is separate. For clustered integer switches with 8–96
  keys, a bounded table of local branches can replace a comparison
  chain. Unsigned bounds checking covers both ends. Holes take the
  default edge and all edges retain their PHI moves.
* **BigInts.** [Multiplication](../../../core/numeric/big_int.w) checks
  relative sign for the M3 Max two- and four-limb kernels. The positive
  word path reaches the new branch table before general normalization.
  Equal positive stored widths can go straight to short division,
  including sign overlays. [Exponentiation](../../../core/runtime/bigint_rt.w)
  calls the exact product worker on two heap operands. Mixed operands
  keep the generic path.
* **Temporary ownership.** After reading the low bits of a shifted
  BigInt, the caller used to pass five arguments to the general release
  routine. The [emitter](../../../compiler/lib/emitter/primitives.w) now
  shares a two-argument helper when there is only one value that might
  alias the result. It preserves the integer, nonzero payload and
  identity checks. Uncertain and multiple aliases keep their safeguards.
  A trial that inlined the pool return at every use grew the main
  Cinder executable by about 99 KB. The shared version and the baseline
  both occupy 2,548,768 bytes.
* **Method and field access.** The [optimizer](../../../bits/tungsten-cinder/lib/ll_opt.w)
  moves single-use field addresses next to loads that can use an offset.
  The loads themselves stay in place. For method caches, targets with
  RCpc can use LDAPR, and RCpc2 can fold the two payload offsets into
  LDAPUR. The cache still checks the publication key again. Generic
  ARM64 retains LDAR. Cinder still checks the range of a masked return
  value that Clang knows will fit in a tagged integer.
* **Loop layout.** A caller that used the same values on several paths
  back to a loop could jump thousands of bytes away to execute a
  duplicate pair of moves. Cinder now puts the first copy beside the
  guard and reuses it when the destination, operand kinds and values
  match. It handles up to two integer or pointer PHIs with at least
  three incoming edges each. The heuristic applies once a function
  reaches 8 KiB of emitted code or its block count predicts that much
  code at the assembler's estimate of 32 bytes per block.

## Measurement and verification

The host was a shared Apple M3 Max running macOS. Clang 23.1.7 compiled
Tungsten's LLVM IR. Both backends used the same Tungsten sources in
release mode. The comparison reran the pinned Blood dev executables from
`82cf7ebee30e37de3a2156f218ef7cfb07cebfff`. Their hashes agree across
the two directories. The performance baseline is the release built
from the working checkout immediately before these changes. The separate
[initial arithmetic](starting.csv) and [initial flow](flow-before.csv)
samples compared that checkout with the preceding limbpaths release.

The main suite includes 120 arithmetic and general cases and 26 more
control-flow, call and append cases. It rotates executable order and
checks results on each run. The two receiver cases compare the Tungsten
backends alone. Percentages are medians of within-round changes, so
dividing the displayed medians can give a different answer. Narrow
differences on this shared host deserve little weight. Load varied
during the run. Compare paired results within each experiment. Some source loops
fold into a single call, a bulk fill or a logarithmic computation.
Elapsed times for those cases measure the whole transformation.

The strict clean build at `0ec76c7de`, the initial checkout and the
final build all printed `VERIFIED stage 1 .ll == stage 2 .ll`.
Twenty focused specs passed on each compiled backend. Eleven also
passed on each of the interpreter and Ruby. Six Cinder suites and six
focused reduction, switch and cache-probe examples passed. New checks cover
[switches, loop transfers, field loads and cache opcodes](../../../bits/tungsten-cinder/spec/arm_dispatch_spec.w),
[every dot-product rejection lane](../../../spec/compiler/ordered_dot_spec.w),
[sliced scans and tails](../../../spec/compiler/range_bit_sum_spec.w),
[safe and unsafe mask deferral](../../../spec/compiler/masked_recurrences_spec.w),
[shift lifetimes](../../../spec/compiler/int_temp_release_spec.w) and
[sign views, word products, quotients and powers](../../../spec/numeric/bigint_small_products_xor_spec.w).
The [Ruby checker](check.rb) compared all digits and timed checksums
for 760 products, quotients and powers per backend. Existing checks
also covered full squares, shifts, XORs, byte sums, increment ownership
and sieve bounds.

## Reproduction

Use the [driver setup](../oddwidths/README.md#reproduction) and
[release and increment builds](../byteshift/README.md#verification-and-reproduction).
Save the first release in a separate directory and set `BASELINE` to
its absolute path. The current drivers live in `build/blood`. Both
directories also need the flow and literal drivers under their original
subdirectory names. The [dispatch scripts](../dispatch/) build those
drivers without `--run-only`.

```sh
suite=benchmarks/blood
dir=build/armgaps-repeat
mkdir -p "$dir"
export BASELINE BASELINE_LLVM=1 DISPATCH_BASELINE="$BASELINE"
ruby "$suite/armgaps/check.rb" build/blood
RUNS=10 MS=12 ruby "$suite/run.rb" > "$dir/results.csv"
ruby "$suite/dispatch/flow.rb" --run-only > "$dir/flow.csv"
for shift in 4 25; do
  CASE_SHIFT="$shift" ruby "$suite/dispatch/flow.rb" --run-only > "$dir/flow-$shift.csv"
done
ruby "$suite/dispatch/append.rb" --run-only > "$dir/append.csv"
ruby "$suite/dispatch/append.rb" --run-only --pairs > "$dir/pairs.csv"
ruby "$suite/dispatch/append.rb" --run-only --alternating > "$dir/alternating.csv"
ruby "$suite/armgaps/cold.rb" "$BASELINE" build/blood > "$dir/cold.csv"
RUNS=400 ruby "$suite/armgaps/cold.rb" "$BASELINE" build/blood > "$dir/cold-repeat.csv"
ruby "$suite/addloops/batches.rb" "$BASELINE" build/blood > "$dir/batches.csv"
ruby "$suite/armgaps/summary.rb"
```

The final command validates and summarizes the recorded CSVs beside
the script. For IR assertions, pass a second directory to `check.rb`
with `cinder/` and `clang/` subdirectories containing the saved
`masked_recurrences_spec.ll` and `int_temp_release_spec.ll` modules.
Use `TUNGSTEN_LL_DIR` and `TUNGSTEN_INCREMENTAL=0` during compilation.
To inspect linked code, set `CINDER_SYMBOL_MAP` to a file when compiling
with Cinder and use `llvm-nm` for Clang. Disassemble the resulting address
ranges with `llvm-objdump -d`.

The focused runs use the same binaries. The [25-case selection](confirm.csv)
uses 20 rounds and a 15 ms calibration target. Add the two uneven XOR
widths as in the [previous setup](../limbpaths/README.md#reproduction).
Use `FILTER='^(lcg|idiv)$'` or `FILTER='^(bytes|buffer)$'` for the
100-round short-loop repeats. For appends, `--long-byte` selects
four million bytes. The report combines two 20-round runs per variant
for that size and four 20-round runs for the shorter repeat.
For increments, combine five runs of the batch script and number
the rounds consecutively. The longer run sets all three batch counts
to 8,192. To compare loop layouts directly, run `cold.rb` with the
build before sharing and the final build.

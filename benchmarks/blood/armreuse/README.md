# Cinder incremental builds and ARM64 performance

[Compiler design](COMPILER.md) · [All measurements](MEASUREMENTS.md) · [Every Cinder gap](GAPS.md) · [Disassembly analysis](ASSEMBLY.md) · [Reproduction](REPRODUCE.md)

## Compiling an edit

Cinder reused **3,754 of 3,763 emitted functions** after a one-method
edit to the compiler. The eight [alternating build pairs](rebuild.csv)
produced byte-identical objects and executables with reuse on and off.
Cinder's median wall time for edited IR fell from **1,263 to 741 ms**
(−41.56% paired). Worker time fell from 799 to 266 ms. Link and
signing times were 103.0 and 103.0 ms. The snapshot for this compiler
was about 15 MiB.

The existing exact-object cache still handles identical IR. Parallel
ARM64 LTO can now retain unchanged functions across some edits. It follows
symbol references through aliases, invalidates transitive callers including
recursive components, then recomputes reachability and resolves addresses.
A module-wide change such as a new declaration or a different string slab
can still require a full rebuild. See [the invalidation rules](COMPILER.md).

In the [end-to-end run](profile.csv), a cold compiler build took 15.11 s.
The same input took 4.46 s, an edit took 5.43 s and its exact repeat
took 2.34 s. [Phase timings](phases.csv) put 4.14 s of the edit in
the frontend, including 3.21 s of lowering. Dependency-aware reuse
currently stops at the ARM64 backend. Library lowering is the largest
remaining cost in this workload.

## What changed in the generated code

The ARM64 machine pass now assigns integer and pointer results to the
registers needed by a successor. It can handle parallel PHI moves,
cycles and short chains of return blocks. In the arithmetic link it
removed **1,026 register moves and 52 stack accesses** compared with
disabling machine IR altogether. The [counts](codegen.csv) cover all
mapped text. They include cold blocks.

Small products initially lost 2.64–4.14% with the machine pass enabled.
Moving [one caller](caller-positions.csv) reproduced those differences.
The first layout policy fixed those products and created a 9.1% loss
on integer rendering. A [six-policy sweep](alignment-grid.csv) and
a [follow-up including short fills](thresholds.csv) led to a 64-byte
floor for live Mach-O text atoms at least 12 KiB long on the Apple
M3 Max with its default settings. Other CPU profiles retain their
usual alignment. The final [on/off comparison](machine.csv)
measured −0.53% at 128 bits, +0.03% at 256 bits and +0.05% for
1,024-by-63 multiplication. The [30-round follow-up](recheck.csv)
measured +0.05% for rendering against the previous release.

## Runtime comparisons

On an Apple M3 Max running macOS 27.3.1 with Clang 23.1.7, Tungsten
using Cinder had lower median paired times than
[Blood at 82cf7eb](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff)
in **144 of 144 matched main cases**. Tungsten using Clang
won **144 of 144**. Cinder won **34** comparisons
against Clang, tied **1** and lost **111**. This includes 120 general
and arithmetic cases, 11 flow cases and 15 append cases.
The two receiver cases lack a matching Blood program. All eight Blood
[program hashes](binaries.csv) stayed fixed. The other baseline is the
[previous working release](../armmir/README.md). Each pair of Tungsten
programs compiles the same source.

These counts weight every size equally. Related arithmetic widths are
highly correlated. Several loops collapse to a recurrence or a single
bulk operation, and some timed intervals are only a few timer ticks.
This comparison describes the specific programs, compiler choices,
inputs and machine. It gives little information about other workloads.

| Repeat workload | Cinder | Change | Clang | Change | Blood |
|---|---:|---:|---:|---:|---:|
| 256-bit parsing, ns | 26.38 | +0.16% | 23.35 | +0.30% | 27.41 |
| 1,024-by-512 division, ns | 79.67 | +1.85% | 80.57 | +0.03% | 154.97 |
| Two million mixed lookups, ms | 2.495 | +0.13% | 2.797 | −0.06% | 3.540 |
| Single class, ns/call | 2.518 | −0.03% | 2.335 | 0.00% | — |
| Alternating classes, ns/call | 2.917 | +0.52% | 2.518 | +0.04% | — |
| Sparse switch, ns/key | 0.845 | +0.16% | 0.850 | +0.04% | 1.414 |
| One byte, ns/append | 0.0616 | −0.57% | 0.0578 | −3.16% | 0.9259 |
| Paired bytes, ns/append | 0.0596 | −1.44% | 0.0599 | +2.86% | 0.7894 |

Changes are median paired percentages against the previous version
of the same backend. The first three rows use [30 rounds](confirm.csv).
[Receiver and switch](repeat-15.csv) and [byte](byte.csv) controls use
100 rounds. The compiler still recognizes a literal fill. Dividing the
bulk write by the number of source appends gives the throughput shown.
At [four million appends](long-byte.csv), the one-byte row took
0.0729 ns on Cinder (+0.36%) and 0.0731 ns on Clang (−0.88%).
Both 8 KiB [buffer sums](buffer.csv) had zero median paired change
over 60 rounds. For [wider literals](wider.csv) the initial Cinder
slowdowns of 4.92% and 8.03% on 24-byte singles and pairs shrank to
1.81% and 0.01% over 100 rounds. The general append loop went from
+8.26% to −5.17% in the [repeat](recheck.csv). These results give
little evidence of a consistent slowdown across widths.

### Cold increment and resident buffers

The [wide shift](../../../core/runtime/bigint_rt.w) constructing
`1 << 4096` needs 65 limbs. The allocator rounds that request to 96.
Fresh storage now clears the 64 low limbs and writes the high word.
This avoids clearing the unused capacity. The parked and pooled paths
still reuse storage. The benchmark can reduce 500,000 increments to
a counted addition. Cold timings include the shift and the first
allocation inside a newly launched process. They exclude process startup.

| Run | Cinder µs | Clang µs | Blood µs |
|---|---:|---:|---:|
| [Ordinary launch](cold.csv) | 1.666 → 1.083 (−36.59%) | 1.749 → 1.791 (+0.03%) | 11,222 |
| [Matched names](cold-positions.csv) | 2.041 → 1.208 (−42.06%) | 2.000 → 2.083 (+3.74%) | 11,312 |
| [Matched repeat](cold-repeat.csv) | 2.000 → 1.166 (−41.70%) | 2.000 → 2.041 (0.00%) | 11,211 |
| [Earlier ordinary launch](cold-before.csv) | 1.958 → 0.999 (−49.06%) | 2.000 → 1.770 (−10.67%) | 11,213 |
| [Earlier matched names](cold-positions-before.csv) | 1.958 → 1.000 (−47.74%) | 2.000 → 1.791 (−8.79%) | 11,282 |
| [8 KiB matched names](cold-positions-half-page.csv) | 1.958 → 1.000 (−48.86%) | 2.000 → 2.021 (+2.06%) | 11,268 |
| [8 KiB matched repeat](cold-repeat-half-page.csv) | 1.666 → 1.083 (−34.14%) | 1.791 → 2.000 (+11.12%) | 11,226 |

Each ordinary control contains 200 rounds. Each matched set has 320
rounds at 64 launch-name lengths. The two rows labeled earlier use the
16 KiB Cinder layout. All rows use the same Clang executables. The paired
percentage can differ from the ratio of the two medians. Cinder's cold
improvement was consistent. The Clang gain from the earlier experiment
did not hold across runs. [Long batches](long-batches.csv) separate
first use from steady-state throughput.

| Resident clear, fill and size read | Cinder ns | Clang ns |
|---|---:|---:|
| [64 bytes](fill-small.csv) | 6.50 → 6.53 (+0.59%) | 4.76 → 4.76 (+0.14%) |
| [4,096 bytes](fill.csv) | 49.87 → 48.90 (−1.89%) | 49.07 → 48.10 (−0.98%) |

The longer controls use 200 rounds with a million and 200,000 cycles
per process respectively. A [shorter run](resident.csv) includes
400,000 bytes too. An [8 KiB threshold](fill-small-before.csv) had
cost Cinder 8.27% at 64 bytes. See [the layout analysis](ASSEMBLY.md#moving-one-caller)
for the follow-up.

### What explains the Clang gaps

[All 111 positive gaps](GAPS.md) include caller sites, sample counts,
the compared function, instruction equality and a link to the analysis.
The [machine words](instructions.txt) come from the timed programs.
In 74 cases the selected function is byte-identical. In 66 cases the
median margin is under 5%. For 69 cases the selected function was
observed in the final profiles. Another 20 relied on earlier profiles
and 22 on the static path. These counts refer to cases and can
include the same function at several widths.

The largest repeatable opportunities are the tag and lifetime checks
around arithmetic, integer register pressure and address formation in
short shifts and decimal conversion, and parity-aware unrolling around
calls. For example, the near-equal quotient uses 39 identical words
and one relocated branch. A faster divider would leave the observed
caller differences in place. See [the assembly report](ASSEMBLY.md)
for the evidence and limits of attribution.

Clang was faster in every usable round for 47 of the 111 cases.
At the other extreme, the direct call split 10–10. Its paired gap
was positive by less than 0.00001%.
Two sets of 30-round controls, [confirm](confirm.csv) and
[recheck](recheck.csv), give a better view of the sizable differences
on arithmetic. In each of these rows Clang won all 30 pairs. The last
column compares the new Cinder program with the previous Cinder release.

| Workload | Cinder ns | Clang ns | Blood ns | Cinder vs Clang | Cinder vs previous |
|---|---:|---:|---:|---:|---:|
| [16,384 by 16,352 division](ASSEMBLY.md#division) | 4.45 | 3.65 | 305.38 | +20.13% | +2.86% |
| [4,096 by 4,064 division](ASSEMBLY.md#division) | 3.92 | 3.36 | 83.92 | +16.66% | +0.06% |
| [256-bit left shift](ASSEMBLY.md#limbs) | 6.99 | 5.88 | 12.91 | +19.22% | +0.10% |
| [1,024-bit formatting](ASSEMBLY.md#decimal) | 328.48 | 284.10 | 561.05 | +16.83% | −0.14% |
| [256-bit parsing](ASSEMBLY.md#decimal) | 26.38 | 23.35 | 27.41 | +14.15% | +0.16% |
| [1,024-bit subtraction](ASSEMBLY.md#limbs) | 9.52 | 8.44 | 18.74 | +12.55% | +0.04% |
| [1,024-bit addition](ASSEMBLY.md#limbs) | 8.41 | 7.84 | 20.18 | +7.69% | +0.50% |

The near-equal 16,384-bit quotient took longer than the previous Cinder
in 24 of 30 pairs. The 1,024-by-512 quotient was also slower in 22
of 30 pairs. The short unrolled and callback cases have much larger
percentage swings at just a few timer ticks. See [short runs](ASSEMBLY.md#short-runs).

## Verification and scope

* A clean archive of `0d1c1654c298055a2413d8708891aecdbb3cafe6`, the
  working baseline and the final strict release build all reported
  `VERIFIED stage 1 .ll == stage 2 .ll`. The checkout already contained
  changes at the start. Timing comparisons use the saved executables.
* The [dependency test](../../../scripts/test-cinder-reuse.rb), build
  store contracts, eight focused Cinder groups, 35 programs per native
  backend and 19 per interpreter passed. These include the
  [shift regression](../../../spec/numeric/bigint_shift_prefix_spec.w),
  [machine IR](../../../bits/tungsten-cinder/spec/machine_ir_spec.w) and
  [CPU settings](../../../bits/tungsten-cinder/spec/loop_alignment_spec.w).
  Full results matched Ruby on each backend for 380 quotients, 760
  products, powers and quotients, 864 squares, shifts and XORs, another
  816 XORs, 53 sieve limits and 384 specialized XOR checks.
* Ruby now accepts the Core vector operators with both lexers. The
  [operator spec](../../../spec/numeric/operator_overload_spec.w) passed
  28 checks on each engine. The focused Ruby run passed 162 lexer
  examples and 16 parser and interpreter examples per lexer. The
  ancestry fixture now uses `VecChild`, leaving the built-in `Vec3`
  for separate typed vector and class reopening tests.
* A separate example reopening unparameterized `Vec3` to add `half`
  and calling it on `Vec3<f64>` succeeds in Ruby and the interpreter.
  The native backends still report a missing method. This also
  reproduces on the clean checkout. Generic specialization uses the
  template separately from the unparameterized class. An additional
  Ruby Core reopening spec stops while parsing the existing algebra
  string in `core/algebra/c_ab_khuri_makdisi.w` at line 144. The clean
  Ruby implementation fails earlier in the same probe on a documentation
  line. The full repository suite was left to CI.

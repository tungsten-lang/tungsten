# Cinder shrink-wrapping and arithmetic dispatch on Apple M3 Max

[Linked ARM64 instructions](ASSEMBLY.md) · [Measurements and raw data](MEASUREMENTS.md) · [Executable and IR hashes](binaries.csv) · [Previous experiment](../armgaps/README.md)

Cinder can now take the short BigInt division path before creating a
stack frame. The path skips 224 bytes of stack reservation, ten
register saves and the corresponding restores. The same release
reduces the cost of fresh counted increments, returning a masked
integer from a method, and selecting the 16-limb subtraction case.

Across the 146 cases in the main run, the median Cinder overhead
relative to Clang fell from 3.28% to 2.44%. The number of gaps over
5% fell from 48 to 43. Cinder was faster than Clang in 33 cases,
tied in one and slower in 112. Against its own previous release it
improved in 93, tied in three and slowed in 50. Each case counts once,
regardless of runtime or the size of the difference.

Both Tungsten backends took less time than Blood in all 144 comparable
cases in this run. The two receiver tests compare only the Tungsten
backends. Some margins are small. For 256-bit decimal formatting
the paired difference between Cinder and Blood was just 1.1%. Several
drivers also allow the compiler to replace an entire loop. These
counts describe this suite on a shared macOS host.

The following tables use the [20-round arithmetic repeats](confirm.csv),
[20 control-flow rounds](flow.csv), [100 short](batches.csv) and
[100 long batch rounds](long-batches.csv), and [400 fresh processes per
backend](cold-repeat.csv). Times are median nanoseconds per operation
unless a row gives another unit. An increment operation here is one
batch of 500,000 source additions. Tungsten folds that loop into a
counted update. The cold measurement includes constructing the seed
and starts after process launch. Blood runs the original loop. These
timings tell us about whole-loop optimization. They cannot be used as
the latency of an individual arbitrary-precision addition.

Changes are paired with the previous working release of the same
backend. Gaps use Clang as the denominator. Negative means faster.
Computing each change within a round helps control for variation in
machine load. The percentages can differ from a ratio of the separate
medians. A dash means there is no corresponding Blood driver.

## The four Cinder changes

| Workload | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---:|---:|---:|---:|---:|---:|---:|
| 1,024 / 992 bits | 4.177 | -16.52% | 3.911 | +0.10% | 29.84 | +27.76% | +7.33% |
| 4,096 / 4,064 bits | 3.797 | -17.58% | 3.515 | -0.68% | 81.86 | +29.71% | +8.08% |
| 16,384 / 16,352 bits | 4.095 | -17.37% | 3.822 | +0.87% | 297.5 | +28.79% | +7.10% |
| Fresh increment, 128 batches | 15.95 | -28.45% | 15.95 | -6.65% | — | +30.65% | 0.00% |
| Fresh increment, 8,192 batches | 12.75 | -25.65% | 11.84 | -2.64% | — | +40.31% | +7.48% |
| Borrowed increment, 8,192 batches | 74.73 | -0.19% | 70.74 | +0.67% | — | +5.78% | +6.59% |
| Carry, 8,192 batches | 98.89 | +1.00% | 95.32 | +0.45% | — | +4.41% | +3.68% |
| One receiver class | 2.603 | -6.78% | 2.38 | -0.33% | — | +18.41% | +9.90% |
| Alternating classes | 2.94 | -7.92% | 2.512 | -0.21% | — | +27.71% | +16.78% |
| 1,024-bit subtraction | 9.271 | -8.06% | 8.175 | -1.04% | 18.25 | +22.40% | +13.37% |
| Dense switch | 1.769 | -28.63% | 2.507 | -0.57% | 2.78 | -1.67% | -29.67% |
| Sparse switch | 0.8409 | +0.08% | 0.846 | -1.06% | 1.433 | -1.22% | -0.90% |

## Small products and cold increment

| Workload | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---:|---:|---:|---:|---:|---:|---:|
| 128-bit square | 5.993 | -8.28% | 6.263 | -0.40% | 15.98 | +4.16% | -4.82% |
| 256-bit square | 7.488 | -4.88% | 7.026 | +0.12% | 26.36 | +12.28% | +6.47% |
| 128-bit multiply | 6.81 | -3.81% | 6.806 | -3.81% | 15.74 | -0.05% | +0.16% |
| 256-bit multiply | 8.706 | -8.40% | 9.014 | -2.83% | 26.1 | +2.79% | -3.25% |
| Cold increment, µs total | 1.666 | -12.77% | 1.708 | -11.10% | 11,188 | +2.05% | 0.00% |

The old and new gaps compare Cinder with Clang in each release.

## Checking the earlier slowdowns

| Workload | Backend | Previous vs earlier | Current vs earlier |
|---|---|---:|---:|
| 128-bit square | Cinder | +4.94% | -3.90% |
| 256-bit square | Cinder | +3.59% | -1.56% |
| 256-bit multiply | Clang | +3.29% | +0.20% |
| Cold increment | Cinder | +12.25% | +2.76% |
| Cold increment | Clang | +11.43% | +0.06% |

The [first comparison](replay.csv) replays the slowdowns on the
previous working build. The [second comparison](recovery.csv) runs
the new release against the same earlier build. The arithmetic runs
used 20 and 30 rounds. The corresponding [cold replay](replay-cold.csv)
and [cold recovery](recovery-cold.csv) used 150 and 300 rounds. A timer
step of about 42 ns is already about 2% of a cold Tungsten result.

Cinder beat its previous release in all 20 rounds on both small squares,
256-bit multiplication, 1,024-bit subtraction and all three divisions.
Clang also beat its previous release in all 20 pairs on 256-bit
multiplication. Over 400 cold
runs the Cinder median dropped from 1.916 to 1.666 µs, winning 335
pairs. Clang dropped from 1.874 to 1.708 µs, winning 338.

To check whether a few timer ticks altered the cold ranking, the
[combined run](cold-combined.csv) interleaved all three releases and
Blood for 700 rounds. Each executable ran 100 times in every position.
The earlier and final releases had the same 1.708 µs median on both
backends. The previous release took 2.083 µs on Cinder and 1.958 µs on
Clang. Relative to that release, the paired changes were −18.37% and
−11.25%. Relative to the earlier release, they were −2.29% and +0.06%.
The cold result is consistent with a return to the earlier range.

## Previously optimized paths and repeat checks

These columns compare each backend with the previous release. The
last column compares Cinder with Blood. All changes are paired.

| Workload | Rounds | Cinder change | Clang change | Cinder vs Blood |
|---|---:|---:|---:|---:|
| [256-bit parse](sensitive.csv) | 40 | +0.22% | -0.20% | -3.90% |
| [256-bit format](sensitive.csv) | 40 | +0.39% | +0.90% | -1.12% |
| [Mixed hash lookup](sensitive.csv) | 40 | -0.18% | -0.26% | -31.58% |
| [Sieve](sensitive.csv) | 40 | -0.62% | +1.38% | -10.53% |
| [Dot product](confirm.csv) | 20 | -0.52% | -0.43% | -67.32% |
| [XOR scan](confirm.csv) | 20 | -1.08% | -0.13% | -99.36% |
| [8 KiB buffer](buffer.csv) | 100 | 0.00% | 0.00% | -99.99% |
| [One byte, 400,000 appends](short.csv) | 80 | +0.63% | +5.80% | -94.07% |
| [One byte, 4 million appends](long.csv) | 40 | +0.81% | -0.91% | -94.38% |
| [Paired bytes, 4 million appends](long.csv) | 40 | +0.57% | -2.88% | -93.26% |
| [Alternating bytes, 4 million appends](long.csv) | 40 | +0.89% | +0.47% | -93.93% |
| [Five bytes, 400,000 appends](short.csv) | 80 | +1.26% | +1.46% | -73.07% |
| [General string append](sensitive.csv) | 40 | -1.40% | -0.63% | -73.85% |
| [960-bit XOR](sensitive.csv) | 40 | +3.12% | -0.38% | -42.97% |
| [1,088-bit XOR](sensitive.csv) | 40 | -0.08% | +0.66% | -42.06% |
| [256-bit shift](sensitive.csv) | 40 | +1.86% | -0.14% | -45.03% |
| [1,024-bit shift](sensitive.csv) | 40 | +2.29% | +0.53% | -52.93% |
| [4,096-bit shift](sensitive.csv) | 40 | -0.16% | -0.75% | -63.57% |
| [Sparse switch, bit 4](flow-4.csv) | 20 | -0.37% | -0.35% | -33.66% |
| [Sparse switch, bit 15](repeat-15.csv) | 100 | 0.00% | -0.06% | -40.96% |
| [Sparse switch, bit 25](repeat-25.csv) | 100 | -0.48% | -0.52% | -70.71% |

In the [100-round receiver repeat](repeat-15.csv), Cinder improved
6.45% on a single class and 8.52% on alternating classes, winning
97 and 96 pairs respectively. The remaining gaps to Clang were 10.20%
and 16.68%.

The one-byte loops still lower to bulk fills. In the longer runs all
three Cinder cases stayed within 1% of the starting release. Clang's
single byte and paired writes cost 5.80% and 6.27% more in the shorter
run but 0.91% and 2.88% less in the longer run. Clang emitted the same
instructions for the measurement functions and fill helpers after
accounting for references to relocated symbols. Both backends tied
their earlier times on the 8 KiB buffer over 100 rounds.

The [40-round comparison](sensitive.csv) shows smaller costs elsewhere.
Cinder still takes 3.12% longer than its starting release on 960-bit
XOR and about 2% longer on the two shorter shifts. For 1,088-bit XOR
and the 4,096-bit shift it is within 0.2%. The Cinder gaps to Clang
remain substantial on 256-bit fifth powers (+25.73%) and [1,024-bit
formatting](confirm.csv) (+18.23%).

Some of the largest percentage changes are in sub-microsecond totals.
For example, the [100-round recurrence check](folded.csv) has a Clang
median of 83 ns for all 30 million source iterations, versus 41 ns
previously. The 14-instruction affine helper is unchanged and moved
64 bytes. The difference is about one timer tick. Both compilers also
reduce the inline and callback recurrences. Use the full times in the
[tables](MEASUREMENTS.md) for those cases.

## Why the code changed

### Division on the short path

Cinder used to reserve 224 bytes, save ten general registers and copy
both arguments before testing the operand lengths. Clang checked the
lengths before setting up the general case. Cinder now emits two signed
loads, CMP and CCMP, one conditional branch and a tail transfer. The
successful path executes 12 instructions outside the worker, down from
34 including the old restore. Frame size on a miss is unchanged.

The [ARM64 emitter](../../../bits/tungsten-cinder/lib/ll_a64.w) builds a
plan before emitting any instructions. It accepts a short prefix with
one or two tests, ordinary field loads, scalar operations and a call
whose result is returned directly. The slow edge saves the values it
needs from the tests. Volatile or atomic accesses, unsupported argument
moves, extra predecessors, debug and forced-frame builds keep the
ordinary entry. See [the linked instructions](ASSEMBLY.md#division-before-the-frame).

### Incrementing a large integer

There are three different costs in these tests.

* In the main driver the [allocator](../../../bits/tungsten-cinder/lib/ll_parser.w)
  used a temporary slot for a value consumed twice within one block.
  The two uses straddled the call. Cinder now gives these hot i64 values
  access to callee-saved registers. ASR and CCMN combine the identity
  and tag tests only when each path to the loop header carries identical
  PHI values. See [the caller before and after](ASSEMBLY.md#counted-addition).
* The [runtime](../../../core/runtime/bigint_rt.w) splits a shifted
  word into two scalar pieces. Whole-word shifts never evaluate a shift
  by 64. The parked allocation must still fit the capacity window,
  and all lower words are zeroed on reuse. The first wide shift can
  go straight to a fresh zeroed allocation when both caches are empty.
* In [the separate batch driver](../addloops/increment.w) the owned
  seed is a literal wide shift. Cinder follows integer witnesses through
  boxing and the integer addition recurrence. An unproven shift still
  needs the ownership check because the operator is overloaded.
  The raw addition helper tests sign, sharing, positive length, carry
  and normalization before writing. Its [cold fallback](ASSEMBLY.md#fresh-and-borrowed-batches)
  now has a separate body. Borrowed inputs and carries exercise different paths.

### Receiver dispatch

The [optimizer](../../../bits/tungsten-cinder/lib/ll_opt.w) records a
nonnegative return bound for small local definitions. It can use that
bound even when inlining is disabled for the callee. XOR and OR account
for every bit below the highest possible set bit. This proves that the
masked method result, including the second method's XOR, fits a signed
48-bit payload. The calls and their side effects stay in place.

The ARM64 register allocator uses volatile registers in small scalar
wrappers only after checking call liveness and argument conflicts.
The [result stays in x0](ASSEMBLY.md#scalar-receiver-result) through the
final tag write. The inline cache still validates its publication key
and arity. The one-way and two-way measurements use the same driver.
Blood has no equivalent receiver benchmark in this suite.

### Subtraction and multiplication

* [Subtraction](ASSEMBLY.md#equal-width-subtraction) uses a midpoint
  comparison for five to seven sorted, nonnegative immediate cases.
  An unsigned split sends negative and out-of-range keys to a miss.
  A single-predecessor fallthrough can consume the previous flags if
  it compares the same operands with no intervening instructions.
  Clang still emits a separate sixteen-limb worker. Cinder inlines
  the magnitude comparisons in the general dispatcher.
* [Multiplication](ASSEMBLY.md#squaring-and-multiplication) previously
  inlined selected workers, imposing a frame on every square. Cinder
  preserves eligible all-tail switches through heuristic inlining.
  Mandatory inlining still takes precedence. Where the arguments are
  already in the right registers, the table entry itself branches to
  the worker. Other entries can stage parallel argument copies. The
  linked dispatcher occupies 624 bytes, down from 6,208 including
  padding. On M3 Max the [small product dispatch](../../../core/numeric/big_int.w)
  compares relative signs and uses the magnitude of the common width.
  Both backends generate conditional negation. The other CPU paths
  retain their existing width selection.

### A regression found during the rerun

The first [20-round comparison](intermediate.csv) showed a 14.78% loss
on 128-bit multiplication in Cinder. The dispatch improvement had left
two ordinary calls in each small worker. Cinder now recognizes a worker
that creates a result buffer and passes it as the first argument to
a kernel. It uses a paired save, calls the allocator, reloads
the inputs into their outgoing registers, restores the frame and
tail-branches. This [cuts the multiply wrapper from 12 instructions to 7](ASSEMBLY.md#two-call-workers).

In a [direct 20-round comparison](workers.csv) of the worker change
against the intermediate build, 128-bit multiplication took 16.05%
less time and 256-bit multiplication took 6.44% less. Both improved
in all 20 pairs.
The LLVM IR and the Clang binary were identical between these two
builds. Clang still moved by up to 1.04% in the same test, a useful
check on how to interpret small margins. Code placement also changes
when a wrapper shrinks, so the timings include the layout effect.

### Keeping the wide allocation path short

The first round of changes split out a helper returning either a
parked pointer or zero. [A 20-round repeat](allocator-before.csv)
reproduced a 6.89% loss on 15-limb XOR, 3.12% on 17 limbs and 1.93%
on the 4,096-bit left shift. The XOR caller was unchanged. The
[linked worker](ASSEMBLY.md#reusing-a-wide-allocation) showed a second
null check just after consuming a known non-null pointer.

Sharing the capacity test and returning directly on a hit removed
that branch. [Paired against the build with the extra check](allocator.csv),
those three operations improved by 3.29%, 2.93% and 1.66% on Cinder.
Both builds have byte-identical driver IR. The runtime and resulting
code placement differ. After resolving references, the final XOR
worker has the same 188 instructions as the starting release. Its
start moved from 32 to 16 bytes into a 64-byte line. The measurements
include the effects of that change in placement.

### Placing the sparse switch

The [bit-25 input](before-alignment.csv) slowed by 13.92% in 100
rounds before this last change, while the usual bit-15 input stayed
close to the starting time. All 33 [loop instruction words](ASSEMBLY.md#sparse-switch-placement)
were unchanged. The extraction instruction had moved from byte 40 to
byte 56 modulo 64, putting the first branch across a 64-byte boundary.

The [52-round placement experiment](positions.csv) varied only the
padding before the body label in a separate compiler build. It used
the same release IR, four seeds and randomized executable order.
The zero-padding control and 64 bytes of padding both reproduced the
loss. Moving the body by 24 or 40 bytes took 14.53% or 14.86% less
time. The evidence implicates code placement. It does not isolate a
particular cache or branch predictor mechanism.

The M3 Max profile now aligns this rotated sparse body at a 32-byte
offset within the function. The linker still controls the base.
In these drivers the offset required six NOPs, executed only on entry.
The [regression test](../../../bits/tungsten-cinder/spec/loop_alignment_spec.w)
checks the actual backedge and runs the code with hits and misses.
Only three Cinder flow binaries changed. All three were measured again,
including the [bit-15](repeat-15.csv) and [bit-25](repeat-25.csv)
repeats. In 100 rounds the bit-25 variant went from 13.92% slower
to 0.48% faster than the previous release. The default variant was
unchanged to two decimal places. The IR for these programs was
unchanged, as were all other measured executables.

## Checks and scope

The clean checkout at `a4bbc0828`, the working baseline and the final
strict build all printed `VERIFIED stage 1 .ll == stage 2 .ll`. The
clean checkout supplies the bootstrap check. The working release from
[the previous comparison](../armgaps/README.md) supplies the timings.

Focused runs passed 20 specs on each release backend and 11 on each of
the interpreter and Ruby. Seven Cinder spec files and 16 additional
focused compiler examples passed. [Guarded tail, register, range and ownership tests](../../../bits/tungsten-cinder/spec/arm_tail_spec.w)
exercise generated code, including a worker that clobbers x1 through
x17. [Loop tests](../../../bits/tungsten-cinder/spec/arm_dispatch_spec.w)
distinguish identical and different backedges. [Small product tests](../../../spec/numeric/bigint_small_products_xor_spec.w)
combine stored negatives with sign views. The runtime contract checker
verified 440 declarations and 1,579 foreign targets.

The [full-value checker](../armgaps/check.rb) checked every digit of
760 products, powers and quotients per backend. Further checks covered
864 squares, shifts and XORs, 816 additional XORs, 53 sieve limits and
384 M3-specific XOR results per backend, plus byte sums, counted
partials, preserved inputs and the order of temporary releases.

## Reproducing the comparison

Use the [release driver setup](../armgaps/README.md#reproduction).
Keep separate LLVM IR directories for each backend, particularly for
the flow driver. Each binary here came from a native release compile
of its own source. The main suite rotates the programs within a round
and checks their answers. Clang 23.1.7 compiled Tungsten's LLVM IR.
The Blood executables match the previous run byte for byte at
`82cf7ebee30e37de3a2156f218ef7cfb07cebfff`. [SHA-256 hashes](binaries.csv)
cover all six builds, their arithmetic IR and all the Blood drivers.

For the [confirmation](confirm.csv) and [40-round repeat](sensitive.csv),
extend the arithmetic matrix with `make_case("xor", 960, 960)` and
`make_case("xor", 1088, 1088)`. Set `FILTER` to the case labels in each
CSV, `RUNS` to the round count and `MS` to 15 and 18 respectively.
The two allocator comparisons use 20 rounds and `MS=15`.
For [the bit 25 repeat](repeat-25.csv) run five sets of the usual
`CASE_SHIFT=25` variant. For [bit 15](repeat-15.csv) use the default
shift and select inline, callback, sparse, mono and alternating in
the flow driver. Concatenate the sets with consecutive round numbers.

Run [cold.rb](cold.rb) with two release directories containing `w`
and `llvm`, plus `b` in the second. Each invocation starts a new
process and times the operation inside the process. Set `RUNS=400`
for the longer repeat. For [the combined run](cold-combined.csv), pass
all three directories in chronological order. The default then rises
to 700 rounds to complete 100 rotations of all seven executables.

The [batch driver](../addloops/batches.rb)
compares 500,000 source increments per batch. For the long run use
8,192 repetitions for all three seed types. Combine five runs of
20 measured rounds with consecutive round numbers.

[Replay](replay.csv) compares the previous working release against its
own predecessor, [limbpaths](../limbpaths/README.md). [Recovery](recovery.csv)
runs the new executables against that same earlier control. The cold
comparisons use 150 and 300 rounds respectively. Repeat timings refer
to their own paired control. Run `ruby benchmarks/blood/armwrap/summary.rb`
to verify the measured round counts and checksums and regenerate
[the tables](MEASUREMENTS.md) from the CSVs.

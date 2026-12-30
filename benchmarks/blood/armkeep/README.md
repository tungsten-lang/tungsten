# Cinder register allocation and short literal appends

[Paired measurements](MEASUREMENTS.md) · [Linked code](ASSEMBLY.md) · [Cinder versus Clang](GAPS.md) · [Reproduction](REPRODUCE.md)

The baseline is the previous [armpath release](../armpath/README.md). Clang and Cinder compile the same Tungsten programs. Blood uses the same [pinned revision](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff) as the earlier study. The [hashes](binaries.csv) match for all eight Blood executables. A negative change means less elapsed time. Percentages are medians of paired changes. Individual medians give the scale of each result.

## Cinder

The 16,384-bit dividend and 16,352-bit divisor both occupy 256 limbs. The compiler used to build a frame even on the fast return. That wrapper now reaches the quotient routine in twelve instructions, including its tail branch. The [30-round confirmation](confirm.csv) shows a 19.73% time reduction at that size, 19.31% at 4,096 by 4,064 and 20.03% at 1,024 by 992. For the largest case Cinder took 3.370 ns, Clang 3.127 ns and Blood 304.3 ns per quotient. Cinder still took 7.45% longer than Clang in the paired comparison.

The [older fast release](../armcopy/README.md) took 4.145 ns in the same [120-round comparison](division.csv) as the current 4.146 ns and previous 5.086 ns. Absolute times varied noticeably with other activity on the host. A 1,024 by 512 control uses a different division path and measured 1.00% slower than the previous release.

The [cold increment comparison](cold-positions.csv) ran 320 rounds. Cinder fell from 0.791 to 0.625 µs for the whole timed operation, a 22.21% paired reduction. Clang took 1.125 µs and Blood 11.286 ms. Tungsten already batches the 500,000 increments. Removing redundant guards makes the initial dispatch cheaper. The [long batch controls](long-batches.csv) changed by 0.00%, −1.20% and −0.75% on Cinder for borrowed, carry and fresh values.

The [loop scan](loops.csv) found no remaining stack accesses on cycles in eleven arithmetic and conversion arms. The two remaining accesses in the read control index a four-element scratch array. In the full arithmetic driver, single-register SP loads and stores fell from 1,300 to 34. This static count includes cold paths and excludes callee work. A follow-up kept the rendering sum in its saved register after the first allocator change slowed it by about 5%.

## Clang one-byte append

The M3 Max LLVM lowering now inlines the capacity and tag checks for one ASCII byte. The hot path calls memset directly, updates the length and writes the terminator. The original runtime still handles growth and other misses. The Cinder fill selection stays separate.

The earlier 4.02% slowdown did not persist in longer controlled runs. In the [1,200-round comparison](short.csv) of 400,000 appends, Clang took 25.791 µs per batch versus 26.041 µs previously, 25.958 µs for Cinder and 423.04 µs for Blood. Clang improved 1.39% in paired time versus the previous build and 0.94% versus the merge. That amounted to 631 wins in 1,200 rounds.

There is no consistent evidence for a large first-write gain. The [100-round comparison](byte.csv) had Clang 3.92% slower. Two more balanced tests of the same Clang binaries ([first](replicate-byte.csv), [second](check-byte.csv)) gave exactly 480 wins out of 960 and a pooled change of −0.09%. The 400,000-byte result includes initial writes to the reserved buffer. Neither allocation nor final observation is timed. For repeated writes to [resident buffers](resident.csv), Clang changed by −1.27% at 64 bytes, −6.20% at 4 KiB and −0.07% at 400,000 bytes.

## Switch layout

The first candidate slowed the high-bit sparse case by 9.13%. The [alignment trial](sparse.csv) recovered 9.20% on that input and kept the other two within 1% of the candidate. The [final high-bit run](flow-25.csv) was 0.30% slower than armpath and 6.78% faster than Clang. Only the three Cinder flow programs changed after this fix, as shown in the [artifact comparison](alignment-hashes.csv). All three flow suites and the 100-round dispatch check were rerun. The tables use those final runs.

## Coverage and tradeoffs

The main run covers 120 arithmetic and primitive cases, 11 flow and dispatch cases and 15 append cases. Both Tungsten backends had lower paired median times than Blood in all 144 comparable cases. Blood has no matching run for the two receiver-dispatch cases. Some loops become bulk operations or fold away. These results describe this source and host, including each compiler's treatment of the loops.

Cinder was faster than Clang in 45 cases, tied once and slower in 100. In 62 of those 100, the selected function has identical linked instructions. The [function comparison](regions.csv) is static. It points to callers, guards and layout as possible sources of the gap without establishing their individual contributions.

| Repeat against the previous build | Cinder | Clang |
|---|---:|---:|
| [256-bit decimal parse, 30 rounds](confirm.csv) | +1.42% | 0.00% |
| [Mixed hash lookup, 30 rounds](confirm.csv) | −1.00% | −0.18% |
| [Integer rendering, 30 rounds](confirm.csv) | −0.03% | +1.50% |
| [Single receiver, 100 rounds](repeat-15.csv) | +0.02% | +0.12% |
| [Alternating receivers, 100 rounds](repeat-15.csv) | +0.94% | −0.01% |
| [Sparse switch, 100 rounds](repeat-15.csv) | +0.17% | +0.15% |
| [One byte × 4 million, 60 rounds](long-byte.csv) | −0.37% | +1.86% |

There were also slower [repeat results](recheck.csv), including Cinder 256-bit XOR (+3.90%) and 1,024 by 63-bit remainder (+3.72%), and Clang 1,024-bit XOR (+4.98%). In the same run both backends beat Blood on all twelve checks. A busy shared host and short measurements make small changes difficult to attribute. The full tables retain every round, including outliers.

## Verification

The clean baseline, a rebuild from an empty store, the final alignment build and a repeat with the final cached stages all passed strict stage identity. An [earlier scratch cache](REPRODUCE.md#build-cache-observation) produced a mismatch and the strict build refused to install it.

All 23 focused Cinder groups passed. The new tests cover the scalar x8 exception and register conflicts, caller clobbers, competing floating-point values, NaN payloads, overflow, both operand orders, architecture and optimization gates, masked guard overlap, escaping values, and the distinction between guarded reads and streams. There are [linked instruction checks](check.rb) in addition to execution tests.

The focused program suite passed 41 checks on each native backend and 24 on each of the interpreter and Ruby. The literal cases include an existing non-ASCII prefix, embedded NUL bytes, exact capacity, growth and empty ranges. Both native backends matched Ruby on 2,824 full arithmetic results and 53 sieve limits each. Native scalar and operation fixtures passed at O0, O2 and O3, as did the dispatch order and opt-out check, Cinder self-build, signing and a linked smoke program. The native fixture links warned about the macOS patch-level deployment target. Clang warned that it ignores an alignment flag in the opt-out test.

# Cinder after the coordinated merge

[All measurements](MEASUREMENTS.md) · [Assembly](ASSEMBLY.md) · [Where Clang leads](GAPS.md) · [Reproduction](REPRODUCE.md)

**Five of the six regressions improved against the pre-merge build that showed them.** The 400,000-byte resident fill is effectively tied. It measured 0.82% slower in the four-build run and 0.66% faster in a longer reversed-order check.

## Six targeted comparisons

These are paired median changes in elapsed time on an Apple M3 Max. Negative is faster. The [older fast build](../armcopy/README.md) is `armcopy`. The [pre-merge build](../armhome/README.md) is `armhome`. The clean coordinated merge at `2143d96c6` is the baseline for this round of compiler work. Each column answers a different question.

| Workload | Reproduced loss in armhome vs armcopy | Current vs armhome | Current vs merge | Current vs armcopy |
|---|---:|---:|---:|---:|
| [Clang XOR, 256 bits](xor.csv) | +3.74% | −4.65% | −0.16% | +0.57% |
| [Clang XOR, 1,024 bits](xor.csv) | +4.01% | −9.05% | −5.81% | −5.94% |
| [Clang XOR, 4,096 bits](xor.csv) | +5.20% | −4.12% | −2.10% | −0.33% |
| [Cinder cold increment, 500,000 trips](seed.csv) | +15.92% | −10.49% | −44.47% | +9.49% |
| [Cinder resident fill, 4 KiB](fill.csv) | +1.80% | −3.07% | −2.59% | −2.41% |
| [Cinder resident fill, 400,000 bytes](fill.csv) | +1.71% | +0.82% | +0.24% | +0.39% |

The reproduced losses come from separate runs of the archived [arithmetic](before.csv), [cold launch](cold-before.csv) and [resident](res-before.csv) programs. The last three columns compare all four releases in the same rounds. The intermediate [merge XOR](merged-xor.csv), [increment](merged-cold.csv) and [resident fill](merged-fill.csv) checks record the baseline before these changes. Each XOR width ran 72 rounds and each fill size ran 96, with balanced program order. Increment used 288 fresh launches per trip count and build. The median of the paired changes can differ from a ratio of separately computed medians.

* The 256-bit XOR regression had already mostly disappeared at the merge. Against that build the 30-round [repeat](recheck.csv) put Clang at +0.39%. The 1,024- and 4,096-bit repeats measured −5.49% and −2.07%.
* A cold counted increment took 833 ns including setup, down from 1,541 ns at the merge and 958 ns in armhome. The older armcopy build took 791 ns. At zero trips the current program took 791 ns, with no paired median loss against armcopy. A second [320-launch comparison](cold-positions.csv) measured −44.45% against the merge.
* The [resident test on both backends](resident.csv) measured −32.24%, −1.98% and +1.72% for Cinder on 64, 4,096 and 400,000 bytes against the merge. In the longer [reversed-order comparison](paired-fill.csv), each of 240 blocks included 6,400 fills per release. The current executable took 4,039 ns per fill and beat armhome in 135 blocks, a paired change of −0.66%. Against the merge the change was −0.52%. The runtime uses the platform memset at that size. There is no consistent improvement over the older releases.

## Compiler changes

* Restored Cinder runtime imports across a public error handler. Scope the alias to a function defined in the runtime text. The previous all-or-nothing import failure had hidden the buffer-recycling path from the allocator.
* Promote individual guarded loads and zero extensions from shared spill slots. Reserve temporaries on each affected branch and account for reloads on PHI edges. In [matched IR](same-loops.csv), the add, subtract, multiply, divide, remainder and XOR cycles each fell from 44 static stack accesses to six. None of the remaining six is in the recycler.
* Use vector liveness for two-lane bitwise operations. The fixed 16-limb XOR now reuses registers. The wide ARM64 loop reads the last lane directly. The four-limb path retains its short paired loads and stores.
* Make the whole-word shift length available to the inliner, fit large eligible Mach-O callers on a page within the existing total budget, and inline bounded ASCII fills on M3 Max. Other chips keep their previous page policy and fill path.
* Fixed a cold-to-warm Core cache failure exposed by the new tests. A program variable named `replace` could capture a call in `String#dasherize` and leave a missing symbol in the next program. Ruby also needed implicit String primitive lookup and lexical precedence for bare receiver methods over later globals.

## Preserved paths and remaining costs

The [main suite](MEASUREMENTS.md) has 120 arithmetic and primitive cases, 11 flow and dispatch cases, and 15 append cases. Cinder beat Clang in 37 of 146. In 70 of the 109 cases where Clang led, the selected kernel had identical linked instructions. The [function comparison](regions.csv) does not establish which surrounding code accounts for the gap.

Both Tungsten backends had lower paired median times than the pinned Blood build in all 144 comparable main cases. Blood has no equivalent in this suite for the two receiver-dispatch tests. The workloads include collapsed loops and operations measured in bulk. These results apply to the specific source, inputs, compilers and host.

| Check | Cinder vs merge | Clang vs merge |
|---|---:|---:|
| [256-bit decimal parse, 30 rounds](confirm.csv) | −1.46% | +0.19% |
| [Mixed hash lookup, 30 rounds](confirm.csv) | −0.83% | +0.89% |
| [Single receiver, 100 rounds](repeat-15.csv) | +0.70% | −0.28% |
| [Alternating receivers, 100 rounds](repeat-15.csv) | −0.92% | −1.10% |
| [One byte × 400,000, 100 rounds](byte.csv) | −0.21% | +4.02% |
| [One byte × 4 million, 60 rounds](long-byte.csv) | −1.47% | +0.01% |

Cinder’s long single-byte append measured a median of 0.0558 ns per byte, versus 0.0568 for Clang and 0.927 for Blood. This loop becomes a bulk fill. The [two-byte pair](byte.csv) was 2.76% slower on Cinder in the shorter run. The folded byte-sum batch also measured +9.17% in Cinder at a median of 479 ns for the entire batch.

The [division control](division.csv) shows that 16,384 by 16,352-bit division is still 23.79% slower in Cinder than armcopy, despite improving 6.16% against the merge. At 1,024 by 512 bits the changes were +0.62% and −1.37%. The [30-round run](confirm.csv) also measured a 44.47% gain in Cinder integer rendering and a 9.40% gain in 1,024-bit addition against the merge.

## Verification

The clean merge and final source both passed strict stage identity. All 21 focused Cinder groups passed, including the guarded load, sparse slot, vector register, literal fill and runtime import tests. The focused program suite passed 41 checks on each native backend and 24 each on the interpreter and Ruby. Eight focused Ruby RSpec examples passed using locally available dependencies. Extra checks covered method shadowing, one cold and two warm Core builds, the Clang dispatch order, a Cinder self-build, executable signing and native fixtures at O0, O2 and O3. Each backend matched Ruby on 2,824 full arithmetic results and 53 sieve limits. [Static checks](check.rb) cover the linked release.

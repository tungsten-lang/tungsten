# Incremental lowering, ARM64 code generation and scheduler fairness

[Release measurements](MEASUREMENTS.md) · [All Cinder gaps](GAPS.md) · [ARM64 instructions](ASSEMBLY.md) · [Myaku study](MYAKU.md) · [Reproduction](REPRODUCE.md)

## What we learned from Myaku

The useful design for Tungsten was a small change to **when a busy worker checks sockets**. Tungsten already parks stackful tasks. A worker that always has one more runnable task could defer polling indefinitely. In the [loopback experiment](fairness.csv), the receiver previously ran after all 4,096 explicit yields. With a nonblocking readiness check every 64 dispatches while sockets are waiting, the median was 223 yields under Cinder and 255 under Clang.

The [Myaku study](MYAKU.md) explains the reported 37× result, which depends on thousands of clients waiting concurrently. It also identifies blocking DNS lookups and thread-local addresses across task migration as two useful follow-ups. I did not reproduce Myaku's Linux x86-64 server test on this Mac.

## Reusing frontend work

An exact library WIRE hit still wins. On a miss, the [lowerer](../../../compiler/lib/lowering/library_cache.w) compares file versions within a compatible Core, ABI, manifest and declaration layout. It walks source references back to callers, including bare names and references inside bodies that inlining can remove. It restores functions up to a complete file boundary before the earliest affected caller or definition. Top-level initialization runs again. Restoring the corresponding state, strings and site counters keeps module-wide IDs consistent.

This reuses a **contiguous prefix**. A change to an early provider can still require the entire library. Edits to class-bearing files, declaration shape changes or invalid cache entries fall back to normal lowering. Checkpoints share the library's function graph. For this compiler the exact artifact grew from 36 to 45 MiB. Set `TUNGSTEN_LIBRARY_PREFIX_CACHE=0` to disable checkpoint reuse.

| Six edits to the compiler | Whole library | Resume | Paired change |
|---|---:|---:|---:|
| WIRE lowering | 3.306 s | 1.913 s | −42.27% |
| Through LLVM IR emission | 4.618 s | 3.187 s | −30.82% |

The [driver](frontend.rb) alternates mode order and changes a literal in the same late compiler file on each edit. It restored 2,554 of 3,083 library functions from 64 files. All six pairs had byte-identical IR and symbol maps. The [edit measurements](frontend.csv) exclude the cold and seed builds. These timings use the first verified frontend build, before the separate linker placement change. A smaller [synthetic test](../../../scripts/test-library-prefix-cache.py) showed little end-to-end difference. The payoff depends on what precedes the edit.

The [linked compiler experiment](profile.csv) took 15.62 s cold, 4.63 s on the same source, 4.14 s on an edit and 2.42 s on the repeat. It checked executable identity on repeats and ran the edited program. The [phase timings](phases.csv) show 9 of 3,772 functions recompiled for the edit. These measurements use the page-aware Cinder build before the Clang-only link rule. The edited IR and symbol map also matched a fresh run with both library and function emission caches disabled.

## Compiler and runtime changes

* **Reopening generics.** A bare `+ Vec3` now contributes members to concrete instantiations. The compiler matches overrides after type substitution and keeps unrelated overloads. The [regression](../../../spec/compiler/generic_reopen_spec.w) covers two reopenings, f32, f64, inherited behavior and a template override on Cinder, Clang, the interpreter and Ruby.
* **Ownership checks.** Cinder uses a dominated test on the same SSA word to eliminate a redundant high-tag comparison. It still checks the actual pointer and ownership. On ARM64 the remaining negative tag comparison uses `asr`, `cmn` and one branch. The [tests](../../../bits/tungsten-cinder/spec/field_guard_spec.w) cover mismatched facts and joins.
* **ARM64 selection.** Cinder pairs legal adjacent memory operations and folds small negative displacements into unscaled accesses. The short shift path has a paired load. Clang also pairs the stores. In a short counted recurrence that alternates a mask, Cinder now performs two ordered calls with known parity and retains the scalar loop for the tail. The [execution test](../../../spec/compiler/alternating_call_spec.w) covers order and odd trip counts.
* **Division.** The short normalized quotient routine reuses the thread-local reciprocal cache already used by remainder. Its key is the two normalized leading words. The full divisor still participates in the quotient and correction. Longer rows keep direct inversion. [Collision and eviction checks](../../../spec/numeric/bigint_quotient_windows_spec.w) complement the [varying-divisor runs](divisors.csv). The near-equal large case takes a different path and benefits from changes in the caller.
* **Target selection.** Native CPU flags and their cache key now use the same Apple brand probe. The native probe cache version changed to avoid reusing older generic results. The cross-target test verifies that the M3 Max specialization stays out of generic code.

## Cold increment and placement

Before the placement change, the [320-launch control](cold-positions-before.csv) showed a 61% Cinder slowdown. [Zero loop trips](cold-components-before.csv) reproduced most of it. This case builds the shifted seed `1 << 4096` before applying a counted increment. In the [placement sweep](cold-layout.csv), moving the same code changed the median from 1.624 µs to 0.979 µs. Changing placement alters page crossings, alignment and branch distances together. The experiment does not isolate a hardware counter or prove a specific kind of miss.

The [Mach-O linker](../../../bits/tungsten-cinder/lib/macho64_exec.w) now computes the address after accounting for load commands. On the M3 Max profile it can move a live 12–16 KiB atom onto a single 16 KiB page. It spends at most 4 KiB per atom and 1/64 of the regular text size overall on extra padding. Other CPU profiles retain their existing layout. Set `macho-page-fit=0` in a Cinder tuning file to opt out. The measured arithmetic image grew by 16,512 bytes, about 0.66%. The [preliminary trials](page-fit.csv) and [21-workload comparison](page-trial.csv) motivated testing the rule in a complete build.

The [final launch control](cold-positions.csv) measured 1.124 to 0.958 µs for Cinder, a 13.59% paired improvement. Clang changed from 1.999 to 1.749 µs after its independent link change. The [repeated fresh increment](long-batches.csv) changed by +0.57% on Cinder and −0.27% on Clang.

## Clang dispatch layout

In two builds of the same flow program, the default layout produced very different Clang dispatch times. The slower one took 27.5% longer on alternating classes and 7.9% longer on one class over [100 rounds](dispatch-before.csv). The inline cache fast path through the indirect branch was identical. The receiver loop had the same instructions apart from a symbol ID. The [link experiment](dispatch-layout.csv) crossed both sets of program objects with both runtime archives and then changed only symbol order. These are medians of 20 runs, in ns per call.

| Program objects and link | One class | Alternating |
|---|---:|---:|
| Prior release | 2.324 | 2.506 |
| First, archive A | 2.320 | 2.499 |
| First, archive B | 2.316 | 2.500 |
| Second, archive A | 2.503 | 3.204 |
| Second, archive B | 2.510 | 3.205 |
| First, B with dispatch helpers grouped | 2.329 | 2.498 |
| Second, B with dispatch helpers grouped | 2.332 | 2.498 |

The [Clang driver](../../../compiler/lib/driver/link.w) passes a [four-symbol order file](../../../runtime/apple-m3-max.order) to the native M3 Max release link. Grouping the entry points avoids the observed slow layout in both controls. This experiment does not identify a specific predictor conflict. The file contents participate in binary and link cache identity. [A regression test](../../../scripts/test-clang-dispatch-order.sh) checks the actual symbol order and explicit override. The other CPU profiles, cross targets, debug builds and Cinder do not use the order file.

## Release comparison

All timing runs used release builds on an Apple M3 Max. The baseline is [armreuse](../armreuse/README.md). The division replay uses [armmir](../armmir/README.md), the release before the reported slowdowns. The arithmetic and dispatch suite keeps the previous pinned [Blood build](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff). The [executable hashes](binaries.csv) identify the comparisons. Percentages use paired rounds. A ratio of separately reported medians can differ.

Across 146 main pairs, Cinder finished ahead of Clang in 35 and behind in 111. Each backend had lower median **paired** time than Blood in 144 of 144 comparable cases. Some rounds are very close. In 256-bit parsing the separate time medians even reverse the paired result. The two receiver tests have no Blood counterpart. The suite includes loops folded by the compiler and cases close to timer resolution. It measures specific programs and cannot establish a general language ranking.

The exact comparison with previous builds is mixed. Cinder was faster in 69, tied in 3 and slower in 74. Clang was faster in 78, tied in 1 and slower in 67. These counts include changes of less than one percent. In the 20-round direct call recurrence with an alternating XOR, Cinder went from 1.414 to 1.270 ns per iteration, a 9.89% paired improvement. Clang took 1.259 ns and Blood took 1.686 ns. This case executes both calls and differs from the alternating receiver test.

### Division and fast paths

| 30 paired rounds | Cinder | Change | Clang | Change | Blood |
|---|---:|---:|---:|---:|---:|
| Divide 1,024 by 512 bits | 82.88 ns | −3.16% | 82.58 ns | −6.53% | 169.61 ns |
| Divide 16,384 by 16,352 bits | 4.64 ns | −2.19% | 3.97 ns | 0.00% | 333.03 ns |
| Parse 256 bits | 29.01 ns | −0.19% | 25.35 ns | −1.33% | 31.03 ns |
| Two million mixed lookups | 2.72 ms | −0.25% | 3.05 ms | +0.60% | 3.92 ms |

The [confirmation set](confirm.csv) and [earlier replay](earlier.csv) are separate runs. The main ten-round run put the short Cinder division 1.77% behind the prior release. The 30-round comparison had 24 wins in 30 pairs. The machine had other work running throughout these tests. Results that change sign across runs deserve particular caution.

The [extra 30 rounds](rechecks.csv) showed −3.93% on the short Cinder division and −0.27% on the long one. I also tested whether packing the quotient into a tagged immediate was on the critical path. A [40-round experiment](packing.csv) replaced conditional negation, mask and tag insertion with `cneg`, `mov` and `bfxil`, saving one instruction. The linked symbol map was identical. At 1,024, 4,096 and 16,384 bits the change was +1.24%, +0.08% and −0.56%. The larger case was faster in only 22 of 40 pairs. The experiment stayed outside the compiler.

**The short division improvement reproduced. The large division remains inconclusive.** The 50-round comparison with the pre-regression build measured −3.53% and +1.72% respectively. At 16,384 bits the shared driver caps a sample at 91,552 operations because Blood allocates on each iteration. That gives Cinder only about 0.4 ms per sample. I ran [all three Cinder builds together](division.csv) with 120 paired rounds and three million large divisions per round. The 1,024-bit quotient improved 4.00% against the older build and 4.02% against the previous one. The large quotient was 0.95% slower than the older version and 0.05% slower than the previous version, with 50 and 59 wins respectively. This leaves no clear speedup on the larger case. The gap to Clang also remains.

In [100 repeated dispatch rounds](repeat-15.csv), Cinder changed by −0.06% on a single class and +0.01% on alternating classes. Clang changed by −0.02% and −0.26%. For a [long run of one-byte appends](long-byte.csv), Cinder changed by −0.84% and Clang by +1.96%. Both took about 0.057 ns per appended byte, reflecting bulk fill. A [resident 400,000-byte buffer](resident.csv) changed by +0.60% and +0.14%.

## Where Cinder still spends instructions

The [linked comparison](GAPS.md) uses the kernel names from the preceding profiling study and inspects both current images. In 76 of 111 slower cases the selected helper is byte-identical between the two images. The [function counts](symbols.csv) show 8,770 instructions in Cinder's arithmetic dispatcher versus 3,283 with Clang, including 2,296 versus 192 references through SP or x29. Those are static totals across all arms. Many are on paths a particular operation never takes. The receiver loop has 187 versus 132 instructions but fewer stack references under Cinder. Counting spills alone misses the extra calls, transfers and branches. The next useful measurement is a dynamic count of the checks and reloads on each hot path through those large callers.

## Verification

The strict clean build and the changed compiler both printed `VERIFIED stage 1 .ll == stage 2 .ll`. Focused tests covered 37 programs per native backend and 21 each under the interpreter and Ruby. Nine Cinder groups included machine IR, ARM64 words and placement. Each native backend matched Ruby on 2,824 arithmetic cases and 53 sieve limits. The library cache, build store, target probe, Cinder reuse, socket parking, persistent deadlines and concurrency checks passed. No full root suite was run.

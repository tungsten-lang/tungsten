# Cinder machine IR, BigInt division and the compiler boundary

[Full tables](MEASUREMENTS.md) · [ARM64 assembly](ASSEMBLY.md) · [Compiler build costs](COMPILER.md) · [Reproduction](REPRODUCE.md) · [Benchmark index](../README.md)

On this Apple M3 Max, Clang's **1,024-by-512-bit division fell from 91.35 to 80.24 ns**. Cinder fell from 86.20 to 78.53 ns. Both passed a separate check of 380 complete quotients against Ruby. The improvement came from how the caller describes each quotient digit. Clang now inlines the worker and Cinder passes all its arguments in registers.

The main matrix has 120 arithmetic and general cases, 11 flow cases and 15 literal append cases. Cinder and Clang each had lower paired times than Blood in all **144 comparable cases**. The two receiver tests have no Blood equivalent. Cinder beat Clang in **31 of 146** and took longer in 115. Many margins are small. Some loops are folded or replaced by bulk operations, so a win count measures these programs and inputs on one machine. It cannot rank the languages in general.

This run used macOS 27.3.1, Homebrew Clang 23.1.7 and [Blood at 82cf7eb](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff). The pre-change binaries are the previous [armnext release](../armnext/README.md). All [Blood program hashes](binaries.csv) were held constant.

## Arithmetic results

Medians in ns per operation from [30 confirmation rounds](confirm.csv). Changes are the median of paired percentage changes against the same backend's previous release. Negative means faster.

| Operation | Cinder | Change | Clang | Change | Blood |
|---|---:|---:|---:|---:|---:|
| Divide 1,024 by 512 bits | 78.53 | −9.70% | 80.24 | −12.27% | 154.12 |
| Divide 4,096 by 2,048 bits | 250.52 | +0.16% | 241.15 | +0.36% | 1,510.16 |
| Remainder 1,024 by 512 bits | 80.70 | −0.84% | 72.00 | +0.78% | 152.71 |
| Square 128 bits | 6.10 | −0.41% | 6.37 | −4.08% | 16.43 |
| Square 256 bits | 7.73 | −0.36% | 7.19 | −3.71% | 26.76 |
| Multiply 256 by 256 bits | 9.12 | −0.03% | 9.13 | −2.84% | 26.62 |
| Multiply 1,024 by 63 bits | 11.08 | +0.12% | 10.95 | −3.59% | 19.31 |
| XOR 256 bits | 6.95 | −3.69% | 6.53 | −3.00% | 11.74 |
| XOR 960 bits | 7.47 | 0.00% | 7.50 | −3.50% | 14.54 |
| XOR 1,024 bits | 7.47 | −0.04% | 7.52 | −2.96% | 14.68 |
| XOR 1,088 bits | 8.86 | −3.07% | 8.57 | −0.45% | 15.23 |
| Parse 256-bit decimal | 26.27 | +0.31% | 23.12 | +1.28% | 27.13 |
| Left shift 1,024 bits | 8.68 | +0.07% | 7.69 | −1.12% | 19.36 |

The [historical replay](replay.csv) reproduced the Clang division loss at +10.07%. During confirmation, each backend beat its previous release in all 30 pairs. In a separate [25-round comparison against armwrap](recovery.csv), the release before that loss, division took 3.58% less time on Clang and 10.49% less on Cinder. At 4,096 bits both paired changes against armnext were below 0.4% in confirmation.

The [launch scan](launch.csv) swept 1,024 lengths of `argv[0]` across one 16 KiB page. On the older armwrap Clang executable, a 36-byte launch name reproduced a 231.70 ns median while the neighbors took 87.72 and 84.83 ns. Armnext had already eliminated the reproducible spike at the cost of slower ordinary division. The new Clang release had an 80.21 ns median across the scan. Its slowest single position retested at 80.10 ns. The corresponding Cinder medians were 78.55 and 78.67 ns.

[Intermediate division builds](division-trials.csv) explain the decision. With the new active addresses but the first row handled separately, Cinder improved by 8.54% and Clang by 1.36%. Handling two rows separately and forcing the helper inline improved Clang by 12.46% but cost Cinder 18.75%. A single source call site, with each backend deciding whether to inline, helped both. These were development comparisons against the previous release. Other work was in progress, so the release tables provide the final performance estimates.

The [fixed-size allocator](../../../core/runtime/bigint_rt.w) now completes a matching thread-local allocation directly and reuses the TLS address on a pool miss. The eight-limb helper shrank from 192 to 112 bytes in the Cinder map and from 124 to 84 bytes on Clang. The [new M3 Max XOR path](../../../core/numeric/big_int_bitwise.w) handles 17 through 24 limbs with a first, middle and final vector block. Overlapping output words agree. A zero high word still triggers normalization. The 9 through 16 limb schedule and other CPU paths stay separate.

An [early machine IR build](unfused.csv) slowed three multiply cases by 2.56% to 3.92% relative to the disabled pass. A [controlled change to the caller address](caller-positions.csv) moved the medians by up to 8.02%, while moving [the dispatcher](dispatch-positions.csv) changed them by at most 0.21% for those three cases. The machine pass now retains bitfield extraction when forwarding to the ABI. In the final main run the changes against the previous Cinder release were −0.21% for 128 bits, −0.48% for 256 bits and +0.51% for 1,024 by 63 bits. See [the assembly](ASSEMBLY.md) for both placement experiments. In the [final 30-round comparison](machine.csv) using identical LLVM IR, all three paired changes were within 0.03% of the disabled pass.

## Calls, dispatch and reusable storage

[The machine pass](../../../bits/tungsten-cinder/lib/ll_a64_machine.w) uses the next call or return to choose where to leave a value. In [one tested wrapper](../../../spec/compiler/scalar_call_boundary_spec.w), three moves disappeared from a 21-instruction function. The [assembly comparison](ASSEMBLY.md) found 205 fewer register moves in the arithmetic program and 199 fewer in the flow program, with unchanged stack access and conditional branch counts. The existing optimized Cinder send still needs two register moves and no stack accesses on either hit path.

An intermediate build slowed Clang's alternating receivers by about 17%. The [probe comparison](dispatch-trials.csv) measured four versions. The column `start` is the earlier release, `final` is the intermediate build before correcting the probe, `hit` is the shared payload check and `twoway` duplicates that check in both arms. The release uses the shared check. It avoids a redundant comparison without weakening the atomic validation.

| Repeated test | Cinder | Change | Clang | Change | Blood |
|---|---:|---:|---:|---:|---:|
| Single class, ns/call | 2.486 | +0.01% | 2.307 | −1.83% | — |
| Alternating classes, ns/call | 2.900 | +0.03% | 2.486 | 0.00% | — |
| Sparse switch, ns/key | 0.834 | −1.10% | 0.842 | 0.00% | 1.434 |
| One-byte literal, ns/append | 0.0551 | +2.98% | 0.0540 | +0.43% | 0.9161 |
| Paired bytes, ns/append | 0.0564 | −1.18% | 0.0527 | −2.85% | 0.7822 |
| Fresh increment, ns/batch | 12.42 | −3.82% | 11.57 | −10.02% | — |
| Reuse 64-byte buffer, ns/cycle | 6.43 | −93.98% | 4.69 | −91.80% | — |
| Reuse 4,096-byte buffer, ns/cycle | 49.98 | −62.45% | 49.08 | −44.37% | — |

[Receiver and switch](repeat-15.csv), [byte](byte.csv) and [long increment](long-batches.csv) runs use 100 rounds. The literal timings divide a bulk fill by the number of source appends. The compiled loop for 500,000 increments can use a counted add. The fresh setup now separates an exact whole-limb shift from the path with a variable carry. [Cold processes](cold.csv) measured 1.624 µs on Cinder (−7.41%), 1.916 µs on Clang (+10.12%) and 11,214 µs for Blood. These are short timed regions in newly launched processes. They exclude process startup. The [mixed lookup](confirm.csv) result was 2.47 ms on Cinder, 2.76 ms on Clang and 3.61 ms on Blood for two million operations, within 0.2% of each Tungsten baseline.

A [second cold increment test](cold-positions.csv) matched launch-name lengths across programs and rotated their order over 320 rounds. Cinder measured 1.541 µs (−7.32%) and Clang 1.791 µs (+8.77%). The Clang slowdown persisted in this control even though repeated fresh batches improved. In a [longer one-byte append test](long-byte.csv) with four million appends per process, Cinder measured 0.0522 ns per source append (−0.91%) and Clang 0.0537 ns (+1.87%) over 60 rounds. Blood measured 0.9140 ns.

The [resident buffer test](resident.csv) measures 120 rounds. Each timed iteration clears the same buffer, fills it and reads its size. The code bypasses generic dispatch for known `StringBuffer` receivers with unchanged methods. Runtime tag guards preserve dynamic lookup on a miss. Both old and new programs still issue two fill calls. At 400,000 bytes the gains fall to 2.31% on Cinder and 1.59% on Clang as the writes dominate. The [ordinary buffer control](buffer.csv) is a separate workload with a repeated byte sum. Over 60 rounds the buffer sum was unchanged on each backend. The byte sum was unchanged on Cinder and 5.77% faster on Clang.

## Compiler and language checks

* The clean starting HEAD `5018c3c2ce768d4f4a9068862b9c2f1df4488bc6`, initial working tree and final strict release build all printed `VERIFIED stage 1 .ll == stage 2 .ll`. The [runtime signature checker](../../../scripts/verify-ccall-contracts.rb) reproduced the existing snapshot of 441 declarations and 1,567 foreign calls.
* 33 focused release specs passed per native backend. Seventeen portable specs passed per interpreter. Eight low-level Cinder groups and 16 additional selected code generation cases passed. The [scalar call](../../../spec/compiler/scalar_call_boundary_spec.w) also passed with the machine pass disabled. Tests cover [quotient boundaries](../../../spec/numeric/bigint_quotient_windows_spec.w), [buffer aliasing](../../../spec/compiler/string_buffer_clear_spec.w), [typed shifts](../../../spec/compiler/bigint_shift_reopen_spec.w) and [call contracts](../../../compiler/test/wire_call_contracts.w).
* Per backend the complete-output comparisons with Ruby covered 760 products, quotients and powers, 864 squares, shifts and XORs, 816 further XORs, 53 sieve limits, 384 specialized XOR checks and 380 full quotients. The suites share some widths. The IR checks verified the literal and general shift routes, fused byte fills, temporary releases and both M3 Max and generic paths.
* Ruby now gives heap-range integers a separate `BigInt` method table inheriting from `Int`. The signed 48-bit minimum stays an `Int`. The [reopened operator probe](../armnext/shift_reopen.w) returns 8,192,000,000,000,000,000 for the infix shift and 7004 for the explicit method on both backends and both interpreters. Ruby's buffer size is now measured in UTF-8 bytes. Eleven focused Ruby examples passed. An additional user-class ancestry example fails while parsing the existing `Vec3` operator declaration at line 46. The same failure reproduced on the pre-change Ruby implementation.
* [The compiler study](COMPILER.md) found 3,804 of 3,813 exact bodies reusable after a one-method edit. Both the emitted IR and the object matched on replay. The experiment is separate from the production cache. It points to invalidating fewer lowered functions as a more promising next step than changing the text format alone.

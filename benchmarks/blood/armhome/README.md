# Cinder register pressure and Clang layout on Apple M3 Max

[All timings](MEASUREMENTS.md) · [Assembly and layout](ASSEMBLY.md) · [Remaining Clang gaps](GAPS.md) · [Reproduction](REPRODUCE.md)

All four Clang slowdowns reported in [armcopy](../armcopy/README.md) reversed on this host. The two multiplication times are close to their earlier [armspill](../armspill/README.md) levels. The scan is substantially faster than both earlier builds.

## Four Clang cases

An [initial reproduction](before.csv) compared the two archived releases in 30 rounds. The [three-way check](targets.csv) then ran all six program orders per block of six rounds. These times are medians in ns per operation, or per 65,536-element logical row for scan. Changes are medians of within-round ratios, so they can differ from ratios of the displayed times.

| Clang workload | Initial loss | armspill | armcopy | Final | Final vs armcopy | Final vs armspill |
|---|---:|---:|---:|---:|---:|---:|
| 128-bit multiply | +4.53% | 7.525 | 7.782 | 7.513 | −3.97% | −0.05% |
| 256-bit multiply | +3.30% | 9.771 | 10.063 | 9.851 | −2.71% | +0.52% |
| 256-bit subtract | +3.74% | 7.641 | 7.941 | 7.641 | −3.17% | +0.38% |
| 1,500-row XOR scan | +2.52% | 35.666 | 36.444 | 20.888 | −40.95% | −39.88% |

The independent [30-round comparison with Blood](confirm.csv) measured improvements of 3.96%, 3.15%, 3.41% and 40.99% respectively against armcopy.

* The multiply wrappers kept the same decoded instructions and alignment modulo 64. [Relinking the old inputs](relink.csv) with just the scan moved in the order file was enough to recover 3.81% and 3.18%. This demonstrates layout sensitivity. It does not identify a specific hardware cause. The original dispatch order stays in place.
* The ordered wide subtraction path now keeps the result pointer unboxed through allocation and the limb subtraction. The Clang dispatcher shrank from 179 instructions to 73 and from 70 stack references to zero. Both subtraction and the unit-quotient remainder path use the new runtime entry.
* Aligned mask intervals can now be subtracted as well as added. The 1,500-mask scan requires four passes over the array instead of seven. Cinder also improved by 42.01% in the 30-round check.

## Cinder

For the [identical IR comparison](same-ir.csv), the earlier Cinder and the updated Cinder compiled the same final arithmetic module against the same runtime. The new allocator gives the highest-weight loop values first choice, accounts for the cost of a shared stack slot across branches and catches values whose first read follows a call. It drops dead transfers at loop boundaries, can borrow a pre-test limit register and skips copies of unused arguments while retaining their ABI positions.

The arithmetic driver dropped from **1,175 to 634** single-register SP loads and stores, a 46.0% reduction. The whole image fell from **43,339 to 39,956** (−7.8%), with 481 more X-register moves. These are static counts. [The timed loops](loops.csv) show the limit of that result. Several binary operations retain an extra spill of a recycled buffer pointer. The [assembly analysis](ASSEMBLY.md) shows the instructions and the tradeoff with division.

In the [30-round identical-input experiment](allocator.csv), 11 of 13 operations were within 1% of the previous Cinder. Multiplication at 256 bits improved by 2.10% and XOR at 4,096 bits slowed by 2.47%. The large static reduction has little effect on most of these already optimized loops.

## Fast paths and remaining costs

* [One hundred rounds](repeat-15.csv) put Cinder at 2.52 ns for a single receiver and 2.91 ns for alternating receivers, +0.10% and −0.20% against armcopy. Neither test has a Blood counterpart.
* [Long one-byte runs](long-byte.csv) measured 0.060 ns per append in Cinder and 0.061 ns in Clang, against 0.929 ns in Blood. These are amortized times for a bulk fill. The paired versions changed by −1.28% and +0.41%. The shorter [paired check](byte.csv) was 2.75% slower in Cinder.
* In [30 rounds](confirm.csv), Cinder 256-bit parsing, 1,024-bit addition, mixed lookup and both shifts stayed within 0.4% of armcopy. [120 rounds of division](division.csv) put both Cinder cases within 0.2%. The [64-byte resident buffer](resident.csv) improved on both backends. The Cinder 4 KiB and 400,000-byte fills slowed by 3.01% and 2.77%.
* The M3 Max linker can fit a multi-page function by considering its last page. It cut the [cold increment batch](page.csv) from 1,624 to 999 ns compared with the same allocator using the old page rule. The [320-launch comparison](cold-positions.csv) still regressed from 833 to 1,000 ns against armcopy (+14.35%). The zero-trip control also slowed. The batch includes dispatch and constructing the seed. The counted update remains active.
* [Thirty additional rounds](recheck.csv) confirmed that 4,096-bit subtraction improved by 4.26% in Cinder and 6.41% in Clang. The 128-bit and 256-bit squares stayed within 0.4% of armcopy on both backends. In the same run, 256-, 1,024- and 4,096-bit XOR took 4.97%, 3.14% and 4.14% longer on Clang. The Cinder changes were +1.89%, +0.24% and +2.72%. The short byte-sum batch also slowed by 4.10% and 5.89% respectively. Its median total time of 500 to 708 ns leaves little resolution for small changes.
* In a separate [48-round Clang layout check](xor-layout.csv), moving only the scan routine left XOR gaps of +0.51%, +0.30% and +2.18% against armcopy. This suggests a placement effect, especially at the two shorter sizes.
* The [large operand repeat](large.csv) put the 65,536-bit Clang square within 0.4% of armcopy. The 65,536 by 32,768-bit Clang division changed direction from −2.79% in the main run to +5.15% in the repeat. The result is sensitive to run conditions. The machine was shared and the measurements were interleaved.

## Scope and verification

Both backends had a lower paired median than Blood on **144 of 144** comparable cases. Cinder beat Clang in **32 of 146**. [The code comparison](GAPS.md) found identical machine instructions in the selected function for 72 of the 114 cases where Cinder trailed Clang. Callers and the selected paths still differ. The suite includes bulk reductions, loops eliminated by an optimizer and timings close to clock resolution. These counts describe these binaries and inputs on one machine. They are a poor proxy for general language speed.

The clean starting HEAD (`77f38ed95`), starting worktree and final strict release build all printed `VERIFIED stage 1 .ll == stage 2 .ll`. The checkout also contained unrelated work. [Executable hashes](binaries.csv) identify the archived worktree builds and the unchanged Blood executables pinned to [82cf7eb](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff). The Clang comparison uses Tungsten through Clang and LLVM. Blood was run from the pinned release binaries.

All 141 focused checks passed across 15 Cinder groups, 40 specs per native backend, and 23 each in Ruby and the interpreter. Both backends matched Ruby on 2,824 complete arithmetic results and 53 sieve limits each. The native fixtures passed at O0, O2 and O3. The dispatch order check, Cinder self-build, executable signature, IR checks and [linked-code checks](check.rb) passed.

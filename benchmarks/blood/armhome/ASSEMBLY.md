# AArch64 code and placement on the Apple M3 Max

[Results](README.md) · [Paired timings](MEASUREMENTS.md) · [Reproduction](REPRODUCE.md)

## What changed in allocation

The previous allocator assigned each scalar a home that could be shared by values with disjoint live blocks. In large functions the first pass considered all loop values together. A branch-local value could take a color before a later induction variable. Once assigned, one heavily weighted use of that color could displace hundreds of reads and writes of other values.

In the prior arithmetic driver, a trace of the 1,419-block function showed that the home at offset 16 carried 146 values and 563 reads. It ranked eleventh with a score of 6,324. The home at offset 152 held 13 values with 27 reads and ranked fourth at 24,736. Nine callee-saved integer registers were available. The generated code contained 609 stack references to offset 16.

The [slot allocator](../../../bits/tungsten-cinder/lib/ll_parser.w) now handles two separate decisions.

* It assigns colors to the highest weight tier first, starting at the nested loop core weight of 16,384 (1,024 × 16). Then it processes other loop values and finally cold values. The interference masks, 32-color limit per bank and bounded predecessor walk are unchanged. It also tracks a local scalar from its definition if its first use comes after a call. A return value starts after the clobber. This lets disjoint call survivors share a single callee-saved home.
* For large functions with loops, promotion adds a static cost of half an ordinary loop weight per definition and read. This rewards homes that cover many distinct paths while retaining the loop bonus. The adjustment follows the value when coalescing a backedge. The weight is a heuristic tested here on AArch64. It is independent of operand width and symbol names.

[Call-loop allocation](../../../bits/tungsten-cinder/lib/ll_a64_indexed.w) tracks internal reads per SSA value and combines the decisions for all users of the same stack slot. A region-local temporary needs no transfer at either boundary. A read-only input needs no writeback. A header PHI still needs its initial value. A value feeding a PHI on an exit retains the entry load and exit store, even when only one arm uses it. The saved register being borrowed is still restored on every exit.

A pre-tested loop that already borrows a register may also use the register holding its limit. A second use or definition of that slot anywhere in the region disqualifies it. The initial test still reads the register. If the loop runs, an independent stack load at the latch lets a second value survive calls in a register. Starting a region solely for this trade slowed the large division case in a trial, so the allocator requires an existing profitable loan.

### Controlled comparison

[Identical IR and runtime](same-ir.csv) compiled by the prior Cinder, the new allocator with the previous page rule, and the final Cinder. The final executable matched the benchmark binary byte for byte. The three binaries contain 1,806 mapped function ranges each. The counts below include every range once, including cold code. They count static instructions. Dynamic spill events depend on the executed path.

| Static measurement | Prior | Allocator | Final |
|---|---:|---:|---:|
| Arithmetic driver single X loads from SP | 876 | 459 | 459 |
| Arithmetic driver single X stores to SP | 299 | 175 | 175 |
| Whole image single X loads from SP | 27,766 | 25,812 | 25,812 |
| Whole image single X stores to SP | 15,573 | 14,144 | 14,144 |
| Whole image register moves, X form | 64,820 | 65,301 | 65,301 |
| Adjacent store then reload of same register and address | 134 | 123 | 123 |
| Mapped instruction words including padding | 514,622 | 513,018 | 515,034 |
| Executable bytes | 2,450,304 | 2,433,792 | 2,450,304 |

The allocator removes 3,383 single-register stack accesses (7.8%) and adds 481 register moves (0.74%). The arithmetic driver alone goes from 1,175 to 634 accesses (−46.0%). The [release-to-release comparison](copies.csv) includes the source changes too. A separate [disassembly count](paths.csv) includes register pairs, frame-pointer addressing and prologues and excludes trailing alignment words. On that definition, the arithmetic driver falls from 1,189 to 648 stack references. Clang still uses 192. Cinder also emits 499 static call sites in that driver against 392 for Clang. The driver contains many mutually exclusive operations.

## What remains inside the loops

[Loop counts](loops.csv) follow conditional and unconditional control flow from each opening clock call to its closing call. They count every instruction on a cycle once, including uncommon arms. The [analysis](loops.py) includes out-of-line blocks reachable by a branch. It excludes the bodies of called functions and setup before the first iteration.

The reduction is uneven. Read, shift, power and format lose one stack reference each. Square and parse hold steady. The add, subtract, multiply, divide, remainder and XOR arms each go from seven to eighteen static stack references. The extra sites are concentrated in alternate cleanup paths, including narrow and wide results. No iteration executes them all.

For example, on the XOR path the previous build loaded the loop limit from SP + 16. The new build keeps the limit in x27. Across the function the shared home at offset 16 now ranks ninth at 16,868. The home at offset 96 drops to tenth at 13,095. This displaces a buffer pointer in the release path. The relevant instructions below execute for a private multi-limb result when the parked pointer was null. Comments identify the register roles.

```asm
// Previous
ldr   x27, [x26, #0x10]   // old buffer
str   x19, [x26, #0x10]
str   w20, [x26, #0x1c]
cbz   x27, empty
// The backedge also loads the trip limit from [sp, #0x10].

// Current
ldr   x9, [x25, #0x10]
str   x9, [sp, #0x60]
str   x19, [x25, #0x10]
str   w20, [x25, #0x1c]
ldr   x9, [sp, #0x60]
cbz   x9, empty
// The backedge reads x27 directly.
```

That path pays one extra stack access. A [ten-round selection experiment](loans.csv) before dead-parameter removal tried borrowing the loop limit unconditionally. This removed the spill but also rotated the entire loop and changed code layout. The 16,384 by 16,352-bit division time rose 15.6% against armcopy. The guarded version was within 1%. The final selection retains this guard. The measurements cannot separate the effects of instruction scheduling and placement on that variant.

## Unused incoming arguments

The [AArch64 prologue](../../../bits/tungsten-cinder/lib/ll_a64.w) previously copied the receiver of both callback methods even though neither body read it. In the first method this showed up as a move from x0 to x3, followed on the common path by a sign extension into x3 that discarded the copy. The prologue now skips moves, width masks, stack loads and slot stores for parameters with zero SSA uses. The ABI still consumes the argument positions in each register bank and applies stack alignment, including 16-byte alignment for i128. A PHI incoming edge counts as a use.

With all the other changes held fixed, [omitting these inputs](parameters.csv) removed a further 70 X register moves and 34 SP stores across the arithmetic image. These savings are included in the totals above. The [dispatch comparison](dispatch-paths.csv) uses `prior` for armcopy, `saved` for an intermediate build that still copied dead arguments, and `final` for this release. The receiver loop retains 187 instructions. The two target methods fall from 43 and 45 instructions to 42 and 44 respectively. Both indirect hit sites retain acquire loads and publication checks. Changes in placement prevent attributing timing differences solely to the move.

## Why cold increment changed

The arithmetic driver immediately follows the scalar driver in this executable. Its new 29,488-byte mapped range originally started at `0x1000f3280` and touched three 16 KiB pages. [Page fitting](../../../bits/tungsten-cinder/lib/macho64_exec.w) now considers the final fragment of a multi-page function. Full pages in the middle do not affect whether padding avoids another page. A 16 KiB multiple has a full final fragment. The existing 12 KiB threshold, per-function limit, cumulative 1/64 budget, CPU selection and opt-outs still apply.

The linker spends 3,456 bytes in front of that function, moving it to `0x1000f4000`. This keeps the body on two pages and puts the initial shift on the startup page again. Compared with the allocator alone, the executable grows by one 16 KiB page plus signature overhead. It ends at the same file size as the old allocator. The number of single-page-sized functions straddling a boundary falls from 41 to 39.

The [192-round control](page.csv) used the same final module and runtime with and without the extended rule. The zero-trip median fell from 1,583 to 958 ns. With 500,000 increments it fell from 1,624 to 999 ns. A positive run starts with `1 << 4096` and combines all the increments into a counted update. A zero-trip run still constructs the seed. The pattern implicates first use of the seed path. These timings do not measure page faults or provide a per-addition cost. No warmup code was added.

## Clang subtraction

Inlining the ordered wide subtraction path twice forced saves and restores into the fixed-width dispatcher. The [caller](../../../core/numeric/big_int/limb_kernels.w) now makes a single [runtime call](../../../core/runtime/bigint_rt.w) that keeps the result pointer unboxed through allocation and subtraction, then finishes the signed result and demotes it on cancellation. Unit-quotient remainder shares this path. Both operand orders can use tail calls. The dispatcher shrank from 179 to 73 instructions. Its stack references fell from 70 to zero. The four-limb worker itself retained its decoded instructions.

The old dispatcher started with these saves and restored each pair before its tail branch.

```asm
stp x26, x25, [sp, #-0x50]!
stp x24, x23, [sp, #0x10]
stp x22, x21, [sp, #0x20]
stp x20, x19, [sp, #0x30]
stp x29, x30, [sp, #0x40]
```

The new entry starts with the header loads and sign handling. The other fixed-width exits also avoid those five pairs.

```asm
and   x8, x0, #0xfffffffffff0
ldrsw x8, [x8, #0x4]
tst   x0, #0x1
cneg  x2, x8, ne
```

## Scan

The [range reduction](../../../core/runtime/arrays.w) sums consecutive XOR, AND or OR masks over a read-only array. Aligned dyadic intervals have constant high bits and balanced low bits. Each interval needs a pass over the array. When three or more leading bits of the remaining length are set and alignment permits, one larger interval followed by a correction can save passes. The correction reverses direction. Every step strictly reduces the remaining distance and checks available room before doubling.

For masks 0 through 1,499 the original widths were 1,024 + 256 + 128 + 64 + 16 + 8 + 4. The new widths are 1,024 + 512 − 32 − 4. The larger mask interval only changes arithmetic. It never extends the array read bounds. Both backends retain their vectorized inner scan. The outer control code grew from 201 to 269 instructions in Cinder and from 235 to 264 in Clang. The measured saving comes from fewer passes.

## Clang multiplication and link order

The [decoded comparison](clang-paths.csv) shows that the multiplication dispatcher, both fixed-size wrappers, the allocation helpers and the arithmetic driver retain their instructions after resolving branch destinations by name. The 128-bit wrapper moved from `0x100057c44` to `0x100057a04` and the 256-bit wrapper from `0x100057c70` to `0x100057a30`. The low six address bits are unchanged in each case.

To isolate layout, the [link experiment](relink.csv) held the prior Clang inputs fixed. Repeating the original link reproduced the prior binary. Moving the two multiply wrappers next to the dispatch helpers changed multiply times by −0.10% and −0.17%. Moving only the unrelated scan routine there changed them by −3.81% and −3.18%. That perturbation changed the old subtraction time by −0.16% and the scan time by less than 0.01%. The [updated link experiment](placement.csv) also found little benefit from explicitly ordering the multiply wrappers.

This establishes that placement alone can explain a change of the observed size. A relink moves other code and changes branch displacements too. It does not identify a particular cache set or predictor collision. The original dispatch order file is unchanged. The recovered multiply times are more sensitive to future links than the instruction reductions in subtraction or the pass reductions in scan.

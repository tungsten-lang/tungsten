# Cinder register allocation across calls

[Paired timings](MEASUREMENTS.md) · [AArch64 analysis](ASSEMBLY.md) · [Remaining Clang gaps](GAPS.md) · [Reproduction](REPRODUCE.md)

The three slowdowns reported in [armspill](../armspill/README.md) reversed on this Apple M3 Max. In [120 rounds with all three releases](controls.csv), each block used all six execution orders. Times are medians in nanoseconds. Percentage changes are medians of within-round ratios. Negative is faster.

| Timed work | armfront | armspill | Current | vs armspill | vs armfront |
|---|---:|---:|---:|---:|---:|
| Cinder 1,024-bit addition | 8.396 | 8.676 | 8.117 | −6.43% | −3.31% |
| Cinder cold increment, entire batch | 1,000 | 1,083 | 833 | −18.90% | −14.26% |
| Clang 64-byte clear, fill and size | 4.757 | 5.036 | 3.480 | −30.56% | −26.83% |

The cold measurement includes constructing `1 << 4096` and adding 500,000 ones inside a fresh process. It excludes launching the executable. Tungsten combines the increments into a counted addition. Dividing 833 ns by 500,000 would misrepresent the cost of an independent BigInt operation. The zero-trip control took 833 ns in this run, which puts the incremental work near the timer's resolution.

## Register allocation and generated code

The [AArch64 allocator](../../../bits/tungsten-cinder/lib/ll_a64.w) tracks which values survive calls through branches, joins and backedges. A live value keeps a callee-saved register or a spill slot. A value that dies before a call or during argument setup can use spare argument registers. This accounts for repeated arguments and the order in which they are loaded.

The [machine IR](../../../bits/tungsten-cinder/lib/ll_a64_machine.w) can route an ordinary load or a result with several local uses into the receiving registers. It can keep a call result in x0 across a join when the next call takes it as its first argument. A self-link check found that a loop-local branch could skip a required move into x0. The fixed branch logic and the [new child-executable test](../../../scripts/test-cinder.sh) cover that case.

The [linked arithmetic program](copies.csv) has 134 adjacent store/reload pairs of the same X register at the same stack address, down from 1,386. That is a **90.3% reduction in that instruction pattern**. The number of single-register SP-relative loads fell 5.1%. In the arithmetic driver, total stack references fell from 1,307 to 1,189, still well above Clang's 192. The M3 Max page policy reduced the number of small functions straddling a page from 100 to 47. Its cost in this program was one extra 16 KiB page plus signature growth.

## What fixed the slowdowns

* The [24-limb add kernel](../../../core/numeric/big_int/limb_kernels.w) now finishes its own result. The shared dispatcher reserves 16 local stack bytes instead of 144, so 16-limb addition also benefits.
* The [increment guard](../../../bits/tungsten-cinder/lib/ll_a64_add.w) now accepts a positive step in a register when ownership excludes a borrowed seed. A shared value, sign alias, invalid input or carry goes to the runtime before the store. [Matched builds](increment-guard.csv) isolated this from the [page-placement change](layout.csv).
* The [string buffer](../../../core/runtime/strings.w) keeps growth off the fast path and covers 32–64 resident bytes with two bounded fills. Cinder emits vector stores on SIMD targets. Both native backends keep the terminator, prefix and byte flags intact.

## Main comparison

Of the [146 main cases](MEASUREMENTS.md), Cinder had a lower paired median than Clang in 36 and a higher one in 110. Both Tungsten backends had lower paired medians than Blood on all 144 comparable cases. The two receiver-dispatch tests have no Blood counterpart. Against their own prior releases, Cinder had 80 lower, one tied and 65 higher medians of paired changes. Clang had 64 lower, one tied and 81 higher.

These counts include differences below 1% and programs whose loops can be folded away. A batch of one-byte appends, for example, can lower to a single fill. Per-byte time measures throughput in that loop. The suite gives no single speed ratio for either language.

## Checks on the existing fast paths

* The [30-round run](confirm.csv) put Cinder 256-bit decimal parsing at 26.31 ns, Clang at 23.36 ns and Blood at 27.97 ns. Cinder improved 2.49% against armspill. Mixed hash lookups were within 0.1% on Cinder and 1% on Clang.
* [Single-class and alternating dispatch](repeat-15.csv) held at 2.52 and 2.94 ns on Cinder over 100 rounds. Clang took 2.33 and 2.52 ns. Neither receiver test has a matching Blood benchmark.
* The [short one-byte loop](byte.csv) changed by +1.23% on Cinder and +3.24% on Clang. The [four-million-byte loop](long-byte.csv) changed by +0.44% and −1.67% respectively. Both native backends sustained about 0.06 ns per byte versus 0.92 ns on Blood.
* Across [320 fresh launches](cold-positions.csv), Cinder went from 1.041 to 0.874 µs for the complete cold increment, a 20.86% paired improvement. The Clang median remained at 1.791 µs. A [1,152-round Cinder sweep](cold-all.csv) confirmed a 19.98% improvement over armspill and 17.43% over armfront.
* [Repeated batches](long-batches.csv) on Cinder changed by +0.78% for fresh values, −1.97% for borrowed values and −0.40% for a carry. The [resident fill test](resident.csv) put 64 bytes at 5.63 ns on Cinder and 3.39 ns on Clang, down 13.66% and 31.54%. At 4 KiB Cinder improved 6.41% and Clang improved 1.27%. The 400,000-byte cases moved less than 1%.
* In [120 longer controls](division.csv), Cinder's 16,384-by-16,352-bit division held at 3.389 ns, a +0.10% paired change from armspill and −21.49% against armfront. The 1,024-by-512-bit case improved 1.08% from armspill.

## Remaining changes

Four Clang slowdowns appeared in both the main run and the longer repeats.
The [confirmation](confirm.csv) and [rechecks](recheck.csv) put 128-bit
multiplication at +3.87%, 256-bit multiplication at +3.06%, 256-bit
subtraction at +4.27% and scan at +3.43%. The [Clang assembly comparison](clang-paths.csv)
found matching decoded instructions at different addresses for the multiply
wrappers, allocation helpers and scan routine. Placement remains a hypothesis.
The subtraction dispatcher itself changed too.

The general append and byte-sum results changed direction between runs on
Clang. The 30-round recheck showed +5.00% and +6.56% respectively, after
−2.20% and −2.97% in the main set. Byte sum took only 666 ns for the whole
timed region on recheck. Sieve also changed direction. The 30-round result
was −0.71% on Clang.

## Verification and scope

A clean build of the starting HEAD (`fb8e34cf`), the pre-change worktree and the final strict build all printed `VERIFIED stage 1 .ll == stage 2 .ll`. The focused checks covered 15 Cinder spec groups, 40 programs per native backend and 23 each under Ruby and the interpreter. Each native backend also matched Ruby on 2,824 complete arithmetic results and 53 sieve limits. The [allocator tests](../../../bits/tungsten-cinder/spec/call_allocation_spec.w) execute both sides of a call join and the guarded increment, including rejection without a partial store. Additional regressions exercise [carry and buffer reuse](../../../spec/numeric/bigint_add_carry_spec.w) and [short appends](../../../spec/compiler/short_literal_append_spec.w).

The comparison uses the archived worktree executables and the [same Blood binaries](binaries.csv), pinned to [82cf7eb](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff). New builds include a concurrent, separate change to scalar array operations in `core/runtime/arrays.w`. Other work ran on this host. The placement policy is M3 Max specific. Other CPUs were not timed.

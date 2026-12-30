# Short powers, decimal output, dispatch and word multiplication on Apple M3 Max

[Full measurements](MEASUREMENTS.md) · [Linked ARM64 instructions](ASSEMBLY.md) · [Compiler architecture comparison](ARCHITECTURE.md) · [Benchmark index](../README.md)

Both Tungsten backends had lower paired times than Blood on **144 of 144 comparable cases** in the main matrix. Cinder was faster than Clang on **32 of 146**. These counts describe this workload mix on this machine. There are many related integer sizes, and some loops reduce to a formula or one bulk write. The paired median across all cases changed by +0.06% for Cinder and −0.02% for Clang. The gains are concentrated in a few kernels.

## What improved

The arithmetic rows use all 92 paired samples from [confirmation](confirm.csv), [sensitivity](sensitive.csv) and [the final repeat](preservation.csv). Receiver rows use the [100-round repeat](repeat-15.csv). Times are median ns per operation. Changes are the median of the within-round differences divided by that round's previous time. Negative means faster. The last two columns compare Cinder with Clang using Clang as the denominator. Blood has no equivalent receiver tests.

| Operation | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
|---|---:|---:|---:|---:|---:|---:|---:|
| 256-bit fifth power | 108.65 | -31.25% | 94.636 | -22.51% | 207.65 | +23.44% | +14.00% |
| 1,024-bit decimal output | 409.85 | -4.49% | 352.33 | -2.36% | 700.05 | +19.08% | +16.07% |
| Alternating classes | 3.3604 | -1.96% | 2.9412 | +0.27% | — | +16.69% | +14.12% |
| Single class | 2.8875 | -3.76% | 2.7277 | -0.02% | — | +9.45% | +5.45% |
| 1,024 × 63 bits | 13.975 | -15.02% | 14.645 | +3.26% | 24.333 | +14.67% | -4.45% |
| 960-bit XOR | 9.6067 | -10.42% | 9.8203 | -9.52% | 18.639 | -2.01% | -3.18% |
| 256-bit left shift | 8.9266 | -5.54% | 7.2335 | -17.81% | 17.486 | +6.48% | +20.53% |
| 1,024-bit left shift | 11.023 | -6.08% | 10.13 | -20.91% | 24.342 | -8.03% | +8.25% |
| 4,096-bit left shift | 17.787 | +0.88% | 15.899 | -4.43% | 46.523 | +4.01% | +10.95% |
| 256-bit decimal input | 32.3 | -0.64% | 28.842 | +0.37% | 34.455 | +14.56% | +14.06% |

The fifth power benefited most from avoiding intermediate objects. On the single-word product, removing wrapper calls and passing a known length let Cinder catch Clang. The two dispatch results include argument conversion and the whole loop. The 20-round main test put the Cinder improvements at 9.51% with alternating classes and 6.06% with one class. The longer repeat shows smaller gains.

The [recovery test](recovery.csv) also compares directly with the working build from before the reported slowdowns. Against that earlier Cinder, 960-bit XOR took 4.34% less time and the two shifts took 10.02% and 3.97% less. Clang took 6.91%, 13.87% and 23.08% less respectively. Gains varied with system load. A faster shift on both backends can still leave a larger gap between them when Clang gains more.

The [cold test](cold-repeat.csv) measured 1.916 µs on each backend for 500,000 source increments. Both [8 KiB controls](buffer.csv) had zero median paired change on each backend. The [long fresh batch](long-batches.csv) took 8.50% more time on Clang, or about one additional nanosecond per batch. Cinder was within 0.3% on fresh batches. Borrowed and full-carry cases stayed within 2.2% on both. Each batch folds the counted loop. Treat times for other folded loops, especially `inline`, `callback`, `lcg` and `idiv`, as totals near the timer's resolution.

## Where performance still varies

* Both backends preserved the fast decimal input path to within 1% in the pooled sample. The 4,096-bit shift showed why a single timing run needs context. Cinder measured +0.15%, +19.91% and +0.19% across the three comparisons. Clang measured −1.73%, +16.31% and −6.99%. The middle run overlapped other work. The last one ran without any other benchmark driver I started. The machine was shared throughout.
* The 960-bit change does not help every width. Cinder was 3.62% slower at 1,088 bits. Clang was 2.41% slower at 256 bits and 4.54% slower at 1,024 bits. Clang's single-word multiplication improved 3.42% in the main comparison and lost 3.26% in the pooled sample.
* In the [final 32 rounds](preservation.csv), Clang took about 5% longer at all three square sizes. Cinder took 1.78%, 2.60% and 4.11% longer at 128, 256 and 65,536 bits. The 256-bit product cost 2.34% more on Cinder and 1.65% more on Clang. The previous fixed-width kernels are still present. I have no controlled placement result for those functions.
* Counts against Blood refer only to the 120 arithmetic and general cases, nine comparable control-flow cases and 15 literal cases in the main run. The repeats measure stability. Neither the test mix nor this single machine establishes a ranking across other programs, compilers or targets.

## Short one-byte appends

The [350-round comparison](combined-bytes.csv) used the same Blood executable and three releases of both Tungsten backends. At 400,000 appends, the compiler replaces the inner loop with one bulk fill. A time per append below one clock cycle is the elapsed time divided by the number of source writes.

| Form | Backend | Earlier ns | Previous ns | Current ns | Blood ns | Change from previous | Faster groups of seven |
|---|---|---:|---:|---:|---:|---:|---:|
| Single | Cinder | 0.07135 | 0.07245 | 0.07036 | 1.0804 | −2.21% | 28/50 |
| Single | Clang | 0.06854 | 0.07125 | 0.06979 | 1.0804 | −3.00% | 33/50 |
| Pair | Cinder | 0.07047 | 0.07229 | 0.07094 | 0.9217 | −0.33% | 25/50 |
| Pair | Clang | 0.07083 | 0.07161 | 0.07109 | 0.9217 | −1.58% | 23/50 |

The Clang single-byte result was also 1.30% faster than the earlier build in this rotation. The [20-round matrix](append.csv) put it 8.05% behind the previous version and the [80-round run](short.csv) put it 0.93% behind. The [four-million-byte run](long.csv) put it 1.03% behind. The larger rotation gives some evidence of a small gain on the short run. I would treat pairs as tied and would not predict a 3% gain for arbitrary workloads.

In the [resident-buffer control](resident.csv) I changed just the runtime fill shortcut, verified identical program IR, warmed the storage and timed repeated clears, fills and size reads. At 64 and 4,096 bytes Clang improved by 3.51% and 2.69%. It lost 0.90% at 400,000 bytes. Cinder slowed by 9.62%, 0.79% and 2.71% respectively. This extra test includes the method call to clear the buffer every time. It shows a cost on Cinder for the smallest repeated buffers. Both tests include any layout differences caused by linking a different runtime.

## What changed

* **Powers.** For a two- to sixteen-limb base raised to 3, 4 or 5, [the runtime](../../../core/runtime/bigint_rt.w) uses 768 bytes of bounded, disjoint stack storage for the square and fourth power. The actual intermediate lengths determine the next operation. Only the final product needs a BigInt object. A negative sign survives odd exponents.
* **Decimal output.** [Decimal conversion](../../../core/runtime/bigint_div_fft_gmp.w) borrows the thread's table of powers when the whole required prefix is present. The leading group scanner reads at most two initialized eight-byte words before the final three digits. A separate loop writes the remaining 19-digit groups. [Cinder](../../../bits/tungsten-cinder/lib/ll_a64.w) now considers the cost of rebuilding full-width high-multiply constants inserted by strength reduction.
* **Dispatch.** When the compiler proves a fixed, biased TLS site and a literal selector for a one-argument method, Cinder passes the argument in x1 and reads the cache directly from x28. The miss path restores the runtime ABI. Secondary loads use displacements when RCpc and RCpc-immo are available. Both keys, both arity checks, the target checks and the generic fallback remain. A nullable pointer, a variadic import or a specialized array reader cannot use this shortcut.
* **Word products.** The [positive single-word arm](../../../core/numeric/big_int.w) keeps the existing one- through eight-word paths. For wider operands on macOS ARM64, the caller passes the verified length to one worker which takes a hot slot and calls the limb kernel. This also covers irregular lengths. Signed and overlaid values keep their old handling.
* **XOR.** On the M3 Max the equal-positive path handles 9 through 16 limbs with eight limbs at each end. Only the newly allocated output can overlap itself. The leaf stores the header size. A high-word cancellation still goes through normalization. See the [linked instructions](ASSEMBLY.md) for why the header store matters on Clang.
* **Shifts.** [Lowering](../../../compiler/lib/lowering/ops.w) selects a specialized left shift for a typed BigInt and an integer literal from 1 through 63 only when the core operator is intact. The receiver may be an immediate at runtime. The pool miss has its own continuation. The hot path writes a disjoint carry before the body, and the existing M3 Max vector schedule remains in use.
* **Short appends.** [StringBuffer](../../../core/runtime/strings.w) recognizes an inline byte or an identical pair after validating the inputs. If there is space, including the terminator, it can fill directly without constructing a string view. The unsigned range check happens before doubling the count. Growth, unequal pairs and other representations retain their existing paths.

The differential tests also exposed a compiler bug. After inlining, a test method and a required BigInt wrapper target could have identical bodies. Keeping just the caller made a synthesized reference fail. [Deduplication](../../../compiler/lib/content_hash.w) and [reachability](../../../compiler/lib/core_reachability.w) now agree on which source identities the emitter requires. Ordinary identical functions can still merge.

## How much could placement explain?

The previous release is [armwrap](../armwrap/README.md). Its own earlier baseline is [armgaps](../armgaps/README.md). Replaying those working binaries reproduced a 4.04% Cinder slowdown on 960-bit XOR. The 256- and 1,024-bit shifts cost 1.97% and 2.09% more on Cinder and 1.86% and 2.15% more on Clang. Those are comparisons of saved working releases. Clean Git HEAD supplied the stage-identity baseline.

I relinked the previous Cinder IR eight times with a private copy of the Mach-O linker. Each of the shift and wide XOR bodies had a fixed 64-byte padding budget. I varied the amount before each body from 0 to 56 in steps of eight and put the remainder after it. The [symbol check](offsets.csv) verified all unrelated entry addresses stayed fixed across variants. Both relocated bodies retained the same decoded opcodes and operands after adjusting branch targets and excluding padding. The controls moved both functions together. Each workload exercises one of them.

| Previous Cinder operation | Fastest median | Slowest median | Spread relative to fastest |
|---|---:|---:|---:|
| 256-bit shift | 7.832 ns | 8.124 ns | 3.7% |
| 1,024-bit shift | 9.728 ns | 10.056 ns | 3.4% |
| 960-bit XOR | 9.135 ns | 9.257 ns | 1.3% |

The [24 measured rounds](positions.csv) each ran a million operations per executable. The order was shuffled with seed 1079 after a warm-up. The observed ranges are large enough to explain the earlier Cinder shift differences. They do not establish which factor caused those differences. Placement alone looked insufficient for XOR across these offsets. The release linker has no extra padding or address-specific rules from this experiment.

The two earlier Clang short-append callers had identical addresses and instruction listings. The helper moved exactly 64 bytes and its decoded instructions were unchanged. An [80-round replay](replay-byte.csv) gave −1.08% for the single byte and +1.64% for identical pairs. The earlier 5–6% losses did not consistently repeat. First writes into newly reserved storage are timed. Reservation, conversion to a string and checking bytes are outside the timer.

## Why changing a launch argument affected division

The [intermediate build](division-before.csv) took 234 ns on Clang for a 1,024-bit dividend and a 512-bit divisor. The paired baseline took 83 ns. I kept the executable and the four numerical inputs fixed and changed only the length of `argv[0]`. That was enough to switch between the two speeds. Text placement cannot explain a difference within that binary.

The [launch sweep](launch.csv) covered 1,024 lengths spaced 16 bytes apart across 16 KiB, shuffled with a fixed seed. Each observation timed 32,000 divisions. Each binary's slowest single sample and its two neighbors were repeated ten times across all six executables. The previous Clang binary took 254 ns at 84 bytes, flanked by 89 and 98 ns. In the intermediate one the slow spot moved to 100 bytes, at 254 ns between 92 and 96 ns. The Cinder peaks did not repeat. Lengths are specific to this launch environment.

The [linked code](ASSEMBLY.md#stack-arguments-during-division) put two pointers at an eight-byte offset from a 16-byte aligned stack pointer. A paired load or store there can straddle a page boundary. Every digit uses those arguments. This is a plausible mechanism. The experiment observed the instructions and timing, without sampling virtual addresses or a hardware counter for split accesses.

Passing one scratch pointer and deriving the address of its neighbor puts both stack arguments at an aligned address. In the final build the two earlier slow lengths took 100 and 101 ns. Its largest individual observation of 244 ns returned to 101 ns on repeat. This addresses the reproducible peaks in this test. It does not eliminate scheduling noise or guarantee that no other position is slow.

That choice has a cost. The [main comparison](results.csv) showed 92.7 ns on Clang, 12.1% slower than the previous ordinary path and 60% below the 234 ns of the affected intermediate build. Cinder took 86.9 ns, a 3.1% improvement. I also tried passing both pointers before the flag. Clang still paired a store at sp + 8 and the slow window persisted. The [longer test](digits.csv) rotates the remaining alternatives through every execution position.

In that 160-round repeat, ordinary 1,024-bit division was 3.24% slower on Clang and 0.43% faster on Cinder. At 4,096 bits it was within 0.6% of the previous version on both. Deriving the skip count and initial flag inside the worker saved 8.51% on Clang but cost Cinder 3.92% at 1,024 bits. Passing the scratch pointer in x2 lost 3.82% on Clang and gained 1.13% on Cinder. I kept the smaller source change with one pointer and the existing flag. It eliminates the observed repeated spike without introducing a backend-specific algorithm.

## Correctness checks

The clean checkout of `0643c505b7ff5b396b1c67046a891fd4c69d2b43`, the starting working tree and the final strict release build all printed `VERIFIED stage 1 .ll == stage 2 .ll`. The timing baseline is the previous working release, which already included local changes. The runtime contract checker verified 441 declarations and 1,567 foreign targets.

* 28 focused release specs passed with Cinder and with Clang. Twelve portable specs also passed on the interpreter and Ruby. The new tests include [short powers, word products and shift boundaries](../../../spec/numeric/bigint_power_word_spec.w), [overlap and cancellation](../../../spec/numeric/bigint_wide_xor_spec.w), [decimal groups](../../../spec/compiler/decimal_groups_spec.w), [buffer growth and prefixes](../../../spec/compiler/short_literal_append_spec.w) and [source identity during deduplication](../../../spec/compiler/content_hash_value_encoding_spec.w).
* Seven ARM64 suites passed, covering tail calls, [dispatch and reciprocal promotion](../../../bits/tungsten-cinder/spec/arm_dispatch_spec.w), encodings, scalar rewrites, loop alignment, saved registers and return edges. Sixteen focused examples from the larger Cinder spec also passed on the changed emitter.
* Each backend matched Ruby on [760 products, quotients and powers](../armgaps/check.rb), [864 squares, shifts and XORs](../limbpaths/check.rb), [816 more XORs and 53 sieve limits](../oddwidths/check.rb) and [384 M3 Max XORs](../smallwords/check.rb). The checks also covered [byte reductions and ownership](../byteshift/check.rb), counted increments, guarded releases and the selected native paths. The [new IR check](check.rb) verifies the literal shift boundary and fused byte pair on each backend.
* The [division spec](../../../spec/numeric/bigint_divmod_spec.w) and [additional quotient check](quotients.rb) cover carries, exact division, neighboring dividends and both sides of the thread-local scratch limit. Each backend matched 380 additional full quotients and the timed-loop checksum.
* The [reopened shift probe](shift_reopen.w) checks the call in the emitted IR. Both backends correctly avoided the new specialization. A separate, pre-existing difference remains. With a typed redefinition, all engines gave the usual arithmetic result for infix `x << 13`. Explicit `x.<<(13)` returned 7004 on native code and the Tungsten interpreter, and the arithmetic result on Ruby. The clean HEAD build and its interpreters gave the same respective results. This change does not revise language dispatch rules.
* These are focused checks. The root suite and timing runs on other processors were outside this run.

## Reproduction

Use the [release setup](../armgaps/README.md#reproduction), [arithmetic driver](../run.rb) and [source generator](../build.rb) with separate release directories. This host ran macOS 27.3.1 on an Apple M3 Max with Homebrew Clang 23.1.7. Set `BASELINE` and `DISPATCH_BASELINE` to the earlier directory in each pair and `BASELINE_LLVM=1`. Keep each target's LLVM IR in its own directory using `TUNGSTEN_LL_DIR`, and set `CINDER_SYMBOL_MAP` when linking Cinder. All eight Blood programs match the previous binaries byte for byte. The [source revision](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff) is pinned. See [hashes](binaries.csv) for the exact programs and IR.

* Use `RUNS=10 MS=12` for the 120-case suite. The [flow](../dispatch/flow.rb) and [literal](../dispatch/append.rb) drivers run 20 measured rounds with the paired baseline. Use `--pairs` and `--alternating` separately. Each driver validates the answers before reporting times.
* For the focused arithmetic runs extend the matrix with `[960, 1088].map { |n| make_case("xor", n, n) }`. Use the case labels in each CSV as an anchored `FILTER`. The pairs of `RUNS` and `MS` are 16 and 12 for replay, 30 and 16 for recovery, 20 and 15 for confirmation, 40 and 18 for sensitivity, and 32 and 14 for the preservation repeat. Byte sums, buffer sums and folded loops use 100 rounds and 12 ms as the calibration target. The fixed workloads keep their original counts.
* For the switch controls use `CASE_SHIFT=4` and `CASE_SHIFT=25`. For the default shift repeat the two receiver cases, sparse switch, inline and callback five times, numbering rounds consecutively. For literals use four runs of the three modes at the normal size and two runs with `--long-byte`. The two historical byte comparisons restrict the width to one, running single and paired forms four times for replay and five for recovery.
* [Cold increments](../armwrap/cold.rb) run in fresh processes for 200 and 400 rounds. [Increment batches](../addloops/batches.rb) each represent 500,000 source increments. Repeat five sets of 20 rounds. The longer batch run uses 8,192 repetitions for all three seed patterns.
* [variants.rb](variants.rb) takes the previous, fixed-width, inlined and outlined directories, in order. It rotates each arithmetic executable through each position three times. [bytes.rb](bytes.rb) takes the earlier, previous and current directories. These checks need the saved builds to reproduce historical comparisons. The final kernel stores the length in the vector leaf and splits the shift refill path. The fixed, inline and outlined columns describe intermediate builds only.
* Run `ruby benchmarks/blood/armnext/check.rb CINDER_IR_DIR CLANG_IR_DIR` on the release IR for the power-word and short-append specs and [the reopen probe](shift_reopen.w). Run `ruby benchmarks/blood/armnext/summary.rb` directly on the checked-in CSVs to verify sample counts, checksums and rotations and regenerate [the measurement tables](MEASUREMENTS.md).
* [launch.rb](launch.rb) takes the previous, intermediate and final directories. Each must contain the arithmetic executables `w` and `llvm`. The final arithmetic binaries in the launch experiment were checked byte for byte against the release run. [quotients.rb](quotients.rb) takes only the final directory.
* [division.rb](division.rb) takes the previous, eight-argument, pointer-in-register and final directories in that order. It compares two dividend sizes with a divisor half as wide, using 20 groups of eight rotations and a fixed length for `argv[0]`.
* For the [resident buffer](resident.w), compile the same input twice per backend with the final compiler. Revert only the inline byte and identical-pair branch of `w_strbuf_try_fill` in a private copy of the runtime for the before condition. Keep `resident.ll` and the program named `measure` under `before/{cinder,clang}` and `after/{cinder,clang}`. [resident.rb](resident.rb) takes that directory and a batch number from 0 to 4. Concatenate the five runs retaining only the first header. Each has a warm-up and ten groups of four rotations.

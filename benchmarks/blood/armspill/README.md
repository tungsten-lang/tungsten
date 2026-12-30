# Cinder register allocation, BigInt division and task scheduling

[All timings](MEASUREMENTS.md) · [Linked ARM64 instructions](ASSEMBLY.md) · [Cinder gaps](GAPS.md) · [Reproduction](REPRODUCE.md)

**The 16,384-by-16,352-bit division regression is fixed on this Apple M3 Max.** In [120 balanced rounds](division.csv) of three million operations each, Cinder dropped from 4.341 to 3.392 ns, a 21.89% paired improvement. It won all 120 comparisons against each of [armfront](../armfront/README.md) and the earlier [armmir](../armmir/README.md) release. The latter took 4.285 ns. A 1,024-by-512-bit control improved 1.05% against armfront. The half-width 16,384-by-8,192-bit division uses a different algorithm and changed by less than 1% in the main run.

## Register allocation and spills

For large functions the [Cinder allocator](../../../bits/tungsten-cinder/lib/ll_parser.w) now records which reusable slots are occupied in each basic block. A backwards walk from a value's uses collects conflicts up to its definition, including phi inputs on incoming edges. Loop values go first, then the remaining eligible values. The same register candidate can cover disjoint branches even outside a loop.

The pass tracks 32 shared integer slots and 32 floating-point slots. These are candidates for subsequent register promotion. It budgets 32 predecessor visits per block plus 32 per value. A full bank, an incomplete walk or missing predecessor leaves a private slot. The optimization is disabled for functions that can return twice.

The linked arithmetic driver has **43.1% fewer stack accesses** and the general driver has **91.7% fewer**. These are static counts. In the arithmetic driver Cinder still emits 1,307 stack accesses to Clang's 192. Moves increased from 1,205 to 1,412 as more values stayed in registers. The [instruction comparison](ASSEMBLY.md) shows why reducing copies at calls and joins is still worth investigating.

## Division and fast paths

The [macOS ARM64 kernel](../../../core/numeric/big_int/limb_kernels.w) handles equal limb counts. It checks a leading-word estimate, resolves up to four corrections with conditional selects and sends ambiguous answers and small leading words to the exact divider. The portable path is unchanged.

| [30 paired rounds](confirm.csv) | Cinder | Change | Clang | Change | Blood |
|---|---:|---:|---:|---:|---:|
| Divide 1,024 by 992 bits | 3.40 ns | −22.16% | 3.15 ns | −16.58% | 31.27 ns |
| Divide 4,096 by 4,064 bits | 3.39 ns | −13.42% | 3.16 ns | −6.23% | 84.03 ns |
| Divide 16,384 by 16,352 bits | 3.40 ns | −25.23% | 3.19 ns | −13.76% | 306.93 ns |
| Parse 256 bits | 26.57 ns | −0.32% | 23.20 ns | +0.26% | 27.65 ns |
| Two million mixed hash lookups | 2.50 ms | −0.57% | 2.80 ms | −0.08% | 3.59 ms |

The shared Blood driver limits the number of large operands per sample to keep allocations manageable. That makes the 120-round Cinder check more informative about small differences. With [48 new operand groups at each of four widths](prefixes.csv), the Cinder improvement ranged from 11.16% to 14.19% and the Clang improvement from 9.55% to 10.61%.

* In [100 rounds](repeat-15.csv), Cinder took 2.52 ns on a single receiver and 2.93 ns on alternating receivers. The changes were 0.00% and +0.08%. Clang took 2.34 and 2.52 ns. The 15-bit sparse switch stayed within 0.3% of the previous release on each backend.
* Single-byte literal appends still use bulk fill. On Cinder the [first 100 rounds](byte.csv) moved +2.60% and [another 100](byte-repeat.csv) moved −1.08%. The latter measured 0.057 ns per logical byte on each Tungsten backend and 0.921 ns on Blood. The [longer run](long-byte.csv) and [repeat](long-repeat.csv) also changed sign.
* Cinder's [repeated increment batches](long-batches.csv) moved −3.61% for fresh values, +0.86% for borrowed values and +0.74% for carries. The [320 fresh launches](cold-positions.csv) put the whole cold increment at 1.083 µs versus 1.000 µs previously, +4.07% paired. The compiler collapses the loop into a counted operation.

### Remaining costs and layout controls

**Cinder 1,024-bit addition** was 3.72% slower in the confirmation run and 3.17% slower in [another 30 rounds](rechecks.csv). In [48 paired layout trials](add-placement.csv) the prior release took 8.41 ns and the current release took 8.70 ns. Restoring the first prototype's correction loop to the current IR measured 8.73 ns. Changing only the linker's page-fit limit brought addition back to 8.42–8.45 ns. The difference is sensitive to placement. The alternative layouts made [cold increment](placement.csv) worse, from 1.04 µs to 1.21 or 1.79 µs with 500,000 requested increments. The larger limit also worsened zero-trip launches. The existing CPU-specific layout policy stays in place.

**Clang 64-byte resident fills** took 5.04 ns including clear and size versus 4.76 ns previously, +5.91% over [120 rounds](resident.csv) and +5.89% in the [repeat](resident-repeat.csv). The linked measure and fill functions retain their 238 and 361 instructions. One immediate in the driver and five call targets in the fill helper differed after normalizing named branches. This leaves layout as a possibility. The 4 KiB and 400,000-byte Clang fills did not show that loss. Cinder's 4 KiB result changed sign across runs.

## DNS, task migration and replay

The [resolver](../../../core/runtime/net_tls_zstd.w) now sends native task lookups to a shared FIFO with at most four lazily started threads and 64 admitted requests including work in progress. Extra callers yield. The job owns copies of its inputs. Closing a pipe signals completion even when it beats registration. An atomic handoff assigns responsibility for a late result after a TCP timeout. Numeric socket addresses and callers outside tasks keep the synchronous path. Resource setup failures can still fall back to synchronous resolution. A deadline releases the TCP caller while an in-flight system lookup may continue. Darwin DNS-SD checks its own timeout. These changes cover name resolution, with no general filesystem pool.

In a [controlled test](resolver.csv) with 16 queued lookups each sleeping 20 ms and failing, an unrelated task started after 391 ms on the earlier Cinder runtime and 117 µs on the new runtime. On Clang the same change was 388 ms to 99 µs. With a 3 ms TCP budget, the median last response was 3.44 ms on Cinder and 3.35 ms on Clang. A final wave checked recovery. The injected delay measures scheduler progress independently of external DNS.

The [emitter](../../../compiler/lib/emitter/runtime_instructions.w) now resolves the current worker for compiler-generated dispatch caches and reusable slots in modules that start the scheduler or spawn tasks. It includes that choice in the function cache key. [Cinder LTO](../../../bits/tungsten-cinder/lib/lto.w) also avoids importing the worker-local runtime recycler in such modules. The [old binaries](ASSEMBLY.md#worker-local-addresses-across-an-indirect-yield) kept a base address across a yielding indirect call. The fix adds helper calls to task-capable modules, including some functions that never suspend. Arbitrary native FFI code must still respect its own TLS lifetime.

The [scheduler](../../../core/runtime/sched.w) has private cooperative test hooks. A seed selects runnable tasks, an idle executor advances logical time to a deadline, and an eight-entry ring records readiness or expiration. Seed zero restores FIFO scheduling. [Replay tests](../../../spec/core/scheduler_replay_spec.w) exercise a peer closing a pipe while parked, expiration, descriptor reuse, readiness at the deadline and cancellation of a pending timeout. Replay controls one executor and controlled descriptors. It cannot reproduce every kernel or work-stealing race.

## Coverage and limits

These are release builds on one Apple M3 Max with Homebrew Clang 23.1.8. [Executable hashes](binaries.csv) include the same [Blood revision](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff) as the prior run. Percentages are medians of changes within paired rounds. The machine also ran other work. Some microbenchmarks are folded by the compiler or last only a few timer ticks.

Cinder was faster than Clang on 32 main cases, tied on one and slower on 113. Both Tungsten backends had a lower paired median than Blood in all 144 comparable cases. Two dispatch cases have no Blood counterpart. Against their own previous binaries, Cinder was faster in 66 cases, tied in two and slower in 78. Clang was faster in 78, tied in one and slower in 67. These counts include sub-percent differences and apply only to this suite.

The clean starting checkout, pre-change worktree and final strict build all printed `VERIFIED stage 1 .ll == stage 2 .ll`. The focused checks covered 38 programs per native backend, 22 each under Ruby and the interpreter, 12 Cinder compiler spec groups, scheduler and socket probes, and the compiler cache and dispatch-order scripts. Each native backend matched Ruby on 2,824 arithmetic cases, 53 sieve limits and [2,100 additional complete quotients](check_division.rb), including 159 four-correction inputs. In 50 additional runs per backend, the worker probe observed 222 changes of worker on Cinder and 213 on Clang. All runs passed. The [IR test](../../../scripts/test-worker-cache.rb) checks the safety boundary even when the scheduler produces no steals.

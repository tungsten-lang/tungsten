# Polymorphic calls, literal appends and BigInt arithmetic

[All 145 cases and repeats](MEASUREMENTS.md) · [LLVM IR, assembly and instruction words](code.md) · [Previous measurements](../specialize/README.md)

On the M3 Max, alternating two receiver classes at one call site now costs
3.49 ns with either backend. Cinder's single-class median rose by 0.034 ns
and Clang's stayed flat. Cinder also sped up short appends when each write
still had to check capacity. A loop that only repeats the same literal into
reserved space can fill the entire range at once.

## Calls and control flow

Times are median nanoseconds per dependent transition over 20 rounds.
Gain is the median within-round speedup for each backend.

| Operation | Cinder before → now | Gain | Clang before → now | Gain | Blood |
|---|---:|---:|---:|---:|---:|
| One receiver class | 3.065 → 3.099 | 0.99× | 2.788 → 2.786 | 1.00× | — |
| Alternating classes | 9.075 → 3.490 | 2.60× | 6.015 → 3.494 | 1.72× | — |
| Same arithmetic with a branch | 1.669 → 1.673 | 1.00× | 1.672 → 1.667 | 1.00× | 1.675 |
| Known callback | 1.116 → 1.117 | 1.00× | 1.115 → 1.115 | 1.00× | 1.112 |
| Captured integer | 1.399 → 1.392 | 1.00× | 1.393 → 1.389 | 1.00× | 1.393 |
| Sparse switch | 2.755 → 2.760 | 1.00× | 2.749 → 2.772 | 1.00× | 1.457 |

The [receiver loop](../dispatch/flow.w#L29) has one dynamic send. Blood has
no equivalent dynamic receiver test in this harness. The explicit branch
is a separate control on all three builds.

* The [emitter](../../../compiler/lib/emitter/artifact.w#L134) allocates a
  two-way thread-local cache for ordinary scalar sends with zero through
  three arguments. Specialized builtins and higher arities keep a single
  slot. The primary call returns directly to the next instruction.
  Cinder delays loading a constant method name until a miss for sends with
  one to three arguments. Alternating classes use distinct indirect calls,
  so the predictor can learn one target at each. A miss still reaches
  the runtime. The [old entry points](../../../runtime/runtime.h#L1541)
  remain valid for callers with only one slot.
* The emitter assigns physical indices after reachability pruning, records
  both source locations and includes the assigned layout in the function
  cache. In the flow binary, 344 two-way sites plus 758 single slots use
  1,446 slots, down from 3,416. That cuts the array from 81,984 to 34,704
  bytes per thread. The savings depend on how much code pruning removes.
* [Cinder](../../../bits/tungsten-cinder/lib/ll_a64.w#L413) ranks costly
  constants by loop weight after assigning live values. It uses at most
  three spare callee-saved registers and leaves directly encodable
  arithmetic immediates alone. The callback's loop dropped from nine
  instructions to five. The masked multiply-add still depends on the
  previous iteration. The timing stayed flat, and Blood still leads the
  sparse switch.

## Short literal appends

Each row measures 400,000 logical appends into reserved storage. Times are
nanoseconds per append. The first two rows measure **bulk throughput**.
The other rows use two appends per loop iteration to keep the individual
size checks and stores in the generated code.

| Operation | Cinder before → now | Gain | Clang before → now | Gain | Blood |
|---|---:|---:|---:|---:|---:|
| Repeated one-byte fill | 2.290 → 0.058 | 39.32× | 2.015 → 0.060 | 33.23× | 0.931 |
| Repeated five-byte fill | 2.536 → 0.316 | 8.16× | 2.245 → 0.309 | 7.39× | 1.139 |
| Individual one-byte writes | 2.200 → 0.875 | 3.01× | 2.024 → 2.023 | 1.00× | 0.790 |
| Individual five-byte writes | 2.415 → 0.888 | 2.76× | 2.231 → 2.243 | 0.99× | 1.128 |
| Individual six-byte writes | 2.601 → 1.633 | 1.59× | 9.312 → 9.322 | 0.99× | 1.173 |
| Individual ten-byte writes | 2.739 → 1.510 | 1.81× | 6.835 → 6.894 | 0.98× | 1.418 |

The [loop optimization](../../../compiler/lib/lowering/control_flow.w#L487)
requires a typed buffer, an unchanged core operation, a literal, a unit
step and no other work in the loop. The [runtime](../../../core/runtime/strings.w#L2026)
checks space for all bytes including the terminator before writing. A
one-byte fill uses `memset`. Longer patterns grow by doubling the initialized
prefix. Zero trips, insufficient capacity and invalid ranges go through
the original loop.

[Cinder's individual writes](../../../bits/tungsten-cinder/lib/ll_a64.w#L3306)
support immediate literals through five bytes even without a static slab.
They load size separately from capacity, update size early, then store
exactly the payload and terminator. Growth keeps the original call.
Tungsten maintains a trailing NUL and text flags. Blood uses a byte builder.
The short samples varied substantially. Five-byte Cinder writes ranged
from 0.74 to 2.99 ns and beat the previous build in all 20 rounds.
Blood led at one and six bytes. Cinder led at five bytes in this run.

## BigInt recovery

The [previous results](../specialize/README.md#arithmetic-controls) identified
three losses. I first reproduced them against the saved earlier programs.
In [15 paired rounds](before.csv), the starting build was about 5% slower
on Cinder's 1,024 by 512 remainder and 3–4% slower on Clang's 256- and
1,024-bit subtraction. The final [repeat](recheck.csv) compares with that
starting build. All times in this section are nanoseconds per operation.

| Work | Cinder before → now | Gain | Clang before → now | Gain | Blood |
|---|---:|---:|---:|---:|---:|
| Remainder 1,024 by 512 | 109.337 → 80.230 | 1.362× | 92.633 → 74.041 | 1.250× | 152.567 |
| Remainder 4,096 by 4,064 | 32.860 → 32.736 | 1.005× | 29.709 → 29.485 | 1.010× | 82.383 |
| Subtract 256 | 8.927 → 8.626 | 1.039× | 8.405 → 7.604 | 1.106× | 12.869 |
| Subtract 1,024 | 10.596 → 10.549 | 1.001× | 9.237 → 8.392 | 1.103× | 20.327 |
| Add 256 | 7.813 → 7.503 | 1.041× | 6.980 → 6.742 | 1.040× | 14.789 |
| Add 1,024 | 8.396 → 8.490 | 0.990× | 7.886 → 7.833 | 1.005× | 20.230 |
| Multiply 128 | 16.441 → 16.476 | 1.000× | 11.226 → 11.335 | 0.991× | 16.424 |
| Fifth power 256 | 144.505 → 144.798 | 0.996× | 111.523 → 113.159 | 0.978× | 162.878 |

The [direct recovery check](recovery.csv) uses the older, pre-regression
binaries on the left. It avoids comparing absolute times across runs.

| Work | Cinder before → now | Gain | Clang before → now | Gain | Blood |
|---|---:|---:|---:|---:|---:|
| Remainder 1,024 by 512 | 106.043 → 79.250 | 1.335× | 91.020 → 73.182 | 1.254× | 154.083 |
| Subtract 256 | 9.275 → 8.665 | 1.063× | 8.114 → 7.560 | 1.076× | 12.886 |
| Subtract 1,024 | 10.848 → 10.584 | 1.028× | 8.950 → 8.449 | 1.059× | 20.161 |

[Repeated remainder](../../../core/runtime/bigint_div_fft_gmp.w#L3209)
initializes the first row of the high product directly, then accumulates
each row into initialized words and writes the carry exactly once. It
also reuses an existing reservation and skips parallel recursion bookkeeping
for small products. At 4,096 by 2,048 bits the improvement was 1.07× on
Cinder and 1.12× on Clang. These tests reuse a divisor. They do not
establish an equivalent gain for one-off divisions.

[Equal-width subtraction](../../../core/numeric/big_int/limb_kernels.w#L1126)
publishes a signed size directly when the top limb is nonzero. Cancellation
still trims and can demote. The fixed ARM64 kernels inline into the caller.
The first inlining experiment made Cinder spill and reload eight preserved
registers. The [assembly validator](../../../bits/tungsten-cinder/lib/ll_a64.w#L5012)
now recognizes when a straight-line kernel can use the staged argument
registers and return in `x0`. The same check lets the four- and eight-limb
addition kernels inline. This addressed a 256-bit addition slowdown found
in an intermediate build.

## Other controls

The following 15-round medians are milliseconds for the whole workload.
The growing append starts at capacity 64 and appends ten bytes two million
times. It exercises the capacity fallback.

| Work | Cinder before → now | Gain | Clang before → now | Gain | Blood |
|---|---:|---:|---:|---:|---:|
| Growing append | 5.439 → 4.564 | 1.180× | 13.977 → 14.058 | 0.994× | 2.807 |
| Mixed lookup, 2M | 2.497 → 2.489 | 1.000× | 2.792 → 2.796 | 1.001× | 3.559 |
| Sieve, 4M | 8.593 → 8.575 | 1.000× | 7.053 → 7.022 | 1.004× | 7.000 |
| Dot product, 5,000 passes | 6.291 → 6.286 | 0.999× | 15.878 → 15.910 | 0.998× | 15.873 |
| Gather | 12.946 → 12.905 | 1.007× | 13.969 → 13.919 | 1.001× | 16.860 |
| Update | 8.919 → 8.906 | 1.003× | 9.527 → 9.433 | 1.004× | 11.571 |
| Scan | 7.862 → 7.872 | 0.995× | 7.829 → 7.917 | 0.991× | 7.861 |

The 256-bit XOR timings varied between runs. In a separate
[45-round repeat](xor.csv), Cinder went from 9.81 to 9.80 ns
(1.001×, 25 wins) and Clang went from 12.85 to 12.47 ns
(1.057×, 27 wins). Blood took 12.57 ns. Clang's XOR entry
point and two helpers had the same instructions after accounting for
branch addresses.

Some controls moved in the other direction. In the ten-round matrix,
these cases had a paired gain below 0.97 on at least one backend. The
fifth power also appears in the separate 15-round repeat above. These
measurements alone cannot distinguish a layout effect from changes to the
executed instructions or system load. Times below are ns per operation.

| Work | Cinder before → now | Gain | Clang before → now | Gain | Blood |
|---|---:|---:|---:|---:|---:|
| Multiply 1,024 by 256 | 48.920 → 50.066 | 0.959× | 43.472 → 43.675 | 1.000× | 62.265 |
| Multiply 32,768 | 21826.528 → 22119.735 | 0.964× | 21425.851 → 21747.815 | 0.985× | 65292.087 |
| Read 4,096 | 1.590 → 1.640 | 0.965× | 1.120 → 1.120 | 1.005× | 0.652 |
| Fifth power 256 | 145.570 → 144.499 | 1.006× | 112.613 → 115.498 | 0.961× | 163.207 |

## Verification

The clean checkout at `82cca4d03`, the starting working tree and the
final strict build all printed `VERIFIED stage 1 .ll == stage 2 .ll`.
The [dispatch](../../../spec/compiler/polymorphic_inline_cache_spec.w),
[literal append](../../../spec/compiler/short_literal_append_spec.w) and
[loop constant](../../../spec/compiler/loop_constant_spec.w) cases passed
on Cinder, Clang, the tree walker and Ruby. Both native debug builds ran
the dispatch test. Both native release builds also passed the
[borrow and carry](../../../spec/compiler/bigint_addsub_edges_spec.w)
and [reciprocal reuse](../../../spec/compiler/reciprocal_reuse_spec.w) cases.
The compiler checks exercise empty and non-ASCII literals, exact capacity,
growth, negative and zero trip counts, non-unit steps, intervening reads,
a live value across inline assembly, arities zero through three, inheritance,
optional arguments and more classes than inline slots.

All 174 [Cinder checks](../../../bits/tungsten-cinder/spec/cinder_spec.w)
passed, as did the [assembly constraints](../../../bits/tungsten-cinder/spec/asm_leaf_spec.w),
11 additional compiler fixtures, the [WIRE checks](../../../scripts/test-typed-raw-wire.sh)
and the [cache layout checks](../../../scripts/test-source-argc1-exact-ivar.sh).
Ruby now treats compile-only directives like the tree walker and parses
an array after a dedented definition as a separate statement.

Three other assertions failed on both the clean checkout and the working
tree. They concern removal of dead strings in `strip_stacktrace_metadata_spec.w`,
the expected integer-plus-string error in `string_ops_and_register_dispatch_spec.w`
and the AST shape of postfix `rescue` in `implementations/ruby/spec/parser_spec.rb`.
The Ruby parser run used installed RSpec because the locked gem set was
unavailable. It passed 228 of 229 examples, including the new one.

## Method and reproduction

This is one Apple M3 Max running macOS 27.3.1 with LLVM 23.1.7 and
[Blood 0.0.22](https://github.com/anomalyco/blood/tree/0d07ddcf89721ce27cff19f8a346029fc0f28937).
Clang and Cinder compiled the same Tungsten sources in release mode. Blood
used release, optimization level 3 and full LTO. Other work was running on
the host. Small differences are particularly sensitive to noise and code
layout. Each comparison rotates execution order and interleaves the starting
and final binaries. The [flow driver](../dispatch/flow.rb) checks complete
states for two million transitions. [Literal tests](../dispatch/append.rb)
check length and sampled bytes. The [integer driver](../run.rb) checks all
four exact results against Ruby before checking the timed checksum.

The starting point includes the previous working tree's optimizations.
For a paired comparison, build on that tree using the same drivers, including
the new `--pairs` option. Save `build/blood/{w,llvm}` and
`build/blood/{flow,append,pairs}/{cinder,clang}` under `BASELINE`, retaining
the subdirectories. `EARLIER` holds the executables from before the
[previous specialization work](../specialize/README.md). Run the recovery
command on the starting tree as well for `before.csv`. For a comparison
of current backends alone, omit all baseline variables and historical runs.

Follow the [Blood setup](../README.md#reproduce). Run from the repository
root with absolute baseline paths. The summary script expects paired data.

```bash
bin/tungsten build --strict --release --no-bits
bench=benchmarks/blood
out="$bench/pic"
export TUNGSTEN_INCREMENTAL=0
ruby "$bench/dispatch/flow.rb" --build-only
ruby "$bench/dispatch/append.rb" --build-only
ruby "$bench/dispatch/append.rb" --pairs --build-only
ruby "$bench/build.rb" w llvm blood fma

export DISPATCH_BASELINE="$BASELINE" BASELINE_LLVM=1
ruby "$bench/dispatch/flow.rb" --run-only > "$out/flow.csv"
ruby "$bench/dispatch/append.rb" --run-only > "$out/append.csv"
ruby "$bench/dispatch/append.rb" --pairs --run-only > "$out/pairs.csv"
RUNS=10 MS=12 ruby "$bench/run.rb" > "$out/results.csv"
FILTER='^(rem-1024-512|rem-4096-4064|mul-65536-65536|pow5-256-256|mul-128-128|add-256-256|add-1024-1024|sub-256-256|sub-1024-1024|sieve|dot|map|update|gather|scan|append)$' \
  RUNS=15 MS=20 ruby "$bench/run.rb" > "$out/recheck.csv"
FILTER='^(rem-1024-512|div-1024-512|sub-256-256|sub-1024-1024|sub-4096-4096|mul-128-128)$' \
  BASELINE="$EARLIER" RUNS=15 MS=20 ruby "$bench/run.rb" > "$out/recovery.csv"
FILTER='^xor-256-256$' RUNS=45 MS=24 ruby "$bench/run.rb" > "$out/xor.csv"
ruby "$out/summary.rb" > "$out/MEASUREMENTS.md"
```

# Small products, sparse switches and storage lifetimes

[All paired results](MEASUREMENTS.md) · [Original questions](../clang6/UPSTREAM.md) · [Blood source tested](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff)

**The two Cinder multiply regressions and the low-bit Clang switch loss
are resolved on this machine.** In the [full comparison](MEASUREMENTS.md),
Cinder beat Blood by more than 5% in 129 of 144 comparable cases, and
Tungsten through Clang did so in 126. Blood had no lead over 5% against
either backend. This suite has 99 correlated integer cases. Among the
45 remaining cases the counts are 32 for Cinder and 27 for Clang.
The 5% band groups close results. It does not measure statistical significance.

## Small products

Both Cinder regressions reproduced in a [15-round comparison](before-products.csv)
with the binaries from before the [previous pass](../clang6/README.md).
The median within-round increases were 6.05% at 128 bits and 4.57% at
256 bits. The fix beat both baselines in every focused round on both
backends. Times below are median nanoseconds per product from [30 rounds](products.csv).
Percentages use paired times, so they can differ from ratios of the medians.

| Equal width | Cinder before → after | Time change | Clang before → after | Time change | Blood |
|---|---:|---:|---:|---:|---:|
| 128 bits | 14.89 → 8.38 | −43.7% | 10.57 → 7.31 | −31.2% | 15.68 |
| 256 bits | 17.64 → 12.41 | −29.5% | 13.21 → 11.16 | −16.1% | 26.00 |

The [BigInt dispatcher](../../../core/numeric/big_int.w#L434) sent distinct
two- and four-limb factors through the general schoolbook function. In
the previous Cinder binary this entered a large stack frame, saved registers,
called a general allocator and sealed a variable-length result. The existing
fixed kernels already know the capacity and the only two possible result
lengths. The dispatcher now checks for equal **signed** limb counts after
handling identity. Two negative operands work too, since the kernels
read magnitudes and the product is positive. Different signs and widths
keep the general path. This selection applies to the measured M3 Max profile.

An earlier trial checked sign bits separately. Its multiply times were
lower, but three Clang divisions slowed by 19–25%. The equal-width division
code moved in the linked image. The same instructions in a different
location do not establish which hardware effect caused the change. Reusing
the signed lengths avoided the additional checks and the measured loss.
In [20 rounds against a rebuild of the starting sources](isolated.csv), the
three division cases changed by at most 0.54% on either backend. The
[comparison to the older build](recovery.csv) still shows Cinder product
time down 40.2% and 26.0%.

## Sparse switches

The [low-bit test](before-low.csv) exposed a loss to Blood for the Clang
backend. Here are median nanoseconds per selection for two million
dependent transitions, with four seeds and 20 paired rounds per window.

| First bit | Cinder before → after | Clang before → after | Blood |
|---|---:|---:|---:|
| [4](flow-4.csv) | 1.102 → 1.112 | 1.446 → 1.103 | 1.262 |
| [15](flow.csv) | 1.167 → 1.166 | 1.285 → 1.112 | 1.414 |
| [25](flow-25.csv) | 1.408 → 1.380 | 1.288 → 1.263 | 3.221 |

Clang emitted `lsr` and `tbnz` for the membership check, then a bounds
test and a dependent `ldrh` from a lookup table. Disabling jump tables for
the whole function also affected dense cases. Instead, [the screened
switch](../../../compiler/lib/lowering/control_flow.w#L2554) multiplies
the full key and the case constants by five on the hit edge. LLVM emits
one shifted add (`add x11, x11, x11, lsl #2`) followed by comparisons.
Odd multiplication is one-to-one modulo 2⁶⁴. A key sharing the low six
bits of a case still has to match in all 64 bits. This is specific to
AArch64 LLVM lowering. ARM64 Cinder retains its own instruction selection.

## Parsing, receiver dispatch and appends

* Across [30 paired rounds](MEASUREMENTS.md#pooled-controls), the
  median time changes at 256 and 1,024 bits were between −0.69% and
  +0.23% on either backend.
* In [20 rounds](flow.csv) single-class dispatch changed by −0.22% on
  Cinder and −0.06% through Clang. Alternating receivers changed by
  +0.18% and −11.80% respectively. Blood has no equivalent receiver test
  in this suite, so neither case contributes to its win counts.
* Over 80 rounds per workload and length, all paired changes for single,
  adjacent and alternating one-byte writes stayed within 3.3%. For
  a single repeated byte at 400,000 writes the changes were +1.98%
  and −1.10%, and at four million writes +1.05% and −1.58%.

## Three experiments from Blood

* **Scratch reuse.** [The WIRE builder](../../../compiler/lib/wire.w#L1018)
  reserves the largest of the buffers whose last use precedes any possible
  later write. Period decoding consumes its scratch on a straight-line fast
  path. A capturing constructor copies its addresses synchronously. An
  iterator can hold those addresses across a call and keeps a private buffer.
  [Linked Clang frames](frames.csv) for one, two and eight four-word loops
  went from 112, 160 and 352 bytes to 112, 128 and 128 bytes. Scratch
  alone went from 32, 64 and 256 bytes to 32 bytes in all three. Cinder
  still selects its bounded read loop independently.
* **Contiguous copies.** [The Cinder ARM64 lowering](../../../compiler/lib/lowering/control_flow.w#L532)
  recognizes unit-stride copies between matching byte-aligned integer arrays,
  including constant offsets. Below 16 iterations it stays scalar. For
  longer loops [the runtime](../../../core/runtime/arrays.w#L1737) checks
  element storage, both live ranges and actual addresses before `memcpy`.
  Distinct views can overlap. The forward loop must still propagate a
  value when writing one element ahead. LLVM already emits a vector loop
  with an overlap check. Adding the helper doubled its 64-word time in
  the trial. The final Clang transfer function retained the same 65
  instruction words as the baseline.
* **Capture-free callables.** [The use analysis](../../../compiler/lib/borrowed_blocks.w)
  follows entry-block literals and direct calls to simple zero-argument
  block factories. Every use must be an invocation or a store into a fresh
  local literal array whose reads lead only to invocation. Unknown uses,
  identity observation, captured state and escaping containers keep their
  owning paths. Each eligible site gets its own aligned descriptor, bounded
  to eight per frame. [The collector](../../../core/runtime/gc.w#L1704)
  skips adoption of borrowed descriptors, including when enabled with a
  live table. The original factory still returns an owned block elsewhere.

[Storage timings](storage.csv) compare the saved compiler to the current one
with the same runtime. One table operation constructs two entries and
invokes eight alternating calls. One copy transfers the stated number of
32-bit words. The timed loop also changes and checks one element per
copy. These are Tungsten-only experiments. Times are median nanoseconds
per operation and speedups use paired ratios over 16 rounds.

| Operation | Cinder before → after | Speedup | Clang before → after | Speedup |
|---|---:|---:|---:|---:|
| Two capture-free blocks | 193.23 → 169.78 | 1.14× | 112.85 → 89.66 | 1.26× |
| One capturing block | 217.96 → 203.74 | 1.07× | 134.59 → 123.26 | 1.10× |
| Copy 64 words | 31.11 → 8.97 | 3.51× | 3.79 → 4.02 | 0.96× |
| Copy 4,096 words | 1,913.06 → 187.97 | 10.16× | 178.35 → 177.19 | 0.99× |

The [short-copy sweep](short.csv) covers 1, 2, 4, 8, 16, 32 and 64
words. Cinder won all 16 paired rounds at each of 16, 32 and 64 words.
At 16 words the median times were 10.01 ns before and 8.33 ns after.
The smaller widths use the scalar fallback.

The [budget test](../../../spec/compiler/borrowed_blocks_spec.w) first
invokes an escaping block to initialize per-thread runtime state. In the
test-only instrumented build, the peak allocation count per factory call
fell from one to zero, the local table from five to three and the mixed
table from five to four. Copy counts were zero, zero and one respectively
on both builds. The table counts include array storage and lazy runtime
initialization. The mixed case still copies its captured environment.
The generated IR retains the release of the local table. Borrowed
descriptors are outside the set of owning allocations.

## What was measured

The host was an Apple M3 Max on macOS 27.3.1, using Homebrew LLVM
23.1.7. “Clang” is Tungsten through LLVM. Both backends compiled the
same Tungsten source in release mode. The [runner](../run.rb) alternates
the order of separate processes, checks full integer results before timing
and validates checksums throughout. Four input values repeat in a cycle.
The three nearly equal-width division cases repeatedly divide by one
fixed divisor. An append time is per logical write into a reserved,
unobserved buffer. A complete repeated fill can serve many such writes.

The previous saved executables and the final tree differ by this work
and independent division changes. For [the isolated comparison](isolated.csv)
I used the compiler saved before editing and restored the original Core
and runtime files in a separate build directory. The generated `match.w`
was identical across the builds. The saved prior baseline from before
the [last pass](../clang6/README.md) supplies the earlier product reference.
Only the two historical “before” tables use Blood v0.0.22.

### Blood build

I fetched `origin/dev` from [anomalyco/blood](https://github.com/anomalyco/blood),
checked out `82cf7ebee30e37de3a2156f218ef7cfb07cebfff` and built the
compiler from that source. The macOS ARM64 v0.0.23 seed archive matched
the [pinned SHA-256](https://github.com/anomalyco/blood/blob/82cf7ebee30e37de3a2156f218ef7cfb07cebfff/.github/release/seed.json).
The build reported 0.0.23 and sealed 386 standard library source files.
All eight release executables were byte-identical to the ones built
from `3e156411` earlier in the session.

One useful change among those [17 commits](https://github.com/anomalyco/blood/compare/3e15641137c30ab293d200fd720b312e5f8adb9c...82cf7ebee30e37de3a2156f218ef7cfb07cebfff)
was the [multi-group map test](https://github.com/anomalyco/blood/commit/2025930a267ea85104155abbd431e809cda8817a).
It forces 40 keys into the same bucket, counts more than 32 probes
for the late hit, and checks all 40 on a miss. That verifies traversal
across three 16-slot groups. We used the same principle here by checking
that the guards, shared scratch, borrowed descriptors and fixed product
routes actually appear in generated code.

From the pinned Blood checkout with absolute paths in `SEED` and `WORK`,
the source build is reproducible with these steps.

```sh
sh tools/stage-bootstrap-ws.sh "$WORK/bootstrap"
cd "$WORK/bootstrap"
export BLOOD_STD_STORE=0
SOURCE_DATE_EPOCH=0 "$SEED" build --db "$WORK/db" --release blood.drive.main -o "$WORK/blood"
"$WORK/blood" build --std-store "$WORK/std-store"
```

### Checks and benchmark commands

Clean HEAD at the start (`83ff37fe6`), the initial working tree and the
final strict build all printed `VERIFIED stage 1 .ll == stage 2 .ll`.
I ran focused specs on both native backends, the interpreter and the
Ruby implementation. The separate view spec passed on native and
interpreted Tungsten. Ruby's existing `slice_view` call fails while
loading `runtime :[], :[]=` in `core/array.w`. The collector-specific
spec runs on the native backends. [Product checks](check.rb) compared
768 signed and boundary products per backend against Ruby integers.

From the Tungsten checkout, set `WORK` to the Blood build directory
above. `OLD_COMPILER` can point at a saved compiler for the storage
experiments. Set `BASELINE` and `DISPATCH_BASELINE` to a saved
`build/blood` directory and `BASELINE_LLVM=1` for paired runs. The
timing commands also run without a saved build.

```sh
export BLOOD="$WORK/blood" BLOOD_STD_STORE="$WORK/std-store"
bench=benchmarks/blood
here="$bench/lifetimes"
export LLVM_OBJDUMP="$(dirname "$(bin/commands/toolchain.sh cc)")/llvm-objdump"
bin/tungsten build --release --strict --no-bits
bash scripts/test-typed-raw-wire.sh
ruby scripts/budgets/check.rb spec/compiler/borrowed_blocks_spec.w
ruby scripts/verify-ccall-contracts.rb
mkdir -p "$WORK/ir"
TUNGSTEN_LL_DIR="$WORK/ir" ruby "$bench/build.rb" w llvm blood fma
M3_MAX_IR="$WORK/ir/match.ll" ruby "$here/check.rb"  # on M3 Max
ruby "$bench/clang6/check.rb"
ruby "$here/frames.rb"
ruby "$here/storage.rb"
ruby "$here/storage.rb" --short --run-only
RUNS=30 MS=24 FILTER='^mul-(128-128|256-256)$' ruby "$bench/run.rb"
RUNS=20 MS=18 FILTER='^((parse|shl)-(256-256|1024-1024)|read-.*)$' ruby "$bench/run.rb"
for shift in 4 15 25; do CASE_SHIFT=$shift ruby "$bench/dispatch/flow.rb"; done
for group in "" --pairs --alternating; do
  ruby "$bench/dispatch/append.rb" $group
  ruby "$bench/dispatch/append.rb" $group --run-only --long-byte
done
RUNS=10 MS=12 ruby "$bench/run.rb"
ruby "$here/summary.rb"  # regenerate tables from the checked-in CSV files
```

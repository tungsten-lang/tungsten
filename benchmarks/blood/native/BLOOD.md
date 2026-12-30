# Blood from source to Apple silicon

I used [Anomaly's v0.0.22 source](https://github.com/anomalyco/blood/tree/0d07ddcf89721ce27cff19f8a346029fc0f28937)
and its release compiler on macOS arm64. The source links below use that tag.
I checked the layouts against the benchmark's 34 LLVM shards. Blood's
`build --emit ir` produces bootstrap IR and rejects the release optimization
flags. I therefore used a separate build with `--release --opt 3 --lto full
--symbols` to read the optimized instructions. The timings use the ordinary
release build. Type hashes and machine offsets can change across builds.

## How values reach the CPU

The [LLVM ABI emitter](https://github.com/anomalyco/blood/blob/v0.0.22/compiler/llvm/abi.blood#L116)
maps typed BIR values to LLVM registers, plans physical aggregate layouts,
and distinguishes an SSA value from its stored representation. These are
the results for this 64-bit target. The sizes exclude any pointed-to storage.

| Value | Representation | Consequence |
|---|---|---|
| Signed and unsigned integers | 8, 16, 32, 64 bits in the corresponding LLVM integer | The instruction carries signedness. Narrow C arguments get sign or zero extension. |
| Floating point | LLVM half, float and double | Arithmetic can stay in FP registers. |
| Bool, unit | `i1` for a Boolean in SSA, `i8` in memory. Unit uses `i8`. | A byte read sees defined high bits for a stored Boolean. |
| Fixed array, SIMD value | Inline array of memory elements, or an LLVM vector of lanes | The 16-byte map comparison is one vector operation. A variable-length loop still needs a vectorizable dependency pattern. |
| Slice, view, mutable view | Slice is a pointer and a 64-bit count, 16 B. A view is a pointer or a pointer/count pair. | Kernels can borrow contiguous data without cloning owners. |
| Function or closure | Two pointers, 16 B | Code and context travel together. |
| Struct, tuple, enum | Planned field order and alignment. Enums can use a scalar, a spare representation in the payload, or a tag plus payload. | Source declaration order can give the wrong offset. |
| [Vec](https://github.com/anomalyco/blood/blob/v0.0.22/std/vec.blood#L96) and buffer | Data pointer, length, capacity, 24 B | A vector of words has a contiguous unboxed payload. |
| [String](https://github.com/anomalyco/blood/blob/v0.0.22/std/rt/str.blood) | 24 B with up to 23 inline bytes. Other forms distinguish static, borrowed and owned storage through capacity bits. | Short decimal output fits without heap traffic even when all digits are required. |
| [BigInt](https://github.com/anomalyco/blood/blob/v0.0.22/std/bigint.blood#L17) | Vector at offset 0, sign byte at 24, seven bytes of padding, 32 B in all | A dense vector of BigInts holds their descriptors inline. Magnitudes live in separate allocations. |
| [Map](https://github.com/anomalyco/blood/blob/v0.0.22/std/map.blood#L20) | Five 24 B buffers and an eight-byte growth counter, 128 B | Keys and values are dense. Lookup also uses fingerprint, index and cached-hash arrays. |

In `0022-shard_0.ll`, the BigInt type beginning `%S_794c` is
`{ %S_988b…, i8 }`. Its first field wraps `{ ptr, i64, i64 }`. The source
lists the sign first. In `0027-shard_std_14.ll`, both magnitude functions
take two `ptr noalias nonnull readonly align 8 dereferenceable(32)`
arguments and return three machine words under `fastcc`. This is useful
evidence for Tungsten's typed workers. A borrow can let the optimizer keep
a pointer and length live across a loop. A dynamic value with possible
aliases needs proof before it can promise those attributes.

For comparison, Tungsten's [dynamic value](../../../core/runtime/wvalue.w)
fits in one 64-bit word. An immediate integer has tag `0xfffa` and a signed
48-bit payload. A BigInt uses tag `0xfffb` and a pointer with a sign-toggle
bit. Its [allocation](../../../core/runtime/bigint_rt.w) contains a 16-byte
header followed by limbs. Reading a BigInt from a dynamic array therefore
loads one tagged slot, checks the kind and follows the pointer to read the
size and low limb. A typed `i64[]` avoids that path. Short strings fit five
bytes in the tagged value. The [hash runtime](../../../core/runtime/hash_rt.w)
allocates a 40-byte descriptor and a block with two eight-byte slots and a
four-byte index per capacity unit. On eligible ARM64 tables it adds a
control byte per unit and 15 bytes of mirrored controls. Comparing
descriptor sizes alone would leave out most of the memory in either map.

## Where the arithmetic differs

Blood stores a canonical unsigned magnitude in little-endian 64-bit words.
Zero has an empty magnitude and a clear sign. The
[add and subtract loops](https://github.com/anomalyco/blood/blob/v0.0.22/std/bigint.blood#L94)
reserve a zeroed output of `max(na, nb) + 1` or `na` words respectively.
Addition uses two wrapping sums and unsigned comparisons in IR. The
resulting release code calls `buf_alloc_zeroed_buf` before this loop.

```asm
f84086ec  ldr   x12, [x23], #8
f840852d  ldr   x13, [x9], #8
ab0c01ac  adds  x12, x13, x12
1a9f37ed  cset  w13, hs
ab080188  adds  x8, x12, x8
f8008548  str   x8, [x10], #8
1a9f35a8  csinc w8, w13, wzr, lo
f100056b  subs  x11, x11, #1
54ffff01  b.ne  loop
```

Subtraction combines the incoming borrow with the subtrahend, saves
overflow in a register and compares the difference for the next borrow.
The linked sequence includes `ab090229 adds`, `1a9f37f1 cset`,
`eb090209 subs` and `1a9f2629 csinc`. Both loops materialize the carry so
the counter can overwrite flags. Tungsten's fixed-width kernels keep it in
flags across 16 words using ADCS or SBCS. That distinction matters more
as the operand grows. Small operands expose dispatch and storage costs.

Blood also has portable `mul_wide` and `add_carry` operations. Its
[multiplication code](https://github.com/anomalyco/blood/blob/v0.0.22/std/bigint/arith.blood#L160)
uses the balanced Karatsuba path when both trimmed lengths reach 20 and
both extend past the split. The low and high products go directly into the
destination. When the half-sum stride is at most 66, two arrays of 132
words hold sums and the middle product, 2,112 bytes in total. Larger
frames use vectors. Squaring has its own path. The transferable idea is
bounding temporary storage independently of the algorithm crossover.
Tungsten's [local crossover data](../after/README.md#arithmetic-decisions)
support different thresholds on this machine.

## Ownership, allocation and copying

Blood's [ownership pass](https://github.com/anomalyco/blood/tree/v0.0.22/compiler/own)
tracks live values, moves and borrows through control flow. Its
[LLVM ownership code](https://github.com/anomalyco/blood/blob/v0.0.22/compiler/llvm/glue/ownership.blood)
emits moves, clone or retain operations and drops. A moved source gives up
ownership. Replacing a live destination also requires dropping the old
value. The ordinary Vec and BigInt paths recycle storage on drop without
waiting for a tracing collection. That finding is specific to these owners.
Shared handles, arenas and service lifetimes have separate rules.

The [native buffer allocator](https://github.com/anomalyco/blood/blob/v0.0.22/std/rt/buf.blood)
has 15 per-thread cache classes, including slab-backed 32 and 64 byte
classes. Payloads have an [eight-byte guard](https://github.com/anomalyco/blood/blob/v0.0.22/std/rt/mem.blood#L19).
The [per-thread counters](https://github.com/anomalyco/blood/blob/v0.0.22/std/perf.blood#L9)
charge logical allocations even when storage is reused. I instrumented a
separate copy of the release suite with [counters.rb](counters.rb) and
repeated it with `BLOOD_RT_NOCACHE=1`. The two modes gave identical counts
and checksums. [Raw observations](counters.csv) use 10,000 iterations per
case except for 500 repeated scans.

| Operation | Allocations per iteration | Charged bytes per iteration | Buffer copies |
|---|---:|---:|---:|
| Read 1,024-bit input | 0 | 0 | 0 |
| Add or shift left | 1 | 144 | 0 |
| Subtract or XOR | 1 | 136 | 0 |
| Multiply or square | 1 | 264 | 0 |
| Parse decimal BigInt | 1 | 200 | 0 |
| Render decimal BigInt | 1 | 392 | 0 |
| Integer map lookup, short decimal observer, array scan | 0 | 0 | 0 |

The 144 bytes agree with 17 words plus the guard. Zero copies means zero
operations charged as buffer copies. It says nothing about the number of
ordinary loads, stores, zero fills or cache misses. Peak RSS, logical
allocations and host allocator calls answer different questions.

## Why the map is fast on irregular keys

[Blood's first probe](https://github.com/anomalyco/blood/blob/v0.0.22/std/map.blood#L380)
mixes the key, selects an aligned 16-slot group and tests seven-bit tags
in parallel. It takes the lowest candidate bit, loads a 32-bit index and
checks the whole key. With no candidates an empty control byte proves a
miss. Collisions and subsequent groups go to a cold out-of-line routine
with triangular probing. Cached low hash words save rehashing keys during
growth. The table targets 75% occupancy and raises this to 87.5% at
262,144 slots. Ordinary removal can move the last entry into the hole.
Order-preserving removal is a separate operation.

Tungsten keeps its insertion and deletion semantics. The [additional
controls](controls.csv) deliberately defeat the new ordinal check. The
next useful experiment is to put just the first candidate and early miss
in the caller, with subsequent groups out of line, then measure the
generated code and hits and misses separately.

## Threads, CPU and GPU

This separate process sample preceded the final ordered-dot optimization.
The arithmetic and scan cases sampled **one thread** for each
program in all three runs. I also ran [a separate Blood program](workers.blood)
that explicitly selects `PoolTasks` and calls `run_workers` on 32 lanes.
Each lane computes 30 million dependent bit-mixing steps. All widths
returned 21,821,472,128. The number of lanes and total work stayed fixed.

[The sampler](utilization.py) uses macOS `wait4` to sum user and system CPU
time across a fresh process. CPU seconds divided by elapsed seconds estimates
the number of busy cores. It samples `ps -M` once about 50 ms after launch,
so a thread count can include sleeping helpers or miss a short-lived thread.
The [three observations per setting](utilization.csv) give the following
medians. The time columns include launch. Each column is summarized separately.

| Program and work | Threads observed | Elapsed s | CPU s | Busy cores | Peak MiB |
|---|---:|---:|---:|---:|---:|
| Blood, 24M adds | 1 | 0.867 | 0.708 | 0.82 | 1.75 |
| Cinder, 24M adds | 1 | 0.382 | 0.340 | 0.89 | 2.59 |
| Clang, 24M adds | 1 | 0.403 | 0.302 | 0.75 | 2.56 |
| Blood, 60k scans | 1 | 0.481 | 0.457 | 0.95 | 2.23 |
| Cinder, 60k scans | 1 | 0.527 | 0.475 | 0.91 | 2.95 |
| Clang, 60k scans | 1 | 0.541 | 0.464 | 0.87 | 2.98 |
| Blood pool width 1 | 3 | 2.440 | 1.851 | 0.76 | 1.92 |
| Blood pool width 2 | 3–4 | 1.216 | 1.791 | 1.47 | 1.95 |
| Blood pool width 4 | 6 | 0.531 | 1.699 | 3.24 | 1.97 |
| Blood pool width 8 | 10 | 0.230 | 1.607 | 6.92 | 2.05 |

**Interpretation.** The worker pool can keep several cores busy when
given independent work. Background processes competed for CPU. The
one-worker process got only 0.76 cores on average in the median trial.
Dividing these elapsed times would overstate parallel scaling. Three
observations do not establish a throughput curve. No core affinity or
performance-versus-efficiency core assignment was measured.

[PoolTasks](https://github.com/anomalyco/blood/blob/v0.0.22/std/tasks.blood#L472)
defaults to available CPU capacity and accepts `BLOOD_THREADS` from
1 through 4,096 subject to carrier limits and successful thread creation.
The [runtime](https://github.com/anomalyco/blood/blob/v0.0.22/std/rt/sync.blood#L1)
includes the calling thread, uses work-stealing deques, and lets an owner
take the newest job while thieves take older jobs. Runnable tokens control
concurrency. A blocked worker can lend capacity. This explains why a
width of eight can coexist with ten observed threads. The best initial
parallelism target in Tungsten is a batch of independent products or
array chunks. A carry chain within a single sum has a serial dependency.

**GPU evidence.** The [GPU package](https://github.com/anomalyco/blood/tree/v0.0.22/pkg/gpu)
provides host-side layout, resource management and a simulator. Actual
graphics backends include [Metal on macOS](https://github.com/anomalyco/blood/blob/v0.0.22/pkg/ui/mac/metal_mac.m)
and [wgpu on Linux](https://github.com/anomalyco/blood/blob/v0.0.22/pkg/ui/linux/wgpu_linux.c).
For the measured Blood executable, `otool -L` listed only libSystem. The
numeric source, IR and linked code show CPU instructions and no compute
kernel launch. NEON runs on the CPU. I did not sample GPU hardware counters
or run a graphics workload, so there is no measured GPU utilization
percentage here.

## Reproducing the probes

From the repo root, after the [main release build](README.md#reproduction),
use the same compiler and package name as the suite. The diagnostics write
into the ignored build tree.

```sh
B="$PWD/build/blood"
mkdir -p "$B/workers"
cp "$B/match/package.blood" "$B/workers/"
cp benchmarks/blood/native/workers.blood "$B/workers/main.blood"
(cd "$B/workers" && "$B/toolchain/blood" build --release --opt 3 --lto full -o "$B/pool")
python3 benchmarks/blood/native/utilization.py "$B/pool"
ruby benchmarks/blood/native/counters.rb
(cd "$B/match" && "$B/toolchain/blood" build --emit ir -o "$B/shards")
(cd "$B/match" && "$B/toolchain/blood" build --release --opt 3 --lto full --symbols -o "$B/symbols")
llvm-objdump -d "$B/symbols" > "$B/blood.s"
otool -L "$B/b"
```

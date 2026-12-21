# Array duplication

Build with a compiler that includes the boxed store guard. A compiler built
before this change still gets the bulk copy implementation for native code.
Run the same benchmark sources from each checkout to compare two builds.

```sh
bin/tungsten build --no-bits
bin/tungsten -o /tmp/retained --release benchmarks/array_dup/retained.w
bin/tungsten -o /tmp/writers --release benchmarks/array_dup/writers.w
bin/tungsten -o /tmp/interleaved --release benchmarks/array_dup/interleaved.w
bin/tungsten -o /tmp/stores --release benchmarks/array_dup/stores.w
/tmp/retained
/tmp/writers
/tmp/interleaved
/tmp/stores
ruby --yjit benchmarks/array_dup/retained.rb
```

Each retained batch starts with a fresh boxed array, keeps all 32 copies
alive and replaces the first element of 0, 8 or 32 copies. The timer covers
duplication, appending to the result and those writes. It excludes source
construction and validation. Validation checks distinct copies, an
unmodified source, shallow references, the writes and the last element.

The Tungsten columns are element count, number of modified copies, mode
and elapsed nanoseconds for the batch. Mode 0 calls `dup`. Mode 1 uses
`w_array_copy_range` as an eager bulk-copy control. The CRuby reference
omits the mode column. Both report nine batches after three warmups per
case. Divide by 32 to get nanoseconds per copy including any writes.

The writers control times 256 passes over a private 4,096-element
`w64[]` array, with no duplication. Divide each row by 1,048,576 to get
nanoseconds per element. Drop the first pass through the benchmark before
taking the median. This catches a per-element ownership test that would
prevent the compiler from vectorizing a plain store loop.

## Selective sharing on Apple Silicon

Stack-promoted `SmallArray` values keep their local storage. These copy
benchmarks use ordinary boxed `Array` objects, including the 8-element
case. Below 256 elements, `dup` copies the live slots into one allocation.
The compiler calls the primitive directly when it knows the receiver is
an Array. Other receivers keep their usual method lookup.

Eligible external boxed buffers share from 256 elements up. A shareable
header reserves an extra pointer. The first share allocates one atomic
counter for the backing storage and checks for live views under the view
lock. Later duplicates increment that counter. The first write with other
owners copies the live elements. A sole owner keeps its storage.

For 256–512 elements, six write detachments in the first eight attempts
trigger up to 24 eager copies, then sharing resumes. The history belongs
to the backing storage. Dropping a reference in GC does not count as a
write. Above 512 elements the runtime skips sampling.

We compared clean revision `d124707ed`, the first implementation with
a shared ownership registry, and the revised version. All Tungsten runs
used `--release` with clang 23.1.7 on macOS 27.0.1 arm64. Each cell is
the median of nine process medians with rotating Tungsten build order.
The CRuby 4.0.10 YJIT reference has a separate harness and 80 warmup
batches. These are workload measurements, not general language rankings.

### Retained copies

Nanoseconds per copy including delayed writes. The policy sees no writes
until all the duplicates have been made.

| Elements | Writes per 32 | Before sharing | First sharing | Revised | CRuby + YJIT |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 64 | 0 | 156.3 | 113.3 | 59.9 | 88.6 |
| 64 | 8 | 153.7 | 114.6 | 62.5 | 92.4 |
| 64 | 32 | 161.4 | 113.3 | 58.6 | 102.9 |
| 256 | 0 | 384.1 | 70.3 | 18.2 | 61.2 |
| 256 | 8 | 381.5 | 114.6 | 63.8 | 106.8 |
| 256 | 32 | 384.1 | 237.0 | 199.2 | 233.1 |
| 4,096 | 0 | 4,612.0 | 72.9 | 19.5 | 61.2 |
| 4,096 | 8 | 4,622.4 | 556.0 | 518.2 | 580.7 |
| 4,096 | 32 | 4,601.6 | 1,927.1 | 1,904.9 | 2,033.8 |

### Writes between copies

`interleaved.w` keeps 128 copies of one fresh source. Its output columns
are element count, write interval (0 for never, 4 for every fourth copy,
1 for every copy), and elapsed nanoseconds. Divide by 128 for the values
below. Each cell shows the first implementation followed by the revision.

| Elements | No writes | Every fourth | Every copy |
| ---: | ---: | ---: | ---: |
| 8 | 70.6 → 24.4 | 70.3 → 23.4 | 68.7 → 22.5 |
| 64 | 111.3 → 58.6 | 109.7 → 58.6 | 107.7 → 56.0 |
| 256 | 62.8 → 15.0 | 104.2 → 59.6 | 225.6 → 185.5 |
| 512 | 63.2 → 15.3 | 142.9 → 94.1 | 375.0 → 357.1 |
| 1,024 | 63.5 → 14.0 | 218.8 → 160.5 | 682.9 → 614.6 |

In a separate 12-pair comparison, forcing sharing at 256 elements took
201.5 ns with immediate writes versus 184.9 ns with sampling. With no
writes, forcing sharing took 14.3 ns versus 15.0 ns. At 512 elements the
write-heavy difference was smaller (354.0 vs 343.9 ns). Unaffected sizes
also varied between binaries, so the exact crossover is uncertain.

### Private stores

`stores.w` prints a mode number and nanoseconds per 1,048,576 element
writes. Each test verifies all 4,096 elements after 256 passes. The table
reports throughput in nanoseconds per element, including loop overhead.
The arrays have never been duplicated.

| Mode and operation | Before sharing | First sharing | Revised |
| --- | ---: | ---: | ---: |
| 0 sequential `a[i] = i + pass` | 0.5565 | 0.8328 | 0.5579 |
| 1 permuted index | 0.6490 | 0.8379 | 0.6489 |
| 2 dynamic receiver | 2.5920 | 2.5780 | 2.5778 |
| 3 increment `a[i] = a[i] + 1` | 0.6184 | 0.8065 | 0.5630 |
| 4 repeated `a[i] = value` | 0.0701 | 0.0702 | 0.0702 |
| Separate `writers.w` control | 0.1048 | 0.1051 | 0.1057 |

For simple integer updates the compiled loop checks ownership at entry.
If an operand needs dynamic dispatch, execution resumes at the same
index with checked writes. This preserves snapshots made by an overloaded
operator and avoids replaying the prefix.

## First implementation measurements

The baseline was revision `5eaa0b5e2`. Both native executables used
`--release` with clang 23.1.7 on macOS arm64. The Ruby reference used
CRuby 4.0.10 with YJIT, warmed up with 80 batches. Each cell below is the
median of 10 process medians, in nanoseconds per retained copy. The two
Tungsten builds alternated execution order. Runtime GC settings were left
at their defaults. The reference uses a separate harness, so small
differences across languages are inconclusive.

| Elements | Writes per 32 | Original dup | New dup | Speedup | Eager bulk control | CRuby + YJIT |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 64 | 0 | 158.9 | 132.8 | 1.20× | 62.5 | 91.1 |
| 64 | 8 | 157.6 | 117.2 | 1.34× | 61.2 | 92.4 |
| 64 | 32 | 157.6 | 121.1 | 1.30× | 65.1 | 111.3 |
| 256 | 0 | 398.5 | 70.3 | 5.67× | 205.8 | 61.2 |
| 256 | 8 | 393.2 | 115.2 | 3.41× | 205.7 | 110.7 |
| 256 | 32 | 386.7 | 235.0 | 1.65× | 209.0 | 233.7 |
| 4,096 | 0 | 4,793.6 | 76.8 | 62.41× | 2,795.6 | 61.9 |
| 4,096 | 8 | 4,685.6 | 586.6 | 7.99× | 2,754.6 | 567.1 |
| 4,096 | 32 | 4,807.9 | 2,085.3 | 2.31× | 2,790.4 | 2,072.9 |

At 256 elements, overwriting every copy made the direct bulk primitive
about 11% cheaper than `dup`. The control bypasses method dispatch.
At 4,096 elements most of the benefit came from leaving the backing
untouched. The private store loop measured 0.1056 ns per element before
and 0.1055 ns after, within measurement noise.

The initial threshold was 256 elements. Sharing requires a boxed array
with an external allocation, a zero start offset, no live views and no
exposed mutable pointer. Typed elements are decoded into boxed values on
duplication. Small arrays, borrowed views and other ineligible buffers
copy eagerly. An ordinary slice still aliases its parent. The runtime
separates the parent from its duplicates before exposing a slice.

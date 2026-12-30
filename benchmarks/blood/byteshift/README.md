# Repeated BigInt increments, left shifts and byte sums on Apple M3 Max

[All timings and paired win counts](MEASUREMENTS.md) · [Executable hashes](binaries.csv) · [Previous release](../oddwidths/README.md)

The Clang backend recovered both reported arithmetic losses. Both
backends recovered the 8 KiB buffer loss. Repeated increments also
stopped retaining a heap result per call.

| Workload | Cinder before → after | Change | Clang before → after | Change | Blood |
|---|---:|---:|---:|---:|---:|
| Fresh increments, ns per batch | 115.88 → 26.69 | −76.86% | 103.35 → 20.18 | −80.51% | 12.91 ms¹ |
| 1,024-bit shift left by 13, ns | 13.73 → 13.74 | +0.17% | 10.82 → 10.14 | −5.69% | 23.14 ns |
| 8 KiB byte sum, ns total | 291 → 208 | −33.60% | 666 → 208 | −70.62% | 2.47 ms |

¹ Blood ran a separate five-round test of the same 128-call batch
sequence. Each invocation performs about 500,000 source increments.
Tungsten reduces those to one checked update. The byte test also
benefits from a loop transformation. These differences cannot be
interpreted as per-instruction speed ratios.

Numbers are medians from release executables. Changes compare each
backend against its [oddwidths](../oddwidths/README.md) executable in
the same round, then take the median of the percentage changes.
Negative means less time. The three rows cover 100, 65 and 120
rounds respectively. Both backends compile the same Tungsten programs.
The Clang backend uses LLVM Clang 23.1.7. The Blood compiler is pinned
to dev `82cf7ebee30e37de3a2156f218ef7cfb07cebfff`. The host was shared
with other jobs. Benchmark drivers rotate execution order and check
the answers. Small differences can depend on machine load and layout.

## Wider comparison

Both backends were faster than Blood on 144 of 144 comparable main
workloads by paired median. Clang was faster than Cinder on 122 of
146 workloads. Two receiver-dispatch cases have no Blood equivalent.
These are results for this suite, machine and toolchain. Some loops
compile away.

A [20-round repeat](close.csv) included the five close controls and
the 256-bit square flagged by the main run. Both backends retained
their lead over Blood on all six. The smallest lead was Cinder's 1.73%
on 256-bit formatting. The square also confirmed a slowdown relative
to earlier Tungsten, detailed below.

## Replay and recovery

I compared the saved [oddwidths](../oddwidths/README.md) binaries with their
[codeplace](../codeplace/README.md) predecessors. I also ran the new
binaries directly against codeplace. Each entry below is the median
percentage change in a paired round, using the same earlier reference.

| Workload | Backend | Starting release | This release |
|---|---|---:|---:|
| [Fresh increments](replay-batches.csv) | Clang | +8.82% | [−79.09%](recovery-batches.csv) |
| [1,024-bit left shift](replay-shift.csv) | Clang | +3.78% | [−4.06%](recovery-shift.csv) |
| [8 KiB buffer](replay-buffer.csv) | Cinder | +22.56% | [−16.80%](recovery-buffer.csv) |
| [8 KiB buffer](replay-buffer.csv) | Clang | +12.09% | [−68.77%](recovery-buffer.csv) |

In the main [100-round increment test](batches.csv), both backends won
every fresh round. The [8,192-call run](long-batches.csv) also reduced
time per fresh call, by 77.9% on Cinder and 82.3% on Clang. Borrowed and
carry chains behaved differently. Their 100-round changes were all
within 0.6%. The [five-round comparison with Blood](fresh-batches.csv)
measured 27.7 ns for Cinder, 20.8 ns for Clang and 12.91 ms for Blood per
fresh batch, each containing about half a million source additions.

[Peak resident memory](memory.csv) for 50,000 fresh calls fell from
46.2 to 2.6 MiB on Cinder and from 46.1 to 2.5 MiB on Clang. The result
checksum was 25,000,075,000 in all four processes. These are
`/usr/bin/time -l` process measurements, including the runtime. Both
new drivers used about as much memory as they did at 128 calls.

In the [fixed-count shift run](shift-cpu.csv), Clang used 5.68% less
user CPU time, winning 34 of 40 rounds. Cinder's change was +0.06%.
[8 KiB](buffer.csv) was faster in 110 of 120 Cinder rounds and all
120 Clang rounds. At [64 KiB](wide-buffer.csv), Clang improved 74.03%.
Cinder's median rose by 41 ns, from 1,083 to 1,124 ns (+3.79%).

## Other measurements

The [parse checks](controls.csv) stayed within 0.7% at 256 and 1,024
bits. At 256 bits the medians were 30.57 ns on Cinder, 25.84 ns on
Clang and 31.32 ns on Blood. Single-class and alternating dispatch
stayed within 0.5% over 40 paired rounds. Blood has no matching
receiver-dispatch tests here.

The one-byte fast paths remained in the generated code. I compared
the instruction sequences excluding padding in the literal fill helpers,
the receiver loop and the decimal conversion entry. All matched the
previous release. Across 160 rounds the direct one-byte case at 400,000
bytes took 1.61% more time on Cinder and 0.69% more on Clang. At four
million bytes both improved by about 0.45%. Paired and alternating
one-byte cases ranged from −2.43% to +1.41%.

Some other costs increased. I repeated these comparisons in separate
runs using unchanged executables.

| Workload | Paired rounds | Cinder | Clang |
|---|---:|---:|---:|
| 256-bit square | 30 | +10.43% | +3.85% |
| Cold increment including seed | 200 | +9.44% | −10.45% |
| 960-bit XOR | 70 | +0.09% | +6.65% |
| 1,024-bit XOR | 70 | +0.03% | −0.04% |
| 1,088-bit XOR | 70 | −0.17% | +4.32% |
| 256-bit left shift | 65 | −0.04% | −0.04% |
| 4,096-bit left shift | 65 | +1.96% | +1.90% |

Cinder's [cold increment](confirm-increment.csv) moved from 1.791 to
1.958 µs. This driver uses the existing loop-add helper. It also times
selection of the operation and first use of the allocator. The new
buffer reduction sits in the same large function, moving the Cinder
calls to the seed constructor and loop add by 216 bytes. Their target
routines retained their instruction sequences and entry offsets modulo
64.

The Clang [odd-width XOR](confirm-xor.csv) losses also repeated. The
448-byte ARM64 bitwise kernel was byte-identical and still 64-byte
aligned, though its address moved by 320 bytes. The wide wrapper
retained its instruction sequence and its 40-byte offset modulo 64.
The executable layout changed. These comparisons do not identify the
cause of the slowdown or support blaming a particular alignment boundary.

## Where the time went

### Repeated increments

The [batch driver](../addloops/increment.w) constructs a private
`1 << 4096`, adds one 500,000 to 500,003 times, then reads the low
24 bits. The trip count depends on a runtime argument. Both Tungsten
builds already replace an eligible counted loop with a checked multiply
and one add. The starting build boxed the pending sum and lost the
ownership proof at the return. Reading the low word left a full BigInt
live on every call.

[Lowering](../../../compiler/lib/lowering/control_flow.w) now keeps a
nonnegative counted partial raw through the final add. The [runtime](../../../core/runtime/bigint_rt.w)
updates a private positive magnitude in place when its low word has room.
Carry, sign, shared storage and large deltas retain the general arithmetic
path. An out-of-range total still runs the overflow-checked chunk loop.

[Ownership analysis](../../../compiler/lib/ownership.w) follows a private
accumulator only when every return directly transfers its final store.
The caller releases the result after its last read. A parameter, a captured
slot or an alternate borrowed return cannot get that treatment.
[IR checks](check.rb) verify the read and release order on the benchmark.

The repeated test excludes process startup. The separate cold increment
case includes seed construction and first use of the allocator. The new
[Blood driver](increment.blood) uses the same variable trip counts and
checksum in the 128-call test. Blood executes the source additions.
The large difference measures a compiler loop transformation and
temporary lifetime management. It says little about the latency of a
single addition.

### Left shifts

For a sub-word shift, each output word combines bits from two adjacent
inputs. The general funnel loop handles a peeled low word and overlapping
end vectors. The M3 Max now uses a shorter path for eight or sixteen
input words. A single test admits exactly those counts. After subtracting
eight, only bit 3 may remain set. The first vector group uses `ext` to
splice in a zero and neighboring high words. For a second group, the
carry stream loads from eight bytes behind the main stream, entirely
inside the source. The caller still checks allocation capacity and
stores the high carry only when present.

I compared three intermediate builds against the same saved binaries.

* [Register splices for every group](streaming-trial.csv) cut Clang's
  1,024-bit time by 7.96% but cost 8.85% at 4,096 bits.
* [Two explicit size checks](bounded-trial.csv) confined that kernel to
  short inputs. The generated code gained a second comparison and a stack
  spill. Clang lost 8.50% at 256 bits and Cinder lost 7.19% at 1,024.
* [Splice once, then load both streams](hybrid-trial.csv) removed the
  second comparison and improved the Clang 1,024-bit shift by 6.22%.
  Long Cinder shifts still cost 5.28% more. The final build combines
  the single size test with the general funnel loop for longer inputs.

The [width sweep](shift-widths.csv) checks both sides of the 16-word boundary
with and without an extra result limb. A [separate CPU check](shift_cpu.rb)
uses fixed inputs and two million shifts, validating full decimal results
before timing.

### Byte buffers

The [Tungsten loop](../kernels.w) reads an unchanged unsigned-byte view
5,000 times. Tungsten already eliminates the invariant repetition, summing
the view once and multiplying by the trip count. The timer starts after
the view has been acquired. Blood traverses the bytes repeatedly. These
times measure the whole optimized program fragment. Dividing them by
5,000 would give a misleading estimate of memory bandwidth.

The [Cinder emitter](../../../bits/tungsten-cinder/lib/ll_a64.w) and
[LLVM emitter](../../../compiler/lib/emitter/primitives.w) now lower a
checked byte sum into the caller. Four unsigned dot products with ones
sum 64 bytes per iteration. Independent accumulators feed a horizontal
word reduction and a scalar tail. The code checks the tag, element width,
and requested range, then applies the view offset. The vector path
covers 64 through 16,777,216 bytes. Even at 255 per byte the sum fits
unsigned 32 bits.
The wider runtime sum handles larger inputs, including totals above
`UINT32_MAX`. Failed probes preserve the original scalar fallback.
LLVM selects the inline reduction on the native M3 Max target.
Cinder selects it for its Apple M3 schedule on Mach-O at level 3
with SIMD, dot-product support and loop unrolling enabled.

## Verification and reproduction

The clean build at `2fa24c6c5`, the starting working tree and the final
strict release build all printed `VERIFIED stage 1 .ll == stage 2 .ll`.
The performance baseline is the saved working-tree release. The clean
commit does not include several earlier optimization passes.

Focused tests cover unsigned byte sums at and beyond the vector limit,
view offsets, every sub-limb shift count across eight-word boundaries,
negative sign views, fresh and borrowed returns, mixed exits, carries
and oversized deltas. The Cinder encoding tests check the new instructions
against LLVM's assembler. The M2 target was checked on the M3 host.
No M2 performance is inferred. Both backends passed ten focused
compiled specs apiece. The changed counted-add and byte-view specs also
passed on the interpreter and Ruby. The Cinder scalar instruction,
peephole, alignment and callee-save checks passed, as did the foreign-call
contract check. Ruby oracles checked 768 full additions and eight trip
counts, 816 full XORs, 53 sieve limits and 736 further arithmetic results
per backend.

To rerun, use the earlier [build and driver setup](../oddwidths/README.md#reproduction).
Set `BASELINE` to a saved previous release directory with the same driver
names, `BLOOD` to the pinned Blood executable and `BLOOD_STD_STORE` to
its standard library. Choose a Blood cache directory outside the checkout.
Each invocation of the repeated increment driver includes
one warmup round. The 100 short rounds combine five runs of the original
20-round script.

```sh
suite=benchmarks/blood
report="$suite/byteshift"
out=build/blood
dest=build/byteshift-repeat
mkdir -p "$dest/ir" "$dest/fresh"
export BASELINE BASELINE_LLVM=1 DISPATCH_BASELINE="$BASELINE"
bin/tungsten build --strict --no-bits --release
TUNGSTEN_INCREMENTAL=0 TUNGSTEN_LL_DIR="$PWD/$dest/ir" ruby "$suite/build.rb" w
cp "$dest/ir/match.ll" "$dest/cinder.ll"
TUNGSTEN_INCREMENTAL=0 TUNGSTEN_LL_DIR="$PWD/$dest/ir" ruby "$suite/build.rb" llvm
cp "$dest/ir/match.ll" "$dest/ir/clang.ll"
cp "$dest/cinder.ll" "$dest/ir/match.ll"
for backend in cinder clang; do
  TUNGSTEN_BACKEND="$backend" TUNGSTEN_INCREMENTAL=0 TUNGSTEN_LL_DIR="$PWD/$dest/ir" \
    bin/tungsten --release -o "$out/inc-$backend" "$suite/addloops/increment.w"
done
for backend in cinder clang; do
  mkdir -p "$dest/$backend"
  TUNGSTEN_BACKEND="$backend" TUNGSTEN_LL_DIR="$PWD/$dest/$backend" TUNGSTEN_INCREMENTAL=0 \
    bin/tungsten --release -o "$dest/$backend/counted" spec/numeric/bigint_counted_add_spec.w
  "$dest/$backend/counted"
  /usr/bin/time -l "$out/inc-$backend" fresh 500000 50000
done
ruby "$report/check.rb" "$dest/ir" "$dest/cinder/bigint_counted_add_spec.ll" "$dest/clang/bigint_counted_add_spec.ll"
cp "$out/match/package.blood" "$dest/fresh/"
cp "$report/increment.blood" "$dest/fresh/main.blood"
(cd "$dest/fresh" && "$BLOOD" build --release --opt 3 --lto full -o "$PWD/bench")
ruby "$report/fresh.rb" "$BASELINE" "$out" "$dest/fresh/bench" > "$dest/fresh.csv"
ruby "$suite/addloops/batches.rb" "$BASELINE" "$out" > "$dest/batches.csv"
ruby "$report/shift_cpu.rb" "$BASELINE" "$out" > "$dest/shift-cpu.csv"
RUNS=35 MS=18 FILTER='^shl-(256|1024|4096)-' ruby "$suite/run.rb" > "$dest/shifts.csv"
RUNS=30 MS=20 FILTER='^shl-(256|1024|4096)-' ruby "$suite/run.rb" > "$dest/confirm-shifts.csv"
RUNS=30 MS=17 FILTER='^(parse-(256|1024)-|xor-(256|4096)-|shl-(256|1024)-)' ruby "$suite/run.rb" > "$dest/controls.csv"
RUNS=100 FILTER='^increment$' ruby "$suite/run.rb" > "$dest/increment.csv"
WIDE_WIDTHS=1 RUNS=35 MS=18 FILTER='^xor-(960|1024|1088)-' ruby "$suite/run.rb" > "$dest/xor.csv"
SHIFT_PARSE_WIDTHS=1 RUNS=12 MS=11 FILTER='^shl-' ruby "$suite/run.rb" > "$dest/shift-widths.csv"
RUNS=120 FILTER='^buffer$' ruby "$suite/run.rb" > "$dest/buffer.csv"
(cd "$suite" && sed 's/"Tungsten-Blood. " \* 512/"Tungsten-Blood. " * 4096/' run.rb \
  | RUNS=60 FILTER='^buffer$' ruby -) > "$dest/wide-buffer.csv"
ruby "$suite/dispatch/flow.rb" --run-only > "$dest/flow.csv"
TRANSITIONS=8000000 ruby "$suite/dispatch/flow.rb" --run-only > "$dest/dispatch.csv"
ruby "$suite/dispatch/append.rb" --run-only > "$dest/append.csv"
ruby "$suite/dispatch/append.rb" --run-only --long-byte > "$dest/byte-long.csv"
RUNS=10 MS=12 ruby "$suite/run.rb" > "$dest/results.csv"
FILTER="$(ruby "$report/summary.rb" --repeat-filter "$dest")" RUNS=20 MS=19 ruby "$suite/run.rb" > "$dest/close.csv"
ruby "$report/summary.rb"
```

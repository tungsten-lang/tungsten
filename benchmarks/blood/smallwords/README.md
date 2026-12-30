# Small BigInt products and four-word XOR on Apple M3 Max

[All measurements](MEASUREMENTS.md) · [Earlier study](../placement/README.md) · [Tests](../../../spec/numeric/bigint_small_products_xor_spec.w)

**Clang beat both earlier builds on all three operations.** Both Tungsten backends were
faster than their preceding builds in 30 of 30 paired rounds on each
operation. The final Clang build also beat the earlier fast version
in 23 of 25 rounds on the small multiply and all 25 rounds on the
other two operations.

The [30-round comparison](targets.csv) reports median ns/op.
Percentages are median within-round changes in time, so a negative
number is faster. The last column comes from [25 separate rounds](recovery.csv)
against the earlier fast build.

| Work | Cinder | vs prior | Clang before | Clang now | vs prior | Blood | Clang vs earlier fast |
|---|---:|---:|---:|---:|---:|---:|---:|
| 128 × 128 bits | 7.961 | −6.51% | 7.663 | 7.126 | −7.40% | 15.920 | −3.88% |
| 256 × 256 bits | 10.366 | −17.14% | 11.440 | 9.063 | −21.14% | 26.198 | −19.43% |
| 256-bit XOR | 7.692 | −19.93% | 8.673 | 6.897 | −20.94% | 11.519 | −17.80% |

## Reproducing the losses

[Replaying the unchanged saved executables](reproduce.csv) showed that
the preceding build took 3.75% longer at 128 bits, 2.58% longer at
256 bits and 0.47% longer for XOR on Clang. The earlier study found a
3.48% loss for XOR. In the replay, the preceding build won 14 of 30
XOR rounds, so the size of that loss was hard to reproduce. Cinder
changed by less than 0.2% on all three. The earlier fast baseline is the build saved at
the start of the preceding study. The immediate baseline is the build
saved at its end. Both include working-tree changes outside Git HEAD.

## Placement experiment

The normalized instructions from the backedge target through the
out-of-line result conversion matched for both saved Clang executables.
The multiplication loop moved from 0x100088e84 to 0x100088ef4, or
offset 4 to 52 modulo 64. XOR moved from 0x10008af34 to 0x10008afa4,
offset 52 to 36. Both moved 112 bytes.

The [test-only linker wrapper](layout_cc.rb) moves code inside the
caller by placing 0–15 four-byte NOPs before its first instruction,
before the clock starts. Compensating padding after the function keeps
the total size fixed. The [sweep](placement.rb) verifies all 16 loop
offsets, instructions, branch distances and call target addresses
within a build. It also checks full results and timed checksums. No
padding is added to production binaries.

The final sweeps used 16 shuffled rounds per offset, after a warm-up.
All 1,536 samples passed the result checks. The range is the minimum
and maximum **per-offset median** in ns/op. The last two columns
compare the original offset pair within each sweep, using the median
paired change across rounds.

| Operation | [Before](before.csv) | [After](after.csv) | Moving the old loop | Moving the new loop |
|---|---:|---:|---:|---:|
| 128 × 128 bits, 4 → 52 | 7.312–7.718 | 6.935–7.213 | +3.49% | −0.16% |
| 256 × 256 bits, 4 → 52 | 11.228–11.694 | 8.810–9.176 | +2.33% | +0.02% |
| 256-bit XOR, 52 → 36 | 8.335–9.694 | 6.405–6.459 | +4.15% | +0.16% |

The original placement penalty closely matched the two observed
multiply losses. Offset 52 was slower in 13 of 16 rounds at 128 bits
and 15 of 16 at 256 bits. XOR was sensitive to placement, but the
effect between those two offsets exceeded the small observed loss.
The independently linked binaries also moved callees and branch
targets, so this test cannot attribute the full difference to one
address. The final unpadded executable starts the multiply loop at
offset 8 and XOR at 56. Even the slowest new placement beat the
fastest old placement for each operation.

The first attempt at the sweep ran during severe battery throttling
and was discarded. Both reported sweeps were rerun after the saved
program returned to its usual speed, with idle sleep inhibited during
the run. The offsets describe 64-byte address intervals. The test
does not identify a particular cache, fetch group or predictor.

## Changes

* The [two-word multiply](../../../core/numeric/big_int/limb_kernels.w)
  uses ARM64 carry flags to accumulate the cross terms. The upper word
  of a 64-bit product is at most 2^64 − 2, leaving room for the first
  carry. The four-word routine loads each operand once and keeps four
  partial columns in registers. Each row writes one completed word,
  followed by two paired stores for the remaining four. Both routines
  publish the normalized positive size and return the tagged result.
  Identity squares and products with opposite signs retain their
  existing routes.
* The linked XOR call goes through `__w_bigint_xor_src` to
  [the raw helper](../../../core/numeric/big_int_bitwise.w). It and
  [the typed operator](../../../core/numeric/big_int.w) now select the
  four-word allocation before general sizing. Both use the same two
  vector XORs, inspect the top lane and trim only on cancellation.
  Keeping the variable-width worker out of line reduced the linked
  Clang entry's stack frame from 64 to 32 bytes. Retaining vector
  operations with this smaller entry was faster than all-scalar
  stores or inlining the variable-width work in the trial runs.
* A standalone `## big` multiplication could reference
  `__w_bigint_times_src` without loading its definition. The
  [loader](../../../compiler/lib/loader.w) now recognizes BigInt local
  annotations. The [regression spec](../../../spec/numeric/bigint_small_products_xor_spec.w)
  exercises the annotation without relying on a method send to trigger
  loading. It checks carries, signed products, aliasing, unequal widths
  and cancellation across the inline integer boundary.

## Preserved paths and tradeoffs

In the [main suite](MEASUREMENTS.md), Tungsten via Clang had lower paired
times than Blood on 144 of 144 comparable cases. Cinder led on 143.
The exception was 256-bit decimal formatting, where Cinder took 0.23%
longer and won five of ten rounds. In [25 more rounds](followup.csv)
Cinder took 0.85% less time. Treat that comparison as a tie in practice.
The totals count small differences and include loops that a compiler
can simplify or eliminate. They exclude two dynamic dispatch tests
without a matching Blood program.

| Control | Cinder | vs prior | Clang | vs prior | Blood |
|---|---:|---:|---:|---:|---:|
| [Parse 256 bits](recheck.csv), ns | 25.719 | −0.36% | 22.658 | +0.09% | 26.832 |
| [Parse 1,024 bits](recheck.csv), ns | 94.420 | −0.14% | 90.397 | −0.04% | 149.011 |
| [Single-class dispatch](flow-long.csv), ns | 2.715 | +0.04% | 2.669 | −0.08% | — |
| [Alternating dispatch](flow-long.csv), ns | 3.104 | −0.18% | 2.936 | +0.03% | — |
| [One-byte append](MEASUREMENTS.md#one-byte-appends), ns/byte | 0.0504 | +0.13% | 0.0510 | +0.74% | 0.8824 |

Parsing and dispatch used 20 paired rounds, with eight million transitions
for dispatch. The append figure uses 80 paired rounds of four million
writes. The compiler combines these writes into bulk fills because the
program reserves capacity and observes the buffer after the loop. For
alternating bytes Clang took 3.64% longer at 400,000 writes and 1.63%
less time at four million.

The follow-up also confirmed costs against the preceding Tungsten build.
All of these operations remained faster than Blood.

* Clang took 4.60% and 3.70% longer for 128- and 256-bit squares. The
  [secondary placement sweeps](MEASUREMENTS.md#loop-placement) reproduced
  nearly the same penalty when shifting the **unchanged** old square
  loop from offset 24 to 44 (+4.58% and +3.72%). The new code at those
  offsets showed +4.49% and +4.29%. These squares use a separate kernel.
* Wide XOR took 5.20%, 3.95% and 1.26% longer on Clang at 1,024, 4,096
  and 16,384 bits. On Cinder the differences were +2.90%, +4.17% and
  +2.03%. At both widths tested in the placement sweeps, even the fastest
  new Clang placement was slower than the fastest old one. Changing only
  the caller's offset from 36 to 56 on the new build cost 0.33% and
  0.02%. In the linked code the four-word entry restores its registers
  and branches to the variable-width worker, which saves registers again.
  The sweeps cannot isolate the cost of that transfer from callee layout.
* Cinder took 3.84% longer for 256-bit addition and 2.39% longer for
  256-bit squaring. The Clang placement experiment does not establish
  a cause for Cinder.

## Verification

The clean checkout at f6b81897c, the original working tree and the
final strict release build all reported `VERIFIED stage 1 .ll == stage 2 .ll`.
The subsequent merge into HEAD changed Satori files only. The call
contract check passed for 440 runtime declarations and 1,578 foreign
targets. The three removed foreign call sites no longer appear in
the generated manifest.

* The 28 focused runs covered the new spec, general bitwise arithmetic,
  polymorphic dispatch, decimal parsing and short literal appends on
  Cinder, Clang, the interpreter and Ruby. Native runs added two
  100,000-pair differential checks and two reopened-operator checks
  on each backend.
* [Full product checks](../lifetimes/check.rb) and [XOR checks](check.rb)
  compared every word with Ruby for 768 products and 384 XOR results
  on each measured binary. The IR checks also verify pool selection,
  multiply counts, paired loads, the shared XOR path and separation of
  the variable-width code.
* The other release checks included 1,000 decimal parses, 88 shifts,
  864 quotients, eight increment cases, 66 cyclic reads and 24 literal
  append cases per backend.

## Reproducing the comparison

The test used an Apple M3 Max, Homebrew Clang 23.1.7 and the same Blood dev
[82cf7ebe](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff)
release programs as the [preceding study](../placement/README.md). All
eight Blood inputs and package manifests were compared byte for byte.
Clang here means Tungsten's WIRE → LLVM → Clang backend. The Cinder
column is the same Tungsten program compiled by the direct backend.
The BigInt loop cycles through four operands and a fixed second operand.
Each executable prints all four results for the correctness run and
accumulates the low 24 bits in the timed loop.

The working tree contained changes from several earlier comparisons.
The two historical baselines are the actual saved executables at the
start and end of the preceding study. To repeat the experiment, save
each build before changing it. The benchmark drivers expect matching
`w` and `llvm` files in the baseline directory and the corresponding
dispatch and append subdirectories. Run from the checkout root.

```sh
bin/tungsten build --release --strict --no-bits
report=benchmarks/blood/smallwords
export TUNGSTEN_INCREMENTAL=0
export BASELINE=/path/to/preceding-build BASELINE_LLVM=1
export DISPATCH_BASELINE="$BASELINE"
export TUNGSTEN_LL_DIR="$PWD/build/smallwords/ir"
mkdir -p "$TUNGSTEN_LL_DIR"
ruby benchmarks/blood/build.rb w llvm
export M3_MAX_IR="$TUNGSTEN_LL_DIR/match.ll"
ruby benchmarks/blood/lifetimes/check.rb
ruby "$report/check.rb"
filter='^(xor-256-256|mul-128-128|mul-256-256)$'
RUNS=30 MS=20 FILTER="$filter" ruby benchmarks/blood/run.rb
BASELINE=/path/to/earlier-build RUNS=25 MS=20 FILTER="$filter" ruby benchmarks/blood/run.rb
RUNS=10 MS=12 ruby benchmarks/blood/run.rb
filter='^(format-256-256|square-(128-128|256-256)|xor-(1024-1024|4096-4096|16384-16384)|add-256-256|shl-1024-1024)$'
RUNS=25 MS=16 FILTER="$filter" ruby benchmarks/blood/run.rb
```

Use the [dispatch drivers](../dispatch/README.md) for calls, branches
and literal writes. To reproduce the placement test, run the following
on each revision, with a fresh directory for the variants. The wrapper
uses the regular release compiler's shard flags and link arguments.

```sh
export LAYOUT_DIR="$(mktemp -d)"
export LAYOUT_CLANG="$(bin/commands/toolchain.sh cc)"
export LLVM_OBJDUMP="$(dirname "$LAYOUT_CLANG")/llvm-objdump"
TUNGSTEN_CC="$PWD/$report/layout_cc.rb" TUNGSTEN_BACKEND=clang \
  TUNGSTEN_SHARD_CACHE=0 TUNGSTEN_INCREMENTAL=0 \
  bin/tungsten --release -o "$LAYOUT_DIR/match-clang" build/blood/match.w
ruby "$report/placement.rb" "$LAYOUT_DIR" build/blood/llvm
ruby "$report/placement.rb" --controls "$LAYOUT_DIR" build/blood/llvm
```

Run `ruby benchmarks/blood/smallwords/summary.rb` to validate the saved
CSV files and regenerate the [measurement tables](MEASUREMENTS.md)
on standard output.

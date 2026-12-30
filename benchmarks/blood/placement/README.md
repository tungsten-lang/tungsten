# Five regressions and code placement on Apple M3 Max

[Paired measurements](MEASUREMENTS.md) · [Previous report](../margins/README.md) · [Blood source](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff)

All five workloads recovered the time lost in the previous comparison.
Both backends recorded lower median paired times than Blood in **144 of
144 matched cases**. The narrowest leads were 2.28% for Cinder on the
sieve and 4.27% for Clang on Collatz. These are measurements of this
suite on one machine. Several programs admit whole-loop reductions.

The table uses the [25-round arithmetic run](targets.csv) and the
[20-round, eight-million-transition run](flow-long.csv). Times are
medians. The final two columns give median **within-round** changes in
time on the affected backend. Negative means faster.

| Work | Backend | Unit | Before | Cinder | Clang | Blood | vs before | vs earlier fast build |
|---|---|---|---:|---:|---:|---:|---:|---:|
| Sparse switch from bit 15 | Cinder | ns/transition | 1.218 | 1.089 | 0.809 | 1.374 | −11.18% | −3.35% |
| 500,000 increments | Cinder | µs total | 849 | 5.375 | 5.416 | 11,177 | −99.39% | −99.36% |
| 1,024 ÷ 992 bits | Clang | ns/op | 4.682 | 5.347 | 3.984 | 30.55 | −15.29% | −9.22% |
| 4,096 ÷ 4,064 bits | Clang | ns/op | 4.722 | 4.966 | 3.592 | 82.39 | −23.86% | −19.00% |
| 16,384 ÷ 16,352 bits | Clang | ns/op | 4.707 | 5.304 | 3.882 | 300.26 | −16.86% | −10.38% |

“Before” means the saved executables from the end of the previous
comparison. Replaying them against that comparison's starting build
reproduced the losses of [8.76% on the switch](reproduce-flow.csv),
[3.20% on increment and 5.89–6.31% on the divisions](reproduce.csv).
The final column pairs the new code directly with that earlier fast
build in [separate arithmetic](recovery.csv) and [flow](recovery-flow.csv)
runs. The [fresh starting build](starting.csv) and its [flow run](starting-flow.csv)
also capture the effects of rebuilding the current working tree.
The checkout was already modified. A concurrent change to ARM64
four-limb divisors landed during the investigation (f6b81897c).
That code handles different operands from the three equal-length
cases. The timings compare whole builds and include any layout
effects of linking the changed runtime.

## How much did alignment explain?

I varied placement independently of the hot instructions. Each executable
has 0–15 four-byte NOPs at the entry of the enclosing function, before
its clock read. The test used a private copy of Cinder and the emitted
Clang assembly. Production builds contain no experimental padding.
The [disassembly check](windows.rb) measured the actual address of the
window in the linked executable, checked all 16 offsets modulo 64 and
compared instructions across the variants after normalizing branch targets.
The [runner](offsets.rb) checked full increment results, switch state
and quotient checksums in randomized order with one warm-up and 16
timed rounds per placement. The two sweeps cover 2,560 timed samples.

[Starting sweep](offsets.csv) · [Final sweep](after.csv) · [Medians at each offset](MEASUREMENTS.md#address-sweep)

| Median range across the 16 placements | Starting | Final |
|---|---:|---:|
| Sparse switch, ns/transition | 1.179–1.451 | 1.044–1.125 |
| Four million increments, µs total | 6,666–6,785 | 4.65–6.15 |
| Divide 1,024 bits, ns/op | 4.430–4.734 | 3.876–3.897 |
| Divide 4,096 bits, ns/op | 4.434–4.736 | 3.479–3.496 |
| Divide 16,384 bits, ns/op | 4.432–4.722 | 3.744–3.765 |

* **Sparse switch.** With an identical 37-instruction window, the initial
  version took 1.179–1.451 ns per transition. The earlier fast executable
  tested the bit at byte 56. The slower version tested it at byte 44 and
  combined the shift and extraction. Placement clearly matters here.
  The final version uses a single extraction and puts the bit test at
  byte 56 in the main executable. The sweep measures the layout across
  all offsets, including unfavorable ones.
* **Increment.** Moving the same 34 instructions changed the median
  from 1.667 to 1.696 ns per addition over four million trips. That small
  range cannot account for the larger short-run swings. The previous
  loop guarded a mutable BigInt on every trip. The new timing covers
  the complete workload, including construction of the 4,097-bit seed.
  It measures a loop reduction. It does not predict the cost of 500,000
  individually observable additions.
* **Division.** Moving the 61-instruction caller put roughly 6% more time
  on all three sizes at offsets 56 and 60. The actual fast and slow
  callers started at offsets 0 and 4. Both offsets were fast in the
  controlled sweep. The placement of other functions and of branch
  targets can also change when linking. This experiment establishes
  sensitivity but cannot attribute the original division losses to
  caller alignment alone. A trial that merely bypassed a call wrapper
  left almost all of the gap intact.

## Implementation

* [Cinder ARM64](../../../bits/tungsten-cinder/lib/ll_a64.w) moves an
  empty default arm next to the shared join on the Apple M3 schedule.
  A clear bit jumps straight there and the default falls through into
  the join. A set bit still runs the full comparisons. Negative keys
  and keys above 63 can alias a bit but cannot select the wrong arm.
  The layout requires a short contiguous run of empty arms and a small
  join. Block IDs and PHI operands stay intact.
* [WIRE ownership](../../../compiler/lib/ownership.w) recognizes a
  counted loop whose only effects are an integer literal add and a
  unit advance of a private index. A runtime tag check protects dynamic
  operands. Each batch is bounded by the largest positive inline integer
  divided by the step. The unsigned difference handles ranges crossing
  zero. The original add, ownership release and exit test remain in
  place. Observable work, escaping state, reopened integer operators
  and nontrivial bounds keep their ordinary iteration semantics.
* [Cinder register allocation](../../../bits/tungsten-cinder/lib/ll_parser.w)
  counts distinct loop headers when estimating depth. The two release
  paths in a counted update can both return to the same header. Treating
  them as nested loops overvalued a temporary and spilled a stride used
  elsewhere in the function. The intermediate sieve took about 8.8 ms.
  The final inner loop again keeps its stride in a register.
* For macOS ARM64, [typed division](../../../core/numeric/big_int.w)
  tail-calls a [short quotient routine](../../../core/numeric/big_int/limb_kernels.w)
  for equal limb counts of at least two. A leading divisor word of
  at least 2^31 bounds the quotient below 2^33. The code computes the
  top-pair remainder, tries one and two add-backs independently and
  returns the signed inline result. The original operands stay live for
  the exact fallback when the leading word is small or lower limbs
  could change the answer. The benchmark reuses one divisor and four
  dividends. General division with changing lengths or a larger
  quotient has different costs.

## Controls and interpretation

The 20-round [control run](recheck.csv) measured 256-bit decimal parsing
at 25.34 ns with Cinder, 22.51 ns with Clang and 26.37 ns with Blood.
The changes versus the preceding Tungsten executables were +0.15% and
+0.18%. The sieve took 6.62 and 6.51 ms, versus 6.75 ms for Blood.
The [long dispatch run](flow-long.csv) changed by less than 0.2% on
both single-class and alternating receivers on both backends. These two
dynamic dispatch cases have no matching Blood program and are excluded
from win counts. The switch starting at [bit 25](flow-25.csv) improved
13.54% on Cinder. At [bit 4](flow-4.csv) the change was +0.66%.

Across [80 paired rounds per variant](MEASUREMENTS.md#one-byte-appends-across-all-four-batches),
the median time for four million single-byte writes was 0.0500 ns per
logical write with Cinder and 0.0496 ns with Clang, versus 0.886 ns
with Blood. Cinder changed +0.78% and Clang −1.40% on this workload.
The shorter 400,000-write version rose 2.85% on Cinder. These programs
reserve space and observe the buffer after the loop, allowing the
compiler to combine repeated writes into a bulk fill.

The [full run](results.csv) also showed a 5.13% increase for Cinder's
4,096-bit left shift. The [20-round repeat](followup.csv) measured
−0.08%. Three smaller increases on Clang persisted in the repeat.
The 256-bit XOR took 3.48% longer. The 128- and 256-bit products took
3.77% and 2.50% longer. All three remained faster than Blood.

Clang here means Tungsten's LLVM backend. The runs used macOS 27.3.1,
LLVM 23.1.7 and the [pinned Blood release build](../lifetimes/README.md#blood-build)
at 82cf7ebe. All eight Blood inputs and package files matched that build
byte for byte. The Tungsten benchmark source was unchanged. Executables
ran in rotating order with matched inputs and trip counts. A small lead
can change sign on another run. A clock reading of zero means a workload
completed below the timer's resolution.

## Verification

Both the clean starting HEAD (c01984e09) and the final strict release
build printed `VERIFIED stage 1 .ll == stage 2 .ll`. The regression
coverage includes [ownership and batching](../../../spec/compiler/loop_add_reuse_spec.w),
[quotient boundaries](../../../spec/compiler/bigint_division_paths_spec.w),
[register weights and M3/M5 selection](../../../bits/tungsten-cinder/spec/scalar_peephole_spec.w)
and native [PHI and key checks](../../../bits/tungsten-cinder/spec/fixtures/scalar.c)
at O0, O2 and O3. The M5 check selects the target in the emitter on
the M3 host. It does not measure M5 hardware.

The [independent check](check.rb) verified eight counts and 864 complete
signed quotients per backend with Ruby integers. With the emitted spec IR
it also checks the capped batch, integer tag guard and observable scalar
loop. The previous parsing, product, shift, flow and literal checks passed.

## Reproduction

Use the linked Blood build and point `WORK` at its directory. For paired
runs, save the previous build/blood output in `PREVIOUS` before rebuilding.
Use a second saved directory from before the preceding optimization pass
for the recovery comparison. Omit the baseline variables to time only
the three current executables.

```sh
bench=benchmarks/blood
here="$bench/placement"
export BLOOD="$WORK/blood" BLOOD_STD_STORE="$WORK/std-store"
export BASELINE="$PREVIOUS" BASELINE_LLVM=1 DISPATCH_BASELINE="$PREVIOUS"
export LLVM_OBJDUMP="$(dirname "$(bin/commands/toolchain.sh cc)")/llvm-objdump"
bin/tungsten build --strict --release --no-bits
mkdir -p "$WORK/ir"
TUNGSTEN_LL_DIR="$WORK/ir" ruby "$bench/build.rb" w llvm blood fma
ruby "$here/check.rb"
RUNS=25 MS=20 FILTER='^(increment|div-1024-992|div-4096-4064|div-16384-16352)$' ruby "$bench/run.rb"
for shift in 4 15 25
do
  CASE_SHIFT=$shift ruby "$bench/dispatch/flow.rb"
done
TRANSITIONS=8000000 ruby "$bench/dispatch/flow.rb" --run-only
RUNS=20 MS=18 FILTER='^((parse|shl)-(256-256|1024-1024)|read-.*|sieve|render|gather|dot|mul-128-128|mul-256-256)$' ruby "$bench/run.rb"
for group in "" --pairs --alternating
do
  ruby "$bench/dispatch/append.rb" $group
  ruby "$bench/dispatch/append.rb" $group --long-byte --run-only
done
RUNS=10 MS=12 ruby "$bench/run.rb"
RUNS=20 MS=18 FILTER='^(shl-4096-4096|append|mul-128-128|mul-256-256|xor-256-256|sub-65536-65536)$' ruby "$bench/run.rb"
OUTPUT="$WORK" ruby "$here/repeat.rb"  # requires DISPATCH_BASELINE
ruby "$here/summary.rb"  # verify and render the archived CSVs
```

For the separate alignment experiment, build one directory of variants
per version. The prefix is measured in instructions. The experiment
used the following steps.

1. Retain the release IR for the match and flow programs. In a scratch
   copy of Cinder, emit the requested number of NOPs just before
   `emit_prologue()` for the function named by the `w:other` or
   `w:measure` alias. Compile each module with `-O3 -mcpu=native --no-debug --lto`
   and `TUNGSTEN_SHARD_CACHE=0`. Save each `CINDER_SYMBOL_MAP` next to
   its executable as `match-N.map` or `flow-N.map`.
2. For Clang, capture the release compiler's shard IR and link command.
   Compile the shard defining `w:big_ops` to assembly with the original
   optimization flags. Insert the same prefix immediately after the
   function label. Assemble it and relink with the other objects and
   runtime unchanged.
3. Name the executables `match-N`, `flow-N` and `div-N` for N from 0 to 15.
   Run the following in each directory of variants. The disassembly
   markers are specific to the two versions in this report.

```sh
ruby "$here/windows.rb" "$variants" > "$variants/windows.csv"
ruby "$here/offsets.rb" "$variants" > "$variants/times.csv"
```

# Cinder on M3 Max after the indexed-loop and ownership changes

**The dot-product regression is fixed.** On the original data Cinder
took 6.29 ms, down from 16.07 ms. The larger win was a 5.02× improvement
for repeated increment of a 4,096-bit accumulator. Independent BigInt
addition and subtraction saw little change.

[All 136 cases](MEASUREMENTS.md) · [LLVM IR](ir.txt) · [Linked machine code](assembly.txt) ·
[Carry and borrow kernels](limbs.txt) · [Previous pass](../native/README.md) ·
[Blood internals](../native/BLOOD.md) · [Reproduction](#validation-and-reproduction)

## Performance

Apple M3 Max, 64 GiB, arm64 macOS 27.3.1. Both Tungsten backends used
release builds. Clang 23.1.7 compiled the changed Tungsten sources.
Blood v0.0.22 (`0d07ddc`) used release O3 and full LTO. Previous means
the saved Cinder release immediately before these changes, including
the earlier ownership and limb work. Each workload ran 12 times per
program with rotating execution order. The main suite shuffles the
cases within each round. Times are medians. Gain is the median of the
paired previous/current Cinder ratios, so it can differ from the ratio
of the displayed medians. These are local timings on a shared machine.

### Elapsed milliseconds for fixed amounts of work

| Workload | Previous | Cinder | Clang | Blood | Gain |
|---|---:|---:|---:|---:|---:|
| 15M indexed gathers | 17.19 | 13.40 | 14.50 | 16.89 | 1.30× |
| 10M indexed updates | 12.17 | 9.00 | 9.52 | 11.68 | 1.35× |
| 5,000 dots of 4,096 f64 pairs | 16.07 | 6.29 | 15.88 | 15.90 | 2.55× |
| 5,000 fractional dots | 16.03 | 15.37 | 15.88 | 15.91 | 1.04× |
| Recursive Fibonacci, n = 34 | 22.70 | 14.48 | 15.13 | 15.86 | 1.58× |
| 500k BigInt increments | 9.81 | 1.97 | 0.99 | 11.51 | 5.02× |
| 2M dense map hits | 2.85 | 2.85 | 2.80 | 3.64 | 1.01× |
| 2M sparse hits | 7.57 | 8.32 | 16.52 | 3.83 | 0.91× |
| 2M mixed hits and misses | 26.60 | 8.54 | 25.57 | 16.24 | 3.12× |
| 800k decimal appends | 22.58 | 9.30 | 9.35 | 6.65 | 2.43× |

All 12 rounds favored the new compiler for gather, update, the original
dot, recursion, increment, mixed map and decimal output. **Sparse hits
regressed in all 12 rounds.** Avoiding a hard-to-predict miss branch
adds work even when every key is present. Dense hits bypass this path.
The [three additional controls](controls.csv) use a table of 4,096
odd keys starting at 8,193 and a separate preallocated output sink.
The [fractional control](fractional.csv) adds 0.1 to each right-hand
element and compiles identical current frontend IR with each Cinder
version. The ordered fallback won 11 of 12 rounds. A Ruby reference
checks the integer conversion of the final sum. The spec separately
checks exact f64 answers.

The [longer dot check](dot.csv) ran 10,000 dots per process and rotated
five programs over 15 rounds. Median process CPU time was 31.75 ms
for the version before the regression, 34.32 ms for the immediate
baseline, **15.05 ms for current Cinder**, 34.10 ms for Clang and
33.79 ms for Blood. Current Cinder won all 15 pairs against the
immediate baseline. The [14-case CPU check](cpu.csv) also confirmed
1.27× for updates, 1.52× for recursion and 3.79× for increment. CPU
time includes startup and parsing, unlike the elapsed kernel timings.

### BigInt nanoseconds per operation

| Operation and bits | Previous | Cinder | Clang | Blood |
|---|---:|---:|---:|---:|
| Add 256 | 8.98 | 8.58 | 8.16 | 14.75 |
| Subtract 256 | 9.01 | 9.08 | 7.91 | 12.94 |
| Add 1,024 | 9.91 | 9.81 | 9.00 | 20.53 |
| Subtract 1,024 | 10.69 | 10.66 | 8.97 | 20.71 |
| Add 4,096 | 22.66 | 22.24 | 18.82 | 43.96 |
| Subtract 4,096 | 23.98 | 24.04 | 20.22 | 60.43 |
| Add 65,536 | 295.42 | 296.52 | 293.74 | 742.74 |
| Subtract 65,536 | 298.79 | 297.25 | 294.24 | 1,047.37 |
| Multiply 1,024 | 102.11 | 102.70 | 93.78 | 177.91 |
| Divide 4,096 by 2,048 | 294.47 | 300.52 | 306.44 | 1,528.39 |
| Shift 256 left by 13 | 15.97 | 16.95 | 9.02 | 13.48 |
| Remainder 1,024 by 992 | 51.41 | 53.92 | 48.27 | 27.46 |

Peak RSS for 1,024-bit Cinder addition was 2.59 MiB at both 10,000 and
500,000 operations, including startup and input parsing. The
[memory run](memory.csv) took eight samples per cell.

Across the [120 main cases](results.csv) and [16 divisor controls](divisors.csv),
Cinder had a lower median paired time than Blood in 118 cases and Clang
in 24. Six paired speedups exceeded 1.05×. Two cases took over 5% longer.
The additional sparse, mixed, decimal and fractional controls are outside
those counts. These cases sample many sizes of the same algorithms, so
the counts do not predict a particular application's performance.

### Rechecking the slower cases

The [longer rerun](results-recheck.csv) confirmed about 7% extra time
for both the 256-bit shift and the 1,024 by 992-bit remainder. I also
compiled the current release IR with the previous Cinder backend. In
[this comparison](backend.csv) the shift difference persisted at
15.57 vs 16.72 ns, while the remainder difference narrowed to 52.56 vs
53.33 ns. The apparent 1.08× gain for 1,280-bit multiply also disappeared
with the common frontend.

The instructions in the arithmetic driver, the BigInt left-shift and
remainder methods and the runtime left-shift wrapper match after
normalizing relocation targets. The runtime remainder routine also
has a different address offset following ADRP. Code placement or callees
could account for the remaining differences. These checks do not establish
a cause. A good follow-up would vary function alignment across builds
and inspect the allocation and dispatch callees.

## What changed in the generated code

The [linked ARM64 excerpts](assembly.txt) show the previous and current
Cinder code and the current Clang lowering. The [limb comparison](limbs.txt)
checks the actual instruction words, including the return.

### Indexed arrays

The previous update loop used 23 instructions per iteration. It loaded
the array's data pointer and start offset, reloaded the element immediately
after storing it, and read and wrote the running sum on the stack. The new
loop has 12 instructions, one element load, one store and no stack traffic.
The Clang loop uses 33 instructions for four updates with independent sums.

[Cinder's local allocator](../../../bits/tungsten-cinder/lib/ll_a64_indexed.w)
splits the live ranges at loop entry and exit. It keeps three loop-carried
values and the bound in registers, reuses a register after its last read,
and moves constants and typed array descriptor reads after the zero-trip
guard but before the repeated body. It can fuse a multiply and add, extract
the index with UBFX, and defer masking the state until exit when the high
bits cannot affect any other use. It currently targets short two-block,
call-free i64 loops with a variable bound. Unsupported accesses, side
effects or register pressure leave ordinary code generation in place.

The [value numbering pass](../../../bits/tungsten-cinder/lib/ll_opt.w)
now identifies a zero-offset duplicate of a dynamic address with the
original SSA value. This lets existing store forwarding reuse the value.
A possibly aliasing store still invalidates that knowledge.

### Ordered dot products

The benchmark stores integer-valued data in two f64 arrays. A general
floating-point reassociation would change some results. In the
[O3 reduction](../../../bits/tungsten-cinder/lib/ll_a64_loops.w), a group
of eight products can be added in parallel only when all rounded products
are integral with magnitude below 2^30. The seed must be a nonnegative
integer below 2^52, excluding negative zero, and the length must be between
32 and 2^20. Every partial sum then has magnitude below 2^52 + 2^50,
within the exact integer range of f64. NEON comparisons validate the
group before the accumulator or pointers advance. If the check fails,
the same group and the rest of the loop use ordered scalar FMUL and
FADD. Paired loads and odd tails preserve order. No fast-math flag or
fused arithmetic is needed.

### Maps and decimal output

The [integer lookup](../../../bits/tungsten-cinder/lib/ll_a64.w) combines
fingerprint and empty-slot matches across 16 control bytes. It masks
the slot index before the dense loads on a miss and selects tagged zero
for the integer conversion. A matching fingerprint still requires a full
key comparison. Tombstones, collisions and mixed key types have fallback
paths. The dense ordinal check remains first.

[WIRE](../../../compiler/lib/compiler.w) can now replace a decimal
conversion consumed by a typed StringBuffer append, length or byte access
with the machine integer and its width. The [runtime writer](../../../core/runtime/strings.w)
reserves space and fills digits backwards in pairs. An escaping string
or a reopened conversion keeps normal dispatch. The instrumented
[seven-digit append](../../../spec/compiler/decimal_observers_spec.w)
used zero heap allocations and zero buffer copies with an existing
preallocated buffer. Growth can still allocate. The output benchmark
checks the total byte count. The spec compares the actual bytes, including
signed limits, multiple consumers, buffer growth and a Unicode prefix.

### BigInt and recursion

Isolating one-word arithmetic in [limb helpers](../../../core/numeric/big_int/limb_kernels.w)
reduced the Cinder dispatcher frames from 320 to 144 bytes for addition
and 176 to 144 bytes for subtraction. Clang can still branch to a helper
before creating a frame. The inner 16-limb kernels still match Clang
byte for byte at 42 instructions each.

The [ownership pass](../../../compiler/lib/ownership.w) recognizes a
single-use loop accumulator updated by a positive integer literal.
The [runtime](../../../core/runtime/bigint_rt.w) checks for a unique
positive heap value distinct from the borrowed seed, including its sign
alias. It updates the low limb only if no carry is required. The normal
arithmetic and lifetime paths handle all other cases. This is why
incrementing one accumulator can improve much more than materializing
independent sums.

For a pure internal two-call recurrence over wrapping i64, the
[recursive lowering](../../../bits/tungsten-cinder/lib/ll_a64.w) can
fold the second call into a backedge when the combining operation is
associative. The tree example now has one recursive BL, a 32-byte frame
instead of 64 bytes, and a base case that never touches the stack.
It still computes the original exponential recurrence.

### Typed array borrowing

[Alias scope selection](../../../compiler/lib/lowering/definitions.w)
groups typed array parameters together. Passing the same array twice
is legal. A fresh single-assignment allocation can have a separate
scope and local aliases inherit the scope of their source. This applies
to methods as well as functions. In the [overlap test](../../../spec/compiler/borrowed_array_scope_spec.w)
the emitted IR gives both parameters and their borrowed alias the same
scope, with a different scope for scratch and its alias. This change
removes an unsound disjointness assumption. The timings do not isolate
its effect.

## Validation and reproduction

The clean baseline and changed strict builds both reported
`VERIFIED stage 1 .ll == stage 2 .ll`. The scalar fixture passed at
O0, O2 and O3. [Code generation assertions](../../../bits/tungsten-cinder/spec/scalar_peephole_spec.w)
check the indexed loop's memory operations and the recursive call count.
The [C and LLVM fixtures](../../../bits/tungsten-cinder/spec/fixtures/scalar.ll)
also exercise aliasing, zero trips with a null descriptor, two entry
edges, a negative start offset, a small immediate addend and live exit
values. The final addend fix produced identical disassembly for the four
Cinder benchmark programs.

Twelve focused release specs passed under each native backend, including
[ordered dots](../../../spec/compiler/ordered_dot_spec.w),
[retained BigInt history](../../../spec/compiler/loop_add_reuse_spec.w),
[map collisions](../../../spec/compiler/hash_group_probe_spec.w) and array
aliasing. Both native backends passed the two lifetime tests. The decimal
spec also passed in the Tungsten interpreter and Ruby. An additional Ruby
run of `bigint_mutate_unique_spec.w` fails at `reader.call()` on an integer,
also reproduced at clean `dec63f039`. The compiled and Tungsten interpreter
runs passed. Only focused tests were run locally.

Start with [Blood setup](../README.md#reproduce) and the
[previous release](../native/README.md#reproduction). Before changing the
compiler, save the previous executables under `$BASELINE` as `w`,
`divisors/w`, `controls/cinder` and `bin/cinder`. For the optional longer
dot comparison, `PRE_REGRESSION` points to the still earlier main executable
from the [first rerun](../after/README.md). Those are saved development
builds without separate Git commits. The main Tungsten benchmark sources
matched byte for byte. Run the following from the checkout root.

```sh
bin/tungsten build --strict --release --no-bits
export RUNS=12 MS=12 TUNGSTEN_INCREMENTAL=0
bench=benchmarks/blood
out="$PWD/build/optimized-report"
mkdir -p "$out/ir"
TUNGSTEN_LL_DIR="$out/ir" CINDER_SYMBOL_MAP="$out/w.map" ruby "$bench/build.rb" w llvm blood fma
DIVISORS=1 ruby "$bench/build.rb" w llvm blood fma
ruby "$bench/native/controls.rb" --build-only
ruby "$bench/optimized/fractional.rb" --build-only
OBJDUMP="$(brew --prefix llvm)/bin/llvm-objdump" ruby "$bench/native/inspect.rb" \
  build/blood/w "$out/w.map" build/blood/llvm > "$out/limbs.txt"
python3 "$bench/memory.py" > "$out/memory.csv"
DIVISORS=1 ruby "$bench/run.rb" > "$out/divisors.csv"
ruby "$bench/run.rb" > "$out/results.csv"
ruby "$bench/native/controls.rb" --run-only > "$out/controls.csv"
python3 "$bench/native/cpu.py" > "$out/cpu.csv"
ruby "$bench/compare.rb" "$out" > "$out/MEASUREMENTS.md"
ruby "$bench/optimized/fractional.rb" --run-only > "$out/fractional.csv"
python3 "$bench/optimized/dot.py" > "$out/dot.csv"
MS=36 FILTER='^(rem-1024-992|shl-256-256)$' ruby "$bench/run.rb" > "$out/results-recheck.csv"
TUNGSTEN_ROOT="$PWD" TUNGSTEN_SHARD_CACHE=0 "$BASELINE/bin/cinder" compile -mcpu=native -O3 --no-debug --lto "$out/ir/match.ll" -o "$out/w"
BASELINE="$out" MS=32 FILTER='^(shl-256-256|rem-1024-992|mul-1280-1280)$' ruby "$bench/run.rb" > "$out/backend.csv"
ruby scripts/budgets/check.rb spec/compiler/decimal_observers_spec.w
```

# Cinder, Clang and Blood on the M3 Max

**The two 16-limb arithmetic kernels now match Clang byte for byte.**
The complete 1,024-bit loops improved 1.89× for addition and 1.87× for
subtraction over the [previous Cinder build](../after/README.md). Relative
to Clang the median paired time ratios are 1.05× and 1.18×. The remaining
difference includes the dispatcher, result lifetime and observation.

[All 136 cases](MEASUREMENTS.md) · [Linked instructions](limbs.txt) ·
[Blood internals and worker scaling](BLOOD.md) · [Reproduction](#reproduction)

## Measured changes

Apple M3 Max, 64 GiB, macOS 27.3.1, arm64. Cinder and Homebrew Clang
23.1.7 compile the same Tungsten programs in release mode. Blood v0.0.22
uses release O3 with full LTO. The old Cinder programs already include
the initial lifetime fix, M3 Max crossover and SIMD work. I reran those
binaries alongside the new ones in 12 rounds, rotating the order of the
four programs and shuffling cases. Full arithmetic fixtures and timed
checksums passed. Other CPU-intensive processes were active throughout.
Compare within these rounds. The earlier report used different conditions.

Times are medians. Gain is the median of the old/new ratios within rounds.
Cinder/Clang below one means Cinder was faster. The ratios can differ
from ratios of the displayed medians. The complete results include the
middle 50% of paired gains and counts of wins.

### BigInt operations in nanoseconds per iteration

| Operation and bits | Previous | Cinder | Clang | Blood | Gain | Cinder/Clang |
|---|---:|---:|---:|---:|---:|---:|
| Add 256 | 22.90 | 13.04 | 11.83 | 21.08 | 1.77× | 1.12× |
| Subtract 256 | 25.29 | 13.36 | 11.68 | 18.40 | 1.92× | 1.10× |
| Add 1,024 | 27.62 | 14.53 | 13.37 | 27.56 | 1.89× | 1.05× |
| Subtract 1,024 | 28.40 | 15.15 | 12.50 | 28.42 | 1.87× | 1.18× |
| Add 4,096 | 44.00 | 35.19 | 29.98 | 61.48 | 1.23× | 1.19× |
| Subtract 4,096 | 46.76 | 36.80 | 31.94 | 79.43 | 1.29× | 1.13× |
| Add 16,384 | 121.57 | 111.33 | 107.63 | 243.61 | 1.11× | 1.03× |
| Subtract 16,384 | 120.77 | 113.28 | 108.53 | 316.59 | 1.07× | 1.04× |
| Add 65,536 | 460.39 | 448.03 | 440.46 | 983.28 | 1.03× | 1.02× |
| Subtract 65,536 | 463.98 | 449.06 | 445.74 | 1,360.72 | 1.03× | 1.01× |
| Read 1,024 | 6.20 | 4.68 | 2.76 | 1.56 | 1.30× | 1.68× |
| XOR 1,024 | 26.28 | 17.33 | 14.74 | 22.14 | 1.53× | 1.18× |
| Shift 1,024 left 13 | 25.80 | 24.39 | 15.48 | 27.35 | 1.08× | 1.57× |
| Multiply 1,024 | 167.74 | 156.27 | 142.78 | 241.89 | 1.23× | 1.07× |
| Multiply 4,096 | 1,457.56 | 1,328.39 | 1,338.44 | 2,892.93 | 1.02× | 1.03× |
| Divide 4,096 by 2,048 | 482.25 | 465.71 | 479.32 | 1,907.16 | 1.03× | 0.95× |
| Parse 1,024 | 307.63 | 306.98 | 234.46 | 226.73 | 1.06× | 1.26× |
| Format 1,024 | 545.20 | 553.64 | 505.48 | 788.35 | 0.99× | 1.10× |

Peak RSS in the isolated Cinder addition test was 2.64 MiB at 10,000
iterations and 2.62 MiB at 500,000, with eight samples per cell.
The lifetime fix remains effective. [Peak memory](memory.csv) includes
startup and parsing.

### Whole workloads in milliseconds

| Workload | Previous | Cinder | Clang | Blood | Gain | Cinder/Clang |
|---|---:|---:|---:|---:|---:|---:|
| 2M dense map hits | 12.03 | 6.77 | 5.56 | 6.44 | 1.80× | 1.12× |
| 800k decimal length and first byte | 21.87 | 7.61 | 9.00 | 7.94 | 3.03× | 0.88× |
| 15M machine to_f steps | 195.90 | 37.66 | 36.33 | 36.55 | 5.26× | 1.02× |
| 6M signed remainders | 31.52 | 27.32 | 27.24 | 27.34 | 1.16× | 0.99× |
| 20.48M double products | 19.66 | 20.79 | 20.52 | 20.74 | 0.95× | 1.02× |
| 98.3M sequential i64 reads | 11.73 | 13.19 | 12.99 | 11.84 | 0.91× | 1.01× |
| 15M random reads | 23.26 | 23.56 | 18.32 | 21.49 | 0.99× | 1.29× |
| 10M random updates | 17.98 | 17.88 | 13.33 | 15.33 | 1.02× | 1.32× |
| Sieve to 4M | 12.50 | 13.81 | 10.11 | 10.97 | 0.92× | 1.37× |
| Recursive tree, depth 34 | 29.05 | 29.30 | 20.06 | 20.47 | 0.99× | 1.46× |
| 500k BigInt increments | 19.29 | 15.11 | 12.24 | 16.37 | 1.31× | 1.43× |
| Fibonacci 100k | 19.73 | 20.31 | 20.01 | 48.15 | 0.97× | 1.02× |
| Factorial 9k | 6.13 | 6.00 | 4.46 | 7.92 | 1.03× | 1.01× |

Across the [main cases](results.csv) and [divisor controls](divisors.csv),
49 cases had paired gains above 1.05× and 7 took over 5% longer.
Cinder beat Blood in 110 of 136 paired medians and Clang in 22.
Many widths measure the same algorithms. Counting wins gives no estimate
of end-to-end application speedup. Small differences can reflect scheduling
or code placement.

## Where the map and decimal improvements apply

For dense integer keys, [Cinder](../../../bits/tungsten-cinder/lib/ll_a64.w)
and the [runtime](../../../core/runtime/arrays.w) try the integer as a
dense slot index. The unsigned bound and full tagged-key comparison must
both pass. A miss continues through normal lookup, including the existing
SIMD probe. No new hash-table invariant is required.

The [WIRE optimization](../../../compiler/lib/compiler.w) replaces a
machine integer's decimal string only if all consumers observe its length
or bytes. A bit count and an exact power-of-ten comparison give the width.
[Individual digits](../../../core/runtime/strings.w) can be read without
materializing a string. Escapes and reopened methods preserve the ordinary
path. The tests include zero, both signed limits, powers of ten, signed
indices and out-of-range reads.

I also compiled [three controls](controls.rb) separately. The sparse table
has 4,096 odd integer keys starting at 8,193. The mixed case misses about
half the time. The full-output case appends every decimal digit to a
preallocated buffer and checks its final size. All three check their totals
against Ruby. The [12-round medians](controls.csv) are in milliseconds.

| Control | Cinder | Clang | Blood |
|---|---:|---:|---:|
| 2M sparse hits | 10.26 | 23.12 | 5.41 |
| 2M mixed hits and misses | 35.06 | 34.22 | 21.80 |
| 800k full decimal appends | 31.61 | 28.00 | 12.27 |

The next targets are the first candidate and early miss in the general
probe, and direct digit writes into a caller-owned buffer. The dense and
observer results alone would miss both opportunities.

## CPU-time cross-check

The [second driver](cpu.py) ran 12 fresh processes per program and case,
with rotating order, fixed work and different big-integer fixtures. It
uses user plus system CPU time from wait4. These numbers include process
startup and input parsing and largely exclude descheduling. They still
depend on core assignment and frequency. The [raw file](cpu.csv) contains
both process CPU time and the kernel's elapsed time.

| Case | Previous | Cinder | Clang | Blood |
|---|---:|---:|---:|---:|
| add-256, ns/op | 23.17 | 12.80 | 11.92 | 21.13 |
| sub-256, ns/op | 25.57 | 12.98 | 11.71 | 18.15 |
| add-1024, ns/op | 28.37 | 14.84 | 13.83 | 28.11 |
| sub-1024, ns/op | 29.02 | 15.91 | 13.73 | 28.12 |
| add-4096, ns/op | 43.76 | 33.78 | 28.64 | 59.46 |
| sub-4096, ns/op | 46.09 | 35.02 | 29.94 | 80.43 |
| idiv, n=8,000,000, ms | 46.58 | 40.93 | 42.15 | 40.77 |
| map, n=16,000,000, ms | 79.89 | 37.07 | 35.23 | 43.58 |
| render, n=6,000,000, ms | 192.42 | 39.20 | 51.44 | 39.96 |
| dot, n=7,000, ms | 31.63 | 33.59 | 33.83 | 33.06 |
| float_method, n=20,000,000, ms | 273.32 | 53.84 | 54.17 | 54.59 |
| increment, n=1,500,000, ms | 58.52 | 44.37 | 35.85 | 49.66 |
| recursion, n=35, ms | 52.13 | 52.20 | 35.72 | 38.05 |
| update, n=10,000,000, ms | 22.38 | 23.02 | 17.85 | 19.77 |

### Rechecking the slowdowns

I ran the seven cases whose median paired elapsed time rose by more
than 5% again with longer workloads and fresh inputs. This is a
[follow-up sample](recheck.csv) selected after seeing the first results.
The changes below are median paired percentages relative to the previous
Cinder release. Positive means slower.

| Workload | Paired elapsed | Paired CPU | Slower CPU rounds |
|---|---:|---:|---:|
| div-16384-16352 | +7.1% | +5.9% | 7/12 |
| div-16384-8192-cycle | +9.4% | -0.2% | 5/12 |
| dot | +5.8% | +6.0% | 12/12 |
| scan | +11.3% | +0.0% | 6/12 |
| sieve | +9.6% | +3.6% | 6/12 |
| square-2048-2048 | +9.3% | -2.2% | 4/12 |
| square-65536-65536 | +5.1% | +0.3% | 7/12 |

The dot product is the clearest remaining slowdown. It took about 6%
more CPU time in this program even with the spill removed, and landed
close to Clang. The narrow-quotient division result also merits attention,
though it lost only seven rounds. The scan slowdown disappeared in the CPU
check. The two processes can run on different core types or at different
frequencies, even within a pair.

## Following one 1,024-bit result

The [test kernel](../build.rb) reads one of four values, performs ordinary
arithmetic, takes the low 24 bits through an i64 conversion and accumulates
them. During calibration, separate n=4 processes also print all four results
for comparison with Ruby. The leading bits of the 1,024-bit inputs force carry out on
addition and a positive difference on subtraction. These are steady-state
measurements with allocation, observation and release. They do not isolate
the cost of a single ADCS instruction.

**1. The caller.** Both backends consume the same source expressions.
Here is the essential shape of the new LLVM IR with temporary names
shortened. The branch tests both operand tags against `0xfffb`.
The generic branch still calls `w_add` and `__w_int_result_seal`.

```llvm
bidir.fast:
  %sum = call i64 @__w_bigint_plus_src(i64 %a, i64 %b)
  %old = load i64, ptr %slot
  store i64 %sum, ptr %slot
  call void @__w_int_temp_release(i64 0, i64 %old, i64 0, i64 0, i64 0)
  br label %observe
observe:
  %v = load i64, ptr %slot
  %word = call i64 @__w_cast_i64_fast(i64 %v)
  %bits = and i64 %word, 16777215
```

Previously the typed arm also sealed its result. The
[runtime seal](../../../core/runtime/exceptions_io.w) immediately returns
for two integer operands, yet the old linked Cinder caller still branched
to the 416-byte routine. The [ownership pass](../../../compiler/lib/ownership.w)
now skips the redundant seal on this guarded arm. In the mapped diagnostic build
the typed call at `big_ops+0x358` formerly had a seal at `+0x37c`.
In the new executable the typed call is at `+0x35c` and the remaining
seal at `+0x41c` belongs to the dynamic arm.

The [IR helpers](../../../compiler/lib/emitter/primitives.w) expose a
direct drop when the slot has no possible alias operands to check.
The recycler still tests the payload, liveness, sharing and capacity.
A loop also protects its initial value and successor. Cases with alias
operands retain their checks. The i64 cast reads the low limb at offset
16 only after validating the pointer and checking the signed size at
offset 4. The tagged sign flip still applies. This also speeds workloads
such as XOR that only read the low word. It does not imply a faster
bitwise arithmetic kernel.

**2. The operator.** The generic operator dispatches on signs and lengths,
obtains a result buffer, runs the limb worker and normalizes the result.
Cinder can now import the [subtraction finish](../../../core/runtime/bigint_rt.w)
that takes the already computed top word. A nonzero word fixes the length
immediately. The zero case keeps trimming, demotion and sign handling in a
separate routine. Expanding the full allocation and normalization logic at
each width made the dispatcher larger and slower in a trial, so I kept the
cold case out of line.

**3. The fixed-width leaf.** The [source kernels](../../../core/numeric/big_int/limb_kernels.w)
already specify a good schedule. For 16 words, the body has 16 paired
loads, one flag-setting add or subtract, 15 operations using carry and
eight paired stores. The old [Cinder backend](../../../bits/tungsten-cinder/lib/ll_a64.w)
treated the inline assembly like a general call. It allocated a 128-byte
frame, saved x19–x28, stored and reloaded x0–x2, copied them to x20–x22,
then spilled the result on its way back to x0. Clang used the incoming
registers directly.

| Selected machine words | Old Cinder | New Cinder and Clang |
|---|---|---|
| Entry | `a9bf7bfd stp x29,x30,[sp,#-16]!` | `a9401424 ldp x4,x5,[x1]` |
| First input pair | `a94016a4 ldp x4,x5,[x21]` | `a9401424 ldp x4,x5,[x1]` |
| First two addition words | `ab08008c adds`, `ba0900ad adcs` | Identical |
| First two subtraction words | `eb08008c subs`, `fa0900ad sbcs` | Identical |
| Addition result | `cset x19,hs`, move, spill, reload | `9a9f37e0 cset x0,hs` |
| Subtraction result | `mov x19,x15`, move, spill, reload | `aa0f03e0 mov x0,x15` |
| Instructions through RET | 69 each | 42 each |

The [parser](../../../bits/tungsten-cinder/lib/ll_parser.w) now retains the
register constraints. For eligible one-block i64 wrappers Cinder checks
the input order, clobbers, opcodes, scratch destinations and final output
before using the incoming registers. Early-clobber outputs, reordered
inputs, unknown instructions, callee-saved clobbers, frame-pointer builds
and other cases take the existing path. [Regression tests](../../../bits/tungsten-cinder/spec/asm_leaf_spec.w)
exercise both selections. [The complete linked words](limbs.txt) match
Clang byte for byte through both returns.

**Why the whole loop still differs.** The addition dispatcher still reserves
320 bytes including the frame record and saves ten general registers in
Cinder. Clang reserves 64 bytes including six saved general registers and
the frame record. A 4,096-bit operation also uses a different kernel. The
42-word result concerns the two 1,024-bit leaves only. More inlining costs
space. The Cinder test program grew from 2,334,064 to 2,515,696 bytes and
the mapped `big_ops` range grew from `0x40c0` to `0x8670`. Those ranges
cover all generated cases, cold branches and alignment. This is a reason
to measure a smaller shared release path alongside any further inlining.

## Other generated code

- **Signed division.** The recurrence emits `srem i64 %v, 1000000007`.
  Cinder formerly used `9aca0dcb sdiv` then MSUB. Clang used SMULH, an
  add, a shift and sign correction, then MSUB. At O3 Cinder now computes
  an exact reciprocal at compile time for positive non-power-of-two
  divisors, and emits `9b4a7dcb smulh`, `8b0e016b add`, `935dfd6b asr`,
  `8b4efd6b add` and `9b0ab973 msub` for this case. It still materializes
  constants within the loop. [Scalar C checks](../../../bits/tungsten-cinder/spec/fixtures/scalar.c)
  cover the signed limits, exact negative multiples and 10,000 generated
  input pairs against the [IR fixture](../../../bits/tungsten-cinder/spec/fixtures/scalar.ll).
- **Floating point.** A closed, unmodified `to_f` on a proven machine
  integer becomes `sitofp`. The method recurrence retains separate
  multiplication and addition. The explicit cast loop permits contraction.
  Compare Blood's explicit FMA row for that case.
- **Recursion.** Both top-level IR calls are present in the recursive
  source. Cinder emits two BLs, a 64-byte frame and an intervening spill.
  Clang uses a 32-byte frame, one BL and a backwards branch carrying the
  accumulated result. An accumulator transformation needs proof of the
  addition semantics and absence of effects.
- **Random array updates.** The IR loads the backing pointer at offset 16
  and the origin at offset 4. Cinder materializes both generator constants
  and reloads the array descriptor in the loop. Immediately after
  `f900010e str x14,[x8]` comes `f9400108 ldr x8,[x8]`, then a stack
  load and store of the running sum. Clang computes the base once, unrolls
  four iterations and reuses the updated register across the store.
  Hoisting the descriptor requires proving the loop cannot resize or
  rebind it. Reusing that register can preserve ordered stores even when
  indices repeat. Sequential scan performance does not predict this case.
- **Increment.** In the 4,097-bit accumulator loop the second operand is
  a tagged one. Its IR calls `__w_add_fast` and a loop release, so the
  equal-length leaf optimization cannot apply. Reusing the left-hand
  buffer requires uniqueness and a check that the original value is no
  longer observable.

## Keeping the order of floating-point additions

The first rerun exposed a slower dot product. In the combined benchmark
function the loop index had lost its register. The linked loop contained
four loads from `[sp,#0x248]` and one store there per element. Raising
the priority of all two-block inner loops moved the problem to decimal
rendering, so that trial was discarded.

The [ordered dot path](../../../bits/tungsten-cinder/lib/ll_a64_loops.w)
matches a complete read-only, unit-stride loop with separate floating-point
multiply and add. It checks the live uses and initial index and guards a
zero trip before touching the arrays. It processes a remaining odd element
with a scalar multiply and add. It leaves strict-math mode alone. Here is
the complete repeated pair from the release executable.

```asm
3cc10521  ldr     q1, [x9], #16
3cc10582  ldr     q2, [x12], #16
6e62dc21  fmul.2d v1, v1, v2
1e612800  fadd    d0, d0, d1
5e180422  mov     d2, v1[1]
1e622800  fadd    d0, d0, d2
f100056b  subs    x11, x11, #1
54ffff21  b.ne    pairs
```

The scalar adds preserve the original rounding and dependency chain.
The [regression](../../../spec/compiler/ordered_dot_spec.w) exercises
zero trips, odd tails, a nonzero initial value and cancellation that
would change under separate even and odd accumulators.

## Hash correctness

[Hash iteration](../../../core/runtime/hash_rt.w) now registers a cleanup
on entry. Normal completion, exceptions and non-local returns all restore
the previous depth. An overwrite updates the existing value before any
resize or compaction can move the cursor. Deletion leaves a tombstone.
A missing key, including a key deleted earlier in the same traversal,
raises before insertion. Nested iteration continues to protect the outer
cursor after an inner rescue.

[Mutation tests](../../../spec/core/hash_mutation_spec.w) cover these
cases and distinguish `"same"` and `:same`. The Ruby implementation
now treats labels such as `name:` as symbols and keeps ordinary string
and symbol keys distinct, matching both Tungsten engines. This changes
indifferent lookup behavior for users of that host. The
[probe tests](../../../spec/compiler/hash_group_probe_spec.w) also cover
wraparound collisions, negative keys, mixed keys, holes and movement
after reinsertion.

## Verification

The clean starting checkout at `b8537938c` and the modified build both
printed `VERIFIED stage 1 .ll == stage 2 .ll` under strict bootstrap.
Both native backends passed the nine selected hash, decimal, conversion,
arithmetic and array specs. The BigInt dispatch and temporary lifetime
checks passed separately. Both native backends, the interpreter and Ruby
also passed the word-pair and carry tests. The test-only allocation and
copy checks passed for zero, bounded and nested budgets. The hash and decimal specs also passed on the
Tungsten interpreter and Ruby implementation. Ten filtered Ruby examples
passed. The larger parser and interpreter check had the same 18 failures
out of 737 examples in both the clean and changed trees with seed 16902.
The full root suite was left to CI.

## Reproduction

Run from the checkout root on Apple silicon. Use the [initial setup](../README.md#reproduce)
for Blood v0.0.22, including both program variants and the separate FMA
binary. Before changing Tungsten, preserve the [first rerun](../after/README.md)
binaries as `$BASELINE/w` and `$BASELINE/divisors/w`. This comparison
used saved binaries from that working tree, which already contained the
ownership and SIMD changes. It has no separate Git commit. A different
baseline will give different gains. The saved main program source and
Blood binary matched the current inputs byte for byte.

```sh
bin/tungsten build --strict --release --no-bits
export BASELINE="$PWD/build/previous"
export RUNS=12 MS=12
out="$PWD/build/native-report"
mkdir -p "$out/ir"
TUNGSTEN_INCREMENTAL=0 TUNGSTEN_LL_DIR="$out/ir" CINDER_SYMBOL_MAP="$out/w.map" \
  ruby benchmarks/blood/build.rb w llvm
DIVISORS=1 ruby benchmarks/blood/build.rb w llvm
OBJDUMP="$(brew --prefix llvm)/bin/llvm-objdump" \
  ruby benchmarks/blood/native/inspect.rb build/blood/w "$out/w.map" build/blood/llvm > "$out/limbs.txt"
python3 benchmarks/blood/memory.py > "$out/memory.csv"
DIVISORS=1 ruby benchmarks/blood/run.rb > "$out/divisors.csv"
ruby benchmarks/blood/run.rb > "$out/results.csv"
ruby benchmarks/blood/compare.rb "$out" > "$out/MEASUREMENTS.md"
ruby benchmarks/blood/native/controls.rb --build-only
ruby benchmarks/blood/native/controls.rb --run-only > "$out/controls.csv"
python3 benchmarks/blood/native/cpu.py > "$out/cpu.csv"
python3 benchmarks/blood/native/cpu.py --recheck > "$out/recheck.csv"
```

See the [Blood probes](BLOOD.md#reproducing-the-probes) for allocator,
thread and CPU measurements. The [instruction comparison](inspect.rb)
checks every word through RET in the linked functions. To inspect the
dispatchers, save the full disassembly of each binary with `llvm-objdump
-d` and locate the symbols in the Cinder map or Clang's symbol table.

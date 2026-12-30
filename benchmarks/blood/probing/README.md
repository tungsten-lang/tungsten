# ARM64 BigInt and integer hash performance on M3 Max

The 128-bit square and the 4,096-bit left shift recovered the time
lost in the previous pass. In the [main run](results.csv) they took
**6.99 ns** and **18.65 ns**, down from 7.54 ns and 20.32 ns.
Two million hits with [one extra colliding key](aliased.csv) took
**3.23 ms** instead of 6.42 ms, ahead of Blood at 3.81 ms.
With a 4,096-bit dividend and a 4,096-bit divisor giving a quotient of one, remainder fell
from **35.56 to 20.00 ns**. Clang still led on all three arithmetic
cases. Blood retained its hit advantage on crowded and squared keys.

[All paired comparisons](MEASUREMENTS.md) · [Hash loop disassembly](loops.txt) · [BigInt machine code](limbs.txt) · [Reproduction](#reproduction)

Times are medians. A speedup is the median of the earlier Cinder time divided
by the new Cinder time within each round. The Clang column runs the same
Tungsten sources and runtime as new Cinder. Blood uses its own compiler
and standard library. Compare times within a series because the machine’s
speed varied between series.

## Two-limb squares and left shifts

The [16-round follow-up](followup.csv) used a 25 ms calibration target.
Both the 128-bit square and the 4,096-bit shift won all 16 rounds.
Addition, subtraction and multiplication at 1,024 bits stayed within
1% of the starting build by paired ratio.

| Case | Before (ns) | Cinder (ns) | Clang (ns) | Blood (ns) | Paired speedup |
|---|---:|---:|---:|---:|---:|
| 128-bit square | 7.52 | 6.97 | 6.37 | 16.63 | 1.07× |
| 256-bit square | 10.76 | 10.52 | 8.98 | 25.23 | 1.02× |
| 1,024-bit left shift | 12.77 | 12.73 | 9.05 | 19.56 | 1.00× |
| 4,096-bit left shift | 20.24 | 18.50 | 14.36 | 37.12 | 1.08× |
| 16,384-bit left shift | 42.22 | 41.64 | 36.55 | 124.67 | 1.02× |
| 1,024-bit add | 8.28 | 8.32 | 8.07 | 20.21 | 1.00× |
| 1,024-bit subtract | 10.53 | 10.57 | 8.91 | 20.03 | 1.00× |
| 1,024-bit multiply | 88.02 | 88.24 | 80.63 | 176.22 | 1.00× |
| 1,280-bit multiply | 140.19 | 139.88 | 133.13 | 283.52 | 1.00× |

The [pre-change working tree](before-old.csv) lost all 12 square rounds
and nine of 12 shift rounds to the build from before the previous round
of optimizations. The [saved binary](before-matched.csv) reproduced the
square slowdown, but its shift result was essentially tied. The
[clean merge base](before-control.csv) at `5f257bf97` predates these fast
paths. Both operations were substantially slower there. The regression
comparison is against the earlier optimized build.

For the following control, all three binaries ran the same one million
operations with identical inputs, argument lengths and checksums. Eight
amounts of unused environment padding perturb the process layout. Each
round rotates the three executables. The last two columns count paired
wins by the current build.

| Case | Earlier good (ns) | Immediately before (ns) | Current (ns) | vs earlier | vs before |
|---|---:|---:|---:|---:|---:|
| [128-bit square](square.csv) | 7.251 | 7.536 | 6.978 | 89/96 | 94/96 |
| [4,096-bit left shift](shift.csv) | 20.064 | 20.313 | 18.641 | 91/96 | 96/96 |

* The [previous inline square](square-before.txt) saved and restored x19 through x28 around
  the assembly and loaded both operands twice. The [two-limb leaf](../../../core/numeric/big_int/limb_kernels.w)
  loads both once, computes the three products and doubles the cross term.
  It writes the four result limbs and the 32-bit length, leaving the
  capacity and tagged return value intact.
* For a positive whole number of eight-limb blocks, [the M3 Max shift](../../../core/numeric/big_int.w)
  reads each 64-byte block once. Vector `USHL` generates both shifted
  words and carry bits. `EXT` splices those bits across lanes, including
  the preceding block’s final lane. The gate requires macOS on M3 Max,
  8–512 positive limbs in multiples of eight, a clear sign overlay and a
  shift from 1 to 63. Other cases retain their previous routes.
* The [machine words](limbs.txt) match between Cinder and Clang for all
  21 square instructions and 38 shift instructions, including return.
  Remaining end-to-end differences include dispatch, calls, allocation
  and loop overhead. The leaf comparison cannot apportion them.

## Callee saves

[Four schedules](frames.csv) ran on the same pre-change release IR for
17 cases with 12 rounds each. `split` uses individual loads and stores.
`paired` uses both STP and LDP. `first_split` keeps the first two registers
separate. `load_pairs` pairs restores alone. Pairing both improved the
median paired square ratio by about 4% and the 4,096-bit shift ratio by
about 9%. The 4,096 by 4,064 division case lost about 2%. Most differences
were small. This experiment and the kernel measurements overlap and
their speedups cannot be added.

A paired store can make a reload wait for both inputs. The
[second schedule comparison](frames-final.csv)
measured 8.67 ns for 1,024-bit addition and 10.92 ns for subtraction
with all pairs. Pairing only banks of eight or more registers
(`large`) took 8.46 and 10.64 ns respectively, with a 6.98 ns square
and an 18.97 ns shift. The `leaf` alternative restricted pairs to leaf
functions and large frame offsets. The `old` column uses the starting
executable as a reference.

[Construction](frames-construction.csv) made the difference clearer.
Pairing every eligible register raised the cost of a colliding insert
from 33.13 to 35.34 ns. The eight-register cutoff took 33.16 ns.
This experiment also tested the new IR with independent loads and
stores (`split`). The timings cover ten rounds of 128 tables each.

[Cinder](../../../bits/tungsten-cinder/lib/ll_a64.w) now pairs ordinary
general-purpose registers in banks of eight or more under the Apple M3
Mach-O schedule at O3. This is a measured heuristic. Code layout also
affects timings, so the experiment cannot isolate individual stalls.
Stack slots, unwinding offsets, floating-point saves and the generic
schedule are unchanged. Paired accesses past SP + 504 use the frame pointer.

## Integer hashes

Each sample times two million queries. Table creation is timed separately.
The [control generator](../native/controls.rb) preserves the hit/miss
stream and values, including when extra unqueried keys share a bucket.
The mixed stream misses about half the time.

| Case | Before (ms) | Cinder (ms) | Clang (ms) | Blood (ms) | Paired speedup |
|---|---:|---:|---:|---:|---:|
| [Regular, hits](controls.csv) | 2.64 | 2.63 | 16.47 | 3.80 | 1.00× |
| [Regular, mixed](controls.csv) | 2.65 | 2.65 | 25.53 | 16.27 | 1.00× |
| [Permuted, hits](permuted.csv) | 2.91 | 2.97 | 16.63 | 3.89 | 0.98× |
| [Permuted, mixed](permuted.csv) | 2.91 | 2.98 | 25.31 | 15.89 | 0.98× |
| [Low-bit collisions, hits](colliding.csv) | 3.07 | 3.08 | 16.90 | 3.83 | 1.00× |
| [Low-bit collisions, mixed](colliding.csv) | 3.05 | 3.08 | 25.71 | 15.88 | 0.99× |
| [One alias, hits](aliased.csv) | 6.42 | 3.23 | 16.93 | 3.81 | 1.99× |
| [One alias, mixed](aliased.csv) | 6.67 | 3.19 | 25.71 | 16.24 | 2.09× |
| [128 aliases, hits](alias128.csv) | 6.42 | 3.73 | 16.91 | 3.80 | 1.72× |
| [128 aliases, mixed](alias128.csv) | 6.67 | 4.28 | 26.00 | 16.30 | 1.56× |
| [1,024 aliases, hits](alias1024.csv) | 6.43 | 6.38 | 17.00 | 5.30 | 1.01× |
| [1,024 aliases, mixed](alias1024.csv) | 7.20 | 7.23 | 28.21 | 17.24 | 0.99× |
| [Squared keys, hits](scattered.csv) | 7.90 | 6.52 | 18.36 | 5.05 | 1.21× |
| [Squared keys, mixed](scattered.csv) | 8.22 | 6.77 | 27.06 | 18.46 | 1.22× |

The second set of [regular](controls-recheck.csv), [permuted](permuted-recheck.csv),
[low-bit collision](colliding-recheck.csv), [single-alias](aliased-recheck.csv)
and [squared-key](scattered-recheck.csv) measurements used the same binaries.
The single-alias speedup held at 2.00× on hits and 2.05× on mixed queries.
The initial 2% loss on permuted mixed lookups disappeared on the repeat.
[Construction](construction-recheck.csv) was also repeated.

The [runtime](../../../core/runtime/hash_rt.w) already stores 16-bit
ordinals in unused value capacity and can skip a common suffix of key bits.
Previously, one more collision disabled that whole directory. Now only
an ambiguous bucket gets `-2`. Empty buckets keep `-1`. Cinder checks the
full key on a direct candidate and runs the original SIMD group probe
for ambiguous buckets. The count of rows in ambiguous buckets lives in
the last unused key slot, outside the live prefix. This adds no allocation
or bytes to the table. Deletion and mixed keys revoke the directory,
and a rebuild re-evaluates it.

When more than `max(2, capacity / 16)` rows are ambiguous the whole table
uses the group probe. The 1,024-alias control crosses this cutoff.
This bounds the use of the extra branch on crowded tables. The threshold
is a heuristic. The number of colliding rows cannot predict lookup skew.

The [linked loop comparison](loops.txt) checked all instructions in the
existing 24-instruction ordinal, 25-instruction direct, 26-instruction
shifted and 50-instruction grouped loops, ignoring external branch
destinations. The additional version is selected outside the loop.
The scalar-only path sends partial directories to general lookup.

For squared keys the range check used to split the loop at integer boxing.
[The optimizer](../../../bits/tungsten-cinder/lib/ll_opt.w) now bounds
nonnegative products before multiplying. Unknown inputs, a potential
overflow or an excessive shift still require the check. With
[identical IR](proof.csv) and the all-pairs schedule, this change alone
cut hits from 7.87 to 6.49 ms and
mixed lookups from 8.19 to 6.76 ms. Blood remains faster on these hits.

The final [construction test](construction.csv) timed 128 tables of
4,096 keys per sample. The cost per inserted key was 33.58 → 33.36 ns
for the permuted table and 33.11 → 33.13 ns for the low-bit collision
table. These are separate from the timed lookup loops.

## Division and remainder

| Case | Before (ns) | Cinder (ns) | Clang (ns) | Blood (ns) | Paired speedup |
|---|---:|---:|---:|---:|---:|
| 128 % 96 | 12.85 | 12.03 | 11.11 | 17.68 | 1.07× |
| 512 % 480 | 20.80 | 21.20 | 18.42 | 21.73 | 0.99× |
| 1,024 % 992 | 20.02 | 19.69 | 17.40 | 27.02 | 1.01× |
| 4,096 % 4,064 | 36.05 | 32.88 | 31.08 | 81.82 | 1.11× |
| 16,384 % 16,352 | 128.07 | 106.45 | 103.63 | 317.53 | 1.20× |
| 128 % 128 | 9.48 | 8.41 | 8.11 | 16.25 | 1.13× |
| 512 % 512 | 12.83 | 12.21 | 10.52 | 19.32 | 1.05× |
| 1,024 % 1,024 | 15.56 | 13.86 | 12.24 | 23.51 | 1.12× |
| 4,096 % 4,096 | 35.56 | 20.00 | 18.64 | 78.77 | 1.76× |
| 16,384 % 16,384 | 122.28 | 70.79 | 68.96 | 315.85 | 1.73× |

The [subtract-multiply kernel](../../../core/runtime/bigint_rt.w)
subtracts four low products before it needs the prior block’s borrow.
Only the second subtraction chain waits for that borrow and combines
the high words. Both borrows feed the next block. When the leading
words prove a quotient of one, [the equal-limb path](../../../core/runtime/bigint_div_fft_gmp.w)
uses ordinary multiword subtraction. Uncertain estimates retain full
correction and small results still normalize to the appropriate type.

The [equal-width series](equal.csv) uses leading bits 11 and 10, so
the quotient is one. The [32-bit difference series](balanced.csv)
exercises the multiply/subtract path with equal limb counts. Both
backends share the runtime optimization. The [five-program series](backends.csv)
includes Clang on both source revisions to distinguish that effect from
a backend speedup.

Cinder improved on 13 of 14 equal-width remainders and 11 of 14 with
a divisor 32 bits shorter. Clang led every row of both sweeps. At 192,
256 and 512 bits, some reductions cost up to 1.4% more than before.
At 16,384 by 16,352 bits, the paired ratio was 1.20×. That left Cinder
at 106.45 ns against Clang at 103.63 ns. The [longer check](remainder.csv)
repeats five of these cases over 16 rounds. The 512 by 480 case was
still slightly slower at 20.28 ns versus 20.06 ns before. The other
four cases improved.

## Checks and limits

Across [120 primary cases](results.csv), Cinder beat the earlier build
on 79, Clang on 21 and Blood on 108. Five cases improved by more than
5% by paired ratio and none slowed by that much. Tiny differences can
change the win counts. Of 99 BigInt cases, 69 improved, seven beat Clang
and 93 beat Blood. Of 21 other workloads, ten improved, 14 beat Clang and
15 beat Blood. Each case used 12 measured rounds with rotated order.

[One-word divisors](word.csv), [fixed and cycling half-width divisors](divisors.csv),
[process memory](memory.csv), [CPU time](cpu.csv), [guarded array writes](guard.csv)
and the [fractional dot product](fractional.csv) are separate controls.
They are excluded from those counts.

* The clean checkout, original working tree and final strict compiler
  build all printed `VERIFIED stage 1 .ll == stage 2 .ll`.
* 169 Cinder checks passed. Scalar fixtures passed at O0, O2 and O3,
  with an alternate schedule and with register promotion off. ARM64
  encoding, frame offsets, and tail-call checks passed.
* 13 focused specs passed under each native backend. The portable
  balanced arithmetic, divmod and hash mutation specs also passed on
  the interpreter and Ruby. The two allocation/copy budget checks
  reported zero allocations and copies on the measured calls.
* Ruby checked 600 [products and squares](../allocated/boundaries.rb),
  2,592 [short quotients and residues](../regions/division.rb),
  4,928 [single-word results](../probes/word.rb),
  5,376 [half-width results](../hotpath/half.rb) and
  468 [additional edge results](edges.rb) in full. The timed harness
  checks complete results before timing each BigInt case and checksums
  during timing.
* Linux x86-64 and AArch64 runtime IR passed LLVM verification.
  Performance was measured only on Apple M3 Max, macOS 27.3.1, with
  Clang 23.1.7 and [Blood v0.0.22](https://github.com/anomalyco/blood/tree/0d07ddcf89721ce27cff19f8a346029fc0f28937).

## Reproduction

Use the [Blood setup](../README.md#reproduce). Set `BASELINE` to an absolute
directory containing the saved release executables from immediately
before these changes. This run saved `w`, `llvm`, `divisors/w`, `bin/cinder`,
`construction` and the Cinder programs under `controls`, `permuted`,
`colliding`, `aliased`, `alias128`, `alias1024`, `scattered` and `fractional`
as `<scenario>/cinder`. Generate controls with the corresponding option
and `--generate-only`, then compile each generated `main.w` with the old
checkout’s own toolchain. The older assembler cannot parse `ext.16b` in
the changed core. A fresh bootstrap or building the new Cinder against the
old core first avoids that issue. Use a separate output directory.

```sh
bench=benchmarks/blood
out=build/probing-run
mkdir -p "$out"
export BASELINE RUNS=12 MS=12 TUNGSTEN_INCREMENTAL=0
bin/tungsten build --strict --release --no-bits
CINDER_SYMBOL_MAP="$out/symbols" ruby "$bench/build.rb" w llvm blood fma
DIVISORS=1 ruby "$bench/build.rb" w llvm blood fma
OBJDUMP=llvm-objdump ruby "$bench/native/inspect.rb" build/blood/w "$out/symbols" build/blood/llvm _w:__bigint_sqr2_exact _w:__bigint_shl_blocks
for check in allocated/boundaries regions/division probes/word hotpath/half probing/edges; do
  ruby "$bench/$check.rb"
done
ruby "$bench/native/controls.rb" > "$out/controls.csv"
PERMUTED=1 ruby "$bench/native/controls.rb" > "$out/permuted.csv"
COLLIDING=1 ruby "$bench/native/controls.rb" > "$out/colliding.csv"
SCATTERED=1 ruby "$bench/native/controls.rb" > "$out/scattered.csv"
ALIASED=1 ruby "$bench/native/controls.rb" > "$out/aliased.csv"
for n in 128 1024; do
  ALIASES=$n ruby "$bench/native/controls.rb" > "$out/alias$n.csv"
done
bin/tungsten --release -o "$out/construct" "$bench/probes/construction.w"
ruby "$bench/probes/construction.rb" "$BASELINE/construction" "$out/construct" > "$out/construction.csv"
CC=$(bin/commands/toolchain.sh cc) ruby "$bench/tuned/guard.rb" > "$out/guard.csv"
ruby "$bench/optimized/fractional.rb" > "$out/fractional.csv"
python3 "$bench/memory.py" > "$out/memory.csv"
BALANCED=1 ruby "$bench/run.rb" > "$out/balanced.csv"
EQUAL=1 ruby "$bench/run.rb" > "$out/equal.csv"
DIVISORS=1 ruby "$bench/run.rb" > "$out/divisors.csv"
ruby "$bench/run.rb" > "$out/results.csv"
DIVISORS=1 WORD=1 ruby "$bench/run.rb" > "$out/word.csv"
python3 "$bench/native/cpu.py" > "$out/cpu.csv"
RUNS=16 MS=25 FILTER='^(square-(128-128|256-256)|shl-(1024-1024|4096-4096|16384-16384)|add-1024-1024|sub-1024-1024|mul-(1024-1024|1280-1280)|map|rem-(1024-992|4096-4064|16384-16352))$' ruby "$bench/run.rb" > "$out/followup.csv"
BASELINE_LLVM=1 RUNS=15 MS=18 FILTER='^(square-(128-128|256-256)|shl-(1024-1024|4096-4096|16384-16384)|add-1024-1024|rem-(1024-992|4096-4064|16384-16352)|div-1024-992|map)$' ruby "$bench/run.rb" > "$out/backends.csv"
BALANCED=1 RUNS=16 MS=25 FILTER='^rem-(128|512|1024|4096|16384)-' ruby "$bench/run.rb" > "$out/remainder.csv"
ruby "$bench/compare.rb" "$out" > "$out/MEASUREMENTS.md"
```

To repeat the lookup controls on identical executables, add `--run-only`
to their commands and save the results separately.

For the separate layout checks, set `EARLIER` to an executable from
before the [previous optimizations](../hotpath/README.md).

```sh
OP=square BITS=128 ruby "$bench/regions/layout.rb" "$EARLIER" "$BASELINE/w" build/blood/w > "$out/square.csv"
OP=shl BITS=4096 ruby "$bench/regions/layout.rb" "$EARLIER" "$BASELINE/w" build/blood/w > "$out/shift.csv"
```

The runtime kernel in this build is `___wy_2a7b9e87`. The hash can
change with the source. To include it in the machine-code check, pass
the symbol for `__asm_bn_submul_from_1` from the runtime slice’s own
symbol map as one more argument to `inspect.rb`.

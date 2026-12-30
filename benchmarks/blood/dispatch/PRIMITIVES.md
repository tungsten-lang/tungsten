# What survives a call in Blood and Tungsten

[Results and implementation changes](README.md) · [IR excerpts](flow-ir.txt) · [Linked ARM64 excerpts](flow-code.txt) · [All trials](flow.csv) · [Tungsten](flow.w) · [Blood](flow.blood)

**Prioritize typed calls through known closures.** One step through a
callback took 17.67 ns with Cinder and 1.12 ns with Blood. A forced
direct call was almost tied at 1.25 and 1.26 ns. I would next specialize
short string appends and measure receiver guards. I would make any
change to switch lowering sensitive to the key distribution. A sparse
switch that favored Blood on one stream favored Cinder on another.

These findings use [Blood 0.0.22](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/package.blood), the release compiler and
standard library at the linked revision. All code ran on one Apple M3
Max. Clang is the LLVM backend for the same Tungsten input as Cinder.

## Matched control flow

| State transition (ns) | Cinder | Clang | Blood |
|---|---:|---:|---:|
| [Inline arithmetic](flow.csv) | 1.12 | 1.11 | 1.13 |
| [Forced direct call](flow.csv) | 1.25 | 1.12 | 1.26 |
| [Passed callback](flow.csv) | 17.67 | 9.03 | 1.12 |
| [Callback with capture](flow.csv) | 19.14 | 9.57 | 1.41 |
| [Conditional selection](flow.csv) | 1.67 | 1.68 | 1.68 |
| [Dense constants](flow.csv) | 2.48 | 2.80 | 2.81 |
| [Explicit table](flow.csv) | 2.37 | 2.77 | 2.81 |
| [Sparse constants](flow.csv) | 2.77 | 2.77 | 1.48 |
| [Closed two-way choice](flow.csv) | 1.68 | 1.67 | 1.68 |
| [One receiver class](flow.csv) | 3.03 | 2.81 | — |
| [Two alternating classes](flow.csv) | 9.09 | 5.90 | — |

Each row is a median in ns per state transition. One transition depends
on the last. Every timed program runs 2 million steps from the same
runtime seed per round. [The driver](flow.rb) checks the final state
against Ruby, warms up once, then balances execution order over
12 rounds with four seeds. Arithmetic stays in range. The large power
of two mask limits the result to 31 bits. The two receiver rows share
one Tungsten method body and call site. Blood has no directly equivalent
open receiver call in this release, so those cells are empty.

The direct call, inline arithmetic, noncapturing callback and
single-receiver method compute the same recurrence. The captured
callback also XORs in a loop-invariant value. The closed two-way branch
and the alternating receivers produce identical states, including the
extra XOR on odd iterations. That pair measures the total cost of the
dynamic representation, method selection, argument conversions and
wrapper calls. It cannot isolate a cache miss penalty.

### The cost of passing a function

* Blood's [value layout](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/compiler/codegen/layout.blood#L550)
  assigns two pointer widths to a function or closure. Its
  [closure emitter](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/compiler/llvm/body/values.blood#L865)
  builds a code pointer and an environment and its
  [indirect call emitter](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/compiler/llvm/body/values.blood#L980)
  passes the environment as an argument. In the exported LLVM IR,
  `callback_loop` receives a read-only pointer to a 16-byte value and
  calls `%fct_0(i64 %r_12, ptr %fce_0)`.
* Inspect the [linked code](flow-code.txt). Blood's inline loop at
  `10000af40` and callback loop at `10000b000` have the **same four
  instruction words**. The callback with a capture at `10000b060`
  adds one XOR. The context and the indirect call have disappeared.
  The explicit `@inline(never)` control still has a `bl` to the separate
  seven-instruction function. These results apply to visible
  callees with full LTO. Blood exports bootstrap IR separately from
  the optimized binary.
* In Tungsten the callback reaches the helper through a normal parameter.
  Its IR boxes the integer with `__w_int_fast`, uses
  `w_method_call_cached_1_any` for `.call`, then checks or converts the
  result using `__w_cast_i64_fast`. Small tagged integers are immediate.
  Tagging and untagging these values costs instructions without a heap
  allocation. Both Cinder and Clang retain dispatch in their linked loops.
* The [Blood language](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/skills/blood/references/language.md#L304)
  permits passing a closure literal as an argument and rules out storing
  the literal in a local or field. Tungsten lets a closure
  flow through an ordinary variable. Keep that ability. When the caller
  and callee are known and the closure cannot escape, specialize the
  callee for the closure body, pass immutable captures as typed arguments
  and preserve references for mutable captures. Reuse Tungsten's
  [closure use analysis](../../../compiler/lib/lowering/elision.w#L147).
  Limit cloning by code size. Keep generic calls for unknown arity,
  escaping closures, reassignment, captures with observable identity, or
  a user-defined `call`. Test exceptions and evaluation order as well as
  the generated loop.

### Where the inline cache helps

Blood [refuses trait objects in this version](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/compiler/ir/diag.blood#L560).
[Specialized instances](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/compiler/link/instances.blood#L1201)
and closed enums let callers resolve an implementation or branch on a
finite set of tags. A function value can still involve an indirect call.
I found no equivalent general-purpose receiver inline cache in this
path. The bootstrap IR and linked code show how the visible callback target
becomes direct arithmetic.

Tungsten's [Cinder fast path](../../../bits/tungsten-cinder/lib/ll_a64.w#L3123)
subtracts the instance tag, checks alignment and a non-null cache, reads
the class ID, checks the published key, loads arity and target, checks
the key again, then calls the target with `blr`. The second check protects
against observing a change while reading the payload. It should survive
any rewrite of the concurrent cache.

A closure fails the ordinary instance test. The [fallback](../../../core/runtime/objects.w#L2028)
recognizes `.call` and [checks the closure's argument shape](../../../core/runtime/objects.w#L592).
For one ordinary parameter the runtime calls the function pointer with
the captures and argument. A two-parameter closure can destructure an
array argument. Any specialization has to preserve that difference.

Ordinary instances can also use a
[four-way per-thread cache](../../../core/runtime/objects.w#L834).
Its 1,024 sets are indexed by call-site address. Each entry stores the
site and type key, arity and target. On a [secondary hit](../../../core/runtime/objects.w#L1924)
it invokes the cached target without walking the method hierarchy.
Alternating two classes can therefore cost more than one class while
still hitting the secondary cache. The timings include all dispatch costs and provide no direct miss counts.

Cinder took 3.03 ns for the one-class site and 9.09 ns for the
alternating site. The same two choices expressed directly cost 1.68 ns.
The single-class test still calls a method that invokes the forced
direct call, so its extra 1.78 ns over the direct loop includes a
wrapper and the dynamic value boundary.

The immediate experiment for Tungsten is to specialize sites with one
or two proven targets, or guard a stable receiver once outside a loop.
Retain the full cache path on guard failure. A guard needs to account
for method changes, receiver rebinding and invalidation across calls.
For alternating objects, compare a second direct type test with the
existing secondary cache. Avoid putting that extra test in front of
the hot single-type hit.

### Branches, cases and loops

Both inputs reach LLVM-shaped IR with a seven-entry integer `switch`
and a default. [Tungsten lowering](../../../compiler/lib/lowering/control_flow.w#L2228)
has already recognized the case. The difference is downstream.

| Operation | Cinder | Clang | Blood |
|---|---|---|---|
| Single data-dependent choice | `tst`, `csel` | `tst`, `csel` | `tst`, `csel` |
| Dense constants | Seven comparisons and branches | Indexed halfword load | Indexed eight-byte load |
| Sparse constants over 64 possible keys | Seven comparisons and branches | Range check and halfword table | Comparison tree |
| Explicit table of eight words | Indexed load after shift and mask | Indexed load | Indexed load |

[Cinder's switch emitter](../../../bits/tungsten-cinder/lib/ll_a64.w#L4795)
walks the case list and emits a compare and a far conditional edge per
arm. The explicit table gives a 1.05× speedup on the original
dense stream. Blood's dense match and explicit table have identical
six-word loops. For the sparse case, Blood emits a tree of comparisons
that often reaches the default with just a few decisions.

#### Change which bits drive the branch

| Shift and choice (ns) | Cinder | Clang | Blood |
|---|---:|---:|---:|
| [4, dense](flow-4.csv) | 2.32 | 2.75 | 2.72 |
| [4, explicit table](flow-4.csv) | 2.36 | 2.81 | 2.75 |
| [4, sparse](flow-4.csv) | 2.44 | 2.72 | 1.29 |
| [15, dense](flow.csv) | 2.48 | 2.80 | 2.81 |
| [15, explicit table](flow.csv) | 2.37 | 2.77 | 2.81 |
| [15, sparse](flow.csv) | 2.77 | 2.77 | 1.48 |
| [25, dense](flow-25.csv) | 2.57 | 2.76 | 2.77 |
| [25, explicit table](flow-25.csv) | 2.37 | 2.80 | 2.77 |
| [25, sparse](flow-25.csv) | 2.82 | 2.80 | 3.24 |

The only changed word in each of the nine [loop excerpts](flow-code.txt)
was the shift amount in `asr` or `ubfx`. The input stream changes because
each step uses bits of the previous result. A small shift repeats patterns
quickly. To check the period, keep the low `shift + 3` bits of the state for
dense choices or `shift + 6` for sparse choices. The next such state is a
pure function of that residue. Record successive residues until one repeats.

* The dense sequence with shift 4 has period 8 for all four seeds.
  Cinder's chain of comparisons edges out the explicit table. At shift
  25, periods are 1,880 or 5,680 and the explicit table wins by 8%.
* The sparse sequence goes from period 52 to 32,010 or 59,064.
  Blood goes from 1.29 to 3.24 ns. Cinder goes from 2.44 to 2.82 ns.
  The two longer-period variants (shifts 15 and 25) both take the
  default about 89% of the time. The timing change is consistent with
  a branch prediction effect. There are no hardware misprediction
  counters in this run.

A useful optimization for Cinder would recognize side-effect-free
arms producing constants at a common join. Pack a read-only value table
using the smallest representation preserving the results. Fill holes
with the default and omit a range check only with a proof such as
`index & 7`. Preserve predecessor-specific phi values, signed extension,
the default edge and side effects. For a wide sparse span, compare a
balanced tree with a profile-ordered chain.

Blood's [jump threading](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/compiler/llvm/body/jump_thread.blood#L1)
also gives a practical way to remove redundant tests after short-circuit
branches. It restricts the search to pure scalar or fieldless-enum
facts and bounds the predecessor walk and total function work. A WIRE
pass could propagate known tag and range tests across edges under
similar limits and discard them when a store or call may change the
value. This is a separate opportunity from the constant table.

## Other primitives

| Whole workload (ms) | Cinder | Clang | Blood |
|---|---:|---:|---:|
| [lcg](results.csv) | 33.28 | 33.46 | 33.44 |
| [bits](results.csv) | 28.00 | 34.88 | 34.86 |
| [idiv](results.csv) | 21.75 | 21.76 | 21.78 |
| [float](results.csv) | 16.78 | 16.71 | 29.24 |
| [float method](results.csv) | 29.16 | 29.21 | 29.25 |
| [float fma](results.csv) | 16.77 | 16.61 | 16.75 |
| [recursion](results.csv) | 14.07 | 14.99 | 15.74 |
| [collatz](results.csv) | 14.44 | 14.54 | 14.66 |
| [sieve](results.csv) | 9.16 | 6.99 | 7.04 |
| [dot](results.csv) | 6.29 | 15.87 | 15.81 |
| [scan](results.csv) | 7.84 | 7.89 | 7.85 |
| [gather](results.csv) | 13.13 | 13.80 | 16.78 |
| [update](results.csv) | 8.96 | 9.37 | 11.59 |
| [map](results.csv) | 2.51 | 2.80 | 3.63 |
| [bytes](results.csv) | 0.40 | 2.18 | 2.17 |
| [buffer](results.csv) | 0.38 | 2.18 | 2.18 |
| [render](results.csv) | 2.47 | 2.57 | 3.36 |
| [append](results.csv) | 5.47 | 20.09 | 2.83 |

The [main harness](../kernels.w) and [Blood version](../kernels.blood)
time complete batches, shown here in ms. Compare engines within a row.
For example, the string and byte-buffer loops scan all bytes for every
outer iteration. The floating-point expression can be contracted, and
other variants preserve two rounding steps. The [separate floating-point
controls](fractional.csv) matter when choosing language semantics.
The dot product, byte scans and integer lookups show why it is worth
retaining Tungsten's existing specialized loops.

### Nested loops over byte arrays

The [Tungsten sieve](../kernels.w#L53) and [Blood sieve](../kernels.blood#L58)
use the same algorithm. For each unmarked index `i`, start at `i*i` and
mark every `i`th byte. In the original 4 million element test, Cinder
took 9.16 ms, Clang 6.99 and Blood 7.04. All returned 283,146.

The [linked loops](sieve-code.txt) show where the extra work is. Both
LLVM-generated inner loops use a store, two adds, a compare and a branch.
One add advances a byte pointer and the other advances the index.
Cinder's eight instructions include reloading the array's backing pointer
and start index, adding the offset, and setting a register to one.
The load and store of the element are unguarded. The outer loop also
reloads the header and sends the common already-marked case to a
separate block at `100101614` for a register move and a branch back.

[Loop-invariant code motion](../../../bits/tungsten-cinder/lib/ll_opt.w#L3607)
only considers a load in the header. This avoids adding a potentially
faulting read when the loop runs zero times. Here the outer body always
reads the header when `n > 2`. No call or resize occurs before the
array is freed and the inner loop writes only the data. The IR already
tags header and element accesses separately with `warray_header` and
`warray_data`.

I tested a [change to the emitted IR](sieve.diff) in isolation. A
guard routes `n <= 2` directly to cleanup. On the other edge the
program loads the data and start fields once and computes the base.
The inner loop drops to five instructions. In [12 rotated rounds](sieve.csv)
Cinder went from 9.10 to 8.69 ms, faster in every round. Clang took
6.97 ms and Blood 7.04 ms. This closes about a fifth of the gap to
Clang. The experiment also checked 10 sizes from 0 to 10,000, including
the empty loop. This is an IR experiment, separate from the compiler
changes in this round.

For a general compiler change, use an existing entry guard or prove
that every path through the first iteration reaches the load. Hoist the
base and start together only when loop stores cannot change either.
Check a zero-trip loop, a nonzero start, early exit, aliased slices and
a call that can resize the owner. Keep the original loads when any of
those proofs fails. The branch back to the common block also makes
this a useful regression case for assigning the same register on
incoming edges.

### String and buffer growth

| Bytes per literal | Cinder | Clang | Blood |
|---|---:|---:|---:|
| [1](append.csv) | 4.52 | 8.47 | 0.93 |
| [5](append.csv) | 4.71 | 8.06 | 1.15 |
| [6](append.csv) | 2.44 | 12.52 | 1.22 |
| [10](append.csv) | 2.62 | 9.89 | 1.38 |
| [23](append.csv) | 3.33 | 17.06 | 1.95 |
| [24](append.csv) | 3.36 | 11.90 | 3.05 |
| [40](append.csv) | 4.58 | 13.85 | 4.09 |

[This experiment](append.rb) generates identical literal strings in both
languages, reserves space for all 400,000 appends plus 16 spare bytes
before starting the clock and checks the final length and three bytes
afterward. The table shows ns per append. The main `append` case starts
at 64 bytes, includes growth and only observes length.

Tungsten's [runtime](../../../core/runtime/strings.w#L2009) can append an
immediate string of up to five bytes using a word store if it has enough
space. Longer strings enter the out-of-line helper. It resolves the byte
pointer and length, scans for ASCII, checks capacity, copies and stores
a terminator. The 10-byte main workload calls `w_strbuf_append` inside
Cinder's loop. Blood's [Bytes.push_str](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/std/bytes.blood#L1255)
inlines the room check, copy and length update, isolating growth in a
slow helper. The reserved runs show that growth alone cannot explain the
difference. The largest gap is at one byte (4.52 vs 0.93 ns), and
Cinder's six-byte literal actually beats its five-byte literal. The
representation threshold is a good place to start profiling. A byte
builder has fewer text invariants. Tungsten could
carry a literal's byte length and ASCII flag into
[the typed append lowering](../../../compiler/lib/lowering/ops.w#L2375),
then inline a short fixed-size copy, preserving the terminator, flags,
aliasing and the general fallback. Recheck embedded zeros, UTF-8,
zero length, exact fit, ropes and a reopened append method.

### Tracking down the small-string cost

In the [buffer layout](../../../core/runtime/strings.w#L39), size and
capacity are signed 64-bit fields. In the runtime IR, the load of
`size` is followed by `__w_int_fast`, `__w_add_fast` and `__w_lt_fast`
to test for room. Publishing the new size includes another addition,
conversions and a temporary-release check. In the linked Cinder
executable the fast cases of the arithmetic have been inlined, but
tag tests and fallback branches to `w_add` are still present. Small
values can pay that cost without a heap allocation.

The [local promotion pass](../../../compiler/lib/lowering/analysis.w#L738)
recognizes integer-shaped expressions and explicit machine-integer
ascriptions. A worthwhile extension is to retain the representation of
a raw field through local arithmetic when its uses and overflow rules
allow that. Preserve dynamic arithmetic if widening is observable.

I tested that idea in a separate runtime build with [three explicit
`i64` ascriptions](append-size.diff) on the size, capacity and updated
size in the short-string branch. In the linked Cinder symbol map,
`w_strbuf_append` shrank from 800 to 240 bytes including padding.
This changed no production string code.

| [ns per reserved append](append-size.csv) | Cinder | Cinder with raw sizes | Clang | Clang with raw sizes |
|---|---:|---:|---:|---:|
| 1 byte | 4.53 | 2.29 | 8.56 | 2.02 |
| 5 bytes | 4.69 | 2.52 | 6.22 | 2.21 |
| 6 bytes | 2.47 | 2.54 | 12.53 | 12.19 |
| 10 bytes | 2.65 | 2.65 | 10.00 | 9.65 |

Each one- and five-byte case won all 12 rounds on both backends.
The six-byte control uses the other branch. The dedicated experiment
recompiled both controls in the same checkout copy and rotated all
four executables. Compare the columns within this experiment. In
particular the Clang control at five bytes varied between builds.
The remaining gap to Blood and the longer literal cases call for
separate measurements of fixed-size copies and text checks.

## What to borrow from the representation

| Blood implementation | Useful experiment for Tungsten |
|---|---|
| [Layout planning](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/compiler/codegen/layout.blood#L550) gives a Boolean one byte in storage, a slice two words, and a string or buffer three words. Arrays and SIMD lanes have explicit size and alignment. | Keep scalar values unboxed through typed helper boundaries. Expose a borrowed base and count to an internal loop when the owner cannot move or resize. |
| [Enum encodings](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/compiler/codegen/layout.blood#L28) include unused values in a payload's representation. | Consider a compact internal optional value when a spare encoding is proven. Keep a separate tag when every bit pattern is observable. |
| [Call ABI](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/compiler/codegen/abi.blood#L205) separates scalar registers, small records, borrowed pointers and indirect returns. Plain internal aggregates have a [three-word limit](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/compiler/codegen/abi.blood#L278). | Give WIRE and Cinder one description of return lanes, extension and pointer lifetime. Test pair returns and mixed integer and float records before adding more special cases. |
| [Aliasing and capture](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/compiler/codegen/abi.blood#L74) distinguish immutable, exclusive and interior-mutable references. Pointer escape is tracked separately. | Generate `readonly`, `noalias` and `nocapture` independently from proofs. A read-only handle alone cannot certify that another alias leaves storage untouched. |
| [Failure routing](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/compiler/ir/error_route.blood#L1) resolves a failure to a catch arm or the caller's failure row. | Model exceptional exits explicitly in ownership and loop analysis. Verify that a failed guard or an exception releases each temporary once. |

Tungsten's [tagged representation](../../../core/runtime/wvalue.w#L80)
stores a small signed integer in 48 payload bits. That remains useful
at dynamic boundaries. The measurements favor delaying those boundaries
where the compiler can prove the concrete type and target. See the
[earlier layout, ownership and parallelism analysis](../native/BLOOD.md)
for more detail.

## Reproduction

From the repository root after the [Blood setup](../README.md#reproduce),
run the drivers serially.

```sh
ruby benchmarks/blood/dispatch/flow.rb > /tmp/tungsten-flow.csv
CASE_SHIFT=4 ruby benchmarks/blood/dispatch/flow.rb > /tmp/tungsten-flow-4.csv
CASE_SHIFT=25 ruby benchmarks/blood/dispatch/flow.rb > /tmp/tungsten-flow-25.csv
ruby benchmarks/blood/dispatch/append.rb > /tmp/tungsten-append.csv
```

The default flow run writes separate IR and release binaries under
`build/blood/flow`. Blood's IR is a directory of shards. Search for
`duel.callback_loop`, `call fastcc i64 %` and `switch i64`.
Use `llvm-objdump -d` on each final executable and the Cinder symbol
map to locate the measured bodies. Code addresses in the excerpts
belong to the measured binaries and may change on rebuild.

The two diagnostic diffs are for separate experiments. Neither is
applied to production. For the sieve, save `match.ll` using
`TUNGSTEN_LL_DIR` when running `benchmarks/blood/build.rb`. Use the
[IR diff](sieve.diff) on a copy of that module. Temporary names and
metadata indexes can change between builds. Verify the modified IR
with `opt -passes=verify -disable-output`, then compile both modules
with the same `bits/tungsten-cinder/bin/cinder compile -mcpu=native
-O3 --no-debug --lto` command and set `TUNGSTEN_ROOT` to the checkout.
The program arguments are `sieve 4000000 131 a`.

For the size experiment, build `append.rb` once in a clean copy of the
working sources. Save the two Tungsten binaries, apply the [size diff](append-size.diff)
to that copy's runtime and rebuild with incremental compilation disabled.
Compare the four executables in a rotated order using the same widths,
400,000 repetitions and expected byte checks in [the driver](append.rb).

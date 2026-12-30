# What changed upstream in Blood

[Benchmark report](README.md) · [Pinned release](https://github.com/anomalyco/blood/tree/0d07ddcf89721ce27cff19f8a346029fc0f28937) · [Development snapshot](https://github.com/anomalyco/blood/tree/bdc5457976981fafbdc80c52bfac929820fc9cb8)

I fetched `dev` and checked out `bdc54579` in `build/blood/src` after
running the comparison with the separate v0.0.22 toolchain. The two
histories fork at `37a6a134`. Of the 13 release-side commits, Git finds
equivalent patches on `dev` for 12. The remaining one updates the version
and release notes. Of 2,447 commits on the development side, 2,396 have
committer times later than the release commit. I surveyed the log and
read selected compiler, runtime and library changes. All timings in this
directory refer to the pinned release. The proposals below are unmeasured.

## Three experiments worth doing first

### 1. Prove when scratch storage is dead

Blood added lifetimes for [caller-provided result storage](https://github.com/anomalyco/blood/commit/69285fd969f81bbc1ea50279d1fcfd1950644ae9),
[moved arguments](https://github.com/anomalyco/blood/commit/f69f57afe13fd710f78842f9c62c890c1d4cbb0f), [field and slot destinations](https://github.com/anomalyco/blood/commit/e6d91a8404865143c03cdd6767e1237bb7808478)
and [local aggregates](https://github.com/anomalyco/blood/commit/1f9a06c9b4b8cb660249d414584e4b3e06c4e3e4). Its [lifetime analysis](https://github.com/anomalyco/blood/blob/bdc5457976981fafbdc80c52bfac929820fc9cb8/compiler/llvm/home/lifetime.blood#L100)
checks how the object was initialized, the actual calling convention,
whether an address can escape, and which paths still need cleanup.
It treats register results differently from calls that fill a result
through a pointer. An allocation in the entry block need not occupy
distinct stack space for the entire function.

Tungsten's new cached read loop reserves up to 256 bytes in the entry
block for each qualifying loop. In the [measured Clang driver](code.md#repeated-reads-of-boxed-integers),
one four-word cache increases the `big_ops` stack frame from 160 to
192 bytes. A function with several disjoint loops is a concrete test. Record the lifetime from the guard through the last
use, including failure and zero-trip edges. Inspect the size of the
linked stack frame for one, two and eight sequential loops. Compare to
nested loops with overlapping live ranges. The [Cinder reader](../../../bits/tungsten-cinder/lib/ll_parser.w#L1767)
currently treats LLVM lifetime intrinsics as hints and discards them.
Clang could consume those markers directly. Cinder would need to use
the same intervals when assigning stack offsets.

### 2. Version contiguous copies only when overlap is impossible

Blood's [copy-loop recognition](https://github.com/anomalyco/blood/commit/c20e99aca99e0a44ce1d4dc8e02e85e7a74a60c4) covers more element
types and buffers. Its [alias classifier](https://github.com/anomalyco/blood/blob/bdc5457976981fafbdc80c52bfac929820fc9cb8/compiler/llvm/loop_idioms/slots.blood#L333)
distinguishes statically independent ranges, ranges needing a runtime
test, and same-root copies that stay scalar. Its [disjoint slice analysis](https://github.com/anomalyco/blood/commit/880b6b0e999253488e2d72f4ee7525b1290001a9)
also checks the [origin of the storage](https://github.com/anomalyco/blood/blob/bdc5457976981fafbdc80c52bfac929820fc9cb8/compiler/llvm/metadata/loops.blood#L1028)
and bounds how far the compiler searches. Separate collection headers
alone cannot establish that their element pointers are independent.

Extend Tungsten's [array alias scopes](../../../compiler/lib/lowering/definitions.w#L768)
to cover proven ranges within views. Test adjacent and overlapping
ranges in both directions, zero length, partial slices and aliases
through a different receiver. Preserve the source loop on overlap.
For example, copying `a[i]` into `a[i+1]` in increasing index order
can propagate a single value throughout the array. A bulk move can
produce a different result.

A [subsequent correctness fix](https://github.com/anomalyco/blood/commit/217226bc90d5fa92896a82bf074389b2ae220c75) is especially relevant.
Blood removed a triangular loop rewrite that shortened the outer
iteration range by one. The final inner iteration did no work, but
the outer index survived into a later round with a growing bound.
The rewrite repeated an index. In Tungsten the [new loop](../../../compiler/lib/wire.w#L1100)
retains the original exit test, stores the final induction value and
guards every entry. The [nested-loop test](../../../spec/compiler/bounded_loops_spec.w#L71)
changes the input and observes the live index and accumulator. The
[growing-bound test](../../../spec/compiler/bounded_loops_spec.w#L103)
also resumes the same index across twenty successive inner loops.

### 3. Make ownership of a capture-free callable explicit

A [cross-compiler fix](https://github.com/anomalyco/blood/commit/ace65a3d88fa65017cdff9783bb3189b9ce610e8) lets Blood treat a capture-free
function as ordinary copyable data, even inside a struct or array.
It already used a code pointer and a null environment. Its ownership
rules had still treated such a value as potentially owning memory.
Blood [keeps the same two-word layout](https://github.com/anomalyco/blood/blob/bdc5457976981fafbdc80c52bfac929820fc9cb8/compiler/codegen/layout.blood#L558)
for both callable kinds.

Tungsten [already specializes some known blocks](../../../compiler/lib/lowering/monomorphize.w#L1302).
Carry the absence of an environment through storage and return values
as well. Measure indirect calls through an array of noncapturing
functions, then mix in one capturing closure. Check allocation,
copy and release counts as well as the result. A noncapturing function
can still read globals or perform effects.

## Other findings

* [Integer dot products](https://github.com/anomalyco/blood/commit/2eed86aca8df5be5a1c8ad4d8064f277e8364d8c) share a widening fallback
  for signed, unsigned and mixed byte lanes. [The x86 implementation](https://github.com/anomalyco/blood/blob/bdc5457976981fafbdc80c52bfac929820fc9cb8/compiler/llvm/simd/lane_ops.blood#L358)
  sign- or zero-extends to 16 bits before a pairwise multiply-add.
  All original byte values fit in signed 16 bits. For Cinder, define
  the exact accumulation and overflow semantics first, then compare
  ARM64 dot instructions with widening at the vector and tail boundaries.
  Test all-255 bytes, negative extremes, mixed signs and nonmultiples of
  the hardware width.
* [Short byte equality](https://github.com/anomalyco/blood/commit/8f1dbf45c1496041f36cd64388b2a94b5f0ab1c4) uses [overlapping head and tail loads](https://github.com/anomalyco/blood/blob/bdc5457976981fafbdc80c52bfac929820fc9cb8/std/bytes.blood#L2411)
  for bounded inputs and keeps long comparisons out of line. Compare
  equal inputs and mismatches at the start, middle and end. Check the
  frame and machine-code size at each threshold as well as throughput.
* [High-load hash churn](https://github.com/anomalyco/blood/commit/3c0e7ec1c83a4003989e2b8f736e5155e76eed0c) prompted a growth rule for
  [tombstone rebuilds](https://github.com/anomalyco/blood/blob/bdc5457976981fafbdc80c52bfac929820fc9cb8/std/map/table.blood#L120) that leave less
  than one-eighth of capacity as headroom. Tungsten [already distinguishes
  compaction from growth](../../../core/runtime/hash_rt.w#L633) using
  live and used counts. Benchmark a rolling delete/insert workload near
  the growth threshold and count rebuilds before changing the lookup path.
* [Rational addition and subtraction](https://github.com/anomalyco/blood/commit/48be84d073c69ae52d91fa24ae1efaf32052464f) now handle
  power-of-two denominators using [shifts and trailing zeros](https://github.com/anomalyco/blood/blob/bdc5457976981fafbdc80c52bfac929820fc9cb8/pkg/rational/rational.blood#L836).
  The [BigInt additions](https://github.com/anomalyco/blood/blob/bdc5457976981fafbdc80c52bfac929820fc9cb8/std/bigint.blood#L390) are predicates and
  bit counts. The other arithmetic edits mostly [simplify mutable slice access](https://github.com/anomalyco/blood/commit/58d36f0790ee5ef6338483dac906e79672376070).
  I found no replacement for the BigInt shift kernel in this range.
  Tungsten's [rational operations](../../../core/runtime/units_domain.w#L3812)
  start with a denominator GCD. A useful test would compare integer
  ratios derived from binary floats with arbitrary coprime denominators,
  including zero and exact cancellation.

## Recheck the history

With both histories fetched past the common ancestor, run these commands
from the Blood source checkout.

```sh
tip=bdc5457976981fafbdc80c52bfac929820fc9cb8
git merge-base v0.0.22 "$tip"
git rev-list --left-right --count "v0.0.22...$tip"
git cherry "$tip" v0.0.22
git log --since-as-filter=2026-12-24T05:02:54Z --oneline "v0.0.22..$tip"
```

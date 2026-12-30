# Where the compilers make decisions

[Performance report](README.md) · [Linked instructions](ASSEMBLY.md)

**Keep WIRE responsible for language semantics. Give Cinder a small, inspectable representation of selected instructions before encoding them.** The first experiment I would run is a single ARM64 loop containing a call. It needs enough information to place an argument in its eventual register, see what the call clobbers, and price an extra save against repeated moves.

## What ran

The two Tungsten columns start with the same source. The driver can choose different lowering and runtime options for the targets. Clang compiles Tungsten's emitted LLVM IR, so the comparison exercises LLVM optimization, native code generation and linking. Clang's C or C++ parser never sees the Tungsten program. Blood compiles a separate implementation of each workload. Neither rustc nor the Go compiler participated in the timing runs. [Tungsten driver](../../../compiler/lib/driver/link.w) · [Benchmark sources and build options](../build.rb)

```text
Tungsten source
  lexer, parser, AST
    ├─ interpreter
    ├─ GPU emitter for marked functions
    └─ lowering → WIRE → control flow, ownership, transformations
                          └─ LLVM IR emitted as text
                              ├─ Clang driver → LLVM → objects and linker
                              └─ Cinder parser → LL IR → optimization
                                      → ARM64 selection and encoding → Mach-O link
```

[WIRE](../../../compiler/lib/wire.w) starts with mutable slots and single-definition temporaries grouped into basic blocks. [Escape analysis](../../../compiler/lib/escape.w) summarizes which parameters escape. [Ownership](../../../compiler/lib/ownership.w) uses SSA and control flow to place releases, including guards against freeing a borrowed operand. In this experiment, lowering proves that a literal shift count fits one limb. It cannot infer that every value with the static type BigInt still lives on the heap. Both backends must preserve the receiver check and the guard on the final temporary release.

Cinder has [a separate WIRE implementation](../../../bits/tungsten-cinder/lib/wire_ir.w). The route measured here enters through [the LLVM text reader](../../../bits/tungsten-cinder/lib/ll_parser.w). It builds its own instructions, performs [inlining, scalar replacement, value numbering, loop passes, strength reduction and dead code elimination](../../../bits/tungsten-cinder/lib/ll_opt.w), and assigns reusable slots. On ARM64, [the emitter](../../../bits/tungsten-cinder/lib/ll_a64.w) promotes compatible slots into registers, selects instructions, lays out blocks and calls the [encoder](../../../bits/tungsten-cinder/lib/a64.w). The [native linker](../../../bits/tungsten-cinder/lib/macho64_exec.w) can subsequently move functions. A loop's offset within a function and its final address are separate decisions.

## What the other compilers make explicit

| Compiler | How the representation changes | Useful lesson for Tungsten |
|---|---|---|
| Clang | The parser calls Sema to build a semantic AST. CodeGen translates that tree to LLVM IR. [Clang internals](https://clang.llvm.org/docs/InternalsManual.html) | Record the result of language checks once. A backend should be able to tell if a method was reopened and which operand tags a helper requires. |
| LLVM | IR transformations can declare which analyses they preserve. Target code generation has machine functions, blocks, operands, virtual and physical registers, clobbers and allocation. [Pass manager](https://llvm.org/docs/NewPassManager.html) · [Code generator](https://llvm.org/docs/CodeGenerator.html) | Make analysis invalidation explicit. Keep selected operations available long enough to schedule loads, price constants, coalesce copies and split ranges around calls. |
| Rust | rustc lowers through HIR, THIR and MIR. Borrow checks and dataflow work on MIR. Code generation specializes generic instances and commonly feeds LLVM. Queries record dependencies and memoize results. [Compiler overview](https://rustc-dev-guide.rust-lang.org/overview.html) · [MIR](https://rustc-dev-guide.rust-lang.org/mir/index.html) · [Queries](https://rustc-dev-guide.rust-lang.org/query.html) | Check ownership at control-flow joins and give facts explicit dependencies. A changed method set can invalidate a specialized call even when the caller's text is identical. Rust's user-visible ownership rules would change Tungsten's semantics. |
| Go | The compiler serializes typechecked information in unified IR, performs high-level optimizations, then applies generic and architecture-specific SSA passes and generated rewrites. Its greedy allocator considers next use and reconciles registers on merge edges. [Compiler phases](https://go.dev/src/cmd/compile/README.md) · [SSA rules](https://go.dev/src/cmd/compile/internal/ssa/README.md) · [Allocator](https://go.dev/src/cmd/compile/internal/ssa/regalloc.go) | Compute desired locations backwards from calls, return values and block arguments. Start with preferences, which the existing allocator can ignore when a conflict would introduce spills. |

### Blood at the revision used for the measurements

Blood is particularly useful for understanding the boundary between semantic proof, code generation and incremental work. These links point to the [same checkout](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff/compiler) as the release binaries.

* Its [front end and pipeline](https://github.com/anomalyco/blood/blob/82cf7ebee30e37de3a2156f218ef7cfb07cebfff/compiler/README.md) separate resolution, checking, compile-time evaluation, ownership and verification. [Ownership diagnostics](https://github.com/anomalyco/blood/blob/82cf7ebee30e37de3a2156f218ef7cfb07cebfff/compiler/own/check.blood) retain evidence about the lender, loan and operation. Tungsten could preserve comparable evidence internally for a decision to release, share or copy.
* [BIR](https://github.com/anomalyco/blood/blob/82cf7ebee30e37de3a2156f218ef7cfb07cebfff/compiler/bir/bir.blood) has a versioned wire format. The [LLVM unit input](https://github.com/anomalyco/blood/blob/82cf7ebee30e37de3a2156f218ef7cfb07cebfff/compiler/llvm/llvm_unit_input.blood) normalizes and validates a definition with a canonical key. The [body emitter](https://github.com/anomalyco/blood/blob/82cf7ebee30e37de3a2156f218ef7cfb07cebfff/compiler/llvm/llvm_body.blood) carries ABI, layout, ownership and target information. This is a useful model for testing a fast call contract independently of how its LLVM text is spelled.
* Blood's [query layer](https://github.com/anomalyco/blood/blob/82cf7ebee30e37de3a2156f218ef7cfb07cebfff/compiler/query/closed_bundle.blood) tracks the definitions reached by a program. Its [development units](https://github.com/anomalyco/blood/blob/82cf7ebee30e37de3a2156f218ef7cfb07cebfff/compiler/dev/unit.blood) preserve function identity and ABI. The [ARM64 development linker](https://github.com/anomalyco/blood/blob/82cf7ebee30e37de3a2156f218ef7cfb07cebfff/compiler/dev_arm64/incremental.blood) can patch changed bodies or request a fresh image if imports or reserved space change. These are development features. The performance tables measure release executables and say nothing about edit latency.

## Who owns an intermediate result?

Consider a temporary BigInt passed to a shift and then discarded. Several independent facts matter. Does the callee keep a reference? Can the result alias the input? Can either value fit in an immediate? Can the storage be recycled on this control-flow edge? A last use of a register answers none of those questions by itself.

* In Tungsten, [escape analysis](../../../compiler/lib/escape.w) and [ownership](../../../compiler/lib/ownership.w) have to agree with the runtime entry's behavior. A counted increment may reuse a private buffer. A shift of a borrowed input must leave it intact. A returned immediate needs no heap release. The [runtime pool](../../../core/runtime/bigint_rt.w) makes reuse cheap after the compiler proves that releasing a value is safe.
* Blood diagnoses moves and conflicting or escaping loans with the relevant operations and locals. Rust uses MIR dataflow to decide which values still need destruction and where a run-time flag is necessary. Both provide a model for a compiler explanation that identifies the exact control-flow edge or operation that prevented reuse. [Blood ownership checks](https://github.com/anomalyco/blood/blob/82cf7ebee30e37de3a2156f218ef7cfb07cebfff/compiler/own/check.blood) · [Rust drop elaboration](https://rustc-dev-guide.rust-lang.org/mir/drop-elaboration.html)
* Go uses escape analysis to make placement decisions and pointer liveness to describe which stack slots contain live pointers. Its runtime collector handles heap reachability. A useful Tungsten distinction is the difference between proving that an allocation can stay on the stack and proving that a particular buffer can be overwritten. [Go compiler phases](https://go.dev/src/cmd/compile/README.md) · [Go GC guide](https://go.dev/doc/gc-guide)
* Clang applies the rules of the source language. For example, Objective-C ARC has specific rules for arguments, results and retainable pointers. LLVM provides mechanisms such as root descriptions and stack maps for a language runtime to integrate a collector. Passing tagged values as i64 alone does not convey when a Tungsten object can be released. [Clang ARC](https://clang.llvm.org/docs/AutomaticReferenceCounting.html) · [LLVM GC integration](https://llvm.org/docs/GarbageCollection.html)

For the fifth-power worker, the upper bound on the number of limbs and the absence of references escaping the worker justify the stack storage. Whether that stack frame pays for itself is a separate machine-code question. The [two linked prologues](ASSEMBLY.md#small-exponents) show different stack costs for the same bound.

## A dependency that mattered in this build

After inlining, a test method and a required native wrapper target had the same body. The old deduplicator could retain only the test method. The [emitter](../../../compiler/lib/emitter/artifact_bigint.w) still needed the original target by name. This broke all six fixed-width word-product differential tests on both backends before either backend selected an instruction.

[Reachability](../../../compiler/lib/core_reachability.w) and the [content hash](../../../compiler/lib/content_hash.w) now use the same [source identity predicate](../../../compiler/lib/naming.w). Ordinary duplicates can merge. A synthesized reference is a dependency even when the call does not appear in the WIRE graph. Recording it explicitly during lowering would let the graph, cache and emitter all use the same information.

## Three experiments in priority order

1. **Register preferences and short scheduling regions.** On a fixed-cache hit, this change can put the argument directly in x1. Today that requires explicit knowledge of the send ABI in the emitter. Record uses, definitions, clobbers, read and write effects, and preferred registers for one basic block at a time. Start with call arguments and return values. Count dynamic moves, saves, reloads and conditional branches on hits and misses. Test both single and alternating receivers, high pressure, a call with stack arguments, and a cold exception edge.
2. **One source of truth for call contracts.** The literal shift optimization touched lowering, runtime declarations, escape analysis and temporary ownership. Generate those entries from a shared description that includes the required tags, allowed aliasing, allocation behavior, result ownership and fallback. Reject unresolved or reopened operators before the fast path. Add a verifier after specialization and again after inlining. This would also give optimization reports a reason for each rejected rewrite.
3. **Measure the cost of the IR boundary.** Time emission, text parsing, analysis, object production and linking separately on a cold compiler build and a one-method edit. If parsing or invalidation dominates, prototype a versioned, per-function input for Cinder with explicit dependencies on layouts, method sets, runtime ABI, CPU features and compiler flags. Compare the same functions through the existing textual route and verify outputs and cached rebuilds. [Current cache identity](../../../compiler/lib/driver/pipeline.w)

For tuning, the controlled placement experiment is a warning about picking the fastest sample. Test alternatives offline across several layouts, use held-out widths and workloads, and keep the generic schedule as the fallback. A CPU profile should include a schedule only if the gain survives that test. Searching permutations at ordinary compile time would also make output sensitive to unrelated host activity.

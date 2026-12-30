# Which parts of the compiler should be incremental?

[Results](README.md) · [Machine IR and linked code](ASSEMBLY.md) · [Prior architecture comparison](../armnext/ARCHITECTURE.md)

## A change to one method

I built the Tungsten compiler with the installed release compiler using an empty compile cache in a private checkout. The second invocation used identical sources. Then I changed the suffix of the compiler's time formatter from a lowercase s to an uppercase S and built twice more. The [driver](profile.rb) invokes both resulting compilers on a small input and checks the observable change. Identical rebuilds must match the respective executable byte for byte. The first and edited executables must differ.

These are single observations of a specific workload. Wall time includes subprocess startup and work outside the reported phases. The cold run includes runtime preparation. The rows describe different cache states, so their differences cannot all be attributed to the source edit.

| Phase, milliseconds | Cold | Same source | Edit | Repeat edit |
|---|---:|---:|---:|---:|
| End to end | 14,832 | 4,361 | 5,773 | 2,288 |
| Front end | 5,053 | 4,026 | 4,029 | 1,969 |
| Lowering to WIRE | 3,799 | 3,139 | 3,132 | 1,122 |
| Emitting LLVM IR | 238 | 220 | 220 | 185 |
| Cinder LTO preparation | 7,634 | — | 131 | — |
| Cinder object construction | 972 | — | 883 | — |
| Direct link and sign | 101 | — | 100 | — |

[Wall times and executable hashes](profile.csv) · [Phase counters](phases.csv)

Lowering and emitting LLVM IR are part of the front end. Cinder's object construction includes the worker interval. Unchanged programs hit the binary cache. The first unchanged rebuild populated the library WIRE cache. The edit missed it, and the following rebuild hit it. The function emitter reported 1,019 hits, 2,694 misses and 30 bypasses for the edit. On the next identical run it reported 3,713 hits and 30 bypasses.

### Where Cinder spent time

The worker pool used twelve workers. **Do not add the worker totals to elapsed time.** For example, the edit spent 747 ms in the worker interval. The individual timers below overlap in wall time.

| Cinder application work | Cold | Edit |
|---|---:|---:|
| Worker interval, elapsed ms | 828 | 747 |
| Parsing IR, summed ms | 343 | 353 |
| Optimizing IR, summed ms | 5,409 | 5,471 |
| ARM64 code generation, summed ms | 1,950 | 1,955 |
| Global scan, ms | 20 | 20 |
| Interprocedural summaries, ms | 48 | 47 |
| Functions compiled | 3,765 | 3,765 |

Parsing was about 4.5% of the three summed worker timers on the edit. Even a perfect parser would leave most of this work. Changing the wire format alone would also leave 3.13 seconds of lowering in this example.

In [eight paired object builds](compile.csv) from the same saved edit with shard reuse disabled, enabling machine IR changed median wall time from 586.75 to 580.80 ms. The median paired change was −0.69%. Summed ARM64 worker time rose from 1,324.5 to 1,380 ms. The object shrank from 9,048,824 to 9,031,032 bytes. This small wall-time difference on one host gives little evidence of a build speedup.

## A versioned per-function input experiment

[functions.rb](functions.rb) splits the compiler's emitted module into exact function bodies and the remaining bytes. An ordered manifest names each body, its digest and the offset into the non-function bytes at which to insert it. Replaying always supplies the current declarations, aliases, globals, registration tables, string slab, target layout and attributes. Changes to these can change the meaning of an otherwise identical function.

The manifest includes a format version, target, CPU, flags and a conservative fingerprint of the compiler, Cinder, core sources and runtime header. The full module bytes carry program-specific definitions and method tables. The driver tests stale context rejection, checks every digest, reassembles each module byte for byte and compiles both versions through Cinder with the shard cache disabled. Each pair produced identical ARM64 objects. The normal installer and cache formats are unchanged.

| Input | Functions | Reused bodies | New body bytes | Other module bytes | Manifest bytes | Pack ms | Replay ms |
|---|---:|---:|---:|---:|---:|---:|---:|
| Cold | 3,813 | 0 | 26,081,583 | 1,753,883 | 355,060 | 412.7 | 122.0 |
| Edit | 3,813 | 3,804 | 963,730 | 1,753,883 | 355,060 | 164.2 | 122.0 |
| Repeat edit | 3,813 | 3,813 | 0 | 1,753,883 | 355,060 | 162.3 | 124.4 |

[Module and object hashes](functions.csv)

Nine bodies changed. At this boundary, sending the manifest, module bytes and new bodies takes about 3.07 MB instead of 27.84 MB. The function counts at the emitter and in Cinder differ because Cinder analyzes a merged module and drops unreachable definitions.

The prototype is an offline Ruby experiment on the compiler's specific LLVM output. It still materializes the full text and redoes optimization. Its packing and replay overhead alone took 286 ms on the edit. There is no demonstrated build speedup from turning this on. The useful result is how much identical work can be recognized.

The next experiment should reuse lowered functions and their summaries. A function that inlined another one has to depend on its body. A caller that specialized a method needs a dependency on the method set and the layout it used. Changes to ABI, target features, relevant flags, global identities or linkage also have to invalidate affected entries. Exact input equality alone is insufficient for reusing machine code.

## Runtime contracts

[The shared table](../../../compiler/lib/runtime_calls.w) covers eight boxed integer helpers and two buffer operations. Lowering selects the specializations and proves binding and operand conditions. The table supplies the literal shift bounds and fallback, generates the direct arithmetic map and supplies declaration arity, escape and result classifications. An integer result has Tungsten's existing fresh-or-marked ownership convention. A buffer clear can return an alias of the receiver. It must stay visible as a mutation. An unknown entry acquires no temporary-ownership guarantee.

The shift selector checks the operator and count at specialization. Only a literal left shift by 1 through 63 may use the one-limb helper. Dynamic and out-of-range counts stay on the general path. A reopened operator excludes the typed shortcut. The final WIRE walk checks even the first direct call against the declared signature and compares subsequent uses. [Negative tests](../../../compiler/test/wire_call_contracts.w) include wrong arity, an incorrect void return and a mutable helper that must stay outside the temporary set.

These checks have a limited scope. The final verifier checks ABI shape after WIRE transformations. It does not reconstruct a general proof of tags, aliasing or ownership from arbitrary optimized LLVM IR. The [contract checker](../../../scripts/verify-ccall-contracts.rb) also compares emitted signatures with the separate runtime export and header information.

## Reproduce the compiler measurements

From the checkout root with a release compiler and native Cinder installed, give the driver a new directory. The prototype uses a private store under that directory. The profile parser takes the application worker record after any runtime preparation.

```sh
study=benchmarks/blood/armmir
work="$(mktemp -d)/compiler"
ruby "$study/profile.rb" "$work"
ruby "$study/phases.rb" "$work"
ruby "$study/functions.rb" "$work"
ruby "$study/compile.rb" "$work/edit.ll"
```

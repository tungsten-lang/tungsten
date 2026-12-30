# What an edit invalidates

[Results](README.md) · [Compiler phases](phases.csv) · [End-to-end builds](profile.csv) · [Backend pairs](rebuild.csv)

## Two levels of reuse

The exact LTO cache still gets first choice. A miss on a parallel optimized
ARM64 link can reuse Cinder worker results. The [driver](../../../bits/tungsten-cinder/lib/driver.w)
uses the same toolchain and target inputs as the exact cache. The
[module scanner](../../../bits/tungsten-cinder/lib/ll_parser.w) records
definition boundaries and alias bindings. The [snapshot](../../../bits/tungsten-cinder/lib/ll_a64_reuse.w)
contains machine instructions, a name dictionary per contributing worker
and symbolic relocations for each function. No linked addresses persist.

* A module key covers the compiler, options, tuning, CPU and features,
  signatures, non-function input, definition order, alias bindings and
  shared runtime providers. An internal definition may have a new
  content-derived name after a body edit. Its slot and ABI identify its
  position in the module, while its exact header and body identify its
  local version.
* A different local digest or global call count invalidates that function.
  Cinder follows the reverse edges of all symbol references to a fixed point.
  This includes address-taken functions, aliases and recursive callers.
  For example, a caller may have replaced a call with a constant even though
  its own input text stayed unchanged. Extra dependencies can cost hits.
* A worker rebuilds a missing record. Each hit keeps a reference to the
  immutable snapshot. The current link traverses the current roots, places
  reachable functions in the usual order, resolves relocations and signs
  the result. A complete snapshot is published by rename. A bad checksum,
  incomplete record or incompatible module falls back to compilation.
* A new declaration or a change in a global layout or constant slab can
  invalidate the entire snapshot. This conservative first version still
  rescans the module and computes interprocedural facts. The WIRE library
  cache is also still coarse. Code generation can be incremental even when
  library lowering runs again.

## Check the result

The [regression suite](../../../scripts/test-cinder-reuse.rb) runs each
program, then compiles it again with both shard caches disabled. It compares
the entire object and executable using the same output name. It exercises
transitive calls, a quoted symbol in a recursive component, alias retargeting,
ABI and option changes, global data, exact replay and damaged snapshots.
The [store test](../../../scripts/test-build-store.sh) covers cleanup.

The [compiler workload](../armmir/profile.rb) builds an isolated copy of
the compiler, changes the time suffix in one method, and verifies the changed
text by executing the result. Each unchanged rebuild has to be byte-identical
to its corresponding input build. The [paired benchmark](rebuild.rb) seeds a
private cache for each mode in each round, then compiles that same edited IR
under both policies. A fresh output directory precludes an exact object hit.
The full mode keeps the exact-object cache and disables function reuse.
Only the second build in each mode is timed. Startup, LTO, building the object
and linking are included. The driver checks output hashes in each pair.

## Machine IR across an edge

The [machine pass](../../../bits/tungsten-cinder/lib/ll_a64_machine.w)
uses the PHI inputs for the actual predecessor of an unconditional branch.
It propagates the destination preferences backwards through a short integer
sequence, respects live-ins until their final read and schedules the parallel
copies together. A cycle uses x16. A return forwarded through up to four
unconditional joins can use x0 directly. Floating-point, spilled, overlapping
or incomplete assignments and edges inside a shrink-wrapped call region keep
the existing emitter. This does not perform global allocation across arbitrary
branches. The [tests](../../../bits/tungsten-cinder/spec/machine_ir_spec.w)
check instruction words, edge selection and execution.

[On/off counts](codegen.csv) cover the mapped text of two direct release links
from the same IR. The arithmetic build loses 913 instructions, 1,026 register
moves, 29 stack stores and 23 stack loads. The flow build loses 900 instructions
and 1,008 moves. The counts include cold code. The two receiver hits are still
19 and 22 instructions with two moves each and no stack loads or stores.

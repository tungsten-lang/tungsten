# tungsten-cinder

**Cinder** is a pure-Tungsten native code-generation backend, in-process JIT, and direct binary object emitter (`Mach-O 64` and `ELF64`) designed as a zero-Clang alternative for both interactive JIT workloads and ahead-of-time Tungsten compilation.

## Where WIRE and LLVM IR fit

For a normal native build, `bin/tungsten` lowers the program to WIRE and
emits textual LLVM IR (`.ll`). The backend choice takes effect after that step.

```text
.w → WIRE → .ll ┬─ --cinder → Cinder parser → LLFunc → Cinder optimizer and machine code
                └─ --clang  → Clang and LLVM → machine code

WireFunc → Cinder in-process JIT → executable memory
```

Cinder implements its own reader for the LLVM IR that Tungsten emits. Its
ahead-of-time path can compile that IR without invoking LLVM. The JIT has a
separate optimizer and takes WIRE directly. For example, `-fno-if-conversion`
disables the ahead-of-time pass that replaces short integer branches with
selects at `-O2` and `-O3`.

The library also exposes `cinder_compile_wire_leaf_a64(f, wire_kind_symbols, cfg)`.
It accepts a packed compiler WIRE function and its producer's opcode table,
then returns a Mach-O writer for a single raw i64 leaf. It supports integer
arithmetic, shifts, bitwise operations, comparisons, branches and loops over
entry-initialized local words. Temporaries must stay inside their defining
block. A `nil` result asks library callers to use the regular emitter.

To extract a single function on macOS arm64, use its lowered symbol from
`tungsten-compiler compile --emit-wire`. For example, given a raw i64
function `linear(x, y)` with two i64 arguments in `math.w`, run

```sh
bits/tungsten-cinder/bin/cinder -c --no-debug -O3 --wire-function __w_linear__i64_i64 math.w -o linear.o
```

To skip the child compiler and serialization on the host, build the
optional combined image once and pass the symbol after `--`.

```sh
bin/tungsten --release --native -o /tmp/cinder-wire bits/tungsten-cinder/bin/cinder-wire.w
TUNGSTEN_ROOT="$PWD" /tmp/cinder-wire compile --emit-wire --release --native math.w --out linear.o -- __w_linear__i64_i64
```

This opt-in mode lowers the source, transfers the selected packed function
directly to Cinder and writes a native object with just that symbol. It
does not include module initialization or a runtime. Unsupported signatures,
captures, debug information and LTO are rejected. The combined image also
accepts several symbols in one invocation, including direct i64 calls
whose targets and signatures can be checked within that batch. Ordinary whole
program builds still go through LLVM IR.

In the combined image, pass `-- @module` to request a whole native object.
If the module needs initialization, strings, other ABIs or unsupported
instructions, Cinder reports the fallback and compiles the entire module
through the existing LLVM IR emitter in memory. Link that object with
the matching runtime. Extraction by symbol never silently changes to
whole-module output.

At `-O3`, the LTO merger reads LLVM `function_entry_count` metadata before
merging module-local IDs. An unexecuted function gets a smaller inline
budget. In a module with at least 1,000 visits to its busiest function,
callees with at least 10% of that count get a larger budget in small
callers. Explicit `alwaysinline` and `noinline` directives take precedence.

To compare code generation on identical input, emit one module and give it
to both backends. This excludes frontend and linker time. A full
`bin/tungsten --release` build can also reuse cached objects and the native
Tungsten runtime, even with `--clang`.

```bash
bin/tungsten --release --ll benchmarks/collatz/collatz.w > collatz.ll
bin/cinder compile -O3 --no-lto --no-debug -c collatz.ll -o cinder.o
"$(bin/commands/toolchain.sh cc)" -O3 -fmerge-all-constants -c collatz.ll -o clang.o
```

### Reusing functions across edits

On an exact LTO object miss the parallel ARM64 backend can reuse individual
functions. This runs for optimized, non-debug executable links eligible
for the object cache. It stores unlinked text and symbolic relocations in
one checksummed snapshot per module shape in the compile store. The linker
still determines reachability and lays out the current program. The cache
does not change the release binary format.

The shared key covers the compiler, target, CPU, tuning, options, ordinary
globals, declarations, function signatures, definition order and alias
bindings. Within one shape a changed body or call count invalidates the
function and its transitive callers, including references through aliases.
Counts above eight are equivalent for the inliner.

The snapshot tracks the string slab, private string numbers and constant
array contents separately. A change invalidates their users and callers,
including operations that can fold a string from a numeric slot. The
linker resolves symbolic references to the current inline-cache table,
so growing that table alone can preserve all functions. Changes to other
global layouts or the set of definitions can still invalidate the whole
snapshot. Workers rebuild a missing or damaged entry.

Set `CINDER_PROFILE=1` to see how many functions were reused and built.
`available` includes functions that reachability can discard. Set
`CINDER_FUNCTION_CACHE=0` to disable just function reuse, or
`TUNGSTEN_SHARD_CACHE=0` to disable both object and function reuse.
`TUNGSTEN_INCREMENTAL=0` disables function reuse as well.
Run `ruby scripts/test-cinder-reuse.rb` from the checkout root to compare
edited objects and executables against fresh builds on ARM64.

### ARM64 machine IR and placement

The integer machine pass can use a successor's PHI registers as output
preferences on an unconditional edge. It schedules the moves together,
using a scratch register to break cycles. A return forwarded through
short joins can stay in x0. Unsupported edges fall back to normal PHI
lowering. Use `-fno-machine-ir` with the same saved IR for a control.

With the default M3 Max settings the Mach-O linker gives live text atoms
of 12 KiB or more a minimum alignment of 64 bytes. This is separate from
the alignment of individual loop headers. See the [measurements and
linked code](../../benchmarks/blood/armreuse/ASSEMBLY.md#moving-one-caller).

### Native runtime imports

On ARM64 macOS, optimized executable links with `-O3 --no-debug` and
`--lto` or `--full-lto` can inline unsigned BigInt construction, release,
exact division and the truncating division dispatcher. Cinder records
the runtime's own IR in the cached native archive. Imported code shares
the archive's thread-local pool and calls its out-of-line helpers.
The program object cache key covers the imported IR. Native object
files supplied by the caller remain opaque.

The optimization requires internalization and inlining. Debug builds,
dynamic exports, legacy or explicitly supplied runtime archives and
programs that can switch workers use the normal link path. Both dividers
share a budget of eight direct call sites. Above that limit, a link with
one application IR module can select up to eight sites in functions
containing PHIs. This heuristic favors loops. Other calls retain the
public archive binding. Ambiguous bindings disable selective imports.

## Comparing release performance

Run the paired benchmark from a checkout with a built compiler. The default
covers nine programs. Supply names to select a subset or use `--all` to
run all 24 programs. The extended set includes BigInt, decimal and
rational arithmetic, matrix multiplication, edit distance, string
construction and scanning, and both Collatz implementations.

```bash
ruby bits/tungsten-cinder/bench/compare.rb --samples 6 > comparison.json
ruby bits/tungsten-cinder/bench/compare.rb --samples 12 collatz gcd array_get > loops.json
ruby bits/tungsten-cinder/bench/compare.rb --all --samples 4 --run-samples 12 > extended.json
```

Each phase has one warmup pair. Measured pairs alternate which backend goes
first. Progress on stderr shows the two medians in milliseconds and the
number of pairs Cinder won. JSON includes every timing, IR and compiler
fingerprints, binary sizes, and checked program output. A median ratio below
one favors Cinder. Each phase's summary weights programs equally in the
geometric mean and reports both the number of faster medians and the number
of faster individual samples.

| Phase | Measurement |
| --- | --- |
| `object` | Compile the same release `.ll` bytes to a fresh object at `-O3`. |
| `no_reuse` | Build an executable with `bin/tungsten --release` and shard reuse disabled. Frontend caches and runtime archives can still be warm. |
| `warm` | Repeat the release build with normal shard reuse. |
| `run` | Run the resulting release executables, including process startup. |

Both build phases disable whole-program incremental and link cache hits.
The runner checks results from both build phases and every measured run.
Very short programs are sensitive to process launch noise. Inspect the paired
samples before drawing conclusions from a small difference.

### Repeating the runtime comparison

To compare execution across both starting orders, build each release
binary with shard reuse disabled and run two batches on the same binaries.
Use a previous report with known-good outputs as a reference.

Before timing, the runner compares SHA-256 hashes of the actual LLVM IR
from both builds. If they differ, it rebuilds both programs once, records
the original hashes in `initial_ir_mismatch` and stops if the inputs
still differ. The `ir_sha256` field identifies the shared input.

```bash
ruby bits/tungsten-cinder/bench/compare.rb --all --run-only --reference extended.json > repeated.json
```

The first measured pair starts with Clang in `run` and Cinder in
`run_reversed`. Each batch has a warmup and defaults to 16 measured
pairs per program. A consistent winner needs a median more than 1%
lower and at least 13 wins per 16 pairs in **both** batches. Ties count
for neither compiler. The JSON reports mixed results separately and
marks batches below 16 pairs as insufficient for this comparison.

`--reference` works with either mode. It matches the source path,
arguments, iteration count and source hash when available. Every run
must match the saved result, including warmups. Without a reference,
the first output sets the expected result. The report records hashes
of both executables and any reference file used.

### Object reuse

For non-debug LTO executable builds at `-O2` or higher, Cinder can reuse the
merged object when the main IR module is at least 256 KiB or the link imports
native runtime bodies. The key includes the ordered IR inputs (including any
imported bodies), backend, target, CPU features and optimizer settings.
Changing any input IR invalidates that merged object. Parallel ARM64 builds
can still reuse [unchanged functions](../../benchmarks/blood/armreuse/COMPILER.md).
Native objects and libraries participate in every link. A damaged entry is rebuilt. Standalone `-c` and
`--print-passes` always compile. Set `TUNGSTEN_SHARD_CACHE=0` to bypass object
reuse or `CINDER_PROFILE=1` to see hits.

## Capabilities

1. **In-Process WIRE JIT (`arm64` & `x86_64`)**
   - Compiles `WireFunc` / WIRE text directly into executable memory (`MAP_JIT` on macOS Apple Silicon, `mmap` RWX / W^X on Linux `x86_64` & `aarch64`) in ~10–25 µs per function.
   - Includes local `mem2reg` slot promotion into callee-saved registers, all 12 TypedArray width inline accessors (including ARMv8.2 FP16 and x86_64 F16C / IEEE-754 binary16), and 128-bit NEON / SSE2 / AVX2 loop vectorization.
2. **Direct AOT `.ll` -> Native `.o` & Executable Compiler (Zero `clang` / `llvm` / `as`)**
   - Streams Tungsten's emitted `.ll` IR directly into native **Mach-O 64-bit** (`CPU_TYPE_ARM64`) or **ELF64** (`EM_X86_64` & `EM_AARCH64`) relocatable object files, complete with thread-local storage (`__thread_vars`/`__thread_bss` on macOS, `.tbss` `TPOFF32` on Linux), GOT/PLT/page relocations, `i128` & `<2 x i64>` lowering, and ARM64 inline/module assembly encoding.
   - Links directly against Tungsten's prebuilt runtime archive via the OS linker (`ld` on macOS, `ld.lld` / `ld` on Linux) — capable of self-hosting the full 575,000-line `compiler/tungsten.w` compiler on both macOS ARM64 and Linux `x86_64`.

### Evaluating small integer programs

At `-O3` with LTO on ARM64, Cinder can evaluate the entry point of a
self-contained Tungsten program during compilation. It follows branches,
reads PHI inputs simultaneously and evaluates private integer functions,
including calls through a private memo table. It executes the tag checks
and overflow branches in the generated IR.

The pass requires a complete trace ending with an ordinary zero exit.
It retains preflight and writes the proven decimal output to stdout.
No operation on this path can enqueue a task. Unknown calls, external
state, unsupported operations and exhausted budgets leave the original
program intact. Extra link inputs and custom runtimes disable this pass.
Use `-fno-ipa-sccp` to disable interprocedural constant propagation.

### Direct linking and unused symbols

Cinder checks LLVM IR for runtime symbols before linking. It skips
comments and quoted data, even when the program embeds the linker's own
search strings. A reference to `@w_jit_load_object(` enables dynamic
exports for a JIT host. Set `TUNGSTEN_DYNAMIC_EXPORTS=1` to request them
explicitly. Dynamic method names such as `lchs` can occur in string data
and still select the corresponding runtime support.

The Mach-O direct linker follows references from the entry point, pinned
symbols, dynamic exports and sections kept intact. It can discard unused
constants in regular `__TEXT,__const` sections when the object enables
`MH_SUBSECTIONS_VIA_SYMBOLS`. It preserves alignment within each retained
range. Section-relative references, alternate entry points and labels
at the end of a section require keeping the original layout.

Both the Mach-O and ELF linkers retain anonymous bytes before the first
function. A named function at offset zero follows the same reachability
rules as any later function. Set `CINDER_NO_DEAD_STRIP=1` to disable
dead stripping during direct linking.

### Runtime calls on ARM64

At `-O3` with native runtime LTO, Cinder emits short checks at call sites
after allocating registers. For a cached instance method with zero, one
or two arguments, it checks the class key and arity, loads the target
and checks the published key again before calling it. A null cache or
a miss leaves the receiver, method name and arguments intact for the
runtime.

The same pass reads an array's size and handles in-bounds, nonnegative
integer reads from boxed arrays, including views with a nonzero start.
It also recognizes literal `[]` and `get` calls with one argument when
the method cache is empty. Instance receivers retain their normal cache
probe. A populated cache, a packed array or an invalid index goes through
the original runtime operation with all arguments intact. Local definitions and
aliases keep their own behavior. Standalone object compilation skips
these checks. Use `-fno-peephole` to select the portable LTO helpers.

In loops that read a signed integer through `w_index_raw_i64`, Cinder
can probe a hash directly for small integer and inline string or symbol
keys. It wraps at the end of the index table, skips deleted slots and
returns zero for a missing key. Long keys and comparisons that may
require runtime equality use the runtime hash lookup. Boxed arrays
share the bounds and view checks above. Other receivers and values that
need conversion retain the runtime semantics.

An ARM64 WHash uses bit 3 to mark integer-only control bytes. Bit 4
additionally certifies that the keys in insertion order form an ascending
power-of-two progression in tagged word order. Bit 5 certifies that
every key has a unique slot under the capacity mask. For capacities
16 through 32,768 the unused last quarter of value storage fits one
signed 16-bit row index per slot. The table maintains these properties
on append, invalidates them on deletion and recomputes them on rebuild.
Overwrites leave key order unchanged. The hash function, object size
and ordinary index format stay the same.

For a single proven integer lookup in an otherwise pure loop, Cinder can
check the table once after the trip test. A progression keeps the first
key, stride shift, length and value base in registers. Rotating the key
difference right by the shift moves off-stride bits above the valid
range. With unique low bits, Cinder can instead look up the 16-bit row
index and check the full key. Other integer tables can use a 16-byte
control probe when the target supports NEON and the loop has enough
scratch registers. It retries on false matches and full groups.

On a miss the generated code safely reads entry zero and selects tagged
zero before checking the result type. A boxed result resumes at the
current iteration in the ordinary loop. No prior iteration is repeated.
Calls that might mutate the table preclude this specialization.
See the [lookup measurements](../../benchmarks/blood/probes/README.md#hash-lookups).

For addition in a proven integer recurrence, Cinder can share one
local ARM64 helper when the runtime exports both `w_add` and
`w_bigint_alloc_hot`. For two positive BigInts of the same length
from 2 through 4,097 limbs it allocates a new result and propagates
carry in registers. Neither input changes, even when both arguments
refer to the same object. Different lengths, negative operands and
small values use the original runtime call.

For a native `w_bigint_gcd` import the same pass can share one local
Lehmer GCD routine across ordinary and tail calls. It works on private
copies of two magnitudes of 2–128 limbs whose lengths differ by at most
one. Leading words determine a batch of Euclidean steps. The routine
applies the batch only when both exact remainders must stay positive.
When a batch cannot start and only the low limbs differ, it can reduce
one magnitude modulo the difference if that difference fits in 32 bits.
It returns a small integer directly and delegates larger results, unsafe
steps and unsupported inputs to the runtime with the original arguments.

### Array stores in the LLVM IR backend

At `-O3` with runtime LTO, Cinder can inline a dynamic indexed assignment
on a loop backedge. The receiver must be an unfrozen WArray and the index
must be a nonnegative immediate integer within the current size. The store
includes the view's start offset. Boxed slots accept any value. For f32
and f64 slots, an already boxed double is unboxed directly and rounded
once if the destination is f32. Assignment returns the original value.

All other cases use the original setter and its cache. This preserves
negative indexing, array growth, type conversions, hash dispatch and
exceptions. Local implementations of the setter keep their own behavior.

### Integer ownership in the LLVM IR backend

In Tungsten modules with a static slab, constant folding can remove
`w_int_result_seal` when both operands are known integers. The runtime
leaves the sharing count unchanged in that case. Cinder follows small
integer boxes and loop PHIs through calls to the runtime's `w_add`,
`w_sub` and `w_mul`. It checks every incoming value, including updates on
backedges. Unknown inputs, local definitions and a proof that exceeds
the work limit keep the call. Alias checks and releases still execute.
Use `-fno-const-fold` to disable this optimization.

### String literals in the LLVM IR backend

In modules that initialize Tungsten’s static string slab, constant
folding can evaluate `w_string_count` and `w_string_byte_length` for
literal strings. This includes a preceding `w_string_repeat` with a
known nonnegative count and a result that fits the runtime length field.
Counting uses byte offsets and consumes non-overlapping matches, including
matches that cross a repeat boundary. The compiler skips complete cycles
without constructing the repeated string. The original allocation and
any global assignment still execute. Use `-fno-const-fold` to opt out.

On ARM64, appending a 6–61 byte slab literal to a StringBuffer can
copy the bytes directly. This path updates the length, terminating zero
and ASCII flag. If the buffer needs to grow, the original runtime call
handles the append. Use `-fno-peephole` to disable this path.

### String edit distance

With runtime LTO and inlining at `-O3`, Cinder specializes the edit
distance operation used by `String#levenshtein`. For two ASCII heap
strings whose shorter length is 32 through 2048 bytes, it strips
common prefixes and suffixes and processes up to 64 positions at a time
using Myers' bit-vector algorithm. A separate function bounds its
scratch space to 4 KiB. The input strings can come from runtime data.

The original runtime handles Unicode, ropes, other string layouts and
lengths outside this range. Other operations that share the same
runtime entry point keep their original calls. Use `-fno-inline` to
disable the specialization.

### Floating-point optimization in the LLVM IR backend

On x86-64 the LLVM IR backend shares WIRE’s software conversions between
binary16 and binary64. Narrowing a double rounds directly to half, with
ties to even. Conversions between half and float use an exact widening
step. These paths work without F16C.

On x86-64 the LLVM IR backend uses scalar FMA3 for float and double
when the target enables both AVX and FMA. Without those features,
`llvm.fma` calls `fmaf` or `fma` in the math library for one rounding.
The optional `llvm.fmuladd` can instead use a separate multiply and add.

On ARM64 Cinder ranks floating-point live ranges by loop-weighted use.
Block-local temporaries can use caller-saved registers between calls.
ARM64 can pass a single-use scalar call result straight to a return
or to the next direct call as its only argument. Integer and floating-point
arithmetic can write directly to the same argument register. Values live across calls
use saved registers or stack slots. Leaf functions can also keep arguments
and loop variables in caller-saved registers. Small leaves that need no
stack storage can retain integer arguments in their incoming registers
and return directly. Simple arithmetic that needs no floating-point
scratch registers can also keep floating-point arguments in place.
Cinder omits the frame only when all scalar slots fit, including
floating-point slots with a single use.

At `-O2` and above, register promotion treats a single-use scalar
computed just before an unconditional jump as local to that block
when it feeds a PHI on the outgoing edge. In large functions the
allocator can also share slots between loop values whose live blocks
do not overlap. The search is limited to 2,000 candidates and 26,000
words of liveness bitsets per function. Functions with calls that can
return twice keep separate slots across implicit control transfers.

At `-O3`, ARM64 Cinder can combine two adjacent double-precision
updates and vectorize unit-stride float and double loops. Maps can
read one or two streams and write either input or a separate output.
For example, `z[i] = y[i] - k * x[i]` uses vector loads from both
inputs when it is safe to read a whole group before writing it.
Cinder checks each input against the destination, including signed
byte offsets and typed array starts. Tagged array headers are read
only after the loop entry test or a proof of positive trip count.
For a known forward dependence, Cinder limits the group to one, two
or four vectors.
When the store supplies the next group exactly, its result stays in
registers. Overlaps within a vector group use scalar order, as do tails.
Separate multiplies and adds stay separate. Explicit fused operations use
FMA, and floating-point reductions keep their original evaluation order.

When an inlined conversion checks a boxed parameter on every trip,
Cinder can test the parameter once and generate two versions of a
small loop. One uses the double payload directly. The other still
calls the fallback on every trip, since conversion can have side
effects. `-fno-unswitch-loops` disables this specialization.

For short fixed-trip loops with double-precision division or square
root, Cinder can pair iterations across consecutive loops with matching
expressions. It checks byte offsets from a common base, keeps independent
reads separate from updates, and applies repeated updates in order.
Registers left over after allocating the expression hold accumulators
until their last use. Short strided loops can also update adjacent
fields with an explicit fused multiply-add. Strict math and
`-fno-unroll-loops` disable both short-loop transformations.

ARM64 can also vectorize integer reductions such as `mask | (a[i] - 1)`.
At `-O3`, Cinder recognizes in-place modular addition on two streams
of 64-bit integers when the second stream reads ahead by a fixed offset.
It checks that stores cannot change the array header, reads the start
and slots only after the loop entry test, and handles any tail with
scalar operations. Satori uses both loops for modular witness search.

Two adjacent pairs of loads can also stay in a NEON register after
addition, subtraction or multiplication. Cinder keeps both scalar
values available. When the next operation sums their squares, it
can use a vector multiply and pairwise addition in the original
order. A call ends reuse of the packed value.

`-fno-simd` disables these transformations. `-fno-unroll-loops` limits
floating-point maps to one vector per iteration. The optimizer also
forwards scalar loads past stores to nonoverlapping byte ranges relative
to the same pointer. Unknown aliases, volatile accesses and atomic
operations invalidate those memory facts.

A loop over a typed array reads the array's header, which holds the
pointer to its elements and its start index, once in front of the loop.
The loop may run zero times, and then the value need not be an array. So
Cinder moves the read only if the value comes from a runtime call that
always returns a new array, or if every path to the loop has read the
same header already. A call in the loop, or a store that may change the
header, prevents it, as does `-fno-licm`.

On ARM64 at `-O3`, Cinder copies the first round of some short loops in
front of the loop. It does so if that round stores to a fixed address,
such as the first element of an array, that the loop around this one
reads. The copied store and the read then use the same address form, and
on an Apple M6 the read gets the value sooner. The loop must have one
way in, one test that ends it, no calls, no other branches and a number
of rounds that is not constant. The copy keeps the test, so a loop that
runs zero times still does nothing. Loops that an array idiom handles
are left alone. `-fno-unroll-loops` turns this off.

For a scalar ARM64 loop whose only changing inputs are the trip counter
and a single `float` or `double`, Cinder can skip complete periods of the
floating-point state at `-O3`. The arithmetic must be independent of the
counter, with no calls, memory accesses or other effects in the loop.
The generated code compares the entire bit pattern, including the
sign of zero and NaN payloads, against two checkpoints at powers of
two. A match permits skipping whole periods. A saved midpoint can
also cover part of the remaining period. Other steps execute in
order, including any fused multiply-adds. Strict math, `-fno-strength-reduce`
and `-fno-simd` disable this optimization.

For repeated fills of an invariant range of 64-bit integers, a single
indexed read between fills may be the only observer of the intermediate
values. At `-O3`, both backends can compute just that element when the
base matches and the index is in range. A different base, an out-of-range
read or the final iteration runs the full fill. The transformation
requires constant trip counts, a private inner loop, and no other
observable accesses to the data.

At `-O3`, both native backends can defer a loop's sole store to a
global until the loop finishes. The value must come from the updated
loop state, with only single-use conversions or tagging operations
between the update and the store. A zero-trip loop leaves the global
untouched. Reads, calls, ordered stores and additional writes prevent
the transformation. This can expose a wrapping integer multiply-add
recurrence that Cinder evaluates by repeated squaring. For floating-point
state, Cinder requires at least three arithmetic operations including a
multiply. Strict math and `-fno-licm` disable store motion.

At `-O3`, Cinder also recognizes sums in LLVM IR after stack variables
have become SSA values. A loop starting at zero with `i < n` and unit
stride can accumulate constants, `i`, `i*i`, `i*i*i` and sums or
differences of these terms scaled by invariant integers. For example,
`total += a * (i*i) - (i + 7)` takes constant time for any trip count.
The formulas preserve wrapping 64-bit arithmetic, the seed and the
final index. Signed negative bounds execute zero trips. The loop body
must have no remaining side effects, memory accesses or externally
observed partial results. Both native backends share the transformation.
`-fno-strength-reduce` or `-fno-jump-threading` disables it.

Constant folding handles signed and unsigned integer division and
remainder at the operand width. It leaves zero divisors and signed
minimum divided by −1 alone. Fixed bounds also let Cinder fold short
sums and compose a constant `x = a*x + b` update in at most 64 steps.
A variable seed then needs at most one multiply and one add at runtime.

### Conditional branches and integer dispatch

Cinder can bypass a comparison at a join when the incoming edge
determines its result. At `-O3`, a chain of equality tests with the
same range check can share that check if no matching constant lies
in the fallback range. Calls on the fallback path retain their order.

Four or more equally spaced integer cases can use one index calculation
when the key stride is a positive power of two and the returned integers
form an arithmetic progression. An unsigned bounds check rejects both
out-of-range inputs and gaps between keys. ARM64 uses a single `extr`
instruction for nonzero constant 64-bit funnel shifts.

For irregular chains of integer comparisons with constant returns,
Cinder can replace the last four to eight branches with conditional
selects. It keeps two early branches for predictable hits. Subtracting
one common base makes nearby keys cheaper to compare. The first match
wins even for duplicate keys. Use `-fno-if-conversion` to disable this
transformation.

### Loop unswitching and address selection

At `-O3`, Cinder can test a repeated entry predicate once before a
loop nest. Each version keeps only its own branch of the repeated
test. This lets the optimizer reuse loads on paths that avoid calls.
The pass requires a comparison already computed at entry or an
argument, and limits cloning to one predicate in a small function.
Use `-fno-unswitch-loops` to disable it.

At `-O3`, Cinder can unroll the outer loop of a small triangular
iteration space where `0 <= i < j < N` and N is a constant from 3 to 6.
Each inner loop runs in the original order, even when pointers overlap.
The pass requires unit steps, a single inner body and no observable
effects in the final empty iteration. It adds at most 360 IR instructions
in extra copies and expands at most one nest per function.
Use `-fno-unroll-loops` to disable this expansion.

The ARM64 backend can combine a signed byte, halfword or word load
with its only sign extension to 64 bits. It can also pack two streams
of double-precision reads into adjacent updates when neither second-lane
load overlaps the first store. Both native backends fold short chains
of constant byte offsets into floating-point accesses when every use
of the address permits it.

## CLI Usage

```bash
# Compile a .ll module to a native relocatable .o object (host or explicit target)
bin/cinder compile input.ll -c -o output.o
bin/cinder compile input.ll --target x86_64-unknown-linux-gnu -c -o output_x64.o

# Compile a .w or .ll file all the way to a native executable via Cinder + OS linker
bin/cinder compile app.w -o app
bin/tungsten --cinder -o app app.w
```

## Target CPU, OS version and tuning

Cinder generates code for a named CPU, not a guessed one:

- **Features come from the hardware.** `-mcpu=native` (the default for this
  host) reads `hw.optional.arm.FEAT_*` on macOS and `/proc/cpuinfo` on Linux,
  and names the chip from its brand string and `hw.cpufamily` (`apple-m6`,
  `apple-m6-pro`, ...). A chip newer than Cinder's table still gets every
  feature its kernel reports. Other targets default to `generic`.
- `-mcpu=apple-m1` .. `apple-m6` (or `apple-a14` .. `apple-a20`) use LLVM's
  feature sets for those chips, for reproducible output for another machine;
  `-mattr=+feat,-feat` edits the set (LLVM names: `cssc`, `faminmax`, `lut`, ...).
- Instructions emitted only when the CPU has them: CSSC `ctz` / `cnt`
  (M5+) for `cttz` / `ctpop` and WIRE `ctz_i64`, and FAMINMAX `famax` /
  `famin` (M6+) for `fmax` / `fmin` of two `fabs` results.
- **macOS version.** The default target is `arm64-apple-macosx<release>` for
  `MACOSX_DEPLOYMENT_TARGET`, else the running macOS release; the version in a
  `--target` triple is recorded as the object's `LC_BUILD_VERSION` minos and
  passed to `ld -platform_version`.
- **Tuning profiles.** The chip profile supplies inline thresholds and
  ARM64 instruction schedule costs. `tungsten autotune --cinder` measures inlining
  with `bench/inline_tune.w` and writes
  `~/.tungsten/cache/autotune/cinder-<chip>.tune`. Use `-mtune=CHIP`
  or `CINDER_TUNE_FILE=path` to select another profile.
- **ARM64 loop alignment.** For Mach-O at `-O3 --no-debug`, the
  `apple-m3-max` profile aligns loop headers to eight bytes. At most
  one NOP precedes the header and subsequent iterations skip it.
  Set `macho-loop-align=4` to disable padding. Other profiles default
  to four bytes. An eight-byte override also requires a text alignment
  that preserves it (`macho-text-align=16`, `32` or `64`). See the
  [alignment measurements](../../benchmarks/blood/loopgrid/README.md).

`cinder info [--target T] [-mcpu=...]` prints the resolved CPU, its features,
the minimum OS and the tuning profile in use.

### Measuring ARM64 loop schedules

On an AArch64 host, run `ruby bits/tungsten-cinder/bench/schedule.rb > schedule.csv`
from the repository root. This standalone probe uses Ruby, a C compiler and
a fixed set of assembly templates. It checks 80 legal orderings of two load
pairs and four independent vector adds, then compares 12 variants of the
eight-accumulator sum and XOR-sum loops. Every timing covers 4,194,304
64-bit words. Compare medians by buffer size and alignment across runs.
The normal compiler never runs this search or executes user code to tune it.

Generate an override for the measured chip and object format with

```sh
ruby bits/tungsten-cinder/bench/schedule_profile.rb macho schedule.csv > machine.tune
CINDER_TUNE_FILE="$PWD/machine.tune" bin/tungsten --release -o example example.w
```

Use `elf` for AArch64 ELF targets. Supply several CSV files from the same
machine for a longer calibration. The tool averages the 32 KiB and 512 KiB
medians and writes femtoseconds per word. Only use a profile on its intended
CPU. The explicit file overrides the chip profile, so include any desired
inline thresholds in it too.

Cinder scores paired and single loads with one, two or four groups ahead
of consumption. Each group covers two 128-bit vectors. Among schedules
within 2% of the fastest it prefers fewer load instructions, then fewer
live temporaries. Plain sums and XOR followed by sum have independent
tables. Missing measurements on a generic target retain four paired loads.
The [M3 Max measurements](../../benchmarks/blood/tuned/schedule.csv)
supply the Mach-O M3 defaults. Other platforms keep their own defaults.
The integer hash probe requires target NEON and the SIMD pass. The target's
CSSC feature controls CTZ. Tuning cannot enable an absent instruction.

### Integer schedules and calls

The [integer probe](bench/integer_schedule.rb) measures one dependent
multiply-add chain and four independent chains, two load forms on an
address dependency chain, and two load orders around a four-limb carry
chain. Each pair computes the same result, checked by a C reference.
The [profile generator](bench/integer_profile.rb) also accepts a CSV
comparing forced branch and private-store variants on stable and variable
inputs. The M3 defaults use the [integer timings](../../benchmarks/blood/regions/integer.csv)
and [branch controls](../../benchmarks/blood/allocated/branches.csv).

```sh
ruby bits/tungsten-cinder/bench/integer_schedule.rb > integer.csv
ruby bits/tungsten-cinder/bench/integer_profile.rb macho integer.csv >> machine.tune
```

Costs are femtoseconds per operation. A missing or invalid pair, or
a difference within 2%, retains the default sequence. The profile picks
between legal alternatives. A scaled load requires an adjacent address
calculation with no other users. Independent operations can overlap,
so the four-chain measurement estimates throughput. The serial chain
estimates recurrence cost. These are loop timings on a particular CPU.

At O3 a single-entry loop can borrow callee-saved registers that the
function already saves and leaves idle in the loop. This applies to
computed headers, switches, multiple backedges and nested loops, with
or without calls. The allocator walks backwards from the latches. Its
search budget is four times the function's block count, shared across
attempts. It rejects side entries and inline assembly. It counts reads
and writes of spilled integers and pointers, including loop invariants,
and charges for entry and exit transfers. A simple pre-test bypasses
the transfers on zero trips. Each exit restores the function's register
assignments before copying PHI inputs. Disable with `-fno-reg-promote`.

For guarded typed element stores the model uses the stable-input
measurement for invariant predicates and the variable-input measurement
otherwise. It can select a private stack address on a false guard.
This preserves read-only memory and avoids a data-dependent branch.
Disable with `-fno-if-conversion`. See the [release comparisons](../../benchmarks/blood/regions/README.md).

## Library Usage

```tungsten
use cinder

mod = wire_parse_text(wire_src)
res = wire_compile_func(mod.functions[0])
fp = res[0]
```

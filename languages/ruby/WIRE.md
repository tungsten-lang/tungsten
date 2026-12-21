# Ruby methods and loops to WIRE

The native Ruby runner can compile hot methods into machine code with
[Cinder](../../bits/tungsten-cinder/README.md). The build below uses
Clang for the runner. Compilation of Ruby methods happens in process.

**Keep WIRE opt-in.** Its largest gains are on hot, specialized loops.
The [YJIT comparison and profiles](WIRE_PROFILE.md) cover the general
Ruby suite, specialized loops, blocks, and array copies. The
[array header measurements](#native-array-headers-and-copy-callers)
compare the copy specializations with the preceding WIRE release.

```sh
mkdir -p build
TUNGSTEN_BACKEND=clang bin/tungsten -o build/tungsten-ruby --release languages/ruby/cli.w
TUNGSTEN_RUBY_WIRE=1 build/tungsten-ruby program.rb
TUNGSTEN_RUBY_WIRE=stats build/tungsten-ruby languages/ruby/bench_runtime.rb 5 3 ivar receiver calls forward hash_read histogram
```

Use `0` or leave the variable unset for the VM. The two tree-walking hosts
always use the VM. The `stats` setting enables compilation and reports
the following counters on standard error.

| Counter | Meaning |
|---|---|
| `compiled` | Installed native methods and regions, excluding block kernels |
| `calls` | Successful logical calls served by native code, including reused results |
| `misses` | Operator or execution guard failures |
| `rejected` | Declined regions and declined methods with no region candidates |
| `bytes` | Emitted machine code size |
| `counted` | Native bodies with a proven counted loop |
| `indexed` | Compiled array read and write sites |
| `recursive` | Installed methods with direct native self calls |
| `protected_loops` | Installed whole methods with a loop and a rescue table |
| `rescue_edges` | Guarded native branches to rescue handlers, counted at compile time |
| `inlined` | Compiled helper call sites |
| `fields` | Distinct instance variable slots, including receiver links |
| `hashed` | Compiled hash reads, writes and size queries |
| `reused` | Stores compiled to reuse an earlier hash lookup |
| `indexes` | Hash indexes built or upgraded at runtime |
| `restored` | Existing hash values restored after a failed guard |
| `blocks` | Calls to `Integer#times` that selected bytecode or direct native entry |
| `folded` | Calls that reused a checked result inside an invariant integer reduction |
| `yields` | Entries into a promoted block from Ruby `yield`, including entries that later raise |
| `yield_methods` | Method invocations using the lexical `yield` entry, including native hits |
| `yield_kernels` | Native yielding method and block pairs, included in `block_kernels` |
| `yield_hits` | Whole yielding method invocations completed natively |
| `yield_misses` | Attempts that returned to bytecode after a guard failed |
| `block_entries` | Individual promoted entries through the ordinary Proc and array iteration paths |
| `block_hits` | Reuses of block bytecode, including direct literal entries |
| `block_direct` | Successful native iterator entries that skipped creating a Proc |
| `block_kernels` | Installed native block bodies, included in `bytes` |
| `block_values` | Single integer block results returned by native code |
| `block_iterations` | Iterations completed in successful native batches, including maps |
| `block_misses` | Native batches discarded after an execution guard failed |
| `block_branches` | Iterations of successful `times` or `each` batches containing forward branches |
| `block_multi` | Iterations of successful batches with more than one captured assignment target |
| `block_writes` | Committed array element writes, including repeated indexes and in-place maps |
| `buffer_hits` | Reuses of the VM's private array for integer writes |
| `bulk_copies` | Bulk array copies for indexed snapshots, copies and array factories |
| `copy_batches` | Loops that appended distinct duplicate arrays after checking the sources and destination |
| `batch_copies` | Copies materialized by these loops, including eager copies |
| `header_batches` | Successful bulk registrations of array views |
| `native_headers` | Distinct headers created by those registrations |
| `copy_loops` | Compiled callers that produce and reduce arrays, including variants with writes |
| `copy_runs` | Successful calls to those compiled callers |
| `private_copies` | Rows copied eagerly because a compiled caller always writes them |
| `virtual_copies` | Iterations that read a local duplicate directly from its source |
| `row_reads` | Completed native iterations that read a yielded array |
| `row_writes` | Committed writes to a fixed column of successive arrays |
| `storage_transfers` | External array buffers moved to private owners without copying any elements |
| `shared_copies` | Copies returned as views of shared storage |
| `detachments` | Views switched to private storage for mutation |
| `eager_copies` | Eligible copies made eagerly after a burst of detachments |
| `iterator_kernels` | Installed whole callers containing expanded iterator sites |
| `iterator_sites` | Static `times` and `each` sites in those callers |
| `iterator_wrappers` | Static helper calls inlined into those callers |
| `iterator_calls` | Successful whole-caller invocations |
| `iterator_misses` | Guard exits from installed iterator callers |
| `bounded` | Guarded helper loops with a single trip budget check at entry |
| `regions` | Installed loop regions within partially compiled callers |
| `region_calls` | Successful native region executions included in `calls` |
| `early_exits` | Region executions that resumed at a Ruby return expression |
| `value_loops` | Installed regions whose loop result is used |
| `break_exits` | Native exits to a break expression supplying the loop result |
| `boxed_locals` | Local slots written back as general Ruby values across installed regions |
| `call_loops` | Installed loop regions with VM callbacks |
| `callbacks` | Entries into a Ruby callback, including direct sends and raises |
| `delayed` | Calls deferred by adaptive warmup after the first two calls |
| `late` | Calls included in `delayed` because a counted batch had little work left |
| `allocations` | Array literal sites lowered to native allocation or buffering |
| `array_reads` | Fresh-array index or size sites handled natively |
| `direct_sends` | Completed sends handled directly on entering a callback |
| `leaf_sends` | Send sites compiled as small integer helpers in a loop region |
| `leaf_targets` | Guarded helper bodies at those sites, one or two per site |
| `leaf_branches` | Conditional branches emitted across those bodies, including duplicated tails |
| `leaf_nested` | Nested Ruby bytecode calls expanded inside those bodies, excluding generated readers |
| `constructors` | Simple object constructions included in `direct_sends` |
| `native_new` | Installed constructor sites that bypass the VM callback |
| `compact_new` | Native constructors using one or two inline fields if a real object is needed |
| `receiver_choices` | Calls whose receiver is selected from two guarded inputs by a conditional expression |
| `observed` | Batched appends that maintain intermediate byte or character counts |
| `native_readers` | Installed field readers on fresh objects |
| `native_text` | String operations lowered, including folded literal appends |
| `scalar` | Constructor sites that keep the arguments in place of intermediate objects |
| `memoized` | String sites computed at most once per execution of a region |
| `keyed` | Read-only string queries caching two receiver identities and results |
| `batched` | Append sites that can defer repeated writes to region exit |
| `integer_methods` | Distinct guarded Integer primitives per installed send site, summed across sites |
| `size_vectors` | Native bodies that stage the lengths of array elements |
| `literal_buffers` | Array or hash literals whose last operands are saved for materialization on exit |
| `avoided` | Regions declined on the basis of callback frequency, included in `rejected` |

## What gets compiled

The [bytecode compiler](vm.w) marks methods containing loops. The
[VM](runtime.w) counts taken backward branches in each frame and adds
them to the method's warmup count on a normal return. The first two
eligible calls use bytecode. When the method has accumulated 512 loop
trips, the next call can compile. A repeatedly called smaller loop can
compile on call 64. A method that has skipped every loop stays in bytecode.
For example, 32 trips per invocation allow compilation on call 17.
Top-level loops stay in the VM.

For simple register loops inside `Integer#times`, reaching the warmup
threshold triggers one more check. The VM estimates the remaining trips
from the observed work per call and the remaining yield count, including
the current yield. It defers compilation if fewer than 64 yields and
fewer than 4,096 estimated trips remain. The estimate assumes one call
per yield. The next batch can compile immediately, and a method called
several times per yield can still compile on call 128. Nested batches
restore the enclosing count even on a nonlocal exit. Sends, collection
access and allocation have different costs and keep the usual policy.
An explicit threshold bypasses this check.

Cold calls defer the compiler's operator checks until the method is ready
to compile. Only methods with sends or hash literals need per-site warmup
counters. On ARM64 the JIT reuses a baseline CPU configuration for scalar
code, avoiding a probe for optional instructions on first compilation.

During warmup the VM also counts per-site hits in the bytecode send
cache and hash literal constructions. After specializing a region,
the compiler checks which of these sites still require a callback.
It leaves a region of up to 32 instructions in bytecode if one such
site ran at least once per two observed backward branches and the
region gained no native array allocation, object construction or
string operations. The denominator covers the method's warmup, so
the estimate is conservative when the method has several loops.
Alternating receiver classes rarely hit the VM's single-target cache.
They can benefit from WIRE's two-target cache.

Use `TUNGSTEN_RUBY_WIRE_THRESHOLD=3` to force the third-call policy.
A positive threshold also bypasses the callback-frequency test.
The default and `0` select adaptive warmup. Both
`TUNGSTEN_RUBY_WIRE=1` and `stats` use the same policy.

At compilation the VM supplies the receiver and argument types to the
[WIRE compiler](wire.w).
Each whole method or individual loop region starts with one specialization.
Loops containing a guarded send can cache additional target pairs.
Control-flow analysis checks that every register read has a value.
Arithmetic and collection operations require compatible types on every
incoming path. Locals used only for copies or truth tests can hold
arbitrary Ruby values in a region. The compiler
builds a Cinder `WireFunc` with typed slots and basic blocks. Cinder's
tier 1 backend emits native code with separate binary64 operations and
no fast math.

The numeric subset includes `while`, `until`, nested loops, conditional
branches, mixed integer and float arithmetic, comparisons, integer bitwise
operations, floor division and modulo. A fully compiled method returns a
number. A method that resumes in bytecode can return any Ruby value.

### Entering a compiled method

After full compilation, a direct call from bytecode can borrow the caller's
argument slots. This applies when native execution starts at the first
instruction and the method needs no separate scope. The VM records
eligibility when installing the code. Operator and input guards still
run on each invocation. The VM reserves the
usual stack budget, including any inlined helpers. On success it skips
copying arguments, clearing locals and pushing a Ruby backtrace frame.
If a guard fails, the VM builds the frame and runs the method once in
bytecode. The caller's argument slots remain intact.

For compiled loops with only numeric inputs, no fields and no helper calls,
the machine code takes the current register array and the argument offset.
It checks each value's type tag before unboxing it. Other methods use
typed buffers for arguments and pending field updates. The VM receives
a boxed number on success. A nil result requests fallback. The
Float return path canonicalizes NaN before boxing so the payload cannot
be mistaken for a pointer or another value tag.

### Recursive methods and register frames

A method with one or two required integer arguments can become hot
through direct calls to itself. The default threshold is 64 eligible
entries. The compiler accepts up to 64 bytecodes, forward branches and
integer operations. It declines other sends, writes to objects and
methods that need a separate Ruby scope. Each native entry checks the
actual receiver's method lookup, including when invoked through an alias.

Cinder links recursive calls within a private code image. Children take
unboxed integers, the remaining depth and a shared work counter. The VM
allows up to 128 further calls within the remaining Ruby register space.
One native invocation can enter at most 16,777,216 bodies. A failed
guard propagates an out-of-range result to the entry point. Since these
methods have no visible side effects, bytecode can restart with the
original arguments and construct a Ruby backtrace if it raises.

The register VM and the recursive compiler can both recognize a base
case such as `return n if n < 2`. They check stack capacity before
returning an argument directly. Other direct bytecode calls copy the
arguments and clear every remaining slot in the frame, including
temporaries that the guest garbage collector can see.

### Conditional locals

A whole method or inlined helper can join an integer assignment with
a path where the local is still `nil`. WIRE reserves 2⁴⁷, just outside
the signed 48-bit integer range, to represent that nil. A truth test
such as `x || 7` keeps zero on the integer path. Arithmetic requires a
proven numeric value. Each invocation of an inlined helper initializes
its own locals, while a jump back to the top of its loop preserves them.

### Exception handling in register frames

The [bytecode compiler](vm.w) indexes disjoint rescue ranges by
instruction number. The index includes each protected body and excludes
its handlers and `else`. It costs one slot per instruction in methods
with this table. Normal control flow jumps past the handlers. A loop can
cross a range thousands of times without executing a protection opcode
or searching the table.

The [VM](runtime.w) still saves the instruction number in a per-call
cursor and installs a host catch boundary around an uninterrupted run
of the frame. Only a raise looks up the range. This also covers a host
throw from a builtin. Direct calls can return a private signal through
the register stack. The catching frame allocates this signal on demand
and reuses it after each handled raise. A signal that escapes outlives
its frame. An ordinary raise into a simple unbound handler can continue
at the handler PC without allocating an exception or capturing a trace.
For an immediate addition or subtraction the VM first checks the operand
in the catching frame and the current Integer operators.

A general handler sees the exception in `$!` and can bind it to a local.
A retry restarts the protected body. Nested ranges and `ensure` still
use bounded bytecode runs so cleanup can override a pending return,
jump or raise. Dynamic rescue expressions, splats, nonlocal assignment
targets, blocks and suspended producers with handlers use the AST.

### Native rescue branches

[WIRE](wire.w) can compile a complete method containing a protected
loop. A guarded `raise` or `fail` becomes a jump from the raising method
to its caller's handler, bypassing the rest of the expression. It can
also jump within a method. The compiler accepts a literal string, or a
named exception class with a literal message and optionally an empty
backtrace. No branch may enter the argument sequence partway through.
Integer division and modulo can branch on a zero divisor. The ordinary
control-flow analysis checks handler entries, `else`, joins and `retry`
backedges, including the register state before a failed assignment.

At entry, the runner checks the helper targets, the raising receiver,
the exception constructor and the ordered clause matches. It resolves
the class in the raising scope and the clauses in the catching scope.
A speculative lookup cannot trigger autoload, a warning or
`const_missing`. A changed constant can select a different handler
without changing the method version. The guards therefore repeat
constant resolution even on a method cache hit.

Only an unbound, unobservable transfer can use a native branch. Reading
`$!`, binding the exception, invoking custom `===` or needing Ruby
callbacks keeps the transfer in Ruby. Tracing and coverage disable
native entry. Protected methods have no partial entry. A failed guard
discards speculative writes and resumes from the start of the method.
An escaping literal raise in a helper can also take this exit, preserving
the Ruby call chain and the original raise site.

### Exception and backtrace storage

An exception has one slot for its [captured trace](backtrace.w).
Initially that slot holds an immutable snapshot. A stack slot keeps its
last frame descriptor across calls. Capture checks the file, line,
method, owner name, separator, block depth and absolute path before
reusing it. The descriptor holds no receiver, code or environment.
If the depth, descriptors and interruption label still match the most
recent snapshot, a new exception can share the entire vector. Otherwise
capture builds a new vector and shares the unchanged descriptors.

A descriptor caches its formatted label and line as private host strings.
Reading `backtrace` or `$@` creates a Ruby array of mutable strings.
Reading `backtrace_locations` independently creates a Ruby array of
locations. Separate raises always get independent Ruby views, even
when the underlying snapshot is identical. The same applies to
repeated entries from `caller` and `caller_locations`. Array slots
are allocated up front. The collector visits only realized views.

Exception copies share the Ruby views, including those first requested
after the copy. Supplying strings or nil to `set_backtrace` replaces
only that exception’s string view. Its locations stay shared until
replaced or recaptured on a later raise. Guarded zero-argument reads
check ordinary method lookup, including singleton methods and lexical
refinements. Tracing and coverage use ordinary dispatch.

### Block invocation

With WIRE enabled, an ordinary Proc with zero or one required argument
can enter bytecode on its eighth matching invocation. A native call inside
the block can trigger earlier promotion. `Integer#times` and `Array#each`
try bytecode up front for at least 32 trips. The VM caches instructions
and local register offsets by block body, parameters, lexical yield mode
and which names are captured. Each invocation still gets its own register
base and uses the current binding. The VM rechecks eligibility when a
block runs again, including whether tracing has started.

A method that yields can use a separate bytecode entry when it has a
block. It passes a single yielded value straight from the register window.
The normal entry for a call without a block and the resumable producer
entry remain separate. A yield that enters Ruby exposes the yielding
method and line to backtraces. Lambdas, complex argument binding and
nonlocal block exits keep the ordinary invocation path.

After 256 observed backedges, a yielding loop can compile together
with its block. Each method caches up to four block bodies. A yield
site gets a private register range and branches back into its caller
with the block result. Sites can yield zero or one numeric argument.
The method can return an integer, a float or the usual `nil` from a
trailing `while`. The compiler limits the method to 128 bytecode
instructions, the block to 48 and the combination to 64 registers.

The generated loop reads up to eight integer captures from the current
binding. It stages assignments until the method returns successfully.
If a guard fails, the VM runs the original method and block from the
start, with the original binding and stack trace. Calls, access to
`self` and observable stores disqualify this optimization. The whole
invocation counts as one `yield_hits` event. Its iterations are excluded
from `block_iterations`.

For a warmed literal block, the AST evaluator can enter an installed
`times`, `each` or map kernel before allocating the Proc and iterator
frame. It checks the receiver, method lookup, capture layout and
execution mode again on every call. A failed batch materializes the
Proc with the cached instructions and skips a second native attempt.

The [block compiler](wire_blocks.w) accepts one argument, up to 48
instructions and 32 registers per body. It follows forward branches
and merges register types at each join. A value defined on only one
path cannot be read after the join until reassigned. Only the selected
arm executes, so a zero divisor in an untaken arm is harmless. All
integers are truthy in Ruby, including zero.

The compiler can return a single integer or run an entire reduction
over `times` or `each` after 256 trips across eligible batches. It
keeps up to eight integer captures in WIRE slots. The one-accumulator
case passes the initial value and result directly. Larger reductions
use a private array and write back only assigned names. A nested
`yield` or `Proc#call` can be inlined after checking the current target.
A read-only native helper with literal arguments can supply an invariant
value only when both blocks are straight-line.

One write site per block can append a single integer with `<<`, `push`
or `append`, or replace an existing element with `[]=`. Appends use a
private buffer and a count of the writes actually taken. Indexed stores
use a copy of the destination so skipped elements survive. Negative
indexes count from the end. Frozen arrays, custom writers and an output
identical to the iterated array stay on the Ruby path. Large boxed
arrays also support `map`, `collect`, `filter_map`, `map!` and `collect!`
with an integer result on every path.

The VM can reuse one private buffer of up to 65,536 slots for appends
and in-place maps. Only integer writes use this buffer. The buffer
never escapes into Ruby. Indexed snapshots and eager array copies
use the host range copier, which accounts for shifted starts. A plain
`Array.new` with a bounded length and no block can fill the result
directly after checking for a custom initializer.

Only a successful batch publishes the array changes and final captures.
On a type change, overflow, zero divisor or out-of-range store the VM
retries from the original Ruby state. If Ruby then raises, earlier
writes are visible exactly once.

A whole method entering from the AST can return directly after installing
its arguments. If a guard fails, the VM initializes the rest of the frame
and runs bytecode once. Unused registers must be cleared before exposing
a reused frame to guest GC.

For a block such as `n.times { sum += compute(x) }`, WIRE checks the
whole block and the installed callee. Only a read-only direct method
with constant arguments or unchanged captures qualifies. The accumulator
cannot be an argument. A warmed literal block can fold the entire
batch at entry, including its first iteration. WIRE evaluates one call
and proves that its step,
the product and every partial sum fit as signed 48-bit integers before
updating the capture. Observable mutations, varying inputs and guard
failures keep individual calls. Subtract `folded` from `calls` to exclude
the reused results.

### Compiling iterator callers

The [iterator expander](wire_iterators.w) rewrites a private copy of
the supported expressions before bytecode generation. It binds each
iterator receiver once, gives each block parameter a fresh local and
keeps the induction variable separate. A block can shadow or reassign
its parameter without changing the iteration count. Multiple iterator
sites and the outer loop go through the same bytecode and WIRE analysis
as ordinary numeric loops.

Methods with literal blocks can try this path on the eighth call.
An ordinary bytecode `while` caller can try it on the third call when
an inner iterator wrapper has already compiled. The compiler accepts
up to six iterator sites and four calls to methods on `self`, with
two levels of inlining. A wrapper can also yield to a single numeric
expression. Inputs are integers and ordinary boxed arrays. The native
code checks individual array elements when it uses them as integers.

The VM checks receiver class and method epoch, repeating lookup when
either changes. A class that inherits the caller can override a helper.
Assignments stay in private locals until the numeric return. A guard
failure resumes the original method from the beginning. Observable
writes, complex block binding and nonlocal exits keep the Ruby path.
The iteration counters for individual blocks exclude these whole
callers. Bytecode callers count toward `compiled` and `calls`, while
literal-block callers without standalone bytecode use `block_kernels`.

### Sharing array storage

For a plain boxed array with at least 256 elements and an unaliased
external buffer, the first `dup` or `clone` transfers the allocation to
a private owner. The owner retains the allocation base and the logical
start, so a shifted array can share its live elements and the host can
still free the original allocation. The source and each copy have
distinct headers. Creating a copy takes constant time in the element
count, including for arrays over 65,536 elements. The VM copies instance
variables and finalizers separately.

The host view registry keeps the owner alive. A two-entry cache finds
recent owners by the live slot address and length, avoiding a reverse
lookup. The cache holds at most 1 MiB of slot capacity and guest
collection clears it. A miss can cost time proportional to the number
of registered views. At bytecode sends the VM also caches successful
builtin `Array#dup` lookup until the method epoch changes. Receiver,
tracing and refinement guards still run on every send.

The first write to a shared original or copy detaches its live slots.
Nested objects retain their identity. Native commits and ordinary
writers both check for sharing. A coercion or block can take another
copy during a mutation, so affected writers check again before the
store. Range reads such as `first(n)` copy the requested range directly
to avoid leaving temporary views on the source.

Inline slots share an allocation with the source header, so promotion
requires one linear copy. An existing host alias prevents an ownership
transfer. Small arrays, subclasses, singleton receivers and unsupported
layouts retain their ordinary copy paths. After 48 or more detachments
in a window of 64 shares, the VM makes the next 256 copies eagerly
and then samples sharing again.

### Copying arrays inside a block

A straight-line `times` block that only reads a local duplicate can
use the original array in WIRE. The compiler tracks that local through
register moves. Only `size`, `length` and integer indexing can consume
the array. Returning it from the enclosing method, saving it into a
capture, mutating it or passing it to Ruby requires a real object.
A method that only initializes an accumulator, runs `times` and returns
the accumulator can enter the warmed loop directly. The entry checks
the current arguments and method definitions on every call.

When a block appends copies, a separate bytecode analysis checks that
each `dup` feeds exactly one append and that all the appends target the
same captured array. The VM checks all the sources before reserving
space in the output. Repeated sources need one owner lookup per copy
site. Each result gets its own array header. Aliasing with the output,
custom lookup, tracing, extra instance state and pending finalizers
can all force ordinary execution.

For repeated sources the runtime allocates one 24-byte boxed view
header per result. It fills reserved destination slots with a stride
of one for a single source or a larger stride for interleaved sources.
After allocation it locks the view registry once per source site,
resolves the owner, reserves the entries and publishes the group.
The collector can still trace and reclaim each view independently.
The runtime primitive has ordinary Tungsten view semantics. Ruby's
write checks provide copy-on-write isolation.

WIRE can also compile the enclosing method when a private array of
duplicates feeds an integer reduction. It accepts an inline producer
or a short method on the same receiver. The generated function calls
the runtime directly and reads the new rows without VM dispatch.
If the caller unconditionally writes a fixed column of the first
`k` rows from one source, only those rows need private storage.
The compiler emits a bulk copy and a direct store per written row,
then registers the remaining views together. A guard failure discards
the private result and runs the original Ruby method. An observable
intermediate array rules out this transformation.

An `each` reduction over arrays can load integer elements and lengths
in WIRE. It checks the array tag before reading a header and accounts
for shifted starts and negative indexes. A failed guard discards the
partial reduction. For a store such as `rows[i][2] = i + 1`, the VM
checks every row before entering native code. WIRE computes values in
a private buffer. After success, the VM detaches shared rows as needed
and stores the results in order, including when a row occurs twice.
Fallback preserves Ruby's partial writes on an exception.

### Compiling part of a caller

If compiling a whole method fails, the VM can still enter native code
at individual loops. A conditional return can bypass a loop entirely.
Two arms of an `if` can select different loops, or converge on one loop
with different initial values. A method can also run several native
loops with ordinary Ruby statements between them.

```ruby
def drive(x, count, stop)
  return [] if count < 0
  i = 0
  total = 0
  while i < count
    total += work(x, 4)
    i += 1
    return [total, i, :stopped] if i == stop
  end
  [total, i, :done]
end
```

In this example the VM evaluates the first guard. If the loop runs,
WIRE can inline `work` and execute the arithmetic and both loop tests.
The native code returns a bytecode position. For an early exit that
position is the start of the return expression. Otherwise it is the
first instruction after the loop. Ruby constructs only the selected
array, once, with the updated locals.

The [bytecode compiler](vm.w) records disjoint, pre-tested outer loops,
including loops used in assignments, as method results or inside other
expressions. The VM frame holds any surrounding expression temporaries.
Adjacent integer initializers and local copies in the same straight-line
sequence can join the region. A branch target at a join point keeps
initializers on the correct side of that join.

Once a method warms up the [VM](runtime.w) attempts whole-method
compilation first. If that fails, it follows the actual bytecode path,
compiling a region only when control reaches it. An unsupported arm
can run in bytecode while a sibling arm compiles. Reaching a later
region rechecks tracing, scheduling and operator and method versions.
When a bounded bytecode run stops, the VM distinguishes a method
return (even `nil`, an integer or an array) from the next bytecode
position. These decisions happen between segments, outside the
instruction dispatch loop.

### Loop results and local variables

```ruby
def scan(n, payload, stop)
  i = 0
  result = while i < n
    saved = payload if i == 0
    i += 1
    break [saved, i] if i == stop
  end
  [result, saved, i]
end
```

When this loop finishes normally, the VM supplies `nil`. On a break,
the VM evaluates the expression once with the updated locals, then
skips the instruction that produces `nil`. A bare break supplies `nil`
as well. The native return value is always a bytecode position, so a
Ruby result of `nil` or `false` can never signal a failed guard.

The local `saved` starts out as `nil` and keeps that value when the
loop runs zero times. Otherwise it holds the original object. WIRE
traces type requirements backward through copies and branches. A copy
can preserve an arbitrary Ruby value, including a string, symbol,
receiver, array or hash. Only `nil` and `false` fail a Ruby truth test.
When paths merge with different types, WIRE keeps a boxed value for
subsequent copies, tests and writeback. The specialized compiler still
requires a proven numeric type for arithmetic.

WIRE keeps original references separate from array buffers and hash
indexes. It stages local outputs and commits them on success. A guard failure
discards staged changes, undoes that region's hash updates and retries
the region in bytecode. Successful earlier loops and intervening setup
are preserved. An exception in a break or return expression sees the committed
state and the original caller's backtrace.

### Allocation and calls inside a native loop

If specialization fails, the [callback compiler](wire_calls.w) can
still compile the branches, local copies, truth tests and guarded
integer arithmetic of a loop that allocates or calls Ruby. For example,

```ruby
def checkpoints(n)
  i = total = 0
  while i < n
    total += (i * 3 + 7) & 255
    point = [i, total] if (i & 255) == 0
    i += 1
  end
  point
end
```

Here WIRE saves the two values every 256 iterations. Only the last
array is observable, so the VM builds it on exit. If the loop never
reaches the assignment, the local retains its original value.

The [literal analysis](wire_values.w) handles one private array with up
to 16 elements or a hash with up to eight constant integer keys. A read
of the local must be a size query or a constant lookup after an
unconditional assignment. Duplicate hash keys select the last value and
keep their first insertion position. An escaping alias, a callback or
an unproven key prevents this optimization. Side exits materialize the
last completed literal before resuming Ruby. Method overrides and
ObjectSpace allocation tracing retain VM behavior.

For other array literals the generated code calls Tungsten's boxed
array allocator and fills the slots before publishing the result.
A constant index, including a negative one, or a size query on that
fresh array can stay in native code until a branch, join or Ruby call.

### Objects and strings

Generated code calls [compiled Tungsten helpers](wire_native.w)
directly. The helpers use the live registers and can allocate real
Ruby objects without entering the bytecode dispatcher. A loop with
no remaining Ruby callback also skips callback context and scope setup.

After the VM has observed ordinary allocation, WIRE can specialize
`klass.new` and direct lexical constants such as `Point.new`. The
initializer must only copy arguments into instance variables. The
helper checks the class and arguments, registers the object with
ObjectSpace and initializes the fields in assignment order. A public
attribute reader on that fresh object can read the field directly.
A branch, join or Ruby call ends the proof of freshness. WIRE rechecks
the constant binding, initializer, reader and allocator assumptions.
Custom constructors, extension allocators and arbitrary initializers
keep their Ruby behavior.

For one or two field assignments the constructor shares its field names
across instances. The object holds its own values, including references
to other objects. Guest GC visits both slots. Reading a field does not
need a hash. Mutation, inspection and enumeration can request the ordinary
table, which preserves assignment order and distinguishes a missing
field from a field set to `nil`. Once built, that table owns the fields.

WIRE resolves compact field positions during compilation and passes
the field values directly to the allocator after the positional argument
check. [Guest GC](object_space.w) stamps each tracked object with the
current collection number. The collector counts and restamps reachable
objects from that generation, so it can account for reclaimed slots
without scanning a list of dead objects. Weak tables and tracing records
still use the reachability set. This adds one word to each host `RbObject`
and removes the guest slot and free lists.

The string path handles literals, `+`, `<<`, `size`, `length`,
`bytesize`, `empty?` and decimal `to_i`. It can combine a fresh UTF-8
literal and an immediate literal append across register copies. Runtime checks preserve
subclass and singleton dispatch, character versus byte counts, frozen
strings, encoding conversion, mutation warnings and allocation tracing.
A failed check resumes in the VM before the operation takes effect.

### Removing repeated work in a loop

After specialization, [loop analysis](wire_values.w) checks the
register definitions and uses in a pre-tested loop with one back edge.
It skips loops with Ruby callbacks, array creation or explicit exit
expressions. The optimizations below share no state across invocations.

* **Scalar replacement.** For a single construction such as
  `p = Point.new(i, i + 1)`, WIRE can save just the arguments. A reader
  such as `p.x` reads the argument for the last assignment to `@x`.
  This requires an unconditional definition and no other use of the
  object inside the loop. Saving an earlier object in another variable
  or passing it to the next constructor prevents the optimization.
  WIRE creates the last object on exit, including an exit to bytecode
  after a failed guard. An immediate reader such as `Point.new(i).x`
  needs no object at all. Guest allocation counters include the replaced
  objects as already freed. Allocation tracing, GC stress, disabled GC
  and GC profiling prevent this optimization at entry.
* **Invariant strings.** An unchanged input can supply the same
  `to_i`, byte or character count, or emptiness test on every trip.
  WIRE evaluates the operation on first use. A skipped branch or a
  zero-trip loop does no work. A literal or a join of unchanged inputs
  can also be reused when only queries see it before the next assignment.
  Returning the last string still gives a fresh mutable result per call
  where Ruby requires one.
* **Changing inputs.** When assignments can change the receiver but
  the loop cannot create or mutate strings, WIRE can keep two recent
  receiver/result pairs. It checks object identity on each use. A
  third receiver goes through the original guards and replaces the
  older pair on success.
* **Repeated appends.** With stable inputs and no queries, WIRE executes
  the first append normally and counts later ones. When the loop also
  reads `bytesize`, `empty?`, `length` or `size` on the same local, WIRE
  validates both operands at entry and updates logical lengths for
  each executed append. Character counts are additive for binary strings,
  compatible ASCII data and complete UTF-8 sequences. Broken sequences
  can combine across a boundary, so those character queries stay in Ruby.
  Both normal and guard exits append exactly the completed repetitions.
  Only the current pending UTF-8 buffer can reuse its final character
  count. Other queries, aliases and self-appends keep the original
  per-operation behavior.

Both the VM and native helpers can read `bytesize` and `empty?` from
the pending append buffer. Counting bytes leaves that buffer in place.
Operations that need an actual string snapshot still detach it.

The counters above count installed sites. A call can still miss a guard
or perform no work, even when the site was installed.

### Calls back into Ruby

For a single send in an otherwise native region, [the helper
compiler](wire_leaf.w) can inline up to two short integer methods.
Each outer method takes zero or one argument. Helpers can copy values,
do integer arithmetic, compare and branch, use bitwise operations, access fields
and assign to one ordinary global. The compiler can follow up to three
further levels of fixed-arity Ruby calls on implicit or explicit `self`
and on objects reached through read-only fields or generated readers.
Explicit sends require a public method. Each nested lookup has its own
guard. Replacing a delegate with another instance can reuse native code
if the target, field types and alias checks still match.
Method lookup guards run at entry. An explicit receiver must match a
guarded, unchanged input at the send. A type, receiver or overflow miss
resumes at the send before any effect of that invocation.

Helpers can call the built-in Integer methods `abs`, `magnitude`,
`succ`, `next`, `pred`, `even?`, `odd?`, `positive?`, `negative?` and
`zero?`. WIRE rechecks their definitions when the method epoch
changes. Overflow, including the magnitude of the smallest inline
integer, returns to Ruby for promotion.

If a caller repeatedly switches targets, WIRE tries previously compiled
versions before falling back. Every fourth unresolved target lookup
permits another compilation attempt, up to three additional attempts
per region. The last matching version is tried first. Only a failed
lookup before entering native code can trigger this search.

In helper, literal and batched append loops with at most 16 registers,
WIRE can keep the frame in native slots until an exit. Integer inputs
that only checked arithmetic can overwrite are unboxed on entry.
Both normal and guard exits flush the changed slots. A comparison
used only by the next forward branch needs no boxed boolean.

For a receiver selected by a conditional expression, the compiler checks
both inputs and every incoming edge. If only copies intervene before the
send, one comparison suffices to distinguish the targets. Two plain
readers can select the already checked field values directly. The frame
still records the selected receiver for later uses and side exits.

The compiler follows forward jumps and gives each arm its own register
types, values and pending writes. It can therefore inline an early return
or a shared tail even when the two arms return different types. Zero is
truthy. Only `false` and `nil` take the false arm. Cinder keeps comparison
results live when a short-circuit expression tests the same result again.
For sparse sends, the compiler can fuse a mask with a comparison when
both arms overwrite the scratch value before another read. A straight-line
path reuses unboxed integer results while preserving boxed state for side
exits. For a pre-tested `i < n` loop, one budget check at entry suffices
if every continuing path reaches the same `i += 1`, no path rewrites
either operand and all other branches go forward. Then `i + 1` inside
the body cannot exceed the guarded limit.

Each call gets a separate register window. Returning continues at the
next instruction in the caller. A later sibling can reuse the window
after clearing the previous type facts. Each body can have at most 24
bytecodes. The whole expansion of one outer target gets 64 live registers
and 48 operations counting argument copies and duplicated tails. Cycles,
back edges, reads of undefined registers, unsupported sends and larger
bodies retain the Ruby call path.

The VM loads existing integer fields into private slots on each entry.
Two instances of the same class have separate slots. Missing or
noninteger fields, writes to frozen objects and aliases of a writable
slot send execution back to the VM. A helper reads its own new values
immediately. Nested calls share the pending values and publish them to
the slots only when the outermost send succeeds. On normal return or a
side exit, the VM writes the completed values back before running any
more Ruby code.

If no other operation in the region can observe an ordinary global,
the native code records its last completed write and publishes it on
every exit, including a guard miss. Paths without a write leave it unchanged.
Aliases, variable traces, extension hooks and special output streams
disable this optimization.

Other calls pass the bytecode position and a per-invocation context
directly to a Tungsten function. This avoids creating a closure for
each native invocation and boxing the position at each callback.

The callback caches two targets per eligible send at the start of a
span. It checks the receiver class (including singleton classes),
method version, visibility and arity. A site that first encounters
an ordinary allocator during native execution can still cache a
simple constructor inside the callback.

Consecutive bytecodes that need Ruby can share one callback. A direct
send resumes at the following instruction, so it runs exactly once.
Global reads and writes now have bytecodes that call the same VM
operations as the interpreter, including aliases and variable hooks.
An ordinary hash literal collects keys and values before inserting
them, bypassing `Hash#[]=`.

The native code and VM share the live registers, so the GC can see new
objects and a callback can observe mutations immediately. This path
uses no speculative collection updates. It checks method versions,
tracing, scheduling and frame identity after each callback. A failed
guard returns the first unexecuted bytecode position, even when the
preceding call produced a side effect. A raised exception leaves the
native frame before the VM propagates it to the original caller.
Recursive invocations have their own frame and callback state.

### Inlining loops and branches

A hot Ruby caller can compile a short helper's entire loop into its
own native body. Each expansion has a separate register window and a map
from local bytecode positions to expanded instructions. Jumps stay within
the helper. An early return writes the caller's result register and jumps
to the end of that expansion. After inlining, the compiler checks types
and register initialization across the combined control flow.

For example, in `total += work(x, 4)`, inlining can make the limit of
`work` a known constant. The compiler follows literal assignments and
copies within the same basic block. It can unroll a pre-tested inner
loop with a fixed bound, one positive increment and a straight-line body.
Each copy has its own arithmetic and lookup guards. Unrolling is limited
to eight trips and 48 copied instructions. The whole method must still
fit in 192 instructions. Larger or variable loops keep their branches.

The VM validates all inlined call targets before entering native code.
A failed guard anywhere in the combined loop rolls back the whole
compiled region. The bytecode caller can then re-enter an individually
compiled helper. This matters for a late exception following earlier
hash, array or instance variable writes.

### Integer code generation

A loop with an invariant limit, an integer start and one positive constant
increment can check its worst-case trip count once on entry. The compiler
follows copies and constant negation and tracks absolute bounds through
integer operations. A proven bound can remove checks on operands, results,
or both. For example, a sum observed only at return can use an i64
accumulator when the maximum change per iteration is at most 2³⁷. Even
2²⁴ iterations plus a signed 48-bit seed then fit. The final value is
checked before publication. Other loops keep their individual guards.

Integer multiplication requires signed 32-bit factors. Adjacent integer
division and modulo share a hardware divide when the operands are unchanged
and no branch enters between them. A nonzero remainder with opposite signs
requires Ruby's floor adjustment. Division by zero and values requiring
promotion fall back to Ruby.

### Array access

Methods can read `a[i]`, `a.size` and `a.length` from ordinary Array
arguments. Read-only code uses the actual array storage, including its
slice offset, and checks the type tag of each loaded element. The first
element selects an Integer or Float specialization. Negative indices count
from the end. A loop test such as `i < a.length` can prove that an access
before the increment is in range. Other accesses check both bounds.

For an input used only by `items[i].size` or `items[i].length`, WIRE
can stage an integer array of lengths. It refreshes the lengths at every
entry, including when an element changed in place. The array may mix
ordinary arrays, hashes and strings. Strings use character lengths.
Staging is bounded to 256 elements and 4,096 bytes per string. Custom
methods, unsupported elements or an escaping item prevent this path.

A method with `a[i] = value` stages its array arguments in private typed
buffers. A successful native return copies them back. On a failed guard,
the VM resumes at the start of the compiled region with the original
collection contents, so no write runs twice.
The copy loops use typed buffers for integers and floats. Their cost is
proportional to the array sizes. Writers require distinct,
mutable arrays of at most 65,536 elements each, with one numeric type per
array. Growth, invalid indices, mixed writes, subclasses, singleton
methods and redefined array operations use the VM.

### Instance variables and receiver dispatch

On entry the VM resolves each receiver from `self`, an argument, a local
or a read-only chain of instance variables. A receiver can be an ordinary
Ruby object, class or module. The compiler tracks which input supplies
each receiver. Whole-method inlining needs a single receiver source.
The [loop region compiler](#calls-back-into-ruby) also supports a branch
that selects between two receivers. Different instances can use the same compiled
method as long as their targets and field types still match.

Each numeric instance variable has a typed slot. Multiple reads and
writes through the same receiver use that slot. An unconditional first
write before any branch can initialize a new field. Otherwise a read
requires an existing small Integer or Float. A frozen writer, type
change or two paths to the same writable field sends the call to the VM.
The VM publishes field and array writes on native success.
If a guard fails, the VM also undoes direct hash updates before retrying.

The compiler expands helpers up to three calls deep, with at most
24 bytecode instructions per helper. A helper requiring a constructor
prefix stays outside the expansion. The VM checks arity, visibility and method identity.
For ordinary instances it can reuse a successful lookup while the class
and method version match. It still reads fields from the current instance.
Singletons, classes and modules always require a fresh lookup. Generated
readers and writers lower to field operations. Replacing a helper or
changing its visibility can invalidate a call.

A straight-line prefix ending in a local assignment from `new` runs once
in the VM. WIRE starts after that assignment, with the initialized locals.
A failed guard resumes there, so even a constructor with observable side
effects runs exactly once. The VM rechecks eligibility after construction.

### Direct hash storage

WIRE handles `h[k]`, `h[k] = v`, `h.size` and `h.length` for ordinary
hashes with small Integer keys. For existing keys it operates on the
VM's actual key-value pairs. The hash owns a lazy index of entry positions.
An assignment to an existing value preserves the index. Appending,
deleting or clearing entries invalidates it, including through `replace`
and `rehash`. Every call binds the current entry array. A read checks the
tag of the live value. A write can replace only an inline Integer.

For a hash with at least 16 entries at compilation, the compiler selects
one of three ways to locate an existing pair.

- Consecutive keys in insertion order use the key minus the first key.
  Read-only code needs just a fixed-size header for this layout.
- If the integer span is at most four times the number of keys, a table
  maps the offset from the minimum key to its insertion position.
  Empty slots represent holes in the range.
- Wider spans use open addressing. When the original keys all land in
  distinct buckets, WIRE checks the first bucket and the full key. A
  different key in that bucket sends execution back to Ruby. When the
  original keys collide, a general lookup checks up to 16 positions.

A missing key on the positional or single-probe paths sends the call to
Ruby, including default handling or growth. The general path for smaller
or colliding tables also handles integer defaults and new keys. The
index records additions in order, and the VM appends them
only after success. A freshly constructed empty local uses a reusable
insertion buffer. A hash can grow, so length tests stay inside the loop.

During a specialized hash loop no Ruby callbacks or thread switches can observe
intermediate stores. On the first write to an existing pair in a call,
WIRE saves its old integer and records the position in an undo log.
Repeated stores to that pair need no additional log space. Success leaves
the updates in place. On failure the VM restores only touched pairs and
discards pending insertions before resuming bytecode. Ordinary warm calls
avoid copying or scanning the full hash. The initial index build and
rebuilds after structural changes still take time proportional to the
number of entries.

Within a basic block the compiler tracks register copies so a read and
write such as `h[k] = h[k] + 1` can share a lookup. An intervening store,
a changed receiver or key, or a control-flow join prevents reuse.

The index accepts up to 65,536 existing entries. Empty tables have room
for 2,048 pending inserts. A full index, a long probe chain, unsupported
keys or values, subclasses, singleton methods, identity hashes, default
procs and keyword hashes use the VM. Writers exclude aliases, frozen
hashes and active iterators. Aliased readers must share a layout.

### Limits

Numeric, array and hash operator guards refresh on a change to the VM's
method version. Tracing, coverage, step limits, active signal polling and
thread scheduling exclude native execution. A callback can run only
operations that the bytecode compiler accepts. Literal blocks outside
the supported iterator forms, splatted arguments and keywords that
require the AST interpreter still prevent method compilation.
The callback path hands non-integer
arithmetic back to the VM. Specialized float loops retain their own path.
The compiler accepts up to 192 instructions and 64 frame registers after
expansion. Methods, regions and blocks share a limit of 128 installed
native bodies per JIT instance. The maximum
execution budget is 2²⁴ backward-branch checks per call. Cinder retains
code for the process lifetime.

## Native array headers and copy callers

The [new caller compiler](#copying-arrays-inside-a-block) improved the
64-copy reduction **4.40×**. On the longer samples it now beats YJIT by
**1.29×**. A producer returning its copies to Ruby improved **1.26×**
and beat YJIT by **1.53×**. Both wins held in all nine paired passes.

Each row uses 1,024-element boxed arrays. Times are process CPU
microseconds per method call, measured in a fresh process per job,
engine and pass. The intermediate build adds native header allocation
and bulk registration. The final build also compiles the enclosing
caller, compares owner addresses directly and avoids temporary argument
arrays for a single returning producer. Times are medians of pass
medians. Speedups use paired ratios, group results use geometric means.

| Work per call | Prior WIRE | Headers only | WIRE | CRuby interpreter | YJIT | Speedup over prior WIRE |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Read 128 temporary copies | 2.56 | 2.59 | 2.56 | 13.22 | 8.50 | 1.00× |
| Retain and read 64 copies | 17.94 | 17.44 | 4.03 | 8.50 | 5.25 | 4.40× |
| Return 64 copies | 3.78 | 3.28 | 3.00 | 6.13 | 4.66 | 1.26× |
| Write 8 of 64, then read all | 56.44 | 53.69 | 14.31 | 9.88 | 6.13 | 3.91× |
| Write all 64, then read all | 80.50 | 81.25 | 55.75 | 54.38 | 51.63 | 1.45× |

**What changed.** Batching alone improved the returning producer
1.14× and the reduction 1.03×. Most of the reduction gain came from
compiling the surrounding method. The retained workload created all
36,864 headers in 576 registrations per pass, including warmup.
The producer benchmark checks the identity of the returned arrays,
writes one and checks the source and another copy outside the timer.
YJIT still led sparse writes by 2.24× and full writes by 1.05×.

**Order matters.** Running all five jobs in one process per build
initially suggested 16.17× and 9.11× improvements on the write jobs.
The old build's sparse case took 225.94 µs in that sequence and 56.44 µs
in isolation. Its ordinary detach path searches the view registry.
Accumulated registrations are a plausible explanation. Both sets of
timings are archived. The table uses isolated processes for every job.

### Short calls and other workloads

The older timer encloses one method call at a time. The cost of calling
the workload and taking timestamps matters more in this comparison.

| 1,024-element arrays | Prior WIRE, µs | WIRE, µs | YJIT, µs | Speedup |
| --- | ---: | ---: | ---: | ---: |
| 128 read-only copies | 10 | 10 | 7 | 1.00× |
| 64 retained copies | 28 | 12 | 5 | 2.25× |
| Write 8 of 64 copies | 42 | 18 | 7 | 2.28× |
| Write all 64 copies | 84 | 58 | 43 | 1.46× |

All eight [size cases](#array-duplication-by-size) improved in all
nine passes. WIRE improved 1.87× overall. YJIT still won each short
case. For 32 copies from a single source WIRE took 13, 12 and 11 µs
at 256, 4,096 and 65,536 elements respectively.

Across 27 block and array cases, WIRE improved 1.09× overall and YJIT
remained 2.16× as fast. On the original 50 warm workloads, WIRE was
nearly unchanged (1.003×) and beat YJIT on 46 of 50, with a 1.82×
geometric mean advantage. The first 16 calls, including compilation,
slipped about 3% against the previous release. The largest warm
decline was `hash_read` (65 to 67 µs). These broad results and the
short-call timings support keeping WIRE opt-in.

### Should Tungsten arrays share storage?

The native diagnostic made 32 shallow copies of one fresh boxed array.
It wrote to zero, eight or all 32 copies, then checked every result
after timing. Times are median elapsed microseconds from nine passes
after three warmups. The last two columns call the Ruby VM's ownership
helpers from Tungsten. They are prototypes for comparing costs.

| Elements | Writes | Tungsten `dup` | Eager bulk copy | Shared individually | Shared in one batch |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 256 | 0 | 11.75 | 6.25 | 1.29 | 0.71 |
| 256 | 8 | 11.54 | 6.21 | 6.71 | 4.96 |
| 256 | 32 | 11.67 | 6.38 | 22.79 | 21.50 |
| 4,096 | 0 | 144.21 | 89.17 | 1.42 | 0.79 |
| 4,096 | 8 | 146.38 | 83.79 | 34.58 | 27.79 |
| 4,096 | 32 | 147.29 | 92.46 | 101.08 | 115.46 |

Large read-mostly boxed arrays are good candidates for sharing.
When all copies change, eager bulk copying wins at both sizes.
These timings exclude a general write barrier in ordinary Tungsten
code. A language-wide change would need to handle already borrowed
pointers, native stores and intentional aliases such as `slice_view`.
The public Tungsten array behavior is unchanged.

### Verification

All 318 WIRE checks passed. Each guest mode matched 26,786 CRuby
outputs across 20 programs. The compiled host passed 263 runtime checks
and both interpreters passed 256 each. Array slice growth and nested
byte-array views passed on the native and Tungsten interpreter hosts.
The native storage test exercised 384 families and another 4,134 views
across collections, including survivors of evicted owners. Two separate
probes reproduced existing differences with CRuby on both releases.
They cover a copy taken inside `shuffle!` and float formatting after
mixed integer and float arithmetic.

The clean compiler build reported `WARNING stage 1 and stage 2 .ll differ!`.
With just the runtime change applied, the build gave the same warning.
Both stages were byte-identical to their respective clean baselines.

### Reproducing the longer measurements

The December 19 comparison used release builds on an Apple M3 Max with
macOS 27.0.1, Clang 23.1.7 and CRuby 4.0.10. The builds used the same
isolated host snapshot, compiler and Clang wrapper supplying declarations
for `dispatch_apply_f` and `w_rt_bigint_compare_mag`. The host was shared.
The 61,995 checked Ruby samples used a serial, rotating engine order.
The longer comparisons used nine passes of 15 samples per job with
three WIRE or five CRuby warmups. Each sample times 32 calls, reduced
to 16 for sparse writes and eight for writes to every copy. The original
workloads use the [preceding protocol](#array-copy-loops-and-yjit).
This round did not cover Linux or all of RubySpec.

```sh
cat languages/ruby/bench_runtime.rb languages/ruby/bench_wire_calls.rb > build/ruby-copy.rb
for job in long_dup long_retain long_return long_sparse long_write; do
  TUNGSTEN_RUBY_WIRE=stats build/tungsten-ruby build/ruby-copy.rb --cpu 15 3 "$job"
  ruby --disable-yjit --disable-zjit build/ruby-copy.rb --cpu 15 5 "$job"
  ruby --yjit --disable-zjit build/ruby-copy.rb --cpu 15 5 "$job"
done
```

## Array copy loops and YJIT

WIRE now [compiles read-only uses of a duplicate](#copying-arrays-inside-a-block)
and batches appends when each duplicate needs its own identity. On long
samples, **128 temporary copies improved 61.41×** and beat YJIT by
**3.44×**. **64 retained copies improved 11.14×**. YJIT still led
that workload by **3.52×**. Each comparison held in all nine passes.
The speedup depends on what the Ruby program does with each copy.

### Why the old gap was so large

The old WIRE path already shared the slots. Neither the loop taking
128 temporary copies nor the one retaining 64 copies entered a block
kernel. In a macOS sample of the temporary-copy job, host method
dispatch accounted for 35 of 413 leaf samples and symbol comparisons
for 24. On the retained job the same functions accounted for 51 and
39 of 371 samples. Some symbols were merged by the linker. These
counts describe sampled CPU activity and do not assign every cycle
to a particular Ruby operation.

CRuby shares large arrays in [`Array#initialize_copy`](https://docs.ruby-lang.org/en/4.0/Array.html#method-i-initialize_copy).
On the test machine, `ObjectSpace.dump` showed separate 40-byte headers
with the same shared root for a 1,024-element source and its duplicate.
After a write, the duplicate occupied 8,232 bytes. With YJIT enabled,
`GC.stat` measured 128.01 allocated objects per 128 calls to `dup`.

[YJIT compiles hot basic blocks](https://docs.ruby-lang.org/en/4.0/jit/yjit_md.html).
On this build, `RubyVM::YJIT.insns_compiled` included the send for
`dup` and the bytecodes for length, indexing, integer addition and
append in the respective blocks. The interpreter control below
measures how much of CRuby's advantage remains without the JIT.

| Work per call | Prior WIRE | WIRE | CRuby interpreter | YJIT | WIRE speedup | YJIT gain over CRuby interpreter |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Read 128 temporary copies | 243.41 | 3.91 | 21.34 | 13.50 | 61.41× | 1.56× |
| Retain and read 64 copies | 301.25 | 27.19 | 13.59 | 7.81 | 11.14× | 1.72× |

To reduce timer noise, each timed sample in this table runs the
original method 32 times. Values are microseconds **per method call**.
Each array has 1,024 elements. The temporary workload reads the length
and last element. The retained workload builds a result array of
distinct headers and sums both ends of every copy.

Even with YJIT off, CRuby was 11.32× and 22.31× as fast as prior
WIRE on these two loops. The old implementation paid for a block
invocation, lookups and several Ruby operations on each iteration.
The new code reads the original array directly when the duplicate
cannot escape. Retained copies still require distinct headers, tracked
views and an output array. On the optimized retained loop, a second
profile showed 27 of 198 leaf samples in host method dispatch and
16 in symbol comparison. The host function that
creates array views appeared in 14 sampled stacks, 12 of them in
allocation. These counts include the caller and the loop. The optimized
read-only process returned an empty call graph, so its comparison
relies on timings and path counters.

A separate experiment measured the benefit of entering the warmed
wrapper directly after optimizing the blocks. It improved the temporary
case 2.81× and the retained case 1.32× across five paired passes.

### Size and mutation controls

The following rows use the [previous size sweep](#array-duplication-by-size)
and the original unbatched timer. The first two duplicate 16 previously
unduplicated sources. The others retain 32 results. All inputs are
prepared before the timer starts.

| Workload | Elements per array | Prior WIRE, µs | WIRE, µs | YJIT, µs | Speedup |
| --- | ---: | ---: | ---: | ---: | ---: |
| 16 first copies | 256 | 263 | 38 | 3 | 6.87× |
| 16 first copies | 4,096 | 266 | 44 | 3 | 6.04× |
| One source | 256 | 200 | 43 | 4 | 4.63× |
| One source | 4,096 | 184 | 42 | 4 | 4.62× |
| One source | 65,536 | 189 | 41 | 4 | 4.53× |
| Two sources | 256 | 280 | 34 | 4 | 8.65× |
| Two sources | 4,096 | 283 | 33 | 4 | 8.75× |
| Two sources | 65,536 | 285 | 32 | 4 | 9.03× |

| 1,024-element arrays | Prior WIRE, µs | WIRE, µs | YJIT, µs | Speedup |
| --- | ---: | ---: | ---: | ---: |
| 128 calls to `Array#dup` | 277 | 17 | 11 | 16.35× |
| 64 retained copies | 332 | 43 | 7 | 7.83× |
| Write 8 of 64 copies | 433 | 65 | 11 | 6.66× |
| Write all 64 copies | 470 | 125 | 77 | 3.57× |

The read-only job eliminated all 2,304 temporary copies per pass,
including warmups. The three retained jobs created all 3,456 copies,
of which 2,560 shared storage and 896 used eager copying. There were
400 detachments. New WIRE kernels read 3,456 rows and committed 1,288
column updates. A cold eight-iteration block used ordinary dispatch
before promotion.

All eight size cases improved in every paired pass, by **6.38×** as
a group. YJIT still won all eight. The three 64-copy cases improved
**5.71×** together and YJIT remained **3.94×** as fast. Each short
measurement includes a single call through the Ruby timing harness.
With this cost included, even the temporary case took 17 µs to YJIT's
11 µs. The longer samples amortize harness and timer overhead.

Across the 27 block and array cases, WIRE improved **1.34×** overall,
with YJIT still **2.40×** as fast. Four mixed iterator callers slipped
3% as a group. On the original 50 warm workloads, WIRE was nearly flat
against the previous build (1.005×), winning 46 of 50 against YJIT
and running **1.77×** as fast overall. The two largest declines were
`stride` (182 to 196 µs) and `append_value` (154 to 169 µs). Neither
persisted in an isolated follow-up with nine pairs of 65 calls after
five warmups (175 to 175 µs and 137 to 134 µs respectively).

### Verification and reproduction

All 312 focused WIRE checks passed. Each guest mode matched 24,677
CRuby outputs across 19 programs, including 5,271 new outputs. Runtime
checks passed on the compiled host (263) and both tree-walking hosts
(256 each). Both interpreters also matched the guest smoke test.
The storage test kept 384 families of arrays across host collections.

A separate probe found the same discrepancy as before. When a custom
random generator takes a duplicate during `shuffle!`, CRuby 4.0.10
exposes subsequent swaps through that duplicate. Both Tungsten releases
preserve the contents seen by the generator. This probe is outside the
passing counts. This run did not cover Linux or the full RubySpec suite.

The December 19 measurements used an Apple M3 Max with macOS 27.0.1,
CRuby 4.0.10 and ZJIT disabled. Both WIRE executables used the same
isolated compiler and host source snapshot, `--release` and the same
Clang 23.1.7 wrapper supplying two missing declarations. All timed
comparisons ran serially with rotating engine order on a shared host.
Process CPU time excludes startup. The clock resolves approximately
1 µs. Times are medians of pass medians, speedups are medians of
paired ratios and group ratios are geometric means.

The copy comparisons used nine passes of 15 measurements. WIRE warmed
up three times per job. CRuby warmed up five times on the longer
samples and 100 times on the original jobs. The original 50 warm
benchmarks use the preceding five-pass protocol. The final comparison
includes 56,325 checked timings. Run one pass of the longer control
with the release executable built above.

```sh
cat languages/ruby/bench_runtime.rb languages/ruby/bench_wire_calls.rb > build/ruby-copy.rb
set -- long_dup long_retain
TUNGSTEN_RUBY_WIRE=stats build/tungsten-ruby build/ruby-copy.rb --cpu 15 3 "$@"
ruby --disable-yjit --disable-zjit build/ruby-copy.rb --cpu 15 5 "$@"
ruby --yjit --disable-zjit build/ruby-copy.rb --cpu 15 5 "$@"
```

## Array duplication by size

On the size sweep, WIRE was **1.96×** as fast as the preceding build
by geometric mean. All eight cases improved in all nine paired passes.
Increasing the array size 256-fold left the cost of 32 retained copies
between **180 and 201 µs**. For two alternating sources of 65,536
elements, sharing the original allocation improved throughput
**7.01×**. YJIT still finished each of the eight batches in 3–4 µs.

Each row reports process CPU microseconds for a whole batch. The
first two rows duplicate 16 previously unduplicated sources. The
remaining rows retain 32 copies taken from one source or from two
alternating sources. All source arrays are built outside the timer.
Compare sizes within each workload since the checksums differ.

| Workload | Elements per array | Prior WIRE, µs | WIRE, µs | YJIT, µs | Prior WIRE / WIRE |
| --- | ---: | ---: | ---: | ---: | ---: |
| 16 first copies | 256 | 337 | 275 | 3 | 1.22× |
| 16 first copies | 4,096 | 467 | 260 | 3 | 1.77× |
| One source | 256 | 247 | 201 | 4 | 1.23× |
| One source | 4,096 | 278 | 185 | 4 | 1.43× |
| One source | 65,536 | 828 | 180 | 4 | 4.18× |
| Two sources | 256 | 335 | 282 | 4 | 1.10× |
| Two sources | 4,096 | 523 | 282 | 4 | 1.80× |
| Two sources | 65,536 | 2,098 | 298 | 4 | 7.01× |

Each WIRE pass including warmup made 4,032 copies in the size tests.
The prior implementation copied 2,304 buffers and compared slots
for repeated copies. The new one transferred 582 buffers and copied
zero. The host still allocates a distinct header per copy and tracks
it in the view registry.

The earlier 1,024-element benchmarks exercise the cost of a first
write. The retained cases create all 64 siblings before any writes.

| Array workload | Prior WIRE, µs | WIRE, µs | YJIT, µs | Prior WIRE / WIRE |
| --- | ---: | ---: | ---: | ---: |
| 128 calls to `Array#dup` | 448 | 252 | 11 | 1.78× |
| 64 retained copies | 447 | 343 | 8 | 1.34× |
| Write 8 of 64 copies | 583 | 473 | 11 | 1.23× |
| Write all 64 copies | 557 | 470 | 67 | 1.15× |

The three retained workloads improved **1.24×** as a group. YJIT
remained **23.71×** as fast on those three. The repeated `dup`
workload transferred one buffer for 2,304 copies per pass. In the
three retained workloads, 2,560 copies shared storage, 400 detached
and 896 used the eager path. Those counts were unchanged.

Across all 27 prior block and array cases, WIRE improved **1.04×**.
YJIT led that group by **3.16×**. The original 50 warm benchmarks
were nearly flat against prior WIRE (**0.997×**). WIRE won 46 of
those 50 against YJIT and was **1.80×** as fast overall. The largest
paired decline was string concatenation (`joined`), from 37 to 41 µs.
The longer control also slowed from 36 to 39 µs. This workload does
not duplicate arrays and the cause of the slowdown is unresolved.

### Checks and limitations

All 299 WIRE checks passed. Both guest modes matched 19,406 CRuby
outputs each, including 960 new checks with shifted arrays, many
owners and guest collection. The compiled host passed 263 runtime
checks and both interpreter hosts passed 256 each. A separate native
test checked slot addresses and nested object identity for 384 groups
of copies across minor and major host collections.

A separate compatibility probe found an existing difference with
CRuby 4.0.10. When a custom random generator saves an array copy
during the first draw of `shuffle!`, later swaps appear in that copy
on CRuby. Both Tungsten builds preserve the original contents with
WIRE on and off. This probe is separate from the passing comparisons.
This run did not cover Linux or the full RubySpec suite.

### Reproducing the size comparison

```sh
cat languages/ruby/bench_runtime.rb languages/ruby/bench_wire_calls.rb > build/ruby-storage.rb
set -- retain_256 alternate_256 retain_4096 alternate_4096 retain_65536 alternate_65536 first_256 first_4096
TUNGSTEN_RUBY_WIRE=stats build/tungsten-ruby build/ruby-storage.rb --cpu 15 3 "$@"
ruby --yjit --disable-zjit build/ruby-storage.rb --cpu 15 100 "$@"
TUNGSTEN_BACKEND=clang bin/tungsten -o build/ruby-storage-test --release languages/ruby/test_wire_storage.w
build/ruby-storage-test
```

The December 18 comparison used the [preceding WIRE release](#iterator-callers-and-shared-array-copies)
and the same isolated host source snapshot, compiler and Clang 23.1.7
wrapper for both release builds. The wrapper supplies missing
declarations for `dispatch_apply_f` and `w_rt_bigint_compare_mag`.
The Apple M3 Max ran macOS 27.0.1 and CRuby 4.0.10 with YJIT.
All benchmarks ran serially, rotating engine order on a shared host.
The timer excludes startup and resolves approximately 1 µs. For each
row the time is the median of nine pass medians and the speedup is the
median of paired ratios. Each pass measured 15 calls after three WIRE
or 100 YJIT warmups. The original 50 use the same five-pass protocol
as the preceding comparison. The full run checked 55,245 timings.

## Iterator callers and shared array copies

On December 18, compiling an outer loop together with its iterators
made the four new mixed callers **18.08×** as fast as the preceding
WIRE release. YJIT was still **1.50×** as fast as WIRE on those four.
The three existing repeated calls improved **14.10×**. The three new
retained-copy cases improved **1.32×**. All seven new cases improved
in every paired pass.

The first three rows below each do 32 batches of 32 iterations.
The next four run two 32-element loops on each of 32 outer trips.
Each array copy contains 1,024 elements. The last two array rows
include the cost of preparing the destination.

| Iterator caller | Prior WIRE, µs | WIRE, µs | YJIT, µs | Prior WIRE / WIRE |
| --- | ---: | ---: | ---: | ---: |
| 32 calls to `times` | 229 | 15 | 6 | 15.00× |
| 32 calls to `each` | 228 | 17 | 7 | 13.41× |
| 32 yielding loops | 210 | 15 | 7 | 13.93× |
| Nested literal iterators | 269 | 21 | 13 | 13.30× |
| Two wrappers in `times` | 456 | 20 | 13 | 23.05× |
| Two wrappers in `while` | 402 | 17 | 13 | 23.65× |
| Two literal iterators in `while` | 306 | 20 | 13 | 14.75× |

| Array workload | Prior WIRE, µs | WIRE, µs | YJIT, µs | Prior WIRE / WIRE |
| --- | ---: | ---: | ---: | ---: |
| 128 calls to `Array#dup` | 653 | 357 | 9 | 1.82× |
| 64 retained copies | 475 | 332 | 6 | 1.43× |
| Write 8 of 64 copies | 550 | 430 | 9 | 1.29× |
| Write all 64 copies | 514 | 416 | 52 | 1.23× |
| Conditional `map!` | 36 | 37 | 26 | 0.97× |
| Indexed writes in reverse order | 45 | 44 | 13 | 1.02× |

The new workload group installed six native callers covering 12
iterator sites and four inlined helper calls per pass. Including
warmups, 611 calls ran natively with zero guard exits. Of 3,456
retained copies, 2,560 used shared storage, 400 detached and 896
used the eager path after write-heavy batches.

Copying remains the largest gap in this group. Each `dup` still
creates a Ruby array, checks the boxed slots and registers a host
view. Even a copy that stays read-only pays for these steps. The
repeated `dup` workload used one snapshot for all 2,304 copies in
each pass. For immediate full overwrites, the conditional `map!`
case was 1 µs slower than before.

Across the original 20 block workloads, WIRE improved **1.62×**.
The conditional in-place map and branching yield with a captured
bias each slowed by 1 µs. With the seven new cases included, WIRE
improved **2.27×** and YJIT led by **3.30×**. WIRE remained faster
on the single `each` reduction and nested Proc call.

The original 50 warm cases measured **1.007×** the preceding release.
Twenty-one paired ratios improved, 20 tied and nine declined. The
largest decline was `observed` (10 to 11 µs). The first 16 calls,
including compilation, were flat at 1.000×. WIRE won 46 of the 50
warm cases against YJIT and was **1.80×** as fast overall on that
group. The 14 additional controls measured 1.007× the prior release.
The workload mix still matters enough to keep WIRE opt-in.

All 292 WIRE checks passed. Both guest modes matched 18,446 CRuby
outputs, including 2,544 generated iterator results and 120 snapshots
covering 20 array mutators. The runtime tests passed on the compiled
host (263) and both interpreter hosts (256 each). The new fallback
checks also caught an unqualified `each` frame. The VM now reports
`Array#each` with base label `each`.

### Reproducing the iterator and copy measurements

With the release runner from the build instructions, run the new
workloads at the repository root.

```sh
cat languages/ruby/bench_runtime.rb languages/ruby/bench_wire_calls.rb > build/ruby-iterators.rb
set -- mixed_direct mixed_wrappers mixed_while changing_iters retain_buffers sparse_buffers write_buffers
TUNGSTEN_RUBY_WIRE=stats build/tungsten-ruby build/ruby-iterators.rb --cpu 15 3 "$@"
ruby --yjit --disable-zjit build/ruby-iterators.rb --cpu 15 100 "$@"
```

The prior binary is the release measured in
[Yielding loops and block entry](#yielding-loops-and-block-entry).
Both releases used the same host sources, compiler and Clang 23.1.7
wrapper supplying two missing declarations. The Apple M3 Max ran
macOS 27.0.1 and CRuby 4.0.10 with YJIT. Runs were serial with
rotating engine order on a shared host. Process CPU time excludes
startup, includes workload entry and resolves about 1 µs.

The 27 block and copy workloads used nine passes of 15 samples after
three WIRE or 100 YJIT warmups. The original 50 warm workloads plus
five supplements used five passes of 20 calls with adaptive WIRE
thresholds and 100 YJIT warmups. Calls 6–20 supplied warm timings.
Fourteen additional controls used nine passes of 65 samples after
five WIRE or 100 YJIT warmups. All 52,005 timed answers were checked.
Tables report medians of per-pass medians. Each speedup is the median
of paired ratios, summarized across workloads by geometric mean.
The comparison covers macOS release microbenchmarks. Linux and full
RubySpec performance were outside this run.

## Yielding loops and block entry

On December 18, compiling the method and block together reduced a
1,024-trip `while` with `yield` from **166 to 12 µs**. A block that
branches and reads a captured bias fell from **476 to 16 µs**. The
three yielding loop workloads improved **13.67×** by geometric mean.
The two repeated iterator entry workloads improved **1.26×** and the
eight array allocation, transform and write workloads **1.24×**.

All 20 block workloads improved over the prior release, by **1.71×**
as a group. Across the nine original cases, WIRE improved **1.46×**
and YJIT retained a **2.02×** lead. Across all 20, YJIT led by
**4.43×**. WIRE won the `each` sum and nested Proc call. The largest
gaps were repeated short calls and duplicating arrays without writing
to the copy. WIRE still copies the elements eagerly. The short calls
still pay for Ruby method dispatch and the caller's environment.

| Existing workloads, 1,024 iterations | Prior WIRE, µs | WIRE, µs | YJIT, µs | Prior WIRE / WIRE |
| --- | ---: | ---: | ---: | ---: |
| `times` sum | 16 | 14 | 5 | 1.13× |
| `each` sum | 16 | 15 | 16 | 1.07× |
| `times` with `yield` | 17 | 15 | 7 | 1.13× |
| `while` with `yield` | 166 | 12 | 5 | 13.75× |
| Nested `Proc#call` | 18 | 16 | 22 | 1.12× |
| `map` | 27 | 26 | 10 | 1.04× |
| Conditional sum | 17 | 15 | 6 | 1.13× |
| Append to a result array | 31 | 28 | 11 | 1.11× |
| Update two captured locals | 19 | 17 | 5 | 1.12× |
| Branch between two sums | 22 | 20 | 7 | 1.10× |
| Conditional append with two captures | 31 | 29 | 7 | 1.07× |
| Indexed writes in reverse order | 49 | 38 | 11 | 1.32× |
| Conditional `map!` | 35 | 30 | 22 | 1.17× |

| New workloads, per batch | Prior WIRE, µs | WIRE, µs | YJIT, µs | Prior WIRE / WIRE |
| --- | ---: | ---: | ---: | ---: |
| 32 calls to `times` | 243 | 188 | 5 | 1.29× |
| 32 calls to `each` | 227 | 185 | 6 | 1.23× |
| 32 yielding loops | 1,020 | 168 | 5 | 6.12× |
| Branch and captured bias in `yield` | 476 | 16 | 6 | 30.38× |
| 16 calls to `Array.new` | 414 | 266 | 14 | 1.55× |
| 128 calls to `Array#dup` | 895 | 522 | 7 | 1.72× |
| Append to a supplied array | 22 | 20 | 11 | 1.10× |

The first three entry cases split 1,024 iterations across 32 calls.
They include the Ruby wrapper method around each block. The two array
controls allocate or duplicate 1,024-element arrays and read their
length and last element. The copy control uses 128 copies because a
trial with 16 finished within a single clock tick on YJIT. It leaves
the copies unmodified. The conditional `map!` case above duplicates
the input and then writes every element.

The counters distinguish a faster yield from removing individual block calls.
In each pass of the original block group, WIRE compiled one yielding
loop after the first call. All 17 subsequent calls completed natively.
The seven new cases recorded 586 native yielding calls, zero guard
misses and 1,153 direct iterator entries per pass, including warmups.

The WIRE checks include 14 new cases covering multiple yield sites,
exception backtraces, overflow, binding changes, method replacement,
tracing and array identity. All 276 checks passed. Both guest modes
matched CRuby on 15,782 outputs. The 48 generated yielding loops ran
1,472 native calls and took 64 guard exits. Runtime checks passed on
the compiled host (263) and both interpreter hosts (256 each).

### Other workloads

The original 50 warm cases measured **1.005×** the prior release.
Fifteen paired ratios improved, 29 tied and six declined. The largest
decline was `hash_read` (60 to 65 µs). WIRE was **1.84×** as fast as
YJIT on this group, with 46 wins, one tie and three losses. The first
16 calls including compilation measured 1.27× the prior release.
Much of this gain came before native entry in numeric loops such as
`stride`. These loops do not yield, so this result cannot be attributed
to the new yielding loop compiler.

The 14 repeated controls measured **1.04×** the prior release.
Folding an invariant helper from the first iteration brought
`short_times` from 14 to 12 µs and `short_fields` from 20 to 17 µs.
`short_yields` went from 16 to 14 µs. WIRE remains opt-in.

### How to reproduce the block comparison

Use a release runner from the build instructions above. For the seven
new workloads, run the following commands at the repository root.

```sh
cat languages/ruby/bench_runtime.rb languages/ruby/bench_wire_calls.rb > build/ruby-blocks.rb
set -- enter_times enter_each enter_yield weighted_yield fill_buffer dup_buffer append_buffer
TUNGSTEN_RUBY_WIRE=stats build/tungsten-ruby build/ruby-blocks.rb --cpu 15 3 "$@"
ruby --yjit --disable-zjit build/ruby-blocks.rb --cpu 15 100 "$@"
```

The prior binary is the one measured in
[Block branches, captures and array writes](#block-branches-captures-and-array-writes).
Both release builds used the same host sources, compiler and Clang
23.1.7 wrapper supplying two missing declarations. This was an Apple
M3 Max running macOS 27.0.1 with CRuby 4.0.10 and YJIT. Runs were
serial, with engine order rotated across passes on a shared machine.
Process CPU time includes workload entry and excludes startup. The
clock resolves about 1 µs. Timings are medians of per-pass medians.
Speedups use the median of paired ratios for each workload and the
geometric mean across workloads.

The 20 block workloads used nine passes of 15 calls after three WIRE
or 100 YJIT warmups. The original 50 and five supplemental cases used
five passes of 20 calls with adaptive WIRE thresholds and 100 YJIT
warmups, timing calls 6–20 for the warm comparison. Fourteen controls
used nine passes of 65 calls after five WIRE or 100 YJIT warmups.
All 49,170 timed answers were checked. These measurements cover
macOS microbenchmarks only. Linux and full RubySpec performance
remain unmeasured for this change.

## Block branches, captures and array writes

On December 18, the three targeted workloads improved **29.1×** over
the preceding WIRE release by geometric mean. The full nine-workload
block group improved **3.09×**. YJIT was still **3.00×** as fast
across that group, with its largest lead on a bytecode `while` loop
that calls `yield` on every trip (5 µs versus 167 µs). WIRE led on
the nested Proc call (18 µs versus 22 µs).

| Work per call, 1,024 iterations | Prior WIRE, µs | WIRE, µs | YJIT, µs | Prior WIRE / WIRE |
| --- | ---: | ---: | ---: | ---: |
| Conditional sum | 572 | 17 | 6 | 33.65× |
| Append to a result array | 614 | 32 | 12 | 19.12× |
| Update two captured locals | 765 | 20 | 6 | 38.45× |
| Branch between two sums | 770 | 23 | 6 | 32.55× |
| Conditional append with two captures | 618 | 33 | 7 | 18.91× |
| Indexed writes in reverse order | 601 | 51 | 11 | 11.82× |
| Conditional `map!` | 74 | 38 | 22 | 1.97× |

All seven rows improved in all nine passes against the prior release.
The four new controls improved **10.94×** as a group. YJIT ran
**3.43×** as fast as WIRE on these four. The remaining array costs
include destination allocation and copying. A blockless `Array.new`
with a large repeated default now grows once and fills the slots
with the same reference.

The original 50 warm workloads remained close to the preceding
release (0.997×). Five paired ratios improved, 33 tied and 12 declined.
The largest slowdown was about 4.5% on `alternating`. The first 16
calls together, including compilation, measured 1.005×. WIRE ran
**1.816×** as fast as YJIT and won 46 of the 50 warm cases. WIRE
remains opt-in.

### Execution checks

Each measured WIRE pass of the nine block workloads, including warmup,
completed 147,456 native batch iterations. The conditional sum, two
captured writes and array append each accounted for 18,432 iterations.
The four new controls added 73,728 native iterations per pass.
Neither group had a native batch miss.

The separate mixed-input tests exercised guard failures. The VM and
WIRE agreed with CRuby on 420 additional results, including late
overflow, exceptions and varying array elements. WIRE discarded 226
batches in these tests. The checks also uncovered two fallback bugs.
An overridden `Array#<<` now uses Ruby dispatch, and applying bitwise
operators to a Float receiver now honors Ruby method lookup.

### Running the block comparison

The first three rows were part of the nine ordinary block workloads.
The other four are new controls. Each sample processes 1,024 elements.
The index test includes allocating and filling the destination.
The in-place map includes copying its input so every sample starts with
the same values. For a local check, run the same guest on both engines.

```sh
cat languages/ruby/bench_runtime.rb languages/ruby/bench_wire_calls.rb > build/ruby-blocks.rb
set -- branch_capture block_push two_captures split_sum selected_push reverse_writes branch_map_inplace
TUNGSTEN_RUBY_WIRE=stats build/tungsten-ruby build/ruby-blocks.rb --cpu 15 3 "$@"
ruby --yjit --disable-zjit build/ruby-blocks.rb --cpu 15 100 "$@"
```

The Apple M3 Max ran macOS 27.0.1 and CRuby 4.0.10 with YJIT. The prior
WIRE binary was the release measured in [Ordinary Ruby blocks](#ordinary-ruby-blocks).
The two release builds shared the same compiler, host source snapshot
and Clang 23.1.7 wrapper for two missing declarations. Runs were serial
with rotating engine order on a shared host. The timer excludes launch
and includes entry to the workload block. It resolves about 1 µs.

Both block groups used nine passes of 15 checked samples after three
WIRE or 100 YJIT warmups. The original 50 plus five supplemental cases
used five passes of 20 samples with adaptive WIRE thresholds and 100
YJIT warmups. Calls 6–20 supplied the warm timings. Fourteen separate
controls used nine passes of 65 samples after five WIRE or 100 YJIT
warmups. This yielded 46,335 checked timings. The table shows medians
of per-pass medians. Ratios are medians of paired ratios, summarized
by geometric mean across workloads. This run covers macOS release
microbenchmarks and excludes Linux and the full RubySpec suite.

## Ordinary Ruby blocks

On December 18, the nine new block workloads ran **40.3×** as fast as
the preceding WIRE build by geometric mean. All nine improved. WIRE
beat YJIT on the nested Proc call and tied it on the array reduction.
YJIT led on the other seven and was **9.4×** as fast across these
nine workloads. The largest remaining costs are individual block
invocations with branches, array mutation or multiple captured writes.

| Work per call, 1,024 iterations | Prior WIRE, µs | WIRE, µs | YJIT, µs | Prior WIRE / WIRE |
| --- | ---: | ---: | ---: | ---: |
| `times` with a captured sum | 4,198 | 18 | 5 | 233.22× |
| `each` with a captured sum | 4,223 | 16 | 16 | 257.76× |
| `times` with nested `yield` | 6,113 | 18 | 7 | 340.56× |
| `while` with `yield` | 7,464 | 166 | 5 | 45.13× |
| `times` with `Proc#call` | 7,398 | 18 | 22 | 411.00× |
| `Array#map` | 64 | 30 | 10 | 2.13× |
| Conditional sum | 6,628 | 560 | 6 | 11.84× |
| Append to a result array | 2,887 | 608 | 11 | 4.76× |
| Update two captured locals | 4,519 | 739 | 5 | 6.10× |

The earlier `short_yields` control calls a read-only helper with a
constant argument and adds the varying index. The new path evaluates
the helper once per eligible batch and still checks each addition.
Median process CPU time for 128 yields fell from **232 to 16 µs**
(14.56× paired). YJIT measured 2 µs. The other short controls improved
from 21 to 15 µs for 256 invariant calls and from 27 to 20 µs for
128 field-based calls.

### Earlier workloads

Across the original 50 warm workloads, WIRE was **1.799×** as fast as
YJIT and won 46 of 50. YJIT led on short field reads, retained object
links, observable string appends and array checkpoints. Relative to the
preceding WIRE build the geometric mean was essentially flat at
**1.003×**. Six paired ratios improved, 35 tied and nine declined.
The largest decline was about 4% on `indirect`. Small differences are
sensitive to timer resolution and host load. Including warmup and
compilation, the first 16 calls took about **1.3% longer** across the
same 50 cases. WIRE remains opt-in.

### What the profiles showed

One-second macOS samples on the preceding release put method dispatch
and symbol comparisons near the top for ordinary 128-item blocks.
The isolated `times`, nested `yield` and `Proc#call` cases had zero native
method entries. Their arithmetic alone could never trigger promotion.
The older `short_yields` control did trigger it, but still paid for
argument arrays, block scopes and register maps on each yield.

The nine new controls pass 1,024 varying values per measured call
to reduce the effect of the 1 µs clock resolution. They use no hot
numeric helper method. In each WIRE process the counters showed six
native block bodies, 92,160 completed batch iterations, zero batch
guard failures and zero compiled Ruby methods. This includes warmup.
The `while` case still executes a bytecode loop and enters the scalar
block individually. Branches, pushes and two captured writes use
bytecode for the block itself.

To run the block controls from the repository root with a release CLI

```sh
cat languages/ruby/bench_runtime.rb languages/ruby/bench_wire_calls.rb > build/ruby-blocks.rb
set -- times_capture each_capture yield_times yield_while proc_call mapped \
  branch_capture block_push two_captures
TUNGSTEN_RUBY_WIRE=stats build/tungsten-ruby build/ruby-blocks.rb --cpu 15 3 "$@"
ruby --yjit --disable-zjit build/ruby-blocks.rb --cpu 15 100 "$@"
```

The Apple M3 Max ran macOS 27.0.1 and CRuby 4.0.10 with YJIT.
Both WIRE releases used the same compiler and host source snapshot
with the same Clang 23.1.7 wrapper supplying two missing declarations.
The baseline was the preceding measured release. The engines ran
serially in rotating order on a shared host. Launch time is excluded.
The guest timer includes the cost of entering the workload block.

Each block workload ran in nine passes of 15 checked samples after
three WIRE or 100 YJIT warmups. The earlier 14 controls ran in nine
passes of 65 samples with five WIRE or 100 YJIT warmups. The original
50 workloads and five additional controls used five passes of 20
samples, no WIRE warmup and 100 YJIT warmups. Calls 6–20 supplied their
warm timings. In all, the comparison checked 44,715 timed answers.
Times are medians of per-pass medians. Speedups are median paired
ratios, summarized across workloads by the geometric mean.
These numbers cover microbenchmarks on macOS. They do not measure
RubySpec or Linux performance.

## Short calls, guest collection and sparse dispatch

On December 18, WIRE improved **1.17×** over the preceding release
and ran **1.78×** as fast as YJIT across the same 50 warm workloads.
It beat YJIT on 46 of 50. The four remaining YJIT wins were short
field reads, retained links, observed string appends and array checkpoints.
Against the preceding release, 48 paired ratios improved, `append`
tied and `stride` slowed about 2%. WIRE stays opt-in.

| Warm workloads | Cases | Wins vs YJIT | Prior WIRE / WIRE | YJIT / WIRE |
| --- | ---: | ---: | ---: | ---: |
| Main loops | 23 | 23 | 1.073× | 2.156× |
| Calls and allocations | 27 | 23 | 1.263× | 1.515× |
| Dispatch subset | 15 | 14 | 1.283× | 1.441× |
| All workloads | 50 | 46 | 1.172× | 1.782× |

Compilation still matters on short runs. Over the first 16 calls,
including warmup and compilation, the gain was **1.022×** over prior
WIRE. Across workloads the median third call took 375 µs versus 371 µs
previously. The new yield path also lowers the cost of invoking a
workload from the Ruby timing loop. These numbers include that cost.

### Focused controls

These are process CPU microseconds per complete invocation from nine
passes. The first three rows time a batch. Ratios pair the engines within
each pass. The controls do not add cases to the 50-workload comparison.

| Work per invocation | Prior WIRE | WIRE | YJIT | Prior / WIRE |
| --- | ---: | ---: | ---: | ---: |
| 256 invariant four-trip sums | 162 | 28 | 5 | 5.89× |
| 128 invariant field-based calls | 119 | 34 | 5 | 3.49× |
| 128 yields with a varying index | 1,131 | 281 | 3 | 4.05× |
| 1,000 retained links | 55 | 50 | 28 | 1.08× |
| 2,047 links discarded every 16 | 109 | 99 | 58 | 1.11× |
| 16,000 links followed by `GC.start` | 2,177 | 1,046 | 1,154 | 2.07× |
| 128 sends in 32,768 trips | 158 | 99 | 118 | 1.59× |

The first two controls reuse results. The third still invokes the block
with every index. It shows the largest remaining short-call gap. The
two shorter allocation tests improved in seven of nine passes. The
explicit collection test improved in all nine against prior WIRE and
seven against YJIT. It includes construction and a full guest collection.
The two engines have different collectors and different sets of roots.

The sparse loop already had zero VM callbacks. Its generated body
shrank from 1,328 to 1,184 bytes after mask fusion, integer forwarding
and the entry budget check. It beat YJIT in all nine control passes.

To run these controls independently with a release CLI, use the same
guest program on each engine. For example, from the repository root

```sh
cat languages/ruby/bench_runtime.rb languages/ruby/bench_wire_calls.rb > build/ruby-entry.rb
TUNGSTEN_RUBY_WIRE=stats build/tungsten-ruby build/ruby-entry.rb --cpu 65 5 \
  short_times short_fields short_yields linked transient collect_links sparse
```

### Measurement details

The Apple M3 Max ran macOS 27.0.1 and CRuby 4.0.10 with
`--yjit --disable-zjit`. Both release executables used the same host
compiler and runtime snapshot and Clang 23.1.7 compatibility wrapper
as the preceding run. The baseline was that run's measured binary.
Other jobs were active. Measurements ran serially in rotating engine
order. Times are medians of per-pass medians. Group ratios are geometric
means of median paired ratios. The clock resolves about 1 µs.

Five passes of 20 checked calls used calls 6–20 for warm comparisons.
WIRE used adaptive thresholds and YJIT received 100 warmups. Including
one multibyte and four shared-caller controls, this yielded 16,500
timings. Fourteen controls added 24,570 timings over nine passes with
65 calls after five WIRE or 100 YJIT warmups. These measurements exclude
process launch and full RubySpec execution.

## Retained objects, string growth and field reads

On the same 50 workloads as the [preceding comparison](#guarded-integer-calls-and-temporary-collections),
WIRE improved **1.11×** over the guarded Integer build and ran **1.55×**
as fast as YJIT by geometric mean. WIRE won 40 warm comparisons with
YJIT, tied one and lost nine. Including compilation in the first 16
calls, WIRE improved **1.03×** over the preceding build.

| Warm workloads | Cases | WIRE wins vs YJIT | Previous WIRE / WIRE | YJIT / WIRE |
| --- | ---: | ---: | ---: | ---: |
| Main loops | 23 | 23 | 1.027× | 2.088× |
| Calls and allocations | 27 | 17 | 1.184× | 1.197× |
| Dispatch subset | 15 | 11 | 1.263× | 1.125× |
| Five nested helpers | 5 | 5 | 1.250× | 1.377× |
| Three original targets below | 3 | 0 | 1.449× | 0.418× |

All three targets improved, although YJIT still leads at their original
sizes. These are median warm process CPU times in µs per invocation.
The speedup pairs the engines within each pass.

| Original workload | Previous WIRE | WIRE | YJIT | Speedup over previous |
| --- | ---: | ---: | ---: | ---: |
| 1,000 linked objects | 116 | 58 | 23 | 2.04× |
| 256 appends with `bytesize` | 19 | 17 | 4 | 1.06× |
| 4,096 alternating field reads | 41 | 30 | 22 | 1.41× |

Nine repeat passes measured 54, 16 and 28 µs respectively for WIRE.
At 8,192 appends with `bytesize`, WIRE took 50 µs against YJIT's 101.
At 32,768 reads WIRE took 141 µs against YJIT's 162. These two long
cases are controls outside the 50-workload comparison.

The new [multibyte growth case](bench_wire_calls.rb) reads character
length before each append, byte length afterward and character length
again on exit. The old implementation repeatedly materialized and
scanned the growing string. For 256 appends, median CPU time fell from
25,756 to **20 µs**, compared with **387 µs** for YJIT. This case is
also excluded from the 50-workload result.

### Remaining costs

One-second macOS samples showed allocation and hash probes in the
original linked loop. Inline fields avoid building an instance-variable
hash per link, but each retained link still needs an object and guest
GC tracking. Dispatch and allocation still appear in the short string
samples. The reader loop spends much of its time in generated code.
Its native body shrank from 1,264 to 972 bytes. All three final profile
runs recorded zero callbacks and zero guard misses.

### Measurement details

The December 18 run used an Apple M3 Max, macOS 27.0.1, CRuby 4.0.10
with `--yjit --disable-zjit` and Tungsten Ruby release builds. The
baseline was the exact binary from the preceding comparison. The new
build used the same compiler, core and runtime snapshot and Clang
23.1.7 compatibility wrapper. Unrelated work was running on the host.
Each pass ran one engine at a time and varied their order.

Five passes of 20 calls used calls 6–20 for warm medians. YJIT received
100 warmups. WIRE used its usual compilation thresholds. The 16,500
checked timings include the multibyte case and four shared-caller
controls. Nine passes of 65 calls on eight controls added 14,040 checked
timings. The clock resolves about 1 µs, so small differences on short
cases merit caution. These measurements exclude process startup and
full RubySpec execution. WIRE remains opt-in.

## Guarded integer calls and temporary collections

On 50 warm workloads, WIRE was **1.45× faster than the preceding WIRE
release** and **1.40× faster than YJIT** by geometric mean. It beat
YJIT on 33, tied on one and lost on 16. All 23 main loops won. Calls
and allocations were essentially tied as a group, with large differences
between cases.

| Workloads | Cases | WIRE wins vs YJIT | Previous WIRE / WIRE | YJIT / WIRE |
| --- | ---: | ---: | ---: | ---: |
| Main loops | 23 | 23 | 1.169× | 2.067× |
| Calls and allocations | 27 | 10 | 1.743× | 1.002× |
| Dispatch subset of calls | 15 | 4 | 1.673× | 0.882× |
| Five previously inlined nested calls | 5 | 4 | 1.200× | 1.074× |

The three largest gains came from eliminating callbacks for `Integer#abs`,
buffering temporary hashes and staging element lengths. Excluding those
three, WIRE gained **1.15×** over its previous release. Across all 50,
it also gained **1.15× over the first 16 calls**, including compilation.
The table below gives median warm process CPU time in µs per invocation.

| Workload | Previous WIRE | WIRE | YJIT |
| --- | ---: | ---: | ---: |
| Nested `abs` (`opaque`) | 6,871 | 38 | 37 |
| Temporary hashes (`tables`) | 719 | 18 | 41 |
| Mixed element lengths (`sizes`) | 1,436 | 63 | 100 |
| Temporary arrays (`pairs`) | 108 | 33 | 122 |
| Conditional arrays (`checkpoints`) | 322 | 196 | 91 |
| Append with `bytesize` (`observed`) | 32 | 14 | 3 |
| Append a variable string (`append_value`) | 86 | 77 | 182 |
| Field readers (`readers`) | 40 | 32 | 17 |
| Retained object chain (`linked`) | 86 | 88 | 19 |

One-second macOS samples showed method dispatch in `opaque` and
`sizes` and frequent allocation in `tables`. The previous `opaque`
profile recorded 761,856 callbacks over 186 native returns, or 4,096
per invocation. The new version recorded zero. A separate control ran
four receiver pairs through one caller. Caching four guarded versions
reduced misses from 60 to 9 per 80 calls. These four runs are excluded
from the main comparison.

YJIT still leads on retained objects, byte counts during appends and
field readers. Samples of `linked` showed allocation and hash probes
for objects that remain reachable. The nine-pass repeat measured
89 µs for WIRE and 21 µs for YJIT on that case. It also confirmed
the improvement on `append_value` at 80 µs versus 90 µs previously.

### Measurement details

The December 18 run used an Apple M3 Max on macOS 27.0.1 and CRuby
4.0.10 with `--yjit --disable-zjit`. Both Tungsten Ruby release builds
used the same installed compiler, working copy of core and runtime,
and Clang 23.1.7 with a wrapper supplying two missing LLVM declarations.
The previous Ruby sources came from `f5aa64400`.

Five passes rotated and reversed engine order. Each timed 20 checked
calls per workload. YJIT had 100 warmups. WIRE started in bytecode
with its usual compilation policy. Warm medians use calls 6–20.
Ratios are medians of paired comparisons within each pass. The main
run and shared-caller control yielded 16,200 checked timings. Nine
longer repeats of six cases added 10,530. These tests exclude process
startup and do not measure full RubySpec performance. WIRE remains opt-in.

## Guarded nested method calls

WIRE inlined all five supported [nested call workloads](bench_wire_calls.rb)
and beat the branch-aware release in all 35 warm comparisons. Across
these cases it was **29.47× faster warm** and **4.47× faster over the
first 16 invocations**, including compilation. YJIT was **1.13× faster**
than WIRE on this group.

Each invocation selects between two objects on 4,096 iterations.
The table shows median warm process CPU microseconds per invocation.
The last two columns are paired speedups over the preceding release.
These can differ from the ratio of the displayed medians because
each comparison pairs measurements from the same pass.

| Helper | VM | Previous WIRE | WIRE | CRuby | YJIT | Warm speedup | First 16 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Call in the second arm | 2,746 | 1,351 | 62 | 342 | 36 | 25.52× | 3.64× |
| Two levels, including explicit self | 1,668 | 2,757 | 54 | 404 | 63 | 28.85× | 5.36× |
| Early return in a nested call | 3,744 | 2,386 | 63 | 634 | 54 | 37.94× | 4.44× |
| Delegation through a field | 3,549 | 2,101 | 53 | 587 | 48 | 39.64× | 4.38× |
| Nested field write | 1,584 | 1,214 | 64 | 336 | 55 | 20.08× | 4.72× |
| Built-in call on one arm | 10,697 | 8,134 | 7,760 | 307 | 42 | 1.01× | 1.04× |

The first row is the unchanged `indirect` case from the preceding
benchmark. Its second arm calls an ordinary Ruby method. The old
compiler also called Ruby on every iteration of the early return and
delegation cases. For the two-level call and field write, both
receivers had the same class. The old compiler saw frequent cache
hits and left those loops in bytecode. The new compiler resolves the
nested targets in all five cases before deciding whether callbacks
would cost too much.

After the restart, 11 additional passes on these six workloads
gave **29.92×** over the previous release on the five supported
cases. YJIT was **1.11× faster** than WIRE on that group. The original
nested case took 46 µs with WIRE, 1,167 µs with the previous release
and 35 µs with YJIT. The improvement held across both measurements
despite the change in absolute times.

### What the profiles showed

Separate two-second macOS samples put the previous nested calls in
`RbWireCallCode#run` and `RbVM#run_frame`. The five supported workloads
now run through `RbWireLeafSite#run`. Counters recorded zero callbacks
or misses in all five. The control invoked `Integer#abs` on one arm.
That operation has no Ruby bytecode to inline, so this release called
back into Ruby once per outer send. All 4,096 sends used that path,
including iterations that skipped the unsupported arm. The later
[Integer specialization](#guarded-integer-calls-and-temporary-collections)
handles this case.

### Broader results

The six suites yielded 50,526 checked timings. Ratios above one
indicate that the new WIRE release took less CPU time.

| Group | Cases | Previous WIRE / WIRE | VM / WIRE | YJIT / WIRE |
| --- | ---: | ---: | ---: | ---: |
| All call cases | 27 | 1.861× | 26.60× | 0.59× |
| Calls excluding the five new paths | 22 | 0.994× | 24.21× | 0.54× |
| Main loops | 23 | 1.000× | 27.27× | 1.76× |
| Hash updates | 6 | 0.999× | 8.90× | 1.43× |
| Short calls | 7 | 0.999× | 30.57× | 1.95× |
| Short calls carrying a break value | 7 | 0.993× | 22.96× | 1.42× |
| Cold counted batches | 11 | 0.994× | 1.28× | 0.44× |

A separate 11-pair repeat of the five main loops with the smallest
previous/current ratios put the group within 0.1% of parity. Histogram
remained slower. In a longer check with 31 alternating pairs of 64
invocations, it took 147 µs against 144 µs previously, about 2.1%
slower by paired medians. Both builds reported 1,240 bytes of native
code and zero helper calls inlined for that loop. The cause of this
small difference remains unclear.

### Measurement and verification

Both releases were built with Clang `--release` for ARM64 on an
Apple M3 Max running macOS 27.0.1. The baseline is the branch-aware
release, rebuilt with the same Cinder, core and runtime sources.
The installed compiler predates two LLVM declarations in this checkout.
Both builds used the same wrapper to supply missing declarations for
`dispatch_apply_f` and `w_rt_bigint_compare_mag` in temporary IR.
The compiler, core and runtime sources were unchanged.

The [driver](bench_wire.rb) rotated engine order over seven passes and
started a new process per engine, pass and workload. Warm results use
the final 13 of 16 invocations. CRuby 4.0.10 ran with and without YJIT
and had 100 additional warmups for warm comparisons. Cold batches had
no extra warmup. Speedups use the median of within-pass time ratios
and the geometric mean across cases. Host load was high and varied
over the run. The host restarted after the cold and call suites.
The incomplete main loop pass was discarded and that suite restarted
using the same verified binaries. Treat small differences cautiously.

All 193 [WIRE tests](test_wire.rb) passed. CRuby, the VM and WIRE
agreed on 13,508 generated results. Of the 20 new pairs of nested
methods, 18 inlined both targets. A separate diagnostic build confirmed
that the other two reached operation 49 and kept their Ruby calls.
The runtime tests passed 262 checks compiled and 255 on each interpreter.
The focused ruby-spec comparison matched on 2,428 examples and 6,376
expectations with WIRE disabled and enabled. Both runs reported no
failures, errors or tags. Two of the 168 files contained no active
examples in either mode.

## Branch-aware method inlining

The [call benchmark](bench_wire_calls.rb) selects between two receivers
on each of 4,096 iterations. Previously the compiler could select a
receiver but entered Ruby whenever the helper itself branched. The
first four cases now execute both arms over the course of the loop
without any Ruby callbacks. They ran **12.20× faster** as a group and
beat the preceding release in all 28 paired warm comparisons. YJIT
remained **1.44× faster** than WIRE on this group.

| Helper | VM | Previous WIRE | WIRE | CRuby | YJIT | Warm speedup | First 16 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Add or subtract a field | 1,740 | 537 | 46 | 215 | 31 | 11.75× | 2.40× |
| Choose a step and join | 1,801 | 626 | 48 | 277 | 37 | 12.47× | 2.54× |
| Two early returns | 1,697 | 511 | 46 | 230 | 30 | 10.96× | 2.29× |
| Conditionally negate a field | 1,993 | 741 | 56 | 250 | 37 | 13.79× | 2.70× |
| Nested Ruby call on one arm | 2,406 | 1,201 | 1,209 | 258 | 36 | 0.99× | 0.99× |

Times are median process CPU microseconds per warm invocation. The
last two columns use the median of seven paired previous/current
ratios for the warm calls and the total of all 16 calls respectively.
The latter includes the two VM calls and the call that compiles.
That third call alone took 702–789 µs for the four new cases.

Separate two-second macOS samples showed execution moving from
`RbWireCallCode#run` and `RbVM#run_frame` to `RbWireLeafSite#run`.
The nested call deliberately uses an ordinary Ruby method on one
arm. This release made 4,096 callbacks per invocation there. The
[next release](#guarded-nested-method-calls) added the guard for it.

The [driver](bench_wire.rb) rotated engine order over seven passes,
with fresh processes per workload. It used the last 13 of 16 calls
for warm medians. CRuby 4.0.10 had 100 additional warmups with and
without YJIT. Group ratios are geometric means of the paired medians.
The host was busy, so small differences may reflect load.

Both Tungsten Ruby 4.0.9 releases used Clang `--release` on an Apple
M3 Max running macOS 27.0.1. The previous release includes straight-line
field helpers and late deferral. The new one also fixes comparison
reuse across branches in Cinder. The installed compiler predates two
LLVM declarations in this checkout. For both builds a wrapper supplied
the missing `dispatch_apply_f` and `w_rt_bigint_compare_mag` declarations
in temporary IR. The compiler, core and runtime sources were unchanged.

### Effect on other workloads

Across 46,606 checked timings the largest change was in the call
suite. The table gives the median paired speedups aggregated by
workload group. Values above 1 mean WIRE took less time.

| Group | Cases | Previous WIRE / WIRE | VM / WIRE | YJIT / WIRE |
| --- | ---: | ---: | ---: | ---: |
| All call cases | 22 | 1.570× | 26.08× | 0.59× |
| Calls excluding the four new native paths | 18 | 0.996× | 24.04× | 0.57× |
| Main loops | 23 | 1.003× | 27.52× | 1.76× |
| Hash updates | 6 | 0.999× | 9.08× | 1.43× |
| Short calls | 7 | 1.011× | 31.86× | 1.95× |
| Short calls carrying a break value | 7 | 0.996× | 23.80× | 1.42× |
| Cold counted batches | 11 | 1.003× | 1.28× | 0.44× |

For 18 calls of 32 iterations, both releases deferred compilation.
The first seven pairs suggested a 14% slowdown. A separate 31-pair
repeat alternating release order gave 146 µs previously and 148 µs
now, a 1.4% difference by paired ratios. The 682 additional timings
across all 11 cold workloads gave a group speedup of 1.001×.

### Checks for branch inlining

All 184 [WIRE tests](test_wire.rb) passed. CRuby, the VM and WIRE
agreed on 10,268 generated results, including 3,240 checks of 40
branching helper targets. A short-circuit case exposed a Cinder bug
that discarded a comparison result after its first branch. A focused
[backend test](../../bits/tungsten-cinder/spec/cinder_spec.w) passed
for integer and floating-point comparisons on native ARM64 and for
generated x86-64 code under Rosetta.

The Ruby runtime tests passed 262 checks compiled and 255 on each
interpreter. With WIRE disabled and enabled, the focused ruby-spec run
matched file by file across 142 files, 2,124 examples and 5,908
expectations with zero failures, errors or tags. This run covered
methods, comparisons, branches and related language features.

## Dynamic field access and short batches

On 16 December 2026, four alternating-receiver loops stopped calling
back into the Ruby VM. Their warm speedup over the preceding release was
**12.00×** by the geometric mean of paired ratios. YJIT was still
**1.62× faster** across the same four. In the two batches that previously
compiled with just two and nine calls left, WIRE now stayed in bytecode
and finished within 5% of the VM's time by paired medians.

### Changing receivers

The [guest program](bench_wire_calls.rb) selects between two objects on
each of 4,096 iterations. The first four cases previously made 4,096
callbacks per warm invocation. All four now make zero. The final case
keeps its branch inside the callee and still makes every callback.
The table gives median process CPU microseconds per warm invocation.
Speedup uses the median of seven paired previous/current ratios.

| Helper | VM | Previous WIRE | Current WIRE | CRuby | YJIT | Speedup |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Add or subtract a field | 2,021 | 781 | 74 | 388 | 43 | 10.59× |
| Generated reader | 2,593 | 497 | 64 | 277 | 27 | 7.69× |
| Negate a field and read it back | 2,393 | 1,059 | 76 | 470 | 57 | 16.48× |
| Call a generated reader from a helper | 2,283 | 1,017 | 73 | 516 | 48 | 15.46× |
| Branch inside the helper | 2,555 | 788 | 789 | 352 | 46 | 1.01× |

Each of the first four beat the preceding release in every pass.
Counting all 16 calls per process, including the first two VM calls
and compilation, their gains were 2.42×, 2.03×, 3.04× and 3.00×.
The difference between cold and warm timings matters for short programs.

The earlier profiles showed VM frame execution, direct sends and callback
handling. Two-second macOS samples of the new release showed the native
helper path on all four workloads. The conditional control still showed
VM dispatch and frame execution. For that control YJIT took about
one seventeenth as much time by the individual medians.

### Work left in a counted batch

The [cold driver](bench_wire_warmup.rb) measures the full `times` batch
in a fresh process, including warmup and compilation but excluding startup
and source loading. The last column shows native returns in the previous
and current releases. All durations are process CPU microseconds.

| Trips × calls | VM | Previous WIRE | Current WIRE | Force call 3 | CRuby | YJIT | Native returns |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 32 × 10 | 166 | 165 | 164 | 511 | 21 | 19 | 0 → 0 |
| 32 × 18 | 210 | 656 | 219 | 594 | 30 | 29 | 2 → 0 |
| 4 × 72 | 584 | 930 | 539 | 583 | 23 | 531 | 9 → 0 |
| 32 × 64 | 660 | 847 | 533 | 574 | 87 | 577 | 48 → 0 |
| 32 × 512 | 3,838 | 991 | 937 | 821 | 666 | 710 | 496 → 496 |
| 4 × 512 | 3,497 | 1,257 | 1,382 | 830 | 131 | 620 | 449 → 449 |
| 50,000 × 6 | 6,700 | 2,676 | 2,782 | 2,593 | 11,542 | 10,749 | 4 → 4 |

The three deferred rows improved by 2.79×, 1.73× and 1.31× in paired
runs. The longer batches kept their compilation points. The 4 × 512
and 50,000 × 6 controls were slower in this run. Forcing call three
remained useful on some long runs of tiny loops, at a substantial cost
when the batch ended quickly.

In a separate 21-pair repeat, the 32 × 18, 4 × 72 and 32 × 64 cases
improved by 2.69×, 1.77× and 1.21×. WIRE won 21, 18 and 16 pairs
respectively. The slower long-batch results did not repeat consistently.
The paired ratios were 0.99× for 4 × 128, 0.97× for 32 × 512, 1.04×
for 4 × 512 and 1.00× for 50,000 × 6. The method can still compile
too late if the actual number of calls per yield differs from the
estimate or if there is no counted batch.

### Warm controls

These are geometric means of the per-workload median paired speedups.
Each column divides the named engine's time by current WIRE time.

| Workloads | Cases | Previous WIRE | VM | CRuby | YJIT |
| --- | ---: | ---: | ---: | ---: | ---: |
| Four new field paths | 4 | 12.00× | 34.52× | 5.91× | 0.62× |
| All allocation, string and call cases | 18 | 1.74× | 24.10× | 2.51× | 0.57× |
| Main loop suite | 23 | 0.99× | 27.42× | 9.34× | 1.70× |
| Hash updates | 6 | 0.99× | 9.17× | 3.37× | 1.33× |
| Warm short calls | 7 | 1.02× | 30.90× | 11.49× | 1.87× |
| Partial callers with a saved break value | 7 | 1.00× | 24.35× | 9.52× | 1.42× |

### Measurement and verification

Both Tungsten Ruby 4.0.9 releases used Clang `--release` and the same
sources for Cinder, core and runtime on an Apple M3 Max running macOS
27.0.1. The installed compiler predates two LLVM declarations now used
by core. A build wrapper supplied just the missing declarations for
`dispatch_apply_f` and `w_rt_bigint_compare_mag` in temporary IR for
both builds. The checkout's compiler and core were unchanged.

The [driver](bench_wire.rb) rotated runner order through seven passes.
Each workload ran in a fresh process per engine and pass. Warm loop
measurements use the last 13 of 16 calls per process. CRuby 4.0.10 ran
with and without YJIT and had 100 extra warmup calls in the warm tests.
No extra warmup preceded cold batches. Profiling ran separately. The
host was busy during the comparison, so small differences may reflect
scheduling and CPU frequency.

Checks covered 43,470 main timings, 612 diagnostic batches and 294
additional batch timings. All 175 WIRE tests passed. CRuby, the VM
and WIRE agreed on 7,028 generated results. These included 1,716 new
return values and field states across 22 guarded targets. The runtime
suite passed 262 checks compiled and 255 on each interpreter. A focused
RubySpec run matched file by file with WIRE off and on across 137 files,
1,994 examples and 5,730 expectations. Both modes reported zero failures,
errors and tags.

## Cold compilation and callbacks

On 16 December 2026, the first compilation of an integer sum took
**242 µs**, down from **360 µs**. Three loops could now run without a
Ruby callback. A fourth still called into Ruby on every iteration and
improved from 770 to 600 µs. Keep WIRE opt-in. Even after these changes
a short batch that just crosses the compilation threshold can finish
much faster in bytecode.

### First compilation

We timed the phases inside `RbWireJit.compile` in 21 pairs of fresh
processes, alternating the two releases. The new version won all 21 pairs.
These are median elapsed microseconds. The total is the median of the
complete intervals, so individual medians need not add up to it.

| Phase | Previous | Current |
| --- | ---: | ---: |
| Architecture, argument types and compiler setup | 6 | 7 |
| Lowering to WIRE | 69 | 67 |
| Creating the ARM64 encoder | 127 | 11 |
| Preparing executable memory | 42 | 44 |
| Compiling the native body | 112 | 111 |
| **Total** | **360** | **242** |

The CPU feature probe accounted for most of the difference. Sampling
44,000 recompilations of an already parsed method in each build also
showed dispatch, allocation and register planning. That repeated test
amortizes process-wide initialization. The phase timings above isolate
what the first compilation pays.

### Cold loop batches

The [cold driver](bench_wire_warmup.rb) starts a fresh process for each
batch. Timing begins just before the first Ruby call and includes warmup
and compilation. It excludes process startup and source loading. Values
are median process CPU microseconds across seven passes.

| Trips × calls | VM | Previous WIRE | Current WIRE | Force call 3 | CRuby | YJIT |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 0 × 40 | 223 | 273 | 227 | 352 | 7 | 272 |
| 4 × 6 | 87 | 135 | 89 | 344 | 6 | 5 |
| 32 × 6 | 90 | 137 | 97 | 338 | 8 | 8 |
| 32 × 10 | 109 | 440 | 114 | 350 | 11 | 12 |
| 4 × 40 | 228 | 556 | 235 | 353 | 10 | 350 |
| 32 × 18 | 153 | 468 | 412 | 340 | 17 | 17 |
| 4 × 72 | 356 | 564 | 591 | 361 | 14 | 350 |
| 50,000 × 6 | 3,546 | 1,827 | 1,636 | 1,601 | 5,564 | 5,527 |

The previous policy waited for 256 trips or call 32. At 512 trips or
call 64, the 32 × 10 and 4 × 40 cases stay in bytecode. The 32 × 18 and
4 × 72 cases still compile late, leaving only two and nine native calls.
The latter cost 27 µs more than the previous release. A separate
four-engine pass showed the same tradeoff, with 32 × 10 falling from
538 to 122 µs and 4 × 72 rising from 663 to 683 µs.

### Callback cost

Warm CPU microseconds per invocation of the [guest loops](bench_wire_calls.rb).
The last column counts callbacks during one current WIRE invocation.
The previous release kept the frequent write and hash literals in the VM.
The current release still declines the hash literal loop.

| Workload | VM | Previous WIRE | Current WIRE | CRuby | YJIT | Callbacks |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Global write on all 4,096 trips | 4,030 | 3,595 | 46 | 184 | 80 | 0 |
| Global write on 128 of 32,768 trips | 1,428 | 403 | 279 | 1,109 | 107 | 0 |
| Alternate two integer helpers 4,096 times | 1,427 | 677 | 46 | 235 | 32 | 0 |
| Alternate two field-reading helpers 4,096 times | 1,632 | 770 | 600 | 253 | 31 | 4,096 |
| Construct 1,024 hash literals | 794 | 759 | 770 | 65 | 44 | VM |

Across paired passes, the first three workloads improved by 79.26×,
1.44× and 13.88×. Including the first two VM calls and compilation in a
16-call batch reduced those gains to 6.59×, 1.26× and 3.13×.
The field-reading control improved in six of seven passes while retaining
all its Ruby sends. Its profile still showed VM frame execution, type
checks and hash lookups. YJIT remained about 19× faster by the two
medians. Forced compilation of the hash literals still spent time
allocating and dispatching, with little benefit over the VM.

### Broader checks

The following ratios are geometric means of the median paired speedups
on each workload. Above 1 means current WIRE was faster.

| Group | Cases | Previous WIRE | VM | CRuby | YJIT |
| --- | ---: | ---: | ---: | ---: | ---: |
| Allocation, strings and calls | 14 | 1.74× | 21.46× | 1.77× | 0.56× |
| Main loop suite | 23 | 1.00× | 26.89× | 8.15× | 1.77× |
| Hash updates | 6 | 1.01× | 9.07× | 3.11× | 1.45× |
| Warm short calls | 7 | 0.98× | 30.18× | 9.95× | 1.87× |
| Partial callers with a saved break value | 7 | 0.99× | 23.24× | 8.14× | 1.42× |

The zero-trip short call looked slower at 4,096 calls per batch
(0.82× paired). At 65,536 calls per batch across 21 fresh pairs the
ratio was 0.99×. The host was busy and the shortest measurements were
sensitive to batch size.

Both Ruby 4.0.9 runners used Clang `--release` on an Apple M3 Max running
macOS 27.0.1. The installed compiler lacked the LLVM declaration for
`w_rt_bigint_compare_mag`, so both builds used the same isolated core
copy with that wide-integer shortcut disabled. The checkout's core and
compiler were unchanged. CRuby 4.0.10 ran with and without YJIT.
Warm loop results use seven rotated passes and the last 13 of 16 calls
per process. CRuby had 100 extra warmup calls in the warm tests.
Sampling and phase instrumentation ran separately from the benchmarks.

The drivers checked 40,432 timings, with 672 more in the large-batch
diagnostic. All 168 WIRE checks passed. CRuby, the VM and WIRE agreed
on 5,312 generated results, including 416 arithmetic and global states.
The runtime suite passed 262 compiled and 255 checks on each interpreter.
The focused RubySpec run matched on 122 files, 1,624 examples and 5,092
expectations with zero failures, errors or tags in both modes. This run
covered integer operations, methods, procs, globals and control flow.
The earlier full-suite results below apply to earlier releases.

## Object and string loops against YJIT

**Across the seven original workloads, warm WIRE ran 11.39× as fast
as the preceding WIRE release and 2.65× as fast as YJIT.** These are
geometric means of paired ratios. WIRE won all seven passes for each
of the five string workloads. Construction with readers was close.
YJIT still won when the caller received the final object.

Including the three additional workloads below brings the ten-workload
geometric means to **6.62× the prior release and 1.47× YJIT**. None
of these comparisons predicts whole-program performance.

### Warm process CPU time

The times below are microseconds per invocation. The two speed columns
divide the other release's time by current WIRE time within each pass.
A ratio above 1 favors WIRE. Rounding and pairing mean the ratios can
differ slightly from the quotients of the displayed medians.

| Workload | Prior WIRE | WIRE | YJIT | Speed vs prior | Speed vs YJIT |
|---|---:|---:|---:|---:|---:|
| Construct and read two fields | 158 | 24 | 25 | 6.71× | 1.04× |
| Construct through a class argument, return the last object | 154 | 24 | 19 | 6.42× | 0.78× |
| Literal, append and size | 847 | 28 | 195 | 29.88× | 6.96× |
| UTF-8 join, emptiness, bytes and characters | 2,339 | 36 | 121 | 66.63× | 3.35× |
| Append a literal | 626 | 122 | 781 | 5.16× | 6.48× |
| Append a string argument | 677 | 104 | 219 | 6.24× | 2.09× |
| Parse an unchanged decimal prefix | 648 | 72 | 258 | 9.01× | 3.58× |

The [two construction workloads](bench_wire_calls.rb) each execute
1,000 Ruby constructions per call. Their intermediate objects stay
private. Both loops materialize the final object. The reader workload
beat YJIT in four passes, tied once and lost twice. The one-microsecond
difference between medians is too small to establish a lead. Returning
the final object through a class argument was slower in every pass.

The literal and UTF-8 loops run 2,048 times with invariant contents.
The [longer string workloads](bench_runtime.rb) append 20,000 chunks
or convert one field 10,000 times. These loops benefit from doing less
work per trip. A 66× improvement in the join loop doesn't imply a
similar change in the cost of a single `String#+`.

### When inputs or object lifetimes change

| Additional workload | Prior WIRE | WIRE | YJIT | Speed vs prior | Speed vs YJIT |
|---|---:|---:|---:|---:|---:|
| Retain all 1,000 objects in a linked list | 114 | 110 | 27 | 1.03× | 0.25× |
| Alternate two decimal fields for 10,000 conversions | 340 | 96 | 213 | 3.53× | 2.28× |
| Read byte count after each of 256 appends | 81 | 45 | 4 | 1.80× | 0.09× |

The linked list requires a real allocation and field storage on every
trip. Alternating inputs use the two-entry query cache. Observing each
append prevents batching. Reading the buffer length directly helped,
but the short loop still pays for entering and leaving native code
and for both operations on every iteration.

### Profiles, measurement and verification

Separate two-second macOS samples covered all seven original workloads
before and after the change. The allocator and field hash probes were
prominent in construction. String joins spent time in method dispatch
and symbol comparisons. Repeated appends showed buffer writes and
lookup overhead. After optimization, more of the samples landed in
the surrounding VM, output code and unsymbolized native code. The
timings above exclude the profiler.

The 16 December 2026 run used an Apple M3 Max on macOS 27.0.1.
Both Tungsten Ruby 4.0.9 builds used Clang `--release`, the same compiler
and the same Cinder and core sources. The installed compiler lacked
the LLVM declaration for `w_rt_bigint_compare_mag`. Both builds used
an isolated source copy with the new wide-comparison shortcut disabled.
The checkout's core and compiler were unchanged.

The [benchmark driver](bench_wire.rb) rotated the engine order across
seven passes. Each workload ran in a fresh process for each engine
and pass. Tungsten ran two VM calls and one compilation call before
the 13 timed warm calls. CRuby 4.0.10 with and without YJIT had 100
warmup calls before the same 16 calls. The tables use medians of the
seven process medians and medians of paired ratios. The host was busy.
Treat small differences cautiously.

Across all 16 calls, including the first two VM calls and compilation,
the geometric mean gain over the prior release fell to 2.19× for the
original seven workloads. For the two object loops it was just 1.16×
and 1.14×. A separate cold test of ten calls with 32 iterations took
622 µs with WIRE and 136 µs with the VM. WIRE remains opt-in.

The 19 arithmetic, collection and helper workloads measured 1.00× the
prior release in aggregate. On the six other allocation and callback
workloads YJIT ran about eight times as fast as WIRE. The results cover
39,256 checked timings including cold starts, hash updates and short
calls. There was no new full-suite or Linux run in this comparison.

The final release passed 160 WIRE checks. The VM and WIRE matched
CRuby on 4,896 generated results, including 640 construction and string
cases. Both modes counted all 40,000 logical allocations in a separate
GC accounting check. The runtime suite passed 262 compiled checks and
255 on each tree-walking host.

A focused RubySpec comparison covered String, Class, GC, ObjectSpace,
assignment, string literals, `while` and `until`. Both modes passed
4,367 examples and 27,962 expectations across 198 files, with identical
per-file counts. Three files had no active examples. The concurrent
runs took 42.993 seconds with WIRE off and 43.146 seconds with WIRE on.
This difference provides no evidence of a suite-wide speedup. See the
[previous full RubySpec comparison](#rubyspec-with-native-objects-and-strings)
for the earlier build.

## Native objects and strings benchmark

**The seven construction and string workloads ran 3.05× as fast as
the preceding WIRE release and 4.70× as fast as the current VM** on
15 December 2026. All seven ran without Ruby callbacks after warmup.
YJIT still led on six of them.

### Construction and string operations

Each column gives the named engine's CPU time divided by the new WIRE
time. Ratios above 1 favor the new WIRE release. The VM is the same
binary with compilation disabled.

| Workload | Previous WIRE | VM | CRuby | YJIT |
|---|---:|---:|---:|---:|
| Construct two fields and read both | 7.37× | 35.67× | 0.49× | 0.15× |
| Construct through a class argument and return the last object | 3.37× | 34.57× | 0.40× | 0.13× |
| Mutable literal, append and size | 2.14× | 1.97× | 0.25× | 0.25× |
| UTF-8 addition, emptiness, bytes and characters | 6.89× | 6.95× | 0.08× | 0.05× |
| Append a literal to a growing string | 1.44× | 1.41× | 1.44× | 1.12× |
| Append a string argument | 2.59× | 1.54× | 0.77× | 0.34× |
| Parse a decimal prefix with `to_i` | 1.78× | 1.39× | 0.72× | 0.40× |
| Geometric mean | 3.05× | 4.70× | 0.44× | 0.23× |

The [object workloads](bench_wire_calls.rb) each construct 1,000
objects per invocation. Both allocated real objects directly in the
native loop. The two workloads completed 196,000 constructions across
the measured adaptive WIRE processes, counting the compilation call.
The benchmark verifies that the reader loop installed two native
readers and neither loop entered a VM callback. The earlier WIRE
release used two callbacks per iteration in the reader loop and one
when returning the last object.

The earlier release left the UTF-8 loop at the first string addition
on every native attempt. The new path handles all four string operations.
The [longer string workloads](bench_runtime.rb) perform 20,000 appends
or 10,000 decimal conversions per invocation.

Two separate three-second CPU profiles of the literal append loop
helped locate a general method call to query the singleton table's size.
A direct lookup and more precise types in the helpers reduced the median
time for 20,000 appends from 2,497 to 731 CPU microseconds in these
diagnostic runs. The seven-pass measurements above compare release
builds without the profiler attached.

### Choosing whether to compile callbacks

The adaptive compiler left the frequent global write and hash literal
loops in bytecode. It compiled both the sparse call site and the
alternating receivers. For a direct policy comparison the same binary
also ran with `TUNGSTEN_RUBY_WIRE_THRESHOLD=3`, forcing compilation.
Both workloads were already hot by the third call.

| Fixed CPU time / adaptive CPU time | First 3 calls | First 16 calls | Warm |
|---|---:|---:|---:|
| Write a global on every iteration | 1.15× | 1.04× | 1.04× |
| Allocate a hash on every iteration | 1.10× | 0.95× | 0.93× |

The cumulative times include warmup and compilation. Avoiding the
compiler paid off early in five of seven passes for hashes and six
of seven for global writes. Forced compilation won the longer hash
comparison in five of seven passes. The policy favors short runs and
does not reconsider a declined loop later in the process.

### Existing paths

| Group | Cases | Previous WIRE | VM | CRuby | YJIT |
|---|---:|---:|---:|---:|---:|
| Original allocation and callback workloads | 8 | 1.42× | 3.26× | 0.50× | 0.14× |
| Global write every 256 iterations | 1 | 1.00× | 3.72× | 2.71× | 0.27× |
| Alternating receivers | 1 | 0.93× | 2.12× | 0.35× | 0.05× |
| Specialized arithmetic, array, object and hash loops | 19 | 0.99× | 36.97× | 9.69× | 1.77× |
| 32 hash updates | 3 | 0.99× | 5.49× | 1.36× | 0.59× |
| 16,384 hash updates | 3 | 1.00× | 14.33× | 6.83× | 3.28× |
| Warm short calls | 7 | 1.00× | 29.13× | 9.66× | 1.77× |
| Short calls returning a saved object via `break` | 7 | 1.00× | 23.27× | 8.20× | 1.37× |

Groups overlap. The first row uses the same eight workloads as the
previous report, including the next two individual rows. The VM
control `sizes` stayed in bytecode and tied the VM. The 19 specialized
loops intentionally exercise supported paths. In particular, the VM
is very slow on the floating-point workloads.

### Measurement details

Both Tungsten releases used Clang 23.1.7, the same Tungsten compiler
and Cinder, and `--release` on a shared Apple M3 Max running macOS
27.0.1. The previous release used adaptive warmup and constructor
callbacks. CRuby 4.0.10 ran with both JITs disabled and with only
YJIT enabled. Engine order rotated over seven passes.

Each workload ran in a fresh process per engine and pass. The reports
use the median of the final 13 of 16 CPU timings per process, then
the median ratio within matched passes and geometric means across
workloads. CRuby and YJIT received 100 extra warmups on the main,
allocation and hash tests. Short-call comparisons warmed all engines
with 100 batches of 32 calls before timing batches of 4,096 calls.
The cold integer batches include compilation from the first call.
Process startup is excluded from these microbenchmarks.

The drivers and a separate check verified 36,904 CPU timings, results
and native execution paths. The shared machine was especially busy
during the allocation and callback comparisons. Some individual
timings varied by more than a factor of two across passes. Small
differences should be treated as inconclusive.

### RubySpec with native objects and strings

Both modes of the benchmark executable passed the full Ruby 4.0.9
spec tree on arm64 macOS. All 3,783 files had identical counts for
examples, expectations, failures, errors and tags. Of those files,
3,289 had active examples and 494 had none.

| Mode | Wall seconds | Child CPU seconds | Examples | Expectations | Failures | Errors | Tagged |
|---|---:|---:|---:|---:|---:|---:|---:|
| VM | 538.184 | 2,056.382 | 35,173 | 132,745 | 0 | 0 | 0 |
| WIRE | 535.813 | 2,053.911 | 35,173 | 132,745 | 0 | 0 | 0 |

The [two controllers](#full-rubyspec-comparison) ran concurrently,
each with eight workers and a fresh guest process per file. Timings
include startup, MSpec and compilation. WIRE finished 0.44% sooner
and used 0.12% less child CPU. A single run under variable load cannot
establish a speedup that small. Keep the VM as the default.

The same release passed 151 WIRE checks and matched CRuby and the VM
on 4,256 generated results. The checks cover GC stress, allocation
tracing, method replacements, constant rebinding during a callback,
string encodings, frozen strings, mutation warnings and both
compilation policies.

## Adaptive compilation benchmark

This comparison predates native object and string helpers and the
callback-frequency policy.

**Keep WIRE opt-in.** On 15 December 2026 the adaptive release ran
the eight allocation and dispatch workloads 2.24× as fast as the
preceding WIRE release. The largest gains came from allocating pairs,
constructing objects and calling methods on alternating receiver types.
Frequent callbacks and mutable strings still cost more than bytecode.

### Allocation and dispatch

Each ratio divides the named engine's process CPU time by the current
WIRE time. A ratio above 1 favors WIRE. The last column counts how
often WIRE beat its own VM in seven passes.

| [Workload](bench_wire_calls.rb) | Previous WIRE | VM | CRuby | YJIT | Wins vs VM |
|---|---:|---:|---:|---:|---:|
| Two-field objects and readers | 4.94× | 4.88× | 0.07× | 0.02× | 7/7 |
| Array pairs and two reads | 5.66× | 5.21× | 2.25× | 1.02× | 7/7 |
| Hash literals | 1.00× | 1.00× | 0.09× | 0.06× | 3/7 |
| Mutable strings | 1.04× | 0.93× | 0.12× | 0.11× | 1/7 |
| Global write every iteration | 4.68× | 0.92× | 0.05× | 0.02× | 2/7 |
| Global write every 256 iterations | 2.11× | 3.58× | 3.42× | 0.26× | 7/7 |
| Alternating receivers | 2.16× | 2.14× | 0.42× | 0.05× | 7/7 |
| Array every 256 iterations | 1.04× | 3.89× | 4.12× | 0.26× | 7/7 |
| Geometric mean | 2.24× | 2.24× | 0.39× | 0.10× | |

The new global bytecodes helped both modes. With WIRE off, the frequent
global write ran 4.48× as fast as on the previous VM. WIRE still paid
for a callback each iteration. The constructor shortcut also used a
callback. The two array workloads needed none. Across these eight
workloads the new WIRE counters recorded 1,312,416 callbacks, including
913,360 direct sends and 98,000 simple constructions.

The first two rows beat the previous WIRE release in all seven passes.
YJIT won all seven passes on every row except array pairs, where WIRE
won four. The speedups over the Tungsten VM leave a substantial gap
to YJIT on most of these workloads.

### Existing loops and short calls

| Group | Cases | Previous WIRE | VM | CRuby | YJIT |
|---|---:|---:|---:|---:|---:|
| Specialized loops | 19 | 1.01× | 39.15× | 12.26× | 1.82× |
| VM controls, `append` and `sizes` | 2 | 1.01× | 0.98× | 0.50× | 0.24× |
| 32 hash updates | 3 | 0.97× | 6.01× | 1.55× | 0.64× |
| 16,384 hash updates | 3 | 1.00× | 15.18× | 8.06× | 3.44× |
| Warm short calls | 7 | 1.01× | 25.56× | 9.48× | 1.57× |
| Short calls returning a saved object via `break` | 7 | 1.01× | 23.59× | 9.43× | 1.38× |

These are geometric means. The 19 specialized loops deliberately
exercise supported operations. Their speedups include float-heavy
programs that run unusually slowly on the VM. The old and new VMs
were within 1.3% of each other across those 19 workloads.

### Cold loop batches

The [warmup driver](bench_wire_warmup.rb) times a batch of calls to
an integer sum in a fresh process. Each time is the median CPU
microseconds for the entire batch, including compilation and excluding
process startup. All three modes use the current executable. Fixed
compiles on call three.

| Loop trips per call | Calls | VM | Fixed | Adaptive | Adaptive native returns |
|---:|---:|---:|---:|---:|---:|
| 0 | 40 | 325 | 617 | 499 | 0 |
| 4 | 6 | 119 | 605 | 243 | 0 |
| 32 | 6 | 155 | 891 | 200 | 0 |
| 32 | 10 | 161 | 777 | 630 | 2 |
| 4 | 40 | 309 | 684 | 990 | 9 |
| 50,000 | 6 | 5,410 | 2,655 | 3,372 | 4 |

Adaptive warmup avoided compiling all three short batches at the top
of the table. For 40 calls of four trips each, compilation on call 32
left too little work to recover its cost. Both policies compiled the
long loop on the third call. The spread there illustrates the timing
noise on this host.

### How the comparisons were measured

Two Clang 23.1.7 `--release` builds used the same Tungsten compiler
and Cinder sources on a shared Apple M3 Max running macOS 27.0.1.
The preceding build had callbacks and a fixed third-call threshold.
Each build ran with WIRE disabled and with WIRE statistics enabled.
CRuby 4.0.10 ran with both JITs disabled and with only YJIT enabled.

The drivers rotated engine order over seven passes. Each workload and
engine ran in a fresh process per pass. For warm results, each process
contributed the median of the last 13 of 16 CPU timings. CRuby and YJIT
received 100 extra warmups on the long loop, allocation and hash tests.
Both short-call scenarios warmed every engine with 100 batches of 32
calls before timing batches of 4,096.

The host was heavily loaded. A process could take twice as much CPU
time in one pass as in another. The tables use the median of seven
within-pass ratios from `paired.tsv`. The drivers' standard output
also gives separate medians, which can tell a different story. For
example, the ratio of separate medians for frequent global writes
favored WIRE by 1.27× even though the VM won five of seven passes.
Treat small differences as inconclusive. All 33,096 raw timings were
checked against the guest answers and expected execution paths.

### RubySpec with adaptive compilation

The final benchmark executable passed the full Ruby 4.0.9 spec tree
on arm64 macOS with WIRE both off and on. The controllers compared
3,783 files in each mode. The example, expectation, error, failure
and tag counts matched for every file. Of these files, 494 had no
active examples.

| Mode | Wall seconds | Child CPU seconds | Examples | Expectations | Failures | Errors | Tagged |
|---|---:|---:|---:|---:|---:|---:|---:|
| VM | 525.379 | 1,842.025 | 35,173 | 132,745 | 0 | 0 | 0 |
| WIRE | 524.225 | 1,843.189 | 35,173 | 132,745 | 0 | 0 | 0 |

The two controllers ran concurrently with eight workers each and a
fresh process per spec file. The elapsed time includes guest startup,
MSpec and any compilation. WIRE finished 0.22% sooner and used 0.06%
more child CPU. This single comparison under load shows no meaningful
suite-wide speedup. See the [controller commands](#full-rubyspec-comparison)
to repeat it. The final executable also passed 135 WIRE checks and
matched CRuby and the VM on 4,256 generated results.

## Allocation and dynamic dispatch benchmark

This earlier comparison predates adaptive warmup and native array allocation.

The VM remains the default. Native code is most useful when a loop
does enough work between callbacks to repay the transition cost.

On 15 December 2026 I compared two Clang 23.1.7 release builds on a
shared Apple M3 Max running macOS 27.0.1. Both used the same compiler
and Cinder sources. **Previous** is the preceding WIRE release with
loop results and boxed local writeback. **VM** and **WIRE** are the
same new executable with compilation off and on. **CRuby** and
**YJIT** use CRuby 4.0.10 with both JITs disabled or only YJIT enabled.

The [driver](bench_wire.rb) rotates engine order and checks each
result against an expected value. Each row gives process CPU
microseconds per invocation, excluding startup. The driver takes the
median of the last 13 of 16 calls in each process, then the median
across seven processes. CRuby and YJIT get 100 additional warmups.
**Call 3** includes WIRE compilation. A VM / WIRE ratio above 1
favors WIRE.

| Workload | Previous | VM | WIRE | VM / WIRE | CRuby | YJIT | Call 3 |
|---|---:|---:|---:|---:|---:|---:|---:|
| points | 23,466 | 6,466 | 6,572 | 0.98× | 96 | 27 | 7,933 |
| pairs | 774 | 824 | 901 | 0.91× | 351 | 167 | 1,562 |
| tables | 16,978 | 1,011 | 1,026 | 0.99× | 87 | 59 | 1,635 |
| strings | 1,864 | 1,814 | 1,991 | 0.91× | 237 | 223 | 2,474 |
| frequent | 23,179 | 22,798 | 22,730 | 1.00× | 268 | 101 | 26,600 |
| sparse | 2,405 | 2,498 | 1,098 | 2.28× | 1,820 | 135 | 1,856 |
| alternating | 1,714 | 1,733 | 1,742 | 0.99× | 331 | 36 | 2,452 |
| checkpoints | 1,975 | 2,037 | 586 | 3.48× | 2,173 | 125 | 1,254 |

The [guest workloads](bench_wire_calls.rb) cover 1,000 two-field
objects with readers (`points`), 4,096 arrays, 1,024 hashes, 2,048
mutable strings and 4,096 alternating receiver calls. The same helper
writes a global every iteration of `frequent` and once every 256
iterations of `sparse`. The latter and `checkpoints` each run 32,768
iterations. The driver checks one installed callback loop, 14 successful
native returns and the exact span count in each WIRE process. All
1,726,368 callbacks across 4,480 timings matched the expected counts.

- WIRE beat the VM in seven of seven passes for both sparse workloads.
  Their geometric mean speedup was 2.81×. For the other six, WIRE used
  3.7% more CPU time on average (geometric mean). Small differences varied by pass.
- The new VM itself was 3.63× faster than the previous release on
  `points` and 16.79× faster on `tables`. Both modes benefit from
  caching the ordinary constructor path and generated attribute readers,
  and from compiling ordinary hash literals to bytecode.
- Across all eight workloads WIRE ran 1.26× as fast as the new VM and
  2.08× as fast as the previous release. YJIT was faster on all eight.
  These ratios describe this workload mix. A single short run also pays
  the compilation cost.

### Existing workloads

In the [main comparison](bench_wire.rb), WIRE beat the VM on all 19
fully specialized workloads. Geometric mean speedups were 36.75× over
the VM and 1.86× over YJIT. YJIT won on `quotients` and `ivar`.
The two controls still ran in bytecode. `append` took 1,053 µs with
WIRE and 1,085 µs without it. `sizes` took 2,860 µs and 2,171 µs
respectively. Both controls pay for an unsuccessful compile attempt
on the third call.

The [hash update benchmark](bench_wire_hash.rb) repeated each layout
with 32 or 16,384 updates. YJIT was 1.59× faster on the short calls.
WIRE was 3.39× faster on the long ones. The six workloads together
were within 1% of the previous release using the geometric mean.

The machine was busy during this run. Individual microbenchmark passes
varied considerably, even on workloads that emitted the same number of
bytes in both releases. Treat small changes as inconclusive.

### Full RubySpec comparison

Both modes passed every file in the Ruby 4.0.9 test tree on arm64
macOS. All 3,783 per-file summaries agreed on example, expectation,
failure, error and tag counts. There were 3,289 files with active
examples and 494 with none.

| Release CLI | Wall seconds | Child CPU seconds | Examples | Expectations | Failures | Errors | Tagged |
|---|---:|---:|---:|---:|---:|---:|---:|
| VM | 441.531 | 2,222.190 | 35,173 | 132,745 | 0 | 0 | 0 |
| WIRE | 441.715 | 2,222.234 | 35,173 | 132,745 | 0 | 0 | 0 |

This was one concurrent comparison on a busy machine. Each controller
used eight workers and a fresh process per file. Both copied the same
release executable. Timings include guest startup, MSpec and any JIT
compilation. They exclude building the CLI and setting up extensions.
The wall times differed by 0.04% and summed child CPU by less than
0.01%. There was no measurable suite-wide speedup. Treat the elapsed
times as a comparison under shared load. Standalone runtimes will vary.

A separate diagnostic run of 16 language, Array and Hash spec files
passed 847 examples. It recorded 14 compiled loops, 189 native returns
and 184 callbacks across the MSpec processes, including the test
framework. These counters only describe that sample. Each isolated
file starts with cold code and a fresh compilation threshold.

To repeat the full comparison after following the
[RubySpec setup](README.md), use the same CLI in both controllers.
The controller accepts an existing release binary via `SPEC_RUNNER`.

```sh
export SPEC_RUNNER="$PWD/build/tungsten-ruby" SPEC_JOBS=8 SPEC_BATCH=1
for mode in 0 1; do
  TUNGSTEN_RUBY_WIRE=$mode SPEC_REPORT="build/spec-$mode.tsv" \
    ruby languages/ruby/conformance.rb spec >"build/spec-$mode.log" 2>"build/spec-$mode.time" &
done
wait
```

Use `TUNGSTEN_RUBY_WIRE=stats` separately for diagnostics. MSpec keeps
WIRE enabled in nested Ruby commands and suppresses their statistics
so output comparisons are unaffected.

## Earlier release benchmark

The following measurements predate the callback compiler.

Measured on 15 December 2026 on a shared Apple M3 Max running macOS
27.0.1 under heavy load. All figures use process CPU time and exclude
process startup. The drivers rotate engine and workload order and check
all 16 samples in each of seven independent processes. Unless otherwise
specified, a cell is the median of the seven process medians after
discarding the first three samples of each process. Workload averages
are geometric means of ratios computed before rounding.

- **Previous** uses the preceding Ruby implementation, which supported
  multiple regions with numeric writeback and discarded loop results.
  Both releases used the same stage 2 compiler, Cinder snapshot and
  Clang 23.1.7.
- **WIRE** and **VM** run the new release with compilation on and off.
- **CRuby** and **YJIT** run CRuby 4.0.10 with JITs disabled or YJIT enabled.

### Loop results and local writeback

The [short-call driver](bench_wire_entry.rb) reports **CPU nanoseconds
per inner invocation**, including the caller's loop and accumulation.
All five engines run 100 checked warmup batches of 32 calls, then
16 timed batches of 4,096 calls each. The caller constructs one result
array per batch. The driver verifies the sum, the iteration count and
each extra result, including object identity where applicable.

The first three workloads run zero, four and 32 integer iterations
per inner invocation. The others each run four iterations. The float
result feeds the next call. The array case reads four elements. The
receiver calls a helper that reads an instance variable. The hash case
updates four keys in a 1,024-entry table and checks the final contents.

**Across the 21 new cases WIRE ran 5.90× as fast as the previous
release and 1.57× as fast as YJIT.** WIRE led both on every workload
median. In paired comparisons WIRE led the previous release in all
147 runs and YJIT in 142. The per-pass geometric means ranged from
5.63× to 5.97× against the previous release and 1.49× to 1.60× against
YJIT. These ratios apply to warm calls in these particular loops.

For all three new scenarios the previous release compiled the inner
method and rejected the caller. It made 68,734 native calls per
process including warmup. The new release made 62 calls to the
inner method followed by 114 calls to a native loop that inlined it.

#### Assigned loop with a break value

The `breaks` caller assigns the result of `while` to a local. Alternate
batches take `break total` on the final iteration or finish normally
with `nil`. Both paths perform the same number of inner invocations.

| Workload | Previous | WIRE | Previous / WIRE | VM | CRuby | YJIT |
|---|---:|---:|---:|---:|---:|---:|
| zero | 105.0 | 5.1 | 20.48× | 149.9 | 59.1 | 9.0 |
| integer | 109.4 | 9.3 | 11.79× | 214.8 | 154.1 | 20.0 |
| longer | 122.1 | 64.7 | 1.89× | 656.5 | 842.0 | 95.9 |
| float | 95.7 | 20.5 | 4.67× | 6,419.9 | 131.1 | 35.2 |
| array | 130.4 | 19.0 | 6.85× | 384.3 | 179.2 | 26.6 |
| receiver | 190.4 | 24.2 | 7.88× | 692.4 | 215.3 | 39.3 |
| hash | 223.9 | 61.3 | 3.65× | 681.6 | 310.1 | 144.8 |

WIRE ran 6.36× as fast as the previous release and 1.76× as fast as
YJIT. The four-iteration integer case fell from 109.4 to 9.3 ns per
inner invocation. WIRE led both in all 49 paired comparisons.

#### Non-numeric locals

In `locals`, `first_iteration = i == 0` controls whether the loop
saves `x`. The driver checks the final boolean and verifies
that `saved` and `x` refer to the same value. This includes the array,
the method receiver and the hash being updated.

| Workload | Previous | WIRE | Previous / WIRE | VM | CRuby | YJIT |
|---|---:|---:|---:|---:|---:|---:|
| zero | 109.6 | 8.1 | 13.61× | 162.8 | 64.5 | 9.0 |
| integer | 113.5 | 12.0 | 9.49× | 220.7 | 171.6 | 20.5 |
| longer | 134.8 | 75.9 | 1.77× | 690.7 | 843.0 | 102.8 |
| float | 97.7 | 23.7 | 4.12× | 6,257.3 | 162.6 | 33.0 |
| array | 151.1 | 22.5 | 6.73× | 442.4 | 174.1 | 30.0 |
| receiver | 221.2 | 30.5 | 7.25× | 741.0 | 261.7 | 47.6 |
| hash | 239.0 | 66.4 | 3.60× | 777.8 | 355.7 | 174.1 |

WIRE ran 5.57× as fast as the previous release and 1.53× as fast
as YJIT. It led both on all seven workload medians.

#### Returning a saved argument from the loop

The `combined` caller also executes `break saved` in alternate batches.
It checks the loop result against the original argument on a break
and against `nil` on normal completion. For both scenarios that consume
a loop value, each process recorded 57 native breaks and 57 normal
completions. For both scenarios that carry Ruby values out of the
loop, the compiler reported two boxed locals.

| Workload | Previous | WIRE | Previous / WIRE | VM | CRuby | YJIT |
|---|---:|---:|---:|---:|---:|---:|
| zero | 121.3 | 9.3 | 13.08× | 171.1 | 73.7 | 9.5 |
| integer | 133.8 | 12.7 | 10.54× | 220.2 | 168.7 | 20.3 |
| longer | 147.0 | 72.5 | 2.03× | 759.8 | 830.6 | 99.9 |
| float | 116.5 | 25.4 | 4.59× | 6,811.5 | 160.9 | 34.7 |
| array | 143.3 | 23.7 | 6.05× | 403.8 | 176.0 | 29.3 |
| receiver | 192.1 | 29.3 | 6.56× | 648.2 | 215.1 | 39.8 |
| hash | 259.8 | 59.1 | 4.40× | 795.2 | 364.3 | 142.8 |

WIRE ran 5.81× as fast as the previous release and 1.43× as fast
as YJIT. The four-iteration integer case took 12.7 ns compared with
133.8 ns previously and 20.3 ns for YJIT. The zero-iteration case
was nearly tied with YJIT at 9.3 versus 9.5 ns.

Separating the retained samples by exit gives six breaks and seven
normal completions per process. For `combined`, WIRE was 1.42× as
fast as YJIT on the breaks and 1.46× as fast on normal completions.
For `breaks` the corresponding ratios were 1.76× and 1.77×.

### Cost of the first calls

A separate run uses the `combined` guest programs with no warmup.
The two WIRE releases each run 16 batches of 4,096 calls in seven
fresh processes. Batch one includes compilation of the inner method.
Batch three includes the decision to decline or compile the caller.
The table reports median CPU **microseconds per batch** for batch
three and **microseconds for all 16 batches** including compilation.
Crossover is the earliest batch count from three onward where the
new release has a lower median cumulative cost and retains the lead
through batch 16.

| Workload | Previous batch 3 | WIRE batch 3 | Previous total | WIRE total | Crossover |
|---|---:|---:|---:|---:|---:|
| zero | 503 | 323 | 8,639 | 2,296 | 3 |
| integer | 521 | 454 | 9,054 | 3,164 | 4 |
| longer | 591 | 627 | 10,965 | 6,748 | 3 |
| float | 477 | 456 | 8,131 | 3,203 | 3 |
| array | 620 | 618 | 10,538 | 5,565 | 7 |
| receiver | 877 | 775 | 15,347 | 5,525 | 4 |
| hash | 1,000 | 1,050 | 16,797 | 8,034 | 4 |

With no warmup WIRE pulled ahead after three to seven batches.
The array case took longest to recover. For four integer iterations
per inner call the total fell from 9.05 ms to 3.16 ms. Cumulative
time includes the first two batches, so differences in those calls
can move the crossover as well.

### Previously supported callers

Both WIRE releases can compile these six callers after two warmup
calls. Each makes 176 native calls in total. The tables use the same
warmup and CPU nanoseconds per inner invocation as the new scenarios.

Across these 42 cases, the geometric mean was 1.01× against the
previous release and 1.84× against YJIT. The per-pass ratios against
the previous release ranged from 0.92× to 1.08×. The data show no
clear overall change on these already supported cases.

#### Conditional entry

In `fallback` the caller starts with `return [0, 0] if count < 0`.
The benchmark passes positive counts.

| Workload | Previous | WIRE | Previous / WIRE | VM | CRuby | YJIT |
|---|---:|---:|---:|---:|---:|---:|
| zero | 4.2 | 3.9 | 1.06× | 101.6 | 36.4 | 6.1 |
| integer | 5.1 | 5.6 | 0.91× | 148.7 | 110.8 | 14.4 |
| longer | 54.0 | 53.0 | 1.02× | 498.0 | 644.0 | 74.5 |
| float | 16.8 | 16.1 | 1.05× | 4,869.6 | 122.3 | 26.6 |
| array | 14.4 | 14.9 | 0.97× | 307.1 | 121.8 | 21.2 |
| receiver | 15.9 | 15.9 | 1.00× | 518.3 | 163.6 | 32.0 |
| hash | 45.2 | 43.9 | 1.03× | 526.1 | 246.1 | 118.9 |

#### Alternative loops

In `paths` two loops run in alternate batches. One uses `i <= last`
with `last = count - 1` and the other uses `i < count`.

| Workload | Previous | WIRE | Previous / WIRE | VM | CRuby | YJIT |
|---|---:|---:|---:|---:|---:|---:|
| zero | 4.4 | 4.4 | 1.00× | 151.1 | 57.1 | 9.0 |
| integer | 6.8 | 7.3 | 0.93× | 192.9 | 169.9 | 19.8 |
| longer | 64.7 | 64.7 | 1.00× | 600.1 | 942.6 | 110.1 |
| float | 19.5 | 20.8 | 0.94× | 5,925.0 | 152.3 | 32.5 |
| array | 18.6 | 18.3 | 1.01× | 424.8 | 149.7 | 25.6 |
| receiver | 18.8 | 19.0 | 0.99× | 659.7 | 231.4 | 40.5 |
| hash | 61.3 | 62.5 | 0.98× | 723.1 | 352.8 | 151.1 |

#### Early return

In `exits` alternate batches return the pair directly from inside
the loop on the last iteration or continue after the loop.

| Workload | Previous | WIRE | Previous / WIRE | VM | CRuby | YJIT |
|---|---:|---:|---:|---:|---:|---:|
| zero | 5.6 | 5.9 | 0.96× | 158.9 | 68.4 | 9.5 |
| integer | 9.8 | 9.3 | 1.05× | 221.4 | 194.8 | 21.0 |
| longer | 73.7 | 74.0 | 1.00× | 698.2 | 936.0 | 103.3 |
| float | 22.5 | 22.2 | 1.01× | 6,859.1 | 156.5 | 35.2 |
| array | 21.7 | 20.3 | 1.07× | 452.4 | 198.5 | 30.3 |
| receiver | 27.8 | 27.6 | 1.01× | 781.2 | 233.4 | 48.3 |
| hash | 66.9 | 65.4 | 1.02× | 734.4 | 346.2 | 159.9 |

#### Pair result

The `boundary` control constructs the pair after the loop.

| Workload | Previous | WIRE | Previous / WIRE | VM | CRuby | YJIT |
|---|---:|---:|---:|---:|---:|---:|
| zero | 5.6 | 5.4 | 1.05× | 135.3 | 56.4 | 7.8 |
| integer | 7.1 | 7.8 | 0.91× | 203.4 | 178.7 | 19.8 |
| longer | 68.8 | 68.8 | 1.00× | 675.3 | 1,127.2 | 101.8 |
| float | 22.0 | 21.7 | 1.01× | 6,490.7 | 175.5 | 34.4 |
| array | 20.3 | 20.0 | 1.01× | 417.2 | 191.4 | 27.1 |
| receiver | 20.8 | 20.3 | 1.02× | 705.1 | 231.2 | 43.7 |
| hash | 60.1 | 59.6 | 1.01× | 709.5 | 392.6 | 150.1 |

#### Setup and pair result

In `prefix` the VM also evaluates `count = [count][0]` before the loop.

| Workload | Previous | WIRE | Previous / WIRE | VM | CRuby | YJIT |
|---|---:|---:|---:|---:|---:|---:|
| zero | 5.9 | 4.4 | 1.33× | 137.2 | 53.2 | 7.8 |
| integer | 7.6 | 6.8 | 1.11× | 190.2 | 167.2 | 19.8 |
| longer | 79.6 | 69.1 | 1.15× | 630.6 | 1,117.9 | 95.2 |
| float | 20.8 | 20.8 | 1.00× | 6,761.2 | 163.8 | 34.4 |
| array | 20.0 | 19.0 | 1.05× | 403.3 | 189.7 | 27.3 |
| receiver | 19.5 | 19.5 | 1.00× | 671.1 | 229.7 | 40.8 |
| hash | 56.2 | 60.1 | 0.93× | 713.4 | 365.5 | 150.1 |

#### Numeric result

The `warm` control returns the numeric total. Both releases can
compile the entire caller and inline its helper.

| Workload | Previous | WIRE | Previous / WIRE | VM | CRuby | YJIT |
|---|---:|---:|---:|---:|---:|---:|
| zero | 7.1 | 6.8 | 1.04× | 165.8 | 68.4 | 13.9 |
| integer | 8.3 | 8.3 | 1.00× | 245.1 | 179.4 | 21.5 |
| longer | 88.6 | 110.8 | 0.80× | 821.0 | 1,138.9 | 123.0 |
| float | 24.9 | 27.1 | 0.92× | 8,319.8 | 198.2 | 39.8 |
| array | 36.6 | 26.4 | 1.39× | 600.6 | 242.4 | 35.2 |
| receiver | 24.7 | 30.5 | 0.81× | 881.1 | 297.9 | 52.5 |
| hash | 82.8 | 68.8 | 1.20× | 782.2 | 499.5 | 194.6 |

### Earlier warmup policy

The `original` variant uses the numeric driver with a single warmup
batch of 100 calls for external runtimes and none for Tungsten.
All medians still discard three batches. This result is for continuity
with the early measurements. Use the `warm` comparison above
when comparing steady-state performance with YJIT.

| Workload | Previous | WIRE | Previous / WIRE | VM | CRuby | YJIT |
|---|---:|---:|---:|---:|---:|---:|
| zero | 4.4 | 5.9 | 0.75× | 130.6 | 52.7 | 42.0 |
| integer | 6.8 | 15.6 | 0.44× | 191.7 | 167.2 | 43.0 |
| longer | 68.8 | 68.6 | 1.00× | 646.0 | 1,122.8 | 112.8 |
| float | 22.0 | 24.4 | 0.90× | 6,449.0 | 175.3 | 51.3 |
| array | 18.1 | 18.1 | 1.00× | 404.5 | 203.6 | 47.1 |
| receiver | 20.8 | 19.5 | 1.06× | 704.3 | 247.1 | 60.1 |
| hash | 56.6 | 59.3 | 0.95× | 712.9 | 373.8 | 175.3 |

WIRE ran 2.87× as fast as YJIT with this warmup policy and took 19%
more time than the previous release. The four-iteration integer
case accounted for most of the difference. Four of the seven WIRE
processes measured 15.6 ns. The other three measured 6.8 to 7.3 ns.

In a repeat with 24 back-to-back pairs per workload, alternating
release order and retaining 29 of 32 batches, the overall ratio was
1.002×. Integer medians were 6.6 ns for WIRE and 6.7 ns previously.
The initial slowdown did not repeat.

### Updating existing hash entries from a block

The [hash driver](bench_wire_hash.rb) starts with a 1,024-entry table.
A short batch runs 32 calls to `touch` with 32 updates each. A long
batch runs one call with 16,384 updates. Timing includes the
`Integer#times` block and is in CPU microseconds per call. Both WIRE
releases access storage directly and build one index per process.
Consecutive, spaced and wide keys use `i`, `3 * i - 37` and
`4099 * i - 37` respectively.

| Keys | Updates | Previous | WIRE | Previous / WIRE | VM | CRuby | YJIT |
|---|---:|---:|---:|---:|---:|---:|---:|
| consecutive | 32 | 1.94 | 1.97 | 0.98× | 11.56 | 2.66 | 1.25 |
| consecutive | 16,384 | 197.00 | 201.00 | 0.98× | 2,968.00 | 1,414.00 | 754.00 |
| spaced | 32 | 1.88 | 1.94 | 0.97× | 11.69 | 2.81 | 1.34 |
| spaced | 16,384 | 219.00 | 225.00 | 0.97× | 3,048.00 | 1,500.00 | 708.00 |
| wide | 32 | 2.00 | 2.03 | 0.98× | 12.12 | 2.91 | 1.34 |
| wide | 16,384 | 224.00 | 229.00 | 0.98× | 3,226.00 | 1,472.00 | 747.00 |

YJIT ran the 32-update cases 1.51× as fast as WIRE. WIRE ran the
16,384-update cases 3.38× as fast as YJIT. WIRE used about 2% more
CPU time than the previous release for both batch sizes.

### Longer loops and VM controls

The [main driver](bench_wire.rb) reports CPU microseconds per call.
CRuby and YJIT receive 100 checked warmup calls in this suite and
the hash suite. The last column includes compilation of eligible
methods on their third call. The last two workloads stay in the VM.

| Workload | Previous | WIRE | Previous / WIRE | VM | CRuby | YJIT | WIRE call 3 |
|---|---:|---:|---:|---:|---:|---:|---:|
| sum | 166 | 180 | 0.92× | 4,179 | 6,921 | 373 | 640 |
| stride | 320 | 231 | 1.39× | 2,253 | 4,795 | 447 | 840 |
| affine | 154 | 155 | 0.99× | 4,000 | 5,086 | 420 | 689 |
| squares | 108 | 109 | 0.99× | 1,595 | 2,082 | 155 | 590 |
| masks | 34 | 35 | 0.97× | 554 | 663 | 40 | 639 |
| quotients | 473 | 474 | 1.00× | 5,055 | 2,418 | 445 | 1,376 |
| float_sum | 107 | 107 | 1.00× | 62,447 | 691 | 195 | 900 |
| mandelbrot | 102 | 102 | 1.00× | 136,672 | 860 | 385 | 1,234 |
| array_sum | 56 | 57 | 0.98× | 1,725 | 414 | 73 | 827 |
| array_dot | 54 | 33 | 1.64× | 16,167 | 406 | 127 | 608 |
| array_update | 143 | 144 | 0.99× | 5,899 | 1,253 | 355 | 723 |
| inline_array | 72 | 63 | 1.14× | 1,728 | 460 | 102 | 600 |
| inline_sum | 150 | 119 | 1.26× | 6,133 | 3,877 | 742 | 793 |
| ivar | 62 | 65 | 0.95× | 1,377 | 521 | 62 | 552 |
| receiver | 168 | 171 | 0.98× | 4,761 | 1,454 | 195 | 975 |
| calls | 65 | 67 | 0.97× | 1,923 | 375 | 130 | 559 |
| forward | 76 | 88 | 0.86× | 2,485 | 633 | 124 | 772 |
| hash_read | 92 | 89 | 1.03× | 1,497 | 745 | 284 | 547 |
| histogram | 209 | 332 | 0.63× | 2,179 | 1,217 | 574 | 976 |
| append | 1,058 | 1,148 | 0.92× | 1,136 | 1,087 | 1,002 | 1,131 |
| sizes | 2,210 | 2,163 | 1.02× | 1,845 | 426 | 210 | 2,255 |

Across the 19 compiled workloads WIRE ran 1.91× as fast as YJIT,
leading on 17 medians. YJIT led on integer division and instance
variable updates and ran the two VM controls 3.44× as fast on average.

The geometric mean against the previous release was 1.02×. Individual
passes ranged from 0.92× to 1.11×. In particular, `array_dot` and
`histogram` showed large differences in opposite directions.

To check those differences, both releases ran back-to-back for
16 pairs per workload, alternating which release went first. Each
process ran 32 calls and retained the last 29. The repeat put the
releases within 1% overall. The ratio using the same aggregation as
above was 0.991×. Taking the median ratio of adjacent pairs for
each workload before the geometric mean gave 1.002×. Both releases
took 28 µs on `array_dot`. On `histogram` WIRE took 181 µs versus
191 µs previously. The large differences did not repeat.

### Workloads

- `ivar` resets a counter and makes 20,000 updates through two instance
  variables. The guest also checks the final field after the timed calls.
- `receiver` invokes a helper on a method argument 20,000 times. Each
  invocation multiplies by a field and adds one.
- `calls` allocates a counter, invokes its update method 10,000 times
  and reads the result through a second method.
- `forward` allocates a relay and makes 10,000 calls. Each helper
  forwards to another helper on its argument.
- `hash_read` reads 16,384 values from a prebuilt 256-key hash.
  `histogram` creates a hash with a zero default, then performs 10,000
  read-modify-write operations across 100 keys.
- `append` builds a string and `sizes` queries the lengths of mixed
  collections. These controls remain in the VM.

## Reproduce and check

```sh
ruby languages/ruby/test_wire.rb build/tungsten-ruby
ruby languages/ruby/bench_wire_warmup.rb build/cold-results build/tungsten-ruby /path/to/previous \
  'cruby=ruby --disable-yjit --disable-zjit' \
  'yjit=ruby --yjit --disable-zjit'
ruby languages/ruby/bench_wire.rb build/callback-results build/tungsten-ruby --calls \
  'fixed=build/tungsten-ruby' \
  'cruby=ruby --disable-yjit --disable-zjit' \
  'yjit=ruby --yjit --disable-zjit'
ruby languages/ruby/bench_wire.rb build/wire-results build/tungsten-ruby \
  'cruby=ruby --disable-yjit --disable-zjit' \
  'yjit=ruby --yjit --disable-zjit'
ruby languages/ruby/bench_wire_hash.rb build/hash-results build/wire-results
ruby languages/ruby/bench_wire_entry.rb build/entry-results build/wire-results warm
ruby languages/ruby/bench_wire_entry.rb build/boundary-results build/wire-results boundary
ruby languages/ruby/bench_wire_entry.rb build/prefix-results build/wire-results prefix
ruby languages/ruby/bench_wire_entry.rb build/fallback-results build/wire-results fallback
ruby languages/ruby/bench_wire_entry.rb build/path-results build/wire-results paths
ruby languages/ruby/bench_wire_entry.rb build/exit-results build/wire-results exits
ruby languages/ruby/bench_wire_entry.rb build/break-results build/wire-results breaks
ruby languages/ruby/bench_wire_entry.rb build/local-results build/wire-results locals
ruby languages/ruby/bench_wire_entry.rb build/combined-results build/wire-results combined
ruby languages/ruby/bench_wire_entry.rb build/original-results build/wire-results original
```

Use fresh directories for each run. Add `previous=/path/to/earlier/tungsten-wire`
after the runner to compare releases. The driver checks expect the
previous release to support guarded Integer calls, temporary collections
and batched appends observed through `bytesize`.
The optional `fixed` argument to `--calls` runs the current
executable with a fixed third-call threshold.
Add `prevvm=/path/to/earlier/tungsten-wire` to measure its VM as well.
Each driver saves the median of the within-pass ratios in `paired.tsv`.
The cold driver uses adaptive compilation as the denominator.

The [driver](bench_wire.rb) enables compilation for both WIRE runners and
verifies native return counts and expected paths. It saves commands,
versions, warmup settings, the exact [guest program](bench_runtime.rb),
checked results, CPU nanoseconds and counters. `RUNS` and `SAMPLES`
default to 7 and 13. The [hash driver](bench_wire_hash.rb) and
[entry driver](bench_wire_entry.rb) read the first run's configuration.
Each saves the generated Ruby programs, checked batch results, timings
and execution counters in its own directory.

The [differential tests](test_wire.rb) check both execution modes against
the invoking CRuby. They verify the actual path, including method and
operator changes, accessors, constructor side effects, frozen and aliased
objects, collisions, default procs, growth, capacity, insertion order,
index invalidation, lookup reuse, rollback, overflow, block captures,
branch joins, nested returns, loop results, object identity, mixed
local types, zero-trip loops, region exits, backtraces,
tracing and exceptions before and after the handoff.
The broader
[cross-runtime comparison](BENCHMARKS.md) uses wall time, a different
warmup policy and the pre-WIRE runner.

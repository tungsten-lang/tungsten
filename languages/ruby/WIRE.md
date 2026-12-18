# Ruby loops to WIRE

The native Ruby runner can compile hot methods into machine code with
[Cinder](../../bits/tungsten-cinder/README.md). The build below uses
Clang for the runner. Compilation of Ruby methods happens in process.

**Keep WIRE opt-in.** Its largest gains are on hot, specialized loops.
The [latest measurements](#guarded-nested-method-calls) cover calls
inside conditional helpers, delegation and nested field updates.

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
| `compiled` | Installed native bodies, including individual regions |
| `calls` | Successful native returns |
| `misses` | Operator or execution guard failures |
| `rejected` | Declined regions and declined methods with no region candidates |
| `bytes` | Emitted machine code size |
| `counted` | Native bodies with a proven counted loop |
| `indexed` | Compiled array read and write sites |
| `inlined` | Compiled helper call sites |
| `fields` | Distinct instance variable slots, including receiver links |
| `hashed` | Compiled hash reads, writes and size queries |
| `reused` | Stores compiled to reuse an earlier hash lookup |
| `indexes` | Hash indexes built or upgraded at runtime |
| `restored` | Existing hash values restored after a failed guard |
| `blocks` | Calls to `Integer#times` that selected bytecode for the remaining yields |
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
| `allocations` | Array literal sites lowered to native allocation |
| `array_reads` | Fresh-array index or size sites handled natively |
| `direct_sends` | Completed sends handled directly on entering a callback |
| `leaf_sends` | Send sites compiled as small integer helpers in a loop region |
| `leaf_targets` | Guarded helper bodies at those sites, one or two per site |
| `leaf_branches` | Conditional branches emitted across those bodies, including duplicated tails |
| `leaf_nested` | Nested Ruby bytecode calls expanded inside those bodies, excluding generated readers |
| `constructors` | Simple object constructions included in `direct_sends` |
| `native_new` | Installed constructor sites that bypass the VM callback |
| `native_readers` | Installed field readers on fresh objects |
| `native_text` | String operations lowered, including folded literal appends |
| `scalar` | Constructor sites that keep the arguments in place of intermediate objects |
| `memoized` | String sites computed at most once per execution of a region |
| `keyed` | Read-only string queries caching two receiver identities and results |
| `batched` | Append sites that can defer repeated writes to region exit |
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
Each whole method or individual loop region caches one specialization.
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

For fully compiled methods with only numeric inputs, no fields and no helper calls,
the machine code takes the current register array and the argument offset.
It checks each value's type tag before unboxing it. Other methods use
typed buffers for arguments and pending field updates. All native methods
return a boxed number directly. A nil result requests fallback. The
Float return path canonicalizes NaN before boxing so the payload cannot
be mistaken for a pointer or another value tag.

For `Integer#times` the VM watches yields through the warmup window.
As soon as one returns from native code, it tries
to compile the calling block to bytecode for the next yield. Ordinary blocks
with zero or one required parameter can use the same direct call path
on subsequent yields. Each yield gets fresh locals and a block scope
linked to its captured variables. Lambdas, non-local exits and unsupported
blocks keep the ordinary block evaluator. The VM checks eligibility again
before each bytecode yield, including whether tracing has started.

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

Here WIRE allocates one array every 256 iterations. The generated code
calls Tungsten's boxed array allocator and fills the exact number of
slots before publishing the result. A constant index, including a
negative one, or a size query on that fresh array can stay in native
code. This proof stops at branches, joins and Ruby calls. Array method
overrides and ObjectSpace allocation tracing retain VM behavior.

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
* **Repeated appends.** If the only string operation is `text << chunk`
  with stable inputs, WIRE does the first append normally and counts
  later ones. It doubles the byte sequence to flush the exact count
  on both normal and guard exits. Self-append still runs every time.
  Reading the size through any alias prevents batching.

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

The compiler follows forward jumps and gives each arm its own register
types, values and pending writes. It can therefore inline an early return
or a shared tail even when the two arms return different types. Zero is
truthy. Only `false` and `nil` take the false arm. Cinder keeps comparison
results live when a short-circuit expression tests the same result again.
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
operations that the bytecode compiler accepts. Calls with a literal
block, splatted arguments or keywords that require the AST interpreter
still prevent method compilation. The callback path hands non-integer
arithmetic back to the VM. Specialized float loops retain their own path.
The compiler accepts up to 192 instructions and 64 frame registers after
expansion and installs at most 128 native bodies per JIT instance. The maximum
execution budget is 2²⁴ backward-branch checks per call. Cinder retains
code for the process lifetime.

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
or misses in all five. The control invokes `Integer#abs` on one arm.
That operation has no Ruby bytecode to inline, so WIRE still calls
back into Ruby once per outer send. All 4,096 sends use that path,
including iterations that skip the unsupported arm.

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
previous release to support branch inlining without nested Ruby bytecode calls.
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

# Reusing JavaScript code across realms

## Host contract

Set `realm.jit_cache_partition` once, before executing any script in a new
or prewarmed realm. Use a trusted, unambiguous serialization of the browser
profile (including its private session), top-level site, and frame origin.
Leave it `nil` for opaque origins, missing isolation information or sessions
whose source must not be retained. The value must be a nonempty Tungsten
string of at most 1,024 bytes. Page JavaScript cannot opt itself in.

Blade's insertion point is in `lib/blade/jsdom.w` immediately after the
`take_prepared_realm` branch, before the timing hooks and window install.
Providing the partition opts the host into sharing. Existing hosts that
provide no partition continue to use private code.
The cache lasts for one process. A separate renderer, a new process, a
different partition or an evicted script starts cold. No executable files
are read or written by this cache.

## What is shared

[The walker](walk.w) gives each analysed function a `Code`. Creating another
closure for the same function reuses that code but supplies a new environment.
A fresh analysis normally starts with no code. The walker generally attempts
compilation after 32 calls. Some callers try earlier. Hot loops can enter
native code via on-stack replacement after 16 trips. Guard failures can
cause recompilation even for the same `Code`.

[The shared emitter](jit_shared.w) is deliberately small. A regular
[JitCompiler](jit.w) output can contain direct calls, patch sites, pointers
to shapes, globals and other realm-owned objects. Publishing those addresses
would couple the new page to the old page's memory.

* Only classic scripts with native tracking from boot, JS collection enabled,
  tracing off and an active matching realm qualify. Normal JIT eligibility
  checks still apply. Synthetic coroutine helpers run with a different
  function object and cannot use this calling convention.
* A hit requires the complete source string and partition, function index
  and source range, code flags, feature and lazy-body modes, emitter ABI,
  operation, arity, operand choices and property offset. The running binary
  fixes the engine version, target and WValue ABI. Up to four scripts share
  a 16 MiB source budget with up to 128 entries each. Eviction removes lookup
  metadata. Existing callers can still reach instructions in the monotonic
  [JIT slab](jit_mem.w). This does not cap executable memory.
* A leaf can return a parameter, numeric or string literal, one immutable
  parameter capture or a declared writable global or lexical binding. It
  can add numeric operands, read an own inline data property of a plain
  argument, or initialize distinct inline fields of a base class from
  parameters or literals. All other functions and loop entries remain
  eligible for the private compiler.
* On every link, analysis resolves the current realm's cells and literals.
  The current receiver supplies the observed shape. The current constructor
  supplies the root of a fresh shape transition. The private WValue array
  hangs off `Code.jit_feedback.bindings`. The closure supplies its own
  environment at call time. Cold code needs no extra field. The shared
  bucket holds source, partition, instruction choices and entry addresses.
* The emitter uses the normal function ABI. Its instructions contain no
  heap addresses, direct calls or patch sites. All guards precede stores.
  A failed guard returns `JSR_SLOW` for a full tier-zero call. After a
  prototype epoch change the linker can revalidate each key in the chain
  before refreshing the private guard. Repeated misses can replace this
  function's entry privately. Old direct callers can still reach the
  original entry, so its binding array stays alive. Shared entries never
  advertise a patchable fast address.

Enable `BLADE_JS_JIT_DEBUG=1` to distinguish shared emits and hits, ordinary
compiles, recompile counts and OSR. Function timings start after eligibility checks and include nested
compilation. Byte
length and position alone are useful for profiling but cannot establish
source identity. `JIT_SHARED_STATS` counts emitted and reused entries.

## Static simplification

The shared plan is built after parsing, hoisting and scope analysis.
It never rewrites source, declarations or binding kinds. It selects a
conditional expression arm only for a literal `true` or `false`. Numeric
returns can propagate one preceding literal initializer through the
exact binding if the declaration dominates the return, the binding is
local and written once, and there is no capture, early read or temporal
dead zone. Two numeric constants use the runtime's own binary64 addition
in source order. Such a leaf just materializes an immediate and returns.
It needs no cell, binding array, argument guard or bail path. The caller
still evaluates argument expressions, and function length and source
reflection stay intact.

A parameter never assigned inside a function can still vary on each call.
A binding that always refers to the same object can still yield different
values or throw on every property read. Captured writes, aliasing through
mapped arguments, dynamic scope and effectful initializers require the
ordinary machinery. Coverage, HTML and the current set of callers prove
nothing about future calls. Top-level declarations, modules and apparently
unused callbacks are never deleted.

The private compiler already [discovers loop invariants](jit_analyze.w)
in `detect_invariants`. It can hoist guarded typed-array storage and
lengths, array and object guards and global cells. In [jit.w](jit.w)
look for `@const_loop_bounds`, `@const_i_vals` and `can_unroll4`. It can
fully unroll eligible one-to-four-trip counted loops or partially unroll
simple loops two or four times with a remainder. Its integer folder and
inlining logic also consult write counts.

A reusable loop plan could keep the induction step, dominance and
write facts, trip count when proven, and the need for each guard.
It must rebind cells, shapes, backing pointers and lengths. Hoisting a
getter, coercion or possible throw above a zero-trip test changes JS
semantics. Calls can mutate aliases or detach buffers. Any unrolling
must preserve per-iteration lexical captures, exits, interrupt polls
and resumption at the correct iteration. Of 57 distinct player OSR
sites, a textual screen for a simple numeric initializer, literal
strict upper bound and matching post-increment found three loops, with
nominal trip counts five, four and seven. Determining eligibility also requires control-flow and
side-effect checks. No loop expansion or motion was added to shared code.

## Values and lifetime

[WValue](../../runtime/wvalue.h) and [JS primitives](prims.w) use one
64-bit word. JS numbers are biased IEEE doubles. Booleans and undefined
are immediate. Null is a shared singleton. Strings up to five bytes fit
inline, while longer strings can reference heap strings or ropes.
[JS symbols and BigInts](value.w) have wrappers. A DOM handle can pack
a document and node number into a word. Blade also uses native-backed
objects and per-page wrapper tables.

[Ordinary objects](object.w) contain a header, a shape, an extension slot
and eight inline WValues, 88 bytes before allocator rounding. A heap-valued
field holds a reference directly. Additional slots need backing storage.
Deletion and large shapes can use dictionaries. [Arrays](array.w) use
flagged core WArrays of WValues with special handling for holes and an
optional side object for sparse elements, descriptors and named properties.
Typed arrays have their own storage.

[Calls](function.w) pass a count and four values directly. Larger lists,
spread, rest and generic native adapters can materialize arrays.
[Mapped arguments](arguments.w) preserve parameter aliasing. The walker
reuses up to 256 cleared activation records, with local or [VM register](wkvm.w)
slots. Escaping bindings can require an environment and closure. The JIT
can keep temporaries in registers, spill or replace eligible allocations
with scalars.

Blade enables [native tracking](../../core/runtime/gc.w) before loading JS.
[The JS registry](gc_core.w) is itself reachable by the native collector.
Both collectors can visit the same object graph. [JS marking](gc.w) uses
realm, activation and host roots, handles WeakMap ephemerons, weak
references, finalization and side tables, then compacts that registry.
In the normal tracked configuration the native collector ultimately
reclaims storage. The collectors do not independently free each object.
The native collector also owns syntax, strings, Tungsten containers,
native closures and host objects outside the registry.

Disabling either collector alone loses work the other cannot do. A single
collector would require explicit cross-heap roots, weak edges and a
fixed-point ephemeron pass, reliable visibility of VM and JIT temporaries,
and a lifecycle for callbacks, suspended jobs, DOM wrappers and native
resources. A page arena cannot be dropped while another realm holds a
closure or a live native callback refers back to the page. Reference
counting alone leaves cycles. Use bounded scratch arenas for proven
non-escaping data, iterative worklists for graph walks and explicit
handles with deterministic release for external resources. Keep tracing
for arbitrary JS graphs. The current JIT region allocator already
excludes JS collection and multi-realm execution.

## Prepared source

`JsScriptTemplate.instantiate` recursively copies syntax to depth 192,
preserving shorthand aliases. Analysis later mutates nodes. Blade's
`frameworks.w` warms these templates for 4–48 KiB sources with independent
node and entry caps. The ordinary speculative worker in `page.w` accepts
scripts from 128 KiB with two jobs and 4 MiB combined per page. Confirmed
async scripts have a separate 32 MiB limit. Synchronous and deterministic
replay skip speculation. `JsPreparedScript.take_analysis` consumes its
analysis exactly once and checks the source and feature mode.

### A reusable classic script

[The script cache](script_cache.w) keeps one in-process syntax and
analysis graph. An eligible cold run records identifier references
during resolution. After layout and regexp validation, it computes
their access paths, discards the reference list and seals the graph
before any JS executes. Parser nodes carry the same seal in the word
otherwise reserved for a private OSR entry. The analyser attaches the
seal to synthesized class functions too. This avoids copying a million
nodes on a hit or revisiting them all to publish a miss.

The cache is on by default for eligible scripts when the host supplies
`realm.jit_cache_partition` as described above. Set `BLADE_JS_SCRIPT_CACHE=0`
at startup to disable automatic and explicit syntax caching for diagnosis.
This leaves the separate JIT cache unchanged. The serialized JS execution
thread has one automatic slot for sources from 2 through 4 MiB. A
different eligible partition replaces the slot. Call
`wk_clear_script_cache()` on that thread to release it under memory
pressure. Hosts managing lifetime themselves can keep a `JsScriptCache`
per trusted partition, assign that handle to each fresh realm and call
`clear()` on the handle. Bound the number of handles held by the host.

Both paths decline images over 1,250,000 parser nodes or 524,288 combined
references, scopes, bindings and functions. These are admission limits.
The expanded size varies by program, and pages still using evicted images
retain their own links. Allow roughly 177 MB for the measured Watch image.

```text
cache = JsScriptCache.new(partition)
# In each new realm, including a prebuilt realm
realm.jit_cache_partition = partition
realm.script_cache = cache
js_run_script(source, url)
```

* Lookup compares the complete source bytes, URL, starting line and
  column, partition, language features and proposals. Classic mode and
  the running binary fix the parser, engine and layout versions. The
  cache loads no files or executable bytes. Changing the URL misses even
  with identical text, preserving stack attribution.
* [Each link](script_cache.w) has fresh function code slots, VM programs,
  call counts, property ICs, call profiles, BigInt values, operator and
  switch memos and compiled loop entries. [Binding lookup](walk.w)
  consults this realm's lexical and global maps. Global declaration
  checks, hoisting and execution run again. Closures, template objects,
  classes, regexp instances, promises and host objects stay private.
  Strict class evaluation uses the activation's flag. Async functions
  skip a synthetic helper that temporarily changes scope ownership.
* One image can link once per realm. Other scripts and repeated
  execution in that realm use the private path. Eviction drops the
  lookup root. Live links, including closures on older pages, remain
  valid. Built-in cleanup of one-shot function bodies never strips a
  shared analysis. The cache is logically immutable within the engine,
  not a serialized or memory-protected format.
* Direct eval, dynamic scopes, realm-dependent Annex B lookups, early
  errors, modules, eval and Function sources, lazy bodies, trace mode,
  custom parse hooks and AOT units use their ordinary paths. Tracked
  native storage from boot and JS collection are required.
* Preflight on the owner thread before dispatching either ordinary or
  async classic jobs. Use `wk_cached_classic?(realm, source, url)` when
  the realm exists. Earlier in the scanner, the automatic slot also
  supports `wk_cached_classic_partition?(partition, source, url)` with
  the same trusted document partition. Supply the decoded source and
  script location used at execution. A positive result only skips
  speculative work. Keep the normal host policy and integrity checks,
  execution order and `js_run_script` call. The owner rechecks the full
  key and can always parse privately if the slot changed.
* On a miss, `wk_prepare_classic(source)` requests candidate preparation
  automatically in the size window. A smaller explicit cache can use
  `wk_prepare_classic(source, true)`. Workers never read a realm or
  cache. The owner validates regexp literals and publishes. Without
  preflight a foreground hit can hide a redundant background parse.

The helpers are included through `use core/js` in a host built against
this checkout. Rebuild Blade against that engine to pick them up.
In Blade's `page.w`, check after response and MIME eligibility and
before each `fw_start_classic(r)`. A hit returns `:skip` from
`Page.prepare_classic` without charging the document quota, or `nil`
from `Page.prepare_async_classic` without creating a reply channel.
Use the active or staged realm when available. During document discovery
with no realm, skip the lookup if the trusted partition is still unknown.
Never use a guessed partition or script URL as a substitute for the
document's isolation information.

The [unit cache](unitcache.w) requires `BLADE_JS_UNITS=1` and an external
translator. It looks up units after analysis. [JS-to-Tungsten kernels](t/compiler.w)
have separate eligibility and counters.

The cross-realm tests also exposed an existing ARM64 counted-loop bug.
A zero-trip entry or slow bounds path could reach the promoted accumulator
writeback without initializing its integer register. The [loop emitter](jit.w)
now routes only promoted body exits through the conversion. Zero and
negative limits preserve the original floating-point result.

## Other designs

V8's [tagged values](https://github.com/v8/v8/blob/main/src/objects/tagged.h)
distinguish small integers from heap references. Its [maps and property
stores](https://v8.dev/blog/fast-properties) and [specialized element
arrays](https://github.com/v8/v8/blob/main/src/objects/fixed-array.h)
include representations such as packed doubles. JavaScriptCore's
[JSValue](https://github.com/WebKit/WebKit/blob/main/Source/JavaScriptCore/runtime/JSCJSValue.h)
and [inline property storage](https://github.com/WebKit/WebKit/blob/main/Source/JavaScriptCore/runtime/JSObject.h)
more closely resemble Tungsten's immediate doubles and object slots.
JSC can also use a [Butterfly](https://github.com/WebKit/WebKit/blob/main/Source/JavaScriptCore/runtime/Butterfly.h)
for out-of-line properties and indexed storage.

JSC's [unlinked bytecode and execution metadata](https://webkit.org/blog/9329/a-new-bytecode-format-for-javascriptcore/)
offer a model for a prepared image. [V8's serialized code cache](https://v8.dev/blog/code-caching-for-devs)
likewise saves front-end work. Cross-component tracing needs explicit
support for object lifetimes, as [Oilpan and V8](https://v8.dev/blog/high-performance-cpp-gc)
demonstrate. [JSC's collector](https://webkit.org/blog/12967/understanding-gc-in-jsc-from-scratch/)
also traces references and cooperates with the mutator.

Blood at revision `a04daa2f8` infers read and exclusive loans through
their last uses, confines arena views and restricts escaping captures.
Its ownership guide in `docs/guide/ownership.md` and checker in
`compiler/own/check.blood` show how it omits lifetime annotations while
still checking borrows. Those restrictions fit parser scratch storage
and owned native resources. Arbitrary cyclic JS objects, stored closures
and DOM event listeners need a lifetime model that permits those escapes.

## Reproduction

On macOS arm64 with executable JIT memory available, run these from the
checkout root. The benchmark uses fresh realms for the same 64 functions,
times explicit installation, then checks the sum after 100,000 generic
calls. It excludes parsing, warmup and collection. Separate the cost of
the simpler emitter (private vs cold) from reusing it (cold vs warm).

```sh
bin/tungsten -o /tmp/js-share --release --native languages/js/t/test_jit_shared.w
BLADE_JS_JIT_DEBUG=1 /tmp/js-share
TUNGSTEN_GC_GUARD=1 TUNGSTEN_GC_STRESS=512 BLADE_JS_GC_VERIFY=1 /tmp/js-share
bin/tungsten -o /tmp/js-share-bench --release --native languages/js/t/bench_jit_shared.w
/tmp/js-share-bench
LITERALS=1 /tmp/js-share-bench
```

For the syntax cache, use the same release binary for both runs. Supply
a local source and, if needed, a setup script and a result expression.
The benchmark times execution including the job drain. A hit's parse
column includes source comparison and allocation of the private link.
The harness runs both collectors outside each timed visit. The Watch
recording and player are local test data and are excluded from the tree.

```sh
bin/tungsten -o /tmp/js-image-test --release --native languages/js/t/test_script_cache.w
TUNGSTEN_GC_GUARD=1 TUNGSTEN_GC_STRESS=512 BLADE_JS_GC_VERIFY=1 /tmp/js-image-test
bin/tungsten -o /tmp/js-default-test --release --native languages/js/t/test_script_cache_default.w
/tmp/js-default-test
BLADE_JS_SCRIPT_CACHE=0 /tmp/js-default-test
bin/tungsten -o /tmp/js-image-bench --release --native languages/js/t/bench_script_cache.w
export SCRIPT=player.js SETUP=mock.js CHECK='Object.keys(_yt_player).length'
BLADE_JS_SCRIPT_CACHE=0 /usr/bin/time -l /tmp/js-image-bench
/usr/bin/time -l /tmp/js-image-bench
```

## Measurements on Watch

Measured on macOS arm64 from Tungsten `2143d96c6` and Blade `55fcb4f`.
Blade's `Bitfile` selects Cinder release and native CPU. The harness used
`--cinder --release --native` with LTO and booted the native collector
before JS. An isolated player test used the 3,033,329-byte recorded
response, a minimal DOM stub, the worker's parse and analysis sequence,
a 384 MiB nursery and a 256 MiB old threshold. Each run verified 556
exports. No network requests were needed.

| Phase | Native allocations before | Native allocations after | Tracked bytes before | Tracked bytes after |
| --- | ---: | ---: | ---: | ---: |
| Parse | 1,289,293 | 1,273,295 | 161,102,241 | 159,694,417 |
| Analyse | 532,568 | 532,568 | 57,140,680 | 57,140,688 |
| Execute and drain jobs | 213,968 | 213,168 | 20,920,047 | 20,829,574 |

These are medians over seven fresh processes, with the shared path
enabled in the last two columns. Allocation counts use the change in
live plus swept objects, including a little instrumentation. Byte counts
use the same convention without an intervening collection. Resident
memory can differ from these tracked totals. The parser saved 15,998 empty label stacks.
The script had 1,068,443 syntax nodes and 16,461 functions including
the top level. Execution registered 11,148 JS allocations. Neither
collector ran automatically during these phases. Forcing JS collection
after execution took about 1.9 ms and dropped 3,403 of 11,169 registrations
including the fixture. A forced native major collection plus sweep took
about 92 ms while the realm was still open. These costs cannot be added
to the page's normal startup time. Reducing the nursery to 64 MiB in
the preparation test caused two minor collections during parsing and
one during analysis. Large synchronous scripts normally pause automatic
collection during both phases.

Wall time varied with machine load. In two seven-process baseline runs,
the medians for parse, analysis and execution were respectively
127/79/50 ms and 162/112/61 ms. For an 8,197-byte scheduler, the second
run spent 505 µs building a template, 250 µs copying it, 343 µs analysing
the copy and 607 µs executing. Copying still allocated 3,216 objects.
The large player exceeds Blade's syntax-template cap.

| 64 eligible functions, 30 samples each | Install median | Slab growth | 100,000 calls median |
| --- | ---: | ---: | ---: |
| Private JIT | 2,837 µs | 18,432 bytes | 24.47 ms |
| New shared entries | 288 µs | 8,192 bytes | 23.68 ms |
| Relink shared entries | 142 µs | 0 bytes | 22.53 ms |

Only the 146 µs difference between the last two install times isolates
reuse from simpler code generation. The caller benchmark has overlapping
timing ranges and does not cover every JIT-to-JIT calling path. Across
14 warm player visits per configuration, execution medians were 46.55 ms
private and 46.02 ms shared. No consistent page speedup was established.

In a four-realm run the two player constructors at offsets 1535652 and
1562973 emitted once and produced six later hits. The other seven hot
functions and ten OSR loops compiled on every visit. JS-to-Tungsten
kernel and unit counts were zero. The JS registry reached zero on
teardown. Native live storage after forced collections stayed near
191 MB in both configurations. The same retention occurred with the JIT
disabled. Its root remains unresolved. Emptying the shared lookup table
alone in a diagnostic process did not release that graph.

The separate literal benchmark (`LITERALS=1`) compared two release binaries
with the same 64 functions returning `1+1`. Over 30 samples per case the
static pass reduced slab growth from 7,168 to 1,024 bytes and cold
installation from 239.5 to 198 µs. Warm relinking rose from 118.5 to
146 µs. No new instructions were emitted on a hit. Warm call medians
were 19.82 and 19.75 ms per 100,000. The size saving and elimination of
per-function binding tables justify this narrow fold, with a measurable
extra linking cost. This fixture deliberately concentrates eligible
expressions. It does not estimate how often they occur on a page.

The complete offline Watch replay did substantially more work than the
standalone player. With sharing disabled, the 3,033,329-byte player
logged 591 successful function compilations at 559 source offsets.
The feedback counter identified 32 recompilations, with about 13 ms of
inclusive time in one instrumented replay. The 57 loop sites compiled
once each. The debug log covers the whole replay and timings vary
substantially with system load.

A harness ran the exact player source in a separate realm, removed that
realm, forced both collectors, and opted the replay realm in via the
script hook. The replay hit the two constructor entries in 90 and 11 µs
and emitted six more eligible player entries. One of them was the numeric
return at offset 1984860. The other 551 player function sites and 57 loop
sites stayed private. The private compiler still logged 27 recompilations.
There were three idle JS collections totalling 366 ms in that run, versus
302 ms on the baseline. Peak live registrations were 400,177 in both.
Machine load and instrumentation differed across the two runs.
The final replay served 160 requests from the
tape, had zero reported JS errors and matched the reference PNG. Both
the baseline and patched builds matched 44 of 45 checkpoints, with the
same layout mismatch at checkpoint 9, poll 94. The full replay's script
sum spans 2,281 events and is not comparable to a single script's
exclusive time.

### Immutable syntax and analysis on Watch

These are separate release measurements of the syntax cache. The source
and page came from the same Watch recording as above. The new switch
was the only difference between the two configurations. Both allowed
the same shared JIT. Neither deserialized code. Figures use decimal MB.

For the player alone, each of three process pairs made five visits
apiece. Each visit read the player anew, set up a fresh realm with the
same minimal DOM, checked 556 exports, removed the realm and forced both
collectors. All 12 subsequent visits on the enabled side were hits.
No native collection occurred inside a measured player interval.
The table reports medians across those later visits, except for the
process peaks and last post-collection samples, which use three runs.

| Player-only measurement | Cache disabled | Cache enabled |
| --- | ---: | ---: |
| Preparation, including lookup and link | 264.75 ms | 0.099 ms |
| Player through job drain | 312.73 ms | 50.78 ms |
| Tracked allocations in preparation | 1,805,752 | 8 |
| Tracked bytes in preparation | 216.84 MB | 0.40 MB |
| Tracked bytes through job drain | 232.66 MB | 16.10 MB |
| Peak resident set, macOS time | 668.55 MB | 420.32 MB |
| Peak memory footprint, macOS time | 639.75 MB | 404.83 MB |
| Live bytes after last player teardown | 190.64 MB | 197.52 MB |

First visits still parse and analyse. Median cold analysis including
publication was 127.32 ms versus 110.73 ms disabled. Overall cold
preparation was 291.48 versus 302.67 ms, with variable parse times.
The small cold sample does not establish a first-load improvement.

The live delta at teardown understates what the cache can hold. In a
separate process, preparing and publishing without executing the player
grew tracked storage from 4.62 to 181.32 MB after collection. The image
had 16,461 functions and 291,339 reference plans. Clearing the handle
and running a tiny replacement realm brought it to 7.09 MB. With actual
player execution, both control and enabled processes kept considerable
storage after a blank realm and eviction. Their medians were 191.46 and
198.34 MB. One control retained an additional graph until a later
collection. The lifetime of the last executed player is unresolved.
The repeat-visit savings are avoided allocations and lower process peaks.
A host should budget roughly 177 MB for the idle image itself.

For full Watch replay, the isolated Blade harness installed one trusted
offline fixture partition. In each process it first ran the recorded
player in a separate minimal realm after boot, verified 556 exports,
removed the realm and ran both collectors. It then opened the complete
Watch tape in a fresh Blade realm. This exercises the actual recorded
player on a page after priming. It does not replay two complete pages in
one process. The instrumentation sampled native live counts immediately
before the player, at the pre-execution hook and after the script returned.
Both variants used the same harness and enabled the shared JIT. Only the
syntax cache switch varied. The final series ran three controls and
three hits, with compilation finished, in off/on/on/off/off/on order.

| Full Watch replay, medians | Cache disabled | Cache hit |
| --- | ---: | ---: |
| Player preparation | 303.20 ms | 0.31 ms |
| Player script call through return | 438.19 ms | 59.12 ms |
| Native live growth in preparation | 216.57 MB | 0.40 MB |
| Additional tracked objects in preparation | 1,795,060 | 9 |
| Native minor collections during player | 1 | 0 |
| Native live growth through return | 240.48 MB | 15.86 MB |
| Blade load metric | 5.41 s | 4.41 s |

Each hit reported one publication, one link and zero analysis time.
Preparation includes byte comparison and link allocation. The control's
minor collection intervened after preparation, so the last memory row
for the script is a net change, not an allocation count. Player call
times ranged from 436–866 ms on controls and 50–95 ms on hits. Machine
load varied. The small sample cannot attribute the full page-load
difference to this one script. The inclusive sum across all JS events
was 13.90 versus 13.78 s. Every replay served 160 recorded requests,
reported zero JS errors and matched the reference PNG. All six matched
44 of 45 checkpoints, with the existing layout difference at checkpoint
9, poll 94.

[The cache test](t/test_script_cache.w) keeps two pages live, switches
between them, checks code and object identity, lexical shadowing,
prototype and getter changes, async, class and loop execution, both
collectors, source edits, partition and mode mismatches, worker
publication, errors and eviction. A debug run logged a shared native
hit for the read function and a separate OSR compilation in each page.

### Worker preflight on two full navigations

[The default-cache test](t/test_script_cache_default.w) submits a real
worker job on each miss and consumes it in a fresh realm. It checks both
pre-realm and live-realm preflight, changed URL and source, trusted and
untrusted partitions, eviction between lookup and execution and eviction
with a live closure. The default submitted one job in two documents.
Disabling the cache submitted two. Separate 2.1 MB stress inputs with
1,250,001 empty statements and 524,289 reads of one variable respectively
each executed correctly twice without publishing an image.

An isolated Blade release build replayed the complete Watch recording
twice in one renderer. It reused the same Net and profile, closed each
page, checked that the JS realm registry was empty, and ran both
collectors between pages. It rewound the tape counters and constructed a
new Page and realm. Each visit ran the player, settled, laid out and
painted the page. There was no player-only warmup.

Ordinary deterministic snapshots suppress worker jobs. In this measurement
build the real classic worker was offered the player just before its
normal execution turn. This preserved the queue, worker preparation,
join and execution paths but removed ordinary overlap with loading.
Probes logged submissions, actual parser and analyser entries on both
threads, worker completion, foreground hits and player time through the
job drain. The bypass control performed the same preflight check but
ignored its result. Each row below is one process with two navigations.

| Same-process navigation pair | Worker parses | Worker analyses | Foreground hits | Visit 2 worker | Visit 2 player |
| --- | ---: | ---: | ---: | ---: | ---: |
| Default, with preflight | 1 | 1 | 1 | None | 85 ms |
| Default, bypass preflight | 2 | 2 | 1 | 746 ms | 926 ms |
| Cache disabled | 2 | 2 | 0 | 700 ms | 884 ms |

The default pair took 810 ms for the player on the first visit, including
660 ms in the worker. No foreground player parse ran in any of the six
visits. The bypass control demonstrates why a foreground hit alone
cannot verify that work was avoided. Worker time includes decoding,
parsing and analysis. The timings are individual wall-clock samples
under variable machine load. They do not predict end-to-end savings
when the worker can run concurrently with the rest of navigation.

All six visits reported zero JS errors and matched the recording's PNG.
With site storage kept warm, each configuration served 160 requests and
matched 44 of 45 checkpoints on visit one, then served 66 requests and
matched 3 of 45 on visit two. The second visit omitted 94 requests to
Google static asset hosts even with the cache disabled.

For a second series, the harness kept the same renderer and partition
but restored the recording's initial site storage database before the
second navigation. Both visits in every pair now served all 160 requests,
logged 2,281 JS events, reported zero JS errors and matched the PNG. On
the default path the first visit took 744 ms for the player including
597 ms in the worker. The second visit's partition-only and realm
preflights agreed and took 14 µs combined. There were no player parser
or analyser entries on either thread during that visit.

| Site storage restored, visit 2 | Worker | Player | Native live growth | Native minor GCs | Blade load |
| --- | ---: | ---: | ---: | ---: | ---: |
| Default, with preflight | None | 56 ms | 15.84 MB | 0 | 3,345 ms |
| Default, bypass preflight | 539 ms | 676 ms | 239.33 MB | 4 | 3,041 ms |
| Cache disabled | 585 ms | 735 ms | 238.24 MB | 4 | 3,327 ms |

Live growth is the process-wide change in tracked live bytes from just
before dispatch through the end of the player call. Collections ran in
the controls, so these are net changes. Avoiding duplicate work reduced
this growth by 223.49 MB compared with bypassing preflight. This sample
does not establish a page-load speedup.

A final pair repeated the storage-controlled run with an independent
checkpoint comparison. It again submitted one player job on visit one
and none on visit two. The player took 520 and 47 ms respectively.
The raw tape checks still reported 44/45 then 3/45. Blade's
`mse_object_url` assigns a fresh process-local URL to each MediaSource.
Comparing the DOM at frames 4 and 44 showed exactly one changed line,
the `src` attribute moving from `blob:blade-mse/1` to `blob:blade-mse/2`.
For diagnostics only, a second hash normalized that attribute on the
bytes passed to the hash. It left the page and official tape verdict
untouched. All 45 DOM and layout hash pairs then agreed between visits.
Both matched the recording at 44/45, retaining the known discrepancy
at checkpoint 9. This test exercised the ordinary classic dispatch path
in an isolated build. It did not measure live async scheduling or change
Studio's production sources.

# Tungsten Ruby against YJIT

## Compact exceptions and shared backtraces

Reading both backtrace views was **2.26× faster** than in the
protected-loop release. Peak resident memory fell **61%** when
retaining 20,000 exceptions raised at the same site. YJIT still
leads by 4.00× when exceptions are retained and by 3.70× when
reading their locations.

An [exception](runtime.w) now keeps one trace reference. Repeated raises
can share an immutable [snapshot](backtrace.w) including private cached
line text. Ruby receives independent arrays, strings and locations on
demand. Copies of one exception preserve their shared view identities.
A catching frame also reuses its private transfer signal. The [storage
rules](WIRE.md#exception-and-backtrace-storage) cover replacement,
collection and method overrides.

The comparisons also exposed two label errors in the preceding release.
The register VM now preserves a lexical block level for array iterators
and excludes the temporary local scope created by `eval`.

### CPU cost of retaining and reading exceptions

Each [workload below](bench_wire_exceptions.rb) makes 200 calls,
40 of which raise. The retention workloads keep those exceptions in
an array until the method returns. The read workloads inspect each
exception in the handler. Reading both views also compares the first
line with the location's `to_s`. Times are process CPU µs per invocation.

| Workload | Prior WIRE | Current VM | Current WIRE | WIRE speedup |
| --- | ---: | ---: | ---: | ---: |
| Retain, same site | 100 | 82.5 | 74.5 | 1.33× |
| Retain, alternating sites | 99.5 | 87 | 77 | 1.28× |
| Read strings | 267 | 136 | 134.5 | 1.99× |
| Read locations | 187.5 | 100.5 | 98 | 1.92× |
| Read both | 401 | 175.5 | 174.5 | 2.26× |
| Unobserved rescue | 3.25 | 47.025 | 3.2 | 1.01× |

All five workloads that expose exceptions improved in six of six
rounds. These handlers still execute in bytecode, even with WIRE on.
The native unobserved handler already skipped allocation. The separate
comparison below measures the current WIRE build again in the same
rounds as CRuby.

| Workload | Current WIRE | CRuby without JIT | YJIT | WIRE time / YJIT time |
| --- | ---: | ---: | ---: | ---: |
| Retain, same site | 76.5 | 20 | 19 | 4.00× |
| Retain, alternating sites | 78 | 21 | 19 | 4.11× |
| Read strings | 135.5 | 109.5 | 107 | 1.27× |
| Read locations | 100 | 30 | 27 | 3.70× |
| Read both | 175 | 131 | 127.5 | 1.37× |
| Unobserved rescue | 3.25 | 22.85 | 21.075 | 0.15× |

The two groups each used six rounds in rotating engine order, with 61
samples after five Tungsten warmups or 100 CRuby warmups. The native
rescue case averaged 20 invocations per sample. The other five used one.
Each time column reports the median of the process medians. Ratios
report the median of paired ratios, so the displayed times may give a
slightly different quotient. No harness cost was subtracted.

### Memory while retaining exceptions

The [retention workload](bench_exception_storage.rb) keeps every exception
alive. Only the first and last traces are read, to verify 15 frames and
the expected source lines. Each cell is the median peak resident size
of six fresh processes, measured with Darwin `wait4`.

| Retained exceptions | Previous WIRE | Current WIRE | YJIT |
| --- | ---: | ---: | ---: |
| 1,000 at one site | 10.41 MiB | 9.36 MiB | 19.34 MiB |
| 20,000 at one site | 36.82 MiB | 14.52 MiB | 29.95 MiB |
| 20,000 at two alternating sites | 36.80 MiB | 20.62 MiB | 29.80 MiB |

Peak RSS fell **61%** at one site and **44%** with alternating sites.
Changing the leaf line forces a new snapshot vector but still allows
the other 14 frame descriptors to be shared. The figures include
runtime startup, JIT state and garbage collection. The engines start
with different footprints. These totals cannot establish a per-object
size or predict savings for stacks that change at every level.

### Stack inspection and wider controls

The [general suite](bench_runtime.rb) reads 24 recursive frames 100
times in each stack inspection workload. CPU times in µs use calls
101 through 121 in each of six processes per engine.

| Workload | Prior WIRE | Current WIRE | YJIT | WIRE speedup |
| --- | ---: | ---: | ---: | ---: |
| `caller` | 1,385 | 1,248 | 832.5 | 1.10× |
| `caller_locations` | 924.5 | 728.5 | 117.5 | 1.26× |

Across 29 general workloads, the geometric mean speedup was
1.012×. WIRE won 17 of 29 against YJIT, which led by
1.42× overall. With WIRE disabled, the geometric mean speedup
against the earlier VM was 1.004× over four rounds.

The broader results were mixed. The 55 loop and call controls were
flat by geometric mean. The 54 block, storage and related controls
took 1.3% longer. Across the general workloads excluding the two
stack reads, WIRE was flat. The single-invocation rescue measurement
moved from 3 to 3.5 µs. Its batched measurement above was essentially
unchanged.

The default VM took longer on string append and integer stride in
all four general rounds. Skipping empty singleton tables on builtin
lookup reduced the append difference in testing. In six longer
reruns, VM append still went from 762 to 803 µs and stride from
1,219.5 to 1,279 µs. With WIRE enabled the same reruns measured
69.5 to 68.5 µs and 111 to 112.5 µs respectively. The in-place
branching map control measured 11 to 12 µs with WIRE and 56.5 to
54 µs in the VM. The underlying cause of the VM loop slowdowns
remains open. WIRE remains opt-in.

### Build and correctness checks

Both Tungsten runners used the same isolated arm64 toolchain, release
settings and Clang 23 wrapper on macOS 27.0.1. The baseline is the
protected-loop release (`0426d126c621`). The updated runner is
`8a3ae4bcecf5`. The wrapper supplies two LLVM declarations when
missing. The comparison used CRuby 4.0.10 with ZJIT disabled.

The [WIRE comparisons](test_wire.rb) passed all 340 cases in both modes,
including edits to shared traces, singleton overrides and alternating
source locations. Twelve further scripts matched CRuby in both modes.
The [runtime checks](test_ruby.w) passed 292 cases compiled and 285
each on the interpreter and Ruby host. Each WIRE setting passed 485
examples and 1,223 expectations across 55 focused RubySpec files,
including the C API exception and debug specs. This pass covered
macOS only.

## Protected loops and native rescue handlers

The following sections report earlier development rounds. In each
comparison, the baseline was the release immediately before that change.

**The standard rescue workload fell from 110 to 3 µs.** It makes 200
calls to `checked_price`, handles 40 errors and returns 12,680. YJIT
took 19.5 µs. WIRE won all six rounds. With WIRE disabled, Tungsten
improved from 113 to 47 µs in the separate VM comparison.

The [compiler](wire.w) can branch directly from an inlined raise to
the matching handler. A successful guard proves that the exception
cannot escape or be inspected. The native loop then needs no guest
exception, backtrace, signal or helper frame to unwind. The [register
VM](runtime.w) also looks up a protected range only on a raise. It can
skip allocation for a smaller set of simple handlers. It still records
the PC of a protected frame. See [the guard and fallback rules](WIRE.md#native-rescue-branches).

### How much does a raise cost?

The [exception controls](bench_wire_exceptions.rb) use the same 200
iterations with different inputs and handlers. The first table compares
the prior release, the updated VM with WIRE disabled, and the updated
release with WIRE enabled. All times are process CPU µs per invocation.

| Control | Prior WIRE | New VM | New WIRE | WIRE speedup |
| --- | ---: | ---: | ---: | ---: |
| No rescue, no raises | 18.85 | 18.83 | 2.68 | 7.06× |
| Protected, no raises | 45.35 | 22.23 | 3.15 | 14.50× |
| 40 raises | 109.33 | 45.38 | 3.15 | 34.75× |
| 200 raises | 355.98 | 134.55 | 3.13 | 114.72× |
| 40 raises with an explicit empty trace | 103.08 | 80.35 | 3.10 | 32.80× |
| 40 raises through three helpers | 141.23 | 68.15 | 3.50 | 40.56× |
| 40 integer divisions by zero | 115.00 | 29.83 | 3.33 | 34.95× |
| Retain all 40 exceptions | 113.0 | 104.0 | 97.0 | 1.16× |
| Read the first backtrace string 40 times | 275.5 | 262.5 | 264.5 | 1.05× |

A second set of processes compared the same release with CRuby
4.0.10. Both CRuby configurations disabled ZJIT.

| Control | WIRE | CRuby without JIT | YJIT |
| --- | ---: | ---: | ---: |
| No rescue, no raises | 2.65 | 5.95 | 0.95 |
| Protected, no raises | 3.10 | 6.70 | 1.00 |
| 40 raises | 3.15 | 22.10 | 20.50 |
| 200 raises | 3.18 | 85.23 | 79.83 |
| 40 raises with an explicit empty trace | 3.15 | 17.45 | 15.83 |
| 40 raises through three helpers | 3.45 | 27.55 | 21.30 |
| 40 integer divisions by zero | 3.28 | 23.23 | 22.15 |
| Retain all 40 exceptions | 96.5 | 20.0 | 18.0 |
| Read the first backtrace string 40 times | 259.5 | 105.0 | 103.0 |

WIRE's 40-raise case was 6.54× faster than YJIT in this comparison.
YJIT led by 3.10× when the helper always succeeded, by 5.31× when
exceptions were retained, and by 2.50× when reading the backtrace.
The last two cases still need real Ruby objects and ran in bytecode.
Each WIRE control process installed four protected methods with four
native rescue edges. The three raising frequencies share one method.

Each control had 61 samples after five warmups for Tungsten and 100
for CRuby. Short tests average 20 checked invocations per timing to
resolve the microsecond clock. Retention and trace reads use one each.
A constant-return control with 1,024 invocations measured 1.85 µs for
Tungsten and 0.005 µs for YJIT per checked yield. The tables include
that overhead. Differences of a few hundredths of a microsecond among
the native cases are too small to interpret.

### General workloads and verification

On the [29 general workloads](bench_runtime.rb), WIRE improved 1.13×
by geometric mean. Twelve sped up, eight tied and nine slowed down.
Excluding rescue, the geometric mean was within 0.01% of the prior
release. WIRE won 17 of 29 against YJIT, which still led by 1.43×
overall. The VM improved 1.03× overall. WIRE remains opt-in.

The general suite uses a single invocation per timing. Calls 101–121
give the warm medians. For rescue, the first five calls on WIRE took
86, 50, 50, 88.5 and 4.5 µs. The first 16 calls together took 324 µs,
compared with 1,883 µs before and 526 µs with YJIT. This includes
adaptive compilation in a running process. It excludes CLI startup.

The 50 specialized loop and call cases stayed within 0.1% of the
prior release. WIRE won 47 against YJIT with a 2.12× geometric mean
advantage. The 35 block and storage cases took 0.3% longer overall.
A follow-up with 101 samples per round found a 10% gain on map and
select. Decimal conversion took about 1.5% longer and the joined
branch case about 2.7% longer. Factorial's single-sample median moved
from 7 to 8 µs, but the paired totals over 101 calls were within 0.3%.

These macOS 27.0.1 arm64 runs used the same isolated compiler and
Clang 23.1.7 release toolchain for both Tungsten Ruby builds. The
previous executable was the lazy-backtrace release. Six rounds rotated
the three engines through all orders. The VM comparison used four
rounds. Ratios are medians of paired process results. All 152,214
timings from 678 processes passed answer and timing checks.

All 337 WIRE comparisons passed with the VM and with WIRE. The runtime
checks passed 284 cases natively and 277 on each interpreted host.
Both VM and WIRE passed 485 RubySpec examples with 1,223 expectations
in 55 focused files. The older measurements below describe earlier
stages of the implementation.

## Lazy backtraces and bytecode exception tables

**Rescuing 40 exceptions in 200 calls sped up 9.84×.** YJIT's lead
on this case narrowed from 54.89× to 5.61× in the paired runs. The
two stack inspection cases improved 1.31× each. They query 24 frames
of a recursive method 100 times per invocation.

Across 29 general workloads, WIRE gained 1.10× on the geometric mean
and won 16 against YJIT. YJIT's lead went from 1.79× to 1.63× overall.
Thirteen workloads sped up, nine tied and seven slowed down relative
to the previous Tungsten build. Histogram had the largest measured
slowdown at about 3.3%.

| General case, warm | Prior WIRE µs | New WIRE µs | YJIT µs | Paired speedup |
| --- | ---: | ---: | ---: | ---: |
| Rescue | 1,124.5 | 115.0 | 20.5 | 9.84× |
| `caller_locations` | 1,264.5 | 965.0 | 119.0 | 1.31× |
| `caller` | 1,854.0 | 1,418.5 | 814.5 | 1.31× |
| Map and select | 529.5 | 529.5 | 287.0 | 1.01× |
| Parse integers | 1,431.0 | 1,433.5 | 242.0 | 1.00× |
| Fibonacci | 384.5 | 383.5 | 561.5 | 1.00× |
| Conditional locals | 115.5 | 114.5 | 128.5 | 1.00× |

With WIRE disabled, the default VM improved 1.10× overall. Its rescue
time fell from 1,129.5 to 118.75 µs, a 9.51× speedup. The optimization
works independently of native loop compilation.

All three exception and stack inspection workloads improved in each
of the six WIRE rounds. The other 26 general cases together were within
0.2% of the previous build. On 50 specialized loop and call workloads,
WIRE won 47 against YJIT with a 2.12× geometric mean advantage. Those
cases took about 0.4% longer overall than the prior Tungsten build.

Across 35 block and storage cases, Tungsten improved 0.6% while
YJIT led by 1.32×. Two short storage cases looked slower in the group.
Both measured 4 µs on both releases in a six-round repeat. The histogram
slowdown also disappeared when measured separately. Writing every
copied buffer was within 0.1% on the paired ratio in the repeat.

### What changed

- The [VM](runtime.w) runs ordinary method and top-level rescue ranges
  in the enclosing frame’s register window. Ordered
  handlers, `else`, `retry` and `ensure` have bytecode entry points.
  Direct register calls propagate a pending exception as an internal
  result. Ordinary block returns and native callbacks avoid an extra
  frame wrapper.
- [Backtrace capture](backtrace.w) saves the original site, line, owner
  name and lexical information before the frames are reused. The main
  script's canonical path is already known at load time. Reusing it
  avoids a filesystem lookup for each builtin frame. Strings and
  locations materialize independently. Recursive frames can share
  formatting work while yielding distinct Ruby objects.
- An intermediate profile found exception construction and rescue
  matching repeatedly consulting Ruby method tables. Default
  [exception construction](errors.w) and matching now check cached
  method versions. A changed factory, initializer or comparison takes
  effect on the next raise. The original lookup rules still apply to
  dynamically resolved constants.

The [execution rules](WIRE.md#exception-handling-in-register-frames)
describe the limits. A method with an exception table uses bytecode
even when WIRE is enabled. Its callees can still compile. Unsupported
rescue targets and class expressions keep the AST path.

### Separating capture from propagation

The controls vary the number of exceptions over 200 helper calls. The
intermediate build has lazy backtraces and reuses the loaded main path,
with rescue still handled in the AST. The final build adds bytecode
handlers, direct propagation, guarded construction and matching, and
fixed fields for backtrace locations. Times are µs per 200 calls.

| Control | Prior WIRE | Intermediate | Final WIRE | Speedup over prior |
| --- | ---: | ---: | ---: | ---: |
| No rescue, no raises | 19.48 | 19.43 | 19.80 | 0.98× |
| Rescue, no raises | 252.63 | 249.43 | 47.10 | 5.33× |
| 40 raises | 1,113.5 | 497.0 | 114.5 | 9.72× |
| 200 raises | 4,481.5 | 1,464.5 | 373.0 | 12.00× |
| 40 raises, explicitly empty trace | 471.0 | 476.0 | 107.5 | 4.37× |
| 40 raises, read first backtrace string | 1,190.5 | 692.0 | 283.5 | 4.19× |

A separate comparison ran identical controls on CRuby with and without
YJIT. Each control used 61 timed samples per round after warmup. The
two cases without raises average 20 invocations per sample to avoid
zero-duration measurements at the timer's resolution.

| Control | Final WIRE | CRuby without JIT | YJIT |
| --- | ---: | ---: | ---: |
| No rescue, no raises | 19.65 | 6.03 | 0.95 |
| Rescue, no raises | 47.20 | 7.00 | 1.05 |
| 40 raises | 115.0 | 21.0 | 20.0 |
| 200 raises | 375.5 | 78.0 | 73.0 |
| 40 raises, explicitly empty trace | 107.5 | 17.5 | 15.0 |
| 40 raises, read first backtrace string | 281.5 | 109.5 | 107.0 |

The 40-raise case is now close to the empty-trace control. Reading
the first string forces the whole string array to materialize. The
other remaining cost is entering a protected range even when the
helper succeeds. The final runner still spends about 28 µs more over
200 successful calls than in the unprotected control. Native compilation
of the protected loop and cheaper unwinding are the next areas to test.

### Measurement and verification

These are process CPU microseconds per invocation on one Apple Silicon
Mac running macOS 27.0.1. The baseline was the exact previous release.
Both Tungsten Ruby 4.0.9 builds used the same compiler, isolated working
snapshot and Clang 23.1.7 wrapper for missing external declarations.
CRuby was 4.0.10 with ZJIT disabled. Six rounds rotated all three
engine orders. The default VM comparison used four rounds. Warm general
medians use calls 101–121. Speedups use median paired ratios, so dividing
displayed medians can yield a slightly different figure.

All 135,438 samples passed the answer checks.
The focused RubySpec run used the available Ruby 4.0.2 spec sources.
With WIRE off and again with it on, all 55 files passed with 485
examples and 1,223 expectations per run. The focused suites passed
330 WIRE checks, 278 native runtime checks and 271 on each interpreted
host. The measurements cover microbenchmarks on macOS. They do not
measure Linux, Rails or the full RubySpec suite.

---

The earlier measurements below predate bytecode rescue and lazy backtraces.

## Direct recursion, register frames and conditional locals

On the 29 general workloads, **WIRE sped up 1.29×** over the preceding
release and won 16 cases against YJIT, up from 14. YJIT's geometric mean
lead narrowed from 2.31× to 1.80×. Two workloads accounted for nearly
all the gain. WIRE beat YJIT on both in all six warm comparisons.

| Workload | Prior WIRE µs | New WIRE µs | YJIT µs | Speedup over prior WIRE |
| --- | ---: | ---: | ---: | ---: |
| Fibonacci, `fib(24)` | 12,593.5 | 386.5 | 561.0 | 32.64× |
| Conditional locals, 10,000 iterations | 4,275.0 | 115.5 | 129.0 | 37.12× |
| `caller_locations`, 100 captures | 1,293.5 | 1,265.0 | 116.5 | 1.02× |
| `caller`, 100 captures | 1,875.0 | 1,856.0 | 814.5 | 1.01× |
| Rescue, 40 raises | 1,081.0 | 1,074.0 | 20.0 | 1.01× |

The table uses calls 101–121. Over the first 16 calls, WIRE sped up
1.21× overall. The locals case improved 6.37× over the previous release,
but still took 1.35× as long as YJIT in that window. Five warm cases
were slower than the prior release, with the largest difference about
1.4% on append. Nine tied at the available timer resolution.

With WIRE disabled, Fibonacci went from 12,417.5 to 9,216.3 µs, a
1.35× speedup from the register path. The VM gained 1.4% across the 29
cases. Stack inspection remains in bytecode. The compiler checks all
sends before marking a method as a recursion candidate so that calling
`caller_locations` at the bottom of a recursion does not trigger futile
compilation checks at every level.

The 50 specialized loop and call cases were stable against the prior
build. WIRE won 47 and led YJIT by 2.12× on the geometric mean. On 35
block and storage cases WIRE gained 0.9% and YJIT led by 1.34×. The
five long copy cases took about 1% longer than the previous build.

One copy result depended on the run. Writing all 64 buffers took
69.5 µs versus 57.0 in the larger group. In six longer rounds it took
53.0 versus 54.5 alone and 52.0 versus 53.0 following retained and
sparse writes. The original slowdown did not reproduce in those
controls. The longer sparse-write control remained 1.5% slower.

The [bytecode compiler](vm.w) now considers direct self calls when
deciding which methods are hot. A recursive method previously needed an
unrelated loop to qualify. [WIRE](wire.w) emits calls into a private
Cinder code image and checks method identity on entry. Pure integer
methods can restart in bytecode on a guard failure. The register VM can
finish a guarded argument return in the caller and uses typed offsets
to initialize other direct frames.

The locals benchmark makes two calls per iteration. WIRE now inlines
both and preserves the difference between an unassigned local and zero.
The helper gets fresh locals on each call. See the [limits and entry
rules](WIRE.md#recursive-methods-and-register-frames).

### Why rescue is expensive

The [general benchmark](bench_runtime.rb) handles 40 exceptions in 200
calls to `checked_price`. In Tungsten the helper has bytecode, but the
enclosing `price_total` has none. The [AST evaluator](runtime.w) runs
the protected loop, handles an `RbSignal`, resolves rescue classes and
checks for a match. The [exception runtime](errors.w) collects location
objects and renders all backtrace strings, including for a rescued
exception whose backtrace nobody reads.

In the same loop on CRuby 4.0.10 the instruction sequence has a rescue
catch-table entry. After warmup, `RubyVM::YJIT.insns_compiled` showed
native coverage of the loop, the send to `raise` and the rescue handler,
including `checkmatch`, the branch, subtraction and local write. CRuby
still performs the raise and unwind. Its [Exception#backtrace
implementation](https://docs.ruby-lang.org/en/4.0/Exception.html#method-i-backtrace)
can convert an internal backtrace to strings on demand. Across batches
of 40 raises, CRuby allocated about 120 objects with the trace unread
and 760 when the handler read `e.backtrace.first`. Allocation counts
and [YJIT statistics](https://docs.ruby-lang.org/en/4.0/jit/yjit_md.html)
were collected separately from the timings.

A separate control varies the number of exceptions over 200 calls to
the same helper. Times are µs per 200 calls.

| Case | Tungsten with WIRE | CRuby without JIT | CRuby with YJIT |
| --- | ---: | ---: | ---: |
| No rescue, no raises | 19.55 | 5.95 | 0.95 |
| Rescue, no raises | 251.78 | 6.95 | 1.05 |
| 40 raises | 1,083.0 | 21.0 | 19.5 |
| 200 raises | 4,436.0 | 78.5 | 71.0 |
| 40 raises with an explicit empty backtrace | 469.5 | 17.0 | 16.0 |
| 40 raises, handler reads the first backtrace string | 1,167.0 | 110.5 | 107.5 |

Turning off YJIT added just 1.5 µs to the 40-raise case. Two distinct
costs show up on Tungsten. The protected loop took about 232 µs more
than the unprotected loop even when nothing raised. Supplying an empty
backtrace saved another 613.5 µs per 40 raises, about 15.3 µs per raise.
Supplying an empty trace changes the call arguments and the observable
backtrace. The saving estimates the combined cost of capture and
rendering.

The next targets are bytecode exception tables for `begin` and `rescue`,
and a compact stack snapshot that can materialize strings or locations
when requested. The snapshot must survive unwinding, reraising and
later changes to the call stack.

### Measurement and verification

The comparison used macOS arm64, Tungsten Ruby 4.0.9 release binaries
and CRuby 4.0.10 with ZJIT disabled. The baseline was the exact runner
from the host dispatch comparison below. Both used the same isolated
working snapshot, compiler and Clang wrapper. The wrapper supplies two
external declarations when needed. Times are process CPU microseconds
per invocation. The harness rotated the engine order for six rounds,
or four for the default VM. Each speedup is the median paired ratio,
so dividing the displayed medians can give a slightly different value.

The exception controls use 61 timed samples after warmup. For the two
zero-raise controls each sample averages 20 validated invocations to
resolve durations near one tick of the CPU clock. All 127,788 recorded
samples passed the result checks. The focused suites passed 328 WIRE
checks, 267 native runtime checks, 260 on each interpreted host and
two Cinder module-linking examples. These results cover one Mac. They
do not measure Linux, Rails or full RubySpec throughput.

## Host dispatch and Ruby method lookup

On Apple Silicon, **WIRE sped up 1.41× on the 29 general Ruby workloads**.
The YJIT lead narrowed from 3.22× to 2.28× in the same runs. The default
VM also benefited. WIRE won 47 of 50 cases selected for native compilation.
These suites overlap and should be read separately.

| Workload | Speedup over prior Tungsten | Faster engine and geometric mean lead | Tungsten wins over YJIT |
| --- | ---: | ---: | ---: |
| General Ruby with WIRE, calls 101–121 | 1.41× | YJIT 2.28× | 14/29 |
| General Ruby with WIRE, total for calls 1–16 | 1.48× | YJIT 1.77× | 13/29 |
| General Ruby, default VM | 1.48× | YJIT 10.40× | 0/29 |
| WIRE loops and calls | 1.17× | Tungsten 2.13× | 47/50 |
| Blocks, iterator callers and storage | 2.07× | YJIT 1.32× | 7/35, six ties |
| Long array copies | 1.60× | Tungsten 1.88× | 3/5 |

### What changed

The compiler mistook the coverage recorder's `@coverage.define_method`
for a host method-table mutation. That one call disabled closed-world
lowering across the Ruby runner. The compiler now recognizes this ordinary
send to another object while continuing to check the method body and
unqualified calls. The emitted runner went from 46,256 to 26,802 generic
cached call sites. It now has 5,551 calls to the indexed-read fast path
and 3,153 to the size fast path. These are static counts in LLVM IR.

Each Ruby VM now keeps 256 lookup slots. A hit requires the same lookup
class, method epoch and selector. A cached miss saves the ancestor walk
for a builtin or absent method. Singleton selection, refinements,
visibility and `method_missing` still take effect at the call. Ancestry
membership tests walk the graph directly without allocating ordered lists.

In a separate comparison of successive builds on nine general cases,
the host change gave 2.04×, direct membership checks another 1.08×
and lookup caching another 1.07×. The cases were `trees`, `words`,
`orders`, `rescue`, `regexp`, `sort`, `backtrace`, `json` and `fib`.
The cache alone sped up four focused tests by 1.16× overall. These
exercised an inherited send, a missing send, a negative `respond_to?`
and construction through an inherited initializer.

Separate instrumented builds counted calls into the generic host
dispatcher. The estimates below subtract a one-call process from a
four-call process after identical warmup and divide by three. The
negative column counts cache hits that returned no Ruby definition.

| Case | Generic dispatches before | After | Lookup hits | Of which negative | Misses |
| --- | ---: | ---: | ---: | ---: | ---: |
| `trees` | 65,805 | 5,397 | 1,554 | 1,042 | 4 |
| `words` | 63,468 | 3,239 | 1,208 | 1,207 | 4 |
| `orders` | 84,636 | 5,801 | 1,659 | 1,658 | 11 |
| `rescue` | 69,237 | 1,082 | 785 | 784 | 0 |

### Remaining gaps

WIRE improved on 24 of 29 general cases. The other five were within
1.2% of the prior release. The `collect_links` control, which builds
16,000 linked objects and forces a guest collection, slowed by 3.1%.
In ten isolated repeats it slowed by 1.6% and lost to the prior build
in eight. This control includes allocation and collection together.

Fibonacci and conditional locals now account for 61.5% of the positive
time gaps to YJIT when each general case contributes one warm median.
These are the next places to investigate frame execution and compilation
eligibility. On the WIRE-specific set, `linked`, `checkpoints` and
`observed` still trail YJIT. The `observed` medians were just 4 and 3 µs.

### General suite after optimization

Times are process CPU microseconds per invocation. Speedup uses the
median of paired ratios and can differ from dividing the displayed medians.

| Case | Prior WIRE | New WIRE | YJIT | WIRE speedup |
| --- | ---: | ---: | ---: | ---: |
| `rescue` | 3,725.0 | 1,023.5 | 20.0 | 3.599× |
| `trees` | 3,484.5 | 1,070.5 | 13.0 | 3.231× |
| `words` | 3,757.5 | 1,215.5 | 38.0 | 3.112× |
| `orders` | 4,568.0 | 1,615.0 | 46.0 | 2.848× |
| `regexp` | 1,606.5 | 598.0 | 25.0 | 2.694× |
| `backtrace` | 2,572.5 | 1,225.0 | 112.0 | 2.107× |
| `sort` | 1,545.0 | 780.0 | 86.5 | 1.982× |
| `caller` | 3,185.0 | 1,813.0 | 797.5 | 1.790× |
| `json` | 269.5 | 155.0 | 8.0 | 1.748× |
| `factorial` | 11.0 | 7.5 | 7.0 | 1.536× |
| `calls` | 31.0 | 24.0 | 56.0 | 1.292× |
| `forward` | 35.0 | 27.5 | 81.0 | 1.291× |
| `masks` | 16.5 | 13.0 | 24.0 | 1.231× |
| `mandelbrot` | 34.0 | 31.0 | 140.0 | 1.131× |
| `index` | 60.0 | 54.0 | 95.0 | 1.120× |
| `histogram` | 137.5 | 124.0 | 286.0 | 1.113× |
| `sizes` | 59.5 | 54.5 | 101.5 | 1.093× |
| `append_value` | 72.0 | 68.0 | 182.0 | 1.060× |
| `squares` | 59.5 | 56.5 | 101.0 | 1.053× |
| `decimal` | 69.5 | 66.0 | 219.0 | 1.053× |
| `append` | 71.5 | 67.0 | 612.5 | 1.052× |
| `stride` | 114.0 | 110.0 | 192.0 | 1.036× |
| `sum` | 114.0 | 110.0 | 282.0 | 1.032× |
| `affine` | 87.0 | 84.0 | 213.5 | 1.024× |
| `fib` | 12,221.5 | 12,305.0 | 542.0 | 0.999× |
| `transform` | 499.0 | 504.0 | 276.0 | 0.999× |
| `locals` | 4,104.0 | 4,146.0 | 125.0 | 0.991× |
| `fields` | 220.5 | 221.0 | 55.5 | 0.989× |
| `parse` | 1,365.0 | 1,372.0 | 230.5 | 0.988× |

### Measurement and verification

The December 20, 2026 comparison used macOS 27.0.1 arm64, clang 23.1.7,
Tungsten Ruby 4.0.9 release builds and CRuby 4.0.10 with `--yjit --disable-zjit`.
The prior runner was the exact binary from the earlier profile below.
The new runner used the same working sources plus these changes and the
same build wrapper. Clean HEAD at `de553a07d` failed to parse an unescaped
bracket in `core/runtime/objects.w`. The working snapshot already contained
the escape. Stage 1 and stage 2 emitted identical IR on that snapshot
before and after the compiler change.

Each process ran alone within the harness. Six rounds covered all orders
of the prior runner, new runner and YJIT. The VM comparison used four
rounds. Calls 1–16 exclude process startup. The earlier warmup and timing
windows below apply, with six rounds for the 35 block and storage cases.
The five-build comparison used six rounds of 20 measurements after five
warmups, increasing to 100 YJIT warmups for the four lookup probes.
The forced-collection repeat used ten rounds. All 126,760 timed answers
across 680 processes were checked, including controls and repeated cases.
These are microbenchmarks on one Mac. They do not measure Linux, Rails
or the full RubySpec suite.

## Earlier profile before the dispatch changes

On Apple Silicon, **YJIT led by 3.25× across the 29 general Ruby cases**.
Tungsten Ruby with WIRE won 14 and lost 15. Each case had the same winner
in all six pairs. On the 50 workloads selected for WIRE compilation,
**Tungsten led by 1.83×**, winning 46. The two suites overlap and answer
different questions. Neither predicts performance on a Rails application.

| Comparison | Tungsten wins | Geometric mean advantage |
| --- | ---: | ---: |
| General Ruby, WIRE, calls 101–121 | 14/29 | YJIT 3.25× |
| General Ruby, WIRE, total for calls 1–16 | 11/29 | YJIT 2.65× |
| General Ruby, default VM | 0/29 | YJIT 15.57× |
| WIRE loop cases | 23/23 | Tungsten 2.26× |
| WIRE call cases | 23/27 | Tungsten 1.53× |
| Blocks, iterator callers and storage | 2/35 | YJIT 2.67× |
| Five longer array copy cases | 3/5 | Tungsten 1.21× |

WIRE beat Tungsten's default VM in 20 of 29 cases, by 4.77× on the
geometric mean. Compiling hot methods pays off, but the number parsing
cases show why compilation decisions still matter. Launch through exit
for `-e 'puts 6 * 7'` took 18.5 ms with WIRE, 19.5 ms in the default VM
and 33.2 ms with YJIT. Those wall times include launching a process.
The workload timings below use process CPU time inside Ruby.

### Where to spend the next optimization pass

Summing one warm median for each general job gives 45.60 ms on WIRE
and 5.07 ms on YJIT. This weighting emphasizes long operations. Fibonacci,
the order report, conditional locals, exceptions and word counting
account for 68% of the extra time across the 15 slower jobs. Tree
construction has the largest ratio because YJIT finishes in 12 µs.

1. **Method calls and frame execution.** Fibonacci spends 48% of main
   thread samples in `RbVM#run_frame` and 15% in `run_direct`. For
   conditional locals the figures are 58% and 10%. No method was compiled
   for Fibonacci. The locals workload recorded a rejected compilation.
   Target recursive calls and the small helper with conditionally
   initialized locals. Together these two jobs contribute 16.1 ms of
   extra time per pass through the general suite.
2. **Dispatch, lookup and construction.** Host method dispatch and its
   helpers account for 46% of tree samples, 47% for orders and 48% for
   words. In the tree workload, 349 of 401 samples include
   `RbVM#new_instance` and 129 include `lookup_method_on`. Start by
   caching repeated guest method lookups, including misses, under the
   existing invalidation guards. Then specialize common host operations
   on the lookup path. The emitted `RbClass#lookup_method` alone has
   19 static calls to cached host dispatch helpers.
3. **Exceptions and backtraces.** In the rescue case, 109 of 400 samples
   pass through `RbClass#ancestors`. Another useful lead is path resolution.
   44 samples include `realpath` under `RbErrors#capture_trace` and
   `RbBacktrace#read`. Check repeated ancestry walks and avoid redundant
   filesystem work while preserving Ruby's observable trace and path
   semantics.
4. **Callbacks in compiled loops.** In isolation, `parse` made 1,428,000
   callbacks in 119 native invocations, exactly one per iteration.
   283 of 423 samples include `rb_wire_callback`. WIRE took 22% longer
   than the VM on `parse` and 13% longer on `fields`, losing all four
   pairs on both. Prioritize indexed, changing string operands for
   `to_i` and decline the native loop when it would make a callback on
   each iteration. Parsing an invariant string in `decimal` already wins.
5. **Short block entry and array filling.** YJIT leads by 6.5× on
   `short_yields` and 20.3× on `fill_buffer`, which allocates 16 filled
   arrays of 1,024 elements. The latter recorded block hits with no
   native block kernel. Host dispatch accounts for 46% of its samples.
   A guarded path for repeated `Array.new(length, value)` is a specific
   target.

The profiles use exclusive top-of-stack counts for dispatch and frame
execution. Inclusive counts for callers can overlap. In a separate CRuby
control, disabling both JITs changed rescue from 20 to 22 µs and orders
from 47 to 57.5 µs. Most of Tungsten's gap on those cases persists without
YJIT. Fibonacci, by contrast, sped up 4.58× on CRuby with YJIT.

### General workloads

Times are microseconds per invocation. The ratio is the median of the
paired WIRE time divided by YJIT time. Values below one favor Tungsten.
The independent medians in the two time columns can give a slightly
different ratio.

| Job | WIRE µs | YJIT µs | WIRE / YJIT |
| --- | ---: | ---: | ---: |
| `trees` | 3574.0 | 12.0 | 298.92 |
| `rescue` | 3934.5 | 19.5 | 199.27 |
| `orders` | 4719.0 | 47.0 | 101.00 |
| `words` | 3902.5 | 38.5 | 100.17 |
| `regexp` | 1648.0 | 26.0 | 63.38 |
| `json` | 280.5 | 8.0 | 34.00 |
| `locals` | 4284.0 | 125.5 | 33.92 |
| `backtrace` | 2664.5 | 116.5 | 22.78 |
| `fib` | 12503.0 | 556.0 | 22.44 |
| `sort` | 1588.0 | 84.0 | 19.07 |
| `parse` | 1405.0 | 237.5 | 5.93 |
| `caller` | 3376.5 | 806.5 | 4.18 |
| `fields` | 227.5 | 56.0 | 4.04 |
| `transform` | 515.0 | 284.5 | 1.82 |
| `factorial` | 11.0 | 7.0 | 1.57 |
| `masks` | 16.0 | 24.0 | 0.67 |
| `index` | 61.0 | 97.0 | 0.64 |
| `sizes` | 61.0 | 102.5 | 0.60 |
| `squares` | 60.0 | 102.0 | 0.59 |
| `stride` | 115.0 | 192.0 | 0.59 |
| `calls` | 32.0 | 56.0 | 0.56 |
| `histogram` | 138.0 | 289.5 | 0.47 |
| `forward` | 35.0 | 81.0 | 0.43 |
| `affine` | 89.0 | 215.5 | 0.41 |
| `sum` | 113.5 | 289.0 | 0.39 |
| `append_value` | 73.0 | 185.5 | 0.39 |
| `decimal` | 70.0 | 222.0 | 0.32 |
| `mandelbrot` | 34.0 | 143.5 | 0.24 |
| `append` | 74.0 | 644.0 | 0.12 |

### Four losses on the WIRE-focused suite

| Case | WIRE µs | YJIT µs | Longer or isolated control |
| --- | ---: | ---: | --- |
| Observed string growth | 9 | 3 | At 8,192 appends WIRE wins, 37 vs 83 µs. |
| Linked objects | 39.5 | 20 | At 4,000 objects YJIT still wins, 99 vs 155 µs. |
| Array checkpoints | 168 | 94 | At 131,072 iterations YJIT still wins, 386 vs 625 µs. |
| Alternating field readers | 19 | 18 | A repeat tied at 18 µs. At 32,768 reads WIRE wins, 103 vs 138 µs. |

In a sustained linked-object profile, 77 of 169 samples include
`RbObjectSpace#track` and 61 include a guest collection. Collection
frequency can vary in shorter runs. For checkpoints, 418 of 424 samples
land in anonymous machine code below `RbWireCallCode#run`. The sampler
cannot resolve individual JIT instructions. An additional six paired
runs compared the original loop with an equivalent loop saving two
scalar locals every 256 iterations. Both returned 8,355,719. WIRE went
from 159.5 to 90 µs, while YJIT went from 94.5 to 104 µs. A separate
plain sum took 33 vs 77 µs. This supports testing scalar replacement
for nonescaping pairs. It does not isolate allocation time from changes
to the generated loop.

### Guest array copies

Long samples repeat each operation within the timed region. Values below
are normalized to one invocation. The guest uses its own sharing and
mutation machinery on top of Tungsten arrays.

| Operation | Repeats | WIRE µs | YJIT µs |
| --- | ---: | ---: | ---: |
| Duplicate and consume | 32 | 2.58 | 8.48 |
| Keep 64 siblings and reduce | 32 | 4.00 | 5.08 |
| Return the siblings | 32 | 2.92 | 4.64 |
| Write 8 of 64 siblings | 16 | 14.06 | 5.97 |
| Write all 64 siblings | 8 | 55.06 | 50.25 |

The sparse-write gap is 2.40×. The compiled path constructed private
copies for every updated row. At 21 samples the bounded sparse-write
profile is too short for a reliable percentage breakdown. For very short
runs, 32 retained copies of a 4,096-element array took 11 vs 2.5 µs.
The repeated cases amortize entry, compilation, and timer overhead
differently. The longer read-only win does not generalize to every use
of `dup`.

#### Memory

Each cell reports peak resident memory in MiB from a fresh process.
The 256-invocation column includes the early calls. Long sparse invokes
16 batches per invocation.

| Case | WIRE 8 | WIRE 64 | WIRE 256 | YJIT 256 |
| --- | ---: | ---: | ---: | ---: |
| Rescue | 26.2 | 126.4 | 469.9 | 19.0 |
| Long sparse | 29.0 | 108.0 | 377.9 | 27.6 |
| Trees | 18.3 | 64.5 | 223.0 | 19.2 |
| Orders | 18.0 | 58.1 | 196.3 | 19.0 |
| Words | 17.1 | 52.3 | 172.6 | 18.6 |
| Long retain | 18.3 | 25.8 | 48.5 | 20.6 |

Investigate the lifetime of host allocations alongside guest allocations
before relying on these timings for long-running processes. Tungsten
host collection defaults to off. Guest GC settings are separate from
the host collector. Peak RSS cannot distinguish live objects, unused
allocator space and objects waiting to be reclaimed.

### Measurement details

- Apple Silicon, macOS 27.0.1, clang 23.1.7, native Tungsten Ruby 4.0.9
  built with `--release` against a working snapshot based on
  `6fc4612c2`. Both compiler stages emitted identical LLVM IR. The
  isolated build used a wrapper supplying missing declarations for
  `dispatch_apply_f` and `w_rt_bigint_compare_mag` when needed.
  CRuby 4.0.10 ran with `--yjit --disable-zjit`.
- The measured WIRE runner used `TUNGSTEN_RUBY_WIRE=stats` and the
  adaptive threshold. The default VM control used `0`. A separate
  release with `--frame-pointers` supplied 7,215 main thread samples
  across 21 workloads. Sampling was separate from paired timing.
- A compiler from an earlier host snapshot omitted the `@reads` slot
  first assigned in an `elsif` arm. That runner repeatedly compiled
  the copy loop and missed all 569 enclosing entries. The working
  compiler already included nested field discovery. Its class has
  15 slots and the same case compiled once, entered 569 times and had
  zero misses. Only the current build contributes to the tables.
- The general set uses COMMON and EXTRA from `bench_suite.rb`, in
  `bench_runtime.rb` source order. Six process pairs alternate which
  engine runs first. Both execute 121 checked invocations per job.
  Use the median of calls 101–121 within each process, the median paired
  ratio across runs, then the geometric mean across cases. First-16
  totals include compilation within those invocations and exclude
  process startup. The separate VM comparisons use four pairs, 16
  measured calls after five warmups for Tungsten and 100 for YJIT.
- The focused suite retains the earlier protocol. For each of six
  pairs, WIRE uses calls 6–20 and YJIT has 100 warmups first. The 35
  block and storage cases use eight pairs of 15 samples after three
  WIRE or 100 YJIT warmups. The five long copy cases have a fresh
  process per workload and three WIRE or five YJIT warmups. Durations
  of just a few microseconds are sensitive to timer resolution.
- All cases validate their answers. In total, 93,624 paired timings
  cover the general suite, targeted workloads, repeats, and controls.
  This is a macOS microbenchmark comparison. Linux, full RubySpec,
  and application throughput were outside the measurement set.

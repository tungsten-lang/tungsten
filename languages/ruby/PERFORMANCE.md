# Ruby runtime benchmarks

The [latest WIRE benchmark](WIRE.md#guarded-nested-method-calls)
measures nested method calls, delegation and writes through helper methods.
The [branch benchmark](WIRE.md#branch-aware-method-inlining)
measures conditional helpers, shared tails, early returns and field writes.
The [dynamic call benchmark](WIRE.md#dynamic-field-access-and-short-batches)
measures changing receivers, field updates and short counted batches.
The [cold compilation benchmark](WIRE.md#cold-compilation-and-callbacks)
measures first compilation, warmup policy and callback overhead.
The [object and string benchmark](WIRE.md#object-and-string-loops-against-yjit)
compares construction and string operations against YJIT, including
cases with escaping objects, changing inputs and observed mutations.
The [native primitives benchmark](WIRE.md#native-objects-and-strings-benchmark)
measures construction, string helpers and callback frequency.
The [earlier adaptive WIRE benchmark](WIRE.md#adaptive-compilation-benchmark)
compares cold and warm loops, native array allocation and cached calls.
The [WIRE benchmark history](WIRE.md) covers numeric loops, array and hash
access, instance variables and method inlining. The [allocation and call
workloads](bench_wire_calls.rb) compare callbacks on every iteration with
callbacks every 256 iterations. The same release runs RubySpec with WIRE
off and on. The [short-call driver](bench_wire_entry.rb)
compares full and partial compilation, including callers with branches,
multiple loops, early returns, valued breaks and non-numeric locals.
The [hash updates](bench_wire_hash.rb) measure calls from Ruby
blocks. Each comparison includes the preceding WIRE release, the current
VM, CRuby and YJIT.

See the [cross-runtime comparison](BENCHMARKS.md) for results after
integer specialization, including startup, peak memory and JIT warmup.

Measured on 14 December 2026 on an Apple M3 Max with macOS 27.0.1.
Each pair of Tungsten runners used the same compiler, Clang 23.1.7
and `--release`. Timings exclude process startup, loading the benchmark
file and warmup. Lower times are faster.

## Integer operations and fused instructions

The baseline includes the bytecode and parsing changes in the next
section. The machine was heavily loaded. Compare the columns within
this table. Each entry is the median of seven process medians, with
three checked warmups and thirteen timed samples per process. The
runners alternated order. Times are process CPU milliseconds. Memory
is median peak resident size, including startup and warmup.

| Workload | Before (ms) | After (ms) | Speedup | Before (MiB) | After (MiB) |
|---|---:|---:|---:|---:|---:|
| calls | 2.780 | 2.821 | 0.99× | 11.4 | 11.3 |
| fib | 25.674 | 25.991 | 0.99× | 11.1 | 11.1 |
| forward | 4.382 | 4.402 | 1.00× | 11.3 | 11.2 |
| locals | 10.251 | 10.060 | 1.02× | 20.9 | 20.8 |
| backtrace | 7.417 | 7.088 | 1.05× | 36.6 | 36.7 |
| caller | 9.512 | 9.324 | 1.02× | 44.5 | 44.4 |
| transform | 1.900 | 1.985 | 0.96× | 14.7 | 14.6 |
| sum | 8.400 | 6.469 | 1.30× | 11.1 | 11.0 |
| histogram | 3.617 | 3.535 | 1.02× | 11.9 | 11.8 |
| append | 2.365 | 2.166 | 1.09× | 12.8 | 12.8 |
| append_value | 2.515 | 2.331 | 1.08× | 12.8 | 12.7 |
| index | 2.449 | 2.325 | 1.05× | 11.3 | 11.3 |
| sizes | 3.773 | 3.642 | 1.04× | 11.1 | 11.1 |
| parse | 3.309 | 3.255 | 1.02× | 11.1 | 11.1 |
| decimal | 2.298 | 2.143 | 1.07× | 11.1 | 11.0 |
| fields | 0.597 | 0.555 | 1.08× | 11.1 | 11.0 |
| stride | 5.026 | 3.346 | 1.50× | 11.1 | 11.1 |
| affine | 7.972 | 6.310 | 1.26× | 11.1 | 11.0 |
| squares | 3.490 | 2.459 | 1.42× | 11.1 | 11.0 |
| masks | 84.514 | 0.891 | 94.85× | 11.1 | 11.0 |

All four new workloads and **sum** improved in every pair. Peak
resident memory changed by at most 0.1 MiB at the precision shown.
**transform** was 4.5% slower by median, with a faster result in
three of seven pairs. **fib** was 1.2% slower and **calls** was 1.5%
slower, although **calls** improved in six individual pairs.

In a follow-up with seven more runs per build, **transform** went
from 2.002 to 1.878 ms, **fib** from 25.743 to 25.615 ms and **calls**
from 2.911 to 2.680 ms. The slowdowns did not repeat. A separate
trial fused addition with method return. It improved **fib** by 3.3%
over the optimized build but had slightly higher medians on seven of
the other eight workloads, so it is excluded from the implementation.

- **masks** combines a register XOR, a literal AND and a literal OR
  10,000 times. They previously went through full Ruby dispatch.
  Builtin integers now take a direct path. A call that changes
  `Integer` invalidates the guard before the next instruction.
- **stride** advances by three through an inclusive bound. The
  compiler pairs an immediate addition with the following `<` or
  `<=` test of the updated register. That takes one dispatch per
  iteration. **sum** also adds the counter to a running total, so
  it now takes two dispatches per iteration.
- **affine** accumulates `i * 3 + 7` 100,000 times. **squares**
  accumulates `i * i` 50,000 times. A paired multiply and add still
  computes the exact intermediate product. The Ruby implementation
  explicitly requests promoting integer arithmetic on the Tungsten
  interpreter as well.

The compiler keeps both instructions in the stream. Loop entry and
`next` can still jump directly to the test. If an operator calls Ruby,
the next instruction runs separately and sees any changed methods.
Polling for signals or task switches also keeps the dispatches separate.
Resumable producer bytecode keeps the original instructions.

On **masks**, the generic method dispatcher accounted for 294 of
1,639 leaf samples before the change and 49 of 1,675 after. Symbol
comparisons fell from 200 to 8 samples. The large speedup applies to
this particular mix of bitwise operations. On **sum** the VM loop
still accounted for about 92% of samples, including instruction
execution. Attribution is approximate when the linker merges symbols.

The four new probes are opt-in. Run them together with a release build.

```sh
build/tungsten-ruby languages/ruby/bench_runtime.rb --cpu 13 3 stride affine squares masks
```

## Bytecode dispatch and integer conversion

The baseline includes the array, hash and string changes in the next
section. The table shows the median of seven process medians for each
runner. Each process checked three warmups and thirteen timed samples.
Runner order alternated and workload order rotated. Times are process
CPU milliseconds. Peak resident memory includes startup and warmup.

| Workload | Before (ms) | After (ms) | Speedup | Before (MiB) | After (MiB) |
|---|---:|---:|---:|---:|---:|
| calls | 1.587 | 1.354 | 1.17× | 11.0 | 11.0 |
| fib | 13.023 | 12.474 | 1.04× | 10.8 | 10.9 |
| forward | 2.195 | 2.023 | 1.09× | 11.0 | 11.0 |
| locals | 5.734 | 4.927 | 1.16× | 20.6 | 20.6 |
| backtrace | 3.186 | 3.213 | 0.99× | 36.4 | 36.5 |
| caller | 4.089 | 4.060 | 1.01× | 44.2 | 44.3 |
| transform | 0.961 | 0.898 | 1.07× | 14.3 | 14.3 |
| sum | 6.914 | 4.239 | 1.63× | 10.8 | 10.8 |
| histogram | 1.823 | 1.687 | 1.08× | 11.5 | 11.6 |
| append | 1.292 | 1.106 | 1.17× | 12.3 | 12.5 |
| append_value | 1.417 | 1.159 | 1.22× | 12.4 | 12.5 |
| index | 1.366 | 1.190 | 1.15× | 10.9 | 11.0 |
| sizes | 1.979 | 1.917 | 1.03× | 10.8 | 10.8 |
| parse | 6.831 | 1.620 | 4.22× | 10.8 | 10.8 |
| decimal | 12.168 | 1.041 | 11.69× | 10.8 | 10.8 |
| fields | 6.323 | 0.269 | 23.51× | 11.0 | 10.8 |

Thirteen workloads improved in all seven pairs, including **fib** and
all three parsing workloads. These are microbenchmarks of the Ruby VM.

- **sum** adds 200,000 integers. Its steady-state loop executes three
  instructions instead of six. Two redundant register copies disappeared
  and a comparison now branches straight back to the body. A pre-test
  loop jumps to the test once on entry. `next` still goes to the test.
- The VM fetches each opcode and its three operands from adjacent
  64-bit words. The compiler reuses a local register when evaluating
  the next operand cannot modify the local. In `x + (x = 7)` it keeps
  a copy of the original `x`.
- **parse** converts 12,000 short fields from an array. **decimal**
  converts the same signed ten-digit string with a suffix 10,000
  times, without indexing an array. **fields** converts 1,500 strings
  with a decimal prefix, separators, a suffix or long runs of leading
  zeros. The last workload often took the old parser's fallback path.
  Both `String#to_i` and `Integer()` now accumulate digits directly
  from the bytes in one pass, promoting to large integers as needed.
  Only the strict conversion requires the whole input to be valid.

The two backtrace measurements moved by less than 1% in opposite
directions. A separate 15-pair check with 31 timed samples per process
reversed both directions. **backtrace** took 3.216 ms before and
3.204 ms after, while **caller** took 4.064 ms before and 4.086 ms
after. Neither showed a consistent change. Median peak memory stayed
within 0.2 MiB of the baseline across the main table.

The old decimal loop dispatched `byte_at` dynamically for every digit.
On **parse**, symbol comparisons fell from 508 of 1,385 leaf samples
to 3 of 1,642. On **fields** they fell from 639 of 1,605 to 12 of
1,625. The largest remaining cost on **sum** and **fib** was
`RbVM#run_frame`, with about 92% and 68% of optimized samples.
Those figures include the work each instruction performs. Linker
merging makes individual symbol counts approximate.

The two new probes are opt-in. To run them together on a release build,
use the following command.

```sh
build/tungsten-ruby languages/ruby/bench_runtime.rb --cpu 13 3 decimal fields
```

## Array and hash access, string operations and returns

This pass started from the register and backtrace changes below. The host
was busy. Compare columns within this table, since CPU speed varied
between runs. Each time is the median of seven process medians in
milliseconds of process CPU time. The runners alternated order. Each
process checked three warmups and thirteen timed samples. Memory is the
median peak resident set size from macOS `/usr/bin/time -l`, including
startup and warmup.

| Workload | Before (ms) | After (ms) | Speedup | Before (MiB) | After (MiB) |
|---|---:|---:|---:|---:|---:|
| calls | 1.830 | 1.801 | 1.02× | 11.0 | 10.9 |
| fib | 16.433 | 14.844 | 1.11× | 10.9 | 10.6 |
| forward | 2.576 | 2.535 | 1.02× | 11.0 | 10.8 |
| locals | 6.592 | 6.584 | 1.00× | 20.6 | 20.3 |
| backtrace | 3.980 | 3.640 | 1.09× | 36.8 | 36.3 |
| caller | 5.125 | 4.667 | 1.10× | 44.7 | 44.2 |
| transform | 1.127 | 1.106 | 1.02× | 14.3 | 14.2 |
| sum | 8.172 | 8.019 | 1.02× | 10.8 | 10.6 |
| histogram | 4.550 | 2.100 | 2.17× | 11.6 | 11.3 |
| append | 8.982 | 1.456 | 6.17× | 61.6 | 12.2 |
| append_value | 1.981 | 1.648 | 1.20× | 12.3 | 12.3 |
| index | 68.142 | 1.558 | 43.74× | 77.4 | 10.8 |
| sizes | 72.385 | 2.281 | 31.73× | 92.5 | 10.7 |
| parse | 96.986 | 8.103 | 11.97× | 84.6 | 10.7 |

The six workloads from **histogram** through **parse** improved in all
seven pairs. **fib** improved in six pairs. Changes around 1–2% were
small compared with the spread of individual runs. These are focused
microbenchmarks. Application speedups will depend on the mix of operations.

The largest costs came from repeated method lookup and temporary objects.

- **index** performs the same 10,000 updates as **histogram** on an
  array of 100 integers. A singleton class on an unrelated object used
  to disable the array fast path. The VM now checks the receiver and
  caches successful builtin lookups by class and method version. Array
  identity tables use the address bits to avoid boxing a tagged pointer
  as a large integer. Hash probes use typed bucket and entry arrays.
- **sizes** reads 12,000 lengths at one call site that sees arrays,
  hashes and strings. **parse** reads 12,000 decimal prefixes, including
  whitespace, a negative sign and a suffix. Both reuse the same dispatch
  checks. Their speedups include faster reads from the input array.
- **append** appends a two-byte literal 20,000 times. The builtin string
  writer can now consume the bytes directly. An override, an incompatible
  encoding or allocation tracing still gets a Ruby argument object.
  **append_value** supplies the same bytes from a method parameter.
- **fib** exercises an explicit early return. The compiler can return a
  local from its current register without moving it to a temporary.

In separate macOS CPU profiles, Tungsten's generic method dispatcher
accounted for 169 of 1,580 leaf samples on **append** before the change
and 18 of 1,602 afterward. On **histogram** the counts went from 233 of
1,641 to 37 of 1,602. Symbol comparisons still accounted for 581 of
1,580 samples on **parse**. The interpreter loop remained the largest
cost in **fib**. The linker merged some function addresses, so attribution
within that loop is approximate.

The four new probes are opt-in, so the default cross-runtime set is
unchanged. Repeat this command for each runner and workload.

```sh
/usr/bin/time -l build/tungsten-ruby languages/ruby/bench_runtime.rb --cpu 13 3 index
```

## Register frames and backtraces

These measurements use **process CPU time** in milliseconds. The host was
busy, so elapsed times varied widely when a process had to wait to run.
The earlier tables below use elapsed time.

| Workload | Before (ms) | After (ms) | Speedup | Before (MiB) | After (MiB) |
|---|---:|---:|---:|---:|---:|
| calls | 1.536 | 1.335 | 1.15× | 10.9 | 10.9 |
| fib | 14.031 | 11.441 | 1.23× | 10.7 | 10.6 |
| forward | 2.422 | 1.891 | 1.28× | 10.8 | 10.8 |
| locals | 5.378 | 4.836 | 1.11× | 20.5 | 20.4 |
| backtrace | 4.300 | 2.945 | 1.46× | 56.2 | 36.6 |
| caller | 5.803 | 3.766 | 1.54× | 74.7 | 44.6 |
| transform | 2.148 | 0.837 | 2.57× | 14.2 | 14.1 |
| sum | 5.942 | 5.923 | 1.00× | 10.6 | 10.7 |
| histogram | 3.298 | 3.305 | 1.00× | 11.4 | 11.3 |
| append | 6.645 | 6.620 | 1.00× | 61.4 | 61.4 |

Each workload ran in seven pairs of fresh processes with alternating
runner order. Each process ran three warmups and thirteen checked samples.
Times are the medians of the seven process medians. Memory is the median
peak resident set size measured by macOS `/usr/bin/time -l`, including
startup and warmup. The seven workloads that exercise frames or backtraces
improved in every pair. The other three stayed within 1% overall.

The VM reuses backtrace slots by depth and unwinds direct calls together
when control returns to the AST or a builtin. A compiled array iterator
reserves its registers once and resets the block's locals on each yield.
This helped **transform** the most. In the baseline Fibonacci profile,
array pushes and pops accounted for 141 of 1,644 leaf samples. Neither
function appeared among the leading symbols after the change.

Three additional workloads are available by name.

- **locals** calls a four-argument method 20,000 times, alternating
  between assigning three locals and reading them while uninitialized.
- **backtrace** collects 100 sets of 24 locations with `caller_locations`.
  The VM now reads metadata directly from compiled methods.
- **caller** requests the same depth as text. The VM formats the strings
  directly and avoids allocating intermediate location objects.

Run the frame comparison for each build with the following command,
changing the final argument to select a workload.

```sh
/usr/bin/time -l build/tungsten-ruby languages/ruby/bench_runtime.rb --cpu 13 3 backtrace
```

## Method dispatch and call frames

| Workload | Before (ms) | After (ms) | Speedup | Before (MiB) | After (MiB) |
|---|---:|---:|---:|---:|---:|
| calls | 7.947 | 1.503 | 5.29× | 23.5 | 10.6 |
| fib | 17.283 | 13.821 | 1.25× | 10.4 | 10.3 |
| sum | 6.167 | 5.845 | 1.06× | 10.3 | 10.4 |
| histogram | 3.257 | 3.255 | 1.00× | 10.9 | 11.0 |
| append | 6.488 | 6.552 | 0.99× | 54.9 | 54.8 |
| transform | 2.322 | 2.111 | 1.10× | 13.4 | 13.4 |
| forward | 18.749 | 2.410 | 7.78× | 107.3 | 10.5 |

The VM now caches fixed-arity Ruby methods at explicit and implicit call
sites. It copies arguments directly from caller registers and delays
building the caller's local environment until something needs it, such as
a debugger or a backtrace. The largest gains came from explicit calls and
forwarding. The small difference for append fell within run-to-run variation.

In separate two-second CPU profiles of **calls**, Tungsten's general
method dispatcher accounted for 239 of 1,650 leaf samples before the
change and 15 of 1,650 afterward. The linker combined some other symbols,
so the profiles cannot attribute all remaining time to individual methods.

Both runners used the same seven workloads. Each ran in a fresh process
per workload for three warmups and eleven timed iterations. The table
reports the median of five process medians, alternating runner order.
Memory is the median peak resident set size from macOS `/usr/bin/time -l`,
including startup and warmup.

## Earlier bytecode, hash and string optimizations

These measurements came from a separate run with a shorter warmup.
Compare the two runners within each table. Multiplying speedups across
the tables would combine different baselines.

| Workload | Before (ms) | After (ms) | Speedup | Before (MiB) | After (MiB) |
|---|---:|---:|---:|---:|---:|
| calls | 60.750 | 10.679 | 5.69× | 76.5 | 17.6 |
| fib | 133.149 | 23.657 | 5.63× | 10.0 | 10.1 |
| sum | 144.151 | 9.155 | 15.75× | 10.0 | 10.1 |
| histogram | 82.128 | 5.724 | 14.35× | 38.6 | 10.5 |
| append | 134.347 | 10.466 | 12.84× | 3727.9 | 35.5 |
| transform | 15.628 | 4.325 | 3.61× | 11.9 | 11.9 |

Each row ran in a fresh process for one warmup and seven timed iterations.
The table reports the median of three process medians for each runner.
The order of the two runners was reversed on the second pass.
Memory is the median peak resident set size of those three processes,
measured by macOS `/usr/bin/time -l`. It includes startup and warmup.

The CPU samples showed repeated dynamic method dispatch in the bytecode
loop. The interpreter now uses typed register access and shares the check
for redefined integer operations across instructions. Hash indexing and
string appends check for Ruby overrides before using the builtin operation.
Instance variable arithmetic updates can now stay in bytecode.

The append workload exposed a separate problem. Each append copied the
growing prefix. The VM now accumulates bytes in a growable buffer until a
reader needs a snapshot. In separate CPU profiles, memory copying
(`_platform_memmove`) went from 114 of 353 leaf samples to one of 1,524.

## Earlier seven-workload comparison

This comparison used the Tungsten build after the method dispatch changes
and before the register frame changes above.

| Engine | Calls | Fib | Sum | Hash | Append | Transform | Forward |
|---|---:|---:|---:|---:|---:|---:|---:|
| Tungsten Ruby | 1.507 | 14.779 | 6.032 | 3.479 | 6.697 | 2.296 | 2.399 |
| CRuby 4.0.10 | 0.268 | 2.891 | 3.809 | 0.508 | 0.869 | 0.752 | 0.492 |
| CRuby 4.0.10 + YJIT | 0.058 | 0.635 | 0.292 | 0.306 | 0.666 | 0.299 | 0.087 |
| CRuby 4.0.10 + ZJIT | 0.086 | 0.921 | 0.671 | 0.319 | 0.687 | 0.585 | 0.129 |
| CRuby 3.4.8 | 0.315 | 2.551 | 2.927 | 0.508 | 0.860 | 0.624 | 0.454 |
| JRuby 10.1.3.1 | 4.061 | 0.833 | 30.665 | 0.251 | 0.178 | 0.418 | 3.144 |
| TruffleRuby 33.0.1 native | 0.026 | 0.152 | 0.057 | 0.191 | 0.060 | 0.056 | 0.138 |
| TruffleRuby 33.0.1 JVM | 0.015 | 0.439 | 0.064 | 0.296 | 0.062 | 0.020 | 0.070 |
| mruby 4.0.0 | 0.521 | 5.022 | 4.525 | 0.636 | 1.048 | 3.115 | 0.732 |

Each configuration ran the same seven workloads in three fresh processes.
Each process ran 100 warmups and 21 timed iterations per workload.
The table reports the median of the three process medians. Engine order
varied across passes. Every iteration checked its result. The longer
warmup gives the JVM engines time to compile frequently used methods,
so the Tungsten times here can differ from the paired measurements.

- **Calls** performs 10,000 method calls that update an instance variable.
- **Fib** computes Fibonacci(24) by recursion.
- **Sum** adds the integers from 0 through 199,999 with a while loop.
- **Hash** updates 100 counters over 10,000 integer-keyed reads and writes.
- **Append** appends two bytes 20,000 times and checks the string length.
- **Transform** maps and filters 10,000 integers with Ruby blocks.
- **Forward** makes 10,000 two-argument calls, each of which calls a
  three-argument method and returns its result.

The CRuby rows without a JIT label ran with JITs disabled. The local
3.4.8 build did not support YJIT. [JRuby](https://www.jruby.org/download)
and TruffleRuby JVM ran on Oracle GraalVM 25.0.1. The stock mruby build
lacks `Process.clock_gettime`, so it used `Time.now`. The other engines
used the monotonic clock.

These are small CPU workloads on a shared machine. The three process
medians for TruffleRuby JVM on **forward** ranged from 0.005 to 0.087 ms.
Avoid interpreting small differences as a ranking. These measurements
do not predict application startup, Rails throughput or Linux performance.

## Reproduction

Build the runner from the checkout being measured. Run the comparison
driver with CRuby and supply each engine as a label and command. Paths
to the native and JVM TruffleRuby launchers may differ on your machine.

```sh
mkdir -p build
TUNGSTEN_BACKEND=clang bin/tungsten -o build/tungsten-ruby --release languages/ruby/cli.w

ruby languages/ruby/bench_compare.rb \
  'Tungsten=build/tungsten-ruby' \
  'CRuby=ruby --disable-yjit --disable-zjit' \
  'YJIT=ruby --yjit --disable-zjit' \
  'ZJIT=ruby --zjit --disable-yjit' \
  'JRuby=jruby' 'TruffleRuby=truffleruby' 'mruby=mruby'
```

`RUNS`, `SAMPLES` and `WARMUP` override the defaults of 3, 21 and 100.
The guest script also runs directly. For the dispatch comparison, run the
following with each runner and workload five times, alternating order.

```sh
/usr/bin/time -l build/tungsten-ruby languages/ruby/bench_runtime.rb 11 3 forward
```

Each output row contains the workload name, result and elapsed nanoseconds,
separated by tabs. The guest script accepts the sample count, warmup count
and an optional list of workload names.

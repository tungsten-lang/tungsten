# Running Ruby on Tungsten

This is a Ruby implementation written in Tungsten. The guest VM parses Ruby
source and runs bytecode with an AST fallback. It targets Ruby 4.0.9.
The native CLI has an opt-in [WIRE compiler for hot Ruby methods](WIRE.md).
Use trusted programs, libraries and test sources. The VM has access to
the host filesystem, processes and native code.

From the repository root, build a standalone runner and try it.

```sh
bin/tungsten -o build/tungsten-ruby languages/ruby/cli.w
build/tungsten-ruby -e 'puts [1, 2, 3].map { |n| n ** 2 }'
build/tungsten-ruby -I lib script.rb arg1
```

Tungsten code can also use `use core/ruby` and `Ruby.eval("1 + 2")`.
`bin/tungsten --ruby` selects the Ruby implementation of the Tungsten host.
It still takes a Tungsten source file as input.

## Runtime coverage

The native CLI supports more operating system features than the hosted
interpreters. Its POSIX bindings target 64-bit macOS and Linux. Process and
signal handling are incomplete. Guest processes can signal themselves and
children tracked by this VM. Group signals are limited to private sessions
led by the calling process or its parent. Kernel#syscall supports the six
process and credential queries for PID, parent PID, UID, GID, effective UID
and effective GID. On macOS and Linux, process title changes are limited
to the space in the original argv[0]. File descriptors
are local to the guest and mapped to native descriptors when spawning children.

Guest threads share the native scheduler. Only the running thread has a
native thread ID. Class#subclasses currently keeps strong references, so
unreachable classes may remain visible after garbage collection. GC and
ObjectSpace report guest allocations. Memory sizes are estimates and
finalizers currently run at VM exit. Coverage branch locations and
Ripper events also have partial implementations.

The library implementations under `languages/ruby/stdlib` run as Ruby code.
Some depend on native services or on the distribution libraries described
below.

- Streaming compression and gzip IO use the system libz. Digest objects
  currently buffer the message until the digest is computed.
- The OpenSSL subset uses libcrypto 3 for selected hashes, MACs, key
  derivation, RSA and X.509 operations. The SSL context exposes configuration
  only. TLS socket transport is missing. Key material is held in guest memory
  as DER. Use test keys only.
- The bundled BigDecimal gem supplies the higher-level math functions.
  Its arithmetic backend uses integer coefficients and decimal exponents
  in the guest. Some operations on widely separated exponents can consume
  substantial memory.
- Psych uses the distribution's Ruby visitors and a native event bridge
  to libyaml 0.2. It needs both libyaml and the distribution's
  `ext/psych/lib` directory on the guest load path.

## Native extensions

The native CLI loads trusted extensions compiled against the headers in
`languages/ruby/include`. Each library links `tungsten_ruby.c` for
calls back into its VM. There is no binary compatibility with CRuby
extensions. The headers implement part of Ruby's C API on 64-bit POSIX
hosts. They require a C compiler, and mkmf projects also need make.

```sh
export TUNGSTEN_RUBY_EXTDIR="$PWD/build/ruby-extensions"
ruby languages/ruby/build_extensions.rb "$TUNGSTEN_RUBY_EXTDIR"
build/tungsten-ruby -retc -e 'p Etc.nprocessors'
ruby languages/ruby/conformance.rb extensions
```

The extension check compiles a small library and tests exception cleanup,
callbacks, thread creation and pipe IO. Extension calls use scoped handles.
Register addresses of long-lived values with `rb_gc_register_address`.
Blocking functions passed to `rb_thread_call_without_gvl` run on a POSIX
worker. Only the scheduler thread may call back into the VM. The generic
IO unblock function temporarily uses SIGURG to interrupt the worker.

## Checking compatibility

Tungsten ran all 3,783 RubySpec files distributed with CRuby 4.0.9 in
isolated processes. Both ARM64 runs had zero failures, errors or tags.

| Platform | Files with examples | Empty files | Examples | Expectations |
| --- | ---: | ---: | ---: | ---: |
| Debian 13 Linux | 3,297 | 486 | 35,237 | 132,494 |
| macOS | 3,289 | 494 | 35,173 | 132,719 |

The Linux result comes from one complete run as an unprivileged user.
The macOS result combines a sandboxed run with a 389-file run that had
access to local sockets, process information and temporary file permissions.
All 190 files that failed in the sandbox passed in the second run. Each
file counts once. CRuby independently reported zero examples for the
same empty files on each platform, using 4.0.2 on Linux and 4.0.9 on macOS.

Run the engine smoke tests and the differential examples locally.

```sh
bin/tungsten languages/ruby/test_ruby.w
bin/tungsten run --interpret languages/ruby/test_ruby.w
bin/tungsten --ruby languages/ruby/test_ruby.w
ruby languages/ruby/conformance.rb differential
```

Each line of `regressions.txt` is one Ruby program. The controller compares
the inspected result on the invoking CRuby with a fresh Tungsten process in
each mode. The default mode permits bytecode and the AST mode uses the step
limit to force interpretation. `RUBY_TEST_TIMEOUT` sets the per-process limit
in seconds (default 10).

For upstream tests, point `CRUBY_SRC` at an unpacked CRuby source tree.
It defaults to `~/src/ruby-VERSION` using the controller's Ruby version.
Separate checkouts can set `RUBY_SPEC_DIR` and `MSPEC_DIR` to the roots of
ruby/spec and ruby/mspec. `CRUBY_DIR` overrides the bootstraptest directory.

For specs the controller adds the distribution's `lib/`, `ext/pty/lib`,
`ext/psych/lib` and Ruby sources from `gems/bundled_gems` after Tungsten's
own Ruby libraries on the guest load path. It extracts packaged Ruby files
to a temporary directory. Tungsten executes them directly. To supply the
same paths to a standalone runner or override discovery, set
`TUNGSTEN_RUBY_STDLIB` to a colon-separated list of directories.
The controller builds the bundled native extensions automatically.

Run the suite as an unprivileged user with permission to open local
sockets and spawn processes. On minimal Debian images, install `netbase`
for the service names in `/etc/services`. The Linux run used Clang 22
(`TUNGSTEN_BACKEND=clang`), a 128 MiB stack limit and the tables below.

```sh
export CRUBY_SRC="$HOME/src/ruby-4.0.9"
ruby languages/ruby/conformance.rb bootstrap test_attr.rb
ruby languages/ruby/conformance.rb spec core/hash core/array/zip_spec.rb
SPEC_REPORT=build/ruby-spec.tsv SPEC_JOBS=4 ruby languages/ruby/conformance.rb spec > build/ruby-spec.log 2>&1
```

The controller compiles the runner or copies an existing CLI executable
from `SPEC_RUNNER`. It passes `TUNGSTEN_RUBY_WIRE` to guest processes and
reports wall time and cumulative child CPU time for the spec run, excluding
runner and extension setup. It starts upstream MSpec on Tungsten
with `RUBY_EXE` pointing to that runner. The `--int-spec` option leaves
interrupt handling to the caller. `tungsten.mspec` supplies MSpec's two
implementation-specific integer bounds from the VM, maps the non-MRI
exception matcher to MSpec's exception check and puts compiled C fixtures
in the run's temporary directory. It does not filter tests.
Each batch uses its temporary working directory as HOME and TMPDIR. The
controller passes the executable path, locale, time zone and Tungsten table
settings to child processes. The defaults are one process per file, one
worker and a 90-second `SPEC_TIMEOUT`. A larger `SPEC_BATCH` shares a VM
between files and only reports results for the batch. Missing
summaries, incomplete file counts, timeouts, nonzero exits, failures and
errors fail the run. A run with no examples also fails.

Setting `SPEC_REPORT` requires one process per file and writes a tab-separated
report sorted by path. It records the exit status and whether MSpec printed
a summary alongside the example, expectation, failure, error and tag counts.
Count rows with `passed=1` and `examples>0` to exclude files with no
active examples. Some files contain only placeholders. Others depend on
platform, Ruby version, optional libraries or upstream quarantine guards.

To generate the Unicode and CJK tables locally, run these commands before
testing.

```sh
export BIT_HOME="$PWD/build" TUNGSTEN_OFFLINE=1
ruby scripts/fetch_unicode_data.rb "$BIT_HOME/unicode"
ruby scripts/gen_cjk_encodings.rb "$BIT_HOME/encodings" euc_jp
ruby scripts/gen_cjk_encodings.rb "$BIT_HOME/encodings" euc_jp_0212
ruby scripts/gen_cjk_encodings.rb "$BIT_HOME/encodings" cp932
ruby scripts/gen_cjk_encodings.rb "$BIT_HOME/encodings" big5
ruby scripts/gen_cjk_encodings.rb "$BIT_HOME/encodings" gb18030
ruby scripts/gen_cjk_encodings.rb "$BIT_HOME/encodings" cp949
```

## Performance

Set `TUNGSTEN_RUBY_WIRE=1` on a native release runner to compile eligible
methods according to observed loop trips and call frequency. The earliest
automatic compilation is on call three. The compiler handles numeric loops,
indexed arrays, integer hashes, numeric instance variables and small
helpers on guarded receivers. Hot callers can inline a helper's branches
and loops, including early returns, and unroll small constant loops.
If the rest of a caller needs bytecode, WIRE can compile separate loops
on different branches or in sequence. A loop can supply a value to an
assignment or a surrounding expression. The VM evaluates each selected
`break` or `return` expression with the updated locals, including
booleans, symbols and references to the original Ruby objects.
WIRE can allocate array literals directly and read their elements at
constant indices. Native helpers handle simple constructors and readers,
string literals, concatenation, appends, character and byte counts,
emptiness and decimal conversion. [Loop analysis](WIRE.md#removing-repeated-work-in-a-loop)
can replace intermediate objects with their fields and store one or
two fields inline on retained objects. It can batch repeated appends
even when the loop checks byte counts, character lengths or emptiness
between writes to the same string. The compiler uses observed callback
frequency and the work remaining in `Integer#times` to leave some short
loops in bytecode. An otherwise native loop can inline a single call to
one or two short integer helpers, even when a branch selects the receiver.
These helpers can use generated readers, read or update integer fields,
branch on comparisons and return early. They can also inline up to three
further levels of [guarded Ruby calls](WIRE.md#guarded-nested-method-calls)
on the same receiver or a delegate. These methods can use guarded
Integer primitives such as `abs` and `odd?`. A loop can cache up to
four versions for changing receiver pairs. WIRE can also buffer
short-lived array and hash literals and stage element lengths for
read-only loops. Hot numeric `while` loops can inline a yielded block
and write back its captured integers on return. WIRE can also compile
several `times` and `each` loops in one caller, inline short iterator
wrappers and [share array storage](WIRE.md#sharing-array-storage)
from the first copy of an eligible array. A read-only copy inside a
loop can avoid allocation. WIRE can allocate retained copies in
batches and compile a caller that produces, updates and reads them.
See the [YJIT comparison](WIRE.md#native-array-headers-and-copy-callers).
Recursion and unsupported operations keep the Ruby call path.
The [dynamic call benchmarks](WIRE.md#dynamic-field-access-and-short-batches)
measure the cost of dispatch and late compilation. Other dynamic calls
can use a two-target cache or run a stretch of bytecode inside the loop
and resume native execution.
These callbacks share the Ruby frame and preserve completed side effects
on a guard failure. Use `call_loops` and `callbacks` to measure that path.
Integer hash loops can read and update existing entries directly.
Warm direct calls can read the caller's argument slots.
Repeated [ordinary blocks](WIRE.md#block-invocation) can enter bytecode
without calling a compiled method. WIRE can compile conditional integer
transforms and reductions with several captured locals, including a nested
`yield` or `Proc#call` with a guarded target. Native iterators can also
append to an array, replace indexed elements or run `map!`. They publish
the writes only after all guards succeed.
For `Integer#times` reductions, WIRE can reuse an invariant integer
result if the callee is read-only and every intermediate sum fits. Use `TUNGSTEN_RUBY_WIRE=stats` to see native
returns, fallback, block compilation, index builds, lookup reuse and rollback.
The [WIRE benchmark](WIRE.md) covers fully compiled callers, conditional
entries, alternating loops, early exits, loop results, local writeback,
allocations, dynamic sends and a full RubySpec comparison.

The [cross-runtime comparison](BENCHMARKS.md) covers Tungsten, CRuby,
YJIT, ZJIT, JRuby, TruffleRuby and mruby. Use `bench_suite.rb` for the
full comparison including launch time and peak memory, or `bench_compare.rb`
for seven quick workloads. The [optimization history](PERFORMANCE.md)
tracks changes between Tungsten builds.

To measure integer hash insertion without including Ruby parsing, run
`bin/tungsten -o build/bench_hash --release languages/ruby/bench_hash.w`
and then `build/bench_hash`.

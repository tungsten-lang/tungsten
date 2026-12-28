# The Tungsten Programming Language

`/ˈtʌŋstən/ TUNG-stən;`

From the Swedish _tung sten_ — literally _heavy stone_. Tungsten is also element <small>__₇₄W__</small>. The shorthand <small>__W__</small> appears throughout: for file extensions `.w`; reserved identifiers `W_`; and in tool names like <small>_`wit`_</small> and <small>_`wake`_</small>.

Tungsten Carbide, <small>__WC__</small>, is a bit harder than Ruby.

Built for scientists, mathematicians, and anyone who thinks in code.

## Installation

**One-line install** (macOS or Linux):

```bash
curl -fsSL https://tungsten-lang.org/install | sh
```

This builds the latest release, or the `main` branch while there is no release.
Options go after `sh -s --`: `--version 2026.07.04` for one release, `--main`
for the development branch, `--prebuilt` to download a release package and
check it against the release's `SHA256SUMS` instead of building.

or, build from source:

```bash
git clone https://github.com/tungsten-lang/tungsten

cd tungsten

bin/tungsten bootstrap
```

Run your first program:

```bash
bin/tungsten -e '<< 1 + 1'          # => 2

echo '<< "hello world"' > hello.w
bin/tungsten hello.w                # => hello world
```

then, see some next steps:

```bash
bin/tungsten start
```

_Are you an agent?_

```bash
bin/tungsten start --agent
```

## Ecosystem

__Bit__ is Tungsten's package manager. Find, install, and manage shared code.

See [tungsten-lang.org][home] for more information.

[home]:     https://www.tungsten-lang.org


## Getting Started

New to Tungsten? Read the [Getting Started](doc/getting-started/) guide.

**Currency and percentages**

```tungsten
price = $499.99

<< price - 15%           # => ≈$424.99
<< price - 15% + 8.25%   # => ≈$460.05

<< $3.50 - 25¢           # =>  $3.25
<< 20% - 15%             # =>  5%
```

**Units of measurement**

```tungsten
c = 299_792_458 m/s
m = 1 kg

<< e = m·c²              # => ≈8.988×10¹⁶ J

<< 3 ft + 12 in          # => 4 ft
<< 10 ft * 10 ft         # => 100 ft²
<< 1 cm * 1 cm * 1 cm    # => 1 cm³

<< 2 m + 2 lbs           # => error: dimension mismatch
```

**Unit conversion with pipe** (or `»`)

```tungsten
c = 299_792_458 m/s

<< 1 acre | sqft         # => 43560 sqft
<< 6 ft + 2 in | cm(2)   # => 187.96 cm

# (2) rounds to 2 decimal places
<< 5 kg + 3 kg | lb(2)   # => 17.64 lb

# light travels this far in one nanosecond
<< c * 1 ns | cm(2)      # => 29.98 cm

# a mass of one gram contains this much energy
<< 1 g · c²  | J         # => 89875517873681.764 J

# string interpolation with inline conversion
<< "Light travels [c * 1 s | km] in one second"   # => Light travels 299792.458 km in one second
<< "A marathon is [42195 m | mi(1)]"              # => A marathon is 26.2 mi
```

**Classes without the noise**

```tungsten
+ Point
  -> new(@x, @y, @z) ro

  -> distance/1
    dx = x - x'
    dy = y - y'
    dz = z - z'

    (dx.sq + dy.sq + dz.sq).sqrt

  # or, if you prefer
  -> distance/1
    √(Δx² + Δy² + Δz²)

<< Point(3, 4, 0).distance(Point(0, 0, 0))   # => 5
```

## Language Comparison

Tungsten is an object-oriented language that reads like the pseudocode in your notebook. Token efficient, for humans and LLMs alike.


<small>

| Feature         | Tungsten                 | Python                         | Ruby                            |
| --------------- | ------------------------ | ------------------------------ | ------------------------------- |
| Output          | `<< x`                   | `print(x)`                     | `puts x`                        |
| Class           | `+ Point`                | `class Point:`                 | `class Point ... end`           |
| Method          | `-> distance/1`          | `def distance(self, other):`   | `def distance(other) ... end`   |
| Map             | `list/sq`                | `[x ** 2 for x in list]`       | `list.map { it ** 2 }`          |
| Swap            | `a <> b`                 | `a, b = b, a`                  | `a, b = b, a`                   |
| Interpolation   | `"[name]"`               | `f"{name}"`                    | `"#{name}"`                     |
| Block ending    | (dedent)                 | (dedent)                       | `end`                           |

</small>

## Usage

**Prerequisites:** `git`, `clang`, `LLVM`, `make` and `libzstd` headers, plus `lld` on Linux (macOS links with the system linker; `lld` is needed there only to build Linux binaries). LLVM/Clang 22 or newer is recommended and is used automatically when installed (`clang-N` on `PATH` or Homebrew's `llvm`).

To check your toolchain:

```
bin/tungsten doctor
```

On a fresh clone, build the compiler with:

```
bin/tungsten bootstrap
```

Run a Tungsten program:

```
bin/tungsten FILE.w
```

When you want an explicit mode:

<small>

| Flag                           | What it does                                                   |
| ------------------------------ | -------------------------------------------------------------- |
| `-e EXPRESSION`                | Evaluate an expression                                         |
| `-o OUT FILE.w`                | Compile `FILE.w` to a native binary named `OUT`                |
| `-c`, `--check`                | Syntax-check only; prints `200 OK`                             |
| `console`                      | Interactive REPL (Read-Evaluate-Print-Loop)                    |
| `--ast`                        | Skip execution and print the AST                               |
| `--ll`                         | Skip execution and print the LLVM IR                           |

</small>

**Developer options**
<small>

| Flag       | What it does                                                                 |
| ---------- | ---------------------------------------------------------------------------- |
| `--ruby`   | Ruby tree-walking interpreter, or Ruby stage-1 bootstrap for `build`.        |
| `--spinel` | Spinel stage-0 bootstrap for `build` (experimental; mutually exclusive with `--ruby`). |

Ruby is **not** required for normal use; it is needed for the `--ruby` developer option.

</small>


**Build profiles and targets** (`build`, `bootstrap`, and `-o` native builds):

<small>

| Flag              | What it does |
| ----------------- | ------------ |
| *(default)*        | Optimized `-O3` native-archive build with development checks, symbols, and source metadata; no whole-program LTO. |
| `--release`       | Release profile: `-O3`, full LTO, no development safety checks, and reduced runtime metadata. Defaults to `--no-debug`. |
| `--pgo`           | With `build`/`bootstrap`, train and profile-optimize the compiler. A target artifact must match the builder's OS and architecture so its profile is exact. |
| `--dev`           | Fast edit/test profile: `-O0` application and runtime code with development checks; mutually exclusive with `--release`. |
| `--debug`         | Include debug symbols, safety checks, and full runtime/source-location metadata. Overrides the release profile's no-debug default. |
| `--no-debug`      | Omit debug symbols and development checks. |
| `--cpu CPU`       | Optimize for a CPU or ISA group. `v1`, `v2`, `v3`, `v4`, and `native` are shorthand for the corresponding x86-64 group/native host; LLVM names such as `apple-m5` and `neoverse-v2` are also accepted. |
| `--native`        | Compatibility shorthand for `--cpu native`. Local builds use the configured CPU, or native when none is configured. |
| `--target TRIPLE` | Generate code for another target triple. Combine with `--cpu` to mean “runs on this target, optimized for this CPU variant.” A cross target without `--cpu` uses clang's target baseline. |
| `--portable`      | On `build`/`bootstrap`, emit both documented release binaries: x86-64-v2 and x86-64-v3 under `build/releases/<triple>/<cpu>/`. |
| `--fast`          | Enable fast, non-IEEE floating-point transformations. |
| `--lto`           | Whole-program LTO on a non-release compile. `--release` already includes it. |
| `--no-lto`        | Skip link-time optimization for a direct compile: `--release --no-lto` links the cached native runtime archive (faster link, larger binary). |
| `--strict`        | With `build`/`bootstrap`, fail when stage 1 and stage 2 emit different LLVM IR instead of warning. Implied by `CI`, `--install`, `--pgo`, `--target`, and `--portable`. |

</small>

CPU and optimization profile are independent. For example:

```bash
bin/tungsten build --release --cpu apple-m5
bin/tungsten build --release --target x86_64-unknown-linux-gnu --cpu v3
bin/tungsten build --portable
```

`bin/tungsten release [VERSION]` runs the root `rake` gate, creates and pushes
an annotated version tag, and lets GitHub build and attest the PGO-trained
native release matrix. ARM64 uses each target's portable baseline; x86_64
ships both v2 and v3 packages on macOS and Linux. Use `--dry-run` to validate
without tagging.

Every `--target` or `--portable` artifact is written to
`build/releases/<triple>/<cpu>/` as `tungsten-compiler` plus
`compiler-images/tungsten-{repl,metal}` (the REPL/interpreter and `@gpu`
compilers, built for the same target and CPU). A release package carries all
three; a stage 1 / stage 2 mismatch fails such a build instead of warning.

Tungsten's documented x86-64 release set is:

| Artifact | Minimum ISA | Representative minimum CPUs |
| -------- | ----------- | ---------------------------- |
| `x86-64-v2` | <small>SSE3, SSSE3, SSE4.1/4.2, POPCNT, CMPXCHG16B, LAHF/SAHF</small> | Intel Nehalem (2008) or AMD Bulldozer (2011) and newer |
| `x86-64-v3` | <small>v2 plus AVX/AVX2, BMI1/2, F16C, FMA, LZCNT, MOVBE, OSXSAVE</small> | Intel Haswell (2013) or AMD Excavator/Zen-class CPUs and newer |

The ISA feature group—not the marketing name—is authoritative, especially in virtual machines where the hypervisor may hide features.

Local defaults live in `~/.tungsten/config`:

```toml
[build]
cpu = apple-m5
cc = clang
```

For Homebrew LLVM, run `brew --prefix llvm` and set `cc` to that prefix
followed by `/bin/clang`; Tungsten does not assume a Homebrew install root.


> **_On Windows?_** Tungsten targets macOS and Linux
> Use [WSL2](doc/WSL2.md) for a full Linux environment, then follow the Linux steps.

### Managing memory in long-running native programs

Use `-DTUNGSTEN_MANAGED_HEAP` when repeated calls build temporary trees,
graphs or closures that escape local lifetime analysis. The compiler
starts automatic tracing before top-level code. For example, this runs
the native regression with retained aliases, a cycle and a saved closure.

```sh
bin/tungsten compile spec/compiler/managed_heap_spec.w --release -DTUNGSTEN_MANAGED_HEAP --out /tmp/managed
/tmp/managed managed
```

The profile sets a 512 KiB young threshold and a 1 MiB old threshold.
After a major collection the next old threshold is the larger of twice
the surviving old bytes and the configured floor. Assigning
`GC.old_threshold` sets both the current trigger and the floor. These
are collection triggers. Allocator capacity, nursery buffers, conservative
roots and asynchronous sweeping all affect actual process memory.
Retaining more answers also keeps their data live. The background
sweeper has one pending batch slot. When it fills, a collector waits
for the worker to take that batch before handing off another one.
This bounds the queue and can add latency when the sweeper falls behind.

Empty lookup tables are released during collection in either mode.
For a bound on retained allocator space, run the managed binary with
`TUNGSTEN_GC_MAPPED=1`. The native runtime reads this once at collector
initialization. It covers GC work buffers, ordinary managed value arrays,
closures, capture cells and block-return frames. Raw and foreign storage,
typed arrays, strings and hashes still use their usual allocators.
The option alone does not enable collection.

Small allocations share 64 KiB slabs. The last release unmaps a slab.
Large requests own a multiple of 64 KiB. This can cost time and address
space when only a few slots in each slab remain occupied. A failed
mapping or unmapping terminates the program. The default is the platform
allocator.

In `GC.stat`, `:radix_bytes` measures requested lookup storage. The counts
are `:radix_entries`, `:radix_leaves` and `:radix_directories`. An unflushed
nursery entry is not yet indexed. With `:mapped_allocator` enabled,
`:mapped_bytes` is the allocator's reserved span, bounded by
`:mapped_payload_bytes` plus 65,615 bytes per outstanding `:mapped_blocks`
entry. `:mapped_peak_bytes` records the high water mark and
`:mapped_allocations` and `:mapped_releases` count mappings and unmaps.
The allocator and index are sampled separately. Mapped storage already
includes the index. Neither measure is a process memory limit.

#### Finding memory bugs

Two switches check the runtime's own memory handling. Any compiled program
reads them when it starts, so nothing has to be rebuilt.

`TUNGSTEN_GC_GUARD=1` puts a 32-byte guard zone after every block the runtime
allocates and fills blocks when they are released. Guard zones are checked when
a block is released, when a collection starts and at exit. Released blocks are
held back for a while, so that a late write to one is noticed too. Damage stops
the program with a report: the block's address, size and kind, the damaged
bytes, and the call stacks that allocated and released it. It works with the
collector on or off. Expect a program to run several times slower. Memory
mapped directly (slabs, goroutine stacks, `TUNGSTEN_GC_MAPPED` buffers, which it
turns off) has no guard zones. Cinder's executables have no local symbols;
compile with `TUNGSTEN_BACKEND=clang` for function names in the stacks.

`TUNGSTEN_GC_STRESS=N` collects on every Nth allocation, a minor and a full
collection in turn, so that an object missed by a root or a write barrier is
gone right away instead of rarely. It needs a program that enables the
collector: one that calls `GC.enable`, or any program compiled with
`-DTUNGSTEN_MANAGED_HEAP`. A collection of a small heap takes about 0.1 ms, so
choose N to suit the program.

```sh
TUNGSTEN_BACKEND=clang bin/tungsten -o /tmp/app -DTUNGSTEN_MANAGED_HEAP app.w
TUNGSTEN_GC_GUARD=1 TUNGSTEN_GC_STRESS=100 /tmp/app
```

`scripts/test-gc-stress.sh` runs a set of specs this way. Set
`TUNGSTEN_MEMORY_LIMIT` when you run other programs like this: guard zones and
held-back blocks take memory too.

Ordinary builds still start with tracing off. Both modes can call
one-argument `each` and two-argument `each_with_index` blocks on native
arrays directly when automatic whole-program analysis verifies Core's
iterator methods.
The runtime tag check keeps custom iterators on normal dispatch.
Escaping lambdas keep their own capture storage.

### Environment Variables

| Variable              | Default                       | Description                                                                                                 |
| --------------------- | ----------------------------- | ----------------------------------------------------------------------------------------------------------- |
| `TUNGSTEN_FREE`       | 1                             | Compile-time free insertion for non-escaped heap values. Set `TUNGSTEN_FREE=0` to disable.                  |
| `TUNGSTEN_BUILD_JOBS` | CPU count, at most 8          | Parallel jobs when `tungsten build` compiles the stage-0 VM. `1` also builds the two compiler images one after the other, which keeps a build under 8 GB of memory. |
| `TUNGSTEN_CLANG_OPT`  | `-O3`                         | Optimization flags for clang. `--fast` defaults this to `-O3 -ffast-math`                                   |
| `TUNGSTEN_CPU`        | `native`                      | CPU name used when `--cpu` is absent; normally loaded from `[build] cpu` in `~/.tungsten/config`. |
| `TUNGSTEN_CC`         | newest LLVM clang ≥ 22, else `clang` | C/LLVM driver for the runtime and every link; normally loaded from `[build] cc` when configured. Unset, the first LLVM clang 22+ among `clang-N` on `PATH` (highest first), Homebrew's `llvm` and `llvm@N` is used (`bin/commands/toolchain.sh cc` prints the choice). |
| `TUNGSTEN_ROOT`       | the launcher's checkout       | The toolchain a compile uses: its `core/` and `runtime/` both come from here (`bin/tungsten` sets it). Unset, `core/` is the source's nearest checkout. |
| `TUNGSTEN_LL_DIR`     | `$TMPDIR/tungsten`            | Scratch root for the LLVM IR of a compile. Unset, the IR is deleted after a successful link (kept as `<root>/<name>.ll` for `--emit-ll` or a failed link); set, every program's IR is kept there as `<name>.ll`. `--ll` writes it beside the source. |
| `TUNGSTEN_MARCH_ARGS` | derived from CPU              | Legacy low-level override for clang CPU flags. Prefer `--cpu` or `[build] cpu`. |
| `TUNGSTEN_CARRY_UNROLL` | 8                           | LLVM unroll count for `addcarry`/`subborrow` loops. Accepts 0 through 64; 0 disables the hint. |
| `TUNGSTEN_BACKTRACE`  | off                           | Set to `1` to include full C backtrace in error dumps (defaults to only Tungsten-level frames).             |
| `TUNGSTEN_MEMORY_LIMIT` | unset                       | Optional runtime memory ceiling for compiled programs: past it, the process exits with status 137. Suffix K/M/G/T (bare number: MiB); `off` disables the watchdog. By default, a process using 1 GiB or more exits when the system has under 5% of its memory left (on Linux, free swap counts). |
| `TUNGSTEN_GC_GUARD`   | off                           | Set to `1` to check every heap block of a compiled program for writes past its end or after its release ([details](#finding-memory-bugs)). |
| `TUNGSTEN_GC_STRESS`  | off                           | `N` collects garbage on every Nth allocation while the collector is enabled ([details](#finding-memory-bugs)). |
| `TUNGSTEN_GC_MAPPED`  | off                           | Set to `1` to give the collector's buffers and value arrays their own mapped slabs ([details](#managing-memory-in-long-running-native-programs)). |

## Contributing

1. [Fork the Tungsten repo](https://github.com/tungsten-lang/tungsten/fork)
2. `git checkout -b new-feature`
3. `git commit -am 'Add some feature'`
4. `git push origin new-feature`
5. Create a new Pull Request

Read the [contributing guide](https://github.com/tungsten-lang/tungsten/blob/master/doc/CONTRIBUTING.md) for details.

## Feedback

Issues, questions, or suggestions? Open an issue on GitHub.

## License

Tungsten is licensed under your choice of:

* [Apache License](https://www.apache.org/licenses/LICENSE-2.0), Version 2.0, with the [LLVM Exception](https://spdx.org/licenses/LLVM-exception.html)
* [MIT License](https://opensource.org/licenses/MIT)

In [SPDX](https://spdx.dev) terms:

> `MIT OR Apache-2.0 WITH LLVM-exception`

> The LLVM Exception waives the Apache attribution requirements (Sections 4(a),
> 4(b), 4(d)) for runtime-library code that the compiler embeds into your compiled
> binaries, so programs built with Tungsten carry no attribution obligation for
> the embedded runtime.

## Contribution

Unless you explicitly state otherwise, any contribution intentionally submitted
for inclusion in Tungsten by you, as defined in the Apache license, shall be
dual licensed as above, without any additional terms or conditions.

If you do state otherwise, your contribution will likely be rejected.

## Author

Tungsten is designed and implemented by Erik Peterson.

Feed your LLMs: [The Book of Uncertain Light](https://uncertainlight.com)

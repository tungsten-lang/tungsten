# Carnage and Tungsten on Apple M3 Max

29 December 2026 · arm64 macOS 27.3.1 · 16 CPU cores · 64 GiB

**[Follow-up measurements and implementation](RESULTS.md)** compare the original
and updated compiler on the same machine. The numbers below describe the
original checkout before these changes.

[Stefan Penner’s Carnage](https://github.com/stefanpenner/carnage/tree/19b585d58047d238d7ab10b63c84f36bcf780094)
accelerates Rust checks and tests. Its [author credits Blood’s per-definition isolation](https://github.com/stefanpenner/carnage/blob/19b585d58047d238d7ab10b63c84f36bcf780094/README.md#why-i-built-this).
GitHub records it as an independent repository. Its [first commit](https://github.com/stefanpenner/carnage/commit/e047d3cbe0050d49437fcf29ec75ed95432ae0e5)
adds a Rust benchmark workspace. Blood appears later as a comparison. I found no evidence
of a Blood fork in that history or in [anomalyco/blood’s public forks](https://github.com/anomalyco/blood/forks).
Carnage has no separate language or release code generator.

## Native test sessions

The [resident harness](resident.rb) checks a fresh expected answer on
each edit. The [120-edit series](resident-memory.tsv) and its
[protocol log](resident-memory.txt) show one runner throughout. Every
edit replaced one object and ran four checks. The compiler renewed after
edit 29. Edit 30 kept the runner and replaced one object again.

The [stable comparison](resident.tsv) and [nightly comparison](resident-night.tsv)
include large scheduling stalls. Read the individual samples alongside
the medians. The [cold starts](resident-cold.tsv) and
[release kernels](resident-release.tsv) measure separate workloads.
The [focused checks](session-validation.txt) record the build used for
these runs. Files under `before-renewal-fix/` document the earlier
failure and are excluded from the current results.

On macOS arm64 with Cinder, run the stress check from the repository root
with `ruby benchmarks/carnage/resident.rb --stress`. The full comparison
also requires the preceding compiler in `BASELINE` and the Carnage setup
below.

## Time from edit to feedback

**For this three-crate edit, running Carnage tests directly saved the most time.**
On stable Rust, Carnage returned in 51 ms, Cargo in 541 ms and compiled Tungsten in
669 ms. Running a check first consumed most of Carnage’s advantage.

| Warm workflow | Carnage (ms) | Cargo (ms) | Tungsten (ms) | Rust toolchain |
|---|---:|---:|---:|---|
| Check unchanged code | 3.80 | 22.67 | 95.94 | Stable |
| Check after an edit | 49.52 | 166.15 | 101.94 | Stable |
| Test after an edit | 51.04 | 540.66 | 668.78 | Stable |
| Check then test | 583.08 | 748.43 | 859.81 | Stable |
| Check unchanged code | 65.24 | 26.00 | 103.99 | Nightly |
| Check after an edit | 74.59 | 195.00 | 110.24 | Nightly |
| Test after an edit | 75.05 | 548.54 | 765.86 | Nightly |
| Check then test | 693.93 | 746.86 | 812.73 | Nightly |

The [stable run](stable.tsv) and the [nightly run](nightly.tsv) each include
a fresh Tungsten measurement with the same release compiler. Compare tools
within a row. The machine had other work running and no CPU pinning. One-minute
load averages ranged from about 12 to 21 over these runs. The samples include
outliers. Small differences and results on this tiny fixture may not carry
over to a large project.

Each entry is median wall time across nine runs.
The clock includes process startup, output capture and exit. The
`daemon` rows in the raw files are Carnage’s internal timers, shown separately
from the CLI. Two warm-ups precede each series. The harness rotates tool order
and uses a fresh constant for every edit, with source writes outside the timer.
It excludes initial builds and daemon startup.

[feedback.rb](feedback.rb) generates independent copies of a three-crate Rust workspace
and an equivalent chain of three Tungsten files. A one-line edit changes the offset
in `adjust(x) = 3*x + offset` in the lowest layer. Two callers in other crates consume
the result. The check covers the library sources. The test path also reads a new
expected answer from a file outside the workspace on every edit. This catches
a stale binary even if all commands exit successfully. The edit deliberately
qualifies for [Carnage’s body-only check](https://github.com/stefanpenner/carnage/blob/19b585d58047d238d7ab10b63c84f36bcf780094/crates/carnage/src/gate.rs#L225-L246).
Changes to signatures, generic functions, constants and async functions can
require a broader check. These timings do not cover those edits.

* **Check.** Stock Cargo checks all three crates. Carnage reports both downstream
  crates skipped. Stable launches rustc for the edited crate. The optional driver
  keeps nightly rustc resident. Tungsten loads and lowers the program with
  `bin/tungsten --release -c report.w`.
* **Test directly.** After one full baseline, Carnage reports `daemon-hot-patch`,
  runs all three affected tests and skips the independent fourth. Stock `cargo test`
  runs four tests across three crates with doctests disabled. Tungsten runs all four
  assertions in one native program via `bin/tungsten --release test.w`. Rust uses
  the ordinary Cargo check/test profiles expected by Carnage. These numbers measure
  developer workflows with different amounts of work and different build profiles.
* **Check then test.** Sum of the two CLI times after the same edit. Carnage’s
  [check invalidates the test baseline](https://github.com/stefanpenner/carnage/blob/19b585d58047d238d7ab10b63c84f36bcf780094/crates/carnage/src/daemon.rs#L1319-L1322).
  Its next test reported `fallback-full-test` and ran all four tests in every sample.
  Direct test timing would substantially understate this workflow.
* **Negative controls.** A wrong answer caused all three affected hot tests to fail.
  Cargo and Tungsten also failed. All three tools rejected a two-argument call to
  a one-argument function. These probes are untimed.

### Why the nightly driver looks faster inside the daemon

The nightly check took 5.01 ms inside the daemon but 74.59 ms at the CLI.
The client [checks driver compatibility after each request](https://github.com/stefanpenner/carnage/blob/19b585d58047d238d7ab10b63c84f36bcf780094/crates/carnage/src/main.rs#L16-L22)
by [launching the driver and rustc with `--version`](https://github.com/stefanpenner/carnage/blob/19b585d58047d238d7ab10b63c84f36bcf780094/crates/carnage/src/driver_client.rs#L202-L235).
Timing just those two processes gave 62.10 ms. That accounts for much of
the gap, though the control ran separately. With no driver installed the
client skips these probes. The daemon reported peak RSS of 7.81 MiB on stable
and 7.72 MiB on nightly, excluding the separate driver and rustc.

The [controls](controls.tsv) also include a lighter Tungsten route for the same
assertions. `bin/tungsten run --release --interpret test.w` took 99.06 ms after
an edit and detected the deliberately wrong score. It executes the program
without a separate type check or native code generation.

## Native build and runtime

[release.py](release.py) builds [the Rust program](kernels.rs) and
[the Tungsten program](kernels.w) separately. Each binary implements all three kernels.
All times below are median milliseconds. The first row measures compilation and linking.
The remaining rows time the resulting executables directly, including startup,
allocation, computation and output.

| Work | Rust | Tungsten Cinder | Tungsten Clang | Cinder strict math | Checked answer |
|---|---:|---:|---:|---:|---:|
| Build all kernels | 1,552.47 | 510.65 | 570.38 | 532.57 | Sieve(100) = 25 |
| Collatz steps, 1 through 1,500,000 | 180.77 | 147.23 | 173.65 | 148.46 | 203,419,330 |
| Primes below 30,000,000, byte sieve | 75.50 | 70.66 | 76.09 | 71.44 | 1,857,859 |
| 40,000 dot products of length 4,096 | 130.49 | 45.28 | 45.27 | 123.66 | 2,753,260,568,736 |

The dot product is a special case. Both arrays contain integer-valued doubles and
one element changes before each pass. All products and partial sums are exact.
[Cinder checks for exact groups on arm64](../../bits/tungsten-cinder/lib/ll_a64_loops.w#L1299)
and [Tungsten’s LLVM path has a similar optimization](../../compiler/lib/lowering/control_flow.w#L552).
Disassembly showed packed additions in Cinder and a serial addition chain in Rust.
`--strict-math` disables [Cinder’s dot matcher](../../bits/tungsten-cinder/lib/ll_a64_loops.w#L397)
and closed most of the gap. Ordinary fractional data may give different results.

[Raw release samples](release.tsv) include median peak RSS measured by `wait4`.
For the sieve this was 30.33 MiB in Rust, 31.08 MiB in Cinder and 31.05 MiB in Clang.
The other two programs peaked at 1.69–1.77 MiB in Rust and about 2.4 MiB in Tungsten.
Compiler rows report the OS resource record for the launched process, with no
attempt to sum concurrent child memory.

One warm-up per tool precedes five measured builds and nine runs per workload.
The order rotates each round. Rust uses `rustc --edition=2024 -Copt-level=3
-Ctarget-cpu=native -Clto=thin -Ccodegen-units=1`. Tungsten uses
`--release --native` with explicit `--cinder` or `--clang`. The release driver
[selects ThinLTO](../../compiler/lib/driver/link.w#L227). The harness disables
Tungsten’s incremental binary reuse with `TUNGSTEN_INCREMENTAL=0`. Runtime
archives and compiler infrastructure are warm. These are single-program rebuilds
with prebuilt tools. The harness checks each timed program’s stdout against Python
references using memoized Collatz tails, an odd-only sieve and an integer formula
for the changing dot products.

## What to try in Tungsten

1. **Cache successful checks first.** [`check_one`](../../compiler/lib/driver/pipeline.w#L827)
   calls the loader, WIRE lowering and GPU preflight on every invocation. An
   unchanged check cost nearly as much as an edit. Reuse the existing
   [manifest validation approach](../../compiler/lib/driver/pipeline.w#L488)
   with a check-specific record keyed by compiler, target, flags, resolution
   context and dependency contents. Replay diagnostics. Test invalidation on a
   transitive edit, a changed import resolution and a failed previous check.
2. **Keep test state separate from check state.** Track changes since the last
   successful test even if a check has already consumed the edit. Use WIRE call
   edges to select affected specs first. Compare selected results against the
   full fixture, including a newly failing transitive test, before allowing skips.
   Fall back for unknown dynamic dispatch, class reopening or changed global effects.
3. **Limit body reuse to explicit, stable signatures.** Start with typed
   top-level methods like this fixture. Guard against changes to inferred return
   types, overload sets, layouts and ownership. [Whole-program lowering](../../doc/design/incremental-lowering.md)
   can change a caller even when a source signature looks identical. Measure the
   entire client request before considering native patching. The current
   [`--hot` REPL](../../compiler/lib/repl.w#L1928) recompiles the live definitions.

## Reproduction

Run from the Tungsten root at `ffddf62de2e8ad506a40fe36cddc9237281f491a`.
The checkout used Tungsten 2026.07.04 with a verified release stage 2, Homebrew
Clang 23.1.8, Ruby 4.1.0 and Python 3.15.3. Carnage 0.1.0 was built from the
locked sources in `~/code/languages/Carnage` using Rust and Cargo 1.100.0
(`0ef1bc386` and `3acc79c0c`, LLVM 23.1.5, `aarch64-apple-darwin`).
The stable run had no `carnage-driver` installed. Check the reported mode if
a driver is already on your PATH.

```sh
src="$HOME/code/languages/Carnage"
out="$PWD/build/carnage"
git -C "$src" rev-parse HEAD  # 19b585d58047d238d7ab10b63c84f36bcf780094
bin/tungsten build --release --strict --no-bits
cargo build --locked --release -p carnage --bin carnage \
  --manifest-path "$src/Cargo.toml" --target-dir "$out/tool"
ruby benchmarks/carnage/feedback.rb > "$out/stable.tsv"
python3 benchmarks/carnage/release.py > "$out/release.tsv"
```

The optional driver depends on private Rust APIs. The unmodified driver failed
to build with `nightly-2026-12-29` (1.103.0-nightly, `543beefeb`), including missing
`ty::GenericArgsRef` and `rustc_driver::run_compiler`. The following dated toolchain
built the driver and reported `driver_ready=true`. Both the driver and the Rust
fixtures use 1.99.0-nightly (`3659db0d3`, Cargo `2f0e7011e`). The CLI stays the
same release binary as above.

```sh
(
  export RUSTUP_HOME="$out/rustup"
  rustup toolchain install nightly-2026-07-06 --profile minimal --component rustc-dev --no-self-update
  export RUSTUP_TOOLCHAIN=nightly-2026-07-06
  lib="$(rustc --print sysroot)/lib"
  RUSTFLAGS="-L $lib -C link-arg=-Wl,-rpath,$lib" cargo build --release --locked \
    --manifest-path "$src/crates/carnage-driver/Cargo.toml" --target-dir "$out/driver"
  export CARNAGE_DRIVER_BIN="$out/driver/release/carnage-driver"
  ruby benchmarks/carnage/feedback.rb --controls > "$out/controls.tsv"
  ruby benchmarks/carnage/feedback.rb > "$out/nightly.tsv"
)
```

The feedback harness creates fresh temporary workspaces, isolates the compiler
caches and stops its daemon on exit. `VERBOSE=1` prints the JSON reports and
compiler diagnostics. In the diagnostic runs rustc warned about unavailable
Cargo jobserver descriptors on replay. The checks still reported the expected
modes and rejected the invalid call.

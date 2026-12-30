# Tungsten feedback after the Carnage comparison

29 December 2026 · Apple M3 Max · macOS 27.3.1 arm64 · 64 GiB

**The edited check is close to Carnage. The native edit-to-test loop still
has a large gap.** The updated compiler took 44.79 ms to check the edited
library, down from 96.18 ms, compared with 48.13 ms for stable Carnage.
Carnage retained a clear advantage on unchanged checks. In the original
test, Carnage reused a running Rust test process. Tungsten still generated
and linked a native executable for the changed file.

## Feedback after editing the bottom of a three-module chain

Median wall milliseconds across nine trials per cell on the same machine.
These are [client process measurements](comparison.tsv), including startup
and communication with Carnage. The baseline and updated compilers were run
in rotation along with stock Cargo and Carnage. This section uses Rust
1.100.0 and Carnage at `19b585d58`, without the optional driver.

### Original test with an external answer file

| Task | Before | After | After with `--affected` | Carnage | Cargo |
|---|---:|---:|---:|---:|---:|
| Check unchanged | 102.71 | 30.53 | — | 4.19 | 25.36 |
| Check edited library | 96.18 | 44.79 | — | 48.13 | 155.34 |
| Run tests directly | 657.24 | 595.30 | 521.34 | 49.95 | 471.06 |
| Check then test | 783.68 | 665.32 | 575.01 | 555.71 | 662.66 |

All four Tungsten assertions ran. External input can change under identical
source code, so `--affected` correctly refused to skip any tests. That path
uses a temporary binary instead of publishing an ordinary binary cache entry.
Its faster edited time here cannot be attributed to selection. The direct
interpreted test went from 94.66 to 38.02 ms, with all four assertions and
the expected output verified. Interpretation avoids native code generation
and linking, so it should be compared as a distinct developer workflow.
The interpreted check-then-test workflow went from 201.19 to 88.79 ms.
Carnage hot-patched three tests when invoked directly. After a check it
reported a full fallback and ran four, consistent with the
[original investigation](README.md#time-from-edit-to-feedback).
With no source edit, ordinary execution reused a complete binary in 32.96 ms.
The unsupported `--affected` path still compiled and ran the whole file in
427.79 ms. Prefer the ordinary command for programs with external input.

### Independent arithmetic assertions

This second program uses the same definitions, with constant guards over
the differences between results at 7 and 6. It exercises selection without
changing the assertions or depending on a second file. The independent fourth
guard checks an unrelated method. After the first successful run, the WIRE
walk selected guards 1, 2 and 3 after every offset edit. Changing the multiplier
instead made all three dependent checks incorrect. Both test systems reported
a failure. A nonzero exit on the first failed Tungsten assertion stops the
program, so the count is the number selected, not the number reached on failure.

| Task | Before | After | After with `--affected` | Carnage | Cargo |
|---|---:|---:|---:|---:|---:|
| Run tests directly | 204.74 | 144.10 | 171.78 | 50.49 | 478.09 |
| Check then test | 300.66 | 192.73 | 226.24 | 538.00 | 649.92 |

**Selection worked but cost more than the assertion it skipped.** The
direct selected run was 19% slower than the updated full native run. It
still lowered every method, verified the complete graph and linked a
temporary binary. After a check Tungsten still selected three tests, while
Carnage fell back to four. The ordinary Tungsten run was fastest among
the native Tungsten variants for that edit. With no source changes, the
selector returned with zero of four guards in 29.76 ms versus 33.84 ms
for a normal cached run. A full interpreted run after an edit took 32.99 ms
and check then interpret took 79.57 ms.

The two workloads have different assertions and Core dependencies. Compare
columns within each table. Switching from the file-based tests to arithmetic
ones changes far more than the number of tests run.

### Optional nightly driver

The [paired driver run](night-paired.tsv) repeated the original external
answer file on the pinned `nightly-2026-07-06` Rust toolchain. Carnage reported
both the driver and the hot runner ready. It used `daemon-driver-targeted`
after edits and still fell back to the full test after a check.

| Task | Before | After | Carnage with driver | Cargo nightly |
|---|---:|---:|---:|---:|
| Check unchanged | 100.66 | 30.00 | 60.60 | 26.29 |
| Check edited library | 104.70 | 49.27 | 68.16 | 182.11 |
| Run tests directly | 673.11 | 606.28 | 66.58 | 498.20 |
| Check then test | 766.74 | 650.79 | 630.05 | 723.13 |

The [standalone version probes](night-controls.tsv) for the driver and
`rustc` together took 60.58 ms, close to the whole unchanged request.
That is consistent with the startup cost found in the original investigation.

### Measurement quality

Other jobs were active on this machine. The reported stable run began with
a one-minute load average of 29.40 and ended at 34.27. The largest individual
warm sample was 895 ms. Two earlier attempts had process pauses lasting
several minutes. The [first attempt](interrupted/comparison.tsv) and
[second attempt](interrupted-repeat/comparison.tsv) are preserved in full,
as are the original [body](interrupted/bodies.tsv) and
[startup](interrupted/diagnostics.tsv) series. The tables use complete repeat
series with all nine observations retained. The last paired run used
`caffeinate -i` during measurement. Treat small differences as noise.

The [validation record](validation.txt) contains the first and last build
identity results. The [entry snapshot tests](../../scripts/test-entry-wire-cache.sh)
compare complete LLVM IR and symbol maps with independent clean compiles.
They change bodies, imports, signatures, CPUs and target triples, corrupt
the snapshot and verify an invalid call still produces the clean diagnostic.
The [feedback tests](../../scripts/test-feedback-cache.sh) cover same-time
content edits, shadowing, lockfile changes, unit registries, corrupt records,
mixed failure paths, repeated failures, dynamic calls and ordinary execution.

## What changed

* [Successful checks](../../compiler/lib/driver/feedback.w) reuse a checksummed result
  after revalidating [source bytes and import resolution](../../compiler/lib/loader.w).
  The key covers the executable, flags, toolchain, target, unit registry and compiler
  environment. A warm check still starts a new process. A miss still lowers the program.
  Separate [toolchain probes](../../compiler/lib/target.w) avoid repeating the LLVM
  version check and a confirmed conventional Homebrew prefix lookup on each launch.
  The driver still searches PATH for higher-priority candidates. Positive probes expire
  daily and require matching file metadata.
* [Affected tests](../../compiler/lib/lowering/affected.w) use direct calls in WIRE
  before inlining. Callers become dirty transitively. A changed declaration context
  resets selection. The selector validates all guards and functions before editing
  the entry control flow. Only a passing run or a proven empty selection advances
  its own record. Checks never update it. Ordinary runs always execute the full file.
  See the [example and eligibility rules](../../doc/design/compiler-performance-next.md#running-affected-tests).
* [Entry method reuse](../../compiler/lib/lowering/entry_cache.w) extends the existing
  Core and imported-library caches. It adapts the earlier
  `incremental-entry-wire-3bf192d6e` experiment and adds an instruction allowlist
  before storing a function.
  A stable, closed program needs at least 32 eligible top-level methods with explicit
  `i64` parameters and return values. The compiler registers definitions and recomputes
  inference first. It compares the ABI and analysis context, source positions, syntax
  and transitive dependencies. It restores raw function bodies before CFG, ownership,
  free insertion, inlining, hashing and emission. The small feedback fixture never
  crosses this threshold.

## Cold start and startup costs

Each [cold sample](cold.tsv) starts with a new project and empty project and
compiler caches. Carnage starts a new daemon. A first test has to build the
Tungsten runtime archive. File-system pages and installed toolchains can be
warm. These are nine independent first-command medians in milliseconds.

| Command | Tungsten before | Tungsten after | Carnage | Cargo |
|---|---:|---:|---:|---:|
| First check | 151.91 | 157.88 | 327.47 | 283.22 |
| First native test | 1,936.81 | 1,916.17 | 873.84 | 583.57 |

A separate [startup experiment](diagnostics.tsv) isolates the two sources of
check savings. The original CLI took 97.45 ms for an unchanged check and the
updated one took 33.48 ms. Disabling only the successful check shortcut on the
new build took 42.86 ms. Supplying the exact same Clang executable through
`TUNGSTEN_CC` brought the original to 31.99 ms and the new build to 17.18 ms.
Thus tool discovery accounts for much of the improvement and still costs
time. Invoking the updated compiler directly with automatic discovery took
17.89 ms. Removing discovery and removing the shell wrapper are separate
experiments.

The [profile](profile.txt) shows why the original test remains expensive.
A file read, conversion and printing pull in a Core graph of 2,874 functions.
The sample spent 207 ms in lowering including 41 ms loading Core. Cinder
reused 797 functions and built four, but its stage still took 136 ms.
This diagnostic process had extra wall time outside the measured phases.
Use the repeated timings above for total latency. Reducing Core graph
materialization and avoiding a new link on each native edit are larger
opportunities than skipping one cheap integer assertion.

## Reusing typed bodies

[bodies.rb](bodies.rb) generates a large entry program with an imported
arithmetic helper and independently calculates the sum of every function's
answer. The benchmark starts each process through the CLI with `--release -v`,
uses separate caches, warms the runtime first and rotates the three variants.
The first program build is a single observation. Each edit row summarizes
nine [measured trials](bodies.tsv) after one warmup pair. Lowering times come
from the compiler's phase timer, truncated to milliseconds.

| Methods and edit | Restored | Original wall ms | New, reuse off ms | New, reuse on ms | Lowering off → on ms |
|---|---:|---:|---:|---:|---:|
| 512, first build | 0 | 408.29 | 331.75 | 333.03 | 139 → 153 |
| 512, one body | 511 | 374.64 | 320.35 | 281.98 | 138 → 96 |
| 512, imported helper | 384 | 365.58 | 314.64 | 285.76 | 140 → 111 |
| 1,136, first build | 0 | 599.83 | 519.90 | 550.74 | 282 → 308 |
| 1,136, one body | 1,135 | 566.97 | 529.03 | 426.56 | 273 → 180 |
| 1,136, imported helper | 0 | 554.35 | 507.79 | 547.90 | 275 → 318 |

With the same updated compiler, enabling snapshots reduced wall time by
12% and 19% on one-body edits. The helper feeds every fourth method in the
smaller project and every method in the larger one. With no reusable caller,
the larger dependency edit cost **8% more**. Reading the graph and writing
a replacement are overhead on that path. A small dependency index could let
the compiler decide whether to load the graph before deserializing bodies.
Use `TUNGSTEN_ENTRY_WIRE_CACHE=0` to measure this tradeoff on other workloads.

## Native builds and execution

These [separate release measurements](native.tsv) time the toolchain build
and then the resulting executable processes. Carnage has no release code
generator. The Rust column is stock `rustc`. [release.py](release.py) uses
native CPU tuning, Rust optimization level 3, thin LTO and one codegen unit.
Tungsten uses `--release --native` with the stated backend, with incremental
binary reuse disabled. The build row covers the combined three-kernel
program with runtime artifacts warm. Each row has one warmup and nine
measured executions per variant. The harness checks all answers.

| Work (ms) | Rust | Cinder before | Cinder after | Clang before | Clang after | Cinder strict before | Cinder strict after |
|---|---:|---:|---:|---:|---:|---:|---:|
| Build | 1,433.97 | 501.66 | 443.75 | 562.83 | 506.22 | 497.30 | 445.31 |
| Collatz to 1,500,000 | 179.19 | 146.24 | 146.48 | 172.25 | 171.64 | 146.47 | 145.74 |
| Sieve to 30,000,000 | 87.22 | 78.50 | 77.50 | 79.97 | 78.45 | 80.47 | 76.55 |
| Dot, 40,000 passes | 128.58 | 44.65 | 44.88 | 44.46 | 44.61 | 121.82 | 120.99 |

The outputs were 203,419,330, 1,857,859 and 2,753,260,568,736 respectively.
Cinder's default execution medians moved by at most 1.3%. The strict-math
control matters because dot-vectorization policy accounts for much of the
Rust difference. See the [original kernel discussion](README.md). Median
sieve peak RSS was 30.34 MiB in Rust and 31.06 MiB in both Cinder builds.
Build memory is peak RSS of the timed child, not the sum across simultaneous
compiler subprocesses.

## How to reproduce

The [original comparison](README.md#reproduction) gives the locked Carnage build,
Rust toolchains and hardware details. [Validation output](validation.txt) identifies
both compilers, their build profiles and the tests. The original compiler, wrapper
and feature images were saved before editing this worktree. Their Core, runtime
sources and Cinder executable match the updated build. For a fresh run, point
`BASELINE` to a separate checkout of the original revision with a verified release
compiler, interpreter image and Cinder.
The bootstrap log labels a build with skipped bits as non-installable.
The compiler profile records `verified=1`, `release=1` and `debug=0`.

```sh
out="$PWD/build/carnage"
mkdir -p "$out"
git worktree add --detach "$out/original" ffddf62de2e8ad506a40fe36cddc9237281f491a
(cd "$out/original" && bin/tungsten build --release --strict --no-bits)
export BASELINE="$out/original/bin/tungsten"
bin/tungsten build --release --strict --no-bits
export CARNAGE="$out/tool/release/carnage"
ruby benchmarks/carnage/compare.rb > "$out/comparison.tsv"
ruby benchmarks/carnage/compare.rb --cold > "$out/cold.tsv"
ruby benchmarks/carnage/diagnostics.rb > "$out/diagnostics.tsv" 2> "$out/profile.txt"
ruby benchmarks/carnage/bodies.rb > "$out/bodies.tsv"
python3 benchmarks/carnage/release.py > "$out/native.tsv"
```

To repeat the optional driver control, follow the original nightly build
instructions, then run these in the same environment with `BASELINE` still set.

```sh
ruby benchmarks/carnage/compare.rb --oracle > "$out/night-paired.tsv"
ruby benchmarks/carnage/feedback.rb --controls > "$out/night-controls.tsv"
```

The [comparison harness](compare.rb) reuses the [original generator](feedback.rb).
Each warm series rotates tool order, discards two warmups and collects nine independent
process times. The timer includes process startup and output capture. Source edits happen
outside that timer. Check then test sums the two CLI requests for each edit before
taking the median. The ordinary and selected Tungsten cases use separate projects,
sharing the corresponding compiler's cache for common Core and runtime artifacts.
Rust uses the normal Cargo check and test profiles. All Tungsten invocations use
`--release`. The interpreter measures feedback only. The test programs self-check,
and the harness checks Carnage's JSON and the exit status of every process.
The warm file's `first_test`, `first_check` and `negative` rows are individual
setup and diagnostic observations. The separate cold run supplies first-command
medians. Negative controls also replace a valid call with the wrong number of
arguments and require both Tungsten versions, Cargo and Carnage to reject it.

For focused verification run the following from the updated checkout.

```sh
for name in feedback-cache entry-wire-cache host-cc-rule target-probe-cache \
            build-store incremental-core-cache library-wire-cache frontend-parse-cache
do
  bash "scripts/test-$name.sh" || exit 1
done
```

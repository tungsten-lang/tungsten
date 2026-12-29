# Array expression fusion — and what Numba/JAX are

## Numba

[Numba](https://numba.pydata.org/) is a **JIT compiler for Python**. You
decorate a function `@njit`; Numba compiles the Python bytecode to LLVM
machine code. Good for numeric loops without rewriting in C.

## JAX

[JAX](https://jax.readthedocs.io/) is a **NumPy-like API + autodiff +
XLA compiler**. You write array code; JAX traces it into a computation
graph, fuses ops, and runs on CPU/GPU/TPU. `jax.jit` is the key.

## What XLA fusion is

Without fusion, `sin(a*x + b) + c` over an array is four whole-array
ops — multiply, add, sin, add — each writing a full temporary to
memory: four allocations, four passes. XLA (JAX's compiler) traces the
expression into a graph, **fuses** the elementwise ops into one kernel
(one loop: read `x[i]`, compute the whole scalar chain, write `y[i]`),
and vectorizes it — including the `sin`, which it inlines as a SIMD
polynomial rather than calling libm per element.

## Fusion in Tungsten (shipped)

The lowering pass exists (`lowering/ops.w` `try_fuse_elementwise`).
An f64 elementwise expression tree —

```
y = (x .* a .+ b).sin() .+ c
```

— compiles to ONE raw loop: hoisted element pointers, then per element
`load double → fmul → fadd → call @sin → fadd → store double`. No
temporaries, no boxing (guarded by
`spec/compiler/elementwise_fusion_spec.w`). Kernel semantics are
preserved: lhs must be array-valued, rhs arrays must match the lhs size
(same raise), and scalars broadcast. f32 arrays use the same fused path;
single bare DOT ops keep the already-vectorized runtime kernels.

Fixed-width integer trees over i8/u8/i16/u16/i32/u32/i64/u64 are fused
as well, including arithmetic, bitwise, and shift operators. Computation
uses raw i64 values, but every tree node narrows back to its lhs dtype before
the parent consumes it. That detail preserves the wrapping and sign-extension
that separate runtime kernels would have observed. Division keeps Tungsten's
zero-divisor result, and shifts mask the count to make the native target's
register-shift behavior explicit instead of exposing LLVM poison. Packed
i4/u4 and mixed float/integer trees still use the runtime path.

On macOS the loop is then vectorized by LLVM with
`-fveclib=Darwin_libsystem_m` — the scalar `@sin` becomes libsystem_m's
2-lane NEON `_simd_sin_d2`. (This needed `memory(none)` on the libm
declares; a call that may write memory only gets scalarized inside the
vector loop.)

## Automatic backend selection (shipped)

Each fused site also outlines its loop body into a worker
(`__w_fuse_worker_N(blk, lo, hi)`) and gates on the runtime array size
(`w_fused_should_mt` / `w_fused_parallel_run` in runtime.c). Workers are
kept in the runtime's persistent arithmetic pool; the caller computes one
static range while parked workers compute the others. Nested fused dispatch
stays inline and an occupied pool falls back locally, so parallel callers do
not deadlock or serialize behind a global queue.

The compiler passes a one-bit work class because the measured crossovers are
different for bandwidth-bound arithmetic and libm-heavy trees:

| tree | single core | 4 threads | 8 threads |
|---|---:|---:|---:|
| arithmetic | < 8k | 8k – 2M | ≥ 2M |
| libm-heavy | < 4k | 4k – 128k | ≥ 128k |

These are conservative M5 Max persistent-pool crossovers from matched i64
arithmetic and f64 sin-chain sweeps. Env overrides:
`TUNGSTEN_FUSED_MT_MIN`, `TUNGSTEN_FUSED_HEAVY_MT_MIN`,
`TUNGSTEN_FUSED_T8_MIN`, `TUNGSTEN_FUSED_HEAVY_T8_MIN`, and
`TUNGSTEN_FUSED_THREADS` (≤1 disables threading). The general threshold
overrides also set the heavy threshold unless its dedicated override is
present. Results are bit-identical across tiers — threads compute disjoint
ranges of the same typed loop.

Fusion also covers f32 (and mixed f32/f64) trees with kernel-exact
dtype semantics: a DOT op inherits its lhs dtype, and the array
math.h-backed methods (sin/cos/sqrt/exp/log/tan) promote to f64 output (`array_map_f64` allocates f64
regardless of input).

**Output-buffer reuse — the big allocation lever.** A fused expression
normally allocates a fresh result array per execution. For an ordinary local
reassignment, the compiler now consumes the old allocation automatically when
its lexical-scope analysis proves a fresh array seed, pure fused updates, and
no alias, capture, argument, store, return, or unknown use. Scalar indexing,
`size`, and `length` reads are allowed. A range subscript creates a shared
view, so it prevents automatic reuse of the parent. Fused expressions can
still read overlapping slices and write a fresh result. The runtime checks
ownership, element width and outstanding views before reusing a buffer.
The reused output may also be an input to the expression, so
that path deliberately omits fresh-output noalias metadata.

`## reuse` remains the explicit user-assertion contract for cases the static
proof cannot establish, and gives the site a persistent output buffer just as
`f64[n] ## reuse` does. If a slice still shares that buffer, the next execution
allocates a fresh one. Other aliases remain the caller's responsibility.
In `runtime_overheads.w`, 11 alternating single-thread
pairs on an M5 Max measured ordinary reassignment before/after automatic reuse:

| n | fresh allocation | automatic reuse | speedup |
|---:|-----------------:|----------------:|--------:|
| 32k | 16.8 us | 9.3 us | 1.80x |
| 128k | 70.5 us | 39.8 us | 1.77x |
| 1M | 514.4 us | 299.3 us | 1.72x |

The explicit form remains useful for long-lived sites and measured on the
2-input f32 chain, CPU ladder, ms/iter — 1.3–4× at every size:

| n | fresh out | `## reuse` |
|---|-----------|------------|
| 4M | 1.25 | **0.3** |
| 16M | 4.5 | **1.4** |
| 64M | 8.8 | **4.6** |
| 256M | 24.3 | **17.3** |
| 500M | 45.3 | **32** |

The **GPU tier** is on by default for arithmetic-only f32 trees with
**fresh outputs** in the measured range of **2M–32M elements**.
Set `TUNGSTEN_FUSED_GPU=0` to disable it, or adjust the range with
`TUNGSTEN_FUSED_GPU_MIN` and `TUNGSTEN_FUSED_GPU_MAX`.

Metal can wrap a view without copying when both the address of its first
element and its byte length are page-aligned. The cache key includes the
array identity, that address and the byte length. For unaligned views,
Metal copies only the elements in the view.

Inputs may overlap each other. An exact in-place update or a stable output
normally stays on the CPU. If the output overlaps **any** input at a different
offset, Metal writes a temporary buffer and copies it back after the kernel
finishes. This also applies when another input matches the output exactly.

With cached input buffers and fresh outputs, Metal measured about twice
as fast as the CPU (0.75 vs 1.25 ms at 4M, 2.1 vs 4.5 ms at 16M). Outside
that range the CPU takes over. Dispatch latency dominates for small arrays,
and wiring the pages of a fresh multi-GB output dominates for large ones.

The trees where the GPU wins ~30× (sin at 10M: 0.45 ms vs 23.6 ms)
remain CPU-side, blocked by the f64-promotion semantics above (MSL has
no double). Unlocking that is a language decision: either `.sin()` on
f32 arrays returns f32 (breaking change to kernel semantics), or an
explicit opt-in surface (`@offload`-style) licenses f32 transcendental
math on the GPU.

## Installing Numba and JAX

Both are optional — `fusion_baselines.py` skips any backend it can't
import. Bare `pip install` fails on Homebrew/system Pythons
(PEP 668 "externally-managed-environment"), so install into a venv at
the repo root — `run.sh` uses `.venv/bin/python3` automatically when
it exists:

```bash
# from the repo root, with uv (fast):
uv venv .venv
uv pip install numba jax            # CPU-only JAX; enough for jax.jit

# or with stock Python:
python3 -m venv .venv
.venv/bin/pip install numba jax
```

Notes:

- Numba needs a NumPy version it supports; if `pip` reports a conflict,
  let it downgrade NumPy or pin per Numba's error message.
- On Apple Silicon there is an experimental Metal backend
  (`pip install jax-metal`), but the benchmark only needs the default
  CPU wheel.

## Benchmarks

`benchmarks/fusion/` compares:

| Impl | Notes |
|------|--------|
| `tungsten_fused` | array expression, fused to one SIMD loop — JAX single-core peer |
| `tungsten_threads` | typed loop over NT=8 `Thread.new` slices — XLA-parallelism peer |
| `tungsten_gpu` | `@gpu fn` Metal kernel, f32 (MSL has no double), sync per dispatch |
| `tungsten_gpu_batch` | same kernel, all iterations in one command buffer |
| `tungsten_typed` | hand-written loop over `f64[]` buffers — the Numba peer |
| `tungsten_boxed` | growable boxed array via `push` — shows boxing cost |
| `integer_fusion_bench.w` | fused i64 chain versus the equivalent hand-written raw loop |
| Python list loops | baseline |
| NumPy ufuncs | vectorized C |
| Numba `@njit` | LLVM JIT |
| JAX `jit` | XLA (float64 forced — its float32 default is a different problem) |

Run: `benchmarks/fusion/run.sh` (the GPU block is darwin-only and
skips gracefully without Metal).

For the integer-only A/B, build `integer_fusion_bench.w` with the compiler
revision under test and run it with `TUNGSTEN_FUSED_THREADS=1`. On an Apple M5
Max (macOS 26.6.1, Apple clang 21, `--release`), three same-source samples at
200k elements measured a 0.40 ms median before integer fusion and 0.11 ms
after, a 3.6x speedup; the hand-written raw loop also measured 0.11 ms. The
checksum and the separate fused-versus-unfused parity spec are outside the
timed region.

Representative numbers (M-series, avg ms/iter). `fused` is the plain
array expression — auto-selection picks its backend:

| n | fused (auto) | threads (8, manual) | gpu | gpu_batch | typed | numba | numpy | jax |
|---|--------------|---------------------|-----|-----------|-------|-------|-------|-----|
| 200k | 0.20 | 0.16–0.18 | 0.26–0.30 | 0.02–0.08 | 0.40–0.46 | 0.39–0.45 | 0.44–0.47 | 0.15 |
| 1M   | 0.60 | 0.49      | 0.19 (f32) | —        | 1.6–2.2   | —     | —     | —   |
| 20M  | —    | 7.3       | 0.7–0.85  | —         | —         | —     | —     | 10.6 |

How to read it:

- Single core is sin-throughput-bound and Tungsten sits at
  numba/numpy parity. JAX's edge at 200k is **multithreading, not
  better per-core code**: its dumped HLO shows the same fused loop
  over the same `<2 x double>` NEON width (`llvm.sin.v2f64`, peer of
  our `_simd_sin_d2`) but split across 5 threads
  (`outer_dimension_partitions=[5]`; 8.4s user / 3.2s wall).
- `tungsten_threads` — 8 `Thread.new` slices over the same typed
  loop — matches JAX at 200k (0.14 vs 0.15) and beats it 1.4× at 20M
  (7.3 vs 10.6), even spawning fresh pthreads every iteration.
- The GPU kernel is latency-bound at 200k (~0.25 ms/dispatch
  round-trip; batching amortizes it away) and bandwidth-bound at 20M
  (~0.8 ms ≈ 160 MB over ~200 GB/s), where it is ~10× the 8-thread
  CPU and ~13× JAX. f32 only — MSL has no f64 — so its sums differ
  from the f64 rows below display precision.
- The compiler's fusion pass (`compiler/lib/lowering/fusion.w`) also
  supports parallel fused loops (`w_parallel_for` past 100k elements)
  and `@gpu` offload for fused elementwise expressions.

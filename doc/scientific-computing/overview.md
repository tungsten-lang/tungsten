# Scientific computing

Flat under `core/` (no `core/sci/` namespace):

| Module | Role |
|--------|------|
| `tensor.w` | multi-D dense — **CPU** `Tensor.zeros([m,n])` + Metal path |
| `tensor/decomposition.w` | [CP-ALS and Tucker HOSVD/HOOI](tensor-decomposition.md), dense CPU f32/f64 |
| `linalg.w` | dense LA (nested lists) + BLAS |
| `sparse.w` | **SparseMatrix** canonical CSR/COO; operators, iterative solves, diagnostics, Apple Sparse Solvers |
| `fft.w` | pure radix-2 DFT |
| `signal.w` | finite convolution/correlation + windowed periodogram/Welch spectra |
| `special.w` / `stats.w` | special functions + compatibility distribution helpers |
| `statistics.w` + `statistics/` | mergeable weighted/multivariate estimation; diagnosed OLS/WLS inference |
| `probability.w` | checked laws, multivariate probability, Monte Carlo inference, and stochastic processes |
| `solve.w` / `optimization.w` / `interpolate.w` | ODE / deterministic small dense optimization / interpolation (`optim.w`: legacy v0 surface) |
| [Optional tungsten-julia bit](../../bits/tungsten-julia/README.md) | JuMP and HiGHS for linear and mixed-integer models, SciML for adaptive ODEs and stochastic systems |
| `calculus.w` | Taylor/differential AD, numerical gradients/Jacobians, Simpson and breakpoint GK15 quadrature |
| `autodiff.w` | Dual JVP and Tape/TapeValue VJP; calculus facades |
| `physics.w` | measurements/GLS, gas laws, Euler systems, Cartesian finite volume, diagnostics |
| `blas.w` | Accelerate BLAS1/2/3 + vDSP |
| `mlx.w` | MLX GPU opt-in: GEMM + elementwise + reduce + softmax + FFT + RNG |
| `plot.w` / `plot/` | declarative 2-D scenes, sampling, realized model-check groups, data/JSON; terminal fallbacks |
| `animation.w` / `animation/` | deterministic keyframes, HOP timelines, temporal assertions, 2-D camera, frame descriptions |
| `latex.w` | safe, composable LaTeX source for values, equations, tables, and publication profiles |
| `io.w` | SciIO — CSV/FITS/Zarr/MAT/**TH5** (not full HDF5); no system lib deps |
| `cuda.w` | CUDA host surface |

**Tensor** = language multi-D type. **WTensor** = C struct header (like WArray).
**TH5C/TH5D** = Tungsten native “HDF5-signature + simple body” — not full HDF5.

## Quick checks (prefer **compiled** `-o` for sci specs)

```
bin/tungsten -o /tmp/tcpu spec/sci/tensor_cpu_spec.w && /tmp/tcpu     # TENSOR_CPU_OK
bin/tungsten -o /tmp/tunit spec/sci/tensor_unit_spec.w && /tmp/tunit   # TENSOR_UNIT_OK
bin/tungsten -o /tmp/spmv spec/sci/sparse_accel_spec.w && /tmp/spmv    # SPARSE_ACCEL_OK
bin/tungsten -o /tmp/ssol spec/sci/sparse_solve_spec.w && /tmp/ssol    # SPARSE_SOLVE_OK
bin/tungsten -o /tmp/score spec/sci/sparse_core_spec.w && /tmp/score  # SPARSE_CORE_OK
bin/tungsten -o /tmp/wt   spec/sci/wtensor_spec.w && /tmp/wt            # WTENSOR_OK
bin/tungsten -o /tmp/wts  spec/sci/wtensor_slice_spec.w && /tmp/wts     # WTENSOR_SLICE_OK
bin/tungsten -o /tmp/ion  spec/sci/io_native_spec.w && /tmp/ion         # IO_NATIVE_OK
bin/tungsten -o /tmp/fmts spec/sci/formats_spec.w && /tmp/fmts          # FORMATS_OK
bin/tungsten -o /tmp/plot spec/core/plot_scene_spec.w && /tmp/plot       # plot scene data
bin/tungsten -o /tmp/plotmc spec/core/plot_model_check_spec.w && /tmp/plotmc # realized model checks
bin/tungsten -o /tmp/anim spec/core/animation_timeline_spec.w && /tmp/anim # animation timeline
bin/tungsten -o /tmp/animmc spec/core/animation_model_check_spec.w && /tmp/animmc # HOP timeline
bin/tungsten -o /tmp/animv spec/core/animation_verification_spec.w && /tmp/animv # temporal assertions
bash benchmarks/mlx/smoke_ops.sh                                       # MLX_OPS_OK (needs mlx-c)
```

Link gating (stage-1 rebuild): `@w_sparse_` → SparseBLAS+Solvers, `@w_tensor_` → tensor_bridge, `@w_sci_` → sci_io_native, `@w_blas_` → blas_bridge.

Large multi-module programs can hit a compiler SSA name-clash (`t0`); keep specs focused.

Docs: `calculus.md`, `signal.md`, `statistics.md`, `probability.md`,
`tensor-vs-array.md`, `wtensor.md`, `sparse.md`, `io.md` (TH5 honesty),
`units.md`, `latex.md`, `plot.md`, `animation.md`, [physics.md](../physics.md).

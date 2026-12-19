# E3: GPU-parallel SLS — design

2026-07-22. Hard gate satisfied first: the CPU engine passed the
statistical gate (uf250 100/100 on first seeds, 4 bmc kernels, 0 invalid
models), so it now serves as the correctness oracle for the GPU version.

## Shape: many simple walkers, not one clever one

The CPU engine (CCAnr-family) is one sophisticated walker: configuration
checking, clause weighting, a goodvar stack — all serially dependent state.
None of that parallelizes cleanly, and warp divergence would eat the
sophistication. The GPU design is the opposite trade, standard for GPU SLS:
**hundreds of independent WalkSAT/SKC walkers**, one per thread, each with
its own assignment, clause state, and PRNG stream over a shared read-only
formula. The CPU walker stays the quality engine; the GPU buys breadth
(seed diversity) per watt.

Divergence from the CPU algorithm is deliberate and documented: walkers use
WalkSAT/SKC (random unsatisfied clause; with probability p a random member,
else the minimum-break member) with per-walker true-count + critical-var
bookkeeping — no scores, no weights, no CC. Correctness never depends on
the heuristic: every model is verified against the original formula.

## Kernels

Two `@gpu fn` kernels, MSL emitted by the compiler as the build's sidecar
(`bin/wassat.metal`), compiled at runtime via `metal_compile_source`:

- `wassat_sls_gpu_init` — per-walker seeded random assignment, per-walker true-literal counts, critical
  variables, and the unsatisfied-clause list. Device-side so init is
  O(formula) per walker in parallel, not O(walkers x formula) on the host.
- `wassat_sls_gpu_walk` — one bounded CHUNK of flips per walker per
  dispatch. A walker selects an unsatisfied clause, flips a random
  variable or one that breaks the fewest clauses, then updates the
  counts, critical variables and list of unsatisfied clauses. It checks
  the common stop flag every 256 flips.

## Termination and model extraction

The host runs initialization once, then synchronous dispatches of up to
8,192 flips per walker. Between dispatches it checks the stop flag,
portfolio cancellation and the deadline. On the last allowed flip a
walker can solve the formula before it gets to raise the flag. The host
therefore reads each walker's final unsatisfied count and takes the
first zero. It reads that assignment directly from the device buffer.
With `--pre`, the solver reconstructs the eliminated variables first.
Every reported model must satisfy the original formula.

## Memory layout

The literal arena, clause offsets, lengths and occurrence lists are
read-only. Each is bound once. The Metal bridge may copy an aligned
array when its length is a partial page. Rebinding a host array for
each kernel would discard the writes to that copy.

The search owns one set of Metal buffers for its entire lifetime.
Each walker has an assignment, true counts, critical variables, a list
of unsatisfied clauses and their positions, a random number generator
and an unsatisfied count. These use roughly
`4 × (nvars + 4 × nclauses)` bytes per walker. Initialization and every
walk dispatch use the same buffers. The host releases them after reading
the result, including when the portfolio cancels the GPU search.

## Determinism

A fixed seed gives each walker a fixed random stream. Scheduling can
affect which walkers reach zero before observing the shared stop flag.
The model check is independent of this order.

## Gate (differential vs the CPU oracle)

On a Metal host with a release build, run
`python3 benchmarks/sls_gpu_gate.py --smoke` from the bit directory.
The small controls cover a final flip, model extraction, and a search
spanning multiple dispatches. Set `WASSAT` to select a different executable
and `WASSAT_METAL` to select its emitted Metal source.

`benchmarks/sls_gpu_gate.py`: on a fixed instance sample (uf250 subset +
the bmc kernels the CPU gate solved), the GPU engine must return models on
the instances the CPU engine solves, and every model must validate against
the original formula in the harness. Trajectories are not compared —
different algorithms — only satisfiability capability and model validity.

## Out of scope (recorded)

Cross-walker communication (sharing best assignments), device-side
restarts with weight carryover, and multi-GPU are future work; the CUDA
sidecar (`TUNGSTEN_GPU_DIALECTS=cuda`) is emitted but untested here.

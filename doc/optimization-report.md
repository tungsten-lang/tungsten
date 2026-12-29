# Explaining compiler decisions and lowering costs

`bin/tungsten --optimizations program.w` explains elementwise fusion, output
buffer reuse and GPU dispatch in the entry source. It also reports dynamic
calls, guarded direct calls, numeric fallback helpers, explicit floating-array
conversions and selected allocation requests. `--optimizations-json` returns
the same findings as JSON and suppresses verbose output. Neither command
links or executes the program.

## Reading elementwise decisions

```tungsten
x = f32[1000]
y = (x .* ~2.0) .+ ~1.0
z = (x .* ~2.0).sin() .+ ~1.0
single = x .+ ~1.0
```

Both `y` and `z` fuse into one loop. For `y`, the compiler emits a guarded
Metal path. Device availability, array length and buffer stability still
affect dispatch at runtime. For `z`, `sin()` produces f64 values, so the
compiler declines GPU dispatch (`libm_promotes_f64`). Automatic destination
reuse is limited to locals inside functions, so both assignments report
`top_level`. The single dot operator keeps its array kernel (`single_operator`).

The report groups decisions by operator or math call. A failed fusion
attempt reports the first failed check. Only a successful fusion has
`buffer_reuse` and `gpu_dispatch` decisions. If lowering retries an inner
expression after rejecting its parent, the inner expression gets its own
location and decisions.

## JSON for tooling

Schema version 1 keeps the existing WIRE cost rows in `sites`. Elementwise
rows have `category` set to `fusion`, `buffer_reuse` or `gpu_dispatch` and
include these additional fields.

| Field | Meaning |
| --- | --- |
| `decision` | `applied` selects a lowering, `guarded` emits a runtime choice, and `declined` rejects the optimization. |
| `reason` | Machine-readable code such as `possible_alias` when another use may expose a destination buffer. |
| `destination` | Name of the direct assignment target, or `null` for a subexpression or other result. |

Use `explanation` and `suggestion` for display. For these rows `target` is
the operator spelling or method name, and `instruction` is `null` because
the decision can precede instruction emission. `location_kind` distinguishes
an exact operator or call from a preceding runtime marker or function
declaration fallback. Imported sources are excluded.

The report captures decisions during lowering and inspects WIRE **before
the mid-end and LLVM passes**. Later passes can remove allocations. Use
`--tags` for overload routing and runtime measurements for actual guard
outcomes and costs.

## Focused verification

Save the pre-change compiler as `build/reports/compiler-baseline`, rebuild
with `bin/tungsten build --no-bits`, then run
`python3 scripts/test-optimization-report.py`.

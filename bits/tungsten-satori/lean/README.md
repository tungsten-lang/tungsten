# Check Satori discoveries with Lean

This optional backend reconstructs a polynomial proposition and its explicit
witnesses in Lean. It uses Lean's own `grind` tactic and kernel. The generated
file imports only `Lean`. It needs Ruby 3.1+ and the Lean 4.34.1 toolchain used
by [the existing Lean suite](../benchmarks/lean/README.md). Set `LEAN` or
pass `--lean PATH` if `lean` is outside your PATH. No Lake project or Mathlib
download is required.

From the Tungsten root, with a release Satori executable at `/tmp/satori`, run

```sh
S=bits/tungsten-satori
D="$S/benchmarks/discovery"
work=$(mktemp -d)
ruby "$S/lean/verify.rb" --satori /tmp/satori --emit "$work/Lifts.lean" "$D/lifts.sat"
```

`--satori` calls `prove` and requires the generated definitions and statements
to match the input in order. For a saved answer, pass the original problem
with `--against`. The comparison joins continuation lines and strips comments.
Other spelling or whitespace changes can cause rejection.

```sh
/tmp/satori prove "$D/lifts.sat" > "$work/proofs.sat" &&
  ruby "$S/lean/verify.rb" --against "$D/lifts.sat" "$work/proofs.sat"
```

For discovery commands that also **invent the statements**, check the
printed laws directly. This checks the laws as written. It does not establish
that the proposed laws capture every intended property of the original input.

```sh
/tmp/satori discover-structure "$D/actions.sat" > "$work/actions.sat" &&
  ruby "$S/lean/verify.rb" "$work/actions.sat"
/tmp/satori discover-invariant "$D/invariants.sat" > "$work/forms.sat" &&
  ruby "$S/lean/verify.rb" "$work/forms.sat"
```

`-` reads a proof from stdin. `--emit` requires a new `.lean` file, which you
can inspect or rerun with `lean -j1`. The exit code is nonzero on unsupported
input, missing witnesses, Lean rejection, timeout, or a missing or unexpected
axiom report. Default timeout is 120 seconds per process.

## How Satori exports a witness

When the ordinary discovery search falls back to `auto`, its detached
prover records concrete terms from successful arithmetic and term-search
existential introductions. Discovery matches the exact goal and tries to
replay `use` in the original scope. The full script must pass Satori again.
Local choices or proofs by contradiction may supply no exportable term.
The verifier still refuses an existential without a printed witness.

Two constructive searches run before this fallback. The action solver can
recover several function values at once by matching polynomial coefficients
with no extra state variables. The inverse solver recognizes either order of
composition of square polynomial maps on one to four coordinates. It uses
exact rational elimination for the linear part, iterates the inverse series
through degree eight, and checks both compositions without truncation before
printing the functions. Expansion limits, a singular linear part or a series
that fails to stabilize can leave a problem open.

## Trust boundary

* The Ruby translator is part of the trusted boundary between syntaxes.
  It parses a closed fragment, renames every identifier, unfolds local
  definitions and builds Lean terms. It discards proof tactics other than
  `use`. Lean checks the translated claim with the supplied witnesses.
  Satori's own `--audit --no-cache` remains the check for the original script.
* The supported fragment includes `->` scalar polynomial definitions, `+`
  theorems, scalar parameters, equality hypotheses, conjunctions, universal
  quantification and leading existential scalar or function witnesses.
  Use explicit multiplication, natural literal powers, positive literal
  denominators and parentheses around nested calls. Rational goals can
  also use `<`, `≤`, `>` and `≥`. Imports, real inequalities, mixed
  fields and general dependent types are outside this fragment.
* `ℚ` maps to `Rat`. For `ℝ`, the backend proves the identity for an arbitrary
  characteristic-zero field using `Lean.Grind.Field` and `IsCharP`. This covers
  the algebraic laws used here. There is no formal instantiation at Mathlib's
  real numbers, order theory or analysis in this backend.
* Each theorem has a `#print axioms` report. Only `propext`, `Classical.choice`
  and `Quot.sound` are allowed. A successful Lean process by itself is insufficient.

Run `ruby bits/tungsten-satori/lean/test.rb` with Minitest to exercise
reconstruction, rejection and the [blind comparison](../benchmarks/blind/README.md).

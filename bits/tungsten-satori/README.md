# Satori

A concise proof language with a small, auditable kernel. Satori is to Lean what
Tungsten is to C++: the same mathematics in far fewer lines. It gets there through
Unicode notation, auto-bound variables, a powerful evaluator, and automation whose
every step is re-checked by the kernel.

```satori
-> fact : ℕ → ℕ
  | 0 => 1
  | n + 1 => (n + 1) * fact n

+ fact5 : fact 5 = 120 := by decide

+ len_app (xs ys : list α) : length (xs ++ ys) = length xs + length ys
  auto

+ php32 (p : ℕ → ℕ → Prop) (h1 : ∀ i < 3, ∃ j < 2, p i j)
    (h2 : ∀ j < 2, ∀ i < 3, ∀ k < 3, i < k → ¬ (p i j ∧ p k j)) : False := by sat
```

Start with `auto` for routine proofs. Supply a useful identity or bound with
`auto [lemma]`; keep explicit cases and induction when they clarify the argument.
If a strict numeric bound stays open, `auto` tries the non-strict bound with
the same assumptions and hints. When that succeeds, the diagnostic reads:

```text
  proved b ^ 2 ≤ d
  need b ^ 2 ≠ d
```

For `(m : ℝ) < (n : ℝ)` with naturals `m ≤ n`, the missing condition simplifies
to `m ≠ n`. Adding that hypothesis closes the goal with `by auto`.
If the missing fact comes from a library lemma, `auto [lemma]` can infer
its arguments and prove its guards. For example, from `f i ≤ g i` and
a lemma `apart : ∀ j, f j ≠ g j`, `by auto [apart]` proves `f i < g i`.

If an explicit hint or an `@[auto]` rule matches the goal and one premise stays open, `auto`
shows what it proved and which premise would finish that application. With
`import arith`, scaling `a ≤ b` to `a*c ≤ b*c` with plain `auto`
reports `proved a ≤ b` and `need 0 ≤ c`. With `a ≠ b` and the goal `a < b`, `auto`
finds the registered order rule and reports `need a ≤ b`. For `a/c ≤ b`,
if the hypotheses imply `a ≤ b*c`, a loaded division rule can report
`proved a ≤ b * c` and `need 0 < c`. When a rule needs a strict bound,
the diagnostic can show a known weak bound and the disequality that closes
the gap, even if the bounds use different linear expressions.
If a rule requires two boundary conditions throughout an interval and the
left endpoint is covered, `auto` reports just the right endpoint condition
over that interval. [Heat-flow example](spec/heat_source_failure.sat)

For `a*c < b*c`, if `a < b` and `0 ≤ c`, the remaining condition is
`c ≠ 0`. If `c = 0` is known, the diagnostic reads `proved a * c = b * c`.
The same check can reduce `f i ≠ f j` to `i ≠ j` when the hypotheses establish
injectivity.

For an existential goal, `auto` can report a concrete witness and the
conditions still needed for that choice. For example, given `active k`
and `k < n`, a failed proof of `∃ j ≤ n, active j ∧ ready j` produces
the following diagnostic.

```text
  witness k
  proved k ≤ n ∧ active k
  need ready k
```

Over ℕ and ℤ, `auto` can construct a witness from integer endpoints.
For example, `a+2 ≤ b` lets it choose `a+1` for `∃ x, a < x ∧ x < b`.
For `0 < k`, it can choose `a/k` for `∃ q, q*k ≤ a ∧ a < (q+1)*k`.
It can also construct the dividend. The integers with quotient `q` run
from `q*k` through `(q+1)*k-1`, so `∃ x, q < x/k` has witness `(q+1)*k`.
For a symbolic divisor, the quotient rules require a proof of `0 < k`.
See the [division proofs](spec/auto_integer_division.sat).
When several bounds compete, it compares the candidate endpoints by cases.
It proves every original conjunct at the same witness, including any
conditions involving rounding or truncated subtraction.
See the [interval witnesses](spec/auto_interval_witnesses.sat).

Over ℚ and ℝ, `auto` can construct a witness for simultaneous linear bounds.
For example, `a < b` suffices for `∃ x : ℚ, a < 3*x ∧ 3*x < b`.
Given only `a ≤ b`, the diagnostic reports `proved a ≤ b` and `need a ≠ b`.
Satori checks that every witness forces a strict gap and replays the original
goal with the proposed condition.
The arithmetic checker verifies each bound at the chosen value.
See the [interval proofs](examples/compact_interval_witnesses.sat).
With `arith` loaded, a strict margin at one endpoint also lets `auto`
step inside the interval while preserving several bounds with variable slopes.
See the [affine step proofs](examples/compact_affine_steps.sat).

For [polynomial equations in one unknown](benchmarks/discovery/polynomial_roots.sat),
`auto` can find exact roots and check extra conditions on the same value.
For example, `∃ x : ℚ, 16*x^4 - 72*x^2 + 81 = 0 ∧ x < 0` yields
`use -3/2`. The solver recognizes a quadratic in x², then checks
both square roots against the conjunction. Root search is bounded.

For [closed systems with several unknowns](benchmarks/discovery/affine_witnesses.sat),
`auto` solves affine comparisons jointly. For example, it finds
`x=2, y=1` for `∃ x y : ℕ, 2*x+3*y=7` by splitting fractional
solutions at integer bounds. The exact simplex solver proposes the
tuple. The kernel evaluates the original proposition at those values
and `prove` replays them as a single `use` step. Search tries two to
eight witnesses of the same numeric type and up to 16 comparisons,
including at most three disequalities. Integer search stops after 24
linear programs. A miss leaves the goal open.

For a coordinate equality in a larger system, Satori also checks
sparse counterexamples before expanding the search. It holds the left
coordinate at one and varies up to four variables in nonzero guards
and at most one further coordinate. The evaluator checks every premise
and hint together with the false conclusion, with a limit of 216
assignments. This catches singular systems even when the full binary
grid would be too large.

Run it from the Tungsten root (it needs the prelude and the SAT solver):

```sh
bin/tungsten bits/tungsten-satori/bin/satori.w -- file.sat
bits/tungsten-satori/bin/satori file.sat            # prebuilt release checker
bits/tungsten-satori/bin/satori warm -j 8 file.sat  # prewarm .satc import DAG in parallel
bits/tungsten-satori/bin/satori check -j 4 file.sat # split mode (prewarms imports in parallel)
bits/tungsten-satori/bin/satori check --incremental file.sat
bits/tungsten-satori/bin/satori-discover prove file.sat # discovery binary (also invoked via `satori prove` / `satori discover-*`)
```

`warm` follows the import graph and reports missing modules, failed
builds and blocked dependants. The standalone checker keeps a pool of
processes for the duration of one warmup. Each worker checks at most 16
modules. Every request starts with a fresh session so an unrelated
theorem cannot leak into a proof. Only the process and checker signature
are reused. `SATORI_SATC_JOBS` controls concurrency. Source runs and
explicit `SATORI_BIN` overrides use a separate process for each build.

For repeated edits, `--incremental` re-elaborates each top-level statement
and reuses a checked proof when its source and preceding environment match.
Changing a proof while preserving its statement and trust tags lets later
proofs stay cached. Changing an import, definition, statement, or trust tag
invalidates the following entries. Nested command groups end reuse for
that file. The report counts the declarations processed by the cache.

Like verified modules, these records live in the local trusted Satori cache.
Use a private directory for `SATORI_CACHE_DIR`. Proofs with admissions or
named axiom dependencies are always rechecked. Split mode, `--audit`, and
`--no-cache` bypass declaration reuse.

Search the library before choosing an import. For example, this finds the
rational finite-sum interchange theorem in `arith`:

```sh
satori find '(f : ℕ → ℕ → ℚ) : (∑ i < n, ∑ j < m, f i j) = (∑ j < m, ∑ i < n, f i j)'
```

Each result gives the import and the declaration with its hypotheses. Search
matches renamed binders, literal arguments and expressions under binders.
For example, it recognizes the same interchange when the summand is
`w i * A i j * v j`. Bare `auto` tries the indexed sum identity before
expanding a large symbolic sum at literal bounds. Use `_` for any subexpression. Optional binders before `:` narrow the type or require
a hypothesis, as in `(x : ℝ) (h : 0 ≤ x) : sqrt (x ^ 2) = x`. The first
12 matches are shown by default. Use `find --all` for the full list. Lookup reads
module source, including modules the proof has yet to import. Use `check` to verify a proof and `#axioms` to inspect its
dependencies.

`check -j 1` gives each theorem a fresh process and lets `auto` reuse eligible
earlier proofs as soon as their dependencies have checked. For branching
recursions, `decide` shares repeated applications of the same recursive
function within one evaluation.

Basic finite-sum rules are included by `arith` and `realx`.
[Compact sum examples](examples/compact_sums.sat) show how library rules replace
common inductions with plain `auto`: splitting and scaling a sum, nonnegativity,
constant bounds, monotonicity, and separating the first term. Local function definitions and bounds over
larger index ranges are handled automatically. These examples run in the
compiled and interpreted test suites.
[Zero-sum examples](examples/compact_zero_sums.sat) use `auto` for constant
or pointwise zero terms, including bounds on a larger range.
[Sum-congruence examples](examples/compact_sum_congruence.sat) use `auto`
when corresponding terms agree, including nested sums and pointwise arithmetic.
[Sum-interchange examples](examples/compact_sum_swap.sat) swap rectangular
summation ranges with `auto`, including local row/column definitions.
[Weighted exchange examples](examples/compact_sum_exchange.sat) cover matrix
bilinear identities and termwise equality assumptions with the same `auto`.
[Termwise linearity examples](examples/compact_sum_linearity.sat) lift local
scaling, addition and subtraction identities through a sum, including rearranged products.
[Compact inequality examples](examples/compact_inequalities.sat) replace manual
product bounds and case splits with `nlinarith`, including a chord comparison.

**Large imports.** Set `SATORI_GC=1` to enable Tungsten's garbage collector
with a 128 MiB young-generation threshold. This lets a single checker reclaim
temporary proof terms while loading a large prelude. The threshold triggers
collection and places no hard limit on resident memory. Collection is off
by default.

**Split mode** (`-j N`). Every theorem is checked in its own process (`satori --only K`), N at a
time, each under a memory and time watchdog (`SATORI_JOB_MEM_MB`, default 6144;
`SATORI_JOB_SECONDS`, default 3600). A process admits the other theorems with a
`split:INDEX` tag identifying its declaration. The driver replaces each such tag by
the transitive tags of that declaration's own check, including in `#axioms` output,
and rechecks `@[auto]` registrations against those resolved tags. If
a theorem fails, every theorem that used it is marked `uses-failed:NAME`.
The driver starts workers from its own executable; `SATORI_BIN` may override it
with a matching Satori binary. Incompatible worker protocols are rejected.
A result counts only if the worker finished writing it and read the same sources
as the driver, so a theorem whose worker was killed, or whose file changed during
the check, is reported as failed.

## Polynomial notation

Adjacent coefficients and Unicode powers work in ordinary expressions.
For example, this theorem uses the same multiplication and natural power
operators as an explicit `2 * t` and `t ^ 2`.

```satori
import arith

+ recover (t : ℝ) : ((2t)/(1 + t²)) / (1 + (1 - t²)/(1 + t²)) = t := by field_simp
```

If `x` and `y` are already bound, `xy²` means `x * (y ^ 2)` and
`(xy)²` means `(x * y) ^ 2`. Declaring `xy` gives that name priority.
An unknown name only splits if every letter resolves. Qualified names stay
intact. Spaces still denote application, so write `2t` or `2 * t`.
Multiple superscript digits work together, as in `x¹²`. Subscripts such
as `x₁` remain part of the name, and `x⁻¹` still means the inverse.

## Logic and trust

Classical higher-order logic (simple types with polymorphism), presented as natural
deduction, LCF-style: only `lib/kernel.w` can create a theorem. The trusted base is

| component | file | role |
|---|---|---|
| inference rules | `kernel.w` | ND rules for → ∧ ∨ ¬ ∀ ∃, equality and congruence, β, η, choice, excluded middle |
| definitions | `kernel.w` | closed definitions; inductive types with recursors, injectivity, distinctness, induction |
| evaluator | `eval.w` | `⊢ t = v`: β, unfolding, literal arithmetic on ℕ ℤ ℚ ℝ, ι-reduction, finite expansion of bounded quantifiers |
| checkers | `checkers.w` | LRAT (tag `oracle:sat`), ring normal form (`oracle:ring`), Farkas certificates (`oracle:arith`) |
| foundational axioms | `prelude/core.sat` (generated) | ordered-semiring/ring/field facts for ℕ ℤ ℚ ℝ; consistent with the evaluator's literal semantics |

During literal evaluation the kernel can reuse up to 8,192 computed values
of named functions `ℕ → ℕ`. Each entry records the function, its exact
input and its reduced output. The table belongs to the kernel that checked
those definitions.

Every theorem carries a tag list. Using a non-prelude `axiom` adds `axiom:name`,
using `sorry` adds `sorry`, and each checker adds its oracle tag. `#axioms name`
prints them. A file that states imported deep results as axioms is therefore honest
by construction.

Run `satori check --audit file.sat` to include the individual foundational
axioms in each `#axioms` report. Audit mode rechecks imported source serially,
bypassing the module cache. For example, a proof using `exp_add` reports
`foundation:exp_add`. Natural-number commutativity, associativity and both
distributivity laws now use `oracle:ring`. The ordinary trust tags used for
automation stay the same in audit mode.

### Finding a proof from a statement

`satori prove` accepts a file of imports, definitions, opaque declarations
and fresh named theorem statements. Leave off the proof and any tactic
hints. For example, the following problem asks for an unknown value.

```text
import packing_eisenstein

+ numerator (u : ℝ) (hu : 0 < u) :
    ∃ Y : ℝ, fps.represents (packing.phi8_num packing.E2 packing.E4 packing.E6) (exp (-u)) Y
```

The search constructs the value (E₂E₄ − E₆)² at q = exp(−u). It prints the
witness as a `use` step, then applies the product, difference and individual
convergence theorems. To run both dimensions from the checkout root, use

```sh
bin/tungsten -o /tmp/satori --release --no-lto bits/tungsten-satori/bin/satori.w
bin/tungsten -o /tmp/satori-discover --release --no-lto bits/tungsten-satori/bin/satori-discover.w
/tmp/satori prove bits/tungsten-satori/benchmarks/discovery/eisenstein.sat > /tmp/found.sat &&
  /tmp/satori check --audit --no-cache /tmp/found.sat
```

The [historical survey](benchmarks/history/README.md) reports what the
solver finds with the default prelude, with recurrence rules and with
additional descent proofs. For example, it can construct a missing
predicate `fun i => ¬f i i` from a proposed enumeration. For Fermat's
right-triangle theorem, import [pythagorean](prelude/pythagorean.sat)
to give search the checked descent argument.

[ProofDiscovery](lib/discovery/discovery.w) ranks previously checked lemmas by the
symbols in the goal and its hypotheses. For an existential of the form
`∃ y, R inputs y` it can work backwards through rules for R, recursively
finding values for their inputs. Each proposed witness goes through the
ordinary tactic elaborator. Search tries applications, rewrites, logical
steps and arithmetic on isolated goals. The [proof graph](lib/discovery/discovery_frontier.w)
uses weighted DETOUR enumeration. A route's lower bound includes its
tactic and every required subgoal. When the bound increases, search
can switch to a cheaper alternative. A shared subgoal needs one search
and a proof at every use. Sharing requires equal depth and unfolding
allowance, identical local variables and the same named hypotheses.
The complete script must replay as a closed proof of the original
statement with dependencies eligible for automatic search.

Search allows 256 tactic probes and 64 recursive witness queries per
statement, with one fallback to `auto`. At depth 11 only introductions
and conjunction splits can open further goals. This lets long certificates
introduce all their variables. An open goal says nothing about the truth
of the claim.
Problems in a file share imports and definitions. Earlier solutions stay
out of the search context. Success writes a checkable source file to
stdout. On open goals the command prints their names and exits nonzero
without emitting a partial proof file.

[Lemma and function search](lib/discovery/invention.w) can propose a completing
square, a relation between radicals, a multiple of an equality or a
quadratic decomposition. A proposed `have` can require its own lemmas,
and search can chain several facts to close a goal. These searches share
the tactic budget and stop after three levels of intermediate facts.

For existential functions over ℚ or ℝ, search tries univariate polynomials
and homogeneous binary forms up to degree seven. Up to two unknown natural
exponents can precede the function. For each candidate assignment, search
matches coefficients and uses exact simplex to test the joint constraints.
A rational counterexample to a universal sign condition adds a new point
constraint and triggers another fit. All universal claims still require
proofs. [Examples](benchmarks/discovery/refinement.sat)

For simultaneous affine recurrences over ℚ or ℝ, `prove` can
[invent conserved polynomials](lib/discovery/conservation.w). It considers
two to four sequences and terms of total degree at most two. Each state
where a candidate changes eliminates a family of coefficients. The
remaining candidates still need proofs by induction. In the
[independent sequences example](benchmarks/discovery/conservation.sat)
the search combines two such lemmas to compare a rotating point with
a Pell sequence.

Search can also fit rational functions of degree at most four in each
of the numerator and denominator. Import `arith` for `field_simp` to
discharge denominator obligations. [Norm witnesses](lib/discovery/norm_witness.w)
give explicit functions for sums of squares and can infer d in
f² + d g². [Formal series](prelude/formal_series.sat) support search
for the first nonzero coefficient and its order together, including
symbolic Cauchy products.

[Coordinate discovery](lib/discovery/coordinates.w) offers DETOUR several
decompositions F(G) in up to eight variables, including shifts of G.
Given polynomial roots in the last argument of a function it also
tries their monic product and checks any normalization separately.
A shorter formula can win, or a side condition can force a different
degree or origin. [Extension search](lib/discovery/extension_witness.w) can
find polynomial relations through degree 32. [Primitive element
search](lib/discovery/primitive_search.w) works over the standard monomials of
a quotient of dimension up to 32. It can combine variables and products
with independent coefficients and fit point constraints, even at points
outside the variety of the defining equations. For x³ = 2
and y⁴ = 3 it chooses H = xy³ and recovers x = H⁴/54 and y = H³/18.
Rank tests and proof construction have finite work budgets.

[Gröbner reduction](lib/solvers/polynomial_ideal.w) accepts up to twelve input
equations. It chooses low-cost substitutions, partitions the remaining
equations by shared variables and orders the variables in each block
before Tungsten’s labelled basis computation. It maps the multipliers
back to the original variables and equations. Both discovery and the
polynomial fallback in `auto` use these to produce checked identities. For x² = y and xy = 1,
the certificate for y³ = 1 is
y³−1 = −y²(x²−y) + (xy+1)(xy−1).

[Auxiliary object search](lib/discovery/auxiliary.w) inverts polynomial formulas for
observables of a constructor. In the [curve tests](benchmarks/discovery/curves.sat)
it infers the coefficients of a monic cubic from a discriminant and can
also recover the integer scale. Different candidate curves compete in
DETOUR. A second invariant fixes the sign, and a positivity proof can
establish nonsingularity. The [conditional modular reduction](prelude/frey_reduction.sat)
combines existing arithmetic with explicit hypotheses for the outstanding
representation and modularity theorems.

[Bridge search](lib/discovery/discovery_bridges.w) joins local implications and
synthesizes missing arguments, including functions of one or more inputs.
[Symmetry search](lib/discovery/symmetry.w) solves coefficient equations for
invertible linear and affine maps in two and three dimensions.

[Physics problems](benchmarks/discovery/physics.sat) test linear factor
recovery in expanded scattering polynomials, exchange coefficients
independent of spectator momenta and an effective Ising coupling.
[Ordered exchange](prelude/ordered_exchange.sat) proves the swap identity
at any position in a list and its covariance under bracket-preserving
additive maps. See the [inputs and limits](benchmarks/discovery/OBJECTS.md).

### Recovering exchange laws from a polynomial

`satori discover-exchange` takes one to sixteen scalar definitions, each
with three equal coordinate blocks r, p and q of dimension two to four
over ℝ. For example, try this expanded polynomial.

```text
-> plane (x y a b e f : ℝ) : ℝ :=
    x*a*b*f + x*a*f^2 - x*b^2*e - x*b*e*f - y*a^2*f + y*a*b*e - y*a*e*f + y*b*e^2
```

The command prints ordinary Satori source. It infers an alternating
bracket, a family of symmetries, a Jacobi relation and a swap invariant
for arbitrary lists. Only the list library is imported. The search
assumes a bilinear bracket and a scalar multiple of each incoming
momentum as the state increment. It normalizes the first nonzero
bracket entry to one. See [what is inferred](benchmarks/discovery/OBJECTS.md#discovery-from-a-polynomial)
for the ambiguity in scale and the bounds on this search.

```sh
D=bits/tungsten-satori/benchmarks/discovery
/tmp/satori discover-exchange "$D/raw_exchange.sat" > /tmp/exchange.sat &&
  /tmp/satori --audit --no-cache /tmp/exchange.sat
```

### Learning composition laws from updates

`satori discover-structure` takes [polynomial updates](benchmarks/discovery/actions.sat)
with one to three state coordinates. For example, applying
(x,y) ↦ (x+a,y+ax) twice introduces an independent shift in y. Satori
adds that missing generator, composes the enlarged family and asks DETOUR
to select a representation. In this case the learned coordinates turn
composition into vector addition. The command prints the embedding,
action, product and checked laws. See [how the grammar is learned and
bounded](benchmarks/discovery/ACTIONS.md).

```sh
D=bits/tungsten-satori/benchmarks/discovery
/tmp/satori discover-structure "$D/actions.sat" > /tmp/actions.sat &&
  /tmp/satori --audit --no-cache /tmp/actions.sat
/tmp/satori prove "$D/composition.sat"
```

### Discovering a representation from an invariant

`satori discover-invariant` takes [scalar polynomials](benchmarks/discovery/invariants.sat)
over ℚ or ℝ. For example, given only x² + y² + z² it discovers a
four-coordinate product. The fourth component can be nonzero even when
both inputs have fourth coordinate zero. Satori proves the norm identity
in the larger algebra and prints a witness showing what projection loses.

The search recursively completes squares, compares coordinate choices
with DETOUR and learns the destination and coefficient of each basis
product from the norm equations.
See the [construction and bounds](benchmarks/discovery/INVARIANTS.md)
for the algebra template and the distinction between a lift and an
operation on the original coordinates.

```sh
D=bits/tungsten-satori/benchmarks/discovery
/tmp/satori discover-invariant "$D/invariants.sat" > /tmp/forms.sat &&
  /tmp/satori --audit --no-cache /tmp/forms.sat
/tmp/satori prove "$D/lifts.sat"
```

### Discovering multiplication and proving minimality

For homogeneous quadratic forms, `satori discover-algebra` also generates
explicit bilinear products and proves lower bounds on the number of
weighted squares. For x² + y² + z² it constructs a four-output product
and rules out every three-output bilinear formula. In ambient dimensions
four and eight the command solves for all linear derivations and checks
their commutator and Jacobi identities. See [the examples and exact
bounds](benchmarks/discovery/ALGEBRAS.md).

```sh
D=bits/tungsten-satori/benchmarks/discovery
/tmp/satori discover-algebra "$D/algebras.sat" > /tmp/algebras.sat &&
  /tmp/satori --audit --no-cache /tmp/algebras.sat
/tmp/satori prove "$D/products.sat"
```

### Discovering root systems and Jordan algebras

`satori discover-roots` starts from a split norm in four or eight
coordinates. It finds a split basis, constructs the Hermitian Jordan
product and derives both root systems. The [eight-coordinate case](benchmarks/discovery/roots_split.sat)
gives G₂ and F₄. The command prints their Cartan matrices, simple
reflections and Dynkin diagrams with proofs of the underlying identities.

`satori discover-jordan` also handles positive-definite forms. For the
real octonions it constructs the Albert algebra and proves that its
linear derivations have exactly 52 free parameters. See [the algorithm,
certificates and limits](benchmarks/discovery/ROOTS.md).

`satori discover-cubic` uses that multiplication table to recover the
characteristic polynomial, trace pairing, adjoint and determinant. It
solves for every infinitesimal symmetry of the polarized cubic. The split
Albert case gives the 78-dimensional Lie algebra of type E₆. It also
constructs a [56-coordinate Freudenthal triple system](benchmarks/discovery/CUBICS.md)
and proves its defining identity for arbitrary inputs.

`satori discover-exceptional` uses DETOUR to invent infinitesimal
symmetries and a common invariant from scalar and Jordan blocks.
It compares self-dual sums of the supplied types, decomposes the tensor
square of the resulting representation and searches for brackets using
the equivariant maps it finds. The split binary, quaternion and octonion
examples yield the pairs A₅ → E₆, D₆ → E₇ and E₇ → E₈.

`satori discover-extension` takes a homogeneous polynomial of degree
two through four. It searches for rational coordinates that expose
the weights, recovering G₂ from a disguised binary cubic discriminant
and B₃ from a split quadratic. For the determinant of a traceless 3×3
matrix it separates two copies of the adjoint and recovers the A₂
bracket on the input space. A quartic on binary sextics gives B₂ by
combining two projections with a coefficient determined by Jacobi.
On a reducible representation of dimension 3 + 5, the solver recovers
A₂ from a quartic by solving simultaneously for four alternating maps.
It can also find a weight basis from a rational characteristic polynomial
without specifying the weight string. If the bracket or its root system
fails, Satori tries the next split basis. Use `discover-extension --height N`
to search primitive splitting directions, rational basis matrices and
coefficient choices through height N. Use `--max-copies K` to limit the
number of copies of the representation to any positive K. Ordinary
search defaults to four copies. With `--dimension D` the default
comes from the available dimension instead. `--unbounded` raises
the height and copy count together unless a copy limit or target
dimension is given. It can run indefinitely on a miss.
A finite miss leaves open the possibility of a solution at greater height.
For a pure adjoint output, a double weight space can determine the
coefficient up to a rational square. Satori tries the implied scale
before enumerating fractions. It skips directions with nonpositive trace of the square and reuses
failed spectrum tests under coordinate permutations and sign changes
preserving the form.
`--prove-impossible` asks for a checked proof that every split infinitesimal
symmetry has zero weights. With `--max-copies 1` it can also show that every
alternating equivariant map into the representation or its stabilizer
vanishes. For the binary cubic discriminant, Satori rules out those
one-copy brackets and constructs G₂ on two copies. Use `--prove-minimal`
to request the construction and the lower bound together. With
`--prove-impossible --copies N` for N ≥ 2, Satori tests the
parity bracket at exactly N copies. The discriminant admits two copies
but Jacobi rules out both three and four in that family.
Add `--mixed` to allow module outputs as well. On the binary sextic
the solver eliminates the adjoint coefficient even with the nested
vector products present.

For construction, `--mixed` requests three active outputs from brackets
of module inputs. These are the stabilizer, an auxiliary algebra acting
on the copies, and the module itself. On the traceless determinant,
`--mixed --prove-minimal` constructs A₅ with three copies. The lower
bound allows arbitrary module coefficients and has no target dimension.
It assumes a nondegenerate symmetric form on the copies preserved by
a nonzero auxiliary action. With no required outputs the same determinant
admits A₂ on one copy. For G₂ the one-copy exclusion now also checks
arbitrary scalar auxiliary actions using Jacobi.

`--mixed --unrestricted --prove-minimal` allows singular pairings.
The minimum drops to **two** for both the traceless determinant and the
[binary quartic catalecticant](benchmarks/discovery/tensor_quartic.sat).
Satori constructs a square-zero auxiliary action. A one-copy bracket
would have an invariant alternating form for each auxiliary coordinate,
and the proof eliminates every coefficient of such a form. This lower
bound needs no assumption on the pairing or the competing auxiliary
dimension. It assumes the displayed stabilizer acts trivially on the
auxiliary summand and all three outputs must be active.

The [alternating plane prelude](prelude/algebra/alternating_plane.sat)
covers determinant identities, basis completion, Jacobi, eigenvalue
constraints and singular pairings over ℚ and ℝ.

Two further [mixed searches](benchmarks/discovery/EXCEPTIONAL.md#arbitrary-auxiliary-spaces)
allow an auxiliary space of arbitrary dimension. Both keep the stabilizer
and its action on each input copy. With `--equivariant`, the stabilizer
must preserve the auxiliary space. Satori solves for alternating and
ordered bilinear maps in the original coordinates. It can prove a minimum
of one or two copies, or exclude all finite copy counts. With
`--free-complement`, the auxiliary space can be any vector space
complement. One copy then suffices for every supported form with nonzero
infinitesimal stabilizer. These minima count copies of the input module.
All three outputs can arise from a change of complement in a two-step
nilpotent ideal. This permits a radical and gives no bound on the
minimum dimension of a simple extension.

Use [`--simple`](benchmarks/discovery/EXCEPTIONAL.md#simple-extensions)
to require a proof that every nonzero ideal of the displayed bracket
contains every vector. Satori searches for a rank-one adjoint square
and proves that the resulting vector and linear functional each generate
their full space. The proof works independently of the Dynkin label.
For the quartic and the traceless determinant,
`--simple --mixed --prove-minimal` finds three copies. The lower bound
starts from an abstract bracket, a decomposition into the stabilizer,
commuting auxiliary algebra and input copies, and the actions on them.
Satori derives the trace pairing and uses `auto` to prove all eight
projected Jacobi equations.
This minimum counts copies with all three outputs active.

`--prove-total` searches for a simple witness, then recovers its
decomposition from the bracket, marked stabilizer and module action.
It checks two [ambient dimension bounds](benchmarks/discovery/EXCEPTIONAL.md#total-dimension).
The quartic and sextic actions force minima of 8 and 10 respectively.
For the mixed quartic, the additional scalar bracket observations
force 21 dimensions. That last bound requires the displayed observations.
All competitors may have arbitrary complementary summands.

`--prove-input` starts from the polynomial and requests independent
embeddings of the stabilizer and its input module. It uses no bracket
measurements or target dimension. The [input minima](benchmarks/discovery/EXCEPTIONAL.md#independent-inputs)
include 16 for the traceless determinant and 21, 28, 36 and 45 for
split quadratics in six through nine variables. For the binary cubic
discriminant it proves [a minimum of 14](benchmarks/discovery/EXCEPTIONAL.md#the-binary-cubic)
among finite-dimensional simple Lie algebras carrying the input action.
Satori discovers the sl₂ generators, checks their relations in the
original coordinates and proves the lower bound in arbitrary bases.
The proof constructs the Killing form and a second string of four
vectors. The [sl₂ prelude](prelude/algebra/sl2_complete.sat) also
proves that every invariant subspace has an invariant complement over ℚ
and ℝ.

For a single split sl₂ string, [exact descent](lib/discovery/sl2_conic.w) on
the trace form finds generators without a coefficient height cutoff.
The quartic, sextic and [decic](benchmarks/discovery/tensor_decic.sat)
examples attain dimensions 8, 10 and 14. Their source-coordinate proofs
use injectivity of the input module and derive the independence of the
two summands using a [finite rank argument](prelude/algebra/sl2_rank.sat).

For these [binary forms](benchmarks/discovery/EXCEPTIONAL.md#binary-quintic-and-octic),
`discover-extension --prove-input` proves the minimum simple extension
dimension over ℚ or ℝ.

| Degree | Minimum | Witness | Interval with `--bounds` |
| ---: | ---: | --- | --- |
| 5 | 36 | sp₈ | 18–36 |
| 8 | 24 | sl₅ | 15–24 |
| 12 | 48 | sl₇ | 16–48 |
| 14 | 36 | sp₈ | 18–36 |
| [16](benchmarks/discovery/tensor_degree16.sat) | 78 | E₆ | 20–78 |
| [22](benchmarks/discovery/EXCEPTIONAL.md#binary-form-of-degree-22) | 52 | F₄ | 26–52 |

The generated `rootBound` uses the original input maps, their linearity,
injectivity on the module, the source bracket and action identities,
finite dimension and `sl2.Lie` (including simplicity). The
[explicit brackets](lib/discovery/natural_bracket.w) attain the bounds. For degree
14 the eight-dimensional string itself preserves an alternating form,
so its symmetric square gives the 36-dimensional witness. For degree
22 the solver builds F₄ by closing the generators of its 26-dimensional
module under commutators. The principal sl₂ action gives strings of
highest weights 22, 14, 10 and 2.

Use `--bounds` to stop at the cheaper [intervals](prelude/algebra/sl2_gap.sat).
Use `--classified` for the fundamental modules of the classical witnesses
and the 26-dimensional action of the concrete F₄ witness. For the
quintic and octic this also includes alternative conditional proofs.
One derives [carrier.Matrix](prelude/algebra/sl2_carrier.sat) from simplicity and
[a small real representation with a compatible form](prelude/algebra/sl2_realization.sat).
The [pairing theorem](prelude/algebra/sl2_form.sat) constructs the
required pairing for any finite-dimensional real split sl₂ action.
The [linear bound](prelude/algebra/sl2_linear.sat) proves that any
nonzero representation of a competitor needs at least **7, 5, 7 or 8**
dimensions, respectively, over its representation field.

All three modes [construct a simple complex quotient](prelude/algebra/sl2_scalar.sat)
from the source Lie algebra and its finite frame. The projection is
faithful on the original algebra. For a real source of dimension n,
[conjugation](prelude/algebra/sl2_descent.sat) forces the quotient
dimension to be n or n/2. The [diagram proof](prelude/algebra/sl2_diagram.sat)
rules out every dimension below the four witnesses.

The generated `rootDecomposition` proves that the quotient has a
[nondegenerate Killing form](prelude/algebra/sl2_killing.sat) and a
[maximal torus](prelude/algebra/complex_cartan.sat) with a direct sum
of simultaneous weight spaces. The generated `cartanDecomposition` then
[constructs compatible triangular frames](prelude/algebra/triangular_frame.sat)
and proves the zero space is the Cartan. Its
[root system](prelude/algebra/complex_reduced.sat) has one-dimensional
root spaces, integral pairings and reflection closure. Satori
[chooses simple roots](prelude/algebra/simple_roots.sat), constructs
their [dual basis and fundamental weights](prelude/algebra/simple_basis.sat)
and [proves the diagram is connected](prelude/algebra/connected_dynkin.sat).
All three modes derive [the graph and dimension](prelude/algebra/quotient_structure.sat)
of the arbitrary simple quotient. Satori constructs an
[ordered path or fork](prelude/algebra/dynkin_order.sat). Directed bonds
and arm lengths determine the [possible families](prelude/algebra/dynkin_family.sat)
and [rank](prelude/algebra/dynkin_rank.sat). The quotient dimension is the
rank plus the number of roots. A [Cartan table](prelude/algebra/cartan_inventory.sat)
certifies the complete root list for every quotient with those entries.
The checker proves reachability, distinctness and reflection closure.
For an ordered single-bond path of rank ℓ, the
[interval construction](prelude/algebra/path_inventory.sat) proves the
count ℓ(ℓ+1) and constructs the natural module on ℓ+1 weight lines.
For ordered B, C and D diagrams, the
[signed inventory](prelude/algebra/signed_inventory.sat) derives the
complete root set from the Cartan entries at arbitrary rank. It gives
2ℓ² roots in B and C and 2ℓ(ℓ−1) in D.

Each root gives a [two-dimensional module](prelude/algebra/quotient_fundamental.sat)
on its sl₂ subalgebra. In rank one this action extends to the whole
quotient. A [root-string test](prelude/algebra/fundamental_adjoint.sat)
recognizes when the quotient's adjoint module is fundamental. A
[marked highest root](prelude/algebra/quotient_weights.sat) supplies
a certificate for the same conclusion. For
[minuscule representations](prelude/algebra/fundamental_minuscule.sat)
Satori checks the generator relations, highest weight and irreducibility.
It [realizes the weights](prelude/algebra/quotient_labels.sat) on the
quotient Cartan and [constructs complex operators](prelude/algebra/minuscule_action.sat)
for the Cartan and simple sl₂ triples. Lowering parity gives a
[perfect pairing](prelude/algebra/minuscule_form.sat) invariant under
these operators. The solver finds a symmetric or alternating form on
a self-dual module and pairs the other modules with their duals.

For the reconstructed C₄ and A₄ brackets, `--classified` also
[builds every fundamental representation](lib/discovery/fundamental_module.w).
The proofs check the action, highest weight, irreducibility and invariant
pairing of each module.

For simple complex quotients of any rank, `torus.catalog` [numbers the diagram](prelude/algebra/dynkin_numbering.sat)
and [reorders the quotient's roots, coroots and duals](prelude/algebra/quotient_numbering.sat).
It uses [checked exceptional root inventories](prelude/algebra/exceptional_inventory.sat)
to determine the exact dimension. Below complex dimension 52,
`torus.recognition` also constructs the required actions and forms
using [16 synthesized highest-weight models](prelude/algebra/highest_tables.sat).
Satori [builds the representation space](prelude/algebra/highest_coordinates.sat)
as a product of complex lines. The sharp bound requires no additional
classification, representation or coordinate hypotheses.

At dimension 52, [`torus.f4`](prelude/algebra/quotient_f4.sat)
deduces the F₄ diagram and realizes a faithful 26-dimensional action
with an invariant symmetric form. The degree-22 proof applies this
theorem to the complex quotient of any competitor attaining the bound.

At dimension 78, [the diagram distinguishes three possibilities](prelude/algebra/quotient_e6.sat).
B₆ yields a symmetric 13, C₆ an alternating 12, and E₆ a faithful 27.
For the [binary form of degree 16](benchmarks/discovery/tensor_degree16.sat),
discovery selects E₆ by comparing principal weights and dimensions.
The generated `degree16Grade.rootBound` proves 78 ≤ n directly from
the original embeddings. The [restriction theorem](prelude/algebra/restriction_link.sat)
keeps the triple and the 17-dimensional string when passing to a
simple complex quotient. Its [application to F₄](prelude/algebra/f4_restriction.sat)
rules out the last smaller quotient by comparing second and fourth
moments. With `--classified`, Satori also reconstructs the two dual
27-dimensional actions and their invariant pairing on the E₆ bracket.

At dimension 133, [`torus.e7`](prelude/algebra/quotient_e7.sat)
identifies the E₇ diagram and constructs a faithful alternating
56-dimensional action on the quotient. Run
`satori discover-highest --weyl --form alternating E7` to synthesize
the highest weight, generators, form and character.

Satori derives the [Chevalley–Serre relations](prelude/algebra/chevalley_serre.sat)
and [triangular decomposition](prelude/algebra/triangular_decomposition.sat)
on the abstract quotient. For each certified minuscule table,
[representation descent](prelude/algebra/representation_descent.sat)
proves that commutator expressions for the same quotient element
give the same operators. This constructs the action and its dual
on every quotient basis with matching numbered Cartan entries.
Both actions are faithful and preserve the pairing together.

`satori discover-highest --form symmetric A2` finds the highest weight
(1,1) without supplied labels. The search uses the Weyl dimension
formula to prune larger weights before building matrices. For example,
`--dimension 14 --form alternating C3` finds (0,0,1), while requesting
a symmetric form at the same dimension gives (0,1,0).

`satori discover-highest --prove-impossible --max-dimension 25 F4`
certifies that no dominant integral labels give a Weyl dimension from
2 through 25. Use `--dimension 27` for a single missing dimension.
The [exclusion proof](prelude/algebra/highest_gap.sat) checks coroot
reflections and covers the entire unbounded label space. It also excludes
every principal character satisfying the specialized Weyl identity in
that interval. It cannot exclude a pairing at an attained dimension.

Generated matrices use sparse lookups. For example,
`[i;0=>[j;2=>-1,7=>(1/2)],9=>[j;1=>4]]` gives −1 at (0,2),
½ at (0,7), 4 at (9,1) and zero elsewhere. Use an index name
and strictly increasing natural keys. The parser expands each lookup
into ordinary conditionals before elaboration. The kernel, proof
language for equality and cache payload format are unchanged.

The `--weyl` option generates two complementary proofs.
[The multivariate character proof](prelude/algebra/weyl_character.sat)
shows A(ρ)χ = A(λ + ρ) for any signed Weyl action satisfying
`wc.Action`. It verifies simple reflections on the full weight list
and cancels shifted terms by odd reflection words, including for
repeated weights. The [generalized formula](prelude/algebra/weyl_pieri.sat)
covers every rank-one string and every abstract minuscule table.
For minuscule characters the command also finds the dominant terms
of the tensor square and checks each Weyl dimension. For E₇ it gives
1 + 133 + 1,463 + 1,539 = 56² without enumerating the Weyl group.
For larger or repeated weight spaces, `discover-highest --casimir A2 1,1`
takes a [second route](prelude/algebra/weyl_casimir.sat) to the
multivariate formula. It checks the quadratic form against the root
pairings, reconstructs the root-string traces and separates the leading
eigenvalue. This argument works at arbitrary rank without a minuscule
hypothesis. It assumes a signed Weyl action with unit, a linear operator
with the specified monomial eigenvalues and the Weyl denominator product.
It derives the product differentiation identities. The cleared equality
works on the walls too. Only the quotient needs a nonzero denominator.

`discover-highest --realize G2 0,1` constructs those three ingredients
on the real Cartan torus. It takes a Dynkin type and a highest weight or
the usual dimension and form constraints. The [generator](lib/discovery/weyl_realization.w)
enumerates the chamber matrices and multiplies the positive-root factors
using exact integer exponents scaled by two. The checker proves that the
sign is independent of the reflection word, constructs a metric
Laplacian and verifies every cancellation in the denominator.
The resulting `ch.character` holds at every torus point. The checker
also proves that the quotient is defined precisely off the root
hyperplanes.

The [quotient theorem](prelude/algebra/weyl_quotient.sat) reads the
weights from the coroot operators of a faithful irreducible representation
on every matching numbered quotient. It requires the existing
`diagram.Nodes` structure and matching Cartan entries. The generator
limits enumeration to 256 chambers. Larger groups can still use
`--casimir` with explicit hypotheses. See the
[realization benchmark](benchmarks/discovery/README.md#realizing-the-weyl-character).

`discover-highest --tensor A2 1,1 1,1` constructs rational maps for
the adjoint square, including both copies of the adjoint. The
[certificate](prelude/algebra/highest_tensor.sat) checks both inverse
products, every generator on every block and the reconstruction of an
arbitrary vector from its projections. The default product dimension
limit is 64. Use `--max-dimension N` to adjust the search limit.
The E₇ character calculation above does not build the 3,136-dimensional
change of basis.

[The dimension proof](prelude/algebra/weyl_dimension.sat) uses the
principal specialization and a grading by lowering edges. It derives
the dimension formula from the specialized character identity, which
it proves for all A₁ strings. For a finite spectrum the generator checks
one sufficiently large integer specialization independently.

`satori discover-highest A2 1,1` builds the eight-dimensional adjoint
module from the two Dynkin labels. The [generator](lib/discovery/highest_certificate.w)
finds a basis of lowering paths, the raising matrices and the multiplicity
of every weight. The two zero-weight coordinates require rational
combinations of raising rows. [Highest-weight descent](prelude/algebra/highest_descent.sat)
proves path independence with these recovery identities. The
[spectrum theorem](prelude/algebra/highest_simple.sat) gives a faithful,
irreducible action and the exact dimensions of its joint eigenspaces
on every matching numbered quotient. See the
[discovery benchmark](benchmarks/discovery/README.md#highest-weight-discovery)
for input conventions and replay commands.

The small real representation hypothesis fails for some competitors.
Satori [constructs unitary examples](lib/discovery/unitary_certificate.w) with
the input embeddings in su(4,3) and su(3,2). Their defining complex
representations attain the linear bounds. The real dimension limits are detailed
in the [benchmark notes](benchmarks/discovery/EXCEPTIONAL.md#unitary-competitors).
The proof of `rootBound` uses the complex quotient in both cases.

The [decomposition prelude](prelude/algebra/lie_decomposition.sat)
constructs the Killing pairing over ℚ and ℝ from a finite dual frame.
It proves the commutator expansions and cyclicity of the triple trace.
The [simple ideal prelude](prelude/algebra/simple_ideal.sat) uses these
laws to prove invariance. Given a generation principle, `auto` can
infer the radical as an invariant predicate and use a nonzero pairing
to prove separation.

The [bracket transport prelude](prelude/algebra/bracket_transport.sat)
gives general laws for projections, central images and Jacobi.
`auto` can transfer equations through local homomorphisms and
anti-homomorphisms. It can use a left inverse to reflect an identity,
or use surjectivity to choose and discharge preimages in the target.
For scalar identities, it instantiates the local laws at terms in the
goal and builds a checked polynomial combination of the resulting
equations. This handles Jacobi in derivation form, curvature pair
symmetry and weighted contractions. With `import algebra.symmetric_sum`,
it can also group index pairs in a square sum. This gives the factor
of two in the contracted Bianchi identity from the assumed skew and
cyclic identities of a five-argument array.

For polynomial equations, `auto` can use a nonzero determinant or
other pivot. It finds a linear combination proving a scaled equality
and checks each cancellation against a nonzero premise. On ℚ and ℝ
it uses the inverse law. With `import arith`, it can also cancel
over ℤ and ℕ using the cross-sum lemma without forming a truncated
natural difference. [Cramer's rule](prelude/algebra/cramer.sat) works
through order four even for singular matrices. The corresponding
[uniqueness proofs](prelude/algebra/linear_uniqueness.sat) require
nonsingularity.

With `import algebra.finite_moments`, `auto` can recover a mass from
power moments on any finite set of known locations over ℕ, ℤ, ℚ or ℝ.
For example, [the recovery problems](benchmarks/discovery/moment_recovery.sat)
ask for equality at one index given moments of orders 0 through n−1
on n distinct locations. The [induction proof](prelude/algebra/finite_moments.sat)
also works for an isolated location when all other locations may
coincide. The direct polynomial search on expanded equations is
bounded separately. With `import algebra.moment_transfer`, lists of
lengths n and m may even have different locations and signed masses.
Over ℚ or ℝ, equal moments of orders 0 through n+m−1 imply equal
weighted sums of any function. In particular the [transfer proof](prelude/algebra/moment_transfer.sat)
recovers the total mass at each location, including repeated entries.

`--dimension D` sets an exact output dimension. For the six-variable
quadratic, `--prove-minimal` finds D₄, B₄ and D₅ in dimensions 28, 36
and 45, with respective minima of two, three and four copies. These
minima assume the displayed stabilizer and an auxiliary algebra acting
faithfully on the copy space. Without a dimension target the same
quadratic already admits B₃ on one copy.
The [exceptional discovery notes](benchmarks/discovery/EXCEPTIONAL.md)
describe the search, proof files and limits.

```sh
D=bits/tungsten-satori/benchmarks/discovery
/tmp/satori discover-roots "$D/roots_split.sat" > /tmp/cayley.sat &&
  /tmp/satori --audit --no-cache /tmp/cayley.sat
/tmp/satori discover-jordan "$D/albert.sat" > /tmp/albert.sat &&
  /tmp/satori --audit --no-cache /tmp/albert.sat
SATORI_GC=1 /tmp/satori discover-cubic "$D/roots_split.sat" > /tmp/cubic.sat &&
  SATORI_GC=1 /tmp/satori --audit --no-cache /tmp/cubic.sat
/tmp/satori discover-extension "$D/tensor_cubic.sat" > /tmp/g2.sat &&
  /tmp/satori --audit --no-cache /tmp/g2.sat
/tmp/satori discover-extension --prove-impossible --max-copies 1 "$D/tensor_cubic.sat" > /tmp/one.sat &&
  /tmp/satori --audit --no-cache /tmp/one.sat
/tmp/satori discover-extension --prove-minimal "$D/tensor_cubic.sat" > /tmp/minimum.sat &&
  /tmp/satori --audit --no-cache /tmp/minimum.sat
/tmp/satori discover-extension --prove-impossible --copies 3 "$D/tensor_cubic.sat" > /tmp/three.sat &&
  /tmp/satori --audit --no-cache /tmp/three.sat
/tmp/satori discover-extension --prove-impossible --copies 2 --mixed "$D/tensor_sextic.sat" > /tmp/mixed.sat &&
  /tmp/satori --audit --no-cache /tmp/mixed.sat
/tmp/satori discover-extension --prove-minimal --dimension 45 "$D/tensor_quad.sat" > /tmp/d5.sat &&
  /tmp/satori --audit --no-cache /tmp/d5.sat
/tmp/satori discover-extension --mixed --prove-minimal "$D/tensor_adjoint.sat" > /tmp/a5.sat &&
  /tmp/satori --audit --no-cache /tmp/a5.sat
/tmp/satori discover-extension --simple --mixed --prove-minimal "$D/tensor_quartic.sat" > /tmp/c3.sat &&
  /tmp/satori --audit --no-cache /tmp/c3.sat
/tmp/satori discover-extension --prove-total "$D/tensor_quartic.sat" > /tmp/total.sat &&
  /tmp/satori --audit --no-cache /tmp/total.sat
/tmp/satori discover-extension --prove-input "$D/tensor_adjoint.sat" > /tmp/input.sat &&
  /tmp/satori --audit --no-cache /tmp/input.sat
/tmp/satori discover-extension --prove-input "$D/tensor_cubic.sat" > /tmp/cubic.sat &&
  /tmp/satori --audit --no-cache /tmp/cubic.sat
/tmp/satori discover-extension --prove-input "$D/tensor_decic.sat" > /tmp/decic.sat &&
  /tmp/satori --audit --no-cache /tmp/decic.sat
/tmp/satori discover-extension --mixed --unrestricted --prove-minimal "$D/tensor_quartic.sat" > /tmp/plane.sat &&
  /tmp/satori --audit --no-cache /tmp/plane.sat
/tmp/satori discover-extension --mixed --equivariant --prove-impossible "$D/tensor_cubic.sat" > /tmp/ordered.sat &&
  /tmp/satori --audit --no-cache /tmp/ordered.sat
/tmp/satori discover-extension --mixed --free-complement --prove-minimal "$D/tensor_cubic.sat" > /tmp/free.sat &&
  /tmp/satori --audit --no-cache /tmp/free.sat
/tmp/satori discover-extension --prove-impossible "$D/tensor_obstructions.sat" > /tmp/trace.sat &&
  /tmp/satori --audit --no-cache /tmp/trace.sat
/tmp/satori discover-extension "$D/tensor_sextic.sat" > /tmp/b2.sat &&
  /tmp/satori --audit --no-cache /tmp/b2.sat
/tmp/satori discover-extension "$D/tensor_twisted.sat" > /tmp/combined.sat &&
  /tmp/satori --audit --no-cache /tmp/combined.sat
/tmp/satori discover-extension --height 5 "$D/tensor_height5.sat" > /tmp/split.sat &&
  /tmp/satori --audit --no-cache /tmp/split.sat
/tmp/satori discover-extension --height 3 --max-copies 1 "$D/tensor_deepframe.sat" > /tmp/a3.sat &&
  /tmp/satori --audit --no-cache /tmp/a3.sat
SATORI_GC=1 /tmp/satori discover-exceptional "$D/roots_split.sat" > /tmp/graded.sat &&
  SATORI_GC=1 /tmp/satori --audit --no-cache /tmp/graded.sat
/tmp/satori prove "$D/hyperbolic.sat"
```

The [discovery benchmark](benchmarks/discovery/README.md) compares bare
`auto` and `prove` on 227 statement-only problems. It checks 661 explicit
witnesses including 597 lambda expressions, at least 15 intermediate
lemmas, 82 controls and seven variants missing individual premises.
A fresh audit checks the scripts and 181 reference identities.
The `--pivots` group adds 35 statement-only problems with 42 controls.
The additional experiments generate 96 exchange proofs, 238 action proofs,
370 invariant proofs, 533 algebra proofs, 927 root system proofs,
249 real Albert algebra proofs, 2,097 cubic proofs and 22,512 proofs in
the exceptional experiments. They check 4,883 reference identities and
reject 48 unsupported inputs across the structured discovery commands.
Run the suite with the release binary above.

```sh
ruby bits/tungsten-satori/benchmarks/discovery/run.rb /tmp/satori
```

The [history benchmark](benchmarks/history/README.md) runs 100 selected
statements in separate processes. It reports default-prelude proofs
and proofs needing the additional recurrence library separately.

```sh
ruby bits/tungsten-satori/benchmarks/history/run.rb /tmp/satori
```

### Measuring proof reconstruction

Run the [reconstruction benchmark](benchmarks/reconstruct.w) from the checkout
root with a release build.

```sh
bin/tungsten -o /tmp/satori-reconstruct --release --no-lto bits/tungsten-satori/benchmarks/reconstruct.w
/usr/bin/time -l /tmp/satori-reconstruct  # macOS, including peak resident memory
/tmp/satori-reconstruct --suite analysis  # isolate one group
```

The default run tries bare `auto` on 143 declarations and 32 invalid controls.

| `--suite` | Targets | Coverage |
|---|---:|---|
| `original` | 24 | Counted paths, descent, limit order and six Lean-derived cases |
| `structure` | 32 | Composition, iteration, list predicates, folds and sums |
| `algebra` | 18 | Groups, rings and real absolute values |
| `combinatorics` | 16 | Factorials and binomial coefficients |
| `analysis` | 10 | Finite sums, sequence limits and series |
| `series` | 16 | Cauchy products, truncation, vanishing orders and coefficient bounds |
| `modular` | 13 | Theta polynomials, the discriminant, translation and inversion |
| `fourier` | 14 | Half-period theta limits, modular inversion and separable Gaussians |

Each file starts in a fresh audited session with caches disabled. For a
default prelude module, the session loads only the preceding imports. The
benchmark tries each target before loading its proof, then checks the original
declaration to preserve the context for later targets. A missing or already
loaded target, an untrusted reconstruction or a proof of any of the four
invalid controls per suite fails the run.

The per-declaration time includes search and kernel checking. Import and
original proof replay time count only toward the process wall time. The
source-size metric estimates tactic tokens saved by replacing scripts with
`auto`. Compare the same open goals across builds as well as the unsuccessful
p95, since solving a slow case changes the sample. The unsuccessful sample
includes rejected controls, whose total time is also reported separately.
The report names attempts that overlapped a garbage collection. Their full
elapsed time stays in the results.

**Module cache.** A checked module is stored under a key made of its text, the text
of every module it imports, the prelude, and the checker that ran: the Satori sources,
and for a standalone binary its own bytes. After a change to any of these the module
is checked again. Only a module that checks with nothing but the prelude and its own
imports in scope is stored. One that uses a definition its importer happened to load
still works, but it is rechecked on every run, as is everything that imports it. Add the missing
`import` to make it cacheable. Changes to Tungsten's own `core/` and `runtime/` are
covered for a standalone binary only; use `--no-cache` after changing those.

## Declarations

| form | meaning |
|---|---|
| `-> f (x : ℕ) : ℕ := body` | definition (`def` also accepted) |
| `-> f : list α → ℕ` then `\| [] => 0` / `\| x :: xs => …` | structural recursion: patterns on one argument (ℕ: `0`, `n + 1`; lists: `[]`, `x :: xs`; constructors) |
| `+ name (binders) : stmt` then an indented tactic block | theorem (`theorem`/`lemma` also accepted) |
| `+ name : stmt := by tac; tac` | one-line theorem |
| `+ name : stmt := proof-term` | term proof |
| `@[simp] + name : …` | add to the simp set |
| `axiom name (binders) : stmt` | axiom (tagged on use) |
| `opaque c : τ` | declare an uninterpreted constant |
| `inductive t (α) \| c1 \| c2 (x : α) (r : t α)` | inductive type |
| `structure p := (x : ℚ) (y : ℚ)` | one-constructor type `p.mk` with projections `p.x`, `p.y` (also `v.x` on a variable) |
| `shape Mat (m n : ℕ) := ℕ → ℕ → ℂ` | dimension-carrying type: `Mat m n` is checked by the elaborator and erased to the right-hand side |
| `shape cmat.mul (n : ℕ) (A : Mat m n) (B : Mat n k) : Mat m k := A * B` | the dimensions of an existing constant, and optionally its notation |
| `import name` | load `prelude/name.sat` or `./name.sat` |
| `#check e`, `#eval e`, `#print n`, `#axioms n` | queries |

Types and constants cannot be redeclared. An `inductive` type is rejected if its
name, its recursor `NAME_rec`, or one of its constructors is already a type or
constant, including built-in ones such as `pair`. A later theorem or axiom may reuse
the name of an earlier one, and the name then refers to the later one.

A numeral at a type variable, such as `(1 : α)`, stands for some element of `α`.
Different numerals may be equal there, so `decide` settles `1 ≠ 2` only at ℕ, ℤ, ℚ and ℝ.

**Auto-bound variables.** Free lowercase names in a theorem statement are universally
quantified, so `+ comm : a + b = b + a` is fine. Binders before the colon may be
variables `(x : ℝ)` or hypotheses `(h : x > 0)`. The proof starts with all of them
introduced.

### Decreasing natural recursion

A unary natural-number definition with a zero case and a successor case
can call itself on an earlier index. Satori proves each index is at most
the predecessor using integer arithmetic. The [history table](prelude/well_founded.sat)
is defined by structural recursion and supplies a proved equation for
each lookup. Direct predecessor recursion still uses the usual recursor.

```satori
-> bits : ℕ → ℕ
  | 0 => 0
  | n + 1 => 1 + bits ((n + 1) / 2)
#eval bits 37
```

This evaluates to 6. [The examples](spec/decreasing.sat) also use two
recursive calls in one equation. Nested recursive indices and arbitrary
user-specified measures are outside this form.

Instance synthesis shares successful subgoals within one request, searches
local dictionaries first and skips cyclic candidates. Each request can
expand up to 256 uncached goals. See [nested product dictionaries
and shadowing](spec/instance_depth.sat).

## Terms

`fun x => e`, `∀ x y : τ, P`, `∃ x, P`, `∃! x, P`, bounded forms `∀ x ∈ S, P`,
`∀ i < n, P`, `∃ i ≤ n, P`; `¬ ∧ ∨ → ↔ = ≠ < ≤ > ≥ ∈ ∉ ⊆ ∪ ∩ ∘ ∣`, `+ - * / % ^`, chains
`a < b < c`; `if c then a else b`; `let x := v; e`; lists `[a, b]`, `x :: xs`,
`xs ++ ys`; tuples `(a, b)`; sets `{x | P x}`, `{a, b}`; `|x|`; `(e : τ)`, which
inserts the coercions ℕ→ℤ→ℚ→ℝ; `∑ i < n, f i`, `∑ x ∈ l, f x`, `∏`; projections
`h.1 h.2 h.mp h.mpr h.symm`; `(by tac)` inside proof terms. Types: `ℕ ℤ ℚ ℝ Prop`,
`α → β`, `α × β`, `list α`, `set α`, with Greek letters as type variables. Numerals
default to ℕ (decimals to ℚ).

A named predicate keeps its ordinary proof constructors and projections.
For `h : x ∈ Icc a b`, `h.1` proves `a ≤ x` and `h.2` proves `x ≤ b`.
Given the bounds, `⟨lo,hi⟩` proves membership. The same syntax works through
user-defined conjunctions, and `⟨w,hw⟩` supplies a witness for a named existential.

A hypothesis is used through its definition. With `-> all_pos (f : ℕ → ℝ) : Prop := ∀ n, 0 < f n`
and `h : all_pos f`, the term `h 3` proves `0 < f 3`, `apply h` closes a goal `0 < f k`, and
`intro n` opens a goal `all_pos g`; no `unfold` and no accessor lemma is needed. Arguments reach
through several layers of definitions and through definitions that only appear after earlier
arguments are supplied. `left`, `right`, `use`, `constructor`, `obtain` and `rw [h x]` see through
a definition in the same way. [Examples](spec/through_definitions.sat)

An argument of a theorem can be given by name: `thm (hbc := h2) (c := z)`. Quantified variables
are named as in the statement and hypotheses by their binder names. Named arguments may come in
any order and anywhere among the others; the remaining arguments fill the binders that were not
named, in order, and variables are inferred from the proofs as usual. In `have h := thm (hbc := h2)`
the hypotheses that were skipped stay hypotheses of `h`; `apply thm (hbc := h2)` opens them as
goals. A local hypothesis has names for its quantified variables only.
[Examples](spec/named_arguments.sat)

### Sets, functions and quantifiers

A `set α` is a predicate. The default prelude supplies `∪`, `∩`, `⊆`, `set.empty`,
`set.univ`, `set.singleton`, `set.compl`, `set.diff`, `set.image`, `set.preimage` and
`set.range`. Function composition uses `∘`, so `(g ∘ f) x` simplifies to `g (f x)`.

```satori
+ distribute (A B C : set α) : A ∩ (B ∪ C) = A ∩ B ∪ A ∩ C := by auto
+ adjoint (f : α → β) (A : set α) (B : set β) :
    set.image f A ⊆ B ↔ A ⊆ set.preimage f B := by auto
+ choose_values (P : α → β → Prop) (h : ∀ x, ∃ y, P x y) :
    ∃ f : α → β, ∀ x, P x (f x) := by auto
```

`auto` introduces fresh arguments for function equalities, specializes local
facts at relevant points and checks the remaining logic with the kernel.
An existential premise supplies a witness local to its branch. A family of
existence proofs can supply a function, preserving the guards on each input.
When a proof needs a specific witness, use `choose f hf using h` or `use`.
Search is bounded. Failure alone says nothing about validity.

For a false inclusion such as `A ∪ B ⊆ A`, Satori can report
`A = set.empty, B = set.univ`. It checks every original premise and hint
and proves the negation of the instantiated goal before reporting the model.

| Import | Additional lemmas |
| --- | --- |
| [`finite_set`](prelude/finite/set.sat) | Finite list covers, indexed unions, images and preimages under injective maps. |
| [`set_algebra`](prelude/set_algebra.sat) | Rewrites for unions, complements, differences, images and preimages. Injectivity suffices for images to preserve intersections. |
| [`set_indexed`](prelude/set_indexed.sat) | Indexed unions and intersections, their bounds, De Morgan's laws and complete distributivity. |
| [`quantifiers`](prelude/quantifiers.sat) | Monotonicity, congruence, binder exchange and bounded quantifier laws. |
| [`choice`](prelude/choice.sat) | Guarded choices, paired witnesses and functions selecting examples or counterexamples. |
| [`function_inverse`](prelude/function_inverse.sat) | A chosen inverse and separate cancellation laws under injectivity and surjectivity. |
| [`set_fixed_point`](prelude/set_fixed_point.sat) | Knaster–Tarski for monotone operators on sets, bounds and duality by complementation. |
| [`cardinality`](prelude/cardinality.sat) | Cantor's diagonal argument, Lawvere's fixed-point theorem and Cantor–Schröder–Bernstein. |
| [`reachability`](prelude/reachability.sat) | Directed paths, closed sets separating vertices and a least fixed point for reachability. |
| [`dependent_choice`](prelude/dependent_choice.sat) | Infinite paths, their greatest fixed point, and induction for terminating relations. |
| [`ranking`](prelude/ranking.sat) | Ranking functions, termination, finite reachable sets, terminal states and König’s lemma. |
| [`confluence`](prelude/confluence.sat) | Common descendants, diamonds, Newman’s lemma and unique normal forms. |
| [`normalization`](prelude/normalization.sat) | Invariants, canonical representatives, weak normalization and separation of states. |
| [`descent`](prelude/descent.sat) | Random descent, termination under a diamond and exact path lengths. |

For example, the two injections below determine a bijection. The proof
uses a least fixed point to split the domain and chooses one partner for
each element. The kernel checks that the partners are unique and that
every element of the codomain occurs.

```satori
import cardinality
+ compare (f : α → β) (g : β → α) (hf : function.injective f)
    (hg : function.injective g) : ∃ h : α → β, function.bijective h := by auto
#axioms compare
```

Given `e : A = B`, `congrArg set.compl e` proves `set.compl A = set.compl B`.
Satori can infer the element type from `e`. Given `h : f = g`, `congrFun h x`
proves `f x = g x`. Both `rfl` and `exact rfl` can expose an equation behind
a named predicate such as `x ∈ set.singleton x`. The `assumption` tactic also recognizes a named
property and its defining formula, such as `set.monotone F` and
`∀ A B, A ⊆ B → F A ⊆ F B`.

See the [cardinality proofs](spec/cardinality.sat), [set proofs](spec/set_logic.sat),
[negative controls](spec/set_logic_failure.sat) and
[independent checks of sets and quantifiers](spec/auto_set_algebra.py).

### Directed paths and termination

After `import graph`, `auto` can join edges and previously proved paths.
It searches breadth first and replays a shortest path through the local
facts. Equalities can identify two endpoints, including under a function.

```satori
import graph
+ join (R : α → α → Prop) (a b c d : α)
    (first : R a b) (same : b = c) (rest : reachable R c d) :
    reachable R a d := by auto
```

For a general relation `R`, supply `∀ x y z, R x y → R y z → R x z` to
chain positive-length paths. A cycle can prove `R x x`. A missing edge
does not prove non-reachability. To rule out a path, use
`reachable.not_of_closed` with a set that contains the start, excludes the
destination and is preserved by each step. See the [examples](spec/reachability.sat)
and [independent graph checks](spec/auto_relation_paths.py).

```satori
import ranking
+ finite (R : α → α → Prop) (a : α) (rank : α → ℕ)
    (smaller : ∀ x y, R x y → rank y < rank x) :
    ¬∃ f : ℕ → α, f 0 = a ∧ ∀ n, R (f n) (f (n + 1)) := by auto
```

With `import ranking`, `auto` can also find the measure. In this example
the first step trades one unit of `p` for one of `q`, and the second
drains `q`. The rank `2 * p x + q x` drops by at least one either way.

```satori
import ranking
+ rank_transfer (R : α → α → Prop) (p q : α → ℕ)
    (step : ∀ x y, R x y → (p y + 1 = p x ∧ q y = q x + 1) ∨ (p y = p x ∧ q y < q x)) :
    ∃ rank : α → ℕ, ∀ x y, R x y → rank y < rank x := by auto
```

For constant offsets, `auto` solves directly for nonnegative weights.
For variable transfers it can also solve for the combination of facts
that proves each decrease. Both searches use exact rational arithmetic,
clear denominators and replay the proof in the kernel. They consider
up to eight counters, six distances to bounds and eight branches.

For example, the first branch below spends `t x` units of remaining room
and adds at most `13 * t x` to the queue. The second drains the queue.

```satori
import ranking
+ rank_spend_room (R : α → α → Prop) (p q t : α → ℕ) (N : ℕ)
    (step : ∀ x y, R x y → p x ≤ N ∧
      ((0 < t x ∧ p y = p x + t x ∧ q y ≤ q x + 13 * t x) ∨
       (p y = p x ∧ q y < q x))) :
    ∃ m : α → ℕ, ∀ x y, R x y → m y < m x := by auto
```

One rank is `(14 * N + q x + 1) - 14 * p x`. The extra unit pays for
the last step allowed at `p x = N`, even if the next value overshoots
the bound. `relation.terminating_of_gap` gives this argument directly
when both endpoints of a decreasing gap can move.

The bound can also be a separate hypothesis such as `∀ x, p x ≤ N`.
For a counter on Boolean states, `relation.bool_bound` supplies the
bound `p True + p False`. In either case, a strictly increasing counter
gives a decreasing amount of room.

A counter can stop contributing to the rank when a guard turns off.
In the following example, a step can reset `p` to any value at least
`N` as long as it decreases `q`.

```satori
import ranking
+ rank_guarded_threshold (R : α → α → Prop) (p q : α → ℕ) (N : ℕ)
    (step : ∀ x y, R x y → (N ≤ p y ∧ q y < q x) ∨
      (p x < N ∧ p y < p x ∧ q y ≤ q x + 17)) :
    ∃ m : α → ℕ, ∀ x y, R x y → m y < m x := by auto
```

One rank is `18 * (if p x < N then p x + 1 else 0) + q x`. The first
branch sets the conditional term to zero. On the second branch it
falls by at least one, enough to cover the increase in `q`. Changing
`p x < N` to `p x ≤ N` allows a cycle. For `N = 1`, the two branches
can alternate between `(p, q) = (0, 1)` and `(1, 0)`.

The search tries up to four source conditions per coordinate. For
each branch it proves that the source satisfies the condition or the
destination fails it. The prelude rules `relation.guarded_change` and
`relation.guarded_exit` then give bounds on the conditional counters.
When both facts hold, `relation.guarded_leave` uses the extra unit to
prove a strict decrease even if the counter starts at zero. The same
approach works for a flag `P x` with a reset to `¬P y`.
If a single condition is insufficient, `auto` can combine several
independently guarded counters in one weighted sum. For example,
`rank_guarded_triple` in [the ranking examples](spec/ranking.sat)
has three flags. Each step spends one resource and turns off the
other two, so the sum of the three conditional terms decreases.

When different counters control each step, `auto` can use a maximum
or minimum. A maximum falls if every new value is below some old
value. A minimum falls if every old value has a smaller new value.
The search can scale and shift the counters to handle literal offsets
of up to one million on either side of a comparison.

```satori
import ranking
+ rank_shifted_peak (R : α → α → Prop) (p q : α → ℕ)
    (step : ∀ x y, R x y → (p y < p x ∧ q y ≤ p x + 37) ∨ (p y + 38 ≤ q x ∧ q y < q x)) :
    ∃ m : α → ℕ, ∀ x y, R x y → m y < m x := by auto
```

Here `max (2 * p x + 75) (2 * q x)` drops by at least one. The first
branch bounds both new terms strictly below `2 * p x + 75`. The second
bounds them below `2 * q x`. The search checks each bound before
combining them.

The comparisons can also pass through a temporary value.

```satori
import ranking
+ chain_fork (R : α → α → Prop) (p q : α → ℕ)
    (h : ∀ x y, R x y → ∃ n, p y ≤ n ∧ q y ≤ n ∧ (n < p x ∨ n < q x)) :
    relation.terminating R := by auto
```

Here `n` may depend on the step. Both new counters are at most `n`,
which is strictly below the old maximum. The rank is simply
`max (p x) (q x)`. Search keeps witnesses local to the branch that
introduced them. It can also follow comparisons through an updated
counter or an intermediate state on a path.

On each branch, `auto` chains up to 12 comparisons and retains up
to 12 additional bounds between the endpoints. Equalities work in
either direction. The kernel checks each derived inequality and any
contradiction used to eliminate a branch. If a loop repeats, Satori
can report the natural witnesses for each step along with the counters.

The search also tries maxima of minima. In this loop two counters
fall below both of their old values. The third can reset freely.

```satori
import ranking
+ rank_compact (R : α → α → Prop) (p q r : α → ℕ)
    (step : ∀ x y, R x y →
      max (p y) (q y) < min (p x) (q x) ∨
      max (p y) (r y) < min (p x) (r x) ∨
      max (q y) (r y) < min (q x) (r x)) :
    ∃ m : α → ℕ, ∀ x y, R x y → m y < m x := by auto
```

The rank is the median, the largest of the three pairwise minima.
Every new pair contains a counter that fell below the old minimum of
the chosen pair. So all three new minima are below the old median.
To discover such ranks, `auto` starts with all counters and follows
their bounds backwards through each branch. It checks at most 255
nonempty subsets of eight counters and discards redundant supersets.
The search with offsets keeps up to 63 groups in each direction. If
that limit is reached, `auto` can still try an affine rank.

These groups can also have different offsets. In this example either
`q` or `r` can reset, while `p` can increase by as much as 37.

```satori
import ranking
+ rank_indirect (R : α → α → Prop) (p q r : α → ℕ)
    (step : ∀ x y, R x y → (p y < p x ∧ q y + 38 ≤ p x) ∨
      (p y ≤ q x + 37 ∧ p y ≤ r x + 37 ∧ r y + 38 ≤ p x)) :
    relation.terminating R := by auto
```

One rank is `max (2 * p x) (min (2 * q x + 75) (2 * r x + 75))`.
On both branches the new minimum is at most `2 * p x - 1`. On the
first branch `2 * p y` also falls below `2 * p x`. On the second it
falls below the old minimum. The search also tries the dual construction,
a minimum of shifted maxima.

If a flag determines which counter is active, the other counter can
reset freely. Give the flag at both endpoints of each branch.

```satori
import ranking
+ rank_switch (R : α → α → Prop) (P : α → Prop) (p q : α → ℕ)
    (step : ∀ x y, R x y →
       (P x ∧ ¬P y ∧ q y ≤ p x + 37) ∨
       (¬P x ∧ P y ∧ p y + 38 ≤ q x)) :
    ∃ m : α → ℕ, ∀ x y, R x y → m y < m x := by auto
```

One rank is `if P x then 2 * p x + 75 else 2 * q x`. On the first
branch the new value is at most `2 * p x + 74`. On the return it is
strictly below `2 * q x`. Replacing 38 with 37 permits a cycle between
the true mode with both counters zero and the false mode with both
counters 37. Before reporting such a cycle, `auto` checks each edge
against the original transition law.

You can also give the two transitions separately. The guard may come
before or after the edge.

```satori
import ranking
+ rank_guarded_laws (R : α → α → Prop) (P : α → Prop) (p q : α → ℕ)
    (on : ∀ x y, R x y → P x → ¬P y ∧ q y ≤ p x)
    (off : ∀ x y, R x y → ¬P x → P y ∧ p y < q x) :
    relation.terminating R := by auto
```

The same proof works with a single conditional update
`if P x then ¬P y ∧ q y ≤ p x else P y ∧ p y < q x`. A flag equation
such as `P y ↔ ¬P x` lets `auto` resolve tests at both endpoints,
including tests inside counter expressions. Repeated tests share a
decision within a branch. General search considers up to eight
branches. With a mode selector at both endpoints, a single strict
rank can cover up to 16 branches.

Natural labels such as `pc x = 2 ∧ pc y = 7` work too. For simple
transfers the solver assigns an offset to each of up to eight modes.
When several bounds compete, it tries to use the same counter on
all edges entering and leaving a mode. It can backtrack if a choice
fails to decrease around a cycle. It can also solve for different
linear weights in each mode.

A mode may need several counters at once. In
[`rank_mode_max`](spec/ranking.sat), the active maximum is
`max (p x) (q x)` when `P x` holds and `max (r x) (s x)` otherwise.
The first transition lets the active maximum rise by 7 and the
return transition lowers it by at least 8. The inactive counters
can reset freely. A decreasing rank is

```satori
if P x then 2 * max (p x) (q x) + 15 else 2 * max (r x) (s x)
```

For a maximum, each new counter needs a bound from an old counter.
For a minimum, each old counter needs a bound on some new counter.
`auto` tries both directions, with separate offsets for up to 24
distinct pairs of modes and counters. If a loop can repeat, the
diagnostic can show individual counter values at each step. Satori
checks the full transition law before reporting the loop.

The choice of maximum or minimum can itself change. In
[`rank_mode_max_min`](spec/ranking.sat), the smaller of the new counters
`r` and `s` can exceed the old maximum of `p` and `q` by up to 7.
On the return step, both new counters must fall at least 8 below
both old ones. One rank is

```satori
if P x then 2 * max (p x) (q x) + 15 else 2 * min (r x) (s x)
```

After doubling, the active value rises by at most 14 on the first
step and falls by at least 16 on the second. The offset of 15 makes
the rank drop on each step.
The search also handles a median in one mode and a single counter
in another. It follows bounds between groups in adjacent modes
and considers at most 63 distinct groups per search direction.

The prelude also supports an abstract set of possible values `A x`.
With `relation.terminating_of_simulation`, every state needs a
starting value, and each old value must lead to a new one along a
terminating relation. For `relation.terminating_of_bounded_values`,
the values are naturals. Each set must be nonempty and bounded
above, and each new value must lie below some old value.

`relation.terminating_of_groups` allows each active group to have
many possible natural values. Each state needs at least one active
group and a common bound covering one value from each active group.
For every new group, choose an old group whose every value has a
smaller successor in the new group. The bound can then decrease
even when the groups themselves are infinite.

If every step `R x y` factors through some `i` with `A x i` and
`B i y`, it suffices to prove termination on the intermediate states.
For `relation.terminating_of_factorization`, show that `B i y` and
`A y j` imply a step from `i` to `j` in a terminating relation.
The intermediate states may have a different type.
`relation.terminating_comp_iff` proves that the two compositions of
`A` and `B` terminate together.

Suppose a loop alternates between labels 0 and 1, then hands off to
a second loop on labels 2 and 3. If there is no way back, the handoff
can reset every counter. In [`rank_modes_reset`](spec/ranking.sat),
`auto` builds a lexicographic pair. The first coordinate encodes the
set of reachable labels as a bit mask. It stays constant within each
loop and drops on the handoff. The second coordinate only needs to
decrease within each loop. An acyclic graph needs just the first
coordinate, which the kernel can check by evaluating literal comparisons.

For a one-way handoff between two terminating relations, the prelude rule
`relation.terminating_of_phases` lets the handoff reset the second
phase without requiring a numeric rank for either phase. With
`relation.terminating_of_guarded_phases`, give separate laws for
steps within the first phase and steps starting in the second.
The latter must establish that the second phase cannot be left.
For an indexed family of terminating relations `S i`, use
`relation.terminating_of_indexed_phases` when the phase number
decreases on each handoff. `relation.terminating_of_components`
allows any terminating relation on the labels. Both rules require
a step staying at label `i` to follow `S i`.

When a step can reset other counters arbitrarily, `auto` can build a
lexicographic ranking. It finds a measure that never increases, removes
the branches where that measure strictly decreases, and repeats on the
remaining branches. For example, either `p` or `q` can pay for a reset
of `r`. The pair `(p x + q x, r x)` orders all three steps.

```satori
import ranking
+ rank_combined_witness (R : α → α → Prop) (p q r : α → ℕ)
    (step : ∀ x y, R x y → (p y < p x ∧ q y ≤ q x) ∨
      (p y ≤ p x ∧ q y < q x) ∨ (p y = p x ∧ q y = q x ∧ r y < r x)) :
    ∃ f : α → ℕ × ℕ, ∀ x y, R x y →
      relation.lex relation.descending relation.descending (f x) (f y) := by auto
```

For `relation.terminating R` or the absence of infinite paths, the search
chooses the number of coordinates. For an explicit witness, it respects
the requested type. Use right-nested `relation.lex` with `relation.descending`
for tuples of up to eight naturals.

For a single natural rank, a reset needs a bound. If `p` drops and
`q y ≤ N`, the rank `(N + 1) * p x + q x` works. The bound only needs
to hold on that branch. It can also depend on the counters.

```satori
import ranking
+ reset_target (R : α → α → Prop) (p q : α → ℕ) (f : ℕ → ℕ)
    (step : ∀ x y, R x y → (p y < p x ∧ q y = f (p y)) ∨ (p y = p x ∧ q y < q x)) :
    ∃ m : α → ℕ, ∀ x y, R x y → m y < m x := by auto
```

Here `f` can be nonmonotone. Since `p y < p x`, summing `f` from zero
through `p x + q x` bounds the reset. The [ranking prelude](prelude/ranking.sat)
proves this bound and supplies `relation.rank_of_resets` for resets
bounded by any function of `p x + q x`. The proof uses the sum symbolically.

`auto` can fold up to eight counters into one natural rank. Each reset
can depend on the current counter's source value and on earlier counters
at either endpoint. Simultaneous resets can share inputs.

```satori
+ bound_joint (R : α → α → Prop) (p q r s : α → ℕ) (f : ℕ → ℕ → ℕ)
    (step : ∀ x y, R x y →
      (p y < p x ∧ q y ≤ f (r y) (s y) ∧ r y ≤ p y ∧ s y ≤ q x) ∨
      (p y ≤ p x ∧ q y < q x)) :
    ∃ m : α → ℕ, ∀ x y, R x y → m y < m x := by auto
```

Here both inputs of `f` range over finite sets. The prelude theorem
`relation.bound_via` bounds one argument at a time by a finite sum.
Repeated occurrences of an input share one sum. Pointwise bounds like
`∀ x, r x ≤ N` and bounds on a local existential witness also work.
The search follows up to 24 relevant intermediate bounds per expression.
A cycle like `q y ≤ f (q y)` needs an independent bound.

For unrestricted resets, ask for a tuple or prove termination directly.
A diagnostic beginning with `no natural rank in this model` describes
a relation where `A` can step to any `B(n)`, and `B(n+1)` steps to `B(n)`.
All paths end, yet the rank at `A` would have to exceed every natural
number. The diagnostic gives the values of the counters at each state.
It describes one interpretation of the hypotheses.

If the hypotheses permit an infinite execution, `auto` may show a
self-loop, a cycle, or a sequence of updates that can repeat forever.
For example, the following run has a million steps per round.

```text
counterexample: repeat (p, q) from (999999, 0) by 999999 × (-1, 1) then 1 × (1000000, -999999), net (1, 0)
```

The first block moves all 999,999 units from `p` to `q`. The last
step restores `q` to zero and leaves `p` one unit higher than it
started. For affine comparisons, checking the first and last steps
of each block and the change per round suffices to verify the original
transition law for every step. A diagnostic describes a model of the
hypotheses. A failed search alone leaves termination undecided.
See the [independent counter checks](spec/auto_ranking.py).

Sometimes a counter falls only after several consecutive steps.
`auto` recognizes chains of up to eight edges, joined by `∧` or given
as successive premises. For instance, the following law constrains
the endpoints of each three-edge path.

```satori
import ranking
+ rank_three_witness (R : α → α → Prop) (p : α → ℕ)
    (progress : ∀ x y z w, (R x y ∧ R y z) → R z w → p w < p x) :
    ∃ m : α → ℕ, ∀ x y, R x y → m y < m x := by auto
```

Here `p` can increase on individual edges. Every three steps consume
at least one unit of `p`, so paths from `x` have length at most
`3 * p x + 2`. The longest path from each state gives a new rank `m`
that decreases on **every** edge. `relation.rank_of_steps` proves the
general result for any fixed length.

A proof can use shorter laws on any consecutive part of the path,
including overlapping pairs of edges. For example, if `p` never increases
and either the first or the second edge strictly lowers it, then
`p` decreases over every two edges. `relation.steps_nonincreasing` lifts
a one-step weak bound to a path of any length.

Use `relation.steps R k x y` for a path with exactly `k` edges.
Different counters may change at different intervals.

```satori
import ranking
+ step_split (R : α → α → Prop) (p q : α → ℕ) (k l : ℕ)
    (a : ∀ x y, relation.steps R k x y → q y ≤ p x + 17)
    (b : ∀ x y, relation.steps R l x y → p y + 18 ≤ q x) :
    ∃ m : α → ℕ, ∀ x y, R x y → m y < m x := by auto
```

After `k` edges, `q` is at most the initial `p + 17`. After another
`l` edges, `p` is at least 18 below that value of `q`. Thus `p` falls
over `k + l` edges. The search follows up to 32 unconditional bounds
between counters and checks the selected inequalities at the actual
intermediate states. Changing 18 to 17 permits a self-loop with
`p = 0` and `q = 17`. For simple bounds, the checker looks for one
assignment that satisfies every stride.

For termination and no-path goals, the lengths can depend on the
state at the start of **each** segment. On an infinite path,
`relation.steps_infinite` lets the proof take the next jump and
retain an infinite continuation. A strict decrease around the
circuit would then repeat forever. For a single law of the form
`∀ x y, relation.steps R (k x) x y → S x y`, it suffices that `S`
terminates.

A natural rank needs enough control over the lengths to bound all
paths from a given starting state. The jump length may grow with the
current counter. For instance, `f` and `g` below can be arbitrary
functions, even nonmonotone ones.

```satori
import ranking
+ cap_nested (R : α → α → Prop) (p q k l : α → ℕ) (f g : ℕ → ℕ)
    (a : ∀ x, k x ≤ f (p x)) (b : ∀ x, l x ≤ g (q x))
    (first : ∀ x y, relation.steps R (k x) x y → q y ≤ p x + 17)
    (last : ∀ x y, relation.steps R (l x) x y → p y + 18 ≤ q x) :
    ∃ m : α → ℕ, ∀ x y, R x y → m y < m x := by auto
```

If the initial `p` is at most `B`, the first jump takes at most the
largest value of `f` on `0…B`. The second starts with `q ≤ B + 17`, so
the same reasoning bounds its length using `g`. Together they lower
`p` by at least one. Induction now bounds the total path length.
`relation.reserve_jump` keeps enough edges for the next jump, and
`relation.rank_of_reserved_progress` turns the decrease into a rank.

For each jump, `auto` looks for a bound in terms of its **source**
counter. It accepts a constant cap, a length such as `f (p x) + 1`,
or pointwise inequalities such as `k x ≤ l x ∧ l x < f (p x)`.
The same search handles a jump of length `f (k x) (l x)` when both
arguments have bounds in terms of the source counter. For example,
`k x ≤ g (l x)` and `l x ≤ p x` suffice. A bound on an unrelated
counter can still allow arbitrarily long paths from a single state.
See [jumps_without_rank](spec/ranking.sat).

A state above all natural numbers can first jump to any natural number
and then descend. Every path ends, yet no single natural number bounds
all path lengths from that state. `relation.no_natural_rank` proves the
obstruction and `relation.pair_rank` supplies a lexicographic pair.
More generally, `relation.no_universal_rank` constructs a counterexample
to each fixed terminating target relation. See the [ranking proofs](spec/ranking.sat).

### Finite branching and infinite paths

A terminating relation has a natural rank if every state has only
finitely many successors. The list of candidates can vary with the
state, include duplicates and contain states that are never reached.
In the first example, `q` can grow without a stated bound when `p`
decreases. The list `out x` still gives `auto` enough information to
prove a single natural rank.

```satori
import ranking
+ branch_lex (R : α → α → Prop) (p q : α → ℕ) (out : α → list α)
    (cover : ∀ x y, R x y → y ∈ out x)
    (down : ∀ x y, R x y → p y < p x ∨ (p y ≤ p x ∧ q y < q x)) :
    ∃ m : α → ℕ, ∀ x y, R x y → m y < m x := by auto
```

The [finite set prelude](prelude/finite/set.sat) defines `set.finite P`
by a list covering all elements that satisfy `P`. The ranking prelude
defines `relation.finitely_branching R` as `∀ x, set.finite (R x)`.
To establish this, `auto` can use determinism, a finite list of all
states, or a transition law. In a law, a list, an equation fixing the
successor, or an upper bound on a natural successor suffices. Either
side of a conjunction can supply the bound. Both sides of a disjunction
must supply one.

The same hypothesis gives König’s lemma. Arbitrarily long paths
from one state guarantee an infinite path from that state.

```satori
+ branch_stream_long (R : α → α → Prop) (a : α) (out : α → list α)
    (cover : ∀ x y, R x y → y ∈ out x)
    (paths : ∀ n, ∃ m, n ≤ m ∧ relation.has_path R m a) :
    ∃ f : ℕ → α, f 0 = a ∧ ∀ n, R (f n) (f (n + 1)) := by auto
```

`relation.koenig` takes `∀ n, relation.has_path R n a`. The search also
accepts `∀ n, ∃ y, relation.steps R n a y` and the weaker-looking
hypothesis above, since every longer path has a prefix of length `n`.

A unique *predecessor* still allows one root with a separate branch
of every positive finite length. In the diagnostic `A → B(n,n)`,
each branch continues down to `B(n,0)`. All paths end, but a natural
rank for `A` would have to exceed every `n`. Satori reports this model
only when it can check all the premises under the same interpretation.

### Indexed choices and finite paths

The list of successors can be implicit. For example, choose a label
from a list and then choose an integer up to the limit for that label.
Both choices have finite ranges even if the limits vary arbitrarily.

```satori
import ranking
+ fiber_nested (R : α → α → Prop) (states : α → list β) (k : β → ℕ) (g : β → ℕ → α)
    (wf : relation.terminating R)
    (law : ∀ x y, R x y → ∃ z ∈ states x, ∃ i, i ≤ k z ∧ g z i = y) :
    ∃ m : α → ℕ, ∀ x y, R x y → m y < m x := by auto

+ fiber_radius (R S : α → α → Prop) (k : α → ℕ) (fs : relation.finitely_branching S)
    (law : ∀ x y, R x y → ∃ n, n ≤ k x ∧ relation.steps S n x y) :
    relation.finitely_branching R := by auto
```

The first proof uses `set.finite_bind`, which says that a finite union
of finite sets is finite. The search checks the index bound separately
from the possible destinations for each index. An index bound like
`i ≤ k y` depends on the destination itself, so it cannot justify this
step. If the destination already has an independent finite cover,
the index can be unrestricted.

The second proof uses `relation.branching_steps`. From a given state
a finitely branching relation has finitely many endpoints at each
fixed distance. A finite range of distances therefore gives another
finite cover. Allowing all distances can yield infinitely many endpoints.

`auto` can also transfer a bound such as `code y < k x` back to the state
`y` when given `function.injective code`. Without injectivity a code
may send every state to zero. The disjoint branches above then give a
counterexample to a natural rank even though the codes are bounded.
See [the examples and controls](spec/ranking_failure.sat) for cases where
additional hypotheses prevent the solver from reporting that model.

### Reachable states and termination

`reachable R a y` includes the zero-step path from `a` to itself.
If each state has finitely many successors and every path from `a`
ends, only finitely many states are reachable from `a`. If all you
need is a reachable state with no outgoing edge, termination alone
suffices. These two examples use the same lexicographic descent.

```satori
import ranking
+ closure_lex (R : α → α → Prop) (a : α) (out : α → list α) (p q : α → ℕ)
    (cover : ∀ x y, R x y → y ∈ out x)
    (drop : ∀ x y, R x y → p y < p x ∨ (p y ≤ p x ∧ q y < q x)) :
    set.finite (reachable R a) := by auto

+ closure_terminal_lex (R : α → α → Prop) (a : α) (p q : α → ℕ)
    (drop : ∀ x y, R x y → p y < p x ∨ (p y ≤ p x ∧ q y < q x)) :
    ∃ y, reachable R a y ∧ ∀ z, ¬R y z := by auto
```

The first proof uses induction over the terminating relation. For a
state `x`, the reachable states consist of `x` and the union of the
sets reachable from its successors. The [finite-set lemma](prelude/finite/set.sat)
`set.finite_bind_on` needs a finiteness proof only for actual successors.
Extra entries in a covering list can have infinitely many descendants.

A cycle can still have a finite reachable set. In this case `auto` can
use a finite invariant containing the start and closed under steps.
It also recognizes a nonincreasing natural-valued measure when the
measure is injective. A counterexample to termination alone cannot
refute either kind of bound.

Conversely, if every finite list misses a reachable state and branching
is finite, there is an infinite path from the start.

```satori
+ closure_escape (R : α → α → Prop) (a : α) (out : α → list α)
    (many : ∀ xs : list α, ∃ y, reachable R a y ∧ y ∉ xs)
    (cover : ∀ x y, R x y → y ∈ out x) :
    ∃ f : ℕ → α, f 0 = a ∧ ∀ n, R (f n) (f (n + 1)) := by auto
```

The hypothesis `¬set.finite (reachable R a)` also works. Without finite
branching, a root can have a separate branch of every positive finite
length. Infinitely many states are then reachable, yet every path ends.
The [negative examples](spec/ranking_failure.sat) check that a diagnostic
about this model uses the right starting state and direction of travel.

### Confluence and unique normal forms

Two states are **joinable** if both can reach a common state.
A relation is **confluent** if any two paths from the same start
have joinable endpoints. With `import confluence`, `auto` accepts
both `relation.joinable R y z` and the existential shown below.

```satori
import confluence
+ diamond_join (R : α → α → Prop) (x y z : α) (square : relation.diamond R)
    (left : reachable R x y) (right : reachable R x z) :
    ∃ u, reachable R y u ∧ reachable R z u := by auto

+ unique_normal_form (R : α → α → Prop) (x : α) (p : α → ℕ)
    (drop : ∀ a b, R a b → p b < p a)
    (local : relation.locally_confluent R) :
    ∃! y, reachable R x y ∧ ∀ z, ¬R y z := by auto
```

The first proof uses the diamond property. Two immediate successors
either coincide or each take one step to a common state. This works
even with cycles. Local confluence allows arbitrary paths to that
state. To extend it to longer forks, the second proof uses the
decreasing measure and [Newman’s lemma](prelude/confluence.sat).
Termination from the particular start also suffices for uniqueness.
Neither proof requires finite branching.

Search first looks for a common descendant in the given edges and
paths. It minimizes the total number of facts used and treats a
zero-step path as free. If necessary, it tries common ancestors with
a proof of confluence at that ancestor. Global confluence also lets
it follow a path that changes direction several times.

With only positive edge and path hypotheses over a free relation,
two disjoint forward closures give a counterexample. Additional
premises can invalidate that graph. For supported confluence and
termination hypotheses, the solver can instead exhibit two separate
components. See the [proofs](spec/confluence.sat) and
[negative controls](spec/confluence_failure.sat).

### Invariants and normal forms

If every step preserves a value, so does every path. This works for
values of any type. Two states with different values cannot reach a
common state. For the converse, it suffices that the value is itself
a state reachable from the input.

```satori
import normalization
+ loop_safe (R : α → α → Prop) (f : α → α)
    (land : ∀ x, reachable R x (f x)) (keep : ∀ x y, R x y → f x = f y) :
    relation.confluent R := by auto

+ same_result (R : α → α → Prop) (f : α → α) (x y : α)
    (norm : relation.normalizer R f) (path : reachable R x y)
    (done : ∀ z, ¬R y z) : f x = y := by auto

+ different_results (R : α → α → Prop) (code : α → β) (x y : α)
    (keep : ∀ a b, R a b → code a = code b) (apart : code x ≠ code y) :
    ¬relation.joinable R x y := by auto
```

The first two hypotheses together define `relation.canonical R f`.
Such a function is idempotent and two states are joinable exactly
when their representatives agree. A `relation.normalizer R f` also
returns terminal states. For example, a state with a self-loop and
one edge to a sink has a normal form even though the self-loop can
run forever.

The [normalization prelude](prelude/normalization.sat) proves that
a normalizer exists exactly when the relation is confluent and each
state has a path to some terminal state (`relation.weakly_normalizing`).
An ordinary termination proof, including a synthesized rank, supplies
the second condition. Unique terminal descendants at every start also
suffice to prove confluence.

`auto` combines invariant equalities from steps, paths and joins with
the equations already in scope. It can use a disequality under another
function to prove separation. The [examples](spec/normalization.sat)
and [controls](spec/normalization_failure.sat) illustrate where each
hypothesis is needed.

### Paths of a specified length

`import counted_paths` gives `auto` rules for chaining edges and counted
paths, taking a prefix and finding the state at a chosen split. For example,
the first proof cuts a path one edge past the known intermediate state.

```satori
import counted_paths
+ cut_after_one (R : α → α → Prop) (x y z : α) (m n : ℕ)
    (a : relation.steps R m x y) (b : relation.steps R (n + 1) y z) :
    ∃ p, relation.steps R (1 + m) x p ∧ relation.steps R n p z := by auto

+ round_trips (R : α → α → Prop) (x y : α) (k : ℕ)
    (a : R x y) (b : R y x) : relation.steps R (2 * k) x x := by auto
```

Each search state records the endpoint and the accumulated length.
The search compares sums and products of natural lengths in polynomial
normal form. It replays the chosen route using the prelude lemmas and
checks any change of length with `ring`. A loop can be repeated using
`relation.steps_repeat` without enumerating the repetitions. With only
`import ranking`, `auto` can also [derive the repetition](spec/counted_paths_induction.sat)
by induction. The empty path supplies the base case and concatenating
one more lap proves the step. A second search tries a prefix, a
fixed-length cycle, and an exit on graphs with
at most 64 edge facts. For example, edges from `x` to `y` and back prove
`relation.steps R (2*k+1) x y`. The solver checks that the remaining length
is a natural multiple of the cycle length. It can also construct up to
eight consecutive split points and prepend a counted segment to a path
whose endpoint is unknown.

`reachable R x y` gives `∃ n, relation.steps R n x y`. A specific length
requires more evidence. For a graph of plain edge assumptions on free
states, a failed search can print the states reachable in exactly the
requested number of steps. Repeated sets of reachable states let the
diagnostic skip whole periods. It gives up after 256 distinct sets.
With symbolic lengths it can also try a one-state graph with no edges,
checking every length constraint before reporting a counterexample.
See the [examples](spec/counted_paths.sat)
and [negative controls](spec/counted_paths_failure.sat).

### Random descent and exact path lengths

Suppose `x` reaches a terminal state `y` in exactly `n` steps.
With the diamond property, **every** path starting at `x` takes at
most `n` steps. After any `m` steps it can still reach `y` in exactly
`n - m` more. In particular, every complete path from `x` has the
same length and endpoint. This is called random descent.

```satori
import descent
+ countdown (R : α → α → Prop) (d : relation.diamond R)
    (weak : relation.weakly_normalizing R) :
    ∃ p : α → ℕ, ∀ x y, R x y → p x = p y + 1 := by auto

+ remaining (R : α → α → Prop) (x y z : α) (m n : ℕ)
    (d : relation.diamond R) (path : relation.steps R n x y)
    (done : ∀ u, ¬R y u) (prefix : relation.steps R m x z) :
    ∃ k, n = m + k ∧ relation.steps R k z y := by auto
```

For the first proof, every state needs some path to a terminal
state. The resulting function drops by exactly one per edge, which
also proves termination. No bound on branching is needed. The
second proof needs a terminating path only from the chosen start.
`relation.steps R n x y` also supplies a single fact for ordinary
reachability search, even when `n` is symbolic.

The diamond hypothesis matters. The graph with edges `0 → 1`,
`1 → 2` and `0 → 2` terminates and is confluent. Its two paths from
`0` to `2` have different lengths. Given a separate unit-decrease
law for a measure `p`, `auto` can prove `p x = p y + n` along a
counted path without assuming a diamond.

See the [random descent proofs](spec/random_descent.sat) and
[negative controls](spec/random_descent_failure.sat).

### Dimension-carrying types

A matrix in the prelude is a function `ℕ → ℕ → ℂ`, and every operation takes its dimensions as
arguments: `cmat.mul n A B`. A `shape` declaration lets the type say what the dimensions are, so
they need not be written again:

```
shape Mat (m n : ℕ) := ℕ → ℕ → ℂ
shape cmat.mul (n : ℕ) (A : Mat m n) (B : Mat n k) : Mat m k := A * B
shape cmat.adj (A : Mat m n) : Mat n m := A†

+ adj_mul (A : Mat m n) (B : Mat n k) (i j : ℕ) : (A * B)† i j = (B† * A†) i j :=
  cmat.adj_mul n A B i j
```

`Mat m n` is an annotation. The elaborator reads dimensions off it and then erases it: the
statement above is `cmat.adj (cmat.mul n A B) i j = cmat.mul n (cmat.adj B) (cmat.adj A) i j`
over plain functions, so the kernel is unchanged and every existing lemma applies as it is. The
dimension check is therefore a check on what was written, not a new logical guarantee: `A * B`
with `A : Mat m n` and `B : Mat k l` is rejected with `dimension mismatch`, while
`cmat.mul n A B` with the dimension written out is accepted as before.

* **Types.** `shape T (params) := τ` declares `T`; its parameters are terms, and may be
  expressions: `Mat (n + 1) 2`. `T …` can annotate any binder (theorem, definition, `∀`, `fun`,
  `let`) and any term `(e : T …)`. The prelude declares `Mat m n` and `Vec n` in `matrix.sat`.
* **Constants.** `shape c (binders) : T …` gives the dimensions of an existing constant `c`,
  binder by binder in its own argument order; the erased types must be the constant's. A
  parameter whose name appears as a dimension is a dimension parameter and may be left out at a
  call: `cmat.det A`, `cmat.is_hermitian H`. Written dimensions are kept as given, so
  `cmat.det n A` still works; `_` in a dimension position asks for it to be inferred. The two
  forms cannot be confused: dimensions count as left out exactly when, read as the full argument
  list, a matrix would stand where a dimension or a scalar belongs.
* **Notation.** `:= A * B`, `:= A†`, `:= A⁻¹`, `:= -A` or `:= 1` after a signature makes that
  operator elaborate to the constant when an operand carries a shape. Several constants may
  share an operator (`A * B` and `A * v`); the operands' types choose. `(1 : Mat n n)` is
  `cmat.id`. Entries `A i j` are numbers and take ordinary arithmetic.
* **Definitions.** A definition over shaped binders is given its dimensions automatically.
  Dimensions its body needs become leading parameters and the rest are erased:
  `-> gram (A : Mat m n) : Mat n n := A† * A` defines `gram m A`, written `gram A`.
* **Theorems.** A dimension that a statement mentions is quantified like any other auto-bound
  variable; one it never mentions leaves no trace. A theorem stated over shaped binders takes
  matrices alone, `mul_assoc A B C`, or its full telescope as before.
* **In proofs.** The binders of the theorem keep their shapes inside its tactic block, and goals
  print them: `H : Mat N N`. A term with no shape (a `fun`, a variable introduced under another
  name) gets one from an ascription: `(f : Mat m n) * B`.
* **Dimension names.** Any identifier in a dimension position that is not a constant is a
  dimension, whatever its case, so `Mat N d` needs no binder for `N`.

[Examples](spec/shape_types.sat) · [rejected input](spec/shape_types_failure.sat) ·
[across modules](spec/shape_types_import.sat)

### Bounded indices and words

`import indexed` adds `Fin n` binders and `NatVec n`. A theorem parameter
`(i : Fin n)` elaborates to a natural and a checked premise `i_bound : i < n`.
Applications can reuse a bound or prove it by arithmetic. Quantifiers use
implication for universals and conjunction for existentials, so `Fin 0`
has no witnesses. The kernel still uses ordinary HOL types.

```satori
import indexed
+ lookup (n : ℕ) (xs : NatVec n) (i : Fin n) : vec.get xs i = xs i
  exact vec.get_eq xs i
```

`vec.get` accepts a matching index or an in-range literal at a concrete
length. [Index examples](spec/indexed.sat) show how the premises appear.

`import bitvec` adds little-endian `BitVec w` words, addition modulo `2^w`,
bitwise operations and logical shifts. Use `bv.eq` to compare just the low
`w` bits. For a concrete width, `sat` expands the Boolean expressions and
checks the SAT solver's LRAT refutation.

```satori
import bitvec
+ carry32 (x y : BitVec 32) :
    bv.eq (x + y) (bv.xor x y + bv.shl (bv.and x y) 1) := by sat
```

See the [word operations](prelude/bitvec.sat) and [boundary cases](spec/bitvec.sat).

## Tactics

`intro x h` · `intros` · `exact e` · `apply thm args` · `assumption` · `rfl` ·
`trivial` · `constructor` · `left` · `right` · `use t` · `exfalso` · `by_contra h` · `by_cases h : P` ·
`contradiction` · `have h : P := proof` / `have h : P` + block · `show P` ·
`obtain ⟨x, hx⟩ := h` · `obtain a | b := h` · `cases h with …` ·
`induction n with x xs ih` · `refine ⟨h, ?_⟩` · `rw [h, ← g] at h'` · `simp [lemmas, *] at h` ·
`simp only […]` · `simpa [lemmas] using e` · `unfold f` · `decide` · `norm_num` · `ring` · `linarith [extra]` ·
`nlinarith [extra]` · `linear_combination 2 * h₁ - x * h₂` · `positivity` · `omega` · `t1 <;> t2` · `all_goals t` ·
`sat` · `auto` · `specialize h a` · `symm` · `calc` · `funext x` · `subst h` ·
`revert h` · `sorry` · `·` focuses a goal.

A `tactic` declaration names a sequence of existing proof steps. Each
parameter accepts a single token or a parenthesized expression. Expansion
substitutes those tokens at the call site, so use explicit parameters for
local names. Aliases follow ordinary namespaces, imports and `private`.
Recursive expansion is rejected. See [tactic aliases](spec/tactic_aliases.sat).

```satori
tactic close_refl := rfl
tactic use_both first second := constructor; exact first; exact second
+ both_facts (P Q : Prop) (h : P) (k : Q) : P ∧ Q := by use_both h k
```

`auto` tries guards on existing applications before speculative equalities.
It also turns opposing bounds into a checked equality for quantified rules.
For five through 32 disjunctions, `omega` first tests whether linear constraints
force an arm. A forced arm costs no case split. The ordinary four-split limit
still bounds ambiguous choices. See [examples of these searches](spec/search_bridges.sat).

When an arithmetic tactic prints a checked counterexample, Satori has
evaluated the original hypotheses, hints and negated conclusion under
that assignment. A plain failure leaves the goal unresolved.

For an equality of structures or pairs, `ext` gives one equality per field
in declaration order. Use `ext <;> ring` for coordinate identities or bare
`auto` when the field equalities are already known. For functions, `ext x`
introduces a point and asks for equality there.

An ordinary tactic can own an indented proof of the subgoals it opens:

```satori
+ pair (p q : Prop) (hp : p) (hq : q) : p ∧ q
  constructor
    hp
    hq
```

Known proof terms can stand alone: `h`, `h.2`, `bound x h`, or `⟨x, h⟩`.
They close the current goal just as `exact` does. `exact` remains available,
and tactic names keep their existing meaning. See the
[compact logic examples](examples/compact_logic.sat).

Dedenting resumes the surrounding proof only when those subgoals are closed.
Nested blocks stay within their parent's goal; they cannot consume a sibling
outside that block. Bullets remain available for explicit focus. `have h : P`
and `calc` retain their existing proof blocks.

* `refine ⟨h, ?_, e⟩` supplies the known components of a conjunction or an
  existential and leaves each `?_` as a new goal, in order. A bare `_` works
  the same way, and nested `⟨…⟩` items may hold holes. A witness cannot be a
  hole. With no hole, `refine e` is `apply e`.
  [Examples](spec/refine_holes.sat)
* `interval_cases i` reads the bounds on a natural or integer variable and
  substitutes each possible value, in increasing order, throughout the goal
  and its hypotheses. For instance, `interval_cases i <;> decide` checks a
  numerical assertion at every point. Strict bounds exclude their endpoints.
  The explicit tactic handles up to 64 values. Bare `auto` also tries one
  interval of up to eight values with endpoints between −256 and 256.
  If a branch remains open, its diagnostic identifies the value, e.g. `open case i = 2`.
  [Examples](spec/interval_cases.sat)
* `induction x` introduces `x` from the statement's leading quantifiers when
  it is not already local, along with any preceding parameters and guards.
  Case names are optional when automation can finish the branches; the
  [compact induction example](examples/compact_induction.sat) needs three proof lines.
  `induction x with n₁ n₂ …` introduces, case by case, every binder of each case:
  constructor arguments, induction hypotheses, then the goal's own ∀/→ binders
  (including hypotheses reverted because they mention x). The names are spent in that
  order across all cases, so a base case's hypotheses are named first:
  `induction cs with m h c cs ih m h` for a goal `∀ m, P cs m → Q cs m`. Unnamed binders
  get default names.
* `decide` evaluates a closed proposition in the kernel. Bounded quantifiers over
  literal ranges, literal lists, `Prop` and enumeration types expand finitely.
  A single `∀ i < n, P i := by decide` checks the whole range. During the
  check, repeated numeric calls and recursive subproblems can reuse values
  already computed by the kernel.
  For goals like `∃ x < 65536, (x*x + 3*x + 7) % 1000000007 = 294246407`,
  `decide` can search for a witness first. It handles small natural
  polynomials of degree at most eight with a literal modulus from 1024
  through 2³¹ − 1. It computes coefficients directly modulo the given
  number, so a polynomial can reduce to a lower degree. Linear congruences
  use a modular inverse. For quadratics with an odd modulus, Satori tries
  completing the square. It uses a single power for moduli congruent to
  3 modulo 4 and a bounded Tonelli–Shanks search otherwise. It checks
  the square even when the modulus could be composite. Remaining cases use a
  finite-difference scan. On Apple silicon the default Cinder release
  build uses NEON for that scan. Large searches can use Metal after a
  short CPU scan.
  Set `SATORI_METAL=0` to keep them on the CPU. The kernel checks both the
  bound and the original equation at the candidate. A miss falls back to
  ordinary evaluation and cannot establish that no witness exists.
* From `∀ i ∈ S, P i ∧ Q i`, `auto` can supply `∀ i ∈ S, Q i` as a lemma
  premise. The projection preserves nested binders and their guards. [Examples](spec/pointwise_conjunct.sat)
* `auto` derives consequences of local hypotheses, including conjunction projections,
  implication chains and contradictions, with bounded forward reasoning. It specializes
  universal facts at in-scope variables and terms already present in the goal or hypotheses.
  It combines equalities with congruence on applications in the current branch.
  For example, `a = b` and `f a = c` suffice to prove `g (f b) = g c`.
  The same reasoning matches implication premises and contradictory facts.
  Each congruence search tracks up to 1,024 terms and leaves binders intact.
  It also handles bounded case splits on disjunctions.
  It can choose a witness already in scope or extract one from an
  existential hypothesis. A witness can also refute a negated existential when
  its guards hold. The search works backwards through implications to construct their premises,
  introducing variables and assumptions where needed.
  For nested equivalences, `auto`, `tauto` and `aesop` first try Gaussian
  elimination modulo two. With `True` represented by zero, `↔` adds two
  rows and `¬` flips the constant bit. For example, from `a ↔ (b ↔ c)`
  and `c ↔ (d ↔ e)`, the solver cancels `c` to prove `a ↔ (b ↔ (d ↔ e))`.
  It tracks which facts contributed and reconstructs the proof with
  kernel-checked equivalence rules. This step handles up to 32 distinct
  atoms, 32 premises and 256 formula nodes. If it cannot settle the goal,
  search continues with the general propositional solver.
  For small propositional goals, the tactics test up to six
  distinct propositions together in a 64-bit truth table. This proves, for
  example, `(p → q) ∨ (q → p)` and `¬(p ↔ q) ↔ (p ∨ q) ∧ ¬(p ∧ q)`.
  The table guides a proof by ordinary kernel rules and excluded middle.
  If the formula overflows the table, the solver tries another table
  for its outer structure. It looks through negations and up to three
  levels of binary connectives, treating repeated or deeper expressions
  as single propositions. For example, `¬(P ∨ Q) ↔ (¬Q ∧ ¬P)` only needs
  two columns even when `P` and `Q` each involve hundreds of variables.
  A session can reuse up to 64 proofs of these general patterns. The
  kernel substitutes the current expressions and applies the premises
  used in this proof.
  If a row remains open, Satori tries to assign values to the original
  variables. For example, making `P ∨ Q` false requires both expressions
  to be false, while making `P ∧ Q` false gives a choice. Satori tracks
  up to 64 choices of assignment in parallel and drops any that require
  the same variable to be both true and false. When neither table fits,
  it can start from the denied goal, hypotheses and hints directly.
  The tables take up to 16 premises. The direct search accepts up to
  128 propositional variables and 128 premises, including hints.
  It collects forced values across the goal and premises before
  choosing branches, then looks up to six connective levels ahead
  at each choice. For example, a final hint `¬P` forces `R` in the
  earlier premise `(P ∧ Q) ∨ R`.
  A required output can determine the inputs of several gates. Given
  `R ↔ (P ∨ Q)` and `P ↔ (X ∨ Y)`, a counterexample to `R` must make
  `P`, `Q`, `X` and `Y` false. Satori follows these requirements back
  through the equations before choosing values. Either side can name
  the output, and the output or equation can be negated.
  A known value can constrain several equations or choices at once.
  For example, given `P → Q`, `¬P ∨ R` and `¬(P ∧ S)`, setting `P`
  to true forces `Q` and `R` to be true and `S` to be false. Satori
  follows these consequences before choosing any remaining values.
  A condition can depend on several inputs. Given `P ∧ Q → R`, Satori
  can wait for `P` and `Q` to become true before setting `R` to true.
  It checks compound conditions with the same bounded lookahead, using
  only values already established. If an input is missing, it can try
  the condition again when that input becomes known.
  If an input has a defining equation, the solver can visit that
  equation first. For example, it can use `Q ↔ (P ∧ R)` to determine
  `Q` before choosing a side of `Q ∨ S`. Each queued equation runs
  at most once, even in a cycle. All constraints still apply when
  several equations define the same variable.
  This search visits up to 1,536 formula nodes, with a separate budget
  of 1,536 connective visits for lookahead. For 17 to 128 premises
  with only propositional variables, the independent assignment check
  allows 12 additional nodes per premise, up to 3,072 nodes in total.
  Search can still miss a witness.
  The other solvers still see the full problem if it finds none.
  Beyond the table limits, Satori can prove a Boolean equivalence by
  checking each implication separately. For a negated equivalence it
  negates one side first. Both directions can use local hypotheses
  and supplied lemmas. A counterexample to either direction must pass
  the kernel evaluator on the original goal and premises.
  When conjunctions and disjunctions differ only in order, grouping
  or repeated terms, Satori can construct a proof directly. For example,
  it can derive `(c ∧ b) ∨ a` from `a ∨ (b ∧ c) ∨ a`. It matches
  the distinct parts of each connective, projects conjuncts and handles
  disjuncts by cases. This uses the same input bounds as the graph
  solver and needs no clause search.
  Given Boolean equations, Satori can work backwards from the requested
  output and prove just the values it needs. For example, given `Q`, `R`,
  `P ↔ (Q ∧ R)` and `S ↔ (P ∨ T)`, it can prove `S` without knowing
  `T`. It reuses proofs within one attempt, tries alternate definitions
  when it encounters a cycle, and checks each step with the kernel.
  A known output can also determine the inputs. For example, given
  `R ↔ (P ∧ Q)`, `S ↔ (R → T)` and `¬S`, Satori can prove `P`, `Q` and `¬T`.
  It follows true conjunctions, false disjunctions and false implications
  through the defining equations, including negated outputs. It can reuse
  the resulting proofs to establish other outputs or a contradiction.
  When a gate leaves a choice, a later fact can resolve it. For example,
  given `R ↔ ((P ∨ Q) ∧ ¬P)` and `R`, Satori can use `¬P` to prove `Q`.
  It also follows one-way rules such as `Q → S`. A pending disjunction
  is revisited when one of its literals becomes false. If a literal
  becomes true, the other alternative remains unconstrained.
  Satori can also compare circuits for every value of their inputs.
  For example, from `P ↔ (X → Y)` and `Q ↔ (Y ∨ ¬X)` it can derive
  `P ↔ Q`. It checks each gate with a small truth table, reusing an
  earlier expression when the two gates agree or have opposite values.
  Keeping a single representative avoids expanding shared definitions
  into a tree.
  When the two circuits group their operations differently, Satori can
  look through one more layer of gates. For example, one circuit might
  compute `B ∨ C` and then combine it with `A` using AND. Another
  might compute `A ∧ B` and `A ∧ C` and then take their disjunction.
  Satori compares the two expressions on the same inputs, up to four
  per comparison. A matching truth table suggests a rewrite. The kernel
  checks the equation and the definitions of the intermediate gates.
  If two gates define the same output, their results have to agree.
  For example, given `T ↔ (P ∨ Q)`, `¬T ↔ (R ∧ S)`, `P` and `R`,
  Satori can prove `¬S`. It retains the defining equations when it
  checks conditions on shared outputs.
  A condition on one output can also establish a result about another.
  For example, with the equations above, `P ∨ R` implies `Q ∨ R`.
  Satori keeps known input values and replaces the outputs in the goal
  and premises with their proven equivalents. It checks the remaining
  logic in a table with up to six columns and 16 premises. For larger
  conditions, it can pass up to 256 premises to the implication graph
  and clause solver. Each distinct gate has one temporary name, so a
  chain of implications can use a shared gate without expanding its
  definition again.
  Satori substitutes the original expressions back into the proof and
  supplies the proofs of the premises it used. An assignment to the
  temporary names cannot serve as a counterexample. The circuit checks
  share a budget of 4,096 visits to facts and expressions. If they fail,
  the other solvers can still try the original problem.
  Larger problems that reduce to one or two
  literals per clause can use an implication graph (2-SAT). Each clause
  `p ∨ q` gives the edges `¬p → q` and `¬q → p`. If a proposition and
  its negation are mutually reachable after assuming the goal false,
  Satori replays a shortest path each way with ordinary kernel rules.
  This handles chains of implications, equivalences and exclusions, even
  when no starting value is known. The graph accepts up to 256 premises
  and 4,096 term nodes, with room for 256 atoms and 512 clauses including
  the truth constants and the denied goal. Larger premise lists can share
  repeated subterms within the node budget. Before sharing, the cap is
  4,096 nodes per premise and 16,384 across all premises.
  For longer clauses, Satori uses bounded DPLL search. For example,
  both `a ∧ b → c` and `a → b → c` give the clause `¬a ∨ ¬b ∨ c`.
  The solver watches two literals per non-unit clause and propagates
  forced values before splitting on an atom. When it finds a contradiction,
  it reconstructs only the steps needed for the proof using the original
  premises and ordinary kernel rules. The graph limits still apply, with
  additional bounds of 2,048 literal occurrences, 256 case splits and
  a work budget of 131,072 for clause scans.
  An alternative can itself be a compound proposition. For example,
  in `(p ∧ q) ∨ r` the solver gives `p ∧ q` one ID and records that
  choosing it requires both `p` and `q`. If `q` is false, the solver
  can rule out that alternative and conclude `r`. Repeated occurrences
  share the expansion for each polarity. The proof uses the original
  proposition and discharges the temporary assumption in the kernel.
  A bounded tableau search handles other cases. It splits
  conjunctions into facts and rules out impossible alternatives before
  branching. For example, given `a ∨ b ∨ c` and `¬a`, it can use `b ∨ c`
  directly. Each session reuses the proofs of the logical rules.
  This search accepts up to 64 premises and 1,024 term nodes, with a shared
  limit of 64 case splits and 4,096 processing steps. Reaching a limit leaves
  the ordinary tactics available.
  Repeated predicates and quantified statements can serve as single atoms.
  A failing row for abstract atoms leaves the rest of proof search available.
  The kernel evaluator rechecks the goal, hypotheses and supplied hints
  before reporting a counterexample. The table, implication graph and
  DPLL solver can propose values for up to 128 free `Prop` variables.
  Parity and tableau search support up to 32.
  See [proposition_table.sat](spec/proposition_table.sat).
  Given `P (a+b) (a*b)`, it also proves `P (b+a) (b*a)` by checking a
  polynomial identity for each changed argument.
  On ℕ and ℤ, `auto` reduces a known remainder to any positive literal divisor
  of its positive literal modulus. For example, `n % 4 = 1 ∨ n % 4 = 3`
  proves `odd n` in one `auto`: both branches give remainder 1 modulo 2.
  Sums and products use the modulus in the goal. From `n % 5 = 2`, bare
  `auto` proves `(2*n + 1) % 5 = 0`. A factor with remainder zero also
  determines the remainder of a product with an unknown factor.
  Two remainders of the same expression must agree modulo the gcd of their
  moduli. For example, `n % 4 = 1` and `n % 6 = 2` give opposite parities,
  so `auto` closes that branch.
  Small sums and products can also determine a residue without assumptions.
  For example, `2*(6*q+1)` expands to `12*q+2`, so its remainder modulo
  9 must be 2 modulo 3. Bare `auto` proves `2*(6*q+1) % 9 ≠ 0`.
  A positive power preserves a residue `r` when `r*r % m = r`.
  For example, `x % 10 = 6` gives `x^(j+1) % 10 = 6`. When the
  exponent can be zero, `auto` also checks `1 % m = r`.
  For `∃ q, n = m*q + r`, `auto` can prove `n % m = r` and use
  `n / m` as the witness. The same rule handles `∃ q, n = q*m` when
  the remainder is zero.
  For parity, `auto` also proves `∃ q, n = 2*q ∨ n = 2*q+1` over ℕ
  and ℤ. Use `obtain ⟨q, h | h⟩ := parity_quotient.nat n` to name the
  quotient and split the proof. For another positive modulus, `quotient_cases`
  reduces a property of `n` to that property of `m*q+r` for every
  quotient and every remainder in range.
  From `0 ≤ a < m`, bare `auto` proves `a / m = 0` and `a % m = a`.
  Over ℕ it also proves `m ≤ a` from `m ∣ a` and `0 < a`. To use that
  bound in a contradiction such as `2 < p` and `p ∣ 2`, write `auto [le_of_dvd.nat]`.
  Common loaded arithmetic and analysis rules also work with plain `by auto`,
  including square bounds, exponential/logarithmic Jensen, square-root
  comparisons, geometric-mean bounds, Cauchy–Schwarz, Euclidean triangle
  inequalities and entropy bounds. Finite-sum splitting, linearity, nonnegativity, bounds and monotonicity
  work over ℕ, ℤ, ℚ and ℝ. Local quantified bounds can supply premises whose
  guards follow by arithmetic; their consequences can be combined to prove
  weaker bounds or discharge further guards, without intermediate `have` lines.
  For arithmetic equalities, it also tries rules against the reversed equation.
  Candidates are indexed by the goal's shape and numeric type. Lookup also
  follows bounded chains of outer definitions, so a user-defined `norm` can
  select the underlying square-root bound without an `unfold` step. This does
  not import additional modules or search every theorem in scope.
  See [`examples/compact_auto.sat`](examples/compact_auto.sat) for six proofs
  requiring no lemma names, and [compact norm bounds](examples/compact_norms.sat)
  for Cauchy–Schwarz and triangle inequalities. With `realx` loaded, `auto`
  handles exponential/logarithmic signs and order, proving the required
  positivity conditions; see [compact analysis proofs](examples/compact_analysis.sat).
  Square-root signs, order, strict bounds, and square/product identities also
  work with `auto`, including through definitions of norms. Squaring a root
  comparison still requires the appropriate domain and sign conditions.
  With `arith` loaded, absolute-value signs, interval bounds, triangle
  inequalities and squared bounds work across integers, rationals and reals.
  Local absolute-value bounds supply their endpoints to later arithmetic.
  With `abs_cases.real` available, `auto` can split up to three distinct
  absolute values by sign and check each branch by linear arithmetic.
  See [compact absolute-value proofs](examples/compact_abs.sat).
  For widening casts along ℕ → ℤ → ℚ → ℝ, `simp` distributes casts over
  sums and products, and `auto` carries nonnegativity into arithmetic.
  From `h : m ≤ n` over naturals, `by auto` proves `(m : ℝ) ≤ (n : ℝ)`.
  `simpa using h` transports equality and strict or weak order in either
  direction. For bounds involving literals or arithmetic in several domains,
  `linarith` can widen the hypotheses and combine them in a common domain.
  When the cast laws alone carry a known bound to the goal, `auto` and
  `linarith` reuse that proof without an arithmetic certificate. This includes
  `0 ≤ (n : ℝ)` for a natural number `n`.
  See [numeric cast proofs](examples/compact_numeric_casts.sat).
  Rational and real quotient bounds, reciprocal order and cancellation also
  use loaded `arith` rules. `auto` proves the denominator conditions before
  cross multiplying. It can use a quotient in a hypothesis too. Given
  `0 < c`, `a/c ≤ b` and `b*c < t`, it proves `a < t`.
  When the denominator may be zero, `auto` checks that case too. For
  example, `0 ≤ r` and `r ≤ a` suffice for `r^2/a ≤ r`.
  See [compact division proofs](examples/compact_division.sat).
  Minimum/maximum bounds, clamps and nonnegative scaling work over ℕ, ℤ, ℚ
  and ℝ. Their endpoint bounds feed arithmetic automatically, including after
  specializing a local quantified hypothesis; see [compact min/max proofs](examples/compact_minmax.sat).
  Natural-exponent powers use their base-sign and exponent-order conditions
  automatically. Small natural-subtraction guards need no separate `omega`
  step; see [compact power proofs](examples/compact_powers.sat).
  In an algebraic identity, `auto` can check that two exponents differ by one
  and apply the power recurrence. For a predecessor such as `n - 1`, it can
  prove the zero case separately when a factor vanishes.
  See the [power step examples](examples/compact_power_steps.sat).
  A local bound can also guide a missing comparison: from `c ≤ b^n`, `auto`
  can prove `b^n ≤ x^n` and conclude `c ≤ x^n`, without an intermediate `have`.
  This works with strict bounds and local monotonicity rules too; see
  [compact bound chains](examples/compact_bound_chains.sat). Arithmetic margins also chain:
  from `c + 1 ≤ b^n` and `0 ≤ b ≤ x`, `auto` proves `c < x^n`;
  a positive variable margin works the same way. See
  [compact affine chains](examples/compact_affine_chains.sat).
  Matching offsets and numeric factors need no normalization step either:
  `c + d ≤ b^n + d` and `2*c ≤ 2*b^n` can both guide the same power bound.
  See [compact normalized bounds](examples/compact_normalized_chains.sat).
  Symbolic factors work when their sign is known: `0 < d` and `d*c ≤ d*b^n`
  yield `c ≤ b^n`, which can then chain through power monotonicity. Small
  product and sign arguments also close directly; see
  [compact symbolic-factor proofs](examples/compact_symbolic_factors.sat).
  Squared comparisons can supply intermediate order bounds for a later product
  estimate, including two weighted bounds in one goal. See
  [compact square-bound proofs](examples/compact_square_bounds.sat).
  Affine equalities also feed product estimates: from `x + y = z`, `auto`
  proves `a*x + a*y = a*z` without an explicit multiplied equality. See
  [compact equality-product proofs](examples/compact_equality_products.sat).
  Local implications can have universal, conditional or conjunctive premises.
  For induction, `auto` restricts `∀ i < n+1, 0 ≤ f i` to the range needed
  by the induction hypothesis; see
  [compact induction proofs](examples/compact_induction_guards.sat).
  `simp [definitions] at *` simplifies all local hypotheses and the goal,
  so unfolding needs no generated hypothesis names. See
  [compact simplification](examples/compact_simp_locations.sat).
  When `simp_all` or `simp [*]` collects a hypothesis such as `x = f x`,
  it reduces `f x` to `x` to avoid expanding the same term forever.
  An explicit `rw [h]` still uses the stated direction of `h`.
  Equal indices also feed arithmetic: `i = k` lets `auto` combine bounds
  on `f i` and `f k` without a separate rewrite. Nested applications and
  several arguments work too. Linear index calculations such as
  `f (s+(i+1)) = f ((s+1)+i)` need only `auto`, with no intermediate
  equality; see [compact arithmetic with equalities](examples/compact_arithmetic_congruence.sat).
  Quantified arithmetic hints infer arguments from applications already in
  the proof: `auto [total_nonneg]` can replace `auto [total_nonneg f n]`.
  Their premises still have to be proved; see
  [compact quantified hints](examples/compact_quantified_hints.sat).
  Implicit order rules reduce comparisons of these functions to their inputs.
  Explicit hints also support the inverse directions. Matching reduces record fields
  on constructors using their checked projection equations; the
  [complex-norm example](examples/compact_complex.sat) needs no explicit
  unfolding or projection lemmas. The same matching works with `apply`,
  `exact` and bare proof terms. Repeated products such as `x*x` match squares
  written `x^2`, including in supplied premises and under functions or binders.
  Local assumptions use the same conversion. These conversions preserve
  assumptions and carry checked equality proofs.

  Use `auto [lemma1, lemma2]` for additional patterns. Arguments are inferred,
  routine premises are proved, and short rule chains are supported. Small
  quadratic side conditions use the existing nonlinear checker, including
  squares and products of known signs, with four shared attempts per call.
  Explicit hints can also supply facts: quantified and conjunctive facts are
  specialized and combined by arithmetic, without intermediate `have` lines.
  Types and arguments are inferred for polymorphic hints, so
  `auto [measure_nonneg]` can supply facts at several argument types. Local
  quantified hypotheses work the same way with plain `auto`; see the
  [compact hint examples](examples/compact_hints.sat). Partially applied hints
  keep the types of their supplied arguments. Equivalences work in both
  directions with their guards retained. Automatic selection excludes named-axiom dependencies; explicit
  hints preserve those dependencies in the result. Search has a shared limit
  of 24 rule attempts and detects cycles. Failed candidates contribute neither
  assumptions nor trust tags. `aesop` and `tauto` support the same behavior.

  If a local hypothesis proves `P x` for all `x` in an interval, bare `auto`
  can restrict it to a smaller interval by proving both endpoint bounds.
  The same search works when a definition hides the quantifier. For example,
  a result for all admissible Sobolev profiles of order `s` applies at order
  `t` when `s ≤ t`. The registered inclusion theorem supplies the energy
  bound. [Examples](spec/predicate_transfer.sat)

  Bare `auto` also tries up to eight previously proved lemmas that share a
  distinctive constant with the goal. Rare constants rank higher, and symbols
  from local hypotheses help choose between candidates. For constants shared by
  more than 64 lemmas, Satori also indexes the conclusion by type and argument
  shape, checking both trailing operands. It builds these additional
  indexes on demand. It includes generic patterns and favors guards that match
  local hypotheses. Satori instantiates each lemma and proves its premises.
  For example, after `import arith`,
  `+ parity (n : ℤ) : even n ∨ odd n := by auto` finds the library's parity
  theorem. The [premise selection example](examples/premise_selection.sat)
  also uses an ordinary user lemma proved by induction.

  A bounded follow-up search combines local equalities in either direction,
  quantified rewrites, arithmetic, path search and further lemma applications.
  For example, `k = m+n` lets the solver combine paths of lengths `m` and `n`
  to prove a path of length `k`. The search has four levels and 48 units of
  work. It remembers repeated goals only within a fixed context and replays
  successful steps through kernel rules. See the [composition examples](spec/auto_composition.sat).

  When the goal leaves theorem arguments open, `apply` and `auto` can infer
  them from matching local hypotheses, including separate relational premises that
  each determine a different witness. For example, a pointwise inequality
  can supply both sequences in a limit comparison. `auto [fact]` also uses
  the supplied fact to infer an argument that appears only in a premise,
  such as the bound in an eventual inequality. If matches give different
  arguments, supply the intended ones explicitly.

  Library authors can write `@[auto] + lemma ...` to register a proved rule.
  Subsequent proofs use ordinary `auto`, including after an import. Selection
  uses the conclusion's structure and type; theorem names have no special
  meaning. Conjunctions supply their components, and equivalences supply both
  directions. Arguments and guards are checked as for explicit hints. For
  example, `import quadratic` registers the proved quadratic-form bounds:

  ```text
  + discriminant (a b c : ℚ)
      (q : ∀ x y : ℚ, 0 ≤ x^2*a - 2*x*y*b + y^2*c) : b^2 ≤ a*c
    auto
  ```

  Registration requires a closed theorem and permits the checked arithmetic,
  ring and SAT dependencies. It rejects `sorry` and named-axiom dependencies;
  use an explicit hint when such a dependency is intentional. Replacing a
  theorem does not transfer its registration. Recognized sum and limit goals
  can try relevant rules early. General registered search runs later, with
  its own shared limit of 24 rule attempts and cycle checks.
  Registration makes a lemma available. Bounded search may still need
  an explicit hint. See [quadratic-form rules](prelude/quadratic.sat) and
  [compact registered proofs](examples/compact_registered_rules.sat).
  Registered comparisons also contribute intermediate arithmetic facts. For
  example, the quadratic-form bound together with `a*c ≤ d` proves
  `2*b^2 ≤ 2*d` with `auto`. Selection uses expressions already in the goal
  or hypotheses, with at most 32 candidate rules and eight instantiated facts.
  Guards remain obligations; explicit hints can prove quantified guards and
  retain their dependencies. See [registered arithmetic chains](examples/compact_registered_chains.sat).
* `sat` expands the hypotheses → goal implication to a propositional formula,
  Tseitin-encodes it in the kernel, runs the external solver
  (`bits/tungsten-wassat/bin/wassat`, or `$SATORI_SOLVER`), and re-checks the LRAT
  refutation. Proofs are cached by CNF hash in the build store’s `satori/` directory.
  `SATORI_CACHE_DIR` overrides this location.
* Arithmetic treats `succ n` and `n + 1` consistently, including inside function
  applications. Induction steps do not need a `show` line just to restate the
  generated successor goal. See [the compact induction example](examples/compact_induction.sat),
  which uses indentation and `auto` without helper lemmas or imports.
* `linarith`, `arith`, `nlinarith`, `omega` and `positivity` also prove conjunctions.
  For example, from `a ≤ x` and `x ≤ b`, `by linarith` closes `2*a ≤ 2*x ∧ 2*x ≤ 2*b`.
  Each conjunct uses the same hypotheses. A failure identifies the first unproved conjunct.
* `linarith` hands the kernel a Farkas certificate. For dense systems it
  first tries to recover rational multipliers from a LAPACK least-squares
  solve (Accelerate on macOS). It verifies the signs, cancellation and
  contradiction with exact arithmetic. If this fails or the system is
  unsuitable, it runs Fourier–Motzkin elimination.
  Each pass removes bounds on variables that have only lower bounds or only
  upper bounds. An equality counts in both directions. For long chains, one
  round can eliminate several independent links with coefficients ±1.
  When many inequalities have the same coefficients, the solver keeps the
  strongest bound. At equal values it keeps the strict inequality.
  If the rational search exceeds 12 rounds or 600 constraints, an exact two-phase simplex searches
  for the multipliers. For ℕ and ℤ it uses nonnegativity (of variables and of products of non-literal factors) and
  `a < b ↔ a + 1 ≤ b`. For `x / k` and `x % k` it adds
  `k * (x / k) + x % k = x`, even for symbolic divisors. Once it proves
  `0 < k`, it also adds `0 ≤ x % k < k`. The sign proof is shared across
  uses of the same divisor within the goal.
  Within a theorem, searches that share comparisons reuse their normalized
  polynomials. An identical ordered list can also reuse a certificate or skip
  a previously failed search. The kernel checks each reused certificate
  against the current branch's proofs.
  For integer equations, changes of coordinates preserve divisibility
  during elimination. For example, from `6*x + 10*y + 15*z = 1` and
  `0 ≤ y` over ℤ, `by omega` proves `1 ≤ y`. Matching lower and upper
  bounds can also fix an expression. Over ℕ, `1 ≤ 2*x + 3*y` suffices
  to prove `2 ≤ 2*x + 3*y`.
  If two integer variables remain with at most 32 constraints, a failed
  projection can retry in a reduced lattice basis. When one coordinate
  has at most eight possible values, the solver checks the other coordinate
  at the lower endpoint. Conflicting bounds there yield a rounding cut
  that removes at least that endpoint.
* For [integer disequalities](spec/integer_exclusions.sat), `linarith`
  and `omega` group exclusions of the same expression. For example, over
  ℤ, `x ≠ y`, `y + 1 ≠ x` and `2*x ≠ 2*y + 4` exclude the values 0, 1 and 2
  of `x - y`. Given `y ≤ x`, the solver can conclude `y + 3 ≤ x`.
  It first tightens known lower and upper bounds, then checks the gaps
  between remaining excluded values in order. A group of `n` distinct
  values has at most `n + 1` gaps. Each step across consecutive integers
  uses a checked rounding certificate. Rational and real comparisons
  keep their ordinary strict order splits.
* [Linked integer bounds](spec/integer_links.sat) can carry these
  deductions across equations and inequalities. For example, over ℕ,
  `x ≠ 0`, `x ≤ y` and `y ≠ 1` imply `2 ≤ y`. The solver revisits
  constraints when an input bound improves, giving priority to steps
  that cross an excluded value. It checks each deduction and tests
  candidate counterexamples against the full goal and hypotheses.
  If propagation reaches its work limit, ordinary case splitting
  can still use the bounds proved so far.
* [Integer differences](spec/difference_paths.sat) can also be bounded
  when the variables have no absolute bounds. For example, `a ≤ u`,
  `u ≤ b` and `a ≠ b` imply `a + 1 ≤ b`. The solver follows paths of
  comparisons, adding their offsets to justify each strict step. If a
  difference cannot equal any integer from `-1` to `1`, a path proving
  `a ≤ b + 1` suffices to conclude `a + 2 ≤ b`. The kernel checks the
  path and the exclusions. When neither direction follows, the solver
  can try separating the two values to find a counterexample.
* For [unresolved integer differences](spec/difference_cases.sat), the
  solver can try both orders of a pair. It updates only the bounds
  affected by each choice, restores them before trying the other order,
  and combines the two proofs by cases. For example, adjacent values
  chosen from `0` and `1` cannot all differ around an odd cycle.
  A separate counting proof handles groups of pairwise distinct values
  with direct interval bounds. If four distinct naturals are at most
  three and the first three are below three, the fourth must be three.
  Both searches have work limits. A candidate assignment must still
  satisfy every hypothesis and hint and falsify the original goal.
* For bounded ℕ and ℤ problems, `omega` can also split an interval and
  prove both cases. For example, if `x`, `y` and `z` are naturals at most
  one, `10 ≤ 6*x+9*y+13*z` implies `13 ≤ 6*x+9*y+13*z`. The search tightens
  bounds before splitting and checks whether an equation is possible
  modulo small integers. It needs lower and upper bounds on each atom
  in the remaining constraints. Natural variables get zero as a lower
  bound automatically.
  The fallback considers up to 64 comparisons after normalization, with
  a depth limit of 32 and a budget of 8,192 constraint visits. Integer
  search remains incomplete. The kernel checks the case splits and each
  arithmetic certificate against the original comparisons.
* `nlinarith` forms pairwise products from up to 32 signed factors or 24 natural factors.
  In a crowded context it first tries a smaller set of comparisons connected to
  the goal. If too many bounds share a goal variable, the focused search sets
  aside bounds containing a term used nowhere else. It retries with the full
  context if needed, so unrelated contradictions can still close the goal.
  Each selected pair `a ≤ b`, `c ≤ d` (including the negated goal) gives the product
  fact `0 ≤ (b - a) * (d - c)` (`0 <` for strict pairs), each proved with `mul_nonneg` / `mul_pos`. Over ℕ, where `b - a`
  truncates, it uses `a * d + b * c ≤ a * c + b * d` instead (the prelude lemma `nl_cross.nat`).
  Natural factors' nonnegativity is included automatically: from `h : a ≤ b`,
  `by nlinarith` proves `c * a ≤ c * b` for `c : ℕ`, including function-valued
  weights such as `w x`. Scaling an inequality by a signed factor needs a sign
  hypothesis. An affine equality can be multiplied by any goal factor of degree
  one. For example, from `x+y = z`, `nlinarith` can prove `a*x+a*y = a*z`
  for any rational `a`. This retry adds at most four checked equalities.
  `linarith` also knows that the
  monomials of an expanded ℕ power such as `(k + 1) ^ 2` are ≥ 0.
  If the signed search fails, a bounded fallback substitutes equal local
  variables and combines up to eight affine sign bounds in triples. These
  extra facts use the same checked multiplication rules and arithmetic
  certificates; they add no oracle or axiom.
  The fallback also recognizes up to twelve distinct squares written as
  `x * x` or `x ^ 2`, including squares of expressions and function values.
  The prover specializes the checked `sq_nonneg` lemma. When the lemma is
  unavailable, a single sign split proves it for an arbitrary argument.
  A final bounded search uses up to six linear or mixed terms in quadratics
  to suggest squares of sums, differences, and coefficient-scaled combinations.
  This proves AM–GM, midpoint bounds, and shifted quadratic bounds such as
  `12*x ≤ 4*x*x+9` directly with `nlinarith`.
* `auto` and `nlinarith` can prove polynomial inequalities over ℤ, ℚ and ℝ
  by completing several squares at once. For example, they prove
  `(a*d+b*e+c*f)^2 ≤ (a^2+b^2+c^2)*(d^2+e^2+f^2)` directly.
  Exact symmetric elimination factors a Gram matrix on up to 64
  monomials and a constant, with a budget of 512 nonzero updates.
  The solver clears denominators in integer
  squares and gives the kernel a linear certificate using the checked
  squares and any premises it used. Strict inequalities need a positive
  constant remainder or a strict premise with positive weight.
  When a term can come from both a square and a cross product, the
  solver can split its coefficient in a three-coordinate Gram matrix.
  For small matrices it can also distribute a mixed term across pairs
  according to the products of their diagonal entries.
  It can also reconstruct a square with up to eight terms in lexicographic
  order and factor the remainder. It can subtract multiples of up to
  eight supplied comparisons. [Examples](spec/square_certificate.sat)
  cover singular forms, function values and bounds with strict margins.
* When several Gram entries have to be chosen together, `auto` and
  `nlinarith` try a bounded semidefinite feasibility search. For example,
  they can prove `x^2*y^2 + 2*x*y*z^2 ≤ x^4 + y^4 + z^4` by recovering
  the squares of `x^2-y^2` and `z^2-x*y`. The search fits a matrix
  factor numerically with damped Gauss–Newton steps. It uses LAPACK
  when available and portable elimination otherwise.
  Only the free matrix entries are rounded. Exact rational
  back-substitution restores every polynomial coefficient, including
  zeros. Exact elimination must then produce weighted squares that
  pass the same kernel checks. No tolerance can establish a theorem.
  The fallback tries at most two systems per certificate, each with
  up to 10 coordinates, 36 coefficient equations and 2,048 exact
  elimination updates. Reaching a limit or failing reconstruction lets
  the other tactics continue. [Examples](spec/semidefinite.sat) include
  singular forms, rational coefficients and strict margins.
* `auto` and `nlinarith` also prove [Motzkin’s inequality](examples/motzkin.sat),
  `3*x^2*y^2 ≤ x^4*y^2 + x^2*y^4 + 1`. Writing `P` for the right side
  minus the left, the key certificate is
  `(1+x^2)*P = (1-x^2*y^2)^2 + (x*(y^2-1))^2 + (x*y*(x^2-1))^2`.
  For its homogeneous form the multiplier is `x^2+z^2`. Satori proves
  that any counterexample would make this multiplier strictly positive,
  so the proof also covers `x = z = 0`.
  After direct search fails, the prover tries up to four sums of two
  squares for polynomials with three to eight terms, all exponents even
  and one negative coefficient. These attempts share the semidefinite
  search limits above. Sign symmetry lets the solver set Gram entries
  between distinct exponent parities to zero. For both Motzkin forms
  this determines the remaining entries exactly by linear elimination.
* For [Schur's inequality, Robinson's polynomial and cyclic AM–GM](examples/polynomial_inequalities.sat),
  `auto` and `nlinarith` can order nonnegative quantities. In the case
  `0 ≤ a ≤ b ≤ c`, they expand in `a`, `b-a` and `c-b` and prove each
  product nonnegative. Variables occurring only to even powers can
  enter the order as squares. Other signs come from hypotheses or hints.
  The solver checks all required orders of two or three quantities.
  For symmetric polynomials in up to five variables, it can reuse one
  ordered proof by permuting the variables. The kernel checks each
  permuted conclusion. The search accepts up to 36 input terms and
  degree eight in the chosen quantities, with at most 128 terms after
  each substitution. [Examples](spec/ordered_polynomial.sat) include
  `256*a*b*c*d ≤ (a+b+c+d)^4` for nonnegative inputs.
* For five to eight terms with just one monomial having an odd exponent,
  the prover can split on the sign of a common factor. For example,
  to prove `4*x*y*z*t ≤ x^2*y^2 + y^2*z^2 + z^2*x^2 + t^4` it can
  separate out `2*x*z*(y-t)^2` when `x*z ≥ 0` and
  `-2*x*z*(y+t)^2` when `x*z ≤ 0`. Both remainders must pass exact
  square checks. The [Choi–Lam example](examples/polynomial_inequalities.sat)
  gives the two identities.
* Before further nonlinear search on a small power inequality, the
  tactics can test the origin, the all-ones point and the unit vectors.
  A point stops search only when the evaluator finds the goal false
  and every hypothesis and hint true there. Passing the samples never
  proves a goal. This check covers two to five scalar variables and
  non-nested literal powers through eight.
* `positivity` collects sign facts of the goal's subterms (`|x|`, `exp x`, `√x`, even powers) and runs `nlinarith`.
* `omega` extends `linarith` with integer case splits, including truncated
  natural subtraction, absolute values and min/max. Before splitting it
  tries a linear proof using bounds from the [prelude](prelude/omega_bounds.sat).
  For example, `a ≤ a - b + b` lets it prove
  `a-b-c-d-e-f-g = 0 → a ≤ b+c+d+e+f+g` over ℕ with `intros; omega`.
  A single split on `p` reduces terms guarded by either `p` or `¬ p`,
  including function arguments. For example, `omega` proves
  `f (if p then a else b) + f (if p then b else a) = f a + f b`
  for any `f : ℕ → ℤ`. It also uses strict inequalities and conditions
  supplied in conjunctions or hints. Each round inspects up to 64 terms
  and handles up to 32 together, with at most five rounds on a path.
  See the [guard examples](spec/omega_guards.sat).

  For [sums of conditional terms](spec/omega_sums.sat), `omega` groups
  contributions from the same condition across both sides of a comparison.
  For example, a sum of 32 independent terms of the form
  `if p then 1 else 0` is at most 32. Each condition needs its own
  two-case proof, and linear arithmetic combines the bounds. A known
  condition supplies an equality directly. The same reasoning applies to
  sums in hypotheses and hints.

  When several terms [test the same number](spec/omega_partitions.sat),
  `omega` can use a tighter bound. For example, a sum of 32 terms
  `if x = k then 1 else 0` with distinct keys is at most **one**.
  For `=`, `<` and `≤` tests on a natural or integer variable, the solver
  orders the constant endpoints and checks the intervals between them,
  including individual points where equality matters. Each variable
  gets its own bound. Up to 32 distinct tests give at most 65 cases
  for one variable, with the same 128-outcome budget as decision trees.

  When [conditions interact](spec/omega_linked.sat) in a nested choice,
  product or function call, `omega` considers their combinations together.
  For example, `(if p then (if q then 1 else 0) else 0) + (if q then 0 else 1)`
  is at most one because the two terms cannot both contribute one.
  A repeated group can reuse a closed proof after the kernel renames its
  conditions. The solver inspects up to 512 nodes and 32 groups per
  comparison pass.

  For up to three linked conditions, `omega` checks the combinations
  directly. For [larger decision trees](spec/omega_trees.sat), it follows
  only the selected arm of each conditional. A chain of 32 tests has
  at most 33 outcomes. If an arm contradicts an earlier comparison, the
  arithmetic checker can prove that the arm is unreachable. This search
  allows 32 conditions per group, up to 256 tree nodes and 128 linked
  outcomes across groups. For a product of independent natural-number
  choices, multiplication preserves the bounds on each factor, so a
  proof can avoid enumerating their combinations. Ordinary case splitting
  remains available if the bounds do not suffice.

  Before splitting, a bounded counterexample check tries zero for numeric
  variables, constant zero for unary and binary numeric functions and two
  assignments for propositions (all true and all false). For a conditional sum,
  the solver also tries a mixed assignment suggested by the worst branch
  of each subtotal. Integer tests on a path can suggest a value inside an
  interval or a missing key in a lookup table. It rejects a goal only if
  the evaluator verifies every hypothesis and hint and refutes the
  conclusion under the same assignment.

  Divisibility unfolds to a remainder equation. For finite alternatives such as
  `(x = 1 ∧ y = 2) ∨ (x = 2 ∧ y = 1)`, it keeps each pair together and
  propagates affine equalities before trying another split. A bounded search
  builds kernel proofs by cases and falls back to ordinary arithmetic.
  See the [Lean regression and stress suite](benchmarks/lean/README.md).
* `t1 <;> t2` runs `t2` on every goal `t1` leaves (a line ending in `<;>` continues on the next indented line);
  `all_goals t` runs `t`, which may contain `<;>`, on every open goal; `(t)` groups a tactic sequence. `at h1 h2 ⊢` lists may
  include the goal.
* `simpa [rules] using e` simplifies an existing proof or theorem application and the goal, then closes by checked
  conversion. `only` restricts the simp rules; `← rule` and `*` work as in `simp`. Quantified term arguments may be
  inferred after simplification. Omit `using e` when simplification and a local assumption suffice. `simpa` must
  close the goal; use `simp … at h` to simplify a hypothesis. Function equalities rewrite both bare functions and
  call heads, so `simpa [f_eq] using h` also handles occurrences such as `f x` under quantifiers.
* `set q : ℚ := 1/3 with hq` names a value in the current branch and replaces
  matching occurrences in its hypotheses and goal. The type is optional.
  The equation defaults to `q_def`. Use `rw [hq]` where the value is needed.
* `have h : P := by t1; t2` runs both tactics on the subgoal. A block indented under `have h : P` (also on a `·` line) is
  its proof. `rw [thm a b]` uses the given arguments (the rule's free variables are fixed, not patterns); `rw … at h1 h2`
  and `unfold f at h1 h2` act on every listed hypothesis. `rw` can replace free subterms inside lambdas and quantifiers,
  keeping replacements distinct from bound variables. Missing rule arguments can also be inferred by matching
  its premises against local hypotheses. Rewriting and arithmetic identify `f` with `fun x => f x`,
  so direct sum applications and `∑` notation work together. A term proof `+ t (a : ℝ) (h : …) : … := thm a h` sees the
  binders. In applications, term arguments may follow proof arguments (Satori hoists ∀ binders to the front), and
  `have k := thm a` with later binders left open is a partial application. Supplied lambda arguments are reduced
  when matching the goal or a proof premise, so remaining arguments can be inferred. Projections such as `h.1`,
  tuples `⟨hp, hq⟩`, and `obtain` also reduce applied predicates to expose their logical form.
  Applications continue through implications, negations and quantifiers exposed by a supplied predicate;
  this also works when the applied predicate was saved with `have`.
  Small literal calculations are reduced as arguments are inferred: a parameter
  inferred as `3` can match `3 + 1` with `4`, including beneath quantifiers.
  `apply` opens any remaining premises. Alias matching also computes beneath quantifiers with fresh binders.
  Fully supplied theorem applications can unfold aliases to match the goal;
  proof arguments and projections also unfold aliases to fit a known premise.
  Projected and partially applied proofs preserve the types of local terms already supplied to them.
  `a⁻¹` is `1 / a`.
* `auto` handles small arithmetic case splits: for example, `x*y = 0`
  gives `x = 0 ∨ y = 0`, or just `x = 0` when `y ≠ 0` is known.
  Nonzero facts can be local hypotheses or explicitly supplied proofs.
  See [compact_arithmetic_cases.sat](examples/compact_arithmetic_cases.sat).
* For a disjunctive arithmetic goal, `linarith`, `omega`, `nlinarith` and
  `auto` can prove that all the alternatives cannot be false together.
  For example, `(x < y ∨ x = y) ∨ y < x` and `x < y ∨ (x = y ∨ y < x)`
  both work. This check handles up to 32 alternatives. For up to 12,
  `auto` can also try two arithmetic branches with the other alternatives
  ruled out. A guard such as `¬p` then supplies `p` for that branch.
  See [arithmetic_disjunctions.sat](spec/arithmetic_disjunctions.sat).
* For small arithmetic goals, `auto` tries to find a counterexample before
  applying lemmas backwards. One assignment must satisfy every hypothesis
  and explicit hint and falsify the entire goal in the kernel evaluator.
  For example, a counterexample to `x < y ∨ y < x` needs a tie. For
  `x ≤ 1000 ∨ x = 1002 ∨ 1003 ≤ x` over integers, the bounds suggest
  `x = 1001`. The evaluator checks every alternative at that point.
  See [examples of rejected claims](spec/arithmetic_disjunctions_failure.sat).
  The search
  also handles squares, casts, floors and division by zero.
  With up to three variables, it tries small integers and values suggested
  by the bounds, including the negated goal. Given `7 ≤ x`, the claim
  `x ≤ 7` fails at `x = 8`. For `k = 257` and `a = (b+1)*k`, it can test `b = 0` and
  `a = 257`. When testing whether equality is forced, it also tries the
  strict side of a bound. For example, `257 ≤ x` permits both `x = 257`
  and `x = 258`. The latter rules out a forced tie. For `7 < x` and
  `x/7 = 1`, the quotient first changes at `x = 14`.
  Over ℚ and ℝ it uses exact fractions, including midpoints
  such as `1/34` for `0 < x < 1/17`. With four through seven variables,
  it tries only 0 and 1. The check tries at most 216 assignments and never
  proves a goal. A miss leaves the full proof search budget available.
  For unary and binary numeric function variables, `auto` can sample total
  functions that distinguish index values. The evaluator uses the same
  function for every application in the goal, hypotheses and hints. When
  the sample budget allows, signed functions also try the constant −1.
  When a function bound is quantified, `auto` tries these assignments before
  instantiating the rule at individual indices. A miss leaves the normal
  search available without repeating the same samples.
  For a small bounded natural quantifier, the evaluator checks the full
  range under the candidate assignment. The upper endpoint can be a literal
  through 16 or a variable sampled at 0 or 1. Both `<` and `≤` are supported.
  For example, given `∀ i < n, f i ≤ 7`, a failed attempt to show `f m ≤ 8`
  can report a function that violates the conclusion and suggest `m < n`.
  Satori proves the conditional and checks that the new premise is
  compatible with the existing hypotheses before printing it.
  In a separate check for quantified arithmetic premises, a candidate
  assignment must establish the entire premise symbolically. When testing
  a proposed quotient condition, `auto` also tries nonzero denominators
  and can verify the resulting universal comparisons by sums of squares.
* For small unconditional recurrence claims, `auto` tries zero and the unit
  vectors after induction fails. For equalities of finite sums it can try
  the sequence `1, 0, 0, …`. For sequence limits it can try `0, 1, 1, …`.
  It reports a checked counterexample only after refuting the goal
  and proving every premise under the same
  assignment. A tail condition must hold at an arbitrary index. A failed
  limit uses `tends_to.not_of_separated` to prove a positive gap on the
  whole tail. For a finitely supported series, `partial_sum.not_of_separated`
  checks the gap once the partial sums have stabilized.
  See the [sum and limit examples](spec/limit_support_failure.sat).
* `auto [formula]` can rewrite small arithmetic goals and their hypotheses
  with the supplied formula before checking the result. Conditional formulas
  require their guards; local formulas and their dependencies are preserved.
  This also handles several arithmetic conclusions together.
  See [compact_rewrite_arithmetic.sat](examples/compact_rewrite_arithmetic.sat).
* `auto` can reuse quadratic reasoning for repeated compound values, such as
  `(a*b)^2+(c*d)^2 = 0`, without expanding every product. This covers zero
  components and signed square-order bounds; over ℕ ℤ ℚ ℝ it also covers AM–GM
  for these values. Natural AM–GM uses the proved default lemma
  `two_mul_le_add_sq.nat`; `auto` also combines matching default bounds with
  arithmetic, including added positive margins.
  See [compact_natural_squares.sat](examples/compact_natural_squares.sat).
  Weighted squares such as `12*x*x` are recognized by
  `nlinarith` even when no explicit `x*x` subexpression appears.
  See [compact_compound_squares.sat](examples/compact_compound_squares.sat).
* `auto` can combine square bounds with supplied inequalities even when
  higher-degree terms cancel between them. This uses proved nonnegative
  squares and a checked linear certificate, with bounded polynomial expansion
  and at most two attempts after the established proof paths.
  Known guards can also determine arguments of supplied conditional lemmas.
  See [compact_square_cancellation.sat](examples/compact_square_cancellation.sat).
* `ring` proves commutative-ring identities over ℕ ℤ ℚ ℝ, including through
  small local definitions and constructor projections. It also checks identities
  pointwise under function binders and in the arguments of opaque functions.
  For example, `auto` proves `F (fun x => g (x+x)) = F (fun x => g (2*x))`.
  A single `ring` checks every equality in a conjunction
  and identifies the first one it cannot prove.
  `ring [f, g]` expands the named definitions once at their original
  occurrences and beta-reduces the result before checking the polynomial.
  For a vector calculation, `simp only` can first select the requested
  coordinates and `ring [f, g]` can expand their scalar formulas.
  See [compact_ring_definitions.sat](examples/compact_ring_definitions.sat).
* For small polynomial equalities, `auto` can infer a combination of the equations in scope.
  For example, `s*s = 3` suffices for `(r*s/2)^2 = 3*r^2/4` over ℝ. The same check
  accepts named equations in `auto [h]`. When polynomial division stalls, `auto` tries
  bounded Gaussian elimination on monomial multiples of the equations. For example,
  `a+b=c+d` and `a^2+b^2=c^2+d^2` give `a*b=c*d`. An explicit `linear_combination`
  can supply coefficients beyond the search bound.
* With `import arith`, `auto` can prove two possible roots directly. From
  `x^2+a*b=(a+b)*x` it derives `x=a ∨ x=b`. Each alternative can have
  further conjuncts, which must follow in its own branch. The zero-product
  argument also works over ℕ using an identity without subtraction.
* `linear_combination` closes a numeric equality with an explicit polynomial combination of equality proofs.
  Write `linear_combination 2 * h₂ - 6 * (r - 1) * h₁`; coefficients can be terms, on either side of `*`,
  and proofs can be applications or projections. `+` combines equalities and `-` reverses them;
  for ℕ this reversal does not introduce truncated subtraction. All inputs must have the goal's numeric type.
  Equality congruence and `ring` check the certificate; ℕ also uses checked arithmetic to cancel a common
  additive term. With no arguments it behaves like `ring`.
* `by_cases h : P` splits on excluded middle: one goal with `h : P`, one with `h : ¬P`.

Layout: a statement may continue on indented lines that start with an infix
operator (`=`, `→`, `∧`, `≤`, `:=`, …), and binder groups of a `+`/`->`/`axiom`
header may continue on indented lines until the header's `:`. The arguments of a
call may wrap: a line indented at least four more than the line it follows, and
starting with an argument, continues that line. An indent of two is a nested
block as before, whose lines may be tactics or bare proofs.

```
  exact cval_ext_spec.mul K v B hK hv hD
      (complex.add x y) (complex.inv y)
      (hx := hxy) (hy := hinv)
```

An argument starts with `(`, `⟨`, `_`, a literal, `fun`, a name that is not a
tactic, or one of the modifiers `at`, `using`, `with`, `from`. A line that
starts with a tactic name is never a continuation, so an argument that is
itself a tactic name (`rfl`, `trivial`) stays on the line above or goes in a
longer parenthesized term. Record fields, `calc` steps and `|` clauses keep
their own layout. A parse or lexer
error fails only its own command; the rest of the file is still checked.
Pattern definitions accept constructor patterns in several argument positions
(`| x :: xs, 0 => …`), nested patterns (`x :: y :: ys`, `(a, b) :: rest`, `n + 2`,
literal numbers and list literals) and uppercase pattern variables; the first
matching equation wins. Recursive calls must be on a direct constructor argument.
With an explicitly named definition, `simp only [f]` and `unfold f` can
expand small natural-number pattern arguments even when other arguments are symbolic.
Generated equations retain the declared type parameters and simplify at every
instance, including sums and products over ℤ, ℚ and ℝ.

## Prelude

Always loaded: `core` (axioms, generated) · `logic` (de Morgan, quantifier duality,
`not_not`, pairs `(a, b)` with `fst snd`) · `nat` (`nat.induct` in `n + 1` form,
strong and bounded reverse induction, least witnesses, infinite descent,
`dvd even odd prime gcd min max`) · `list` (`length append map sum range iota filter all`,
`sum_below prod_below sum_list prod_list`) · `function` (`function.iterate` and
proved fixed-point, composition, preservation and commutation lemmas for repeated application) ·
`fold` (list folds) · `order` (comparisons and casts) · `divmod` (integer quotients and remainders).
`function.iterate_invariant` propagates any property preserved by one step.
For compositions, `auto` can cancel injective maps and construct successive
preimages from surjectivity hypotheses. For recursive equations it tries
induction on up to two natural or list arguments selected from the defining
patterns. A quantified accumulator stays general through the induction step.
See the [reconstruction examples](spec/auto_reconstruction.sat).

For recurrences such as Pascal's rule, `auto` can split a second natural
index into zero and successor, use previously proved boundary values, and
discharge index bounds with `omega`. It can also use a guarded product
identity, proving positivity before cancelling any common factor.
`nat.monotone_of_step` reduces monotonicity to a single successor step.

When a recurrence exposes two neighboring calls, `auto` can specialize a
quantified induction hypothesis at both indices. It checks each bound,
splits off the endpoint if needed, and uses polynomial reduction to find
the weights for a checked linear combination. For example, the proof of
`choose_mul_fact` combines the two entries in the preceding row with
weights `j+1` and `n-j`. See [weighted induction](spec/auto_weighted.sat).

With `import arith`, `auto` can reverse and split finite sums over ℕ, ℤ,
ℚ and ℝ. It compares summands under the actual index bound, so a cut
at `m` with a remainder of length `n-m` must account for `m ≤ n`.

```text
+ reversed_cut (m n : ℕ) (f : ℕ → ℝ) (le : m ≤ n) :
    (∑ j < n-m, f (n-1-j)) + sum_below m f = sum_below n f := by auto
```

For a user-supplied reindexing `p` with inverse `q`, give range bounds
for both maps and prove `q (p i) = i` and `p (q j) = j` on the respective
ranges. For an involution, one bound and one inverse law suffice.
`sum_below.reindex_of_inverse` proves the change of index using a double
sum. See [reindexing examples](spec/auto_reindex.sat) and
[rejected claims](spec/auto_reindex_failure.sat).

For list sums, `auto` can move a map into the summand while retaining
repeated entries. To prove a property of the result, supply its zero
case, closure under addition, and a proof for each member's contribution.

For a bundled structure with a validity hypothesis, `auto` projects its
equational laws and instantiates them at operands in the goal and local
equalities. Congruence closure combines the resulting equations. For
example, associativity, a left unit and a left inverse suffice for both
cancellation directions. The [recurrence and algebra examples](spec/auto_inductive_algebra.sat)
use a custom structure with operations named `join` and `undo`.

For ℕ and ℤ, `auto` uses the exact bounds for division by a positive `k`.
The lower endpoint is included and the upper endpoint is excluded. For example,

```text
+ bucket (n q k : ℤ) (hk : 0 < k) (lo : q*k ≤ n) (hi : n < (q+1)*k) : n/k = q := by auto
```

Use `div_eq_iff.int n q k hk` to rewrite the equality as those two bounds.
`le_div_iff_mul_le` and `div_lt_iff_lt_mul` compare a quotient with a bound
directly. For the other two comparisons, `lt_div_iff_succ_mul_le` and
`div_le_iff_lt_succ_mul` account for rounding by adding one to the bound.
Each has `.nat` and `.int` versions. [More division examples](spec/auto_integer_division.sat)

`nat.exists_least_of P n hn` turns a witness `hn : P n` into
`∃ m, P m ∧ ∀ k < m, ¬ P k`; `nat.exists_least P h` takes an existential
witness instead. `nat.least_le` bounds a least index by any witness, and
`nat.least_unique` identifies two least indices. The property need not be decidable.
`apply nat.strong_induct P` supplies every smaller case in the induction step.
`nat.reverse_induct P bound base step n hn` descends from `base : P bound`
to `n ≤ bound`, with `step` allowed to use every level strictly above `n`
and at most `bound`. `nat.infinite_descent` rules out a property whose every
witness yields a strictly smaller witness. For sequences, `nat.descent_bound`
needs strict decrease only on a finite prefix and proves `f n + n ≤ f 0`;
`nat.no_infinite_descent` rules out strict decrease at every natural index.
From `f 0 ≤ n`, `nat.exists_nondecreasing_step` gives some `k ≤ n` with
`f k ≤ f (k + 1)`. If the sequence is weakly decreasing through `n`,
`auto [nat.exists_nondecreasing_step]` finds a pair of equal adjacent values.

`list.foldl step xs state` runs an element-first step (`step element state`) from
left to right; `list.foldr` combines from right to left. Both are included by
default, with append, map, invariant, commutation, preservation and fixed-point
lemmas. `list.foldl_invariant step p h xs state hs` lifts a step rule
`h : ∀ x s, p s → p (step x s)` and initial fact `hs : p state` to a whole run.
The `_invariant_on` variants need the step rule only for members of `xs`.
The `_invariants` variants preserve two mutually dependent facts. They infer
both predicates from a step theorem of the form
`∀ x s, p s → q s → p (step x s) ∧ q (step x s)`:
`exact list.foldl_invariants step_rule xs state hp hq`.
`_commutes` transports a run through a map between state types; `_preserves`
lifts an unchanged quantity. The same rules are available for `list.foldr`.

List predicates have reusable proofs: `list.all_mem p xs x hx hp` extracts `p x`
from membership `hx` and `hp : all p xs`; `list.all_of_mem` builds `all` from
memberwise facts. `rw [list.all_iff]` converts `all p xs` to `∀ x ∈ xs, p x`.
`list.all_imp`, `list.all_map` and `list.all_append` transform, map and combine
these predicates without another list induction.

Bare `auto` transfers facts between `all p xs` and `∀ x ∈ xs, p x`.
It can reconstruct this equivalence directly from the empty and cons
equations, including for user-defined predicates with the same recursion.
Membership and the pointwise implication must concern the same list.
For an invalid fold invariant, `auto` tries the empty list and a singleton
as appropriate. It reports a counterexample only after checking the full
context and the negated goal. [Examples](spec/auto_list_predicates.sat)

Bare `auto` proves `all P [a,b,c]` from proofs of `P a`, `P b` and `P c`.
It can reuse a proved tail and retrieve closed item theorems by their exact
statements. If one item is missing, the diagnostic names its proposition.

### Optional libraries

The optional prelude catalogue (6,300+ verified modules, 0 custom axioms outside `core.sat`, `real.sat`, and `real_completeness.sat`) lives under [`doc/PRELUDE.md`](doc/PRELUDE.md), grouped by domain:

| Domain | Namespaces | Catalogue |
| --- | --- | --- |
| Dyadic tensors & spectral cut prices | `dyadic.*` | [`doc/prelude/dyadic.md`](doc/prelude/dyadic.md) |
| Equiangular lines & finite frames | `finite.*`, `graph47.*`, `simple.*` | [`doc/prelude/equiangular.md`](doc/prelude/equiangular.md) |
| Modular forms, CM arithmetic, graded frames & RH frontier | `modular.*`, `cm.*`, `frames.*`, `rh.*` | [`doc/prelude/modular.md`](doc/prelude/modular.md) |
| Algebra, Lie theory, Weyl characters & FLT | `algebra.*` + root FLT modules | [`doc/prelude/algebra.md`](doc/prelude/algebra.md) |
| Analysis, logarithms, p-adic & number theory | `analysis.*`, `log.*`, `number_theory.*`, `padic.*` | [`doc/prelude/analysis.md`](doc/prelude/analysis.md) |
| Recurrences, sums, intervals, rounding & combinatorics | `combinatorics.*` + root modules | [`doc/prelude/general.md`](doc/prelude/general.md) |

Legacy flat imports (`dyadic_*`, `finite_*`, `graph47_*`, `simple_*`, `log_*`) resolve transparently to their dotted module names and share the same `.satc` cache entries. Regenerate the inventory tables and modular frontier summary with `python3 bits/tungsten-satori/scripts/gen_prelude_index.py`.

## Design notes

* `+` for theorems and `->` for definitions mirror Tungsten's `+ Class` / `-> method`.
  Theorems are the most frequent declaration, so they get the shortest token.
* The solver is an untrusted oracle with an independent checker, matching the
  original reason Wassat and Wrat are separate bits. Satori depends on the solver
  bit through its Bitfile only.

## Use: the OpenAI math families

**Provenance.** Satori was designed and implemented for this project, in response to the owner's request (session
3039114e, 2026-10-10 19:35 EDT) to "implement the general idea in a LEAN-like language … with a better, more concise syntax" and to
"put the new proving language in bits/tungsten-satori". Its first commit (996b71c7e, 2026-10-10 20:16) added the
kernel, evaluator and tactics, together with `core/svg` and `core/raster` for the families' figures. The owner's `+` / `->`
declaration syntax and the symbolic `sat` tactic followed at 20:44 (f28267e2b). The first family (156, Borsuk) was committed at 20:49
(`~/math` af0994ef). Everything since (26 commits: big operators, opaque constants, split mode, nested patterns, the prelude modules,
soundness fixes) was driven by the families.

Satori was written for one project: to restate the 372 result families of OpenAI's math release
(`~/code/edge/openai/math`) in a language far more concise than Lean. Each family's rebuild in `~/math/openai/families/`
has a `.sat` file that checks with `satori check -j 1`. `~/math/openai/SATORI_VS_LEAN.md` lists every family's line counts.

**A new result, kernel-checked.** `~/math/openai/families/156-borsuk-nine/borsuk_eleven.sat` proves
`borsuk_number_eleven`: the Borsuk number of OpenAI's nine-dimensional projector set is exactly 11. OpenAI's paper leaves that
value open. The file has 83 theorems, checks in 55 s, and its trust base is
`[oracle:arith, oracle:ring, oracle:sat, axiom:minkowski_weyl, axiom:openai_cover_to_ten_system]`:
- the 11-cell certificate is checked by `decide`;
- the Voronoi and convexity argument is proved;
- the textbook representation theorem enters as one generic axiom;
- the lower bound uses OpenAI's own Lean reduction and the 3-line `no_ten_system`.

The same certificate check on ten centres fails, as it must.

* **All 372 files:** 26,473 non-blank, non-comment Satori lines in total (median 58 per family, 90th percentile 123).
* **The 138 families with a Lean development in the release:** 11,640 Satori lines against 8,594,590 Lean lines. This aggregate is
  *not* a like-for-like ratio. A Satori file imports the paper's deep analytic steps as named axioms (`axiom:` tags make that visible
  in every theorem), while the Lean developments prove them.
* **Like for like:** where both prove the same statement, the difference comes from the evaluator, the checked oracles and the
  notation, not from omitted mathematics.

  | statement | Lean (OpenAI) | Satori |
  |---|---|---|
  | Borsuk in dimension 9, finite core: no ten-system exists | `FiniteCases/`, 66,297 lines | 3 lines (`intro`, `obtain`, `sat`; LRAT re-checked by the kernel) |
  | Catalan's constant, mod-101 matrix certificate | `FiniteMatrices/`, 395,415 lines | 72 `decide` theorems (plus a 201-line data file) |
  | Jacobsthal's function, the statement | `Model.lean`, 20 lines | 8 lines |
  | Ostmann's inverse Goldbach, main theorem from Lemma 2.2 and Theorem 2.3 | inside 609,199 lines | 3 tactic lines |

  These are the rows in the families' READMEs (`156-borsuk-nine`, `005-catalan-irrational`, `021-jacobsthal-quadratic`,
  `013-ostmann-goldbach`).
* **Every like-for-like row in the family READMEs.** Each row below has the same statement proved, or the same object defined,
  on both sides, collected from the "Satori vs Lean" sections of all 372 READMEs. Rows where Satori checks instances and Lean proves
  the general case are excluded.

  | family | statement or object | Lean | Satori |
  |---|---|---|---|
  | 005 | mod-101 matrix certificate, all 3·48² cells | 395,415 lines (`FiniteMatrices/`) | 72 one-line `decide` theorems |
  | 156 | no ten-system exists | 66,297 lines (`FiniteCases/`) | 3 lines |
  | 156 | the ten-system definition | ≈ 20 lines | 15 lines |
  | 173 | Seymour's second-neighbourhood theorem from its two halves | 22 lines (`Main.lean`) | 12 lines |
  | 173 | the model: oriented graph, first and second neighbourhoods, images | 313 lines | ≈ 20 lines |
  | 050 | the ampleness inequalities | 384 lines (for the paper's b) | 25 lines (for every b ≥ 6) |
  | 162 | hypergraph, cover, intersecting | 48 lines | 6 lines |
  | 028 | the Gaussian-moat model (graph, endpoints) | 38 lines | ≈ 10 lines |
  | 021 | the Jacobsthal statement | 20 lines | 8 lines |

  On these rows Satori is never longer. The ratio runs from about 1.3× (small definitions) to more than 20,000× (finite
  certificates, where the evaluator and `sat` replace step-by-step kernel proofs). These rows are computation-heavy, though, and
  the systematic benchmark below shows they are not representative.
* **Systematic benchmark, two rounds.** In `~/math/openai/benchmarks/like_for_like/`, 339 fully proved Lean lemmas from
  107 families were re-proved in Satori with the same statement and generality. All of them check, with no axiom tags.
  - **Round 1** used the original Satori: no library, no `nlinarith`/`positivity`/`omega`. Satori came out **2.0× longer**.
    Files re-proved abs, min/max, pow, cast and div/mod facts by hand.
  - **Round 2** (`like_for_like_v2/`) re-proved the same 339 statements after `import arith` (561 proved lemmas) and the
    new tactics were added. The coordinator checked the statements identical, all files checking, and no axioms.

  | | Lean + Mathlib | Satori round 1 | Satori round 2 |
  |---|---|---|---|
  | statement + proof lines | 2,306 | 4,642 | **1,293** |
  | aggregate / median line ratio Satori/Lean | | 2.00 / 1.71 | **0.57 / 0.55** |
  | non-whitespace characters (layout-independent) | 69,973 | 89,593 | **58,336** (0.83×) |
  | Satori shorter / equal / longer (lines) | | 61 / 25 / 253 | **266 / 51 / 22** |

  **Round 3** (`like_for_like_v3/`) closed the remaining losses with `nlinarith` over ℕ and 102 more Mathlib-backed library lemmas
  (`import hyperbolic` for sinh/cosh). On 343 pairs Satori is **0.54× Lean in lines and 0.82× in characters**: shorter in 280
  pairs, equal in 62, and longer only in 027, whose short proof needs a 3-line `iter` definition that Mathlib supplies.

  The remaining 22 losses need library lemmas Satori lacks (`zero_pow`, prime divisibility, sinh/cosh, ℕ division) or
  `field_simp`, `split_ifs` and `nlinarith` over ℕ. The round-2 README lists each loss and its cause.
* **What carries the concision:**
  - The evaluator decides bounded quantifiers and literal arithmetic, so finite checks are one `decide`.
  - `sat` turns combinatorial cores into a kernel-checked LRAT refutation.
  - `ring` and `arith` (`linarith`) check certificates instead of replaying proofs.
  - Higher-level predicate modules (`graph`, `real`, `poly`, `nat`) let statements say what the paper says.
  - Tungsten programs compute the certificates (inverse matrices, coset tables, Steenrod-algebra data, braid invariants) that Satori
    re-checks, so the heavy computation stays in Tungsten and only the check enters the kernel.

## Soundness checks

Satori's claims are only as good as its kernel. Two spec files exercise the rejection side:

* `spec/ring_soundness.sat`: `ring` must reject an identity that is false as polynomials.
* `spec/must_fail.sat`: nine false statements. Each must be refused:
  - `decide` on false arithmetic, divisibility and bounded quantifiers;
  - `ring` on (x + y)² = x² + y²;
  - `linarith` on contradictory orderings and on x² ≥ x;
  - `sat` on a satisfiable claim ("the formula is satisfiable").

  The ninth statement is derived from a deliberately false `axiom`. It checks, but it carries the tag `axiom:a_false`, which is how
  imported assumptions stay visible.

The file also holds four parser-trap cases (TUNGSTEN_ISSUES #98, #100, #105). In those, a proof block is dropped or misread, and
the check fails closed with "unsolved goals" or an unknown name. A false goal is never admitted.

Two more cases (`leak4`, `leak5`) record a tactic bug found on 2026-10-12. `obtain ⟨a, b⟩ | ⟨c, d⟩` continued the second
alternative's tuple on the globally first open goal, so `d` appeared in the first branch. Even before the fix
(`destruct_rest` in `lib/tactics.w`), the kernel refused both false theorems: "proof leaves assumptions: 1 < 0 ∧ 1 < 0" and
"x is free in hypothesis". The tactic layer is untrusted, and the kernel's assumption tracking caught the bug.

`spec/auto_truth_table.py` independently evaluates 4,624 two-variable propositional
formulas with conjunction, disjunction, implication, equivalence and negation.
It also tests 256 mixed formulas, 256 systems of overlapping equivalences,
all 256 sign patterns of an eight-variable cycle, 256 pairs of
three-way choices with signed inputs and varying rules, 256 nested
formulas with a shared intermediate result, 256 reordered equivalences
with and without missing terms, and 256 instances of currying and
distributivity with correct and altered connectives. It tries all 256
valuations of each eight-variable formula and checks every proof outcome
and reported counterexample. Another 88 formulas compare two circuits
of 56 gates each, including implication chains and reordered conjunctions
and disjunctions of up to 40 outputs. The audit evaluates both circuits
for every input and checks the intermediate values in each counterexample.
Another 40 formulas compare circuits that regroup equivalences, factor
common inputs and implement a Boolean selector in two different ways.
The audit also checks all 256 input assignments to 96 connected gates.
In each equation order it checks eight direct output claims, 16 claims
with a single trigger and 16 claims with a compound condition. Each
has a unique counterexample. It also checks eight proofs that a known
output forces an input and eight counterexamples after flipping the input.
Another 96 gates each combine a choice with the fact needed to resolve
it. For both equation orders the audit checks eight proofs that a late
output forces the first input and eight counterexamples to the opposite claim.
A further 112 formulas use 128 variables.
Of these, 96 have a unique falsifying assignment, so the audit can
check every reported value without enumerating the entire truth table.
The first 32 cases use literals alone. The next 32 use 112 inputs
to determine 16 outputs, placing the expressions both before and after
the input literals. The last 48 supply 104 dependent equations in reverse
order. For each of 16 input patterns, the audit requires a proof of all
104 outputs and checks counterexamples to two false claims.
Run `sh bits/tungsten-satori/spec/cli_spec.sh /path/to/satori` from the
Tungsten root to run this audit and the focused CLI and automation regressions against
a freshly built binary. Run `ruby bits/tungsten-satori/spec/release_spec.rb`
to check that holdout scoring detects changes to either executable in
either release. This test uses local fixtures and needs no private bank.

Run an interpreted proof spec with `python3 scripts/run-satori-spec.py SPEC.w`
from the Tungsten root. The runner serializes Satori interpreters across test
invocations and applies a 2048 MiB footprint limit. Set `SATORI_TEST_MEMORY_MB`
to a value from 1 to 4096 to adjust it.

Run the whole file with `satori check -j 1 spec/must_fail.sat`. The expected verdict is `FAILED (20)`, with f9 checked and
tagged. Split workers use the executable running the driver; rebuild the installed
`bits/tungsten-satori/bin/satori` to test source changes through that binary.
`spec/core_axioms_spec.w` evaluates the 194 foundational axioms on 4,575 random instances: 0 contradictions.
`spec/kernel_smoke.w` exercises the inference rules. As of
2026-10-12 all eight are refused for the stated reason. All 372 family files check, and every theorem in them carries its
trust tags (`axiom:…`, `oracle:sat`, `oracle:ring`, `oracle:arith`).

## The SAT solver: decision

The question was whether Satori should incorporate the SAT solver (the `tungsten-wassat` bit). The decision is to **incorporate it as
an untrusted oracle, not into the trusted base**. Concretely:

* `by sat` (`lib/satbridge.w`) expands the goal's bounded quantifiers into a propositional formula and Tseitin-encodes it. It calls
  the solver (`$SATORI_SOLVER`, else `bits/tungsten-wassat/bin/wassat --lrat`) under a memory and time watchdog, and caches proofs by
  content hash. **The kernel re-checks the LRAT refutation** (`checkers.w`), and the theorem carries the tag `oracle:sat`.
* The solver stays a separate bit, referenced only from the Bitfile. A bug in the solver can make `sat` fail, but never makes a false
  theorem check. The solver can also be optimized or replaced (any LRAT-producing solver works through `$SATORI_SOLVER`) without
  touching the kernel. This is the same split as the original Wassat/Wrat pair.
* Merging the solver's source into Satori was rejected: it would add a CDCL engine to the code that has to be trusted, for no gain in
  what can be proved.
* **Name and packaging.** Decided by the owner on 2026-10-12, and confirmed after considering the alternatives: **keep "wassat" as
  is, as its own bit**. The alternatives were renaming it (koan, lantern, spar, saturn, satellite) and rolling it into Satori as a
  second binary. Satori keeps calling it as a separate, watchdog-guarded process whose LRAT proofs the kernel re-checks. For reference: the suggested replacement was **koan**: a short puzzle whose answer is checked, next to
  Satori. Alternatives: *lantern*, *spar*. The rename is the owner's call and is not done here, because the bit's name is referenced
  by other active projects (`~/math` SAT campaigns, DETOUR's SAT rollout, Lonely Runner certificates, the `.wrat` format). Satori itself
  depends on the name in exactly two places, the Bitfile line and the default path in `satbridge.w`. After a rename, set
  `SATORI_SOLVER` or update those two lines.

## Checking CNF state transfers

A transfer gives a constant substitution that sends every model matching a
source guard to a model matching a target guard and leaving the source. The
witness is a DIMACS file with the original variable count and exactly three
rows. Read each of the first two rows as a conjunction of signed literals,
for the source and target respectively. The third row sets the listed
variables to the indicated truth values. All other variables retain their
values.

    satori emit-transfer original.cnf transfer.cnf counterexample.cnf
    wassat counterexample.cnf --lrat transfer.lrat
    satori check-transfer original.cnf transfer.cnf transfer.lrat

The last command reconstructs the counterexample formula and checks the
hinted propagation proof inside Satori. Only proof generation needs a solver.

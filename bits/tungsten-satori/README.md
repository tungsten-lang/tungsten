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
bits/tungsten-satori/bin/satori file.sat            # prebuilt release binary
bits/tungsten-satori/bin/satori check -j 4 file.sat # split mode
bits/tungsten-satori/bin/satori check --incremental file.sat
```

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
/tmp/satori prove bits/tungsten-satori/benchmarks/discovery/eisenstein.sat > /tmp/found.sat &&
  /tmp/satori check --audit --no-cache /tmp/found.sat
```

The [historical survey](benchmarks/history/README.md) reports what the
solver finds with the default prelude, with recurrence rules and with
additional descent proofs. For example, it can construct a missing
predicate `fun i => ¬f i i` from a proposed enumeration. For Fermat's
right-triangle theorem, import [pythagorean](prelude/pythagorean.sat)
to give search the checked descent argument.

[ProofDiscovery](lib/discovery.w) ranks previously checked lemmas by the
symbols in the goal and its hypotheses. For an existential of the form
`∃ y, R inputs y` it can work backwards through rules for R, recursively
finding values for their inputs. Each proposed witness goes through the
ordinary tactic elaborator. Search tries applications, rewrites, logical
steps and arithmetic on isolated goals. The [proof graph](lib/discovery_frontier.w)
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

[Lemma and function search](lib/invention.w) can propose a completing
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

Search can also fit rational functions of degree at most four in each
of the numerator and denominator. Import `arith` for `field_simp` to
discharge denominator obligations. [Norm witnesses](lib/norm_witness.w)
give explicit functions for sums of squares and can infer d in
f² + d g². [Formal series](prelude/formal_series.sat) support search
for the first nonzero coefficient and its order together, including
symbolic Cauchy products.

[Coordinate discovery](lib/coordinates.w) offers DETOUR several
decompositions F(G) in up to eight variables, including shifts of G.
Given polynomial roots in the last argument of a function it also
tries their monic product and checks any normalization separately.
A shorter formula can win, or a side condition can force a different
degree or origin. [Extension search](lib/extension_witness.w) can
find polynomial relations through degree 32. [Primitive element
search](lib/primitive_search.w) works over the standard monomials of
a quotient of dimension up to 32. It can combine variables and products
with independent coefficients and fit point constraints, even at points
outside the variety of the defining equations. For x³ = 2
and y⁴ = 3 it chooses H = xy³ and recovers x = H⁴/54 and y = H³/18.
Rank tests and proof construction have finite work budgets.

[Gröbner reduction](lib/polynomial_ideal.w) accepts up to twelve input
equations. It chooses low-cost substitutions, partitions the remaining
equations by shared variables and orders the variables in each block
before Tungsten’s labelled basis computation. It maps the multipliers
back to the original variables and equations. Both discovery and the
polynomial fallback in `auto` use these to produce checked identities. For x² = y and xy = 1,
the certificate for y³ = 1 is
y³−1 = −y²(x²−y) + (xy+1)(xy−1).

[Auxiliary object search](lib/auxiliary.w) inverts polynomial formulas for
observables of a constructor. In the [curve tests](benchmarks/discovery/curves.sat)
it infers the coefficients of a monic cubic from a discriminant and can
also recover the integer scale. Different candidate curves compete in
DETOUR. A second invariant fixes the sign, and a positivity proof can
establish nonsingularity. The [conditional modular reduction](prelude/frey_reduction.sat)
combines existing arithmetic with explicit hypotheses for the outstanding
representation and modularity theorems.

[Bridge search](lib/discovery_bridges.w) joins local implications and
synthesizes missing arguments, including functions of one or more inputs.
[Symmetry search](lib/symmetry.w) solves coefficient equations for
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

For a single split sl₂ string, [exact descent](lib/sl2_conic.w) on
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
[explicit brackets](lib/natural_bracket.w) attain the bounds. For degree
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
[builds every fundamental representation](lib/fundamental_module.w).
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
These are character identities. They do not construct invariant
subspaces of the tensor product.
The existence of these certificates for every irreducible module
remains open in the prelude.

[The dimension proof](prelude/algebra/weyl_dimension.sat) uses the
principal specialization and a grading by lowering edges. It derives
the dimension formula from the specialized character identity, which
it proves for all A₁ strings. For a finite spectrum the generator checks
one sufficiently large integer specialization independently.

`satori discover-highest A2 1,1` builds the eight-dimensional adjoint
module from the two Dynkin labels. The [generator](lib/highest_certificate.w)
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
Satori [constructs unitary examples](lib/unitary_certificate.w) with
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
| [`finite_set`](prelude/finite_set.sat) | Finite list covers, indexed unions, images and preimages under injective maps. |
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

The [finite set prelude](prelude/finite_set.sat) defines `set.finite P`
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
sets reachable from its successors. The [finite-set lemma](prelude/finite_set.sat)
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

Optional:
* `import geometric`: finite geometric sums over ℤ, ℚ and ℝ, with no
  division or excluded rates. `sum_below.geometric_step r A n` sums
  `(r - 1) * A * r^i` to `A * (r^n - 1)`.
  `sum_below.arithmetic_geometric r n` gives the denominator-cleared identity
  for `Σ (i + 1) r^i`, including `r = 0` and `r = 1`.
  `sum_below.geometric_bound` and `sum_below.geometric_bound_add` bound a
  sum by one or two geometric increments; their pointwise hypotheses only
  cover `i < n`.
  `sum_below.weighted_geometric_bound f w r A B n hw h` sums `w^i * f i`
  from `f i ≤ (w*r - 1)*A*r^i + (w - 1)*B`, yielding
  `A*((w*r)^n - 1) + B*(w^n - 1)`. Only the weight `w` must be
  nonnegative; `r`, `A`, and `B` may be signed. All five rules use
  `.int/.rat/.real` suffixes and permit empty sums.
* `import recurrence`: `recurrence.linear_lower` and `linear_upper` turn
  constant one-step drift into `A + n*d` bounds from an initial bound `A`.
  `geometric_eq` proves `f n = f 0 * r^n` from `f (i+1) = r*f i`, including
  negative rates. `geometric_upper` and `geometric_lower` compare with
  `A*r^n`; they require `0 ≤ r`, but `A` may be signed. These rules have
  `.nat/.int/.rat/.real` variants.
  `recurrence.geometric_forcing` handles
  `f (i+1) ≤ b*f i + c*q^i` with `0 ≤ b ≤ q` and `f 0 ≤ 0`, proving
  `(q-b)*f n ≤ c*(q^n-b^n)`. It has `.int/.rat/.real` variants, permits
  signed `c` and equal rates, and does not divide by `q-b`.
  `recurrence.affine_transform f r c A B balance step n` solves a scaled
  affine recurrence: if `f(i+1) = r*f(i) + c` and `A*c + B = r*B`, then
  `A*f(n) + B = (A*f(0) + B)*r^n`. It has all four numeric variants.
  For ℤ, ℚ and ℝ, `affine_closed` gives `(f(0) + A)*r^n - A` when
  `c = (r - 1)*A`; `affine_zero` uses `f(0) = 0` to give `(r^n - 1)*A`.
  These equalities allow zero, unit and signed rates and introduce no division.
  `recurrence.count` recognizes a natural counter starting at zero and
  increasing by one, using only the kernel. `linear_eq` recognizes constant
  increments and preserves an arbitrary initial value.
  `recurrence.quadratic f a b c base step n` proves `f(n) = a*n*n + b*n + c`
  from `f(0) = c` and `f(i+1) = f(i) + 2*a*i + (a+b)`.
  `recurrence.cubic` similarly recognizes `a*n³ + b*n² + c*n + d` from
  initial value `d` and increments `3*a*i² + (3*a+2*b)*i + (a+b+c)`.
  These three polynomial rules have `.nat/.int/.rat/.real` variants, with
  the index cast to the result type; coefficients may be zero or signed
  where the type permits them.
  With this import, `auto` also recognizes counters and polynomial closed
  forms up to degree three, inferring coefficients from expressions such as
  `n*(n+2)` or `3-(n:ℤ)^3`. It checks the initial value and every recurrence
  step using the existing proved rules. Scaled sums such as `2*s n` work too;
  name auxiliary facts when needed, as in `auto [cr_closed]`.
  See `examples/compact_polynomial_recurrence.sat`.
  `auto` also recognizes shifted geometric formulas such as
  `4*f n+3 = 3*9^n` and, over signed types, `f n = A*r^n+B`.
  It checks the initial value and geometric step without a sign restriction
  on the rate, including zero and one. For natural numbers, put any constant
  offset on the sequence side. See `examples/compact_affine_geometric.sat`.
  Small closed-form identities also use the proved `recurrence.identity`
  induction pattern: `auto` checks the base and one step with the current-index
  equality as its induction hypothesis. This covers index factors such as
  `2*f n = n*2^n`, shifted exponents through `n+3`, and weighted geometric sums.
  The step uses bounded algebra, without another general proof search.
  See `examples/compact_recurrence_identities.sat`.
  Identities may also combine up to four distinct sequence values at the same index;
  their definitions or supplied initial values and step equations must prove
  the base and induction step. See
  [compact_coupled_recurrences.sat](examples/compact_coupled_recurrences.sat).
  When recursion changes a second argument, `auto` can keep that parameter
  universal in the induction hypothesis. Initial values and steps must hold
  for every parameter value; point assumptions are insufficient. See
  [compact_recurrence_families.sat](examples/compact_recurrence_families.sat).
  `geometric_linear f r c step n` recognizes `f(i+1) = r*f(i) + c*r^i`
  and proves `r*f(n) = (r*f(0) + c*n)*r^n` for all four numeric types.
  `geometric_linear_succ` gives `f(n+1) = (r*f(0) + c*(n+1))*r^n`,
  including at rate zero. For ℤ, ℚ and ℝ, `geometric_forcing_eq` handles
  `f(i+1) = r*f(i) + c*q^i` with arbitrary rates and initial value:
  `(q-r)*f(n) = (q-r)*f(0)*r^n + c*(q^n-r^n)`.
  `geometric_sum f r base step n` recognizes a local cumulative sum with
  `f(0) = 0` and `f(i+1) = f(i) + r^i`, proving `(1-r)*f(n) = 1-r^n`.
  With this import, `auto` recognizes geometric sums and proves the
  `geometric_forcing` bound from the initial value, step, and rate assumptions.
  Existing sequence definitions work directly; see
  `examples/compact_geometric_recurrence.sat`.
  These equalities require no division or sign assumptions; use
  `geometric_linear_succ` for an informative formula when the two rates agree.
  For natural sums, `auto` proves `r*s(n) + 1 = (r+1)^n` from zero initial
  value and increments `(r+1)^i`. The equivalent form
  `(r-1)*s(n) + 1 = r^n` requires `1 ≤ r`; subtraction on ℕ is truncated.
  See `examples/compact_natural_geometric.sat`.
* `import progression`: `sum_below.arithmetic a d n` sums `a + d*i` for
  `i < n`; `arithmetic_squares` sums `(a + d*i)²`. For ℚ and ℝ, the
  results are `n*a + d*n*(n-1)/2` and
  `n*a² + a*d*n*(n-1) + d²*n*(n-1)*(2*n-1)/6`.
  The `.int` variants multiply the sum by 2 or 6 to avoid division;
  `.nat` variants move negative terms to the left to avoid truncated
  subtraction. All permit empty sums, constant progressions and signed
  starts/steps where the type permits them.
  `recurrence.arithmetic_shift` and `square_shift` recognize local recursive
  sums: `s 0 a = 0`, and `s (i+1) a = a + s i (a+d)` or
  `a² + s i (a+d)`. The step must hold for every starting value `a`.
  `sum_below.index` and `index_squares` give the familiar sums of `i`
  and `i*i` directly, with `.rat/.real` variants.
* `import plane_quadratic`: `plane_form.rat/.real h11 h12 h22 x y` is the symmetric form
  h11 x² + 2h12 xy + h22 y². `plane_form.quarter_turn_trace` gives H(a, a) + H(a⊥, a⊥) = |a|² tr H
  for a⊥ = (−a2, a1); `plane_form.strict_trace` and `plane_form.strict_divergence` are the two
  weighted forms of the strictness test H(a, a) + H(b, b), b ⊥ a, |b|² = 1 + |a|² (the second is the
  algebra behind its divergence form). See `spec/plane_quadratic.sat`.
* `import sequence_order`: `sequence.monotone` and `sequence.antitone` lift
  adjacent inequalities to any two ordered natural indices.
  Their `_on` variants need the step inequality only for `a ≤ i < b`.
  All four rules have `.nat/.int/.rat/.real` variants. For example,
  `sequence.antitone.rat f step a b hab` proves `f b ≤ f a`.
  `nat.interval_induct P a b hab base step` propagates a property across
  the same finite interval; the base and every step before `b` are required.
  `sequence.descent_on.nat f n step` bounds a natural-valued rank that loses
  at least one per step: `f n + n ≤ f 0`. `descent_length.nat` gives `n ≤ f 0`;
  both require the decrease only before `n`. With this import, `auto` applies
  interval monotonicity and these finite descent bounds directly from the
  step assumptions; see `examples/compact_sequence_order.sat`.
  `descent.nat` accepts a global
  step rule, `no_cyclic_descent.nat` excludes a nonempty decreasing cycle,
  and `no_infinite_descent.nat` excludes an infinite strictly decreasing rank.
* `import comparison`: `recurrence.compare.nat/.int/.rat/.real` compares
  two sequences from `f 0 ≤ g 0`, an upper recurrence for `f`, and a lower
  recurrence for `g`, both using `a i * value + b i`. Coefficients may vary
  with the index; premises are needed only before the requested endpoint.
  Signed multipliers must be nonnegative, while values and offsets may be
  negative. Zero multipliers and empty prefixes are supported.
* `import spectrum` gives prime ideals, basic opens `spectrum.D`, closed sets
  `spectrum.V`, and the prime correspondence for a surjective ring map.
  Bare `auto` proves `D(fg) = D(f) ∩ D(g)`. Use `import spectrum_int` for
  integer examples such as the cover by D(2) and D(3). [Examples](spec/spectrum.sat)
* `import localization` characterizes a localization by invertible denominators,
  fraction representatives, and equality after clearing a denominator. For
  `R[1/d]`, `localization.away_spectrum` identifies its primes with `D(d)`.
  `localization.away_lift` extends a ring map exactly when it sends `d` to a
  unit, and `localization.hom_ext` proves uniqueness. [Examples](spec/localization.sat)
* `import affine_gluing` glues sections on two principal opens. Given a
  `localization.two_open_cover i j r s` and agreement `r u = s v` on their
  intersection, `by auto` proves `∃! x, i x = u ∧ j x = v`. The cover comes
  from comaximal elements `f, g` and localizations at `f`, `g`, and `f*g`.
  A power of `f*g` clears the overlap equation, including in rings with zero
  divisors. [Product-ring example](spec/affine_gluing.sat)
  · [A stable-coordinate chart over a commutative ring](examples/localized_chart.sat)
* `import finite_cover` glues fractions on any finite list of principal opens.
  Supply a partition of unity, denominators that are powers of their generators,
  and pairwise equality after restriction to each overlap. Then `by auto` proves
  that there is a unique global section. With packaged chart maps and restrictions,
  the proof needs only the cover and pairwise agreement. [Finite-cover examples](spec/finite_cover.sat)
* `import dual_number` gives dual numbers over a commutative ring. A map
  extending a given scalar map is determined by the image of ε, which can
  be any square-zero element. [Examples](spec/dual_number.sat)
* `import derivation` proves the power rule for a derivation along a ring map
  and constructs the ring map `x ↦ f x + ε D x`. [Dual-number examples](spec/derivation.sat)
* `import localized_derivation` lets `auto` extend a derivation uniquely from
  a commutative ring to its localization. At a point, differentiate a fraction
  using `d*y = a` and the inverse of the value of `d`. [Fraction examples](spec/localized_derivation.sat)
* `import derivation_real` computes monomial derivatives at a real-valued
  point. Given the coordinate-ring identity `t^(m+1) g = 1`, `auto` can
  differentiate the density and compute a weighted divergence. [Coordinate calculation](examples/coordinate_bracket.sat)
* `import scale` supplies rational and real division lemmas. Given `0 < e`,
  bare `auto` proves `∃ x, a ≤ x ∧ b ≤ e*x` for arbitrary thresholds.
* `import power_bound` checks a list of small powers and rounded-down rational
  bounds. At each step the proof checks the rounding and nonnegative base.
  [The 2,080th-power example](examples/rounded_power.sat)
* `import power_tangent` gives Bernoulli's inequality and finite AM–GM over ℚ and ℝ.
  Given nonnegative terms with `(n:ℝ)*z = (∑ i < n, f i)`, bare `auto` proves
  `(∏ i < n, f i) ≤ z^n`, including the empty product. Two values may also
  have arbitrary natural multiplicities. [Examples](spec/power_tangent.sat)
* `import principal` gives integer congruence modulo any generator `m`.
  `principal.congruent m a b` means `a - b = m * k` for some integer `k`.
  Given congruent inputs, `auto` carries the relation through sums, differences,
  products, negation and natural powers. At `m = 0` it means equality.
  [Examples](spec/principal.sat)
* `import linear2`: elimination and uniqueness for two linear equations over
  ℤ, ℚ and ℝ. `linear2.eliminate` gives the two determinant identities without
  division, including singular systems. `linear2.unique` proves equal inputs
  from equal outputs when the determinant is nonzero; `linear2.zero` handles
  two homogeneous equations. Use `.int/.rat/.real` to choose the scalar type.
* `import amortized`: `run.final next xs s` executes requests in order;
  `run.total next cost xs s` adds costs evaluated before each transition.
  Both functions take state-first callbacks, `next state request` and
  `cost state request`. `run.potential` lifts a per-step cost/potential bound
  to a whole run while preserving a state invariant. `run.ratio` uses a
  multiplier times another accumulated cost; `run.ratio_bound` drops a
  nonnegative final potential and `run.ratio_zero` also uses zero initial
  potential. These rules have `.rat/.real/.int` variants and only require
  bounds on allowed requests and valid states. For a step theorem shaped as
  `∀ s, P s → ∀ x, Q x → P (next s x) ∧ cost s x + phi (next s x) - phi s ≤ c * opt s x`,
  `exact run.ratio.rat step_rule xs` proves the whole-run invariant and bound.
  `run.total_scale` factors a constant out of accumulated costs. Costs and
  multipliers may be negative; dropping the final potential requires its
  explicit nonnegativity premise.
* `import sequence`: rules for an existing sequence `s` with recurrence
  `rec : ∀ n, s (n + 1) = f (s n)`. `sequence.shift` and `eq_iterate` connect
  it to `function.iterate`; `sequence.invariant` propagates a step invariant.
  `sequence.stable` shows that a fixed state at index `k` persists for `j ≥ k`.
  `forall_of_stable` extends a property from the prefix through `k` to the
  whole sequence; `not_reachable_of_stable` rules out a target property.
  `repeat_after_equal` gives equal futures after equal states.
  For positive periods, `periodic_repeats` finds equal values beyond any bound,
  `periodic_tail` propagates a property from one full period, and
  `periodic_run_bound` bounds a constant run in a nonconstant sequence.
* `import digits` gives `radix.digit base n i`, `binary.bit n i`,
  `binary.test n i` and `binary.popcount width n`. Indices start at the
  least significant digit. Import `binary_digits` for reconstruction.
* `import list_access` gives `list.getD fallback xs i` and `list.tail xs`.
  For example, `list.getD (-1 : ℤ) [4, 6] 2 = -1` holds by reduction.
* `import small_determinants` gives row-major coordinate formulas for
  determinants of order two, three and four over ℤ, ℚ and ℝ.
  `pfaffian4.square` identifies a skew-symmetric determinant of order
  four over ℚ with the square of its Pfaffian.
* `import integer_partitions` gives `partition.sum`, `partition.all`
  and `partition.any` over the partitions of a natural number.
  `import symmetric_characters` also gives `symchar.character lam rho`
  for a representation shape and a cycle type of the same size.
* `import sequence_order` includes `sequence.crossing.real`. If a real
  sequence starts below a level and finishes above it (allowing equality),
  some adjacent pair brackets the level, even if the sequence oscillates.
* `import finite_range`: finite pigeonhole and injection rules.
  `nat.inj_bound m n f bound inj` proves `m ≤ n` for an injection from
  `[0, m)` into `[0, n)`. `nat.inj_bound_le` handles inclusive endpoints
  and pairwise-distinct values. `nat.pigeonhole` produces ordered inputs
  `x < y` with equal images when `n < m`; `nat.pigeonhole_le` handles
  inclusive endpoints. `nat.inj_bound_of_missing` strengthens the size bound
  to `m < n` when a value inside the target range is unused.
  `nat.surjective_of_injective` gives preimages for an injection on `[0, n)`,
  and `nat.unique_preimage` also proves uniqueness within that range.
* `import sum_range`: finite-range sum congruence, strict comparisons and
  recurrence recognition over ℕ, ℤ, ℚ and ℝ. Basic splitting, constant bounds
  and partial-sum monotonicity are already included by `arith` (and `realx`).
  `sum_below.lt_of_le_of_exists_lt` needs weak inequalities throughout the
  range and one strict witness inside it. `sum_below.lt` uses strict
  inequalities throughout a nonempty range. `sum_below.le_const` and
  `sum_below.const_le` allow empty ranges and signed bounds; their strict
  counterparts `lt_const` and `const_lt` require a nonempty range.
  `sum_below.split.real f a b` splits the first `a + b` terms into the first
  `a` and the next `b`; all numeric rules have `.nat/.int/.rat/.real` variants.
  `sum_below.single` and `sum_below.single_out` evaluate sums of
  `f i * (if i = j then 1 else 0)` when `j < n` or `n ≤ j`, respectively.
  `sum_below.single_eq` also permits a separately proved selected value;
  `auto` composes these patterns for nested sums and combines evaluated sums
  with arithmetic, including offsets and local bounds. It also distributes
  small weighted summands, so sums of selected entries need no manual
  distributivity rewrites. All four numeric types are included by `arith`;
  subtraction distribution applies to ℤ, ℚ and ℝ.
  For an equality between weighted sums, bare `auto` collects terms over
  the same range or list and checks the polynomial identity at one index.
  Coefficients may occur on either side. A range of length `n` contributes
  `n*c` for a constant summand `c`. [Examples](spec/auto_sum_ring.sat)
  With `import finite_sum`, a hypothesis `∀ i < n, P (f i)` can guide
  induction on `n`. For example, `auto` proves `P (∑ i < n, f i)` given
  `P 0` and `∀ x y, P x → P y → P (x+y)`. It checks the empty sum and
  the successor case separately, using local or registered closure rules.
  [Examples](spec/auto_sum_induction.sat) include a shifted summand.
  `auto` recognizes a cumulative sum from its zero base and additive recurrence
  (`sum_below.eq_of_recurrence`). It also telescopes successive differences over
  ℤ, ℚ and ℝ, and combines the result with endpoint bounds. Definitionally
  equivalent user-defined sums also use these rules, including wrappers and
  reordered arguments; see `running_total` in the compact sum examples.
  Constant summands and pointwise constant functions also sum with `auto`:
  `sum_below.eq_const` gives `n*c`, and `sum_below.eq_one` counts `n` terms
  equal to one (with the appropriate cast for ℤ, ℚ or ℝ).
  `sum_below.succ_front` extracts the first term and shifts the remaining
  indices by one; it is included by `arith` and used by `auto`. `sum_below.congr` is generic in the summands' type and is
  available with `import arith`; `auto` applies it without naming the lemma.
  `arith` also provides `sum_below.swap` for exchanging two rectangular
  summation ranges, used by `auto` across all four numeric types.
  `sum_below.exchange` exchanges weighted sums when the weighted entries agree
  throughout the rectangle; `auto` proves this condition from algebra or local
  assumptions. Weights may be signed. `sum_below.scale` and `sum_below.add`
  similarly lift termwise scaling or addition identities. `sum_below.sub` lifts
  subtraction over ℤ, ℚ and ℝ. `auto` checks their local premises, including
  identities established by arithmetic.
  `sum_below.mono f a b hab nonneg` compares two partial sums when only
  the added terms, `a ≤ i < b`, are nonnegative; it has all four numeric
  variants and permits negative terms before `a`.
  `sum_below.eq_of_recurrence f s base step n` recognizes a local cumulative
  sum: from `s 0 = 0` and `s (i + 1) = s i + f i`, it proves
  `s n = sum_below n f`. It works for any summand type and uses only the kernel.
* `import quadratic` (also included by `arith`): square-order comparisons and
  weighted-product bounds over ℕ, ℤ, ℚ and ℝ. `le_of_mul_self_le_mul_self`
  removes squares with a nonnegative right-hand value; the corresponding
  `mul_self_le_mul_self_iff` compares squares of two nonnegative values.
  Both have strict variants. `le_mul_of_le_mul_self` combines two lower
  bounds on weighted squares into a lower bound on the weighted product;
  `mul_le_of_mul_self_le` does the same for upper bounds. Weights must be
  nonnegative. Lower bounds need a nonnegative product; upper bounds allow
  either sign of the product. Natural variants
  need no sign premises. All variants are proved from the existing axioms.
  `quadratic_form.bound.real a b c q` extracts `b² ≤ a*c` from
  `q : ∀ x y, 0 ≤ x²*a - 2*x*y*b + y²*c`; `.rat` and `.int` also work,
  including zero diagonal coefficients.
* For a univariate polynomial of degree up to 16 over ℤ, ℚ or ℝ, `auto` can use
  literal bounds or prove a sign on the whole line. It bisects a finite interval
  when its Bernstein coefficients do not settle the sign, and searches for a
  shift with nonnegative coefficients on each infinite tail. Polynomial hypotheses
  can also restrict the domain. For example, from `1 ≤ x^2`, `auto` proves
  `0 ≤ x^4-1` on both rays. It checks the cut points and proves which hypothesis
  fails on each excluded interval. Each certificate is kernel-checked. On failure, `auto` can show an
  exact counterexample such as `t = 1/2 (0 ≤ -1/8 is false)`. It evaluates the
  goal, local hypotheses and explicit hints at that value. Both searches are
  bounded. For an existential goal such as `∃ t : ℚ, 0 ≤ t ∧ p t < 0`,
  the same search supplies the numeral and checks every conjunct.
  [Sign bounds](spec/polynomial_sign.sat) · [Witnesses](spec/polynomial_witness.sat)
* `import coefficient_decision` checks nonnegativity on a closed bounded
  real interval for coefficient lists of any degree, constant term first.
  `ic.solve l h n xs` returns `ic_yes`, `ic_no x` with a point of strict
  negativity, or `ic_more` to request more subdivisions. For l ≤ h,
  `ic.solve_eventual` proves that every sufficiently large n settles the
  question, including polynomials with repeated roots. The theorem uses
  exact real comparisons. Rational examples run by evaluation.
  [Polynomial tests](spec/coefficient_decision_spec.sat) ·
  [Tensor comparisons](../tungsten-arithmetic-geometry/README.md#automatic-wire-comparison-at-arbitrary-degree)

  ```text
  import coefficient_decision

  + example.quartic (x : ℝ) (lo : 1 ≤ x) (hi : x ≤ 2) :
      4*x^2 ≤ x^4 + 4
    have h := ic.yes_sound 1 2 (by decide) 0 [4,0,-4,0,1] (by decide) x lo hi
    simp only [ic.eval] at h
    nlinarith

  #eval ic.solve 1 2 2 [0,3,-5,2]
  ```

  The evaluation prints `ic_no 5/4`. Apply `ic.no_sound` to the answer
  to obtain the interval bounds and the strict inequality.

* `import bivariate_decision` compares positive expressions on [1,2]².
  In `bi.at a x y`, variable 0 means x and all other indices mean y.
  `bi.solve` checks vertical strips and searches a dyadic grid for a
  witness. `bi.decide_pair` also checks the other affine orientation
  and the [two triangles](prelude/bivariate_triangle.sat).

  ```text
  import bivariate_decision

  -> demo.x : sc.Expr := sc_arg 0
  -> demo.y : sc.Expr := sc_arg 1
  -> demo.xy : sc.Expr := sc_product demo.x demo.y
  -> demo.left : sc.Expr := sc_sum demo.xy demo.xy
  -> demo.right : sc.Expr := sc_sum (sc_product demo.x demo.x) (sc_product demo.y demo.y)

  #eval bi.solve demo.left demo.right 1
  #eval bi.decide_pair demo.left demo.right 0
  #eval bi.decide_pair demo.x demo.y 0
  ```

  These print `bi_more`, `bi_yes` and `bi_no 2 1`. The diagonal test
  catches the tie along x = y. Apply `bi.decide_yes` for a proof on the
  square or `bi.decide_no` and `bi.no` for the exact counterexample.
  Every false inequality is eventually refuted. Strict inequalities,
  pairs affine in the same variable by `bi.linear`, and the transformed
  coefficient cases in `bi.covered` have eventual decisions. Other
  nonlinear ties can remain open.
  [Tests](spec/dyadic_pair_order_spec.sat) ·
  [Two wire expressions](../tungsten-arithmetic-geometry/README.md#two-wire-expressions)

* `import dyadic_region_affine` extends bivariate comparison to the
  [exact two-wire domain](../tungsten-arithmetic-geometry/README.md#two-wire-comparison-at-every-arity).
  `db.region_solve d a b n` returns a tensor comparison, a pair of
  separating rates, or `bi_more`. At arity zero it searches just the
  part of the square satisfying xy ≥ 2. Every false comparison has a
  finite refutation, including failures away from the boundary.
  [Rate tests](spec/dyadic_region_solver_spec.sat) ·
  [Signed rational substitutions](prelude/bivariate_rational.sat)

* `import polynomial_union_decision` decides whether f(x) ≥ 0 or
  g(x) ≥ 0 at each point of a closed interval. Coefficients are in
  ascending order. The arguments after the two lists are the depth,
  left endpoint and right endpoint.

  ```text
  import polynomial_union_decision

  #eval ic.solve_either [2,0,-1] [-2,0,1] 0 1 2
  #eval ic.solve_either [4,-3] [-5,3] 0 1 2
  #eval ic.solve_either [4,-3] [-5,3] 1 1 2
  ```

  The first answer is `ic_yes` even though the signs switch at √2.
  The next two are `ic_more` and `ic_no 3/2`. At 3/2 both polynomials
  are negative. Use `ic.either_yes` and `ic.either_no` to turn answers
  into theorems. [`ic.solve_either_complete`](prelude/polynomial_union_decision.sat)
  proves eventual termination with increasing depth for l ≤ h.
* `import quadratic_decision` checks a polynomial on [l,h] × [1,2].
  `bq.verify [[c0,c1],[b0],[a0]] l h n` tests c0+c1·x+b0·y+a0·y².
  Each row may have arbitrary length. `bq.sound` gives nonnegativity
  on success. [`bq.box_iff`](prelude/quadratic_decision.sat) covers
  expression differences of degree at most two in y after cancellation.
  [Section tests](spec/quadratic_sections_spec.sat)
* `import dyadic_quadratic_complete` adds `db.quadratic_solve d a b n`.
  It decides two-wire comparisons at every arity with increasing n
  when the gap is at most quadratic in **either** variable. It also
  preserves all definitive results of `db.region_solve` at the same n.
  [Worked example](../tungsten-arithmetic-geometry/README.md#two-wire-gaps-quadratic-in-either-variable) ·
  [Tensor tests](spec/dyadic_quadratic_spec.sat)
* `import cubic_decision` gives the exact [binary cubic test](prelude/cubic_decision.sat).
  `hc.scalar a b c d` tests whether au³ + bu²v + cuv² + dv³ ≥ 0
  throughout u,v ≥ 0. `hc.scalar_iff` proves the criterion, including
  missing endpoint terms. `hc.eliminate` handles polynomial coefficients
  in a parameter. [Section tests](spec/cubic_sections_spec.sat)
* `import rational_band_complete` checks signed bivariate polynomials
  between rational curves. `rb.Band.mk l h q p r` uses q/r for the
  lower curve and p/r for the upper. `rb.solve` checks the domain
  and returns a proof, an exact counterexample or `bi_more`. On a
  valid domain it eventually decides any gap of degree at most three
  in y. [Example](../tungsten-arithmetic-geometry/README.md#rational-bands) ·
  [Tests](spec/rational_band_spec.sat)
* `import dyadic_cubic_solver` adds `db.cubic_solve d a b n`.
  At any arity it eventually decides every two-wire comparison whose
  difference has degree at most three in x or in y after cancellation.
  `db.cubic_no_iff` preserves the previous counterexamples at each depth.
  [Example](../tungsten-arithmetic-geometry/README.md#two-wire-gaps-cubic-in-either-variable) ·
  [Tests](spec/dyadic_cubic_spec.sat)
* `import dyadic_strip_solver` adds `db.strip_solve d a b n` for
  arbitrary-degree gaps supported in four consecutive values of
  i, j or i−j among terms c xⁱ yʲ. `prd.applies` checks this after
  cancellation. The [composition theorem](prelude/dyadic_solver_composition.sat)
  `sw.combine` adds further positive tests while retaining the original
  search for witnesses.
  [Example](../tungsten-arithmetic-geometry/README.md#two-wire-gaps-in-narrow-exponent-ranges) ·
  [Tests](spec/dyadic_strip_spec.sat)
* `import sturm_enumeration` gives the [Sturm–Tarski identity](prelude/sturm_enumeration.sat).
  For l < h and nonzero p, `cq.twice l h p` returns twice the number of
  distinct roots in (l,h). `cq.test` and `cq.strict` decide nonnegativity
  and positivity on [l,h] for l ≤ h, including the zero polynomial.
  [Tests](spec/sturm_tarski_spec.sat)
* `import sign_restriction` gives `qf.sat`, `qf.valid` and `qf.open_test`
  for Boolean combinations of polynomial sign conditions in one real
  variable. `qf.restrict l h p f` asks whether f holds at some root of p
  in [l,h]. [Tests](spec/sign_decision_spec.sat)
* `import dyadic_wire_formula` decides whether a **single** old spectral
  point satisfies a rule at positive scale (`qw.sat`) or every point
  does (`qw.valid`). `db.wire_exact` decides order on old wire expressions
  without choosing a search depth.
  [Examples](../tungsten-arithmetic-geometry/README.md#simultaneous-conditions-on-one-wire) ·
  [Tests](spec/dyadic_wire_exact_spec.sat)
* `import root_order` checks and compares real roots given by a polynomial
  and a closed isolating interval. [`alg.lt_iff`](prelude/root_order.sat)
  covers overlapping intervals and repeated factors.
  [Tests](spec/sturm_closed_spec.sat)
* `import algebraic_sample` gives `qf.locate l h f n` to enclose one fixed
  satisfying sample for a satisfiable formula. `qf.accept` checks the
  resulting certificate independently of the search.
  [Tests](spec/algebraic_sample_spec.sat)
* `import dyadic_wire_sample` specializes this to rates of old spectral
  points. `qw.track` keeps a single valuation across all depths and
  all positive scales.
  [Example](../tungsten-arithmetic-geometry/README.md#certified-root-witnesses) ·
  [Tests](spec/dyadic_wire_sample_spec.sat)
* `import section_query` projects a polynomial sign query at interior
  roots in y to a sum of signs in x, outside finitely many x.
  [Proof](prelude/section_query.sat) · [Tests](spec/section_projection_spec.sat)
* `import rectangle_decision` gives `bp.test l h p` for nonnegativity on
  [l,h] × [0,1]. `import rational_band_exact` gives `rb.exact w p`
  for the same question between two rational graphs, including the
  domain checks. Both allow arbitrary degree. `import rectangle_powers`
  adds `bp.sparse`, which can compress powers of y before testing.
  [Rectangle tests](spec/rectangle_decision_spec.sat) ·
  [Band tests](spec/rational_band_exact_spec.sat)
* `import dyadic_pair_exact` gives `db.pair_exact d a b` for weak order
  on expressions in the two new wires. `db.project_solve` also searches
  for a separating rate pair when the comparison fails.
  [Examples](../tungsten-arithmetic-geometry/README.md#exact-two-wire-comparison) ·
  [Tests](spec/dyadic_pair_exact_spec.sat)
* `import fiber_query` gives a signed root query at **every** parameter
  where the specialized polynomial is nonzero. `fx.roots` also handles
  the identically zero case. `import rectangle_strict` checks strict
  positivity on a closed rectangle.
  [Query tests](spec/fiber_query_spec.sat) · [Strict tests](spec/rectangle_strict_spec.sat)
* `import fiber_decision` decides simultaneous polynomial sign conditions
  at a common pair of real arguments. `import fiber_quantifiers` leaves
  the first argument free or handles either order of mixed quantification.
  `import band_quantifiers` transfers the tests to rational bands.
  [Formula tests](spec/fiber_formula_spec.sat) · [Band tests](spec/band_formula_spec.sat) ·
  [Mixed quantifiers](spec/fiber_quantifiers_spec.sat)
* `import dyadic_pair_strict` decides strict gain and contact. Use
  `import dyadic_pair_formula` for Boolean rules on one spectral point
  and `import dyadic_pair_sample` for conditional rules and first-rate
  certificates.
  [Examples](../tungsten-arithmetic-geometry/README.md#simultaneous-two-wire-rules) ·
  [Strict tests](spec/dyadic_pair_strict_spec.sat) · [Rule tests](spec/dyadic_pair_formula_spec.sat) ·
  [Tests](spec/dyadic_pair_quantifiers_spec.sat)
* `import tower_scan` searches a rectangle for a pair of real
  algebraic roots and checks sign conditions at both coordinates.
  `import tower_zoom` refines either interval of a checked pair.
  [Root signs](spec/root_sign_spec.sat) · [Queries](spec/tower_query_spec.sat) ·
  [Bisection](spec/tower_refinement_spec.sat) · [Verification](spec/tower_certificate_spec.sat) ·
  [Refinement](spec/tower_zoom_spec.sat) · [Rectangles](spec/tower_rectangle_spec.sat) ·
  [Search](spec/algebraic_scan_spec.sat) · [Lifting](spec/tower_scan_spec.sat)
* `import dyadic_pair_scan` supplies joint certificates for two-wire
  rules. Fix both rates with `qp.verify`, reuse them with `qp.test`,
  or use `qp.can` and `qp.must` to quantify over extensions of the first rate.
  [Examples](../tungsten-arithmetic-geometry/README.md#exact-pairs-of-wire-rates) ·
  [Certificates](spec/dyadic_pair_tower_spec.sat) · [Tests](spec/dyadic_pair_scan_spec.sat)
* `import rectangle_count` counts distinct solutions of polynomial
  sign formulas on a closed rectangle. `qf.count` handles one variable
  and `tf.count` fixes an algebraic first coordinate. `tf.card` counts
  pairs with a depth limit and can return `fc_more`.
  [Finite sets](spec/count_cell_spec.sat) · [Intervals](spec/sign_cardinality_spec.sat) ·
  [Fibers](spec/tower_count_spec.sat) · [Rectangles](spec/rectangle_count_spec.sat)
* `import dyadic_column_count` counts attainable spectral rate pairs,
  their first coordinates and extensions. `import dyadic_rule_count`
  proves implications and counterexamples by comparing finite counts.
  [Guide](../tungsten-arithmetic-geometry/README.md#counting-attainable-rates) ·
  [Rates](spec/dyadic_rate_count_spec.sat) · [Rules](spec/dyadic_rule_count_spec.sat)
* `import sign_select` selects a real solution by its zero-based index.
  `import dyadic_wire_select` selects an attainable old wire rate and
  proves the same valuation realizes it at every positive scale.
  [Guide](../tungsten-arithmetic-geometry/README.md#selecting-by-index) ·
  [Selection](spec/sign_select_spec.sat) · [Rates](spec/dyadic_wire_select_spec.sat)
* `import rectangle_listing` enumerates every pair in a finite solution
  set, ordered first by x and then by y. `import dyadic_listing_rule`
  selects joint rates by index and filters the complete list.
  [Order](spec/lex_listing_spec.sat) · [Fibers](spec/tower_listing_spec.sat) ·
  [Rectangles](spec/rectangle_listing_spec.sat) · [Rates](spec/dyadic_pair_listing_spec.sat)
* `import tower_order` compares triangular certificates with overlapping
  brackets. `import dyadic_listing_check` validates supplied lists using
  the independent count and strict order of neighboring entries.
  [Comparison](spec/tower_order_spec.sat) · [Replay](spec/lex_validation_spec.sat) ·
  [Dyadic replay](spec/dyadic_listing_check_spec.sat)
* `import rectangle_listing_union` and `import dyadic_listing_union` solve
  outer disjunctions separately and merge their certificates.
  [Guide](../tungsten-arithmetic-geometry/README.md#enumerating-joint-rates) ·
  [Union](spec/lex_union_spec.sat) · [Dyadic union](spec/dyadic_listing_union_spec.sat)
* `import rectangle_minimum` and `import dyadic_pair_minimum` find the
  least pair even for infinite sets and distinguish an empty set from
  a nonempty set with no minimum.
  [Guide](../tungsten-arithmetic-geometry/README.md#minimum-of-a-possibly-infinite-set) ·
  [Rectangles](spec/rectangle_minimum_spec.sat) · [Rates](spec/dyadic_pair_minimum_spec.sat)
* `import rectangle_ordinal` and `import dyadic_pair_ordinal` select
  any zero-based rank, including on infinite sets. The prefix lists
  exactly the pairs with finitely many predecessors.
  [Rank proofs](spec/lex_initial_spec.sat) · [Interval sampling](spec/sample_interval_spec.sat) ·
  [Rectangles](spec/rectangle_ordinal_spec.sat)
* `import rectangle_inverse_rank` and `import dyadic_inverse_rank`
  count the predecessors of a supplied solution. The verifier distinguishes
  invalid certificates, pending searches, exact counts and infinite counts.
  `import dyadic_endpoint_search` simplifies the product constraint on the
  two endpoint columns at arity zero.
  [Guide](../tungsten-arithmetic-geometry/README.md#natural-ranks-in-infinite-sets) ·
  [Inverse tests](spec/lex_inverse_rank_spec.sat) · [Rates](spec/dyadic_pair_ordinal_spec.sat) ·
  [Endpoints](spec/dyadic_endpoint_search_spec.sat)
* `import rectangle_dimension` classifies polynomial sign conditions on
  closed rectangles as empty, nonempty finite, a curve or a set with
  interior. `tf.wide_count` counts the first coordinates with infinitely
  many second coordinates. `import band_fiber_projection` extends this
  projection to rational bands with possibly collapsed fibers.
  [Polynomial identities](spec/plane_polynomial_spec.sat) ·
  [Rectangle and band tests](spec/rectangle_dimension_spec.sat)
* `import dyadic_dimension` gives the same classification for attainable
  rate pairs. `qp.dimension_uniform` uses a single valuation per pair for
  all positive scales. `qp.interior_no` provides a nonzero polynomial
  that vanishes on every attainable pair when the interior is empty.
  [Guide](../tungsten-arithmetic-geometry/README.md#dimension-of-joint-rate-sets) ·
  [Dimension tests](spec/dyadic_dimension_spec.sat)
* `import rectangle_difference` classifies the set on which two sign
  formulas disagree. `tf.split_dim` checks disjunctions one branch at a
  time. It also handles overlapping branches.
  [Rank laws](spec/plane_distance_spec.sat) · [Branch tests](spec/rectangle_branches_spec.sat)
* `import band_fast_dimension` extends the dimension classifier to
  admissible rational bands. `rb.room_cert` gives a tower certificate
  for interior even when some columns collapse.
  [Band tests](spec/band_dimension_spec.sat) · [Coordinate tests](spec/band_pull_interior_spec.sat)
* `import dyadic_rewrites` tests whether replacing a spectral rule
  preserves feasibility, infinitude or interior under every common
  restriction. `qp.off_curve` supplies a polynomial covering exceptions.
  [Guide](../tungsten-arithmetic-geometry/README.md#comparing-spectral-rules) ·
  [Rewrite tests](spec/dyadic_branches_spec.sat)
* `import rectangle_pruning` provides replayable certificates for
  nonemptiness, infinitude and interior. `ev.quick` tries supplied
  point hints before exact algebraic search. `ev.check` replays a
  certificate using a proved projection.
  [Rectangle examples](spec/rectangle_evidence_spec.sat)
* `import dyadic_diagnosis` adds `qp.diagnose d f g t n`.
  When a rewrite fails, `qp.confirm` checks a directional witness.
  `qp.restriction` gives a common restriction that separates the rules,
  and `qp.counterexample` lifts the witness to every positive scale.
  [Replay tests](spec/dyadic_conflict_spec.sat) · [Search tests](spec/dyadic_diagnosis_spec.sat)
* `import section_projection_plan` adds `nx.project r f` and the proof
  `nx.project_at r f`. It detects powers that reduce the section to
  a quadratic, handles intervals of either sign for ordinary quadratics
  and falls back to general elimination for other sections.
  [Projection tests](spec/section_projection_plan_spec.sat)
* `import planned_diagnosis` uses this projection for size tests,
  counterexample search and replay. `nx.agrees_iff` and
  `nx.substitute_iff` relate the new implementation to substitution.
  [Nonlinear diagnostic tests](spec/planned_diagnosis_spec.sat)
* `import shared_planner` adds [projection of power bounds](prelude/shared_planner.sat)
  that must hold at the same y. [Projection tests](spec/shared_projection_spec.sat)
* `import shared_diagnosis` lets you pass `mx.plan` to `mp.rule`,
  `mp.diagnose` and `mp.confirm`. Proving `mp.valid` for another
  projection makes the same proofs available to that implementation.
  [Diagnostic tests](spec/shared_diagnosis_spec.sat)
* `import dyadic_power_graph` provides [power graphs](prelude/dyadic_power_graph.sat).
  For every positive n, `dg.interval` gives the exact first-coordinate
  interval of yⁿ = x and `dg.dimension` classifies the rate set as a curve.
* `import interval_witness` gives a [finite interval sweep](prelude/interval_witness.sat)
  with replayable point and interval witnesses. `sweep.stable` is the
  hypothesis that the supplied cuts separate all changes of truth.
  [Sweep tests](spec/direction_spec.sat)
* `import power_distance` adds a [direction solver](prelude/monomial_rank.sat)
  for dyadic comparisons of monomials. `mr.dimension` classifies a rule,
  `mr.agrees` checks substitution and [`mr.check`](prelude/monomial_witness.sat)
  replays evidence for recognized rules. `dg.meet_rank` and `dg.distance`
  compare two power graphs. [Direction tests](spec/monomial_rank_spec.sat)
* `import monomial_count` adds [`mr.count d f n`](prelude/monomial_count.sat).
  When `mr.ready f` holds, `mr.done` proves the counter finishes even
  at depth zero. `dg.meet_count` counts power-graph intersections.
* `import monomial_arity` lets a [single check](prelude/dyadic_rule_arity.sat)
  quantify over arities. The common rate pairs are those at arity
  zero and the union is the set at arity one. [Certificate transfer](prelude/monomial_arity.sat)
  keeps the same rate pair. [Arity and count tests](spec/dyadic_rule_arity_spec.sat)
* `import log_union_count` gives [Fourier–Motzkin elimination](prelude/log_eliminate.sat)
  with strict or weak inequalities. `fme.query` tests nonempty or
  infinite fibers. [`fme.count`](prelude/log_union_count.sat) counts
  points in finite unions, including overlaps. [Polygon tests](spec/log_polygon_spec.sat)
* `import monomial_intersection_count` handles [unequal monomial coefficients](prelude/log_monomial.sat).
  [`mlp.count`](prelude/log_monomial_count.sat) needs no refinement on
  these rules. [`mlp.realize`](prelude/monomial_intersection_count.sat)
  gives the exact pair at a transverse intersection.
  [Monomial tests](spec/log_monomial_spec.sat)
* `import log_branch_certificate` gives [exact witnesses](prelude/log_query_certificate.sat)
  for all four nested fiber tests. [Replay](prelude/log_fiber_certificate.sat)
  checks the original rows using integer powers of positive ratios.
  [Polygon witness tests](spec/log_polygon_witness_spec.sat)
* `import log_monomial_conflict` gives [rate witnesses](prelude/log_monomial_witness.sat)
  for Boolean combinations of monomial comparisons. [`mlp.check`](prelude/log_rule_replay.sat)
  follows the rule directly. [`mlp.conflict`](prelude/log_monomial_conflict.sat)
  realizes a counterexample at all positive scales.
  [Dyadic witness tests](spec/log_monomial_witness_spec.sat)
* `import log_union_refutation` adds [contradiction traces](prelude/log_query_refutation.sat)
  for failed fiber tests. [`frc.small`](prelude/log_trace_core.sat)
  bounds each obstruction by four source rows.
  [Refutation tests](spec/log_refutation_spec.sat)
* `import log_monomial_laws` checks [either answer](prelude/log_monomial_verdict.sat)
  to a monomial query and [the full size classification](prelude/log_monomial_class.sat).
  [`mlp.all_law`](prelude/log_monomial_laws.sat) proves a universal
  law by refuting its negation at arity one.
  [Dyadic refutation tests](spec/log_monomial_refutation_spec.sat)
* `import plane_helly` gives [finite planar Helly](prelude/plane_helly.sat)
  for arbitrary convex predicates. `import log_helly_modes` adds
  [three-row failure certificates](prelude/log_helly_modes.sat)
  for feasibility, infinite vertical fibers and area. The
  [sharpness tests](spec/log_helly_spec.sat) include the fourth
  mode, which can require four rows.
* `import log_monomial_prune` adds [incremental insertion](prelude/log_insertion.sat)
  and [Boolean pruning](prelude/log_pruned_union.sat). Use
  [`mlp.quick` and `mlp.quick_count`](prelude/log_monomial_prune.sat)
  to query the surviving branches. Both retain the fallback for
  unsupported rules. [Pruning tests](spec/log_monomial_prune_spec.sat)
* `import log_monomial_learn` adds [replayable conflict learning](prelude/log_learn_cut.sat)
  to [dyadic queries](prelude/log_monomial_learn.sat).
  [Learning tests](spec/log_learning_spec.sat) and
  [dyadic tests](spec/log_monomial_learn_spec.sat) cover tighter
  bounds, reuse across arities and invalid seeds.
* `import log_monomial_merge` adds [verified cache merging](prelude/log_learn_merge.sat).
  [`lcf.plan_preserves`](prelude/log_learn_invariant.sat) lifts
  any invariant closed under insertion of a checked conflict
  through the Boolean search. [Merge tests](spec/log_learn_compact_spec.sat)
* `import core_minimum` gives [minimum counterexamples](prelude/core_minimum.sat)
  for any list predicate preserved by taking subsets. Supply a
  failure bound and a sound local checker. [Fixed background
  assumptions](prelude/core_relative.sat) can be kept at zero cost.
* `import log_min_test` adds [sharp support bounds](prelude/log_small_core.sat)
  and [minimum row certificates](prelude/log_min_test.sat) for all
  three size tests. [Bound tests](spec/log_min_bound_spec.sat) and
  [minimum tests](spec/log_minimum_spec.sat) cover ties, invalid
  positions and valid contradictions larger than the optimum.
* `import log_monomial_minimum` gives [minimum refutations of dyadic
  rules](prelude/log_monomial_minimum.sat) with the arity box fixed.
  `import log_min_conflict` [exports a minimum infeasible system](prelude/log_min_conflict.sat)
  to the conflict cache. [Rule tests](spec/log_monomial_minimum_spec.sat)
* `import log_min_sharp` proves [exact worst-case costs](prelude/log_min_sharp.sat)
  for all arities and positive branch counts. [Sharpness tests](spec/log_min_sharp_spec.sat)
* `import core_blockers` enumerates [all minimum counterexamples](prelude/core_families.sat)
  and [tests group deletion](prelude/core_blockers.sat).
  [Ordered selections](prelude/core_ordered.sat) have one representative
  per set of distinct source keys. `import core_products` counts
  [Cartesian products](prelude/core_products.sat) from their factors.
* `import log_essential` distinguishes [required positions from
  required row values](prelude/log_essential.sat). [Row tests](spec/log_ties_spec.sat)
* `import log_monomial_ties` [counts and reconstructs all minimum
  rule explanations](prelude/log_monomial_ties.sat). Branchwise
  [necessity queries](prelude/log_tie_choices.sat) avoid expanding
  the product. [Rule tests](spec/log_rules_ties_spec.sat)
* `import core_rank` supports [direct access to finite products](prelude/core_access.sat)
  and [inverse ranking](prelude/core_rank.sat). Lookup agrees with
  enumeration, including empty factors. [Product tests](spec/core_index_spec.sat)
* `import log_min_rank` [fetches a minimum certificate](prelude/log_min_access.sat)
  by zero-based index and [ranks checked evidence](prelude/log_min_rank.sat)
  up to local permutations. [Rank tests](spec/log_rank_spec.sat)
* `import core_partition` [filters ordered products](prelude/core_restrict.sat)
  by coordinate. `import core_subsequence` [translates indices](prelude/core_reindex.sat)
  and [proves order preservation](prelude/core_subsequence.sat).
  [Filtering tests](spec/core_filter_spec.sat) and [index tests](spec/core_reindex_spec.sat)
* `import log_pin_split` [requires or excludes original rows](prelude/log_pin.sat)
  in minimum explanations. [Count](prelude/log_pin_family.sat),
  [fetch](prelude/log_pin_access.sat) and [rank](prelude/log_pin_rank.sat)
  the remaining choices or [test whether a row is forced](prelude/log_pin_split.sat).
  [Tests](spec/log_pin_spec.sat)
* `import core_constrained` proves [minimum cost under required keys](prelude/core_required.sat),
  [search bounds on the remaining keys](prelude/core_residual.sat)
  and [independent replay](prelude/core_constrained.sat).
  [Tests](spec/core_required_spec.sat)
* `import log_reopt_rank` [recomputes the minimum](prelude/log_reopt.sat)
  under row requirements and exclusions. It [enumerates ties](prelude/log_reopt_family.sat),
  [retrieves evidence](prelude/log_reopt_access.sat) and
  [ranks checked certificates](prelude/log_reopt_rank.sat).
  [Tests](spec/log_reopt_spec.sat)
* `import core_weighted` gives [weighted search and replay](prelude/core_weighted.sat)
  for hereditary tests with [bounded failures on each subset](prelude/core_weight_pool.sat).
  [Costs](prelude/core_weight.sat) can be zero. [Tests](spec/core_weighted_spec.sat)
* `import log_weight_pins` [minimizes row costs](prelude/log_weighted.sat)
  across branches, checks [local traces](prelude/log_weight.sat), and
  [rebuilds every optimum](prelude/log_weight_replay.sat).
  [Test possible and forced rows](prelude/log_weight_pins.sat) with
  two constrained prices. [Tests](spec/log_weighted_spec.sat)
* `import log_reprice` [predicts the optimum](prelude/log_reprice.sat)
  at every weight of one row from two initial searches.
  [Occurrence costs](prelude/log_reprice_cost.sat) and
  [duplicate-free witnesses](prelude/log_reprice_pin.sat) justify the formula.
  [Tests](spec/log_reprice_spec.sat)
* `import dyadic_fiber_optimum` fixes an old spectral point, describes the
  [Pareto frontier of its extensions](prelude/dyadic_fiber_frontier.sat)
  and [minimizes the larger weighted coordinate](prelude/dyadic_fiber_optimum.sat).
  [Tests](spec/dyadic_fiber_optimum_spec.sat)
* `import dyadic_budget_search` [checks simultaneous upper bounds](prelude/dyadic_budget_system.sat)
  on a fixed old point's extensions. The [interval reduction](prelude/dyadic_budget_rows.sat)
  and [two-key bound](prelude/core_pair_test.sat) give
  [minimum-weight conflicts](prelude/dyadic_budget_search.sat).
  [Tests](spec/dyadic_budget_search_spec.sat)
* `import dyadic_triangle_seven` converts [rank decompositions](prelude/dyadic_rank_certificate.sat)
  into comparisons at all tensor powers. [Strassen's seven products](prelude/matrix_seven.sat)
  give the [three-wire bound](prelude/dyadic_triangle_seven.sat) x+y+w ≤ s log 7.
* `import spectral_gap_certificate` gives [attained maxima](prelude/spectral_gap.sat)
  for price differences with any nonempty family of points specified by
  fixed coordinates. A [strict upper bound](prelude/spectral_gap_certificate.sat)
  has a certificate with one product, a finite sum and one order comparison
  under the stated ranking, operations and comparison hypotheses.
* `import dyadic_fiber_ceiling` [specializes the certificates](prelude/dyadic_fiber_gap.sat)
  to extensions of one old dyadic point. [Missing pairs](prelude/dyadic_fiber_pair.sat)
  have a balanced comparison witness at positive scale.
  [Tests](spec/dyadic_fiber_ceiling_spec.sat)
* `import dyadic_anchor` gives [site permutations on old tensors](prelude/dyadic_old_relabel.sat)
  and [insertion along another old wire](prelude/dyadic_anchor_insertion.sat).
  [Joining binary diagonals](prelude/dyadic_subset_diagonal.sat) proves a
  [lower bound on the largest excess](prelude/dyadic_anchor.sat) for each
  fixed old point with at least one ordinary site.
  [Tests](spec/dyadic_anchor_spec.sat)
* `import dyadic_triangle_solver` gives a [four-site cycle bound](prelude/dyadic_cycle_bound.sat)
  for extensions of a fixed old point. It also supplies a
  [three-way comparison test](prelude/dyadic_triangle_solver.sat) for scaled
  triangle products and their [exact modular subrank](prelude/dyadic_triangle_subrank.sat).
  [Tests](spec/dyadic_triangle_solver_spec.sat)
* `import dyadic_book_frontier` includes the [additive weight filter](prelude/dyadic_additive_order.sat)
  and [strict extension below the maximum wire price](prelude/dyadic_strict_extension.sat)
  at every arity. The [book graph solver](prelude/dyadic_book_solver.sat)
  checks joint extraction of binary diagonals and endpoint wires.
  [Tests](spec/dyadic_book_solver_spec.sat)
* `import dyadic_bridge_frontier` adds a [finite list of local weights](prelude/dyadic_weight_order.sat),
  a [spectral equality criterion](prelude/dyadic_spectral_tie.sat)
  and a [refined book solver](prelude/dyadic_bridge_solver.sat).
  With three paths, two layers now yield three full diagonals and three endpoint wires.
  [Tests](spec/dyadic_bridge_solver_spec.sat)
* `import dyadic_linear_minimum` gives the [complete three-path comparison](prelude/dyadic_three_paths.sat)
  and its [decision procedure](prelude/dyadic_linear_solver.sat).
  [Last-site rounding](prelude/dyadic_last_window.sat) allows unrestricted
  real coefficients at one site of a finite weighted projection.
  [Tests](spec/dyadic_linear_solver_spec.sat)
* `import dyadic_cut_solver` gives a [total comparison](prelude/dyadic_cut_solver.sat)
  for any number of parallel two-edge paths with extra endpoint wires.
  The [intersection theorem](prelude/dyadic_submodular.sat) lets two
  diagonals sharing an active site supply both their union and their
  intersection. [Tests](spec/dyadic_cut_solver_spec.sat)
* `import dyadic_fan_solver` handles [unequal arms and overlapping diagonals](prelude/dyadic_fan_solver.sat)
  containing both endpoints. [All bipartitions](prelude/dyadic_fan_together.sat)
  reduce to one test per middle site and one endpoint test.
  [Failure codes](prelude/dyadic_fan_obstruction.sat) identify a violated cut.
  The [fixed-price minimum](prelude/dyadic_profile_minimum.sat) also
  allows signed real arm weights. [Tests](spec/dyadic_fan_solver_spec.sat)
* `import dyadic_hyperfan_search` allows requested diagonals to
  omit either or both endpoints. The [fast test](prelude/dyadic_hyperfan_solver.sat)
  is complete when every request uses at least two active sites
  and those omitting an endpoint are disjoint on middle sites
  as specified by
  `db.independent_requests`. [Bounded search](prelude/dyadic_hyperfan_search.sat)
  handles further overlaps. [Cut points](prelude/dyadic_cut_point.sat)
  give simultaneous prices on all nonempty supports for any
  bipartition with two nonempty sides. [Tests](spec/dyadic_hyperfan_solver_spec.sat)
* `import dyadic_graph_solver` compares two arbitrary networks of
  binary wires on four or five distinct labels. Seven cuts decide
  the [four-site comparison](prelude/dyadic_graph_four.sat).
  The [five-site solver](prelude/dyadic_graph_solver.sat) tests
  fifteen cuts and ten additional metrics. A failed extra test
  alone leaves the comparison open. The [pentagon reduction](prelude/dyadic_graph_criterion.sat)
  isolates the remaining question for each arity. [Tests](spec/dyadic_graph_solver_spec.sat)
* `import dyadic_graph_rank_solver` adds the triangle rank bound and
  the three-path inequality to the five-site test. The [integer
  solver](prelude/dyadic_graph_rank_solver.sat) preserves all earlier
  decisions. [Idle coordinates](prelude/dyadic_idle_order.sat) allow
  [one canonical pentagon](prelude/dyadic_idle_graph.sat) to cover
  every arity. [Tests](spec/dyadic_graph_rank_solver_spec.sat)
* `import dyadic_graph_sum_solver` uses a [rectangular direct
  sum](prelude/dyadic_sum_algorithm.sat) to improve five-site
  comparisons with small integer coefficients. [Tests](spec/dyadic_graph_sum_solver_spec.sat)
  Import [dyadic_sum_extensions](prelude/dyadic_sum_extensions.sat)
  for the triangle power comparison and the bound on extension excess.
* `import dyadic_alphabet_solver` gives the [exact comparison of
  supported diagonals](prelude/dyadic_alphabet_solver.sat) of
  arbitrary positive sizes. [Logarithmic weights](prelude/logarithmic_weights.sat)
  determine their prices. `import dyadic_graph_alphabet_solver`
  applies the [79/31 triangle bound](prelude/dyadic_alphabet_triangle.sat)
  to five-site graphs. [Tests](spec/dyadic_graph_alphabet_solver_spec.sat)
  Import [dyadic_alphabet_extensions](prelude/dyadic_alphabet_extensions.sat)
  for the corresponding bounds over fixed old points.

* `import dyadic_full_fiber` proves `db.segment_rigid_iff`. Every extension
  splits the wire price exactly iff the old point pays full wire price.
  `import dyadic_grid_stability` bounds the excess near that endpoint.
  `import dyadic_interval_support` detects supports at the price of an
  edge by testing membership in its metric interval.
* `import dyadic_full_solver` compares expressions in the two new wire
  rates over all extensions of one full-price point. Use `db.full_test`
  for weak comparison, `db.full_strict` for strict comparison and
  `db.full_counter` to realize a failed comparison. The reusable
  [fraction compiler](prelude/expression_fractions.sat) clears positive
  denominators before calling the univariate solver.
  `import dyadic_grid_solver` adds integer certificates to triangle
  comparisons in the modular order. [Tests](spec/dyadic_full_solver_spec.sat)
  include an interior equality and a new 128-copy bound.
* `import expression_stability` bounds perturbations of log prices by
  weighted degree. `import dyadic_full_uniform` characterizes the
  comparisons that persist near full wire price at every arity.
  `import dyadic_full_margin` gives an executable power test and
  a certified radius. [Tests](spec/dyadic_full_margin_spec.sat)
  cover a strict inequality and an endpoint tie.
* `import affine_strict_ray` decides simultaneous strict affine
  inequalities on a nonnegative ray by testing single rows and pairs.
  `import envelope_budget` uses this criterion to optimize Pz − Qw
  under w ≥ 0, z ≤ L and finitely many Cz ≤ DL + Aw constraints.
  [The price theorem](prelude/envelope_minimum.sat) justifies comparing
  rational candidates before evaluating the final integer powers.
* `import dyadic_triangle_arity` reduces positive-multiplicity triangle
  comparisons to the three active sites and one scalar inequality.
  `import dyadic_envelope_solver` bounds the cost of unequal powers
  using seven proved inequalities before falling back to the grid
  solver. [Tests](spec/dyadic_envelope_solver_spec.sat) include a
  119-copy conversion. `import dyadic_excess_profile` projects these
  bounds at a fixed old wire price. `import dyadic_graph_orbit_solver`
  uses the 573-to-1460 triangle batch on five sites.
* `import isolated_slice` proves a finite selection theorem. Given a
  degree bound, isolate many words at a common integer score.
  `import ternary_weighted_matching` specializes it to words with
  prescribed letter counts. `import dyadic_three_face` turns these
  families into simultaneous three-wire comparisons.
* `import dyadic_laser_solver` uses these comparisons in the triangle
  solver. [Tests](spec/dyadic_laser_solver_spec.sat) include the
  106-unit bound for (2,2,4). `import dyadic_graph_laser_solver`
  uses a 25-to-61 batch on five sites. `import dyadic_laser_excess`
  bounds the maximum excess over extensions of an old point.
* `import dyadic_laser_block` specifies a general three-site block
  by its three zero slices. `import dyadic_radix_block` constructs
  one with q+2 terms for every positive alphabet size q.
  `import ternary_family_capacity` bounds the size of any family
  by packing distinct masks. `import weighted_log_majorant` checks
  uniform affine bounds on a weighted geometric mean.
* `import dyadic_radix_solver` proves the 103-unit comparison for
  (2,2,4) and improves the symmetric batch to 37 for 89. See
  [the spec](spec/dyadic_radix_solver_spec.sat) for certificates
  and solver examples. `import dyadic_graph_radix_solver` uses the
  batch on five sites. `import dyadic_radix_excess` bounds the
  maximum excess over the extensions of an old spectral point.
* `import finite_biorthogonal` extends pairs of real row families
  with identity pairings. `import finite_pair_reconstruction` recovers
  the square case and proves a pairing formula on quotient spaces.
* `import finite_slice_normal` characterizes all shortest real tables
  with the three identity slices for q ≥ 2. `import finite_signed_simplex`
  proves the squared distances and the unique negative weight.
  `import finite_slice_support` gives the 3q lower bound without
  cancellation on the coefficients with two absent letters.
* `import dyadic_block_plan` gives exact term counts q+2 and 3q
  for signed and nonnegative blocks. `dlx.plan_complete` and
  `dlx.unsigned_complete` characterize the plan tests for fixed
  word data. `import dyadic_block_check` turns an exact finite
  coefficient check into a proof of the three slices and certifies
  integer tables with an unrestricted third map.
  See [the examples](spec/dyadic_block_rank_spec.sat).
* `import digit_multinomial` counts fixed histograms over any
  alphabet. `import six_matching` isolates schedules with six local
  degree patterns. `import dyadic_six_order` extracts the tagged
  edge product. `import six_dual_prices` tests symmetric prices
  against every such family by weighting the three projections.
* `import dyadic_six_solver` proves the 94-unit comparison for
  (2,2,4) and the 18-for-43 symmetric batch. [Examples and boundary
  tests](spec/dyadic_six_solver_spec.sat) also cover custom plans.
  `import dyadic_graph_six_solver` applies the batch to five sites.
  `import dyadic_six_excess` bounds the excess of an extension.
* `import six_uniform_prices` checks a dual certificate using
  three separately weighted projections for every alphabet size.
  `import six_mixed_table` handles varying alphabet sizes and
  arbitrary tag histograms with fixed projection multiplicities.
* `import dyadic_joint_solver` certifies 16 copies of (2,2,4)
  for 1489 units and preserves all definite six-pattern answers.
  See [the spec](spec/dyadic_joint_solver_spec.sat) for examples.
  `import dyadic_graph_joint_solver` applies the 80-for-191
  symmetric batch to the five-site comparison.
* `import dyadic_old_facet` realizes all three prices at once on
  the plane x + y + z = 2s log 2, at any three distinct old sites.
  For s > 0, the only further tests are the three caps s log 2.
* `import dyadic_facet_split` compares any two-wire expression
  against a three-wire supply. Use `rw [db.facet_fast]; decide`
  for weak order and `rw [db.facet_fast_strict]; decide` for gain.
  [Examples](spec/dyadic_facet_solver_spec.sat) include a strict
  inequality and an attained tie. `trf.sat` also handles Boolean
  formulas restricted to valuations with the least third rate.
* `import dyadic_cycle_size` finds the largest integer below a
  cyclic sum in the asymptotic order. `db.cycle_size 0 (sc_arg 0)`
  gives 4. See [the cyclic tests](spec/dyadic_cycle_test_spec.sat).
  `sc.log_mean` transfers geometric mean bounds through expressions,
  `cro.order` compares cubic radicals by natural arithmetic and
  `bis.bracket` proves a binary search found adjacent answers.
* `import dyadic_hamiltonian` realizes the entire minimum-perimeter
  face for any cyclic order of the old sites. `db.site_insertion`
  subdivides a specified edge, preserving all old support prices.
  [The placement tests](spec/dyadic_hamiltonian_spec.sat) include
  a five-site cycle whose closing pair exceeds the single-edge cap.
* `import dyadic_circular_linear` reduces a signed linear bound on
  binary support prices to one test per pair of rim edges. This
  works on the minimum-perimeter face even for crossing supports.
  `db.circular_decomposition` gives common nonnegative cut weights.
  [The signed example](spec/dyadic_circular_linear_spec.sat)
  compares four overlapping triples.
* `import dyadic_circular_gain` checks whether some number k of
  rim products against 2k full diagonals gives
  [weak comparison](spec/dyadic_circular_order_spec.sat) or
  [strict gain](spec/dyadic_circular_gain_spec.sat) in the original
  old tensor order. `db.circular_order` and `db.circular_gain_iff`
  give sufficient copy counts. For small tables, `decide` checks
  the finite tests and counts directly.
* `import finite_preorder_extrema` gives `fpo.least` and
  `fpo.greatest` on inhabited subsets of a finite total preorder.
  [Real brackets](prelude/finite_real_bracket.sat) find adjacent
  values around a target without sorting the sites.
* `import dyadic_line_prices` realizes sites in any order on
  [a closed interval](spec/dyadic_line_prices_spec.sat) with both
  endpoints present. Each support costs its coordinate range.
  `import dyadic_ternary_mixture` also gives `db.pullback_alphabets`
  for copying sites along a finite surjection. One old point
  preserves all image prices for all positive alphabet sizes.
* `import dyadic_two_cut_criterion` decides which convex mixtures
  of [two cuts](spec/dyadic_two_cut_criterion_spec.sat) are prices
  of one point. `import dyadic_cut_reweighting` gives the criterion
  for all positive weightings of an anchored family and two
  [four-site bounds](spec/dyadic_cut_reweighting_spec.sat) on
  individual weightings. `db.matching_difference` allows different
  thresholds for the two competing matchings.
* `import spectral_upper_extension` constructs one point subject
  to simultaneous upper bounds. Its [comparison test](spec/spectral_upper_extension_spec.sat)
  allows a fixed loss and uses only an integer on the left.
  A budget may assign several upper bounds to the same object.
* `import dyadic_box_point` gives a [joint bound](spec/dyadic_box_point_spec.sat)
  by weighted geometric means of the numbers of labels at
  each site. The modular diagonal test works in arbitrary
  arity and allows each summand to use a different site.
* `import dyadic_star_mixture` realizes any family in which
  each cut isolates one class of a common partition. The
  [layout test](spec/dyadic_star_mixture_spec.sat) accepts
  both orientations and repeated cuts. With singleton classes,
  `import dyadic_star_prices` recovers every nonsingleton
  support price from upper bounds on pairs and the total weight.
* `import dyadic_star_alphabets` gives the prices for every
  positive alphabet size at once. The [examples](spec/dyadic_star_alphabets_spec.sat)
  also use `db.box_power_bound` to rule out a five-entry
  diagonal in the square of a four-site binary box.
* `import dyadic_universal_reweighting` gives the full criterion
  for old spectral points at positive scale. Every normalized
  positive weighting works exactly when all cuts are proper
  and pairwise compatible. The [examples](spec/dyadic_compatible_mixture_spec.sat)
  include a branching tree and a crossing row of weight zero.
  `import dyadic_active_mixture` lets you omit zero rows from
  the properness and compatibility tests for a given weighting.
* `import dyadic_individual_mixture` characterizes any rational
  weighting by one pair of tensors. `import dyadic_forbidden_boxes`
  gives a criterion for real prices. The [examples](spec/dyadic_individual_mixture_spec.sat)
  include a 15:12:5 exclusion using the 23-letter matching bound.
* `import dyadic_full_endpoint` proves
  `H(by) ≤ max(H(bx), H(xy))` when ax has full price on four
  distinct sites.
  [The restriction](prelude/dyadic_weyl_exchange.sat) uses the
  commutator of differentiation and multiplication. For the splits
  03|12, 01|23 and 0|123, `db.crossing_singleton_iff` in
  `dyadic_crossing_singleton` permits exactly the normalized
  nonnegative weights with at least one of the first two zero.
  This [excludes 1:1:5](spec/dyadic_crossing_singleton_spec.sat).
* `import dyadic_compatible_prices` recovers all support prices
  from [upper bounds on pairs](spec/dyadic_compatible_prices_spec.sat).
  `import dyadic_split_point` constructs one point subject to
  all weighted split rank bounds. Its [finite estimate](spec/modular_partition_rank_spec.sat)
  eliminates nested and disjoint sides one at a time.
  `import dyadic_split_subrank` bounds [diagonal extraction
  from powers](spec/dyadic_split_point_spec.sat) without a constant loss.
* `import expression_finite_mean` carries geometric mean bounds
  through arbitrary positive expressions over a finite family.
  `sc.family_floor` applies the result to sums of realizations.
* `import dyadic_tour_fast` computes exact integer thresholds for
  rotation sums on any Hamiltonian cycle. `db.tour_fast_size` rewrites
  `db.tour_size d e` to use integer powers for homogeneous inputs and
  algebraic signs for mixed degrees. `dpg.check_iff` certifies custom
  placement tables by column counts. `import dyadic_tour_linear`
  gives the sharp n+1 threshold for n ≥ 3 single-wire terms on an
  n-cycle. See [the solver tests](spec/dyadic_tour_solver_spec.sat).
* `import dyadic_integral_maps` turns pointwise integral local maps
  into exact restrictions on finite forms. `dyadic_triangular_sum`
  assembles maps for triangular arrays and computes their total price.
* `import exponential_cost_minimum` certifies global integer minima
  for positive sums of powers. The normalization divides C(k) by
  k^r and uses convexity in log k. `mxp.bracket` rules out both
  infinite tails from three comparisons.
* `import dyadic_uniform_barrier` proves 27 is the unique optimal
  alphabet for the shifted formula at two unit caps. The resulting
  partner bound is log(433)/log(27) − 1. `db.uniform_short` proves
  16/19 optimal through denominator 328 for the four tested formulas.
  See the [uniform tests](spec/dyadic_uniform_score_spec.sat).
* `import dyadic_matching_best` checks directed root bounds and a
  global optimum for arbitrary rational caps. `db.matching_best`
  gives the corresponding price theorem on the old spectrum.
  [The optimizer tests](spec/dyadic_matching_optimizer_spec.sat)
  cover unequal caps and a missing alphabet.
* `import farey_bounds` proves a denominator lower bound for every
  rational strictly between two determinant-one neighbors.
  `import dyadic_matching_precision` uses this to certify a least
  strict ratio for a given denominator limit and constructs a shifted
  plan realizing that ratio. See [the tests](spec/dyadic_matching_precision_spec.sat).
* `import symmetric_flattening` bounds the rank of a linear combination
  of the identity and the swap by restricting to upper triangular indices.
  `import matching_rank_barrier` shows that a cost of at most k^(46/25)
  forces opposite coefficients in the two-block formula with r extra
  terms charged at 2k + r. [The tests](spec/matching_rank_barrier_spec.sat)
  include a two-label alternating factorization.
* `import finite_kernel_vectors` finds independent vectors in a common
  kernel. `finite_coordinate_pivots` selects independent rows subject
  to a linear invariant. `finite_triangular_pairing` combines three
  biorthogonal families with one-sided orthogonality.
* `import matching_all_signs` rules out 46/25 for an exact formula
  with two matching blocks and simple extra terms, charged at 2k + r.
  The [alternating tests](spec/matching_alternating_rank_spec.sat)
  include explicit identities on two and three labels.
* `import matching_price_floor` bounds the score below by log(403)/log(26).
  A strict improvement on the shifted formula requires 23 to 32 labels,
  equal coefficients and exactly k(k+1)/2 simple terms. See the
  [price tests](spec/matching_price_floor_spec.sat).
* `import finite_gram_inverse` reconstructs a dual system from a
  constant off-diagonal pairing. `import symmetric_frame_identity`
  applies this to weighted triangular coordinates. The [23-label
  construction](spec/matching_frame_23_spec.sat) realizes the exact
  simple term count 276. `sfm.beats_frame` narrows any further
  improvement in this family to sizes 24 through 30.
* `import dyadic_simple_exchange` turns an integral coefficient
  identity into an asymptotic restriction. `import dyadic_frame_log`
  gives the partner bound log(322)/log(23) − 1 with both other sums
  at most one. `db.frame_exact` in `dyadic_frame_budget` characterizes
  every attainable strict uniform exponent for all five rules.
  See [examples with chord constraints](spec/dyadic_frame_23_spec.sat).
* `import symmetric_quadratic_recovery` recovers a quadratic form from
  its constant values on a frame. `sqf.trace` and `sqf.ratio` determine
  the diagonal for symmetric pairings. With a rational ratio of pairing
  magnitudes, `sqf.obstruction` excludes every dimension k for which
  k+2 lies strictly between consecutive squares. See [the optimality
  tests](spec/matching_frame_minimum_spec.sat).
* `import asymmetric_frame_ratio` removes the symmetry assumption.
  `sqf.signs` corrects diagonal signs using a basis of mixed products.
  The proof uses [square system solving](prelude/finite_square_solve.sat)
  and [positivity of entrywise Gram products](prelude/finite_schur_energy.sat).
  See the [asymmetric example](spec/asymmetric_frame_ratio_spec.sat).
* `import frame_dimension_range` proves that a full frame with larger
  diagonal squares and positive off-diagonal squares exists for
  2 ≤ k < 47 exactly at 2, 3, 7 and 23. `sqf.odd_square` uses a
  [parity rank argument](prelude/finite_parity_rank.sat) above dimension
  three. [Exact examples](spec/frame_dimension_range_spec.sat) include
  a quadratic irrational construction in dimension three.
* `import frame_binary_levels` covers both orders of the squared levels.
  `sqf.separated` uses a rank bound on mixed products to force the
  diagonal squares to be larger in dimension at least three. See
  [the sharp two-dimensional exception](spec/frame_level_separation_spec.sat).
* `import centered_frame_range` inverts the centered four-index identity.
  `sqf.range` gives the complete parameter range at the triangular term
  count below dimension 47. `sqf.centered_minimum` minimizes the
  uniform score over all term counts and nonzero multipliers. See the
  [signed examples and cost tests](spec/centered_frame_minimum_spec.sat).
  `import centered_frame_decision` provides `sqf.accept`, `sqf.reject`
  and `sqf.reduce` for checking rational parameter queries. The last
  gives an equivalence to frame existence at a candidate dimension.
* `import simple_pairing_frame` handles four independent factors and
  two unrestricted correction matrices. At the triangular count,
  `sfm.symmetric_sides` forces symmetry and `sfm.normalized` gives
  two lists with unit off-diagonal pairing magnitudes. See the
  [rigidity tests](spec/simple_pairing_frame_spec.sat).
* `import simple_pairing_window` proves the converse, even for singular
  squared pairing matrices. `spn.criterion` reduces strict improvement
  on the 23-label score to seven dimensions. See the
  [variable diagonal example](spec/simple_pairing_window_spec.sat).
* `import simple_pairing_bases` gives disjoint bases outside any one
  index in dimension at least four. The [support bounds](prelude/symmetric_support_pivot.sat)
  and [basis exchange](prelude/finite_disjoint_bases.sat) also work
  separately. See [basis selection tests](spec/simple_pairing_bases_spec.sat).
* `import simple_rational_window` uses [subfield elimination](prelude/finite_subfield_solution.sat)
  and [completion of missing pairings](prelude/finite_pairing_transfer.sat).
  `spn.unique` proves that signs determine the diagonal from dimension
  four onward. `sfm.over_rat` gives rational formulas for rational
  multipliers. See the [boundary tests](spec/simple_rational_window_spec.sat).
* `import simple_parity_window` proves that at least r−k+2 diagonal
  entries are ratios of odd integers when k ≥ 4 and 2r = k(k+1).
  [Parity after projection](prelude/finite_parity_projection.sat)
  reserves two independent directions for a sign rectangle.
  `spn.diagonal_in` recovers entries in any subfield containing one.
  See [parity tests](spec/simple_parity_window_spec.sat).
* `import finite_walsh_compression` represents the parities of
  integral observations through real factors by a Walsh submatrix.
  An identity block modulo two with even cross entries reduces
  the required number of bits. See the [block test](spec/finite_walsh_compression_spec.sat).
* `import simple_walsh_listing` embeds a normalized sign pairing
  away from its exceptional coordinates and two anchors. The
  [support argument](prelude/simple_walsh_support.sat) forces
  distinct indices. See the [dimension-seven example](spec/simple_walsh_listing_spec.sat).
* `import finite_diagonal_rigidity` bounds the rank after arbitrary
  changes to the diagonal of a square submatrix of an orthogonal
  sign array. See [projection tests](spec/finite_diagonal_rigidity_spec.sat).
* `import simple_walsh_window` combines the rank and parity bounds.
  In dimension 26 at least 338 of 351 entries must be ratios of
  two odd integers. `spn.partial` also applies to a selection of
  distinct indices. See [cutoff tests](spec/simple_walsh_window_spec.sat).
* `import finite_dyadic_separation` gives finite precision Walsh
  approximations and a rank bound for diagonal changes detected
  modulo powers of two. [Examples](spec/finite_dyadic_separation_spec.sat)
  include restrictions to arbitrary row and column labels.
* `import simple_dyadic_window` proves the diagonal congruence bounds
  at every precision. [The seven cases](spec/simple_dyadic_window_spec.sat)
  include the 235 entries required modulo eight when k = 26 and
  thirteen entries are parity exceptions.
* `import simple_dyadic_certificate` checks all precisions for a finite
  list of signed fractions using odd quotients and sorted prefixes.
  See the [certificate tests](spec/simple_dyadic_screen_spec.sat).
* `import simple_walsh_optimum` restores the two different anchors
  as one more row and column. [The optimized projection bound](prelude/finite_diagonal_optimum.sat)
  gives a test in integer arithmetic. [Dimension six](prelude/simple_pairing_no_six.sat)
  requires at least 22 simple terms for a nonzero first multiplier.
  See the [tests](spec/simple_pairing_no_six_spec.sat).
* `import simple_pairing_no_five` keeps a constant column of the
  Walsh matrix and analyzes equality in the projection bound.
  [The trace contradiction](prelude/finite_sign_border_rank.sat)
  gives a lower bound of 16 simple terms in dimension five for a
  nonzero first multiplier. See the [tests](spec/simple_pairing_no_five_spec.sat).
* `import simple_pairing_small` classifies triangular sign pairings
  in dimensions two through seven. They exist exactly in dimensions
  two, three and seven. [Symmetric squares](prelude/finite_dot_square.sat)
  and [restriction to a hyperplane](prelude/finite_hyperplane_dot.sat)
  give [a spanning bound](prelude/simple_walsh_spanning.sat) in every
  dimension. This [rules out ten terms](prelude/simple_pairing_no_four.sat)
  in dimension four for a nonzero first multiplier.
  See the [tests](spec/simple_pairing_small_spec.sat).
* `import simple_pairing_positive` proves [rigidity](prelude/simple_pairing_positive.sat)
  of triangular sign pairings with all diagonal magnitudes above one
  for k ≥ 4. [Classification through dimension 46](prelude/simple_pairing_outer.sat)
  gives precisely dimensions 7 and 23 with arbitrary signs at
  magnitudes 3 and 5 respectively. See the [positive-gap tests](spec/simple_pairing_positive_spec.sat)
  and [prescribed diagonals](spec/simple_pairing_magnitude_spec.sat).
* `import simple_signed_positive` includes [Gram representations](prelude/finite_semidefinite_gram.sat)
  for positive semidefinite forms, [selected orthogonality](prelude/finite_selected_kernel.sat)
  and a [signed identity](prelude/simple_signed_balance.sat) valid
  even at zero total. See the [tests](spec/simple_signed_positive_spec.sat).
* `import simple_pairing_proper` combines [diagonal inertia](prelude/finite_diagonal_inertia.sat)
  with Walsh counts. For k ≥ 4 a nonuniform triangular sign pairing
  has at least k−1 diagonal magnitudes below one. In dimensions 24
  through 30 at least 12 of these entries are nonzero odd fractions,
  rising to 13 for k ≥ 27. [Partial samples](prelude/simple_pairing_partial.sat)
  can be checked in any order. See the [boundary tests](spec/simple_pairing_partial_spec.sat).
* `import simple_pairing_dyadic` [classifies dyadic diagonals](prelude/simple_pairing_dyadic.sat)
  for 4 ≤ k ≤ 46. Only dimensions 7 and 23 occur. The proof uses
  [odd denominators](prelude/finite_dyadic_unit.sat). See the
  [tests](spec/simple_pairing_dyadic_spec.sat).
* `import finite_running_count` [checks a table of partial counts](prelude/finite_running_count.sat)
  from the initial value and one increment per entry.
* `import finite_twisted_tests` gives [detecting sets](prelude/finite_twisted_tests.sat)
  for bilinear forms satisfying H(y,x) = H(Px,y). When I−P has rank d
  and nullity h, d(d−1)/2 alternating tests and h(h+1)/2 symmetric
  tests suffice. See the [dimension tests](spec/finite_twisted_tests_spec.sat).
* `import simple_mixed_dimension` [contracts the correction](prelude/simple_mixed_flattening.sat)
  against arbitrary matrices. This forces the rank of I−UV to be at
  most one or full for k ≥ 5. See the [tests](spec/simple_mixed_dimension_spec.sat).
* `import simple_mixed_uniform` uses [alternating forms](prelude/finite_alternating_rigidity.sat)
  to prove UV = −I in the full rank case, then forces equal squared
  diagonals. See the [tests](spec/simple_mixed_uniform_spec.sat).
* `import simple_mixed_exclusion` rules out the other case with
  [a generic vector](prelude/finite_generic_vector.sat) and a
  [dimension argument](prelude/simple_mixed_complement.sat) in three
  blocks. See the [tests](spec/simple_mixed_exclusion_spec.sat).
* `import simple_pairing_sample` [classifies partial assignments](prelude/simple_pairing_sample.sat)
  at any k ≥ 4. `import simple_score_optimal` proves
  [optimality](prelude/simple_score_optimal.sat) for arbitrary simple
  terms with a free correction product and at least one nonzero
  multiplier. See the [classification and score tests](spec/simple_pairing_minimum_spec.sat).
* `import finite_projection_gram` recovers a [Euclidean Gram representation](prelude/finite_projection_gram.sat)
  from the trace of a scaled projection. [Sign matrices](prelude/finite_sign_reconstruction.sat)
  with the required row products suffice for this construction in
  exactly k coordinates. See the [tests](spec/simple_pairing_euclidean_spec.sat).
* `import simple_pairing_graph` [reduces triangular existence](prelude/simple_pairing_graph.sat)
  to a strongly regular graph. The [graph conversion](prelude/finite_graph_projection.sat)
  works in both directions. See the [tests](spec/simple_pairing_graph_spec.sat).
* `import finite_graph_intersections` converts [fourth moments](prelude/finite_frame_fourth.sat)
  into common-neighbor counts for triples and quadruples. See the
  [shape tests](spec/finite_graph_intersections_spec.sat).
* `import graph47_local` uses [binary selection](prelude/finite_binary_listing.sat)
  to recover strongly regular graphs on common neighbors of both
  edges and nonedges. See the [tests](spec/graph47_local_spec.sat).
* `import graph47_extract` [extracts](prelude/graph47_extract.sat)
  960 subsets of size 66 from a graph on 1127 vertices.
  See the [intersection tests](spec/graph47_extract_spec.sat).
* `import graph47_reconstruction` uses [scaled projections](prelude/finite_regular_projector.sat)
  to [rebuild a frame](prelude/graph47_reconstruction.sat) from a
  compatible family. See the [tests](spec/graph47_reconstruction_spec.sat).
* `import finite_two_distance_bound` proves a [relative bound and equality conditions](prelude/finite_two_distance_bound.sat)
  for two inner products using a sum of squares.
  See the [tests](spec/finite_two_distance_bound_spec.sat).
* `import graph47_partition` bounds each part by 320 and forces
  [column frequencies and pair counts](prelude/graph47_balance.sat)
  at equality. See the [tests](spec/graph47_partition_spec.sat).
* `import graph47_table` [recovers the graph](prelude/graph47_seed.sat)
  from a single part and [certifies all rows](prelude/graph47_table.sat).
  See the [tests](spec/graph47_table_spec.sat).
* `import graph47_unlabelled` gives a [binary incidence criterion](prelude/graph47_unlabelled.sat)
  equivalent to the 47-dimensional frame, formula and partial
  assignment problems. See the [tests](spec/graph47_unlabelled_spec.sat).
* `import graph47_decoder` uses [row interpolation](prelude/finite_row_interpolation.sat)
  to [recover blocks](prelude/graph47_decoder.sat) from at most
  44 columns for a fixed graph. See the [tests](spec/graph47_decoder_spec.sat).
* `import graph47_cross` uses [centroid and frame identities](prelude/finite_tight_codes.sat)
  to recover a [strongly regular graph on each class](prelude/graph47_row_graph.sat)
  and [counts across classes](prelude/graph47_cross.sat).
  See the [tests](spec/graph47_cross_spec.sat).
* `import graph47_dual_table` proves an [inverse encoding](prelude/graph47_duality.sat)
  by subsets of 176 rows and an [equivalent three-table criterion](prelude/graph47_dual_table.sat).
  See the [tests](spec/graph47_dual_table_spec.sat).
* `import finite_rank_one_recovery` proves [fourth-moment symmetry](prelude/finite_symmetric_moments.sat)
  for a normalized basis of symmetric matrices. If all but one
  are dyads, the [last member](prelude/finite_rank_one_recovery.sat)
  is a dyad when it has positive trace. See the [tests](spec/finite_rank_one_recovery_spec.sat).
* `import finite_frame_extension_tests` [completes](prelude/finite_equiangular_completion.sat)
  an equiangular family one line below the triangular count at the
  specified angle and [proves uniqueness up to sign](prelude/finite_frame_extension_tests.sat).
  See the [planar example](spec/finite_frame_extension_tests_spec.sat).
* `import simple_pairing_one_short` [transfers](prelude/simple_pairing_one_short.sat)
  completion to partial diagonal assignments and classifies
  dimensions 4 through 46. See the [tests](spec/simple_pairing_one_short_spec.sat).
* `import graph47_missing_block` uses a [single test vector](prelude/graph47_probe.sat)
  to recover the [missing 66-subset](prelude/graph47_missing_block.sat)
  in a 959-row family. See the [tests](spec/graph47_missing_block_spec.sat).
* `import graph47_unique_completion` proves that the [last row and class](prelude/graph47_unique_completion.sat)
  of a table are uniquely determined by the others. See the [tests](spec/graph47_unique_completion_spec.sat).
* `import graph47_ordered_table` gives an [equivalent 959-row criterion](prelude/graph47_ordered_table.sat)
  with a fixed class order. See the [tests](spec/graph47_ordered_table_spec.sat).
* `import finite_cross_recovery` [reconstructs a matrix](prelude/finite_cross_recovery.sat)
  of k-coordinate pairings by at most k steps of adaptive cross
  interpolation. See the [finite examples](spec/finite_cross_recovery_spec.sat).
* `import finite_cross_count` [counts the distinct entries](prelude/finite_cross_count.sat)
  read at valid pivots. See the [tests](spec/finite_cross_count_spec.sat).
* `import graph47_sparse_table` [recovers the full incidence table](prelude/graph47_sparse_table.sat)
  from at most 47,520 binary entries and 44 pairs of indices.
  See the [tests](spec/graph47_sparse_table_spec.sat).
* `import finite_symmetric_kernel` constructs a [symmetric matrix](prelude/finite_symmetric_kernel.sat)
  with prescribed positive squared norm perpendicular to fewer than
  k(k+1)/2 symmetric tests. [Tests](spec/finite_symmetric_kernel_spec.sat)
* `import finite_symmetric_extension` [completes the matrix simplex](prelude/finite_symmetric_extension.sat)
  with any number of missing slots. [Tests](spec/finite_symmetric_extension_spec.sat)
* `import finite_pair_factorization` [recovers two outer products](prelude/finite_pair_factorization.sat)
  from a crossing identity and a common test vector.
  [Tests](spec/finite_pair_factorization_spec.sat)
* `import finite_equiangular_pair` proves [two-line completion](prelude/finite_equiangular_pair.sat)
  at the prescribed angle. [Examples](spec/finite_equiangular_pair_spec.sat)
* `import finite_projected_welch` bounds the [loss of an annihilating projection](prelude/finite_projected_welch.sat)
  by the trace and frame potential. [Tests](spec/finite_projected_welch_spec.sat)
* `import finite_signed_support` bounds the [number of terms](prelude/finite_signed_support.sat)
  in a signed expansion of a rank-one quadratic form on equiangular
  lines. [Tests](spec/finite_signed_support_spec.sat)
* `import finite_frame_distance` proves how many [angle tests](prelude/finite_frame_distance.sat)
  an outside line must fail. The [planar example](spec/finite_frame_distance_spec.sat)
  attains the bound.
* `import finite_frame_rigidity` [recovers all omitted lines](prelude/finite_frame_rigidity.sat)
  in a maximal frame after up to k deletions, or k+1 for odd k.
  This gives uniqueness for two-line completion. [Tests](spec/finite_frame_rigidity_spec.sat)
* `import simple_pairing_two_short` [transfers the equivalence](prelude/simple_pairing_two_short.sat)
  to partial diagonals and gives the classification through dimension 46.
  [Tests](spec/simple_pairing_two_short_spec.sat)
* `import graph47_read_block` uses a [Gram relation](prelude/finite_gram_relation.sat)
  to recover the block equations from local pairings. [Tests](spec/graph47_read_block_spec.sat)
* `import graph47_read_row` [reads the class and block](prelude/graph47_read_row.sat)
  from a vector satisfying the probe bound. [Tests](spec/graph47_read_row_spec.sat)
* `import graph47_pair_completion` [extends 958 rows](prelude/graph47_pair_completion.sat)
  while preserving their graph, order and labels. [Tests](spec/graph47_pair_completion_spec.sat)
* `import graph47_forced_rows` proves [which individual rows fit](prelude/graph47_forced_rows.sat)
  a completable prefix of length at least 912. [Tests](spec/graph47_forced_rows_spec.sat)
* `import graph47_prefix_test` gives a [candidate count and conflict test](prelude/graph47_prefix_test.sat)
  for a fixed prefix. [Tests](spec/graph47_prefix_test_spec.sat)
* `import graph47_prefix_sample` [samples a 912-row prefix](prelude/graph47_prefix_sample.sat)
  in at most 45,452 binary entries and 44 pivot pairs. The test
  still quantifies over every compatible row. [Tests](spec/graph47_prefix_sample_spec.sat)
* `import finite_moment_rank` proves a [trace test](prelude/finite_trace_rank.sat) for full rank and solves for arbitrary
  [row pairings](prelude/finite_moment_rank.sat) from the first two moments.
  [Tests](spec/finite_moment_rank_spec.sat)
* `import finite_common_signs` extracts a [common sign functional](prelude/finite_common_signs.sat) for commuting
  isometries specified by their mixed Gram matrices.
  [Tests](spec/finite_common_signs_spec.sat)
* `import finite_crossing_signs` contracts a [symmetric matrix family](prelude/finite_matrix_contraction.sat) and proves
  [the sign equations](prelude/finite_crossing_signs.sat) from the fourth moment.
  [Tests](spec/finite_crossing_signs_spec.sat)
* `import finite_crossing_factor` recovers a [rank-one form](prelude/finite_crossing_factor.sat) from a normalized
  common sign functional on spanning tests.
  [Tests](spec/finite_crossing_factor_spec.sat)
* `import finite_crossing_tail` computes the [contraction moments](prelude/finite_crossing_moments.sat) and
  [extracts a vector](prelude/finite_crossing_tail.sat) from the remaining matrices.
  [Tests](spec/finite_crossing_tail_spec.sat)
* `import finite_frame_insertion` inserts [one more line](prelude/finite_frame_insertion.sat) when l+1 lines are missing,
  l² < k+2 and k ≥ 3.
  [Tests](spec/finite_frame_insertion_spec.sat)
* `import finite_equiangular_triple` proves [completion in that range](prelude/finite_frame_completion.sat) and treats
  [three missing lines](prelude/finite_equiangular_triple.sat) including the empty planar input.
  [Tests](spec/finite_equiangular_triple_spec.sat)
* `import simple_pairing_many` transfers [shorter lists](prelude/simple_pairing_many.sat) to sign pairings
  and classifies the dimensions from 4 through 46.
  [Tests](spec/simple_pairing_many_spec.sat)
* `import finite_frame_probe` finds a [missing vector](prelude/finite_frame_probe.sat) at or below the
  residual average squared pairing with a probe.
  [Tests](spec/finite_frame_probe_spec.sat)
* `import graph47_seven_rows` proves [953-row completion](prelude/graph47_seven_rows.sat) with the graph,
  blocks and class labels preserved.
  [Tests](spec/graph47_seven_rows_spec.sat)
* `import graph47_greedy` proves [row exchange](prelude/graph47_row_exchange.sat) and [correctness of any greedy run](prelude/graph47_greedy.sat)
  starting at 912 through 953 rows.
  [Tests](spec/graph47_greedy_spec.sat)
* `import graph47_candidate_bound` reduces the [candidate count](prelude/graph47_candidate_bound.sat) to 41
  for a 912-row prefix with no conflicts.
  [Tests](spec/graph47_candidate_bound_spec.sat)
* `import graph47_short_sample` recognizes [ordered tables](prelude/graph47_short_tables.sat) from length 953
  and [samples one](prelude/graph47_short_sample.sat) using at most 47,256 bits plus 44 pivot pairs.
  [Tests](spec/graph47_short_sample_spec.sat)
* `import graph47_sample_run` checks [a greedy run on a reconstructed prefix](prelude/graph47_sample_run.sat).
  An early stop requires proof that no block fits.
  [Tests](spec/graph47_sample_run_spec.sat)
* `import finite_residual_solve` tests [residual energy](prelude/finite_residual_energy.sat)
  and [solves the contracted system](prelude/finite_residual_solve.sat) with extra rows.
  [Tests](spec/finite_residual_solve_spec.sat)
* `import finite_residual_completion` [inserts a line](prelude/finite_residual_insert.sat)
  and [completes and recognizes the missing lines](prelude/finite_residual_completion.sat)
  for any residual of rank equal to the number of vacancies.
  [Tests](spec/finite_residual_completion_spec.sat)
* `import finite_residual_selection` [moves a basis to the end](prelude/finite_basis_suffix.sat)
  and [selects prefixes that pass the test](prelude/finite_residual_selection.sat).
  [Tests](spec/finite_residual_selection_spec.sat)
* `import finite_fano_frame` exhibits [two orderings in dimension seven](prelude/finite_fano_frame.sat).
  One leaves a basis. In the other, the last four lines span only three coordinates.
  [Tests](spec/finite_fano_frame_spec.sat)
* `import simple_pairing_basis` reduces [existence and diagonal samples](prelude/simple_pairing_basis.sat)
  to a list of k(k−1)/2 vectors and the residual rank test.
  [Tests](spec/simple_pairing_basis_spec.sat)
* `import finite_gram_shift` proves [the upper frame bound](prelude/finite_residual_bound.sat)
  and [strictness by an invertible Gram shift](prelude/finite_gram_shift.sat).
  [Tests](spec/finite_gram_shift_spec.sat)
* `import graph47_gram` computes [all Gram entries](prelude/graph47_gram.sat)
  and certifies [completion for a supplied family](prelude/graph47_residual_rows.sat).
  [Tests](spec/graph47_gram_spec.sat)
* `import finite_affine_basis` proves [affine span for centered tight frames](prelude/finite_affine_basis.sat).
  [Tests](spec/finite_affine_basis_spec.sat)
* `import graph47_basis_order` [selects a basis from three classes](prelude/graph47_basis.sat)
  and [moves it to the suffix](prelude/graph47_basis_order.sat).
  [Tests](spec/graph47_basis_order_spec.sat)
* `import graph47_rank_table` [recovers the graph](prelude/graph47_rank_check.sat)
  and [tests 913 rows](prelude/graph47_rank_table.sat) by the shifted Gram matrix.
  [Tests](spec/graph47_rank_table_spec.sat)
* `import graph47_rank_sample` [samples these rows](prelude/graph47_rank_sample.sat)
  with 45,496 bits and at most 44 pivot pairs.
  [Tests](spec/graph47_rank_sample_spec.sat)
* `import finite_binary_staircase` [splits a binary table](prelude/finite_binary_split.sat)
  and [selects rows with triangular signed tests](prelude/finite_binary_staircase.sat).
  [Tests](spec/finite_binary_staircase_spec.sat)
* `import finite_binary_recovery` [decodes selected rows](prelude/finite_binary_recovery.sat)
  by subtracting signed moments of the rows already known.
  [Tests](spec/finite_binary_recovery_spec.sat)
* `import graph47_class_moments` [chooses two sequences of tests](prelude/graph47_class_pivots.sat)
  and [recovers the graph and pair counts](prelude/graph47_class_moments.sat).
  [Tests](spec/graph47_class_moments_spec.sat)
* `import graph47_short_code` [decodes 18 rows](prelude/graph47_decode.sat)
  and [tests the resulting table](prelude/graph47_short_code.sat).
  [Tests](spec/graph47_short_code_spec.sat)
* `import graph47_compact_sample` proves [the 895-row equivalence](prelude/graph47_compact_sample.sat)
  and accounts for up to 45,664 bits including the pivot and signed column indices.
  [Tests](spec/graph47_compact_sample_spec.sat)
* `import finite_normal_triangle` [compares normals](prelude/finite_normal_pair.sat)
  and [detects dependence in a conflicting triangle](prelude/finite_normal_triangle.sat).
  [Tests](spec/finite_normal_triangle_spec.sat)
* `import finite_normal_coherence` [checks symmetric evaluations](prelude/finite_normal_tests.sat)
  and [proves compatibility of the signs](prelude/finite_normal_coherence.sat).
  [Tests](spec/finite_normal_coherence_spec.sat)
* `import finite_normal_orientation` [chooses three anchors](prelude/finite_normal_anchors.sat)
  and [orients all normals](prelude/finite_normal_orientation.sat).
  [Tests](spec/finite_normal_orientation_spec.sat)
* `import finite_normal_extension` [extends the maps by one coordinate and extracts common signs](prelude/finite_normal_extension.sat).
  [Tests](spec/finite_normal_extension_spec.sat)
* `import finite_trace_normal` [repairs a singular system](prelude/finite_trace_repair.sat)
  and [projects onto the image using two trace moments](prelude/finite_trace_normal.sat).
  [Tests](spec/finite_trace_normal_spec.sat)
* `import finite_normal_moments` [obtains a rank-one factor](prelude/finite_normal_factor.sat)
  and [bounds the dimension lost under contraction](prelude/finite_normal_moments.sat).
  [Tests](spec/finite_normal_moments_spec.sat)
* `import finite_normal_completion` [inserts one line](prelude/finite_normal_insert.sat)
  and [completes and recognizes the missing lines when (d−2)(d−1) < 2(k+2) and d ≤ k](prelude/finite_normal_completion.sat).
  [Tests](spec/finite_normal_completion_spec.sat)
* `import finite_normal_stack` [solves a detecting system with one excess row](prelude/finite_normal_stack.sat).
  [Tests](spec/finite_normal_stack_spec.sat)
* `import finite_normal_ranked` [tests rank at least d−1](prelude/finite_normal_residual.sat)
  and [allows k+1 vacancies with nonsingular residual](prelude/finite_normal_ranked.sat).
  [Tests](spec/finite_normal_ranked_spec.sat)
* `import simple_pairing_normal` [gives the angular and residual criteria for diagonal samples](prelude/simple_pairing_normal.sat).
  [Tests](spec/simple_pairing_normal_spec.sat)
* `import graph47_eleven_rows` [passes from frames to blocks](prelude/graph47_normal_rows.sat)
  and [completes 949 valid rows](prelude/graph47_eleven_rows.sat).
  [Tests](spec/graph47_eleven_rows_spec.sat)
* `import graph47_earlier_stop` [decides completion in at most 37 insertions from 912 rows](prelude/graph47_earlier_stop.sat).
  [Tests](spec/graph47_earlier_stop_spec.sat)
* `import graph47_eleven_sample` [samples 949 rows with at most 47,080 incidences](prelude/graph47_eleven_sample.sat).
  [Tests](spec/graph47_eleven_sample_spec.sat)
* `import graph47_normal_table` [completes 912 rows in the basis order using a shifted Gram test](prelude/graph47_normal_table.sat).
  [Tests](spec/graph47_normal_table_spec.sat)
* `import graph47_shorter_code` [restricts the decoder](prelude/graph47_decode_prefix.sat)
  and [checks a code with 894 retained rows](prelude/graph47_shorter_code.sat).
  [Tests](spec/graph47_shorter_code_spec.sat)
* `import graph47_normal_sample` [bounds the sampled input by 45,620 bits including indices](prelude/graph47_normal_sample.sat).
  [Tests](spec/graph47_normal_sample_spec.sat)
* `import finite_plane_action` [constructs the self-adjoint swap and extends the actions of each contraction](prelude/finite_plane_action.sat).
  [finite_plane_swap](prelude/finite_plane_swap.sat) [Tests](spec/finite_plane_action_spec.sat)
* `import finite_plane_model` [proves the commutator identities and constructs the two spanning copies](prelude/finite_plane_model.sat).
  [finite_plane_commutator](prelude/finite_plane_commutator.sat) [Tests](spec/finite_plane_model_spec.sat)
* `import finite_plane_alternation` [detects central directions by testing the two normal planes](prelude/finite_plane_alternation.sat).
  [finite_plane_center](prelude/finite_plane_center.sat) [Tests](spec/finite_plane_alternation_spec.sat)
* `import finite_plane_seed` [finds a nonzero commuting image from four scalar equations](prelude/finite_plane_seed.sat).
  [finite_plane_kernel](prelude/finite_plane_kernel.sat) [Tests](spec/finite_plane_seed_spec.sat)
* `import finite_plane_extraction` [extracts common signs on that image](prelude/finite_plane_extraction.sat).
  [finite_plane_involution](prelude/finite_plane_involution.sat) [finite_plane_signs](prelude/finite_plane_signs.sat) [Tests](spec/finite_plane_extraction_spec.sat)
* `import finite_plane_width` [proves a rank lower bound from a cover by two extra directions](prelude/finite_plane_width.sat).
  [finite_plane_cover](prelude/finite_plane_cover.sat) [Tests](spec/finite_plane_width_spec.sat)
* `import finite_plane_moments` [solves the Gram system after at most two rank-one corrections](prelude/finite_plane_moments.sat).
  [finite_plane_trace](prelude/finite_plane_trace.sat) [Tests](spec/finite_plane_moments_spec.sat)
* `import finite_plane_pair` [finds two contractions whose images span](prelude/finite_plane_pair.sat).
  [finite_plane_overlap](prelude/finite_plane_overlap.sat) [Tests](spec/finite_plane_pair_spec.sat)
* `import finite_plane_dimension` [separates the two-direction case from the single-normal case](prelude/finite_plane_dimension.sat).
  [finite_plane_stack](prelude/finite_plane_stack.sat) [Tests](spec/finite_plane_dimension_spec.sat)
* `import finite_plane_factor` [extracts a rank-one form from the crossing identity](prelude/finite_plane_factor.sat).
  [finite_plane_detection](prelude/finite_plane_detection.sat) [Tests](spec/finite_plane_factor_spec.sat)
* `import finite_plane_completion` [proves completion and recognition through fourteen vacancies at dimension 47](prelude/finite_plane_completion.sat).
  [finite_plane_insert](prelude/finite_plane_insert.sat) [Tests](spec/finite_plane_completion_spec.sat)
* `import finite_plane_ranked` [extends the residual criterion to k+2 missing lines](prelude/finite_plane_ranked.sat).
  [finite_plane_residual](prelude/finite_plane_residual.sat) [Tests](spec/finite_plane_ranked_spec.sat)
* `import simple_pairing_plane` [gives both shortened list criteria for sampled signs](prelude/simple_pairing_plane.sat).
  [Tests](spec/simple_pairing_plane_spec.sat)
* `import graph47_fourteen_rows` [completes a compatible family of 946 rows](prelude/graph47_fourteen_rows.sat).
  [Tests](spec/graph47_fourteen_rows_spec.sat)
* `import graph47_plane_stop` [reduces a run from 912 rows to at most 34 successful choices](prelude/graph47_plane_stop.sat).
  [Tests](spec/graph47_plane_stop_spec.sat)
* `import graph47_fourteen_sample` [samples a 946-row table with at most 46,948 incidence bits](prelude/graph47_fourteen_sample.sat).
  [Tests](spec/graph47_fourteen_sample_spec.sat)
* `import graph47_plane_table` [completes 911 rows in basis order with a shifted Gram test](prelude/graph47_plane_table.sat).
  [graph47_plane_rows](prelude/graph47_plane_rows.sat) [Tests](spec/graph47_plane_table_spec.sat)
* `import graph47_plane_code` [recovers 18 rows from 893 retained rows and signed indices](prelude/graph47_plane_code.sat).
  [graph47_plane_prefix](prelude/graph47_plane_prefix.sat) [Tests](spec/graph47_plane_code_spec.sat)
* `import graph47_plane_sample` [bounds the entire sample by 45,576 bits including indices](prelude/graph47_plane_sample.sat).
  [Tests](spec/graph47_plane_sample_spec.sat)
* `import finite_mixed_compression` [reduces a mixed product family to scalar equations bounded by its output dimension](prelude/finite_mixed_compression.sat).
  [finite_output_rank](prelude/finite_output_rank.sat) [finite_mixed_pivot](prelude/finite_mixed_pivot.sat) [Tests](spec/finite_mixed_compression_spec.sat)
* `import finite_central_family` [confines central actions on commutators to the perpendicular of the common image](prelude/finite_central_family.sat).
  [finite_common_image](prelude/finite_common_image.sat) [Tests](spec/finite_central_family_spec.sat)
* `import finite_central_signs` [extracts common signs when two spanning images overlap in more than half the target](prelude/finite_central_signs.sat).
  [finite_central_seed](prelude/finite_central_seed.sat) [Tests](spec/finite_central_signs_spec.sat)
* `import finite_trace_codimension` [constructs image equations from two spectral moments at arbitrary codimension](prelude/finite_trace_codimension.sat).
  [finite_trace_lift](prelude/finite_trace_lift.sat) [Tests](spec/finite_trace_codimension_spec.sat)
* `import finite_common_factor` [extracts a rank-one form using the common image criterion](prelude/finite_common_factor.sat).
  [Tests](spec/finite_common_factor_spec.sat)
* `import finite_anchor_rank` [converts the two-anchor test to full column rank in symmetric coordinates](prelude/finite_anchor_rank.sat).
  [finite_anchor_test](prelude/finite_anchor_test.sat) [finite_anchor_coordinates](prelude/finite_anchor_coordinates.sat) [finite_anchor_matrix](prelude/finite_anchor_matrix.sat) [Tests](spec/finite_anchor_rank_spec.sat)
* `import finite_anchor_insert` [inserts a line and propagates the same anchors](prelude/finite_anchor_insert.sat).
  [finite_anchor_extraction](prelude/finite_anchor_extraction.sat) [Tests](spec/finite_anchor_insert_spec.sat)
* `import finite_anchor_threshold` [proves completion and recognition up to eighteen vacancies at dimension 47 with the anchor test](prelude/finite_anchor_threshold.sat).
  [finite_anchor_completion](prelude/finite_anchor_completion.sat) [Tests](spec/finite_anchor_threshold_spec.sat)
* `import finite_stack_codimension` [bounds the codimension of a block in a detecting stack](prelude/finite_stack_codimension.sat).
  [Tests](spec/finite_stack_codimension_spec.sat)
* `import finite_anchor_ranked` [combines the anchors with residual rank for a longer completion](prelude/finite_anchor_ranked.sat).
  [finite_anchor_residual](prelude/finite_anchor_residual.sat) [Tests](spec/finite_anchor_ranked_spec.sat)
* `import finite_anchor_basis` [finds two anchors when a prefix has a nonsingular residual and k vacancies](prelude/finite_anchor_basis.sat).
  [finite_anchor_dual](prelude/finite_anchor_dual.sat) [finite_anchor_annihilator](prelude/finite_anchor_annihilator.sat) [finite_anchor_line](prelude/finite_anchor_line.sat) [Tests](spec/finite_anchor_basis_spec.sat)
* `import finite_anchor_removal` [bounds the number of indispensable non-anchor rows](prelude/finite_anchor_removal.sat).
  [finite_anchor_normals](prelude/finite_anchor_normals.sat) [finite_anchor_probes](prelude/finite_anchor_probes.sat) [finite_anchor_essential](prelude/finite_anchor_essential.sat) [Tests](spec/finite_anchor_removal_spec.sat)
* `import finite_anchor_selection` [selects a shorter prefix of a full frame while preserving both rank tests](prelude/finite_anchor_selection.sat).
  [finite_anchor_swap](prelude/finite_anchor_swap.sat) [Tests](spec/finite_anchor_selection_spec.sat)
* `import simple_pairing_anchor_rank` [gives the 1,110-row and 1,077-row equivalences at dimension 47](prelude/simple_pairing_anchor_rank.sat).
  [simple_pairing_anchors](prelude/simple_pairing_anchors.sat) [Tests](spec/simple_pairing_anchor_rank_spec.sat)
* `import finite_parallel_projection` [constructs normal projections of equal rank for a family with equal column Grams](prelude/finite_parallel_projection.sat).
  [finite_parallel_cut](prelude/finite_parallel_cut.sat) [Tests](spec/finite_parallel_projection_spec.sat)
* `import finite_normal_dimension` [certifies the overlap of two projections with a common normal and the dimension cost of a failed two-vector extension](prelude/finite_normal_dimension.sat).
  [finite_normal_projection](prelude/finite_normal_projection.sat) [Tests](spec/finite_normal_dimension_spec.sat)
* `import finite_normal_overlap` [bounds the average overlap of rank-three projections by a moment inequality](prelude/finite_normal_overlap.sat).
  [finite_normal_variance](prelude/finite_normal_variance.sat) [finite_normal_average](prelude/finite_normal_average.sat) [Tests](spec/finite_normal_overlap_spec.sat)
* `import finite_crossing_cubic` [transports a third-moment estimate across a family of symmetric contractions](prelude/finite_crossing_cubic.sat).
  [finite_gram_cubic](prelude/finite_gram_cubic.sat) [Tests](spec/finite_crossing_cubic_spec.sat)
* `import finite_gram_transport` [bounds the correlation of centered probes with the row Grams](prelude/finite_gram_transport.sat).
  [finite_centered_contraction](prelude/finite_centered_contraction.sat) [Tests](spec/finite_gram_transport_spec.sat)
* `import finite_overlap_pair` [selects a spanning pair and counts at least 25,001 ordered pairs in the three-normal case](prelude/finite_overlap_pair.sat).
  [finite_overlap_count](prelude/finite_overlap_count.sat) [Tests](spec/finite_overlap_pair_spec.sat)
* `import finite_fifteen_completion` [completes 1,113 equiangular lines in dimension 47 and recognizes all 15 omitted lines up to sign](prelude/finite_fifteen_completion.sat).
  [finite_overlap_extraction](prelude/finite_overlap_extraction.sat) [finite_overlap_restore](prelude/finite_overlap_restore.sat) [Tests](spec/finite_fifteen_completion_spec.sat)
* `import simple_pairing_fifteen` [equates existence at dimension 47 with the 1,113-line test without additional rank hypotheses](prelude/simple_pairing_fifteen.sat).
  [Tests](spec/simple_pairing_fifteen_spec.sat)
* `import graph47_cutoff_run` [transports any certified table threshold to greedy continuation and supply tests](prelude/graph47_cutoff_run.sat).
  [graph47_cutoff](prelude/graph47_cutoff.sat) [Tests](spec/graph47_cutoff_run_spec.sat)
* `import graph47_fifteen_sample` [reduces the table to 945 rows or 33 further choices from a 912-row prefix](prelude/graph47_fifteen_sample.sat).
  [graph47_fifteen_rows](prelude/graph47_fifteen_rows.sat) [Tests](spec/graph47_fifteen_sample_spec.sat)
* `import finite_thin_pair` [finds a pair with a one-dimensional common normal space](prelude/finite_thin_pair.sat).
  [finite_normal_pivots](prelude/finite_normal_pivots.sat) [Tests](spec/finite_thin_pair_spec.sat)
* `import finite_product_probes` [recovers symmetric products vanishing on the old rows from the remaining matrices](prelude/finite_product_probes.sat).
  [finite_quadratic_suffix](prelude/finite_quadratic_suffix.sat) [Tests](spec/finite_product_probes_spec.sat)
* `import finite_normal_switch` [transfers a normal measurement between three images](prelude/finite_normal_switch.sat).
  [finite_normal_incidence](prelude/finite_normal_incidence.sat) [Tests](spec/finite_normal_switch_spec.sat)
* `import finite_normal_tetrahedron` [builds four tests with a common normal on each edge detecting its opposite edge](prelude/finite_normal_tetrahedron.sat).
  [finite_normal_edges](prelude/finite_normal_edges.sat) [finite_transverse_triangle](prelude/finite_transverse_triangle.sat) [Tests](spec/finite_normal_tetrahedron_spec.sat)
* `import finite_six_equations` [confines the normal spaces of all tests using six equations](prelude/finite_six_equations.sat).
  [finite_normal_faces](prelude/finite_normal_faces.sat) [finite_normal_capture](prelude/finite_normal_capture.sat) [Tests](spec/finite_six_equations_spec.sat)
* `import finite_projection_cost` [bounds the cost of a shared projection by expanding a squared norm](prelude/finite_projection_cost.sat).
  [finite_projection_support](prelude/finite_projection_support.sat) [Tests](spec/finite_projection_cost_spec.sat)
* `import finite_contraction_energy` [bounds projected Gram energy from below by testing the rows of a projection](prelude/finite_contraction_energy.sat).
  [finite_projected_energy](prelude/finite_projected_energy.sat) [Tests](spec/finite_contraction_energy_spec.sat)
* `import finite_sixteen_restore` [forces a spanning pair and inserts one line with sixteen missing](prelude/finite_sixteen_restore.sat).
  [finite_sixteen_pair](prelude/finite_sixteen_pair.sat) [finite_sixteen_extraction](prelude/finite_sixteen_extraction.sat) [Tests](spec/finite_sixteen_restore_spec.sat)
* `import finite_sixteen_completion` [extends every 1,112–1,128 line prefix in dimension 47 at absolute cosine 1/7 and recognizes the missing lines](prelude/finite_sixteen_completion.sat).
  [finite_completion_cutoff](prelude/finite_completion_cutoff.sat) [Tests](spec/finite_sixteen_completion_spec.sat)
* `import simple_pairing_sixteen` [reduces the full list criterion to 1,112 lines](prelude/simple_pairing_sixteen.sat).
  [Tests](spec/simple_pairing_sixteen_spec.sat)
* `import graph47_sixteen_sample` [reduces the table to 944 rows or 32 further choices from a 912-row prefix](prelude/graph47_sixteen_sample.sat).
  [graph47_frame_cutoff](prelude/graph47_frame_cutoff.sat) [Tests](spec/graph47_sixteen_sample_spec.sat)
* `import normal_edge_completion` [completes d missing lines in dimension k ≥ 32 when d < k and (d−4)(d−1) < 4(k+2)](prelude/normal_edge_completion.sat).
  [Edge factorization](prelude/normal_edge_factor.sat) [Sign extraction](prelude/normal_edge_signs.sat)
  [Length](prelude/normal_edge_length.sat) [Insertion](prelude/normal_edge_insert.sat) [Tests](spec/normal_edge_completion_spec.sat)
* `import finite_supported_inverse` gives an inverse on the image of a symmetric matrix and an integer rank. [Tests](spec/finite_supported_inverse_spec.sat)
* `import finite_image_projector` constructs the projector onto the image of a rectangular matrix and bounds its codimension. [Tests](spec/finite_image_projector_spec.sat)
* `import finite_centered_bessel` bounds variation of the inverse measurements on a matrix simplex. [Tests](spec/finite_centered_bessel_spec.sat)
* `import finite_crossed_energy` evaluates the squared norm of a matrix contraction by crossing. [Tests](spec/finite_crossed_energy_spec.sat)
* `import finite_prefix_weights` recovers symmetric matrices from measurements on a prefix with constant tail. [Tests](spec/finite_prefix_weights_spec.sat)
* `import finite_quadratic_trace` computes the squared norm of the matrix reproducing projected quadratic measurements. [Tests](spec/finite_quadratic_trace_spec.sat)
* `import finite_overlap_kernel` turns a shared normal into a lower bound on the overlap of two image projectors. [Tests](spec/finite_overlap_kernel_spec.sat)
* `import finite_projector_obstruction` rules out a nonnegative kernel using weighted sums. [Tests](spec/finite_projector_obstruction_spec.sat)
* `import finite_seventeen_restore` rules out the rank-13 obstruction and inserts a line with seventeen missing. [Tests](spec/finite_seventeen_restore_spec.sat)
* `import finite_seventeen_completion` extends any 1,111–1,128 lines in dimension 47 at absolute cosine 1/7 and recognizes all omitted lines up to sign. [Tests](spec/finite_seventeen_completion_spec.sat)
* `import simple_pairing_seventeen` reduces the list criterion to 1,111 lines. [Tests](spec/simple_pairing_seventeen_spec.sat)
* `import graph47_seventeen_sample` uses 943 rows or 31 more choices from a valid 912-row prefix. [Tests](spec/graph47_seventeen_sample_spec.sat)
* `import finite_normal_pencil` bounds the overlap of orthogonal projectors by [weighted variance](prelude/finite_normal_pencil.sat). [Tests](spec/finite_normal_pencil_spec.sat)
* `import finite_normal_profile` derives [trace and overlap bounds](prelude/finite_normal_profile.sat) using [exact weights](prelude/finite_supported_weights.sat) from a matrix simplex. [Tests](spec/finite_normal_profile_spec.sat)
* `import finite_variance_completion` [completes d vacancies](prelude/finite_variance_completion.sat) for k ≥ 32, d < k and 3d(d−1) < 16(k+1). [Tests](spec/finite_variance_completion_spec.sat)
* `import finite_thin_witness` [finds two images with one common normal direction](prelude/finite_thin_witness.sat) by [subtracting a shared unit direction](prelude/finite_projector_peeling.sat). [Tests](spec/finite_thin_witness_spec.sat)
* `import finite_thin_kernel` proves [vanishing on one signed kernel](prelude/finite_thin_kernel.sat) for paired maps with one common normal. [Tests](spec/finite_thin_kernel_spec.sat)
* `import finite_eighteen_obstruction` gives [necessary conditions for failure](prelude/finite_eighteen_obstruction.sat) of completion from 1,110 lines in dimension 47. [Tests](spec/finite_eighteen_obstruction_spec.sat)
* `import finite_eighteen_action` [represents the tests on the signed image](prelude/finite_eighteen_action.sat). The operators [commute](prelude/finite_signed_commutation.sat) and [square to the identity](prelude/finite_signed_involution.sat) on the signed kernel. [Tests](spec/finite_eighteen_action_spec.sat)
* `import finite_skew_compression` [compresses scalar tests for a family of skew operators. Each independent test accounts for two independent output directions](prelude/finite_skew_compression.sat). [Tests](spec/finite_skew_compression_spec.sat)
* `import finite_signed_extraction` [bounds the dimension of a signed image when sign extraction fails](prelude/finite_signed_extraction.sat). [Tests](spec/finite_signed_extraction_spec.sat)
* `import finite_eighteen_rank` [produces six dual pivots for the residual pairing under the eighteen-vacancy obstruction](prelude/finite_eighteen_rank.sat). [Tests](spec/finite_eighteen_rank_spec.sat)
* `import finite_jacobi_extension` [uses the Jacobi identity and three pivots to recover the last diagonal entry of each test](prelude/finite_jacobi_extension.sat). [Tests](spec/finite_jacobi_extension_spec.sat)
* `import finite_invariant_extraction` [extracts common signs on an invariant image when the central parameters cover the orthogonal complement of t tests and 3t < 2d](prelude/finite_invariant_extraction.sat). [Tests](spec/finite_invariant_extraction_spec.sat)
* `import finite_normal_extension_signs` [extends the projected operators by one normal direction and recovers the original sign equations](prelude/finite_normal_extension_signs.sat). [Tests](spec/finite_normal_extension_signs_spec.sat)
* `import finite_eighteen_completion` [rules out the eighteen-vacancy obstruction and completes 1,110 lines in dimension 47](prelude/finite_eighteen_completion.sat). [Tests](spec/finite_eighteen_completion_spec.sat)
* `import finite_skew_completion` [extends and recognizes all omitted lines for k ≥ 47, d < k and d(d−1) < 8(k+1)](prelude/finite_skew_completion.sat). [Tests](spec/finite_skew_completion_spec.sat)
* `import finite_twenty_completion` [preserves any prefix of 1,108 through 1,128 lines in dimension 47 at absolute cosine 1/7](prelude/finite_twenty_completion.sat). [Tests](spec/finite_twenty_completion_spec.sat)
* `import simple_pairing_twenty` [reduces the dimension-47 list criterion to 1,108 lines](prelude/simple_pairing_twenty.sat). [Tests](spec/simple_pairing_twenty_spec.sat)
* `import graph47_twenty_sample` [uses 940 ordered rows or 28 successful choices from a valid 912-row prefix](prelude/graph47_twenty_sample.sat). [Tests](spec/graph47_twenty_sample_spec.sat)
* `import finite_balanced_pair` [selects two anchors with both small normal overlap and small mutual trace](prelude/finite_balanced_pair.sat). [Tests](spec/finite_balanced_pair_spec.sat)
* `import finite_signed_trace_width` [bounds signed kernel width using the trace of a projected average](prelude/finite_signed_trace_width.sat). [Tests](spec/finite_signed_trace_width_spec.sat)
* `import finite_opposite_separation` [separates opposite signs along orthogonal directions in a common normal plane](prelude/finite_opposite_separation.sat). [Tests](spec/finite_opposite_separation_spec.sat)
* `import finite_visible_extension` [extracts signs using only the part of the image seen by the operators](prelude/finite_visible_extension.sat). [Tests](spec/finite_visible_extension_spec.sat)
* `import finite_balanced_width` [combines the two width bounds with a three-pivot extension](prelude/finite_balanced_width.sat). [Tests](spec/finite_balanced_width_spec.sat)
* `import finite_double_completion` [completes and recognizes missing lines for k ≥ 47, d < k and d(d−1) < 9(k+1)](prelude/finite_double_completion.sat). [Tests](spec/finite_double_completion_spec.sat)
* `import finite_twenty_one_completion` [preserves any prefix of 1,107 through 1,128 lines in dimension 47 at absolute cosine 1/7](prelude/finite_twenty_one_completion.sat). [Tests](spec/finite_twenty_one_completion_spec.sat)
* `import simple_pairing_twenty_one` [reduces the dimension-47 list criterion to 1,107 lines](prelude/simple_pairing_twenty_one.sat). [Tests](spec/simple_pairing_twenty_one_spec.sat)
* `import graph47_twenty_one_sample` [uses 939 ordered rows or 27 successful choices from a valid 912-row prefix](prelude/graph47_twenty_one_sample.sat). [Tests](spec/graph47_twenty_one_sample_spec.sat)
* `import finite_signed_dimension` [bounds a reflected trace by projector overlap after removing two common normals](prelude/finite_signed_dimension.sat). [Tests](spec/finite_signed_dimension_spec.sat)
* `import finite_signed_codimension` [counts scalar tests for opposite signs and forces one kernel to have large image](prelude/finite_signed_codimension.sat). [Tests](spec/finite_signed_codimension_spec.sat)
* `import finite_reflection_selection` [extracts a sign functional from one normal or a separated normal plane](prelude/finite_reflection_selection.sat). [Tests](spec/finite_reflection_selection_spec.sat)
* `import finite_reflection_cases` [balances the squared trace and overlap for each possible codimension](prelude/finite_reflection_cases.sat). [Tests](spec/finite_reflection_cases_spec.sat)
* `import finite_reflection_completion` [completes and recognizes missing lines for k ≥ 47, d < k and d(d−1) < 11(k+1)](prelude/finite_reflection_completion.sat). [Tests](spec/finite_reflection_completion_spec.sat)
* `import finite_twenty_three_completion` [preserves prefixes of 1,105 through 1,128 lines in dimension 47 at absolute cosine 1/7](prelude/finite_twenty_three_completion.sat). [Tests](spec/finite_twenty_three_completion_spec.sat)
* `import simple_pairing_twenty_three` [reduces the dimension-47 diagonal criterion to 1,105 lines](prelude/simple_pairing_twenty_three.sat). [Tests](spec/simple_pairing_twenty_three_spec.sat)
* `import graph47_twenty_three_sample` [uses 937 ordered rows or 25 successful choices from a valid 912-row prefix](prelude/graph47_twenty_three_sample.sat). [Tests](spec/graph47_twenty_three_sample_spec.sat)
* `import finite_triad_pivot` [orients three common normals using measured projections](prelude/finite_triad_pivot.sat). [Tests](spec/finite_triad_pivot_spec.sat)
* `import finite_triad_separation` [isolates one active axis for opposite signed kernels with three scalar tests](prelude/finite_triad_separation.sat). [Tests](spec/finite_triad_separation_spec.sat)
* `import finite_triad_pair` [extracts signs when the two widths exceed six and five](prelude/finite_triad_pair.sat). [Tests](spec/finite_triad_pair_spec.sat)
* `import finite_triad_choice` [bounds both two- and three-normal branches by a common weighted cost](prelude/finite_triad_choice.sat). [Tests](spec/finite_triad_choice_spec.sat)
* `import finite_triad_average` [controls the squared trace using the energy of complementary projectors](prelude/finite_triad_average.sat). [Tests](spec/finite_triad_average_spec.sat)
* `import finite_triad_cases` [checks the middle codimensions and the outer reflection cases](prelude/finite_triad_cases.sat). [Tests](spec/finite_triad_cases_spec.sat)
* `import finite_triad_completion` [completes and recognizes missing lines for k ≥ 47, d < k and 2d(d−1) ≤ 23(k+1)](prelude/finite_triad_completion.sat). [Tests](spec/finite_triad_completion_spec.sat)
* `import finite_twenty_four_completion` [preserves prefixes of 1,104 through 1,128 lines in dimension 47 at absolute cosine 1/7](prelude/finite_twenty_four_completion.sat). [Tests](spec/finite_twenty_four_completion_spec.sat)
* `import simple_pairing_twenty_four` [reduces the dimension-47 diagonal criterion to 1,104 lines](prelude/simple_pairing_twenty_four.sat). [Tests](spec/simple_pairing_twenty_four_spec.sat)
* `import graph47_twenty_four_sample` [uses 936 ordered rows or 24 successful choices from a valid 912-row prefix](prelude/graph47_twenty_four_sample.sat). [Tests](spec/graph47_twenty_four_sample_spec.sat)
* `import dyadic_projective_maps` proves asymptotic restriction from
  an integral map realizing a nonzero multiple of a finite target.
  `xw.projective` also allows pointwise dyadic maps and an arbitrary
  real last site. `dyadic_cost_gap` turns a matching valuation bound
  with a specified overhead into a strict bound at any four sites.
* `import dyadic_rational_rank` accepts pointwise rational entries
  before the last site and arbitrary real entries there. A single
  nonzero real multiplier is allowed on the target. `xq.of_dyadic`
  converts a fixed-height certificate. `db.rational_rank_old` and
  `db.rational_rank_new` give the two asymptotic comparisons.
  [The rank tests](spec/dyadic_rational_rank_spec.sat) include
  columns scaled by 1/(j+3) and a real compensating factor.
* `import dyadic_chord_shifted` checks two-root certificates for the
  shifted matching identity. Each unordered pair and each label costs
  one unit, plus one shared term. `db.shifted_partner` gives a strict
  bound of 16/19 on the second diagonal of the half-price square if
  the first is full. [The tests](spec/dyadic_shifted_exchange_spec.sat)
  include the singular alphabet size and the strict endpoint.
* `import dyadic_sparse_table` realizes sparse nonnegative integer
  tensors with repeated labels. `dyadic_w_derivative` produces any
  first variation of a four-factor product from one W tensor.
  `db.balanced_partner` in `dyadic_balanced_square` sharpens the
  uniform partner bound to 6/7 using this construction.
  See [the W tests](spec/dyadic_w_exchange_spec.sat).
* `import dyadic_scalar_exchange` reduces the cost of each unordered
  pair in a matching exchange to one scalar tensor. The row corrections
  use one binary wire on each of two opposite sides.
* `import dyadic_square_bound` proves a strict bound of 19/22 on the
  second diagonal of the uniform square when the first has full price.
  `dyadic_chord_exchange` checks arbitrary alphabet sizes and chooses
  between two restrictions. See [the tensor tests](spec/dyadic_scalar_exchange_spec.sat)
  and [the chord tests](spec/dyadic_chord_exchange_spec.sat).
* `import dyadic_full_walk` checks a two-coloring or an odd closed
  walk for simultaneous full-price requests. `db.full_on_iff` proves
  bipartiteness is necessary and sufficient at every positive scale.
  See the [graph tests](spec/dyadic_full_walk_spec.sat).
* `import dyadic_antipodes` proves that two disjoint full-price
  edges induce two classes at distance zero on their four sites.
  [Matching exchange](prelude/dyadic_matching_exchange.sat) realizes
  the restriction for every positive alphabet size. See the
  [matching tests](spec/dyadic_matching_spec.sat).
* `import dyadic_chord_gap` checks a strict upper bound or an
  exclusion for a pair of tour chords using exact arithmetic.
  [Examples](spec/dyadic_chord_gap_spec.sat) include an infeasible
  square that passes the difference test.
* `import dyadic_chord_bounds` prescribes the maximum prices of a
  noncrossing set of chords on a minimum-perimeter cycle. Each price
  equals the length of the shorter boundary arc. `polygon_ear` proves
  the deletion lemma for nonuniform gaps, including zero gaps.
* `import difference_table` decides systems of real difference
  constraints by Floyd-Warshall. `import difference_pinning` realizes
  any allowable difference by taking the pointwise minimum of two
  translated rows. See [the tests](spec/difference_closure_spec.sat).
* `import dyadic_chord_certificate` decides simultaneous edge caps
  and noncrossing chord floors on that face. `db.chord_best` gives
  an attained maximum when adding the target preserves noncrossing.
  `db.chord_exact` checks witnesses even for crossing requests
  covered by short arcs. See [geometry](spec/dyadic_chord_spec.sat)
  and [optimization](spec/dyadic_chord_solver_spec.sat).
* `import finite_annihilator` gives orthogonal projections that remove
  a finite family of real vectors. `fp.family` bounds trace loss by the
  number of vectors and preserves existing null vectors. For rectangular
  tensor blocks, `sl.robust` bounds the cost of approximating all output
  entries. [Slice tests](spec/slice_rank_spec.sat) include a rank-one
  obstruction with explicit error tolerance.
* `import binary_fibers` gives the counting lemma `bf.count`. Under a
  b-bit observation of binary strings, at most b coordinates cannot be
  the first disagreement of some two strings with equal observation.
  [Modular slice bounds](prelude/modular_slice_bound.sat) use that lemma
  with opposite inspection orders to handle the dyadic error model.
  [Spectrum tests](spec/dyadic_joint_spectrum_spec.sat)

* `import quadratic_roots` checks real roots by completing the square. From
  `a ≠ 0` and `4*a*c ≤ b^2`, bare `auto` proves `∃ x, a*x^2+b*x+c = 0`.
  For a factored discriminant, prove `completed_square f k a b D` once:
  `k*f x = (a*x+b)^2-D` for every `x`. With nonzero scale and slope,
  `auto` distinguishes no real root, a unique root, and two distinct roots
  exhausting all solutions. [Examples](spec/quadratic_roots.sat)
* `import quadratic_form` gives the principal-minor tests for a symmetric
  two-by-two matrix over ℤ, ℚ or ℝ. Bare `auto` proves nonnegative energy
  from nonnegative diagonal entries and determinant. A positive diagonal
  entry suffices with a nonnegative determinant. A positive determinant and
  a positive diagonal entry give strict positivity at every nonzero vector.
  For example, from `k < a` and `b² ≤ (a-k)*(c-k)` it proves
  `k*(x²+y²) ≤ a*x² + 2*b*x*y + c*y²`. In the other direction it recovers
  the determinant bound from a form of either sign. [Examples](spec/quadratic_form.sat)
* `import list_sum`: comparison, nonnegativity, member bounds and scalar
  multiplication for list-indexed sums over ℕ, ℤ, ℚ and ℝ; addition and
  concatenation identities, plus subtraction and negation over ℤ, ℚ and ℝ.
  For `f x ≤ sum_list xs f`, bare `auto` proves nonnegativity and the
  member bound together by induction. Supply `x ∈ xs` and, for signed
  summands, `∀ y ∈ xs, 0 ≤ f y`.
  `list_sum.congr` uses equality on list members, and `list_sum.map` composes
  the summand with a map. `list_sum.closed`
  lifts any property preserved by zero and addition to a sum. `sum_multiple.nat`
  replaces the induction showing that a list sum of multiples is a multiple;
  `sum_list_multiple.nat/.int` handles indexed summands, including zero or
  negative integer multipliers. `sum_list_dvd.nat` and `sum_dvd.nat` use `∣` notation.
  `sum_list_weighted_le`, `sum_list_weighted_lower` and `sum_list_weighted_upper`
  compare weighted sums or lift a pointwise bound. `sum_list_double_lower` and
  `sum_list_double_upper` lift bounds through two independently indexed sums.
  Each has `.nat/.int/.rat/.real` variants; signed weights need only be nonnegative
  on list members, and the bound may be negative. For example, given nonnegative
  weights and `∀ x ∈ xs, ∀ y ∈ ys, m ≤ f x y`, a double-sum lower bound is
  `by apply sum_list_double_lower.real xs ys w v f m <;> auto`.
* `import sum_support`: vanishing and positivity of bounded and list-indexed sums.
  `sum_below.zero` sums constant zero without an arithmetic oracle.
  It and `sum_below.eq_zero`, which sums pointwise zeros, are included by
  `arith` and used by plain `auto`. `sum_below.eq_zero_iff` says a
  nonnegative sum vanishes exactly when all its terms vanish. `sum_below.pos_iff`
  characterizes positivity by one positive term, and `sum_below.pos` handles a
  nonempty range of strictly positive terms. `list_sum.eq_zero`,
  `list_sum.eq_zero_iff` and `list_sum.pos_iff` use list membership, including
  empty lists and repeated elements. Each has `.nat/.int/.rat/.real` variants;
  the signed `_iff` rules require nonnegativity only within the index set.
  For example, `(sum_below.eq_zero_iff.rat f n nonneg).mp total_zero` replaces
  the induction showing that every summand is zero.
* `import sum_squares`: nonnegativity and zero detection for finite sums of
  squares, with `.nat/.int/.rat/.real` variants. `list_sum.squares_eq_zero_iff`
  says `Σ f(x)² = 0` exactly when every member's value is zero.
  `list_sum.weighted_squares_eq_zero_iff` gives the same result for strictly
  positive weights: `(list_sum.weighted_squares_eq_zero_iff.rat xs w f positive).mp total_zero`.
  `list_sum.squares_nonneg` and `list_sum.weighted_squares_nonneg` prove the
  corresponding lower bounds; the latter only needs nonnegative weights
  (automatic for naturals). Empty lists and repeated members are supported.
* `import cauchy`: weighted and unweighted Cauchy–Schwarz over ℤ, ℚ and ℝ.
  `sum_below.weighted_cauchy.real n w f g nonneg` proves
  `(Σ w*f*g)² ≤ (Σ w*f²)*(Σ w*g²)` when `w i ≥ 0` for `i < n`.
  `list_sum.weighted_cauchy.real xs w f g nonneg` uses list membership
  instead; empty lists, repeated members and zero weights are supported.
  Use `sum_below.cauchy.real n f g` or `list_sum.cauchy.real xs f g` for
  unweighted sums. Both families also provide `weighted_square_expand`
  for expanding `Σ w*(x*f-y*g)²`. The `.rat` and `.int` variants have the
  same arguments.
* `import finite_l2` proves Parseval's identity for finite real matrices whose
  rows are orthogonal and have a common squared norm. `import walsh` proves
  that condition for the Walsh–Hadamard transform on every binary cube.
  With `N = 2^d`, summing Hadamard entries at complementary indices leaves
  the parity-weighted diagonal. The same proof works for an arbitrary matrix
  at every dimension. [QAC⁰ parity example](examples/hadamard_parity.sat)
* `import walsh_character` proves orthogonality for any family of distinct
  binary words using the digits `(v / 2^i) % 2`. `import symplectic_character`
  specializes this to the alternating pairing on two s-bit blocks. For
  `L+1 = 4^s`, bare `auto` proves the squared operator-norm bound on the
  nonzero vectors and counts the `(L−1)/2` nonzero vectors orthogonal to a
  given nonzero row. [Sign matrix and row count](examples/symplectic_sign.sat)
* `import euclidean`: real norm bounds for lists and bounded sums.
  `sum_below.weighted_cauchy_sqrt.real n w f g nonneg` proves
  `|Σ w*f*g| ≤ √(Σ w*f²)*√(Σ w*g²)`; `weighted_minkowski.real` proves
  `√(Σ w*(f+g)²) ≤ √(Σ w*f²)+√(Σ w*g²)`. Weights only need to be
  nonnegative on the summed domain. The corresponding `list_sum` rules use
  list membership. Omit `w nonneg` with `cauchy_sqrt.real` or `minkowski.real`
  for unweighted sums. `norm2.add_le a b c d` gives the two-coordinate
  triangle inequality; `norm2.sub_le` gives its reverse-triangle bound.
  `abs_le_sqrt_mul x a b ha hb h` (also in `realx`) converts `x² ≤ a*b`
  to `|x| ≤ √a*√b` when `a` and `b` are nonnegative.
* `import entropy`: scalar and finite entropy bounds, including zero masses.
  `mul_log_tangent_le a x ha hx` proves `x*log a+x-a ≤ x*log x` for
  `a > 0`, `x ≥ 0`; `mul_log_tangent_lt` adds `x ≠ a` for strictness.
  `sub_one_le_mul_log x hx` specializes to `x-1 ≤ x*log x`.
  `neg_mul_log_le_scale x c hx hc` gives
  `-x*log x ≤ x*(log c-1)+1/c` for `c > 0`.
  `neg_mul_log_le_of_le x t ht h` gives `-x*log x ≤ x*log(1/t)` when
  `0 < t ≤ x`. Finally, `sum_below.entropy_le_log.real n p hn hp mass`
  proves `Σ -p*log p ≤ log n`, requiring a positive alphabet size,
  nonnegative masses on `i < n` and `Σ p = 1`. No value for `log 0`
  is assumed: its zero coefficient is enough.
* `import log_convex`: positive-domain logarithmic concavity.
  `log_tangent_le x y hx hy` proves `x*log y ≤ x*log x+y-x`;
  `log_tangent_lt` adds `hne : x ≠ y` for a strict bound.
  `log_weighted_jensen x y z a b hx hy hz ha hb mean` proves
  `a*log x+b*log y ≤ (a+b)*log z` from `(a+b)*z = a*x+b*y`,
  positive `x,y,z` and nonnegative weights. For strictness, use
  `log_weighted_jensen_lt x y z a b hx hy ha hb hne mean` with
  positive weights and distinct inputs; positivity of `z` follows from the
  mean. `log_midpoint_le` and `log_midpoint_lt` specialize to equal weights.
  This module imports only `exp_convex` and its real foundations.
* `import square_gap`: `square_gap.le_abs.real a b ha hb` proves
  `(a-b)*(a-b) ≤ |a*a-b*b|` for nonnegative `a` and `b`; `.rat` and `.int`
  have the same arguments.
* `import sqrt_distance`: `sqrt_sub_sq_le_abs x y hx hy` proves
  `(√x-√y)² ≤ |x-y|`; `sqrt_sub_abs_le` gives `|√x-√y| ≤ √|x-y|`.
  Both require `x,y ≥ 0`. `sum_below.weighted_sqrt_distance.real n w f g hw hf hg`
  sums the squared bound: `Σ w*(√f-√g)² ≤ Σ w*|f-g|`, with nonnegative
  weights and values on `i < n`. `list_sum.weighted_sqrt_distance.real`
  uses list membership. Omit `w hw` with `sqrt_distance.real` for unweighted
  sums; zero weights and empty domains are allowed.
* `import geometric_mean`: weighted geometric-mean bounds.
  `sum_below.weighted_sqrt_mul_le.real n w f g hw hf hg` proves
  `Σ w*√(f*g) ≤ √((Σ w*f)*(Σ w*g))`. The three hypotheses require
  `w`, `f` and `g` to be nonnegative only for `i < n`.
  `list_sum.weighted_sqrt_mul_le.real xs w f g hw hf hg` uses list
  membership; empty domains, repeated members and zero weights work too.
  Omit `w hw` with `sqrt_mul_le.real` for unweighted sums.
  `sqrt_mul.weighted_add_le x1 y1 x2 y2 a b h1 h2 h3 h4 ha hb`
  gives `a*√(x1*y1)+b*√(x2*y2) ≤ √((a*x1+b*x2)*(a*y1+b*y2))`.
  `sqrt_mul.add_le x1 y1 x2 y2 h1 h2 h3 h4` sets both weights to one.
* `import convex`: concavity, convexity and finite Jensen on a closed interval,
  over ℚ and ℝ. `concave_interval.real lo hi f` states the two-point
  weighted-mean inequality without division. Its `convex_interval` counterpart
  reverses the inequality. `sum_below.concave_jensen.real lo hi f hf n p m domain mean`
  proves `Σ f(p j) ≤ n*f(m)` from `n*m = Σ p j`; `convex_jensen` reverses
  the bound. Empty sums work too. `concave_jensen_succ` uses `n+1` sites
  and the mean coefficient `(n : ℝ)+1` directly.
  `concave_interval.sub_convex` closes concavity under subtracting a convex
  function; `concave_interval.mono_below_max` compares values below an
  interval maximizer. Replace `.real` with `.rat` for rational functions.
  `convex_interval.affine.real lo hi a b` and `concave_interval.affine.real`
  handle affine functions of either slope; `convex_interval.square.real lo hi`
  handles `x²`. These instances also have rational variants.
* `import exp_convex`: `exp_tangent_le x y`, `exp_weighted_jensen x y z a b ha hb mean`,
  and `exp_midpoint_le x y`. The weighted bound requires nonnegative weights
  and `(a+b)*z = a*x+b*y`; zero weights are allowed. This small module avoids
  the unrelated definitions in `arith`; `realx` also includes it.
  `one_add_lt_exp x hne` makes `1+x ≤ exp x` strict when `x ≠ 0`.
  `exp_tangent_lt x y hne` and `exp_midpoint_lt x y hne` require `x ≠ y`.
  `exp_weighted_jensen_lt x y z a b ha hb hne mean` requires both weights
  positive and the inputs distinct; it uses the same mean equation.
* `import binomial` provides the rising factorial `asc_factorial a k` and
  binomial shift identities. Bare `auto` proves `choose n k * (n+1) =
  (k+1) * choose (n+1) (k+1)`, including outside the row. For a fixed
  offset, `simpa [asc_factorial] using choose.shift_symm a b 3` gives
  the symmetry with the three factors written out. `import factorial`
  suffices for Pascal's rule, factorials and binomial symmetry. [Examples](spec/binomial.sat)
* `import interpolation` works with a convex relation on two rational
  parameters, such as the order and reciprocal exponent of a PDE estimate.
  Given endpoint estimates for every order strictly above two thresholds,
  `auto [interpolation.above left right convex]` proves estimates above the
  line joining them. Use `interpolation.on_or_above` when both endpoints
  include their thresholds. A local `have region := interpolation.above left right convex`
  lets subsequent goals use bare `auto`. [Examples](spec/interpolation.sat)
* `import positive_functional` derives monotonicity and signed real linearity
  for positive, additive functionals on functions bounded on a given set.
  If the functional sends one to one, `auto` can evaluate any function constant
  on that set. Finite weighted sums of point evaluations give concrete examples.
  [Examples](spec/positive_functional.sat)
* `import fatou` transfers a uniform upper bound on nonnegative integrals to a
  pointwise limit. With finite measurable terms, pointwise convergence and a
  uniform bound in scope, `by auto` proves the limit bound. If the limit is
  `a*g` with positive mass and the uniform bound is `C` times that mass,
  `auto` proves `a ≤ C`. The lower-integral version also accepts a pointwise
  lower limit and bounds attained arbitrarily far out in the sequence. Supply
  continuity from below for finite-volume sets and measurability of countable
  tail intersections. [Examples](spec/fatou.sat)
* `import sobolev` defines finite Fourier energy at real order `s` using
  the weight `(1+|ξ|²)^s`, a complex frequency profile, and the supplied finite
  volumes of measurable sets. From finite energy at `t` and `s ≤ t`, bare
  `auto` proves finite energy at `s` with the same bound. `import lower_integral`
  also gives pointwise comparison and evaluation at a unit point mass.
  [Examples](spec/sobolev.sat)
* `import threshold` handles upward-closed predicates over ℚ and ℝ.
  If witnesses lie below `a+e` for every positive `e`, bare `auto`
  proves `P s` for `a < s`. An attained endpoint also gives the closed
  range, including a cutoff expressed as `a ≤ c*s` with `0 < c`.
  [Examples](spec/threshold.sat)
* `import convex_real`: the exponential instance `convex_interval.exp.real lo hi`
  and the unrestricted finite bound `sum_below.exp_jensen.real n p m mean`,
  which proves `n*exp m ≤ Σ exp(p i)` from `n*m = Σ p i`, including `n = 0`.
* `import indicator`: numeric indicators of propositions over ℕ, ℤ, ℚ and ℝ,
  with proved bounds, monotonicity, complement, intersection and union laws. For
  example, `indicator.and.real p q` proves that the indicator of `p ∧ q` is the
  product of their indicators; `indicator.or_le.nat p q` gives the union bound.
* `import list_product`: product congruence, mapping and multiplicative
  invariants, plus nonnegativity, comparison, concatenation and pointwise
  multiplication over ℕ, ℤ, ℚ and ℝ. `one_add_sum_list_le_prod_list` proves
  `1 + Σ f(x) ≤ Π (1 + f(x))` from nonnegative summands; its `.nat` variant
  needs no sign premise. Signed product comparison needs nonnegative lower
  factors, and `prod_list_one_le` needs factors at least one. Empty products
  are one, and repeated members contribute repeatedly.
* `import real`: `is_sup` with `sup_exists`, `sqrt exp log sin cos pi` with their
  basic laws, `tends_to converges continuous_at continuous summable bounded_seq
  monotone_seq` (ε–δ definitions). Satori proves bounded monotone convergence
  from the least-upper-bound axiom `sup_exists`.
* `import limits` adds proofs for real sequence limits. Bare `auto` proves
  constant limits and translates a known limit from `a n → A` to `a n - c → A - c`.
  With `tends_to.of_tail_map`, it can also transfer a limit to `a (2*n+1)`
  or to a sequence `b` satisfying `∀ n, k ≤ n → b n = a (f n)` when it can
  prove `n ≤ f n` on that tail. Either orientation of the equality works.
  Use `tends_to.of_error_le` when the new absolute error is bounded by a known
  one, or `tends_to.of_eventual_error_le` when the bound begins at index `k`.
  [Examples](spec/limits.sat) include a sequence with an arbitrary first term.
* `import supremum` gives bounds and strict approximations for real suprema.
  From `is_sup (set.range f) s`, bare `auto` proves `f i ≤ s`, proves
  `s ≤ b` given a pointwise upper bound, and finds a value above any `b < s`.
  [Examples](spec/supremum.sat) also cover arbitrary real sets.
* `import interval_slope` bounds the change of a real function on `[a,b]`.
  Given a derivative bounded above by `M` throughout the interval,
  `interval.increment_le_of_deriv_le` proves `f b - f a ≤ M*(b-a)`.
  Derivatives at the endpoints are taken within the interval. For a curve with
  corners, `interval.increment_le_of_partition` combines the increment bounds
  on its pieces. Bare `auto` proves the affine and square derivative rules.
  [Examples](spec/interval_slope.sat)
* `import polyline` constructs a piecewise-affine function from its knots,
  slopes and starting value. Given ordered knots, bare `auto` finds the
  increment inside a piece and recovers prescribed values at the knots from
  their successive differences. `polyline.increment_le` bounds the change
  between arbitrary covered times using only slopes on pieces whose interiors
  meet the open interval. Repeated knots contribute zero.
  [Examples](spec/polyline.sat)
* `import polyline_curve` gives one function `polyline.curve t m v` for an
  infinite sequence of ordered knots. A proof of `x ≤ t n` lets `auto`
  identify its value at `x` with the finite prefix ending at knot `n`.
  `polyline.curve_increment_le` bounds its change on any covered interval.
  [Examples](spec/polyline_curve.sat)
* `import derivative` gives the sum, product, square and constant-multiple
  rules for `has_deriv_within`, plus finite sums. The rules work on arbitrary
  subsets of the real line, including interval endpoints.
* `import darboux` defines `darboux.has_integral f a b I` on `a ≤ b` by
  lower and upper step sums. It proves uniqueness, monotonicity, agreement
  on the interval, and the integral of a constant. Bare `auto` joins adjacent
  intervals, splits a known integral at a specified point, or adds two integrands.
  [Examples](spec/darboux.sat)
* `import integral_calculus` proves that continuous real functions are Darboux
  integrable on compact intervals. `darboux.fundamental` evaluates an integral
  from a primitive and its derivative, including one-sided endpoint derivatives.
  `import exp_calculus` supplies the integrals of `exp (q*x+r)` and `x*exp (q*x)`
  for nonzero `q`, plus the boundary formula for an exponential integrating factor.
  [Examples](spec/integral_calculus.sat)
* `import interval_integral` defines the oriented value `darboux.integral a b f`.
  `darboux.integral.by_parts` integrates a product derivative with both boundary terms.
  A proof of `darboux.agrees op` transfers certified values on ordered intervals
  to another integral operator.
* `import integral_parameter` differentiates a fixed-interval integral of a
  time-dependent function. Supply continuous spatial slices and a jointly
  continuous partial time derivative on the rectangle. The proof derives the
  uniform time estimate from compactness in space and includes one-sided time
  derivatives at both endpoints. [Examples](spec/integral_parameter.sat)
* `import gronwall` bounds growth on a closed interval. Given `E′ ≤ c E` and
  `a ≤ b`, `by auto` proves `E b ≤ exp (c*(b-a))*E a`. For ordered initial
  values, two profiles stay ordered if their derivative gap is bounded by
  `c*(f-g)` wherever `g < f`. [Proofs](spec/gronwall.sat) · [Gepner barrier](examples/gepner_barrier.sat)
* `import weak_derivative` gives a Darboux formulation of integration by parts.
  `interval.weak_deriv u v a b l r` says that for every C¹ test function
  `p` with derivative `q`, ∫(vp + uq) = r·p(b) − l·p(a). The library
  derives it for C¹ fields, joins intervals with matching traces, and
  proves it for |x| with any assigned slope at the corner. [Examples](spec/weak_derivative.sat)
* `import heat_interval` proves the spatial identity ∫ u u″ + ∫ (u′)² = [u u′].
  For a classical solution of uₜ = uₓₓ it gives the time derivative of ∫ u²,
  including both boundary fluxes. With insulated ends, `auto` proves energy
  decay between the two times. For two solutions with matching endpoint fluxes,
  the squared distance contracts. With equal initial temperatures on a
  nondegenerate interval, `by auto` proves pointwise equality at any later time
  in the rectangle. [Examples](spec/heat_interval.sat)
* `import heat_source` covers the forced equation uₜ = uₓₓ + f. On a time
  interval `Icc c d` and spatial interval `Icc a b`, bare `auto` bounds
  the squared distance of two solutions from their initial distance and a
  uniform bound on the squared L² distance of their sources. The two
  solutions must have matching fluxes at each endpoint. For one insulated
  solution, `auto` proves that energy is nonincreasing when source work
  is at most the gradient energy. It can also check this pointwise, as for the damped heat
  equation uₜ = uₓₓ − u. Total heat changes by the time integral of net
  boundary flux plus source input. When the two endpoint fluxes agree, the
  source alone accounts for the change.
  [Examples](spec/heat_source.sat)
* `import interval_balance` turns a local law ρₜ = jₓ into a change in the
  spatial integral of ρ by integrating j(right) − j(left) over time.
  `import wave_interval` applies it to the classical one-dimensional wave.
  Given a solution and matching endpoint fluxes, `by auto` proves energy
  conservation. For the travelling wave v = q = t + x at unit speed, the
  same law gives an energy increase of 2 on the unit square.
  [Examples](spec/wave_interval.sat)
* `import quadrature` lets `auto` compute normalized polynomial means on
  [−1,1]. For example, `quadrature.mean (fun x => (x+k)^2) = k^2+1/3`
  takes `by auto`. With `import interval_integral`, the same method checks
  oriented integrals between symbolic endpoints. It assembles a proof from
  the constant and power integrals and checks the integrand identity by
  ring normalization. Expanded expressions have a search limit of degree 16.
  For a polynomial written as `∑ i < n, c i*x^i`, `darboux.polynomial`
  also handles symbolic `n` by induction.
  For functions specified by their quartic interpolant, `quadrature.boole`
  takes a proof that interpolation holds throughout the interval.
  [Examples](spec/quadrature.sat)
* `import heat_path` proves the energy balance for continuous-time heat flow
  on a finite spatial path. Given the node equations with insulated ends,
  `auto` proves that the sum of squared temperatures is nonincreasing.
  [Examples](spec/heat_path.sat)
* `import continuity` lets bare `auto` prove pointwise continuity of real
  expressions built with sums, products, powers, absolute values, min and max.
  `import polyline_continuity` extends this to finite polylines and to curves
  whose ordered knots cover every real time. [Examples](spec/continuity.sat)
* `import closure` extends inequalities between continuous real functions to
  points in the closure of a set. Bare `auto` passes a bound on an open
  interval to either endpoint when the interval is nonempty. For example,
  from `∀ e, 0 < e → 0 ≤ a+(z^2+e)*m` it proves `0 ≤ a+z^2*m` for any
  real slope `m`. A missing continuity hypothesis is reported at the
  endpoint. [Examples](spec/closure.sat)
* `import choice` names a classical witness as `choice P`. Given
  `∃ x, P x`, bare `auto` proves `P (choice P)` using the kernel's
  Hilbert choice rule. `choice.function` collects a witness for each input
  into a single function. [Examples](spec/choice.sat)
* `import limit_order` adds constant scaling, order and the squeeze theorem.
  From `monotone_seq a`, `∀ i, a i ≤ b i` and `tends_to b B`, bare
  `auto` derives a uniform bound at shifted indices and proves `converges a`.
  Bare `auto` scales a known limit by any real constant and proves monotonicity
  of partial sums of nonnegative terms. Use `tends_to.le` to pass an inequality
  to the limit and `tends_to.squeeze` when the two bounding sequences have the
  same limit. Bare `auto` can use a bound that holds for all `n ≥ k`
  through `tends_to.le_of_eventual_le` and `tends_to.squeeze_eventually`.
  An everywhere bound supplies cutoff zero. From `monotone_seq a` and
  `tends_to a L`, it specializes monotonicity at `i` to prove `a i ≤ L`.
  [Examples](spec/limit_order.sat) include weighted bounds and partial sums.
* `import limit_support` adds rules for reversing a finite sum, dropping
  a zero tail, shifting a convergent sequence and transferring a limit
  across eventual equality. Given `off : ∀ i, m ≤ i → f i = 0`, `auto`
  proves `tends_to (partial_sum f) (∑ j < m, f j)`.
  [Examples](spec/limit_support.sat) include a shifted partial sum.
* `import finite_bounds` gives a uniform strict lower margin on finite intervals.
  An eventual bound above the same floor extends the margin to the whole sequence
  from the starting index. [Examples](spec/finite_bounds.sat)
* `import series` adds the comparison test for real series. From
  `0 ≤ a i` and `a i ≤ b i` for every index, and `summable b`, bare `auto`
  proves `summable a`. An upper bound on every partial sum also suffices for
  a series with nonnegative terms. [Examples](spec/series.sat)
* `import formal_series` defines real Cauchy products. For example,
  `+ swap (a b : ℕ → ℝ) (n : ℕ) : fps.mul a b n = fps.mul b a n := by auto`.
  Search checks the reflected index within the sum and can use local
  vanishing ranges to isolate the leading term. `import packing_series`
  computes the initial cancellations of the two Eisenstein numerators.
* `import packing_modular` supplies the polynomial transformation laws.
  `import packing_fourier` proves theta inversion on the positive imaginary
  axis and Gaussian product limits. `import packing_inversion` proves all
  three fourth-power inversion laws in the complex upper half-plane and
  their action on the two numerators. In applying a theorem with dimension
  `2*n`, a literal dimension such as 24 can now determine `n` by exact
  division. The kernel checks the resulting substitution.
* `import sphere_packing` adds the periodic density argument under explicit
  Poisson and approximation hypotheses. `import sphere_packing_exp` adds
  exponential bounds and conditional reductions in dimensions 8 and 24.
  [Proof coverage and exact certificate replay](SPHERE_PACKING.md)
* `import graph`: graphs as adjacency predicates on `0..n-1`; `simple
  edge_list_adj proper_coloring colorable color_assignment clique independent
  degree regular consecutive distinct_list hamiltonian_cycle`.
  `color_assignment` is the sat-friendly colouring form, e.g.
  `+ k4 (x : ℕ → ℕ → Prop) : ¬ color_assignment 4 3 k4 x := by intro h; sat`.
* `import laplacian` gives the unnormalized graph Laplacian. `laplacian ns u v`
  sums `u v - u w` over neighbors `w` in `ns`. For rational or real values,
  `auto` proves nonnegativity at a local maximum. If the Laplacian there is
  zero, `auto` also proves that any neighbor has the same value. If a harmonic
  function attains a global maximum at a vertex, it takes that value at every
  vertex reachable from it. Use `auto [laplacian.strong_max.real]` (or `.rat`).
  A finite walk supplies reachability via `reachable.of_walk`.
  See the [three-vertex path and harmonic maximum examples](spec/laplacian.sat).
* Recursive numeric list identities also work with `auto`: Satori checks the
  empty list and one cons step. Definitions may combine several list totals;
  supply auxiliary identities with `auto [lemma]` when needed. This pattern
  is available in the default prelude.
  See [compact_list_identities.sat](examples/compact_list_identities.sat).
  Small list bounds also use `auto`, including memberwise assumptions,
  recursive nonnegativity conditions, and conditional summands. Both the
  empty case and the step must follow from the supplied assumptions.
  See [compact_list_bounds.sat](examples/compact_list_bounds.sat).
  `simp` splits `∀ y ∈ x :: xs, P y` into the head fact and tail condition.
* Traversal invariants also use `auto`, including several properties preserved
  together. For `list.foldl` and `list.foldr`, the step may depend on membership
  in the traversed list. Satori also checks recursive traversals with a changing
  final state argument, generalizing that state in the induction hypothesis.
  Use `auto [step_inv]` to supply a previously proved preservation rule; the
  initial state must still satisfy the invariant. These patterns are included
  in the default prelude.
  See [compact_fold_invariants.sat](examples/compact_fold_invariants.sat).
  Relations between traversals and formulas also use `auto`, including several
  coordinate equalities together and a state that changes on recursive calls.
  Use `auto [step_act]` when the relation needs a local calculation. Equality
  directions may differ between coordinates, and guards on step facts remain
  proof obligations.
  See [compact_list_relations.sat](examples/compact_list_relations.sat).
* `auto` also checks small enumerations, combining constructor cases with
  algebra and local bounds. It can handle two variables with up to four cases
  each, including conditions that exclude some cases. Every remaining case
  must still be proved.
  See [compact_finite_cases.sat](examples/compact_finite_cases.sat).
  These cases also work inside list identities, including numeric observations
  of structured recursive results. Supply an algebraic rule when needed, as in
  `auto [det_mul]` for a determinant of a matrix product.
  See [compact_enum_lists.sat](examples/compact_enum_lists.sat).
* Small arithmetic goals can use local definitions directly. `auto` also opens
  definitions in hypotheses and supplied facts, so a bound on a named quantity
  need not start with an `unfold` or `simp` step. Conditions on supplied rules
  still have to follow from the assumptions.
  See [compact_defined_arithmetic.sat](examples/compact_defined_arithmetic.sat).
* `import power`: `auto` recognizes `a^(m+n) = a^m*a^n`,
  `a^(m*n) = (a^m)^n`, and `(a*b)^n = a^n*b^n` in either direction,
  over ℕ, ℤ, ℚ, and ℝ. Also included by `arith`.
  See [compact_power_identities.sat](examples/compact_power_identities.sat).
* `import arith`: the elementary library (proved lemmas with no added axioms), stated per type with suffixes
  `.nat .int .rat .real`: abs (`abs_mul`, `abs_add`, `abs_sub_le`, `abs_le`, …), min/max, products and order (`mul_le_mul`,
  `sub_nonneg`, …), powers (`pow_add`, `pow_le_pow_left`, `one_le_pow`, `lt_two_pow`, …), ℕ/ℤ division and remainder
  (`div_mod_unique`, `add_mul_mod`, `mod_two_cases`, …), min/max distance identities and non-expansive clamps, field division (`div_le_iff`, `mul_div_cancel`, …), weighted variance gaps over ℚ and ℝ, casts ℕ→ℤ→ℚ→ℝ
  (`cast_add`, `cast_le`, `int_cast_pow`, …), `fact` and `choose` (Pascal, `choose_two`, `choose_mul_fact`, `choose_symm`),
  sums (`sum_le`, `sum_telescope`, `geom_sum_mul`, `sum_congr`, `sum_below.split`,
  `sum_below.const_le`, `sum_below.le_const`, `sum_below.mono`, …), the binomial theorem (`add_pow.nat`), products
  (`prod_eq_zero_iff`), Euclid's lemma (`prime_dvd_mul`, `prime_dvd_of_dvd_pow` on ℕ and ℤ), `Int.toNat` facts
  (`nat_of_int_le`) and integer sign/parity cases with natural witnesses, Bernoulli's inequality. It costs about 1 s per theorem process to load.
  `div_le_div_iff.real a b c d hc hd` turns `a/c ≤ b/d` into
  `a*d ≤ b*c` for positive denominators `c,d`, with arbitrary signed numerators.
  `div_lt_div_iff` handles strict comparisons; both also have `.rat` variants.
* `import realx`: `real` + `arith` + exp/log/sqrt facts (`exp_le_exp`, `exp_le_inv_one_sub`, `log_le_sub_one`, `sqrt_mul`, …)
  including reciprocal-root certificates. `(one_div_sqrt_le_div_iff B m c hB hm hc).mpr h`
  proves `1/√B ≤ m/c` from `h : c*c ≤ m*m*B`, given `B > 0`, `m ≥ 0`, `c > 0`.
  `div_le_one_div_sqrt_iff` handles the opposite bound; replacing `le` with
  `lt` handles strict bounds. Use `.mp` to recover the polynomial certificate.
  The module also provides the Archimedean property of ℝ (`exists_nat_gt.real`, from `sup_exists`); Taylor-type bounds `quadratic_le_exp_of_nonneg`
  and `abs_exp_sub_one_sub_id_le`; `-x` forms `exp_neg'`, `exp_neg_mul'`.
* `import hyperbolic`: `realx` + `sinh cosh` (Mathlib's definitions) with `sinh_neg cosh_neg cosh_add sinh_add
  cosh_sq_sub_sinh_sq sinh_pos_iff sinh_ne_zero cosh_pos one_le_cosh self_lt_sinh_iff …`. A separate module, so files that
  define their own sinh / cosh can still import `realx`.
* `import poly`: Laurent polynomials as `(exponent, coefficient)` lists; `poly_at1 poly_at_neg1
  poly_d1 poly_d2 poly_d3 poly_mirror poly_neg_var poly_within`. Conditions on knot polynomials and generating
  functions then close by `decide` (e.g. the purely-cosmetic-surgery sieve in `~/math/openai/families/306-cosmetic-surgery`).
* `import fermat_descent`: arbitrary-exponent coprime power factorization (`nat.coprime_mul_eq_pow` via `padic`),
  primitive Pythagorean parameterization (`pythagorean.primitive_param`), Fermat's infinite-descent proof of
  `flt.exp_four_sq` / `flt.exp_four`, and prime exponent reduction `flt.reduce_to_three_and_primes_ge_5` (0 custom axioms).
* `import hurwitz_quaternion`: definite quaternion algebra $B_{2,\infty}$ and maximal Hurwitz order $\mathcal{O}_{\mathrm{Hur}}$
  in $\mathbb{Z}$-basis $\{\rho, i, j, k\}$, Euler norm multiplicativity, $\frac{1}{2}$-Euclidean division
  (`hurwitz.left_euclidean_div`), left-ideal principality $\#\mathrm{Cl}(\mathcal{O}_{\mathrm{Hur}}) = 1$
  (`hurwitz.left_ideal_principal`), 24-unit classification, Eichler mass $\frac{1}{12}$, and 0D cusp-form vanishing
  `hurwitz.cusp_forms_level2_zero` (0 custom axioms).
* `import eisenstein`: Eisenstein integers $\mathbb{Z}[\omega]$ with hexagonal $A_2 = \mathbb{Z}^3/\mathbb{Z}(1,1,1)$
  shell quotient (`eis.shell_A2_quotient`), $\frac{3}{4}$-Euclidean division (`eis.euclidean_div`), Bézout GCD,
  unique cube factorization (`eis.coprime_three_eq_unit_cube`), Gauss $\lambda = 1 - \omega$ infinite descent
  (`eis.gauss_lambda_descent`), `flt.exp_three`, and `flt.reduce_to_primes_ge_5` (0 custom axioms).
* `import dirichlet_five`: golden integers $\mathbb{Z}[\phi]$ ($\phi^2 - \phi - 1 = 0$), sharp $\frac{5}{16}$-Euclidean
  division (`gi5.euclidean_div`), Bézout GCD, Pell mod-5 unit fifth-power characterization (`gi5.unit_fifth_of_mod5`),
  Dirichlet–Legendre 1825 infinite descent (`dirichlet.quartic_fifth_descent`), all-case `flt.exp_five`, and all-exponent
  reduction `flt.reduce_to_primes_ge_7` (0 custom axioms).
* `import frey_elliptic`: bundled `WeierstrassCurve` invariants & coordinate-change minimality (`wc.minimal_of_semistable`),
  hexagonal $A_2$ cubic-shell resolvent bridge (`frey.shell_A2_invariants_bridge`: $N(\pi(A,B,C)) = 3c_4(E)$ and
  $2304\Delta(E) = (A^3+B^3+C^3)^2$), prime-by-prime global semistability of the Frey–Hellegouarch curve
  (`frey.globally_semistable`), mod-2 non-split tangent cone & non-split Tamagawa $p$-torsion obstructions
  (`frey.mod2_nonsplit_tangent_cone`, `frey.nonsplit_odd_or_two_kills_p`, `frey.serre_minimal_level2_valuations`),
  elementary $\le 2\ell + 1$ point-count elimination of Mazur across all of Case I and all $3 \nmid abc$ triples
  (`frey.case1_irreducible_zero_mazur`, `frey.irreducible_of_three_ndvd`, `frey.good_odd_prime_ge_2p`), norm-Euclidean
  $\mathbb{Z}[i], \mathbb{Z}[\sqrt{-2}], \mathbb{Z}[\sqrt{2}]$ and mod-2 $\mathrm{GL}_2(\mathbb{F}_2) \simeq S_3$
  non-existence unramified outside $\{2, \infty\}$ (`mod2_level2.no_s3_unramified_outside_2`), and Kummer's diagonal-shell
  Case-I congruence elimination (`kummer.shell_case1_contradiction`, 0 custom axioms).
* `import coupled_shells`: coupled three-orientation $n$-sided shell rigidity for primitive Fermat triples: automatic
  2-adic Hellegouarch–Frey normalization (`cshell.primitive_frey_normalization`: $a^p = 4u+1$, $c^p = 16v$ with $v$ even,
  $\gcd(c_4, \Delta) = 1$), coupled Case-II $p^2$-divisibility (`cshell.case2_coupled_p_sq_dvd`: $p \mid z \implies p^2 \mid z \land p^2 \mid (x+y)$
  for all odd primes $p \ge 3$), general Wendt auxiliary-prime Case-I obstruction (`cshell.wendt_aux_prime_case1`) and
  complete `0`-custom-axiom Case-I FLT across all 28 odd primes $3 \le p \le 109$ including irregular primes
  $37, 59, 67, 101, 103$ (`cshell.first_case_all_primes_le_109`), and the Cauchy–Lamé–Lebesgue degree-7 coupled Case-II
  Hensel smoothness barrier (`cshell.case2_coupled_hensel_barrier`, 0 custom axioms).
* `import kubert_torsion`: Kleinian integers $\mathbb{Z}\left[\frac{1+\sqrt{-7}}{2}\right]$ with unit group $\{\pm 1\}$
  (`klein7.units_pm1`) and constructive $\frac{11}{16}$-Euclidean division (`klein7.euclidean_div`), 2-step integer
  infinite descent on both odd/even quartic covers (`kubert.x1_14_odd_quartic_descent`, `kubert.x1_14_even_quartic_unique`),
  and complete rational-point classification of the modular curve $X_1(14)$ (`14a4`: $y^2 + xy + y = x^3 - x$,
  `kubert.x1_14_affine_points_all_cusps`), proving $Y_1(14)(\mathbb{Q}) = \emptyset$ and eliminating Mazur 1977/1978
  at $p = 7$ (0 custom axioms).
* `import shell_seven`: pure-$\mathbb{Z}$ coupled 7-sided shell proof of all-case $\mathrm{FLT}(7)$
  (`shell7.lame_to_E49_identity`, `shell7.no_Q1`, `shell7.E49_no_nonzero_rational_point`, `flt.exp_seven` via
  2-isogeny infinite descent on $\mathcal{S}_7 \cong X_0(49) = 49a1$ — zero cyclotomic fields, zero Mazur, zero
  modularity) and all-exponent reduction `flt.reduce_to_primes_ge_11`; coupled degree-3 Case I (`shell7.coupled_deg3_case1`),
  single-shell $p = 7$ Gram-eigenvalue Mordell identity (`shell7.gram_eigenvalue_mordell_identity`:
  $28 f_4^3 - p_6^2 = 27 Q_7^2$) and prime-to-7 Bézout semistability (`shell7.gram_f4_coprime_Q7_away_from_7`),
  coupled degree-11 quotient identity (`shell7.coupled_deg11_identity`), genus-1 uniqueness of $\mathcal{S}_p = F_p / S_3$
  at $p = 7$ (`shell7.genus_Sp_eq_one_iff_seven`), and lower-stratum power deficit law (`shell7.lower_power_deficit`,
  0 custom axioms).
* `import shell_thirteen`: nearby shell roads (31 theorems, 0 custom axioms): universal all-$a$ cyclic-shell identity
  (`shell13.cyclic_shell_identity`: $u^a v + v^a w + w^a u = (xyz)^a (x^{a^2-a+1} + y^{a^2-a+1} + z^{a^2-a+1})$)
  unifying $H_3 / A_3 \cong X_0(49)$ ($p = 7$) and $Q_{13} = H_4 / A_3$ ($p = 13$); complete zero-cyclotomic reduction
  of all-case $\mathrm{FLT}(13)$ to affine $s \ne 0$ points on the minimal genus-2 curve $Q_{13}$ ($\Delta_{\min} = 13^3$,
  `shell13.flt13_implies_Q13_nonzero_s`, including all three degenerate edge cases `no_e1_zero`, `no_s_eq_one`,
  `no_s_eq_zero`, plus `Q13_no_rational_weierstrass_root` and `Q13_mod2_only_even_or_infty`); closed-form rational
  Gram Frey curve $E^+_{R,L}$ and $D = -4$ twist (`shell13.gram_curve_p7_invariants`,
  `shell13.gram_curve_p7_semistable_away_14`); and exact Frey split-reduction $c_6$ character congruences plus
  Zero-Mazur mod-8 irreducibility (`shell13.frey_split_char_mod_odd_prime`, `shell13.frey_pm3_mod8_forces_u_odd`,
  `shell13.split_at_2_forces_odd_pm1_mod8`).
  [Spec](spec/flt_prelude_spec.sat) · [Shorter FLT Route](examples/flt_shorter_route.sat)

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
a freshly built binary.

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

# What Satori inferred and what the benchmark supplied

The [discovery runner](run.rb) gives the solver the statements, their
imports and the local hypotheses. It never adds an earlier solution as
a premise. The [Weierstrass library](../../prelude/weierstrass.sat)
contains the general invariant formulas. The curve search runs without
importing the Frey curve definition or the conditional reduction.

## From an observable to an object

[AuxiliaryObjects](../../lib/discovery/auxiliary.w) reads checked simplification
rules of the form `obs (build u v w) = P(u,v,w)`. It matches a goal
`obs E = D` and tries to construct E. The same algorithm handles two
parameters. In the [focused spec](../../spec/auxiliary_spec.w) the
observable is the squared norm of a pair, defined only for that test.

1. Normalize D. A local sum equation can eliminate one coordinate after
   distributing powers of products. Treat the two remaining inputs as
   independent variables.
2. Infer positive weights for the model parameters by requiring each
   term of P to have the same weighted degree as D.
3. Try zero, signed monomials and sums or differences of two monomials
   for each parameter. Cache their evaluations. Test the axes first,
   then points with both coordinates nonzero. A homogeneous polynomial
   of degree d in two inputs is determined by d+1 distinct projective
   samples. For an unknown integer scale use the ratio at the first
   nonzero target value and require consistent ratios everywhere.
4. Offer each surviving constructor to DETOUR. Its expression costs
   and the costs of the outstanding proof obligations affect which
   witness wins. An equality premise can also seed a search for
   intermediate objects. When a rule offers several observables,
   search starts with the one that returns the fewest nonempty choices.

The current limits are integral coefficients, degree at most eight,
weights one through four, two or three constructor arguments, 18,000
tuples and eight offers per fit. The polynomial search is incomplete.
Sampling and rule matching are untrusted. The emitted proof checks the
whole equation.

## Inventing a bridge

[Bridge search](../../lib/discovery/discovery_bridges.w) works from local facts and
universally quantified implications. For example, start with P(a) and
rules sending P(x) to Q(f(x)), Q(y) to R(g(y)) and R(z) to S(h(z)).
A final implication S(t) → done leaves t unconstrained by the goal.
Forward matching proposes h(g(f(a))). The printed script applies the
last rule to that argument and works backward through the three maps.

When the requested object is a function, search opens its binders in a
private context, uses its input conditions to generate terms, and closes
the result over those arguments. One [example](bridges.sat) synthesizes
`fun a => fun b => project (join a b)` from two independent predicates.
For a partially specified equation, [discovery](../../lib/discovery/discovery.w)
can instead fit the known side to a library identity, then match its
instantiated opposite side against the missing operation. The proposed
operation may refer only to variables already in scope at the existential.

The index holds up to 64 candidate propositions across six rounds of
up to 24 rules. Rules have at most three quantified parameters and six
guards. Joining guards shares parameter assignments. Search can propose
a term as soon as every parameter has a value. It still has to prove
every guard by ordinary tactics. The index never adds a theorem to the
session. The negative cases include a cycle with no seed, predicates
on different inputs and a missing condition on a proposed map.

## Discovering a symmetry

[Symmetry search](../../lib/discovery/symmetry.w) tries invertible rational linear
maps on two or three coordinates over ℚ or ℝ, followed by affine maps.
Each output component is one row with unknown coefficients. For every
universal equation it expands the polynomial difference and groups
terms by the monomial in the inputs. The coefficient of each such
monomial must vanish. This turns all invariants, composition laws and
point constraints into one system on the matrix entries.

Search uses exact elimination for linear constraints and rational roots
of single-variable quadratics. For remaining free entries it tries
0, ±1, ±2 and ±1/2 under a 512-branch budget. It discards the identity
and singular maps and offers up to four candidates for proof. Invertibility
is a search filter. Only properties in the input statement are certified
by its proof.

The [six problems](symmetry.sat) ask for a quarter turn, a shear, a
boost preserving a split quadratic form, a rotation about (3,−2), a
vector field tangent to 4x²+9y² and a cyclic permutation. For instance,
the boost must preserve both x²−y² and oriented area and send (1,0) to
(5/4,3/4). Elimination determines the other column (3/4,5/4). The runner
checks every component against a separate formula. The tangent field
problem supplies the derivative constraint. It does not derive a flow.

## Frey–Hellegouarch experiments

The [six curve problems](curves.sat) start with the general equation

    y² = x³ + u x² + v x + w
    Δ  = 16 (u²v² − 4v³ − 4u³w − 27w² + 18uvw).

The target 16(AB(A+B))² has degree six. Search finds weights (1,2,3).
Both signs of A−B can work for u. In particular, the prescribed c₆
selects u = B−A, v = −AB, w = 0. The runner separately expands the
actual returned coefficients and checks the cubic against x(x−A)(x+B).
The root at zero and the other two roots were all absent from the input.

With only aᵖ+bᵖ=cᵖ and a request for Δ = k((abc)ᵖ)² for positive integral
k, discovery finds k = 16. The nonsingularity test separately assumes
positive a, b and c and proves Δ ≠ 0. The change-of-variables test checks
the equation under X = 4x and Y = 8y+4x. The signed triple in the
[normalized prelude](../../prelude/frey_elliptic.sat) uses A+B+C = 0,
A = 4u+1 and C = 16v. Its raw cubic is X(X+A)(X−C).

### The modular argument

The [transport experiments](transport.sat) start from an action and a
coordinate isomorphism. Given an intertwining equation, search uses a
left inverse to construct ρ(s)(v) = encode(act(s,decode(v))). It checks
the identity, inverse and composition laws, and in a separate test
additivity and scalar compatibility, under the corresponding input laws.
The types and maps are abstract. Constructing the torsion points E[p],
their basis and the absolute Galois action is still open here.

The last problem asks for a contradiction. Its hypotheses describe
how local arithmetic would certify semistability and the conditions
for lowering, how modularity supplies the torsion representation at
the original level, and how irreducibility and lowering yield an
occurrence at level two. The solver constructs the curve inside the
argument to the empty-space rule and finds the intervening applications.
Deleting any of the six mathematical implications or the power-sum
equation leaves the goal open. This is a conditional proof. In
particular, the names of the local hypotheses do not certify their
mathematical content.

A separate, written [reduction](../../prelude/frey_reduction.sat) proves
the factor of 4096 between the two discriminants and invokes the existing
coprimality and valuation theorems. It exposes the remaining inputs as
hypotheses. The local Galois consequences of the valuations, Mazur's
irreducibility input, modularity, the representation attached to a form,
level lowering and the dimension-zero result have no proof in that file.
Run the additional audit from the repository root with the release binary.

```sh
printf 'import frey_reduction\n#axioms frey.conditional_reduction\n' > /tmp/reduction.sat
/tmp/satori --audit --no-cache /tmp/reduction.sat
```

For the mathematical argument see [Ribet's review](https://math.berkeley.edu/~ribet/cms.pdf)
and [Wiles's semistable modularity theorem](https://annals.math.princeton.edu/1995/141-3/p01).

## Physics

### Single-minus gravity

For an ordered decay region with one outgoing outlier, the stripped
single-minus graviton amplitude has a product formula with
Sᵢ = Σ_{i<j<n} [ji]. [Guevara et al., equations 23–26](https://arxiv.org/pdf/2603.04330#page=4)
The [physics statements](physics.sat) give expanded polynomials with
the brackets treated as independent scalars, plus the number of desired
factors. Variables are ordered by i, then j. For example the five-point
inputs a,b,c,d,e,r stand for [21],[31],[41],[32],[42],[43].

[SeparatedProduct](../../lib/discovery/separated_product.w) infers which variables
belong together from which ones occur in the same monomial. It recovers
the coefficients by changing one variable of a seed monomial at a time.
It tries cyclic permutations for side conditions that label the factors.
The current grammar accepts up to ten variables and five factors with
disjoint supports. Kernel replay checks the product, including the terms
the reconstruction never used. The runner independently checks each of
the nine recovered soft factors at four, five and six points.

### Exchanging adjacent legs

Write [p,q] for the two-dimensional determinant. In the product formula,
let r be the sum of the later momenta, with p and q inserted in either
order. Earlier legs see the same total r+p+q. The difference of the two
local products admits a factor independent of r. The statement supplies
the merged factor [r,p+q] and asks for the unknown K in

    [r,p][r+p,q] − [r,q][r+q,p] = K(p,q) [r,p+q].

[Polynomial division](../../lib/discovery/coordinates.w) infers K(p,q) = [p,q].
The runner checks a separate three-input identity on the returned K,

    K(p,q) K(p+q,s) + K(q,s) K(q+s,p) + K(s,p) K(s+p,q) = 0.

The four-coordinate problem uses the sum of two planar determinants.
It asks for K on eight inputs while quantifying over four additional
spectator coordinates. Single-divisor reductions allow up to 16 input
coordinates and eight arguments of the unknown function. The multi-rule
basis limit stays at eight coordinates. The runner checks the recovered
formula and Jacobi identity in each dimension.

The [ordered exchange library](../../prelude/ordered_exchange.sat)
defines W([],r) = f(r) and W(p :: ps,r) = [r,p] W(ps,r+p), reading
from the accumulated end of the product. With ordinary addition on
momenta this orders insertions from later legs to earlier ones. The
terminal function f is arbitrary. A hand-written induction lifts any
pointwise relation of this form through a common prefix. Additivity
in one argument and skew symmetry give both the exchange and Jacobi
identities for any associative commutative addition satisfying those
laws. In particular, for arbitrary lists U and V,

    W(U ++ [p,q] ++ V,r) − W(U ++ [q,p] ++ V,r)
      = K(p,q) W(U ++ [p+q] ++ V,r).

Here square brackets inside concatenation denote lists. An independent
induction transports W through additive bracket-preserving maps, with
the terminal function composed with the same map. The [list problems](exchange.sat)
ask for the planar specializations. In the last problem the coefficient
is absent. Matching the generic law recovers `mom.det`, then DETOUR
discharges the addition and bracket laws. The polynomial problems have
no access to the generic law and recover their coefficients by division.

These comparisons concern polynomial continuations of the ordered
formula. They do not derive the support of the amplitude, prove a
general wall-crossing law, or establish a new physical result. For the
distinction between kinematic and index wall crossing see
[Single-Minus Graviton Amplitudes from Matrix Theory, §6](https://arxiv.org/pdf/2608.25239#page=20).

### Discovery from a polynomial

The [polynomial inputs](raw_exchange.sat) have no imports, theorem
statements or hints. Each definition has three ordered blocks of real
coordinates, r, p and q. The search has a specific model for an exchange.
Inserting p multiplies the running product by an unknown alternating
bilinear form B(r,p) and updates the state to r + d p. The input is the
difference E of the weights of the paths p,q and q,p. The [implementation](../../lib/discovery/exchange_discovery.w)
searches over exact rational coefficients, two to four coordinates per
block and nonzero forms. It limits the normalized input to 288 monomials
and bounds expansion before normalization.

**Identifiability.** Replacing B by c B and d by d/c² gives the same E
for nonzero c. In particular E cannot choose an orientation. The command
normalizes the leading entry of B to +1 in coordinate order. It reports
the resulting d in the state update and proves the relation K = d B.
In the separate [existential problems](brackets.sat), `prove` can use
a supplied point value to pick an orientation or a rational square root
of the scale. Each alternative goes through DETOUR.

**Reconstruction.** At r = p the input must reduce to d B(p,q)². The
leading coefficient determines d in this normalization. Starting from
the leading monomial, search divides the leading residual by twice the
leading term of the partial root and subtracts the change of its square.
Every term has to pair one coordinate of p with one of q. It checks
alternation and compares the two reconstructed paths against every
coefficient of E. The [diagonal-only control](bad_exchange.sat) adds
a term that vanishes at r = p and fails the last test.

**Relations.** Exact column elimination tracks the dependency among
polynomials, with a column for every candidate term. Several searches
reuse that operation.

- Infer a merge M = a p + b q from the final states of both paths. All
  components must agree so the same continuation can follow either path.
- Fit the difference of the path weights to K(p,q) B(r,M). Every pᵢqⱼ
  gets an independent coefficient in K. This establishes a relation
  whose coefficient stays fixed as the initial state changes.
- Form the three pairings K(p,q) K(M(p,q),s), K(p,s) K(M(p,s),q)
  and K(q,s) K(M(q,s),p). Their dependency gives signs (+,−,+) in
  that order. Skew symmetry converts this to cyclic Jacobi.
- Search for a family of transformations T(x) = x + t L(x,u) u. Solve
  the first variation of B(T(x),T(y)) for the full matrix of L. The
  printed proofs verify preservation for every t and direction u, the
  inverse at −t, preservation of E, and covariance of the ordered word.
  A separate lemma proves L(T(x),u) = L(x,u) so the inverse proof
  can use the same scalar twice without expanding a nested polynomial.
  This searches one family of transformations. It does not classify
  the entire symmetry group.

**Induction.** The generated word uses the reconstructed multiplier
and state update. Agreement of terminal states leaves one arbitrary
suffix value. Search first attempts prefix induction at fixed r. The
step needs the hypothesis at r + d a after prepending a. Generalizing
over r allows the rewriter to infer this argument from the recursive
call. The emitted theorem covers every prefix, suffix, starting state
and terminal function. The candidate families and proof strategies are
programmed into the solver. The coefficients, signs, and successful
generalization come from the search.

The certificate imports only `list`. It includes the original definitions
and ordinary proofs that a checker without the new search command can
replay. This is a bounded algebraic experiment on the ordered product.
It makes no claim about additional kinematic regions or new amplitudes.

### Correlated-disorder Ising model

For t = tanh βₚ, the two normalized local bond sums are supplied in
expanded form. Satori infers the exponent two and the map f(t) = t².
The reduction of the entire lattice model to those local weights is
outside the benchmark. [Nishimori, equations 4–6](https://arxiv.org/pdf/2602.22657#page=2)

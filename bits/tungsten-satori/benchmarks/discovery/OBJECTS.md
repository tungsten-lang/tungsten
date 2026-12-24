# What Satori inferred and what the benchmark supplied

The [discovery runner](run.rb) gives the solver the statements, their
imports and the local hypotheses. It never adds an earlier solution as
a premise. The [Weierstrass library](../../prelude/weierstrass.sat)
contains the general invariant formulas. The curve search runs without
importing the Frey curve definition or the conditional reduction.

## From an observable to an object

[AuxiliaryObjects](../../lib/auxiliary.w) reads checked simplification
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
   witness wins. For a contradiction, the solver can instead use an
   equality premise to propose the object, instantiate another local
   rule at that object, and match its conclusion against the missing
   argument of a refutation. Each application produces ordinary proof
   obligations. Only reconstructed proofs earn credit.

The current limits are integral coefficients, degree at most eight,
weights one through four, two or three constructor arguments, 18,000
tuples and eight offers per fit. The polynomial search is incomplete.
Sampling and rule matching are untrusted. The emitted proof checks the
whole equation.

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

[SeparatedProduct](../../lib/separated_product.w) infers which variables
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

[Polynomial division](../../lib/coordinates.w) infers K(p,q) = [p,q].
The runner checks a separate three-input identity on the returned K,

    K(p,q) K(p+q,s) + K(q,s) K(q+s,p) + K(s,p) K(s+p,q) = 0.

This is the Jacobi identity for the familiar determinant bracket.
These comparisons concern polynomial continuations of the ordered
formula. They do not derive the support of the amplitude, prove a
general wall-crossing law, or establish a new physical result. For the
distinction between kinematic and index wall crossing see
[Single-Minus Graviton Amplitudes from Matrix Theory, §6](https://arxiv.org/pdf/2608.25239#page=20).

### Correlated-disorder Ising model

For t = tanh βₚ, the two normalized local bond sums are supplied in
expanded form. Satori infers the exponent two and the map f(t) = t².
The reduction of the entire lattice model to those local weights is
outside the benchmark. [Nishimori, equations 4–6](https://arxiv.org/pdf/2602.22657#page=2)

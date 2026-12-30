# Discovering multiplication and proving bounds

`discover-algebra` takes the [same kind of scalar input](INVARIANTS.md)
as `discover-invariant` and requires a homogeneous linear chart. Run
these commands from the repository root with a release build.

```sh
D=bits/tungsten-satori/benchmarks/discovery
/tmp/satori discover-algebra "$D/algebras.sat" > /tmp/algebras.sat &&
  /tmp/satori --audit --no-cache /tmp/algebras.sat
/tmp/satori prove "$D/products.sat"
```

The [six examples](algebras.sat) give only the input forms. The
[generator](../../lib/discovery/algebra_discovery.w) prints definitions and ordinary
Satori proofs. The separate [existential statements](products.sat) request
product functions directly. Their proofs contain just the witnesses and
the proof of the requested identity.

## What is minimized

Count the number of output coordinates needed to write F(x)F(y) as
a weighted sum of squares of bilinear forms in x and y. The competing
forms may have arbitrary coefficients over the input field. Their
weights may be positive, negative or zero. Padding with zeros includes
all smaller widths in a single impossibility statement.

| Input | Field | Input dimension | Proved lower bound | Constructed width | Dimension of ambient derivations |
| --- | --- | ---: | ---: | ---: | ---: |
| `binary` | ℚ | 2 | 2 | 2 | — |
| `triple` | ℝ | 3 | 4 | 4 | 3 |
| `tilted` | ℝ | 4 | 4 | 4 | 3 |
| `oct` | ℝ | 8 | 8 | 8 | 14 |
| `shuffled` | ℚ | 8 | 8 | 8 | 14 |
| `partial` | ℚ | 5 | 5 | 8 | 14 |

The upper bound comes from `compose` in the recovered diagonal basis.
The `pair` definitions and `upper1` give a product in the original
coordinates when the chart is onto. Otherwise they retain all ambient
coordinates. A single basis product can have several terms after the
change of basis. For example, Satori derives the following for `binary`.

```text
F(x,y) = x² + 4xy + 7y²
(x,y) * (u,v) = (xu − 7yv, xv + yu + 4yv)
(0,1) * (0,1) = (−7,4)
```

The search infers the destination and coefficient of each single-axis
product in the diagonal basis by matching the norm identity. The
[benchmark](run.rb) independently checks all output polynomials using
Cayley–Dickson doubling and explicit changes of basis.

## Why fewer outputs fail

The lower bounds are separate proofs. Failure to find a multiplication
table is never used as evidence of impossibility.

* In dimension two, fix one nonisotropic input and polarize in the
  other. A single weighted square has a singular two-column Gram matrix.
  The recovered diagonal form forces its determinant to be nonzero.
* In dimensions three and four, assume three bilinear outputs. Evaluate
  the first input on two orthogonal basis vectors and the second on
  three, giving two 3×3 matrices A and B. Polarization forces AᵀWA
  and BᵀWB to be nonsingular and AᵀWB to be skew-symmetric, with W the
  unknown diagonal weights. The latter determinant vanishes. The checker
  verifies det(AᵀWA) det(BᵀWB) = det(AᵀWB)² by polynomial expansion,
  giving the contradiction. In particular `triple.lower` excludes
  every three-output bilinear product, even one unrelated to the
  constructed four-output multiplication.
* For d from five to eight, `lower` rules out d−1 weighted linear squares
  for F itself. Polarization in the recovered basis would give a
  (d−1)×d matrix A with a left inverse. The `rank` lemmas prove that
  BA = sI forces s = 0. Eliminating the first column at each possible
  pivot reduces the size by one and proves s times each pivot is zero.
  The first diagonal entry then gives s² = 0. This never divides by
  an unknown pivot.
* `noCompression` specializes a proposed product at a point of known
  nonzero norm and rescales the output weights. The resulting linear
  representation contradicts `lower`. This argument allows arbitrary
  functions of the first input as coefficients of the second input.
  In `partial` the selected point has norm two.

These proofs leave widths five through seven undecided for `partial`.
They do not address arbitrary nonlinear representations or the number
of scalar multiplications required to evaluate a product.

## Deriving the Lie bracket

For an ambient product of dimension four or eight, Satori starts with a
matrix D of entirely free entries. It evaluates D(xy) = D(x)y + xD(y)
on every pair of basis vectors and performs exact rational elimination.
Each pivot stores a linear combination of the sampled equations. Free
entries parameterize the action, and reading the same entries of the
matrix commutator gives a candidate bracket. No dimension or bracket
table is supplied to this search.

The `leibniz` theorems verify the action on arbitrary inputs.
`independent` recovers every parameter by evaluating the action on
basis vectors. Conversely `span` expresses every entry of an arbitrary
derivation through those parameters, using the recorded combinations
of product rules. The `closed`, `skew` and `jacobi` proofs check the
commutator formula, antisymmetry and Jacobi component by component.
The benchmark also checks that the action is tangent to the norm
level sets.

For the real octonions (`oct`), the 64 matrix entries yield 50 pivots
and 14 free parameters. Identifying this derivation algebra with the
compact exceptional Lie algebra 𝔤₂ uses the standard description in
[Baez, *The Octonions*, §4.1](https://math.ucr.edu/home/baez/octonions/node14.html).
The generated proofs establish the coordinate description and laws.
The identification and classification of Lie algebras are outside
the generated proof.

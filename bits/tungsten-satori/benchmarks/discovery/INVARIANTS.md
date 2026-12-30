# Discovering representations from scalar invariants

The [inputs](invariants.sat) contain only scalar polynomial definitions.
Each uses two to eight real or rational arguments of the same type. There
is no supplied transformation, multiplication, dimension of an ambient
algebra or theorem statement. Run from the repository root with a release
build of Satori.

```sh
D=bits/tungsten-satori/benchmarks/discovery
/tmp/satori discover-invariant "$D/invariants.sat" > /tmp/forms.sat &&
  /tmp/satori --audit --no-cache /tmp/forms.sat
/tmp/satori prove "$D/lifts.sat"
```

## How coordinates become reusable expressions

The `hidden` input expands a polynomial of degree eight. These are the
expressions recovered by the [search](../../lib/discovery/invariant_discovery.w).

```text
u = x
v = y - u²
w = z - v²
F(x,y,z) = w² + v² + u²
```

At each step Satori looks for a variable t for which the residual is
a t² + b t + c, with a nonzero rational constant a and b and c independent
of t. It records the coordinate t + b/(2a) and recurses on c − b²/(4a).
If no pivot is available, a cross term b x y suggests the substitution
y = v + x/b. This makes the split form 2xy accessible and also works
inside a residual after earlier steps. All variables must be recovered
and the final residual must vanish.

Reversing these steps gives a polynomial decoder. For a triangular chart
the encoder also tries writing each shift in terms of the already recovered
coordinates. It keeps a shorter expression when available. In `hidden`
the encoder for w calls the encoder for v. The checker expands those
definitions and verifies the original input and the round trip.

## How the ambient algebra grows

The starting basis contains a unit of weight 1. Each new square a t² can
use an unoccupied axis of weight b when a/b is a rational square. The
scale is recovered exactly. Otherwise the search doubles the current
basis, adjoining a generator and its products with every existing axis.
For a generator of weight d, the new weights are the old weights times d.
Unused coordinates are zero on the input image.

[DETOUR](../../lib/discovery/discovery_frontier.w) explores pivot orders. A state
contains the residual polynomial, the remaining variables, the weights
and the occupied slots. Each extra dimension costs 256, enough to
prioritize a narrower algebra over a shorter list of shift terms. For
2x² + 2xy + y², choosing x first yields weights 2 and 1/2, which together
with the unit require four slots under these rules. Choosing y first
gives (x+y)² + x² and uses just two.

## Inferring multiplication

The solver first tries the original axes when the form is diagonal with
first weight 1. If that fails, it uses the coordinate search above.
In either case the grammar in the recovered basis is eᵢ eⱼ = tᵢⱼ eₛ.
Both the destination s and its signed rational coefficient are unknown.
The row and column of the unit are fixed. For N(p) = Σ wᵢ pᵢ², comparing
the coefficient of pᵢ² qⱼ² in N(pq) = N(p)N(q) gives

```text
t[i,j]² = w[i] w[j] / w[s]
```

Mixed terms within one row or column force distinct destinations. Suppose
(i,j) and (k,l) land at s. To cancel the coefficient of pᵢ pₖ qⱼ qₗ,
(i,l) and (k,j) must land together at another destination and their
weighted coefficient product must be the negative of the first. Comparing
each row with the unit row makes its permutation an involution. The
search uses this to find l in a completed row and to prune partial rows.

For the weights 1, 2, 3, 5, 6, 10, 15, 30, the product of axes 1 and 2
lands at axis 4 (numbering from zero). The former fixed XOR rule would
choose axis 3, requiring an irrational coefficient. The independent
reference calculation in the benchmark permutes the axes explicitly.

The printed proofs include the norm identity for arbitrary ambient inputs,
the two unit laws, the product with the conjugate and preservation under
multiplication by an element of norm one. When a basis triple fails to
associate, Satori prints the exact nonzero difference for that triple
and checks the two alternative laws (pp)q = p(pq) and (pq)q = p(qq).

| Input | Dimensions | What the certificate establishes |
| --- | --- | --- |
| `oblique` | 2 → 2 | A translated coordinate and the norm p² + 7q² |
| `sphere` | 3 → 4 | A fourth product component yw − zv for inputs (x,y,z) and (u,v,w) |
| `tensor` | 4 → 4 | A product with weights 1, 2, 3, 6 |
| `mismatch` | 4 → 8 | The weights 1, 1, 1, 2 embed in a larger multiplicative form |
| `five` | 5 → 8 | An eight-dimensional product with an explicit associator of −2 |

When the chart is onto, unit-norm multiplication transports back to an
isometry of the input polynomial. In larger dimensions the projection
proof records which slots are lost on decoding. A `spill` theorem gives
concrete inputs whose product has a nonzero component in a missing slot
when such a basis pair is found. The norm composition theorem retains
the full ambient product.

## Statement search and limits

The [eight lift statements](lifts.sat) and [four larger products](products.sat)
supply an existential target for the coordinates of a product. The solver recognizes two copies of one form
on disjoint argument blocks. It tries the ambient product, or its decoded
coordinates for a full chart, and also considers the opposite order.
The complete goal, including any orientation condition, is checked again.

The search assumes rational coefficients, polynomial coordinate changes
of the specified form and signed single-axis products in the learned basis.
A file may contain up to 16 forms. The search bounds input degree at 12,
the residual at 128 terms, linear coefficients at 16 terms, pivot proposals
at 4,096, the algebra at eight dimensions and table search at 8,192 entries
visited per weight list. Substitutions have separate expansion limits.
Statement synthesis supports two to eight arguments per input block and
two, four or eight output functions. Failure gives no impossibility result.
The separate [algebra command](ALGEBRAS.md) can certify lower bounds
for several families and compute the full space of derivations.

The [benchmark](run.rb) independently constructs reference products by
Cayley–Dickson doubling, aligning the orientation of the last axis in
dimension eight. It checks every ambient product component, every
embedding coordinate and every norm. The [negative inputs](bad_invariants.sat)
cover inconsistent offsets, lost coordinates, degree and dimension
bounds, a nonpolynomial expression and unsupported signatures.

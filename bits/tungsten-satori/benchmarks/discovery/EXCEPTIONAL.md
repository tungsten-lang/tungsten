# Discovering representations, Lie brackets and gradings

Two commands reach the same tensor and bracket search.

* `discover-exceptional` starts from a [split binary norm](roots_binary.sat),
  [scaled split quaternion norm](roots_small.sat) or
  [split octonion norm](roots_split.sat). It has to build the representation
  and invent an invariant first.
* `discover-extension` takes a homogeneous quadratic or quartic on the
  representation itself. The [binary cubic discriminant](tensor_cubic.sat)
  and [six-dimensional quadratic](tensor_quad.sat) exercise different
  exchange symmetries. The input provides neither generators nor a bracket.

Each command prints a self-contained Satori proof file. The benchmark
replays it with additional [reference checks](exceptional_checks.rb).

```sh
bin/tungsten --release --no-lto -o /tmp/satori bits/tungsten-satori/bin/satori.w
D=bits/tungsten-satori/benchmarks/discovery
export SATORI_GC=1 SATORI_IN_SUBBUILD=1
/tmp/satori discover-exceptional "$D/roots_split.sat" > /tmp/graded.sat &&
  /tmp/satori --audit --no-cache /tmp/graded.sat
/tmp/satori discover-extension "$D/tensor_cubic.sat" > /tmp/g2.sat &&
  /tmp/satori --audit --no-cache /tmp/g2.sat
ruby "$D/run.rb" --tensor /tmp/satori
ruby "$D/run.rb" --exceptional /tmp/satori
```

## Discovering the two symmetries and the invariant

For the norm inputs, [DETOUR](../../lib/tensor_discovery.w) compares
self-dual sums by dimension. The available pairs are a scalar plane
(a,b) and the Jordan module with its dual (A,B), each available once.
The scalar plane alone lacks a compatible direction. On the Jordan
pair alone the [invariant grammar](../../lib/exceptional_discovery.w)
finds no qualifying invariant through degree four. The direct sum
succeeds. For example the octonion run tries dimensions 2, 54 and 56.
The trace pairing, polarized adjoint × and alternating form on each
pair supply the typed operations for this stage.

The [symmetry grammar](../../lib/construction_discovery.w) introduces
a fresh direction C of either Jordan type. For each source block it
tries all well-typed products with C and every compatible target.
A scalar multiplies C, an opposite type contracts to a scalar and a
matching type produces a polarized adjoint of the opposite type.
That gives five possible arrows per direction. Equating coefficients
in ω(Ux,y) = ω(Uy,x) solves for their possible linear combinations.

The search normalizes each kernel vector at each of its nonzero
entries and tries signed sums, modulo overall sign. A support survives
when the following homogeneous equations give a unique primitive
grading up to sign, separating the blocks with a nonzero step.

```text
d(target) − d(source) = step    for each active arrow
d(i) + d(j) = 0                 for each paired block
```

On each benchmark eight moves survive. Pairing opposite gradings gives
eight alternatives. [Weighted DETOUR](../../lib/discovery_frontier.w)
offers each pair at degrees one through four. It charges for the degree,
each arrow and each negation. For each move the solver caches the
variation of every candidate polynomial, collecting coefficients of all
state and direction monomials. A successful pair must have a common
one-dimensional nullspace with nonzero value at (1,1,0,0).

The frontier also chooses how to factor the surviving scalar terms.
Exact polynomial values merge equivalent expressions. An input or
product costs one, a trace pairing two and a polarized adjoint three.
The four degrees yield 2, 4, 8 and 14 scalar candidates. Only degree
four succeeds. All three examples settle at cost 66 with 58 label
reuses and six terms. The selected moves are

```text
U_C(a,b,A,B) = ((B,C), 0, bC, A×C)
V_C(a,b,A,B) = (0, (A,C), B×C, aC).
```

Their grading is (3,−3,−1,1). Satori checks preservation of the
alternating form and stationarity of the invariant for arbitrary
directions, plus the commutators with the grading operator with steps
+2 and −2. Separate benchmark theorems check every output coordinate
against the two formulas above.

With the scalar-unit value fixed to −2, the result agrees with

```text
Q = 8(A♯,B♯) − 8a N(A) − 8b N(B) − 2((A,B) − ab)².
```

This comparison is an extra benchmark theorem. The solver prints the
selected contraction tree and differentiates it by the product rule.
The emitted Euler and finite-difference identities check its first
variation on arbitrary vectors. The construction and conventions
are described in [Krutelevich, §§1.3 and 3.1](https://arxiv.org/pdf/math/0411104).

## Solving the stabilizer

For each matrix entry Dᵢⱼ, its column in the linear system is the
polynomial xⱼ ∂ᵢQ. Equating monomial coefficients imposes dQ(x)[Dx] = 0.
No symplectic equation or expected dimension enters this elimination.
Satori checks the alternating pairing afterwards. For the three inputs
the calculation gives the following results.

| Jordan dimension | Module dimension | Quartic monomials | Matrix entries | Rank | Free entries | Roots | Diagram |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 9 | 20 | 85 | 400 | 365 | 35 | 30 | A₅ |
| 15 | 32 | 256 | 1,024 | 958 | 66 | 60 | D₆ |
| 27 | 56 | 1,036 | 3,136 | 3,003 | 133 | 126 | E₇ |

The proof checks stationarity, the infinitesimal symplectic identity,
independence by projection onto free entries, simple coroot brackets,
diagonal action, root eigenvalues and reflection identities.
The dimension upper bound comes from finite elimination. Ruby recomputes
the rank independently with a different pivot order, constructing the
quartic from the determinant and the trace pairing at the unit. Neither
rank computation is a kernel proof of the upper bound.

## Decomposing the tensor square

The [tensor solver](../../lib/tensor_discovery.w) starts from the action
matrices on V. It groups the ordered tensors eᵢ ⊗ eⱼ by the sum of
their torus weights. In each dominant weight space it solves the joint
kernel of all simple raising operators. Each seed is tested under
exchange of the tensor factors. Repeated lowering generates its
summand. Exact row reduction within each weight space tracks independence
and requires the combined rank to be dim(V)².

| Stabilizer | V | Symmetric square | Exterior square |
| --- | ---: | --- | --- |
| A₁ | 4 | 3 + 7 | 1 + 5 |
| A₃ | 6 | 1 + 20 | 15 |
| A₅ | 20 | 35 + 175 | 1 + 189 |
| D₆ | 32 | 66 + 462 | 1 + 495 |
| E₇ | 56 | 133 + 1,463 | 1 + 1,539 |

A highest weight matching the scalar, original or adjoint representation
supplies a possible projection. The solver lowers the seed and its
image together. When two paths produce a dependence, the images must
obey it too. Reducing the full basis to the identity leaves the map
on every input pair. The solver then checks equivariance under every
simple raising and lowering operator and verifies exchange parity.
One trace evaluation fixes the scale of the recovered adjoint map.

Satori proves the transpose action by contraction. It treats each
seed as a bilinear polynomial on the dual and proves a nonzero
coordinate, exchange sign, annihilation by all raising generators and
the claimed torus weight. Ruby uses the coroots and Weyl's dimension
formula to recompute every summand dimension and check both totals.
The dimension argument and exhaustive projection checks run outside
the kernel.

## Discovering the bracket grammar

The extension contains the old Lie algebra 𝔤, copies of V indexed
by a multiplicity space W, and an auxiliary algebra acting on W. The
search assumes a parity grading, so the bracket of two copies can
land in 𝔤 or the auxiliary algebra. A symmetric projection needs
alternating coefficients on copy indices. An alternating projection
needs symmetric coefficients. A term is available only if its
projection exists and the index symmetries allow a nonzero coefficient.

For A₃ the alternating projection to the adjoint gives a bracket on
a single copy. The symmetric scalar projection would need two distinct
copies. DETOUR closes the one-copy route with one unknown, no extra
generators and a 21-dimensional Lie algebra of type B₃.

For the other four inputs the adjoint projection M is symmetric and
the scalar projection ω alternating. Here the selected rules give

```text
[x_a,y_b] = C_ab M(x,y) + ω(x,y) R_ab
```

C is skew and R is symmetric in a,b. Each R_ab is an endomorphism
of W. DETOUR tries one to four copies and charges one per copy and
one per unknown. It groups the entries of R by the equality pattern
of (a,b,output,input), up to simultaneous renaming and exchange of
a,b. For up to six patterns it enumerates subsets. Zero, diagonal and
full supports remain available independently. Coefficients within one
pattern need not be equal.

All four choose two patterns. In `0001` the two input copies and the
output row coincide, with a different column. In `0100` the two inputs
differ and the matrix is diagonal on either input. This leaves four
R entries and one C coefficient, down from thirteen unknowns in the
unrestricted two-copy fit. The winning cost falls from 15 to 7.

The solver expands the cyclic sum of

```text
[[x_a,y_b],z_c] = C_ab M(x,y)z ⊗ e_c + ω(x,y) z ⊗ R_ab e_c
```

on paired x,y with z=x and with an orthogonal third input. These
probes are shared between routes. A candidate needs a unique solution
up to scale with nondegenerate C. The span of R gives H = diag(1,−1),
E = e₁₂ and F = e₂₁. The solver checks closure under commutators,
then Jacobi on all increasing triples. The emitted proofs establish
Jacobi coordinate by coordinate for arbitrary vectors. For the norm
cases the benchmark independently checks R₁₁ = 2k E, R₁₂ = −k H and
R₂₂ = −2k F by restricting the bracket to pure module inputs.

## Recovering gradings from structure constants

For each nonzero coefficient of basis element k in [i,j], impose
dᵢ + dⱼ = dₖ. The kernel gives the space of diagonal derivations.
For the two-copy extensions, setting all degrees of 𝔤 to zero leaves
one primitive grading up to sign. The five pieces and their sizes follow
from the resulting vector. In the B₃ example the integer kernel gives
no relative grading. Solving the incidence system modulo two produces
the split 15 + 6. The proof checks the corresponding involution.
For each simple root the solver also finds a grading with that root
in degree one and every other simple root in degree zero. Multiplying
the resulting degree coordinates by the Cartan matrix recovers every
root's coroot evaluations. Ruby checks this independently, including
the zero weights. For E₆, E₇ and E₈ the 6, 7 and 8 fundamental
gradings have respective maximum depths 3, 4 and 6.

| Starting algebra | Graded dimensions | k | Dimension | Basis triples | Rank | Roots | Diagram |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| A₅ | 1, 20, 36, 20, 1 | −1/12 | 78 | 76,076 | 6 | 72 | E₆ |
| D₆ | 1, 32, 67, 32, 1 | −1/16 | 133 | 383,306 | 7 | 126 | E₇ |
| E₇ | 1, 56, 134, 56, 1 | −1/24 | 248 | 2,511,496 | 8 | 240 | E₈ |

The [small engine spec](../../spec/exceptional_discovery_spec.w)
uses the real symmetric 3×3 product. It recovers C₃ and F₄, rescales
the scalar pairing, reverses the basis and checks rejection of cheaper
construction families and of a changed bracket that still respects the
grading and alternation.

The benchmark replays three theorems on the binary fixture twice.
Changing a contraction coefficient breaks stationarity, changing a
degree breaks homogeneity, and doubling the coefficient of [E,F]
breaks Jacobi. Each unmodified theorem must pass and each mutation
must yield a polynomial mismatch.

## Focused release checks

| Input | Generation and checking | Fresh audit | Generated proofs | Reference checks |
| --- | ---: | ---: | ---: | ---: |
| Binary cubic discriminant | 0.229 s | 0.216 s | 138 | 36 |
| Split quadratic | 0.211 s | 0.348 s | 274 | 57 |
| Split binary | 4.345 s | 5.156 s | 1,322 | 259 |
| Split quaternion | 17.934 s | 22.749 s | 2,490 | 442 |
| Split octonion | 110.587 s | 126.772 s | 5,095 | 831 |

These single measurements on a shared Mac cover 9,319 generated
theorems and 1,625 reference checks across two runs. The three norm
cases were measured in a full run using unrestricted matrix supports.
The sparse search gave byte-identical definitions and proofs for all
three after removing report comments. The two direct cases were
measured in a subsequent `--tensor` run with the sparse grammar and a
finite-difference check of the derivative against each source polynomial.
Four direct inputs and five norm inputs outside the search bounds
must be rejected.

## Audit boundaries

* The printed functions use slots 1 through the reported dimension.
  The kernel checks skew symmetry, relative homogeneity, Jacobi, simple
  coroot brackets and the action of the diagonal subalgebra.
  The benchmark checks the restriction to the original stabilizer on
  each copy of V and compares every reported root to its weight function.
* The root finder computes Cartan integers from opposite brackets.
  It traces the chain or the three arms of the tree before assigning
  a label. Ruby checks the canonical Cartan matrix, the reflection
  permutations and either the Weyl group order or the root orbit.
  The identification with the named split
  Lie algebras uses the usual classification outside the kernel.
* The `ring [definitions]` tactic substitutes the named constants at
  their original occurrences in a single proof-producing traversal.
  It retains the kernel conversion through beta and eta normalization,
  then uses the existing polynomial checker. Selecting the inner bracket
  coordinates with `simp only` first avoids repeated simplification of
  partially applied coordinate polynomials. No new trusted rules or
  increases to the simplifier step limit are needed.
* The direct input path accepts two to eight scalar arguments over ℚ
  or ℝ. The solver needs a split diagonal torus in the given basis
  and a multiplicity-free tensor square. Repeated highest weights,
  general basis changes and odd-output brackets are outside this search.
* The search is bounded by its typed operators, coefficient choices,
  matrix supports and probe equations. An underdetermined probe can
  discard a valid extension. Failure gives no impossibility theorem.
  The command does not classify real forms or construct global groups.

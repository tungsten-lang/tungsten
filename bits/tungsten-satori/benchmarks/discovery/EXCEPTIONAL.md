# Discovering representations, Lie brackets and gradings

Two commands reach the same tensor and bracket search.

* `discover-exceptional` starts from a [split binary norm](roots_binary.sat),
  [scaled split quaternion norm](roots_small.sat) or
  [split octonion norm](roots_split.sat). It has to build the representation
  and invent an invariant first.
* `discover-extension` takes a homogeneous polynomial of degree two,
  three or four on the representation itself. The search starts with
  the polynomial alone. It must find coordinates, generators and a bracket.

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
/tmp/satori discover-extension "$D/tensor_adjoint.sat" > /tmp/a2.sat &&
  /tmp/satori --audit --no-cache /tmp/a2.sat
/tmp/satori discover-extension "$D/tensor_sextic.sat" > /tmp/b2.sat &&
  /tmp/satori --audit --no-cache /tmp/b2.sat
/tmp/satori discover-extension "$D/tensor_hiddenpair.sat" > /tmp/combined.sat &&
  /tmp/satori --audit --no-cache /tmp/combined.sat
/tmp/satori discover-extension --height 5 "$D/tensor_height5.sat" > /tmp/split.sat &&
  /tmp/satori --audit --no-cache /tmp/split.sat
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

## Finding a basis for direct inputs

The [basis search](../../lib/representation_basis.w) solves the linear
stabilizer equations in the supplied coordinates. DETOUR first tries
reading a split torus directly. If that fails it compares five routes.

* For a quadratic, diagonalize the polar form by congruence. Pair entries
  whose negative ratio is a rational square and take sums and differences
  after rescaling. The [quadratic with cross terms](tensor_diagonal.sat)
  gives three isotropic pairs and recovers the same B₃ construction as
  the [split input](tensor_quad.sat).
* Solve linear constraints for upper or lower triangular generators.
  Read the eigenvalues from the diagonal and solve for eigenvectors.
  This recovers the [binary cubic discriminant](tensor_cubic.sat)
  representation after a [triangular substitution](tensor_hidden.sat).
* For a three-dimensional stabilizer, try small primitive combinations
  of its generators with coefficients from −2 to 2. For each D, infer
  the scale of the weight string n−1, n−3, …, 1−n from tr(D²). Require
  a full rational eigenbasis. This works on a [dense substitution](tensor_dense.sat)
  where both triangular searches fail.
* For a general spectrum try stabilizer generators and short combinations
  of pairs. After clearing denominators, a rational eigenvalue must be an
  integer. Compute the characteristic polynomial by Faddeev–LeVerrier.
  For a completely real spectrum, the sign variations of p(x + a) count
  roots above a with multiplicity. Bisect inside the maximum absolute
  row sum bound. Require a full basis from the exact eigenspaces.
  This route recovers A₂ after [pairwise changes](tensor_crossing.sat)
  and a [substitution with a dense eigenbasis](tensor_swap.sat). It
  also works on a [reducible A₁ representation](tensor_hiddenpair.sat)
  whose weights do not form a single string.
* Enumerate rational directions in the stabilizer, applying the same
  spectrum and root checks. Clear denominators, divide by the gcd and
  make the first nonzero entry positive. This gives one integer vector
  per direction since scaling preserves eigenspaces. Stream these vectors
  by increasing height (the sum of absolute entries), skipping directions
  already tested in the preceding step.

The proof comments record the chosen coefficients in the free coordinates
of the stabilizer, their height and the number of spectrum probes. Three
changes of coordinates on the traceless determinant exercise this search.

| Input | Splitting element | Height | Probes including short combinations |
| --- | --- | ---: | ---: |
| [Rotated](tensor_rotated.sat) | (0,0,0,1,1,0,1,0) | 3 | 343 |
| [Height four](tensor_height4.sat) | (1,0,−1,0,0,1,0,1) | 4 | 655 |
| [Height five](tensor_height5.sat) | (1,−1,−1,0,0,1,1,0) | 5 | 2,119 |

For a candidate basis B, the solver recomputes the stabilizer and roots
on Q(Bx). It groups monomials by common prefixes before multiplying by
the linear forms. Linear substitution preserves degree, so a homogeneous
intermediate has at most 330 distinct terms in eight variables through
degree four. The proof file includes the two inverse identities in every
coordinate and an identity equating the rewritten polynomial to Q(Bx).

## Decomposing the tensor square

The [tensor solver](../../lib/tensor_discovery.w) starts from the action
matrices on V. It groups the ordered tensors eᵢ ⊗ eⱼ by the sum of
their torus weights. In each dominant weight space it solves the joint
kernel of all simple raising operators. If the kernel is multidimensional,
it splits the vectors into symmetric and alternating parts under exchange
of the tensor factors, then keeps every independent pivot within each
sign. Repeated lowering generates a summand from each seed. Exact row
reduction within each weight space tracks independence and requires
the combined rank to be dim(V)².

| Stabilizer | V | Symmetric square | Exterior square |
| --- | ---: | --- | --- |
| A₁ | 4 | 3 + 7 | 1 + 5 |
| A₁ | 7 | 1 + 5 + 9 + 13 | 3 + 7 + 11 |
| A₁ | 3 + 5 | 2·1 + 3 + 3·5 + 7 + 9 | 3·3 + 5 + 2·7 |
| A₂ | 8 | 1 + 8 + 27 | 8 + 10 + 10 dual |
| A₃ | 6 | 1 + 20 | 15 |
| A₅ | 20 | 35 + 175 | 1 + 189 |
| D₆ | 32 | 66 + 462 | 1 + 495 |
| E₇ | 56 | 133 + 1,463 | 1 + 1,539 |

A seed gets a separate projection for each matching destination among
the scalar, original and adjoint representations. For the original
module, another joint kernel computation finds every highest vector,
including combinations of the supplied coordinates. Its free coordinates
give dual functionals distinguishing the destinations. The solver lowers the
seed and its images together. When two paths produce a dependence, the
images must obey it too. Reducing the full basis to the identity leaves the map
on every input pair. The solver then checks equivariance under every
simple raising and lowering operator and verifies exchange parity.
One trace evaluation fixes the adjoint normalization for parity brackets.

Satori proves the transpose action by contraction. It treats each
seed as a bilinear polynomial on the dual and proves a nonzero
coordinate, exchange sign, annihilation by all raising generators and
the claimed torus weight. Ruby uses the coroots and Weyl's dimension
formula to recompute every summand dimension and check both totals.
The dimension argument runs outside the kernel. For brackets with
vector output the proof file also checks the commutator action, the
exchange and equivariance identities for every vector and adjoint map,
and an identity matrix of evaluations on the matching highest seeds.

## Discovering the bracket grammar

### Vector and mixed outputs

When the exterior square admits maps back to V,
[DETOUR](../../lib/construction_discovery.w) tries an alternating
equivariant map P as a bracket on V itself.
The [traceless determinant](tensor_adjoint.sat) yields two copies of
weight (1,1). The benchmark checks the recovered maps against ordinary
matrix multiplication on traceless 3×3 matrices, with the normalization

```text
P₋(X,Y) = −(XY − YX)/6
P₊(X,Y) = (XY + YX − 2 tr(XY) I/3)/10.
```

P₋ gives A₂ on the original eight coordinates. All 56 increasing
Jacobi triples pass. P₊ is symmetric and remains available separately.
The [sheared determinant](tensor_shifted.sat) substitutes c + 2a for c.
Here a lower triangular generator recovers a weight basis. After the
benchmark maps inputs and outputs back to matrices, the factors −1/6
and 1/10 in the formulas above become 1/3 and −1/5. This checks the
two projections through a nontrivial change of basis.

For a single alternating adjoint projection A, the [mixed search](../../lib/vector_discovery.w)
also tries a bracket on 𝔤 ⊕ V with [x,y] = t A(x,y) + P(x,y) on V.
After normalizing the vector coefficient to one, the two Jacobi
conditions for nonzero t are

```text
Σ cyclic A(P(x,y),z) = 0
Σ cyclic (P(P(x,y),z) + t A(x,y)z) = 0.
```

For the [binary sextic catalecticant](tensor_sextic.sat) neither pure
output works. Jacobi fixes t = 7/30 in the recovered bases. Independent
identities compare the two outputs with the fifth and third transvectants.
The solver adds the zero-weight vector to the torus and diagonalizes its
action on pairs of equal weights. The resulting ten-dimensional algebra
has type B₂. All 120 increasing Jacobi triples pass. Proofs relate this
bracket to the original direct sum by an invertible basis change. Both
vector routes use the first fundamental grading of the resulting algebra.

### Solving for combinations of projections

With several alternating maps, write B = Σ bᵢ Pᵢ into V and C = Σ cⱼ Aⱼ
into 𝔤. The solver considers vector, adjoint and mixed outputs. On each
increasing triple of module basis vectors, it imposes both equations

```text
Σ cyclic (B(B(x,y),z) + C(x,y)z) = 0
Σ cyclic C(B(x,y),z) = 0.
```

The [coefficient solver](../../lib/vector_discovery.w) eliminates
quadratic products before linear terms. Each new linear relation also
holds after multiplication by any coefficient. Adding those rows often
determines all but one parameter. Scaling V acts by (B,C) ↦ (sB,s²C),
so successive branches fix the first nonzero bᵢ to one. For pure
adjoint output the solver keeps the scale free because s² ranges only
over rational squares.

A univariate quadratic gives up to two exact rational choices. The
solver also splits reducible quadratics before sampling free parameters.
Homogenize the equation to Q(x) = 0, choose e with Q(e) ≠ 0 and set
L(x) = Q(e + x) − Q(e) − Q(x). If L² − 4Q(e)Q is the square of a
rational linear form R, the two branches L + R = 0 and L − R = 0
cover every solution. Each branch goes back through linear elimination.

For a vector bracket with one free parameter t, a rational eigenvalue
gap on a double weight requires y² = a t² + b t + c. For an affine
discriminant the solver tries gap one. Otherwise it looks for a rational
root or a point above t = 0, then intersects the conic with lines through
that point of slopes 1, 2, 3 and −1. These probes precede the systematic
search over reduced fractions.

For the [coupled quartic](tensor_coupled.sat), the stabilizer acts on
V as 3 + 5. The exterior square contains three copies of the 3 and
one of the 5. The selected vector coefficients in projection order
1, 2, 3, 5 are (1, 0, 5/9, 3). [Mixing coordinates](tensor_twisted.sat)
changes them to (1, 82/27, −17/54, 3). The latter uses all four maps.
The [hidden version](tensor_hiddenpair.sat) requires a new input basis
and uses (0, 1, −5/36, −5/12). The [tilted quartic](tensor_tilted.sat)
gives (1, −139/412, −1279/16068, −27/103) even with `--height 1`,
where the only sampled fraction is zero. All four yield A₂.

For an independent check, write the two pieces as matrices

```text
X = [ a  b  0 ]       Y = [ d   e  f ]
    [ c  0 −b ]           [ g −2d  e ]
    [ 0 −c −a ]           [ h   g  d ].
```

After applying the coordinate substitutions, T = 3X + Y satisfies
−6 T(B(x,y)) = [T(x),T(y)] in the first two cases. In the hidden case
T = 5X + 18Y gives 108 T(B(x,y)) = [T(x),T(y)]. For the tilted
quartic T = 4X + 9Y gives 824 T(B(x,y)) = [T(x),T(y)]. The benchmark checks
all nine matrix entries for arbitrary inputs. The quartics supply
neither these matrices nor a bracket.

To separate repeated weights in the output, restrict the zero-weight
generators to each block. Try combinations with coefficients
(1, t, …, tʳ⁻¹). Two distinct joint weights coincide for at most r−1
values of t. With m weights, testing through (r−1)m(m−1)/2 suffices
when the commuting generators have a rational simultaneous eigenbasis
with distinct joint weights. The final check uses every torus generator.

### Parity brackets

These candidates contain the old Lie algebra 𝔤, copies of V indexed
by a multiplicity space W, and an auxiliary algebra acting on W. The
bracket of two copies lands in 𝔤 or the auxiliary algebra. A symmetric
projection needs alternating coefficients on copy indices. An alternating projection
needs symmetric coefficients. A term is available only if its
projection exists and the index symmetries allow a nonzero coefficient.

For A₃ the alternating projection to the adjoint gives a bracket on
a single copy. The symmetric scalar projection would need two distinct
copies. DETOUR closes the one-copy route with one unknown, no extra
generators and a 21-dimensional Lie algebra of type B₃.

For the binary cubic discriminant and the three norm inputs the
adjoint projection M is symmetric and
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

The [representation spec](../../spec/representation_discovery_spec.w)
also tests same-sign multiplicity, singular basis rejection and
corruption of a single projection while preserving its exchange sign.

The [rational search spec](../../spec/rational_search_spec.w) compares
the primitive directions through height 5 in three dimensions to a
separate grid scan. With two free coefficients at height 3 it checks
all 49 pairs, including exactly 13 solutions of xy = 0.
For x² + y² = 13/961, height 32 fails and height 33
finds x = 2/31 after more than 512 branches. Solving for y gives 3/31,
which has height 34.

The benchmark replays eight selected theorems twice. Changing a contraction
coefficient breaks stationarity, changing a degree breaks homogeneity,
and doubling the coefficient of [E,F] breaks Jacobi. The direct cases
alter a basis entry, duplicate the alternating projection in place
of the symmetric one, change a mixed bracket coefficient and replace
82/27 with 83/27 or −1279/16068 with −1278/16068 in the four-term fits. Each
unmodified theorem must pass and each mutation must yield a polynomial
mismatch on the intended theorem.

## Focused release checks

| Input | Generation and checking | Fresh audit | Generated proofs | Reference checks |
| --- | ---: | ---: | ---: | ---: |
| Binary cubic discriminant | 0.239 s | 0.225 s | 138 | 36 |
| Split quadratic | 0.219 s | 0.367 s | 274 | 57 |
| Triangular substitution | 0.112 s | 0.230 s | 147 | 36 |
| Scaled quadratic with cross terms | 0.228 s | 0.378 s | 287 | 57 |
| Dense substitution | 0.114 s | 0.227 s | 147 | 36 |
| Traceless determinant | 0.195 s | 0.331 s | 226 | 40 |
| Sheared traceless determinant | 0.203 s | 0.347 s | 243 | 40 |
| Paired substitutions | 0.224 s | 0.360 s | 243 | 40 |
| Dense rational eigenbasis | 0.241 s | 0.383 s | 243 | 40 |
| Three-generator direction | 0.373 s | 0.409 s | 243 | 40 |
| Four-generator direction | 0.593 s | 0.434 s | 243 | 40 |
| Five-generator direction | 0.987 s | 0.427 s | 243 | 40 |
| Coupled quartic | 0.237 s | 0.382 s | 420 | 45 |
| Four alternating maps | 0.442 s | 0.610 s | 420 | 45 |
| Factored Jacobi equations | 0.590 s | 0.735 s | 420 | 45 |
| Hidden 3 + 5 | 0.283 s | 0.406 s | 437 | 45 |
| Binary sextic catalecticant | 0.148 s | 0.276 s | 200 | 44 |
| Split binary | 4.899 s | 6.016 s | 1,322 | 259 |
| Split quaternion | 21.507 s | 22.019 s | 2,490 | 442 |
| Split octonion | 100.849 s | 147.680 s | 5,095 | 831 |

These single measurements on a shared Mac cover 13,481 generated
theorems and 2,258 reference checks. The direct timings come from
`--tensor`. The norm timings come from the preceding `--exceptional`
run, which restarted the split octonion audit from the saved proof.
The current solver reproduced all three norm proof files byte for byte.
Four direct inputs and five norm inputs outside the search bounds
must be rejected.

## Search coverage

By default the general spectrum search tries up to 256 generators and
short combinations first, then continues through height 5 with a total
limit of 4,096 spectrum probes. Each simultaneous coefficient fit uses
height 5 and at most 512 branches. These limits keep misses inexpensive.

`discover-extension --height N FILE.sat` takes a positive integer and
removes both probe caps. The following coverage applies until each
search finds an acceptable result.

* The basis search tries every primitive stabilizer direction of height
  at most N. Shortcuts still run first and may succeed at greater height.
  For [height five](tensor_height5.sat), `--height 4` exits with
  `search: no split basis through height 4`. Retrying at height 5 finds A₂.
* In a fixed simultaneous fit the solver tries every reduced fraction
  p/q with q positive and |p| + q ≤ N for each remaining free coordinate.
  Elimination, exact roots, linear factors and eigenvalue constraints may
  supply values of any height. A failure after trying these fits reports
  `search: no compatible bracket through height N`.

Increasing N eventually covers any given rational direction and every
rational point of a fixed coefficient system, up to the vector scaling
above. The solver stops at the first accepted weight basis. It does
not revisit that choice if the bracket search fails. A finite miss
therefore leaves open both larger heights and other bases.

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
* The direct path accepts homogeneous forms of degrees two through four
  in two to eight scalar arguments over ℚ or ℝ. It requires a split torus
  in one of the rational bases it tries. The eigenvalue calculation is
  exact for a chosen rational split element.
* The simultaneous fit uses all alternating vector and adjoint maps for
  one copy of V. The multi-copy parity grammar still uses one scalar
  and one adjoint projection.
* The search is bounded by its typed operators, coefficient choices,
  matrix supports and probe equations. An underdetermined probe can
  discard a valid extension. Failure gives no impossibility theorem.
  The command does not classify real forms or construct global groups.

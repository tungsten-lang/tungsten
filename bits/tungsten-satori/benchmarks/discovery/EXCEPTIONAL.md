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
bin/tungsten --release --no-lto -o /tmp/satori-discover bits/tungsten-satori/bin/satori-discover.w
D=bits/tungsten-satori/benchmarks/discovery
export SATORI_GC=1 SATORI_IN_SUBBUILD=1
/tmp/satori discover-exceptional "$D/roots_split.sat" > /tmp/graded.sat &&
  /tmp/satori --audit --no-cache /tmp/graded.sat
/tmp/satori discover-extension "$D/tensor_cubic.sat" > /tmp/g2.sat &&
  /tmp/satori --audit --no-cache /tmp/g2.sat
/tmp/satori discover-extension --prove-impossible --max-copies 1 "$D/tensor_cubic.sat" > /tmp/one.sat &&
  /tmp/satori --audit --no-cache /tmp/one.sat
/tmp/satori discover-extension --prove-impossible "$D/tensor_obstructions.sat" > /tmp/trace.sat &&
  /tmp/satori --audit --no-cache /tmp/trace.sat
/tmp/satori discover-extension --prove-impossible --copies 3 "$D/tensor_cubic.sat" > /tmp/three.sat &&
  /tmp/satori --audit --no-cache /tmp/three.sat
/tmp/satori discover-extension --prove-impossible --copies 2 --mixed "$D/tensor_sextic.sat" > /tmp/mixed.sat &&
  /tmp/satori --audit --no-cache /tmp/mixed.sat
/tmp/satori discover-extension --prove-impossible --dimension 45 --max-copies 3 "$D/tensor_quad.sat" > /tmp/limit.sat &&
  /tmp/satori --audit --no-cache /tmp/limit.sat
/tmp/satori discover-extension --prove-minimal --dimension 45 "$D/tensor_quad.sat" > /tmp/d5.sat &&
  /tmp/satori --audit --no-cache /tmp/d5.sat
/tmp/satori discover-extension --prove-minimal "$D/tensor_cubic.sat" > /tmp/minimum.sat &&
  /tmp/satori --audit --no-cache /tmp/minimum.sat
/tmp/satori discover-extension --mixed --prove-minimal "$D/tensor_adjoint.sat" > /tmp/a5.sat &&
  /tmp/satori --audit --no-cache /tmp/a5.sat
/tmp/satori discover-extension --mixed --unrestricted --prove-minimal "$D/tensor_quartic.sat" > /tmp/plane.sat &&
  /tmp/satori --audit --no-cache /tmp/plane.sat
/tmp/satori discover-extension "$D/tensor_adjoint.sat" > /tmp/a2.sat &&
  /tmp/satori --audit --no-cache /tmp/a2.sat
/tmp/satori discover-extension "$D/tensor_sextic.sat" > /tmp/b2.sat &&
  /tmp/satori --audit --no-cache /tmp/b2.sat
/tmp/satori discover-extension "$D/tensor_hiddenpair.sat" > /tmp/combined.sat &&
  /tmp/satori --audit --no-cache /tmp/combined.sat
/tmp/satori discover-extension --height 5 "$D/tensor_height5.sat" > /tmp/split.sat &&
  /tmp/satori --audit --no-cache /tmp/split.sat
/tmp/satori discover-extension --height 1 --max-copies 1 "$D/tensor_deepframe.sat" > /tmp/a3.sat &&
  /tmp/satori --audit --no-cache /tmp/a3.sat
/tmp/satori discover-extension --dimension 21 --max-copies 2 "$D/tensor_deepframe.sat" > /tmp/b3.sat &&
  /tmp/satori --audit --no-cache /tmp/b3.sat
ruby "$D/run.rb" --tensor /tmp/satori
ruby "$D/run.rb" --exceptional /tmp/satori
```

## Discovering the two symmetries and the invariant

For the norm inputs, [DETOUR](../../lib/discovery/tensor_discovery.w) compares
self-dual sums by dimension. The available pairs are a scalar plane
(a,b) and the Jordan module with its dual (A,B), each available once.
The scalar plane alone lacks a compatible direction. On the Jordan
pair alone the [invariant grammar](../../lib/discovery/exceptional_discovery.w)
finds no qualifying invariant through degree four. The direct sum
succeeds. For example the octonion run tries dimensions 2, 54 and 56.
The trace pairing, polarized adjoint × and alternating form on each
pair supply the typed operations for this stage.

The [symmetry grammar](../../lib/discovery/construction_discovery.w) introduces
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
eight alternatives. [Weighted DETOUR](../../lib/discovery/discovery_frontier.w)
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

The [basis search](../../lib/discovery/representation_basis.w) solves the linear
stabilizer equations in the supplied coordinates. DETOUR first tries
reading a split torus directly. It keeps searching until a basis also
admits a bracket with split roots, fundamental gradings and Jacobi.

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
* Solve the [trace conic](../../lib/discovery/sl2_conic.w) of a three-dimensional
  stabilizer and try to recover a single weight string by repeated raising.
  This succeeds on the [dense quartic](tensor_skewquartic.sat) even with
  `--height 1`.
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
* With an explicit height bound, finish by enumerating rational basis
  matrices. This includes rescalings and choices of basis within repeated
  eigenspaces that the eigenvalue solver may never return. The [coverage
  argument](#search-coverage) below explains the normalization.

The proof comments record the chosen coefficients in the free coordinates
of the stabilizer, their height and the number of directions visited. Three
changes of coordinates on the traceless determinant exercise this search.

| Input | Splitting element | Height | Probes including short combinations |
| --- | --- | ---: | ---: |
| [Rotated](tensor_rotated.sat) | (0,0,0,1,1,0,1,0) | 3 | 343 |
| [Height four](tensor_height4.sat) | (1,0,−1,0,0,1,0,1) | 4 | 655 |
| [Height five](tensor_height5.sat) | (1,−1,−1,0,0,1,1,0) | 5 | 2,119 |

For a candidate basis B, the solver recomputes the stabilizer and roots
on Q(Bx). It groups monomials by common prefixes before multiplying by
the linear forms. Linear substitution preserves degree, so a homogeneous
quartic has at most 330 distinct terms in eight variables, 1,001 in
eleven variables and 3,060 in fifteen variables. The proof file includes the two inverse identities in every
coordinate and an identity equating the rewritten polynomial to Q(Bx).

### Pruning by trace, signs and permutations

For a nonzero matrix D with a real eigenbasis, tr(D²) is a positive
sum of squared eigenvalues. The solver computes this quadratic form
once in the free stabilizer coordinates. A nonpositive value rejects
a direction before constructing the matrix or its characteristic polynomial.

Let S be a diagonal matrix of signs. The parity of each monomial gives
one constraint on S for Q(Sx) = Q(x). For each solution the matrices
D, SDS and −SDS split together. Conjugation multiplies each free
entry Dᵢⱼ by sᵢsⱼ. The solver groups directions by support, absolute
entries and the least sign pattern under these operations. It remembers
only failed spectrum tests. With a successful test, the order and
normalization of eigenvectors can affect the next coefficient search.

The basis matrix enumeration uses Q(SBx) = Q(Bx). Within each column
prefix, take the first nonzero entry in a new row positive whenever a
permitted sign change flips this row and fixes all earlier rows with
nonzero entries. Every rejected prefix has an equivalent completion
at the same height. The first nonzero entry of the entire matrix
already has positive sign by projective normalization.

For permutations, the solver groups axes by the multiset of exponents
and coefficients of terms containing that axis. Within these groups it
backtracks over injective assignments, checking each monomial as soon
as all its axes have images. This finds cycles even when no individual
swap is a symmetry. Only fully verified permutations can prune. The
solver keeps up to 32 nonidentity permutations. Reaching this cap
leaves extra work in the search and preserves coverage.

For each such permutation P, read the free entries of PDP⁻¹ as linear
forms in those of D. Only integral images can match a previously
failed primitive direction. On basis matrices the solver drops a
prefix if PB is lexicographically larger in column order. Q(PBx) and
Q(Bx) are equal, the height is unchanged and a later column cannot
undo the first strict comparison. Both sign and permutation pruning
move toward a larger prefix, so they cannot remove an entire orbit.

### Backtracking across split forms

For Q = ae + 2bd + kc² the stabilizer already has type B₂ in the input
basis. A parity bracket on one copy can pass Jacobi and still leave a
zero weight outside its proposed torus. The solver checks the output
roots and gradings inside each fit. Failure resumes the search over
coefficients and constructions. If those run out, the solver resumes
the current basis enumeration. Equal polynomials Q(Bx) have identical
downstream problems at the same bounds, so the solver remembers failed
forms for the duration of that input.

For a single adjoint projection A and bracket [x,y] = t A(x,y),
take a zero-weight vector z. On V the square of ad(z) sends x to
−t A(z,x)z. If A(z,x)z = c x with c ≠ 0, setting t = −1/c makes
the eigenvalues ±1 on the span of x and [z,x]. This fixes a rational
square class without fraction enumeration. Every proposed scale still
has to pass simultaneous splitting, root discovery and Jacobi.

| Input | Options | Inferred coefficient | Result |
| --- | --- | ---: | --- |
| [k = 2](tensor_quint.sat) | One copy, height 1 | 1 | A₃ |
| [k = 1](tensor_reframe.sat) | One copy, height 1 | 2 | A₃ |
| [k = 7](tensor_deepframe.sat) | One copy, height 1 | 2/7 | A₃ |
| [Equal pairs](tensor_swaps.sat) | One copy, height 1 | 1/7 | A₃ |
| [Quartic catalecticant](tensor_quartic.sat) | One copy, height 1 | −20/9 | A₂ |

All five use the original basis. For k = 7 the earlier search first
reached A₃ at its 19th distinct split form, or the 18th with equal
pairs. The [search spec](../../spec/extension_search_spec.w) still
exercises that backtracking by prescribing t = −1. With P the polar
form of the original quadratic, the benchmark independently verifies
all five coordinates of 2k [x,y]z = x P(y,z) − y P(x,z).

For the two-copy B₃ solution in dimension 21 the check
uses x and y in opposite copies, verifies the stabilizer component with
factor 2 and identifies the auxiliary coordinate as P(x,y)/2.

## Proving obstructions

`discover-extension --prove-impossible` emits a [checked certificate](../../lib/discovery/split_obstruction.w)
when the trace form is negative semidefinite. Exact elimination writes
−tr(D²) as a sum of squares with positive rational coefficients.
The generated proof starts from an arbitrary matrix P. It extracts
the derivative of Q(x + ty) by centered differences, canceling the
cubic term when needed. Evaluating stationarity at small integer points
gives linear equations on P. The proof reconstructs every pivot by
`linear_combination` of those equations and checks the square identity.
It therefore needs no assumption that a computed stabilizer spans.

For arbitrary B, C and diagonal W, the last theorem uses PB = BW,
BC = I and the diagonal of CB = I to prove tr(P²) = tr(W²).
Nonpositivity now forces every weight to vanish. This rules out a
nonzero split infinitesimal symmetry at any height. Of the [six forms](tensor_obstructions.sat),
the quartic (2xz − y²)² + x⁴ has a nonzero nilpotent symmetry
(x,y,z) ↦ (0,x,y). The benchmark checks it explicitly.

With `--max-copies 1`, if the trace test is inconclusive and a split
basis is found, Satori can instead prove that all alternating
equivariant maps from V × V to V and to its stabilizer vanish.
It represents each map by arbitrary coefficients on elementary wedges,
specializes equivariance at basis vectors and reconstructs each
coefficient from the resulting equations. A full rank system for
both targets rules out a nonzero bracket of these types in every
basis. The theorem is relative to the displayed action and its
checked commutator.

When dim V ≥ 3 the solver also checks scalar auxiliary actions. After
the two maps above vanish, projected Jacobi gives

```text
α(x,y)z + α(y,z)x + α(z,x)y = 0.
```

For each elementary wedge (i,j), the proof picks a third axis k and
reads off αᵢⱼ from the k component at (eᵢ,eⱼ,eₖ). The generated
`noAuxiliary` theorem starts with the full projected Jacobi equations,
including the stabilizer and nested vector terms. This covers any
faithful auxiliary acting on the one-dimensional copy space. Brackets
with additional central outputs remain outside the claim.

For the binary cubic discriminant, these systems have ranks 24 and
18. On each of two coordinate presentations the checks recover all
six independent wedge entries, check antisymmetry and derive vanishing
in every output coordinate from equivariance. With two copies the solver still
constructs G₂. Failure to generate either certificate is inconclusive.

### Exact copy counts

For N from two to four, `--prove-impossible --copies N` addresses
exactly N copies in the [parity family](#parity-brackets). Let C be
the matrix multiplying the moment M and R the auxiliary matrices.
To isolate Cₐᵦ, take the Jacobi triple (xₐ,yᵦ,z𝚌) with c different
from b and project to copy c. When possible, choose c distinct from
both a and b. The third moment lands in b and drops out. With two
copies and a ≠ b, the only possible choice is c = a, so the second
moment must remain. The necessary equation is

```text
s M(x,y)z + t M(y,z)x + u ω(x,y)z + v ω(y,z)x + w ω(z,x)y = 0
```

Here s = Cₐᵦ, t = Cᵦ𝚌 when a = c and t = 0 otherwise. The last
three coefficients are entries of R. The solver allows them to vary
freely. It evaluates this identity on basis triples and looks for a
linear combination isolating s. One combination works for every
relabeling with the same copy pattern. DETOUR reuses that result
across all auxiliary supports on direct inputs. The proof checks
equivariance of M, invariance of ω, the linear combination and every
entry of C = 0. This contradicts the required nondegenerate C.
The benchmark separately constructs all three cyclic terms with
Kronecker deltas and derives the matrix conclusion again.

For the binary cubic this excludes three and four copies. Keeping t
free is essential at two copies, where the solver constructs G₂.
For the binary sextic and the traceless determinant even the system
with free t forces s = 0. These claims concern the displayed pair of
projections and this parity bracket, with arbitrary auxiliary matrices.
They leave other output types and larger projection spaces open.

### Allowing vector outputs

With `--mixed`, the [obstruction solver](../../lib/discovery/split_obstruction.w)
keeps the displayed scalar and adjoint projections. It also allows
brackets of module inputs to land in any module copy. Two routes can
prove that Jacobi forces every entry of C to be zero.

* On the discriminant the solver works with an arbitrary ordered
  bilinear map V × V → V for each pair of inputs and each output copy.
  It derives rank 64 from equivariance, using all 4³ coefficients.
  Cross-copy inputs need no exchange assumption. The proof eliminates
  the nested module terms before applying the parity obstruction.
* On the sextic the solver finds an alternating map P into V. If
  f(a,b,j) multiplies P on inputs a,b with output j, the coefficient
  of P(P(x,y),z) in output e is Σⱼ f(a,b,j) f(j,c,e). The solver
  allows this sum and both cyclic permutations to vary independently.
  For multiple projections it adds a column for each ordered pair of
  inner and outer maps in each cyclic position. Row reduction isolates
  Cₐᵦ even with those extra columns on the sextic. The benchmark
  specializes the theorem to the products above for two and four copies.

These exclusions require a nondegenerate adjoint coefficient matrix.
The second route covers the displayed projection span. On the traceless
determinant its enlarged system fails to isolate Cₐᵦ. The solver
declines the mixed exclusion even though the parity exclusion succeeds.

### Certifying the minimum

`--prove-minimal` asks for the least positive number of copies in the
supported search. It searches for one copy across bases first. A
one-copy solution needs a checked nonzero bracket on module inputs.
For two copies the certificate also proves that every one-copy
alternating equivariant map into V or the displayed stabilizer is
zero. It checks the action on both copies against that same stabilizer
and exhibits a nonzero cross-copy bracket in the stabilizer.
The combined `minimum` theorem includes the two vanishing statements
and the nonzero witness. The Jacobi proofs accompany it.

With free output types these certificates cover minima one and two.
For [the five-variable quadratic](tensor_deepframe.sat) Satori
certifies one copy even at height 1. For the binary cubic a one-copy
cap yields no certified minimum. A finite miss cannot prove a lower bound.

### Three active outputs

For construction, `--mixed` requires a nonzero stabilizer, auxiliary
and module component of brackets of module inputs. The auxiliary acts
faithfully on the copy space W and preserves the nondegenerate symmetric
form C multiplying the stabilizer projection. These are different
requirements from the optional module output allowed in an exclusion.

From the [traceless determinant](tensor_adjoint.sat) the solver finds
a symmetric projection P from V × V into V. On three copies it tries
the alternating product L obtained by raising the last index of the
volume form with the inverse antidiagonal metric. For inputs xₐ,yᵦ it
adds P(x,y) ⊗ L(eₐ,eᵦ) to the stabilizer and auxiliary terms. Scaling
all copies normalizes the nonzero vector coefficient to one. The
nested vector term then contributes a known column to the projected
Jacobi system. The solver fits the stabilizer scale and auxiliary
matrices by exact elimination and checks the entire bracket.

The example gives 8 stabilizer directions, 3 auxiliary directions and
3 × 8 module directions. The torus includes the zero weights of the
middle copy. Simultaneous diagonalization and root discovery recover
A₅. The certificate transports the bracket back to the input blocks,
checks the action of both algebras on all three copies, recovers the
auxiliary coordinates from their matrices, checks C and its dual,
and exhibits nonzero entries in each of the three outputs. The checks
cover all 6,545 increasing Jacobi triples.

With `--prove-minimal` the [lower bound](../../lib/discovery/mixed_minimum.w)
has no dimension target, basis choice or coefficient height bound.

* In one dimension a skew operator for a nondegenerate symmetric form
  vanishes.
* In two dimensions let R be any nonzero auxiliary action with
  RᵀC + CR = 0. The proof derives trace zero and R² = sI with s ≠ 0.
  Fix any two module input coordinates and an output coordinate.
  Jacobi with an auxiliary input requires the resulting bilinear map
  F on W to satisfy RF(x,y) = F(Rx,y) + F(x,Ry).
  Write A, B, E for the actions of R on the output, first input and
  second input. These commute and square to sI. For D = A − B − E,
  the identity (sD − 2ABE)D = 3s²I forces F to vanish.
  Satori checks a linear combination of all eight equations for
  each coefficient without assuming any exchange symmetry of F.

The lower bound permits arbitrary bilinear module outputs and any
number of auxiliary generators. It needs one nonzero skew action.
With output types free the same input admits A₂ on one copy.

### Singular pairings

Use `discover-extension --mixed --unrestricted --prove-minimal` to
allow a singular copy pairing and an output Lie algebra with a radical.
The three active outputs still belong to the stabilizer, its commuting
auxiliary algebra and the copies of the original module. The result
changes for both benchmark families.

| Input | Any nonzero output | All three active | All three and a nondegenerate pairing |
| --- | --- | --- | --- |
| [Traceless determinant](tensor_adjoint.sat) | 1 copy, A₂ | 2 copies, dimension 25 | 3 copies, A₅ |
| [Quartic catalecticant](tensor_quartic.sat) | 1 copy, A₂ | 2 copies, dimension 14 | 3 copies, C₃ |

For two copies every nonzero alternating product L on the plane is
equivalent to L(e₁,e₂) = e₁. Take its image vector as e₁ and complete
it to a basis of determinant one. The [prelude](../../prelude/algebra/alternating_plane.sat)
proves basis completion, the determinant transformation laws and Jacobi
over ℚ and ℝ. DETOUR combines L with a symmetric module projection and
fits all three symmetric coefficients and four matrix entries by Jacobi.
The examples yield C proportional to diag(0,1) and the auxiliary shear
(x,y) ↦ (y,0). Its square is zero. The solver checks the grading and
all 2,300 or 364 increasing triples directly, without assigning a
simple root system to either output.

For the lower bound project Jacobi with one stabilizer input onto
**any** auxiliary coordinate. The stabilizer commutes with the auxiliary
algebra, so a one-copy output would be an invariant alternating form
F satisfying F(p·x,y) + F(x,p·y) = 0. Exact elimination has rank 28
or 10 on the elementary wedges. The generated `noScalar` proof uses
the equivariance hypothesis on basis vectors and checks every pivot.
It excludes one copy regardless of the other projections, the number
of auxiliary directions, the copy pairing or coefficient height.
The commuting-auxiliary construction search uses selected tensor
projections and a finite copy limit.

### Arbitrary auxiliary spaces

Fix the infinitesimal stabilizer H of the supplied polynomial and its
action on U = Vʳ. Split the extension as H ⊕ A ⊕ U. Require the bracket
of module inputs to have nonzero projections to all three blocks. Allow
arbitrary auxiliary dimension, arbitrary pairings and a radical. A need
not be a subalgebra or act faithfully on the copies. The two options
below differ in whether [H,A] must lie in A. Both work directly with the
input matrices, including nonsplit and nonreductive stabilizers. They
accept the usual homogeneous forms of degrees 2 through 4 on two to
eight active axes. Neither option takes a target dimension or height.

| Form | `--mixed --equivariant` | `--mixed --free-complement` |
| --- | --- | --- |
| Binary cubic discriminant | Impossible for every r | 1 |
| Binary quartic catalecticant | 2, no alternating vector output | 1 |
| Weights (−2,0,1) | 2, no alternating adjoint output | 1 |
| Traceless determinant | 1 | 1 |
| Zero infinitesimal stabilizer | Impossible | Impossible |

**Invariant complement.** With `--equivariant`, Jacobi with one
stabilizer argument makes the two projections to H and U equivariant.
For one copy each gives an alternating map out of Λ²V. For arbitrary r,
restrict a nonzero block to two input copies and project to a single
output copy if needed. This gives a nonzero ordinary bilinear map out
of V ⊗ V. The two active outputs can use different input pairs.

Conversely, let B and P be any nonzero maps to H and V respectively.
For one copy take alternating maps. For two copies use ordered maps on
the first and second copies, extend by skew symmetry and set both
same-copy restrictions to zero. Form the semidirect product of H with
the two-step ideal U ⊕ Z where Z = H ⊕ V carries the adjoint and input
actions. Set [x,y] = (B(x,y),P(x,y)) in Z and [Z,U ⊕ Z] = 0. Display
the auxiliary block in the basis z − T(z), where T embeds Z in H and
the first V. Equivariance of T makes this complement invariant.
The displayed bracket has the coordinates T(z) and z. All three
projections are active. Together these arguments reduce the copy
minimum to the two tests on alternating maps and the two on ordered
maps. DETOUR tries the alternating test first.

**Free complement.** With `--free-complement`, use Z = Λ²V and
[x,y] = x ∧ y. Map the first elementary wedge to one basis vector
each in H and V, and the others to zero. The same change of complement
gives three active coordinates whenever H is nonzero. Thus unrestricted
choice of complement makes the copy minimum trivial. The projections
depend on that choice and need not represent independent interactions.
Requiring simplicity, fixing the total dimension or requiring a
commuting auxiliary action would change the problem.

**What replay checks.** The proof script certifies the infinitesimal
action, its independent parameters and the other matrix entries from
evaluations of the source derivative. It checks the subalgebra, action
on every copy, three witnesses, skew symmetry and Jacobi in the displayed
basis. Invariant examples also certify [H,A] and its action. A two-copy
minimum includes a full-rank wedge obstruction. Use `--prove-impossible`
with `--max-copies 1` to ask for just this obstruction. Without a copy
limit, an ordered obstruction includes `noCopies`, a double sum over
arbitrary copy counts. It requires equivariance only on the two
indices in range and only for the selected output.

Both kinds of obstruction also emit `fromJacobi`. Its bracket can act
on any carrier. The hypotheses give skew symmetry, sign and Jacobi
at the projected coordinates, the stabilizer action on the input copies,
an intertwining projection and the coordinate expansion of the
projected product. Satori derives the derivation law, restricts it to
the two inputs and supplies the resulting equations to the rank proof.
For ordered products it sums the zero pairings over the actual copies.
The benchmark deletes the input action from the cubic proof and checks
that the rank equation can no longer be proved by that script.

The [prelude](../../prelude/algebra/bracket_transport.sat) gives
the corresponding reusable `bracket.jacobi_iff_derivation` and
`bracket.restrict` laws over ℚ and ℝ. The generated proofs still take
the coordinate expansion and projection properties as premises.
Failure to construct or replay a proof leaves the problem open.

### Simple extensions

`discover-extension --simple` filters the construction search before
accepting a bracket. Add `--prove-minimal` to seek the least positive
copy count. The [orbit search](../../lib/discovery/simple_ideal.w) looks for a
basis vector e with ad(e)² = e ⊗ f for a nonzero linear functional f.
It takes independent words in the adjoint action on e and in the
transposed action on f. Both spans must have full rank.

The generated `isolate` theorem checks the square. In `simple`, let I
be a linear subspace closed under bracketing by arbitrary elements.
If e is absent from I, then f kills every vector in I. Stability makes
every dual word vanish on I, so all coordinates of every vector in I
vanish. This contradicts the given nonzero member. Once I contains e,
the primal words belong to I. The proof reconstructs an arbitrary target
from those words using the computed inverse basis. The coordinate
premise says I respects equality on the displayed slots, expressed as
equality against every coordinate test vector. This matters because
Satori represents vectors by functions on ℕ. The proof uses the split
chart. The bracket and change-of-basis equations are checked separately.
A missing rank-one seed leaves the search inconclusive.

#### The three-output lower bound

The two `--simple --mixed --prove-minimal` examples have stabilizer H,
auxiliary algebra A commuting with H, and input copies V ⊗ W. A acts
on W. Brackets of input vectors must have nonzero projections into H,
A and the input copies. The quartic gives C₃ of dimension 21 and the
traceless determinant gives A₅ of dimension 35, both with three copies.
The [certificate generator](../../lib/discovery/decomposition_certificate.w)
also handles the shifted determinant in a different input basis.

The competing algebra has an abstract carrier, a linear combination
operation and a bilinear skew bracket satisfying Jacobi in derivation
form. The hypotheses describe the embeddings of H and the copies X, Y
of V, the projection A onto the auxiliary subalgebra, a decomposition
of every vector, and the actions on the summands. In the following
description A also denotes the image of that projection.

1. **One copy.** A linear observation vanishing on H and V kills
   every bracket with H. The theorem `isotropic` expands the observation
   of a bracket on two module inputs using linearity in both slots.
   It derives equivariance from Jacobi and applies the rank proof
   `noScalar`. Thus `noOne` rules out an active auxiliary coordinate.
2. **Trace.** The [decomposition prelude](../../prelude/algebra/lie_decomposition.sat)
   defines the Killing pairing K and the trace of three adjoints as
   finite sums. A dual frame reconstructs every linear observation.
   Inserting this expansion and exchanging the two finite indices
   proves that the trace of a product is unchanged by swapping the
   factors. `lie.trace_rules` derives symmetry, the two commutator
   expansions and cyclicity. `lie.killing_laws` gives linearity and
   invariance. Both ℚ and ℝ are supported.
3. **Nonzero pairing.** The adapted frame starts with an arbitrary
   number of auxiliary basis vectors, followed by H, X and Y. At the
   first split torus direction, `traceBlock` proves that the auxiliary
   contribution vanishes and the trace of the squared adjoint equals
   the trace on H plus twice that on V. `traceNonzero` evaluates this
   sum from the stabilizer and module matrices.
4. **Detecting a cross term.** Simplicity and the radical argument
   supply a vector pairing nontrivially with an active auxiliary output
   on two arbitrary mixed inputs. Invariance and commutation with H
   make an auxiliary observation vanish on [H,H] and [H,V]. The rank
   proofs `perfect` and `generated` give vanishing on H and both copies,
   so the test vector can be projected to A. Both same-copy terms
   vanish by `isotropic`. The lemma `lie.cross` extracts a nonzero
   cross term using skew symmetry.
5. **Two copies.** For the two resulting input directions let M be
   their matrix of pairings and R the action of the auxiliary test
   vector. `byPairing` derives (MR)₁₂ ≠ 0, zero diagonal entries of
   MR and RᵀM + MR = 0. The proof of `detected` gives trace zero and
   R² = sI with s ≠ 0 without requiring M to be symmetric or invertible.
   The two output observations read the same coordinate on their
   respective copies and kill the other summands. `lie.output_action`
   derives their transformation law by splitting the input vector.
   In `fromJacobi`, `auto` reconstructs an instance of the ambient
   identity for each of the eight scalar equations required by
   `noTwo`. The degree-four identity then forces all eight entries
   of the module output to vanish.

The final `noTwoSimple` theorem takes the decomposition data, a finite
adapted frame with linear coordinates, the generation of the algebra
by any nonzero ideal member, and a nonzero auxiliary output. It
constructs the trace pairing internally. Each conclusion holds for
arbitrary module inputs and an arbitrary pair of matching output
coordinates. Applying the theorem to a new algebra requires supplying
those structural data. The search leaves the minimum total dimension
and the classification of all embeddings open.

### Total dimension

`discover-extension --prove-total FILE.sat` searches for a simple
extension and checks its total dimension. Add `--mixed` to request
the three-output construction. The earlier construction search still
uses its bounded bracket grammar. The following lower bounds apply
even when a competitor lies outside that grammar.

The [restriction search](../../lib/discovery/ambient_extension.w) receives
the bracket in its final coordinates, the marked embedding of H, and
the matrices ρ of H on the input V. It computes the joint kernel of
ad(H), then solves ad(h)X = Xρ(h) with K(h,Xv) = 0 for the trace
pairing K. The latter constraint removes the marked copy of H when
V is itself adjoint. The search accepts only a full invertible basis
consisting of H, the fixed block and the recovered copies. The two
inverse identities and the restriction of the bracket are checked
on every coordinate. The benchmark independently computes the
centralizer dimension. A residual module, degenerate trace restriction
or a nontrivial endomorphism ring can defeat this search.

**What the input forces.** Search for a linear combination of the
identity and double adjoint actions that acts as the identity on H
and zero on V. The generated `actionBound` uses this operator to
combine separate coordinate readouts for the two embeddings. Each
readout is arbitrary on the other subspace. The competitor need only
provide the two actions, the linear coordinate laws and a finite frame.
For the quartic and sextic the simple witnesses attain dim H + dim V.
When the representations coincide, the operator cannot separate them.
The fallback `inputBound` explicitly requires a joint independent
embedding. Neither theorem prescribes the rest of the algebra.

**What local bracket data force.** Choose module inputs u and scalar
readouts p from the recovered basis. Try successively larger prefixes
of whole copies. Extend the input columns with brackets [uᵢ,uⱼ]
and the readout rows with pᵢ([uⱼ,−]), retaining independent directions.
The resulting scalar response matrix R involves at most two nested
brackets. The `realizes` theorem checks the complete weighted response
tᵀRx on the witness. The `recover` theorem verifies an inverse by
ring normalization. The [finite rank prelude](../../prelude/finite/rank.sat)
proves by elimination that an identity matrix of order m cannot factor
through n coordinates for n < m. The theorem `minimumTotal` applies
this result to **any** realization with the same response, linear
readouts, right-linear bracket and a finite frame. In particular the
competitor needs no grading, trace, simplicity or assumed decomposition.

The [benchmark](total_checks.rb) checks the following bounds. The
second column uses H, its centralizer, and the recovered copies of V.

| Input | Recovered dimensions | Input lower bound | Minimum with response |
| --- | --- | ---: | ---: |
| Quartic | 3 + 5 | 8 | 8 |
| Sextic | 3 + 7 | 10 | 10 |
| Cubic | 3 + 3 + 2×4 | 7 | 14 |
| Mixed quartic over ℚ and ℝ | 3 + 3 + 3×5 | 8 | 21 |
| Mixed determinant and its shear | 8 + 3 + 3×8 | 16 with independent inputs | 35 |
| Quadratic with target 45 | 15 + 6 + 4×6 | 21 | 45 |

The response is extracted from the witness. Agreement on these
measurements is an extra condition. For example, the quartic admits
an 8-dimensional simple witness even though its mixed response needs
21 dimensions. Minimality for all mixed extensions with only nonzero
outputs remains open. Failing to find a full-rank experiment supplies
no impossibility result.

### Independent inputs

`discover-extension --prove-input FILE.sat` minimizes dimension among
finite-dimensional simple Lie algebras over the input field containing
the marked stabilizer H and an independent copy of its module V, with
the given H-action. A competitor may have any other summands.
The input contains just a polynomial. There is no target dimension,
prescribed copy count, active output requirement or measured response.
Search can still fail to find a certificate.

| Input | dim H | dim V | Minimum | Lower bound |
| --- | ---: | ---: | ---: | --- |
| [Quartic](tensor_quartic.sat) and [dense presentation](tensor_skewquartic.sat) | 3 | 5 | 8 | Action projector |
| [Sextic](tensor_sextic.sat) | 3 | 7 | 10 | Action projector |
| [Decic](tensor_decic.sat) and [shear](tensor_decic_shear.sat) | 3 | 11 | 14 | Action projector |
| [Binary cubic discriminant](tensor_cubic.sat), [shear](tensor_tilt.sat) and [rescaling](tensor_rescaled.sat) | 3 | 4 | 14 | Split sl₂ strings and Jacobi |
| [Permutation](tensor_permuted.sat), [spectral](tensor_dense.sat), [nilpotent](tensor_nilpotent.sat) and [large-height](tensor_tall.sat) presentations | 3 | 4 | 14 | Original action in arbitrary bases |
| [Traceless determinant](tensor_adjoint.sat) and [shear](tensor_shifted.sat) | 8 | 8 | 16 | Joint embedding |
| [Six-variable quadratic](tensor_quad.sat) | 15 | 6 | 21 | Action projector |
| [Seven variables](tensor_seven.sat) | 21 | 7 | 28 | Action projector |
| [Eight variables](tensor_eight.sat) | 28 | 8 | 36 | Action projector |
| [Nine variables](tensor_nine.sat) | 36 | 9 | 45 | Action projector |

The simple witnesses for the quartic, determinant and six-variable
quadratic rule out deriving the earlier 21, 35 and 45 bounds from
those inputs alone. The last row reaches 45 for a different input.
For large H, the prover checks the two readouts of each double bracket
separately before combining the words into the projector. This keeps
the simplifier within its usual step budget.

**When V is adjoint.** Without independence one can reuse H itself.
The [quadratic extension search](../../lib/discovery/input_minimum.w) tries
H ⊕ iH with i² = −1. It recovers and checks the intertwiner with V.
For a rank-one seed e of H, the square of the new adjoint has image
spanned by e and ie. An adjoint rotating this plane lets the proof
recover e from a vector with first coefficient a ≠ 0 by dividing by
a² + b². The primal and dual orbit checks then prove simplicity.
This proves simplicity over ℚ or ℝ. After adjoining a square root of
−1 the example splits, so absolute simplicity would change the problem.

#### Finding split sl₂ generators

The [basis search](../../lib/discovery/representation_basis.w) orders the weight
lines before fitting a bracket. When the fast spectral tests fail, it
looks for a rational point on tr(E²) = 0 in the three-dimensional
stabilizer. [Diagonalization and descent](../../lib/discovery/sl2_conic.w) reduce
this to x² = a y² + b z² for integers a and b.

Order the coefficients by |a| ≤ |b| and remove square factors from b.
For a primitive solution, every prime dividing b must admit a square
root of a. Indeed, if it divided y, it would divide x, then z as well.
Combine the roots into r modulo |b| with |r| ≤ |b|/2. The new coefficient
b′ = (r² − a)/b has |b′| ≤ |b|/4 + 1, strictly smaller when |b| ≥ 2.
If b′ vanishes we have a solution. Otherwise a solution (X,Y,Z) of
the reduced equation gives (rX + aY, X + rY, b′Z) for the original.
The solver shortens the resulting point by reflections that strictly
decrease its squared integral length. It checks the original trace again.

Choose Y with tr(EY) ≠ 0. Subtract tr(Y²)E / (2 tr(EY)) from Y and
scale the result F to tr(EF) = d(d²−1)/6 for a string of length d.
Starting at a generator of ker F, raise d−1 times, dividing successively
by d−1 down to 1. The search checks every lowering step and the
vanishing last raise. This route has no height parameter. Integer
factorization can still be costly. The general direction, frame and
bracket searches retain their budgets. A miss proves no lower bound.

#### One-copy lower bounds

For a quartic, sextic or decic, the computed simple bracket has
dimension d+3. In the decic example a quartic invariant on eleven
coordinates yields a copy of G₂ with a three-dimensional stabilizer
and an eleven-dimensional complement. The cubic example below gives a
different decomposition of the same dimension.

The generated `sourceBound` starts from linear maps for the original
stabilizer and module, their bracket and action laws, and injectivity
on the module. Apply the computed double-bracket projector to a vanishing
sum. This kills the module term and recovers the stabilizer term. Acting
on the module basis now forces all three free stabilizer entries to
vanish. Injectivity gives the remaining d zero coordinates.

The [rank prelude](../../prelude/algebra/sl2_rank.sat) proves over ℚ
and ℝ that a linear functional vanishing on the kernel extends to the
ambient space. Elimination constructs all the needed functionals at
once. Applying the finite rank bound proves d+3 ≤ n. This argument
allows arbitrary additional summands. Inputs of ten through fifteen variables
use one copy and require a three-dimensional stabilizer.

#### Binary quintic and octic

Plain `--prove-input` proves the exact minimum dimension of a simple
extension over ℚ or ℝ. The generated `rootBound` takes the same
hypotheses as `abstractBound`. The option `--bounds` stops at the
intervals 18–36 and 15–24. The option `--classified` also emits
alternative conditional proofs and the fundamental modules of the
two explicit witnesses.

Write Vₖ for the sl₂ string of dimension k+1.

| Polynomial | Natural space for the upper bound | Adjoint strings by highest weight | Minimum |
| --- | --- | --- | ---: |
| [Quintic invariant](tensor_quintic.sat) | V₅ ⊕ 2V₀, symplectic | 10, 6, 5, 5, 2, 0, 0, 0 | 36 |
| [Octic invariant](tensor_octic.sat) | V₄, trace-free endomorphisms | 8, 6, 4, 2 | 24 |

```sh
/tmp/satori discover-extension --prove-input "$D/tensor_quintic.sat" > /tmp/sp8.sat &&
  /tmp/satori --audit --no-cache /tmp/sp8.sat
/tmp/satori discover-extension --prove-input "$D/tensor_octic.sat" > /tmp/sl5.sat &&
  /tmp/satori --audit --no-cache /tmp/sl5.sat
```

#### Binary forms of degrees 12 and 14

| Invariant | Witness | Adjoint strings by highest weight | Interval with `--bounds` | Minimum |
| --- | --- | --- | --- | ---: |
| [Cubic in 13 coefficients](tensor_dodecic.sat) | sl(V₆) | 12, 10, 8, 6, 4, 2 | 16–48 | 48 |
| [Quartic in 15 coefficients](tensor_tetradecic.sat) | sp(V₇) | 14, 10, 6, 2 | 18–36 | 36 |

Run `ruby "$D/run.rb" --minima /tmp/satori` for all five inputs. Here k is
the degree of the binary form. Its k+1 coefficients are the variables of
the invariant. The solver receives just that polynomial and recovers
the stabilizer and the marked action.

To reproduce the inputs, write the binary form F with binomial
coefficients, so the coefficient of xᵏ⁻ⁱyⁱ is binom(k,i) times the
i-th variable, starting at i = 0. Normalize the r-th transvectant
(F,G)ᵣ by dividing the alternating sum of products of r-th derivatives
by the falling factorials of both degrees.

- For k = 12 the cubic is ((F,F)₆,F)₁₂ / 6. It has 25 monomials.
- For k = 14 take Q = (F,F)₁₂. The quartic is 3(Q,Q)₄ / 2. It has
  108 monomials after expansion.

The initial [string bound](../../prelude/algebra/sl2_gap.sat) uses two
independent strings of lengths k+1 and 3 for any k > 2. The sharp proof
uses the same embeddings. It constructs the simple complex quotient,
then tests the highest tensor slot in its defining representation.

For k = 4t with t ≥ 2, the [slot proof](../../prelude/algebra/sl2_carrier.sat)
requires at least 2t+1 coordinates in the linear case, 2t+5 in the
orthogonal case and 2t+4 in the symplectic case (or dimension at least
52). A single block of the wrong parity needs a second copy. Otherwise,
at the borderline sizes the raising recurrence and transpose symmetry
exclude offsets 0 and 2 in an exterior square and 1 in a symmetric
square. For degree 12 the respective cost floors are 48, 55 and 55.

For degree 14 the linear and symplectic cases need at least eight
coordinates. An exterior square on eight would need a diagonal entry,
which vanishes. Thus the orthogonal case needs at least nine. Both
isometry bounds give 36, and the solver realizes the symplectic one.
It checks the raising and weight equations row by row before combining
them with the input maps. This keeps the simplifier from unfolding the
whole action at every coordinate.

[NaturalBracket](../../lib/discovery/natural_bracket.w) takes the string length
from the stabilizer action. For odd k it uses a cross term with the
trivial symplectic plane. For even k it starts with the matrix unit
from the highest to the lowest line of the string of weight k/2.
When k/2 is odd the string preserves an alternating form, and the
matrix unit lies in the symplectic subalgebra.
Repeated commutators with the raising operator, divided by the
coefficients read from the input, give the remaining marked lines.
The solver checks every matrix entry when reducing a commutator.
The printed certificate independently checks a left inverse on H ⊕ V,
the restriction of the bracket, Jacobi and simplicity. No bound on
the height of a bracket coefficient or the number of copies enters
these constructions.

#### Choosing a principal construction

For a single split string of highest weight k, [PrincipalPlan](../../lib/discovery/natural_bracket.w)
counts positive coroots of height k/2 and k/2 + 1 in each exceptional
diagram. For positive even k the difference is the multiplicity of
that string in the principal adjoint character. Odd weights cannot
occur. The comparison uses the dimension of each matching diagram
(rank plus twice the positive count) and the size of the classical
matrix construction. This ranks the available templates. The resulting
bracket still has to pass the direct proofs of the embedding, Jacobi
and simplicity. The input command accepts at most 23 coordinates.

The [degree-16 input](tensor_degree16.sat) is the cubic ((F,F)₈,F)₁₆ / 6.
E₆ costs 78 compared with 80 for the classical linear construction.
Its principal strings have highest weights 22, 16, 14, 10, 8 and 2.
To find the second string, solve the kernel of ad(F) on the normalized
weight −1 space. A lowest vector there can involve several root lines.

**Lower bound for degree 16.** `degree16Grade.rootBound` proves 78 ≤ n
for every finite-dimensional simple competitor carrying the original
embeddings. The earlier slot argument rules out simple complex quotients
below 52. In the [open interval from 52 to 78](../../prelude/algebra/quotient_middle.sat)
the rank equations leave A₇, B₅, C₅ and D₆. Their defining modules have
dimensions 8, 11, 10 and 12. The marked weight 16 requires at least
9 in the linear case, 13 in the orthogonal case and 12 in the symplectic
case. The two orthogonal diagrams can survive a test on the adjoint
weights alone.

At dimension 52 the quotient has type F₄. To rule this out Satori
proves the following restriction theorem for **every** marked weight
k > 2. Let Vₖ denote the string of highest weight k and dimension k + 1.
For a rational or real source, [`branch.link.rat` and `branch.link.real`](../../prelude/algebra/restriction_link.sat)
restrict the adjoint character of the simple complex quotient to the
given sl₂. It contains V₂ and Vₖ. The remaining strings have a single
sorted list of dimensions adding up to dim(quotient) − (k + 4).
The same list works for every real test function on the weights.

1. Project the source strings into the quotient. They span it, though
   some may disappear or become dependent. [The string proof](../../prelude/algebra/restriction_strings.sat)
   first reserves the triple. The marked head survives because its
   weight differs from 2, 0 and −2. Raising proves independence of
   each new string modulo the span already taken. Select the largest
   surviving head and repeat by induction on the remaining dimension.
2. [Finite interpolation](../../prelude/algebra/restriction_spectrum.sat)
   shows that the sum of a test function over the spectrum is independent
   of the eigenbasis, including repeated eigenvalues. `torus.f4Moments`
   constructs a Cartan containing the same H and identifies its 48 roots.
   [`branch.character`](../../prelude/algebra/restriction_moments.sat)
   equates the string and root sums for every test function vanishing
   at zero, so the four Cartan directions contribute nothing.
3. Apply this to x² and x⁴. The [polarized identity](../../prelude/algebra/f4_quartic.sat)
   checks all 256 choices of four columns of the F₄ inventory and
   proves 108 M₄ = 5 M₂² by multilinearity. For a string of dimension d
   the scaled moments are 3 M₂ = d(d² − 1) and 15 M₄ = d(d² − 1)(3d² − 7).
   After removing V₂ and V₁₆ the remaining dimension is 32. The
   [partition proof](../../prelude/algebra/f4_moments.sat) rules out
   every list. Evaluating the weights directly in Ruby gives a minimum
   absolute residual |108 M₄ − 5 M₂²| of 17,216 over 8,349 partitions.

[`f4.noMarked`](../../prelude/algebra/f4_restriction.sat) closes the
last case. The separate [weighted diagram census](../../prelude/algebra/f4_weighted.sat)
checks 81 labelings under a weighted diagram hypothesis. The sharp
bound uses only the moment argument and derives its restriction data
from the embeddings.

The [dimension-78 quotient theorem](../../prelude/algebra/quotient_e6.sat)
uses the oriented double edge for B₆ and C₆ and the two arms of length
two for E₆. [The generated models](highest_e6.w) give dimensions 13, 12
and 27 respectively. The E₆ action needs no self-pairing hypothesis.
For the concrete bracket, `--classified` finds its dual by negating
the lowest weight, extends both actions through the commutator paths
and constructs their perfect invariant pairing.

#### Binary form of degree 22

The [input](tensor_degree22.sat) is the quartic 3(Q,Q)₄ / 2, where
Q = (F,F)₂₀ in the normalization above. The 23 coefficients of F are
the only inputs. The expanded polynomial has 278 monomials.
F₄ and E₆ both contain a principal string of weight 22. F₄ wins the
dimension comparison, 52 against 78.

1. [Highest-weight synthesis](../../lib/discovery/highest_certificate.w) finds
   the smallest nontrivial F₄ module using the Weyl product. Its 26
   coordinates consist of 24 short-root lines and two zero-weight
   coordinates. [PrincipalBracket](../../lib/discovery/natural_bracket.w) closes
   the positive and negative simple generators separately under
   commutators and retains independent matrices. Together with the
   four coroots they give 52 basis matrices.
2. Solve Aᵀc = 2·1 for the Cartan matrix A. Take E = ∑ Eᵢ / 22,
   F = ∑ cᵢ Fᵢ and H = [E,F] in the normalization of the input.
   From the kernel on the lowest weight space,
   apply E with the scale at each step taken from the source action.
   A left inverse recovers all 26 marked coordinates. The bracket
   certificate checks restriction, Jacobi and simplicity directly.
3. For any highest weight k ≥ 18, [`carrier.high`](../../prelude/algebra/sl2_carrier.sat)
   rules out dimension below 52. A linear or symplectic slot requires
   at least ten defining coordinates. An orthogonal slot on ten would
   need a nonzero highest diagonal entry in an exterior square. The
   raising equation and skew symmetry exclude it.
4. If the source has dimension 52, the same lower bound forces the
   simple complex quotient to have dimension 52. The rank equations
   force the middle double bond of F₄. [`torus.f4`](../../prelude/algebra/quotient_f4.sat)
   transfers the synthesized action and symmetric pairing to the
   quotient. The generated `minimumModel` theorem adds only the equality
   n = 52 to the input hypotheses.

The benchmark independently recovers the adjoint strings 22, 14, 10
and 2. The elementary interval from `--bounds` is 26–52. The ordinary
`--prove-input` run proves **52** and supplies the equality case.

With `--classified`, [FundamentalCertificate](../../lib/discovery/fundamental_module.w)
also reconstructs the 26-dimensional representation on the concrete
bracket. The solver searches again with the Cartan matrix in the
discovered order. It checks all 52 operators, irreducibility and the
invariant symmetric form. Only this defining module is requested for
F₄. The other fundamental dimensions are 52, 273 and 1,274.

#### Common proof and the quintic and octic refinements

**From abstract simplicity.** The generated `marked` theorem recovers
a triple e, f, h and a live highest vector x of weight k from the
original bracket and action. The hypotheses of `abstractBound` give
the input embeddings, finite dimension and `sl2.Lie`. The latter
expresses simplicity by closure of any nonzero ideal under linear
combinations and bracketing. The [adjoint proof](../../prelude/algebra/sl2_gap.sat)
works over ℚ and ℝ. The action of h is nonzero, so the trace of its
square gives a nonzero Killing form. Simplicity kills its radical.
An odd highest weight pairs trivially with its own lowest line,
forcing a second six-string in the quintic. This accounts for 12
dimensions there and a single nine-string accounts for 9 in the octic.

Suppose fewer than six more dimensions are available. The
[rank argument](../../prelude/algebra/sl2_multiplicity.sat) forces
the weight-two highest line to be spanned by e and excludes all
other highest weights ≥ 4 except k. Take a paired highest vector y
with K(y,Fᵏx) ≠ 0, where F = ad f. For k = 8 we can take y = x
since a second nine-string cannot fit. The brackets [y,Fʲx] vanish
through j = k−2 by induction on the weight, with the weight-eight
overlap killed by alternation. At j = k−1 the bracket is a nonzero
multiple of e by invariance of K. Moving two lowering operators
to the first slot gives [F²y,Fᵏ⁻³x]. Both factors commute with Fx,
contradicting [e,Fx] = kx by Jacobi. This proves the two lower endpoints.

**Dimension of a representation.** In either mode the generated
[`linearBound`](../../prelude/algebra/sl2_linear.sat) applies to any
nontrivial representation of a competing simple Lie algebra. Its
kernel is zero by simplicity. A complex space of dimension r is
encoded by 2r real dimensions and a commuting real-linear operator
J with J² = −1. No invariant form or real basis for the complex action
is required.

Write T for the image of the marked vector of weight k. Pick a string
Vₐ on which T acts nontrivially and the first index i with TFⁱx ≠ 0.
Since T commutes with the raising operator, TFⁱx starts a string Vᵦ
with b+2i = a+k. In particular a+b ≥ k. At k = 5 the two strings have
opposite parities, so all their weights are distinct and r ≥ 7.
At k = 8 at least one has length ≥ 5. The independence proof separates
weights by polynomials in H. With J present each surviving line
supplies two independent real coordinates. Under the additional
type A inequality r² ≤ n+1, `linearCost` gives n ≥ 48 and n ≥ 24.

**From a representation.** The extra `representationBound` theorem
uses [`carrier.Model`](../../prelude/algebra/sl2_realization.sat).
It requires a nonzero bilinear Lie action on a real space of dimension r.
For each triple, the space carries a nondegenerate pairing invariant
under the raising operator and coroot. The allowed costs are r² ≤ n+1,
or a preserved symmetric pairing with r² ≤ 2n+r (also r = 7 at n ≥ 14),
or a preserved alternating pairing with r²+r ≤ 2n.
The representation kernel is an ideal, so every nonzero vector acts
nontrivially. Satori finds two strings detecting a nonzero entry,
derives the tensor recurrences from the commutator and proves the
parity and multiplicity constraints by rank. This gives
`carrier.from_simple` without a supplied weight basis or decomposition.

**Constructing a compatible form.** [`pairing.exists`](../../prelude/algebra/sl2_form.sat)
derives the exact `string.Form` interface for every finite-dimensional
real split sl₂ action. The proof constructs dual coordinates on each
string and puts alternating signs along the opposite diagonal of the
Gram matrix. Simplicity of each string permits adjoining it whenever
the next frame vector lies outside the current sum. Projection onto
the two disjoint summands transports the two forms to their direct sum.
The theorem proves nondegeneracy and the two skew-adjoint identities
for F and H. In `carrier.action` these operators are −R(e) and −R(h).
It imposes no global symmetry type on the resulting pairing.

The conditional proof `smallBound` uses `abstractBound` first.
Only a hypothetical competitor of dimension **18–35** for the quintic
or **15–23** for the octic needs to supply a representation. The
type A branch accepts a nonzero real or complex action with r² ≤ n+1.
The real branch accepts that cost or a single preserved nondegenerate
form with the isometry cost above. `pairing.model` produces
`carrier.Model` from the real data. Existence of an action meeting one
of these budgets in the remaining interval is a hypothesis of this
particular route. The complex quotient argument below avoids it.

**From matrix coordinates.** The separate `classifiedBound` assumes
[`carrier.Matrix`](../../prelude/algebra/sl2_carrier.sat) for every
triple. The hypothesis concerns the ambient action on all vectors,
independently of k. For the selected nonzero coordinate (i,j) in
a tensor of strings Vₐ and Vᵦ, `carrier.detect` derives
a+b = k+2i+2j from the diagonal action. Unit raising coefficients
give z(i+1,j)+z(i,j+1)=0. The prelude then proves the following.

* Weight five needs two different strings of opposite parity.
  Their combined size is at least seven. The orthogonal case
  requires a second odd string, costing at least two more dimensions.
  The symplectic case requires a second even string, costing at
  least one. The three dimension floors are 48, 36 and 36.
* Weight eight needs ten dimensions on distinct strings. On a single
  string, trace-free endomorphisms need at least five dimensions.
  Below ambient dimension 24, the orthogonal natural space has at
  most seven dimensions and the symplectic one at most six. In the
  exterior square the remaining possible offsets i+j are 0 and 2.
  The diagonal vanishes by skew symmetry and the raising equation
  kills its neighbors. In the symmetric square the remaining offset
  is 1, where the two equal coefficients sum to zero.

##### Constructing a simple complex quotient

All three modes prove `simpleQuotient` for the original inputs over ℚ
and ℝ. No projection, ideal, representation or classification result
is a premise. The proof of existence uses classical choice. It gives a
presentation by representatives modulo an ideal. It does not compute
an ideal numerically for an unspecified competitor.

1. [Scalar extension](../../prelude/algebra/sl2_scalar.sat) takes the
   finite frame supplied by `sl2.Dimension`, pads coordinates past n
   with zeros and extends the bracket by two finite complex sums.
   The frame expansion proves bracket preservation on source vectors.
   Bilinearity extends skew symmetry and Jacobi to all complex vectors.
2. [Elimination](../../prelude/algebra/sl2_quotient.sat) counts the
   nonpivot columns of each proper ideal. Choose an ideal P minimizing
   this count q. Strict containment would introduce a pivot, proving
   maximality. Reducing the pivot columns from highest to lowest gives
   unique representatives. The proof checks that reducing before or
   after bracketing gives the same representative.
3. The inverse image of P is an ideal of the source. If it contained
   any nonzero vector, simplicity and complex spanning would make P
   the entire complexification. The marked bracket [h,v] = kv survives
   because k is positive and v is nonzero. This proves that the quotient
   is nonabelian. The prelude also proves its center is zero and its
   brackets span it.
4. [Real descent](../../prelude/algebra/sl2_descent.sat) proves q = n
   or 2q = n. If P is nonzero, its imaginary projection is a nonzero
   ideal of the real algebra. Hence it is surjective. P and its conjugate
   sum to the complexification, intersect trivially and commute.
   Conjugation preserves the pivot positions, and the
   [dimension argument](../../prelude/algebra/complex_complement.sat)
   proves that the two codimensions sum to n. This step uses real
   scalars in the source and is absent over ℚ.

**Alternative conditional proof.** With `--classified`, `diagramBound` applies
[`cx.recognition`](../../prelude/algebra/sl2_diagram.sat) only below
complex dimension 36. That premise supplies a reduced connected
diagram with positive Cartan data, the correspondence between diagram
families and dimensions, and the existence of the indicated defining
actions with their forms. The independent `rootBound` derives the
required structure from the quotient directly. For background see
[Etingof’s notes, §§23–25](https://live.ocw.mit.edu/courses/18-755-lie-groups-and-lie-algebras-ii-spring-2024/mit18_755_s24_lec_full.pdf#page=127).

The [Cartan inequalities](../../prelude/algebra/sl2_cartan.sat) use
positive integer heights along the arms. Strictly decreasing successive
differences give the determinant inequalities for a multiple edge and
for a three-arm junction. Separate lemmas rule out a cycle, excess
degree and two junctions connected by a path. Given the reduced
diagram, the kernel derives the allowed arm lengths, separates endpoint
and internal double edges, and restricts q to 3, 8, 10, 14, 15, 21,
24, 28 or 35. It retains both B₃ and C₃ at dimension 21. The action
kernel on representatives is an ideal containing P. Nontriviality and
maximality force equality with P, so the marked vector acts nontrivially.

##### Killing form and root spaces

All three modes emit `rootDecomposition` for an arbitrary competitor.
It takes the same Lie algebra, finite frame and marked input maps as
`simpleQuotient`. There is no classification or spectral hypothesis
in this theorem.

1. [Select a quotient frame](../../prelude/algebra/complex_frame.sat).
   The elimination procedure separates any vector outside P by a
   linear functional killing P. Select vectors from a generating
   family, enlarging P one direction at a time. On the way back,
   correct each dual coordinate so the chosen vectors stay unchanged.
2. [Compute the trace](../../prelude/algebra/complex_killing.sat) on
   this quotient. Cyclicity holds even between two different frames.
   For the marked h, the [sl₂ strings](../../prelude/algebra/sl2_killing.sat)
   supply generators with real eigenvalues. If tr((ad h)²) vanished,
   every eigenvalue would vanish.
   The nonzero marked bracket rules this out. Symmetry and invariance
   make the radical an ideal, so maximality of P gives nondegeneracy.
3. [Choose a maximal torus](../../prelude/algebra/complex_cartan.sat)
   containing h by minimizing codimension among subspaces whose joint
   weight vectors span. The diagonal operators on any such generating
   family give another such subspace. Jacobi and the zero center prove
   that its elements commute in the quotient.
4. [Decompose into weights](../../prelude/algebra/complex_roots.sat).
   The Killing form pairs each nonzero class with a vector of opposite
   weight. This gives a functional separating it from every different
   weight space. Brackets add weights. For a nonzero weight the bracket
   of a nontrivially paired opposite pair represents that weight, up
   to the pairing scalar. The zero space is self-normalizing and the
   restricted Killing form is nondegenerate.

**Triangular frames.** All three modes also emit `cartanDecomposition` with
the same premises. For each x in the zero space, the
[orbit argument](../../prelude/algebra/triangular_orbit.sat) finds
a polynomial of degree at most n annihilating a joint weight vector
outside the current invariant subspace. That subspace starts at P.
The [fundamental theorem of algebra](../../prelude/algebra/complex_triangular.sat)
gives a root. Synthetic division, including repeated factors, produces
a generalized eigenvector whose shifted image lies in the earlier subspace.
Adjoining its line decreases the remaining codimension.

The [frame construction](../../prelude/algebra/triangular_frame.sat)
preserves the earlier quotient coordinates on the return from recursion.
It extends the diagonal part by the new eigenvalue and proves the scalar
law on every primary space. In particular, the coordinate for each
new line kills an invariant subspace containing its shifted image.
This discharges [`jordan.split`](../../prelude/algebra/complex_jordan.sat).

Satori proves the generalized weight bracket law by
induction on the sum of the two chain lengths. It derives the derivation
law and trace identities for the diagonal part. The [inner derivation
proof](../../prelude/algebra/complex_inner.sat) represents the functional
y ↦ tr(D ad y) by the Killing form and uses cyclicity to recover D as
an adjoint. Maximality places the representing element in the torus.
Polarization on its orthogonal complement inside the zero space proves
that the zero space equals the torus. This proves the abelian and
self-normalizing properties of a Cartan subalgebra. See also
[Etingof, §19](https://live.ocw.mit.edu/courses/18-755-lie-groups-and-lie-algebras-ii-spring-2024/mit18_755_s24_lec_full.pdf#page=102).

**Roots and strings.** The [string proof](../../prelude/algebra/complex_strings.sat)
bounds occupied weights using the frame. For opposite vectors x and y
paired by the Killing form, let H = [x,y] and let α be the weight of x.
The raising and lowering identities imply α(H) ≠ 0. Otherwise every
weight would vanish on H and its class would be central. Starting at
both ends of the string through β proves that all weights from
β − lα to β + kα occur and that 2β(H) = (l − k)α(H). The reflected
weight occurs l steps below the top.

[Reducedness](../../prelude/algebra/complex_reduced.sat) uses the
string through zero. Lowering twice from the Cartan gives zero, ruling
out double roots. The midpoint of a string on the same line would
otherwise give a half root or a longer string through zero. Jacobi
then makes each nonzero root space one-dimensional modulo P.
`rs.System` records these lines, finiteness on the Cartan, linearity,
separation, reducedness and integral reflections. The
[metric proof](../../prelude/algebra/complex_euclidean.sat) writes
the trace as a sum of squares on the locus where all root values are
real. It proves strict positivity modulo P and normalizes the coroots
to lie in that locus.

**Simple roots.** [A regular direction](../../prelude/algebra/simple_roots.sat)
is constructed by avoiding one vanishing hyperplane at a time. Its positive
roots that cannot be expressed as sums of two positive roots are simple.
Induction by least positive height on the finite list of restrictions to
the Cartan gives a generation principle for every positive root.
[Root strings](../../prelude/algebra/root_axes.sat) show that distinct
simple roots have nonpositive integral Cartan entries.

[Elimination](../../prelude/algebra/simple_basis.sat) adds nonnegative
multiples of coroots to clear the other simple roots. Positivity of the
Killing form prevents a zero pivot. Normalizing a surviving pivot gives
a fundamental coweight, which reads off a nonnegative integral coordinate
of every positive root. Pairing it with the Killing form and rescaling
gives the corresponding fundamental weight. The same pivot argument on
two simple roots proves that the product of opposite entries is below
four. Together with the symmetric zero pattern this permits precisely
single, double and triple edges.

[Connectedness](../../prelude/algebra/connected_dynkin.sat) is expressed
by cuts. If two nonempty parts were orthogonal, a shortest positive root
outside both spans would split as a sum across the cut. The root string
also gives the difference. Choosing its positive sign produces a shorter
counterexample. Thus [all roots](../../prelude/algebra/root_partition.sat)
lie on one side or the other. The root spaces on opposite sides commute,
and the centralizer of one side would give a proper ideal larger than P.

**Topology.** The [height construction](../../prelude/algebra/cartan_heights.sat)
pairs the fundamental coweights with the regular element using the
Killing form. The trace is nonnegative on the closed chamber. Subtract
a simple coroot from twice its corresponding coweight, then subtract
the contributions of any distinct neighbors. The remainder stays in
that chamber. This gives positive real heights h satisfying
∑ⱼ (−Aᵢⱼ) hⱼ < 2 hᵢ over any subset of neighbors of i.

The [graph proof](../../prelude/algebra/dynkin_topology.sat) uses strict
concavity along walks that never immediately reverse an edge. It rules
out cycles. Each incident edge consumes more than half the vertex
height, so a fourth neighbor is impossible. A fork or the large entry
of a multiple bond forces a strict peak. From such a peak the set
reachable by descending edges is closed under taking neighbors.
Connectedness forces uniqueness. A multiple bond and two other
neighbors would exceed the height bound at the peak.

The [ordering proof](../../prelude/algebra/dynkin_order.sat) starts
at a maximum of the heights. The first step may be level. After that
every continuation is unique and strictly descends. A least-height
counterexample proves termination without any assumed bound on the
depth. An uphill predecessor is unique, which rules out overlaps.
Connectedness proves coverage. The result gives an indexed traversal
of each side of a path, including the singleton case, or all three
arms of a fork.

The [family proof](../../prelude/algebra/dynkin_family.sat) uses the
actual real heights of the quotient. An arm of length at least k costs
strictly more than k/(k+1) of the center height at its first vertex.
The cases k = 1, 2, 3, 5 exclude the fork triples (2,2,2), (1,3,3),
(1,2,5) and all larger triples in componentwise order. This leaves D
and E₆–E₈. On a path the position and orientation of a multiple bond
distinguish the B and C cases, the central F₄ bond and the G₂ triple
bond. The [node count](../../prelude/algebra/dynkin_rank.sat) appends
each arm to the center without overlap and proves surjectivity from
coverage. Thus the diagram supplies the rank equations, including
when two or three arms have the same length.

**Dimension.** The [rank proof](../../prelude/algebra/quotient_rank.sat)
filters a finite cover without counting two weights that agree on the
Cartan twice. Cutting by an independent coordinate costs exactly one
pivot. The simple roots cut the Cartan down to P. For the remaining
directions, a separating functional for each root line vanishes on
the Cartan and every other root line. The [dimension proof](../../prelude/algebra/quotient_dimension.sat)
shows that their common kernel is the Cartan by eliminating the
values of an arbitrary dual functional on the lines. This proves
q = l + m for rank l and m distinct nonzero roots.

The [inventory proof](../../prelude/algebra/root_inventory.sat)
shows that the roots are precisely the closure of the simple roots
under simple reflections, up to equality on the Cartan. Every
nonsimple positive root has a positive simple coroot label. Removing
that simple coordinate from the chamber functional proves the
reflection stays positive, so induction on height applies. A finite
inventory certificate gives a source for each row, distinguishes rows,
contains the seeds and closes under reflection.

For [ordered A paths](../../prelude/algebra/path_inventory.sat), a
simple reflection transposes two consecutive endpoints. This generates
every oriented interval. Evaluations on the dual basis recover both
endpoints, so the l(l+1) intervals count each root exactly once.
For the other classical subsystems, [the layer sums](../../prelude/algebra/sl2_diagram.sat)
count roots of both signs. At step i, starting with i = 0, the numbers
added are 2i + 2 in A, 4i + 2 in B and C, and 4i in D. The D₂ pair
contributes four roots together. Adding the rank yields l(l+2),
l(2l+1) and l(2l−1), respectively. The benchmark reads each layer
from actual root supports. The executable solver also constructs
the expected A, B, C and D roots in simple coordinates by prefix
sums and matches both signs bijectively against the observed roots.
The benchmark recomputes those labels in ambient coordinates.

For a fixed matrix, the [coordinate checker](../../prelude/algebra/cartan_inventory.sat)
uses minus the Cartan matrix with coroots indexing rows. The first
rows of the inventory are the simple unit vectors. Every later row
has a reflection to an earlier row. Every reflection must have the
claimed target, and the rows must be distinct. Evaluating on the
dual coweights distinguishes the resulting functionals on the actual
Cartan. `diagram.Count` gives both an exhaustive list and its size on
any matching quotient.

**Signed inventories at arbitrary rank.** For B, C and D,
[simple reflections](../../prelude/algebra/signed_roots.sat) exchange
adjacent coordinates. The terminal reflection changes the last sign
in B and C. In D it exchanges the final two coordinates and negates
both. Satori proves closure and reachability of all ±eᵢ ± eⱼ for
i ≠ j, together with ±eᵢ in B and ±2eᵢ in C.
The [enumeration](../../prelude/algebra/signed_count.sat) uses the
order of two distinct indices to distinguish sums from differences.
Diagonal slots encode the extra roots in B and C. Taking both signs
gives 2ℓ² roots in B and C and 2ℓ(ℓ−1) in D.

Adjacent differences determine the coordinates up to a common shift.
The terminal coroot fixes that shift. The
[quotient proof](../../prelude/algebra/signed_inventory.sat) uses this
uniqueness to transport the signed vectors to Cartan functionals.
`diagram.Signed` characterizes every root and proves the count given
the ordered Cartan entries alone. The [benchmark](signed_checks.rb)
also checks this proof at ranks 9, 12, 16, 24 and 32.

**Representations on the quotient.** For any root, the
[rank-one construction](../../prelude/algebra/quotient_fundamental.sat)
normalizes an opposite pair with [x,y] = h. Three functionals killing
P read its coefficients a,b,c. On their span the matrix with rows
(a,b) and (c,−a) respects brackets, has highest weight one, acts
irreducibly and preserves the determinant pairing. In rank one
reducedness leaves exactly two roots. The dimension proof gives
q = 3, so these coordinates cover the entire quotient.

The [adjoint construction](../../prelude/algebra/fundamental_adjoint.sat)
works at any rank. A highest root vector is killed modulo P by every
positive root operator. Its label at a simple root equals the number
of steps down the corresponding string, including a possible step
to zero weight. If only one simple subtraction occurs and no second
step occurs, the labels give a fundamental weight. Irreducibility
follows from maximality of P among proper ideals.

A [second test](../../prelude/algebra/quotient_weights.sat) marks a
row dominating all other rows in simple coordinates with exactly one
unit Dynkin label and all other labels zero. Positivity of the chamber
makes this a highest root. Invariance of the Killing form transfers
its labels to every normalized simple sl₂ triple. The resulting
`diagram.Action` certifies a fundamental adjoint on any matching
quotient, including the tested B types of rank at least three and D types.

**Higher rank.** For a minuscule weight each simple string has at
most two entries. The [solver](../../lib/discovery/fundamental_module.w) visits
each weight once, retaining every lowering edge, including edges
arriving at previously visited weights. A longer string discards the
trial and uses general rational elimination. The
[table theorem](../../prelude/algebra/fundamental_minuscule.sat) derives
the raising, lowering and diagonal actions, their commutators and the
square and triple products used by the Serre relations. A lowering
tree propagates any surviving coordinate. Cartan operators then
isolate one coordinate at a time, proving irreducibility. An
[ordered A path](../../prelude/algebra/fundamental_path.sat) supplies
its natural weight table in every positive rank.

The [weight construction](../../prelude/algebra/quotient_labels.sat)
normalizes the Killing duals of the fundamental coweights. A functional
on the quotient Cartan that vanished on every simple coroot but survived
somewhere else would supply an extra independent pivot, contradicting
the rank calculation. Thus the labels determine the weight uniquely
on the Cartan. The proof realizes the table there and verifies that
every lowering edge subtracts the corresponding simple root. The
generated proofs for minuscule modules use the same row order as
the concrete matrices.

The [complex operators](../../prelude/algebra/minuscule_action.sat)
act on the weight lines of any matching quotient. The diagonal action
kills P. Satori proves the Cartan commutators and identifies [Eᵢ,Fᵢ]
with the action of the coroot of each normalized simple sl₂ triple.
The [pairing](../../prelude/algebra/minuscule_form.sat) is the sum of
cᵦ xᵦ y_{q(b)} over the weight lines. Each lowering edge reverses the
sign cᵦ. For a self-dual orbit, q matches opposite weights and the
sign at the opposite highest weight determines symmetry or alternation.
Otherwise the proof excludes the negative highest weight from the
orbit, the second module has negated labels and q is the identity.
Satori recovers every coordinate from either side of the pairing and
proves invariance by reindexing the sum along each simple reflection.

**Generating the quotient.** The
[root-string proof](../../prelude/algebra/quotient_generators.sat)
starts with one normalized raising and lowering pair for each simple
root. Their bracket equals the corresponding coroot modulo P. For a
root sum u+v, follow the string through v in the direction −u. Lowering
from the top reaches v, and the existence of u+v guarantees one more
live step. A live vector spans its whole root line modulo P. Induction
on positive roots and their negatives recovers every root space.
The coroots determine the Cartan, so the generated subalgebra and P
together span the ambient block.

**Chevalley–Serre relations.** For distinct nodes i and j, the
difference αⱼ − αᵢ cannot be a root. The
[root-string argument](../../prelude/algebra/chevalley_serre.sat)
therefore gives a zero backward length and a forward length of
−αⱼ(hᵢ). One more step kills the vector modulo P, for both raising
and lowering. The generator triples give the diagonal brackets.
The off-diagonal mixed brackets vanish and the coroots act with
the signed Cartan entries. The emitted `diagram.Serre` theorem
ties the exponents to the recovered numbering. The
[transport proof](../../prelude/algebra/faithful_action.sat) also
gives the same vanishing identities for iterated commutators in
every quotient representation.

**Triangular decomposition.** The
[three summands](../../prelude/algebra/triangular_decomposition.sat)
span because the joint eigenspaces span. Regularity identifies height
zero with the Cartan. Adding heights proves bracket closure for each
sign. A nonzero class pairs under the Killing form with a joint
eigenvector, and a nonzero pairing requires opposite heights. Thus a
sum in P has all three components in P.

**Operators on arbitrary bases.** For each minuscule table,
[`walk.construct`](../../prelude/algebra/minuscule_paths.sat) supplies
candidate operators for every quotient frame. An expression carries
its representative and two operators through the same linear
combinations and brackets. A member of P contributes two zero
operators. The [coroot proof](../../prelude/algebra/operator_coroots.sat)
recovers the Cartan matrices from the commutators and gives unused
weight coordinates the zero extension.

[`walk.criterion`](../../prelude/algebra/commutator_paths.sat) proves
that path independence modulo P is equivalent to two checks on the
interpolated operators. They must agree with each generator image
and preserve its bracket with every frame vector. Linearity extends
each generator row to the quotient. Jacobi propagates these rows to
brackets of arbitrary words. Conversely, the frame expansion with
its residual in P is itself a word. Path independence therefore
implies the tests on every frame. Once they pass, the
[extension theorem](../../prelude/algebra/quotient_action.sat) gives
global bracket preservation and invariant pairings. All successful
choices of frame and expressions give the same action on the block
for a fixed choice of normalized generators.

**Descent for minuscule modules.** The
[word reduction](../../prelude/algebra/triangular_words.sat) uses
Jacobi to move opposite generators past pure words. It reduces the
representative and the proposed operator together. On the
[highest line](../../prelude/algebra/minuscule_triangular.sat),
a positive word kills the highest vector and a negative word has
zero top row. The remaining diagonal coefficient agrees with the
fundamental weight, which kills P. Thus every word over the zero
class has zero top coefficient.

This family of operators is stable under simple commutators.
[Induction on the lowering paths](../../prelude/algebra/minuscule_arrows.sat)
first kills the entire highest column and then every column.
Finiteness and zero padding give equality as operators. Perfection
of the pairing forces the second operator to vanish as well.
[Subtracting two paths](../../prelude/algebra/representation_descent.sat)
now gives path independence. For a checked minuscule table with
matching Cartan entries, `diagram.Descends` discharges the generator
tests on every frame and proves uniqueness for fixed generators.
Each action is faithful on the quotient. A simple generator acts
nontrivially on the highest edge, so the kernel is a proper ideal.
Maximality forces it to equal P. For the dual module with negated
labels, the opposite generator witnesses nontriviality.

**Highest-weight descent.** A [local table](../../prelude/algebra/highest_matrix.sat)
gives the simple raising and lowering matrices Eᵢ and Fᵢ and a list of
Cartan labels. Several coordinates may carry the same label. Each basis
vector after the first has a lowering predecessor. A second certificate
recovers coordinate b of any vector from coordinates j < b of its
images under the Eᵢ. For the A₂ adjoint, the two zero-weight coordinates
use coefficients −1/3 and 2/3 in opposite orders.

The [triangular reduction](../../prelude/algebra/triangular_letters.sat)
works with arbitrary simple arrows. A linear combination of fundamental
projections [reads the highest coefficient](../../prelude/algebra/highest_words.sat).
For words over the zero class, all highest columns form a set closed
under raising with first coordinate zero. Induction using recovery
annihilates that set. [Cyclic lowering](../../prelude/algebra/highest_descent.sat)
then annihilates every column. The resulting quotient action is
independent of all bracket paths. A nonzero label makes it faithful.
Skew adjointness on the generators propagates to the whole action.

[Irreducibility](../../prelude/algebra/highest_simple.sat) uses strict
upper triangularity of raising in the discovered order. A nonzero
invariant subspace contains a nonzero vector killed by every Eᵢ.
Recovery forces this vector onto the highest line. Lowering and
linear combinations give the entire block. For any joint weight w,
the eigenspace consists of vectors supported on coordinates labelled w.
Exactly those coordinates give pivots, so the multiplicity plus the
codimension of the eigenspace equals the model dimension.

**Weyl characters.** Write A(u) for the signed sum of monomials
over the Weyl group. [The character proof](../../prelude/algebra/weyl_character.sat)
shows A(ρ)χ = A(λ + ρ) for every evaluation satisfying `wc.Action`.
This includes points where division by A(ρ) would fail. It uses
multiplicativity, sign reversal by simple reflections and generation
from the identity. The [search](../../lib/discovery/weyl_character.w) builds
an involution on the spectrum for each simple reflection, matching
copies of repeated weights by index. This proves invariance of χ
and gives the translation law A(u)χ = ∑μ A(u + μ) at arbitrary u.
[`wc.tensor`](../../prelude/algebra/weyl_pieri.sat) applies it to
u = λ + ρ when the other factor satisfies `wc.Formula`.

To cancel every shifted row except the highest, reflect a negative
Dynkin label until reaching a wall or the dominant chamber. A wall
gives an odd word fixing that row by conjugation. Pair regular rows
with the same dominant endpoint and opposite path parity. Satori checks
the involution, every edge and both endpoints without enumerating the
group. Existence of these certificates for every irreducible module
remains open.

Two families have direct proofs. For every rank-one string of highest
weight n, `wc.rankOne` pairs the shifted rows b and n + 1 − b for b > 0.
For an abstract minuscule table, `wc.minuscule` constructs the reflection
permutations from closure and distinctness. The parent of each nonleading
row supplies a wall. This covers the natural representation of type A
in every positive rank via `wc.natural`.

For a minuscule factor and any dominant integral λ, every nondominant
λ + μ has some coordinate −1. Adding ρ places it on a wall, so only
dominant sums contribute. `wc.pieri` proves this rule and `wc.square`
specializes it to the tensor square. The generated proof checks which
rows survive, their integral labels, their individual Weyl products
and their total dimension. For E₇ these give 1 + 133 + 1,463 + 1,539 = 56².
The result is a character identity. Constructing the corresponding
invariant subspaces of the tensor square remains separate work.

**The E₇ module.** With the branch at node 2 and the leaf numbered 6,
the search finds (0,0,0,0,0,1,0). All 56 weights lie in one orbit.
[The support proof](../../prelude/algebra/highest_paths.sat) bounds
the columns of mixed commutators by their two possible paths and
checks both supports of the signed permutation pairing before
recovering the dense equations. [The quotient proof](../../prelude/algebra/quotient_e7.sat)
forces E₇ from dimension 133 and realizes the faithful symplectic
action on any matching quotient.

**Weyl dimensions.** [The proof](../../prelude/algebra/weyl_dimension.sat)
uses the principal character χ(q) = ∑ qʰ, where each basis coordinate
appears at its lowering depth h. For each positive coroot β write
a = ⟨λ + ρ, β⟩ and b = ⟨ρ, β⟩. The specialized character identity is
χ(q) ∏(qᵇ − 1) = ∏(qᵃ − 1). Substitute q = m + 1. Induction writes each
factor as m(a + mt) or m(b + mt), and χ as d + mt for some natural t.
After cancelling the common power of m, the two sides have remainders
d ∏ b and ∏ a. Taking m larger than both forces equality. The generic
proof assumes the specialized identity and proves it for all A₁ strings.
The finite `--weyl` proof checks one such integer specialization directly,
including repeated weights. [Sparse rows](../../prelude/algebra/highest_sparse.sat)
reduce a matrix product to a lookup only after checking the index bound
and every other entry in the row.

**From the quotient to the sharp bound.** The generated `rootBound`
applies the theorem [`torus.recognition`](../../prelude/algebra/sl2_diagram.sat)
only below complex dimension 52. This cap enters at the construction
of a defining representation. The separate `torus.catalog` theorem
constructs the numbered layout and exact root inventory at arbitrary
rank, with the dimension given by the root count plus the rank.
For five of the six sharp bounds here, quotients above 52 suffice by
dimension alone. The degree-22 equality case uses the separate F₄
model. Degree 16 uses the additional interval and restriction proof above.

1. From [`diagram.Structure`](../../prelude/algebra/quotient_structure.sat),
   [`number.order`](../../prelude/algebra/dynkin_numbering.sat) constructs
   a permutation of the vertices. It joins two arms across the center,
   placing the remaining leaf last for a fork. It checks the full
   directed matrix, including the orientation of every multiple bond.
   [`number.quotient`](../../prelude/algebra/quotient_numbering.sat)
   permutes the simple roots, coroots and dual coordinates together.
2. The [classical formulas](../../prelude/algebra/dynkin_classical.sat)
   identify the path and signed inventories. The
   [exceptional tables](../../prelude/algebra/exceptional_inventory.sat)
   certify 12, 48, 72, 126 and 240 roots for G₂, F₄, E₆, E₇ and E₈.
   The F₄ path starts at the short end, reversing the benchmark order.
   Adding the rank leaves A₁–A₆, B₂–B₄, C₃–C₄, D₄–D₅ and G₂ below 52,
   counting B₂ and C₂ once.
3. [`torus.read`](../../prelude/algebra/sl2_diagram.sat) selects a
   [checked highest-weight model](../../prelude/algebra/highest_small.sat)
   of complex dimension d between 2 and 10 with the required pairing.
   The [generator](highest_models.w) searches by dimension and form.
   It needs no prior choice of highest node.
   [`chart.extend`](../../prelude/algebra/highest_coordinates.sat) adds
   one complex coordinate at a time. The resulting product has real
   dimension 2d and a proved inverse to the padded coordinate map.
   Transporting multiplication by i and the action to this space lets
   the proof apply the dimension inequalities to the marked vector.

**Concrete upper bounds.** On the discovered C₄ and A₄ brackets the
[solver](../../lib/discovery/exceptional_discovery.w) searches in simple coroot
coordinates along (1,b,b²,…). For b greater than twice the maximum
absolute weight coordinate, signed base-b expansions are unique.
The first successful b separates all roots from each other and zero.
The inverse eigenvalue equations recover every root component from
the regular adjoint. The inverse coroot matrix recovers the rest
from the torus, identifying the centralizer directly. The sum of
products of the eigenvalues gives the restricted Killing form.

The [diagram solver](../../lib/discovery/root_discovery.w) transports the unit
vectors of the simple roots through every reflection orbit. Different
paths to the same root must give identical integer coordinates.
Summing the positive columns gives a height vector h with A h = 2·1
for the Cartan matrix A. The generated `cartanHeight` proofs check
these equations against the weight functions. A multiple edge of
product t cuts a path into lengths a and b satisfying
t a b < (a+1)(b+1). At a fork, the three fractions a/(a+1) sum to
less than two. [`dyn.finite`](../../prelude/algebra/sl2_diagram.sat)
derives the allowed families at arbitrary rank from the positive
path or fork witnesses. The solver reads the B/C orientation from
the two directed Cartan entries.

| Bracket | Regular element | Zero space dimension | Distinct nonzero weights | Cartan Gram determinant |
| --- | --- | ---: | ---: | ---: |
| C₄ | (1, 4, 16, 64) | 4 | 32 | 160000 |
| A₄ | (1, 3, 9, 27) | 4 | 20 | 50000 |

**Fundamental modules.** The [constructor](../../lib/discovery/fundamental_module.w)
starts with a unit Dynkin label at each node. At a candidate lowering
step Fᵢv, all the images EⱼFᵢv are available from the preceding level by
the commutator relation. Exact elimination on the joint image identifies
dependent words within each weight space, including spaces of multiplicity
greater than one. The [operator solver](../../lib/discovery/operator_paths.w)
builds a shared basis of commutator words by exact sparse elimination.
It starts with the ideal and the normalized raising and lowering
vectors. Each independent word enters the queue once. Each dependent
word, including a zero bracket, becomes an operator identity to check
for every module. The solver compares the recovered diagonal action
with the independently computed coroot coordinates and emits the full
bracket identities for arbitrary inputs. The
[independent replay](operator_checks.rb) changes both the generator
and pivot order before checking all eight actions.

A short product of raising operators isolates the highest line. The
[orbit proof](../../lib/discovery/simple_ideal.w) shows that the image generates
the whole module and that the functional detecting it generates the
whole dual. These facts prove irreducibility. Matching a highest vector
with an opposite lowest vector and propagating the pairing along lowering
paths finds the dual module. The emitted proofs verify invariance and
recover the coordinate pairing by an explicit inverse.

| Bracket | Fundamental dimensions in diagram order | Invariant pairings |
| --- | --- | --- |
| C₄ | 8, 27, 48, 42 | Alternating on 8 and 48, symmetric on 27 and 42 |
| A₄ | 5, 10, 10, 5 | Nodes 1 and 4 are dual, as are 2 and 3 |

These proofs concern the two reconstructed brackets. No dimension or
matrix for their fundamental modules is supplied to the search.

##### Excluding the remaining dimensions

The generated `factorBound` proves **36 ≤ q ≤ n** for the quintic and
**24 ≤ q ≤ n** for the octic, where q is the complex dimension of
one quotient and n is the source dimension. The proof uses the original
input maps. It accepts a projection that preserves the ground-field
linear combinations and bracket, and
[`factor.Natural`](../../prelude/algebra/sl2_factor.sat) on the quotient.
It needs neither a real defining representation of the source nor a
decomposition of its adjoint representation.

* The projected vectors and their imaginary partners give 2n spanning
  columns, possibly redundant. The quotient has a real frame of size
  2q. Applying the frame to the columns proves q ≤ n. If the restricted
  action were zero, complex linearity would make it vanish on all 2n
  columns, contradicting nontriviality on the quotient. Simplicity of
  the source now gives faithfulness.
* In type A, the linear bound gives q = r²−1 ≥ 48 or 24. For isometries,
  [the complex string proof](../../prelude/algebra/sl2_complex.sat)
  uses the real part K of a complex bilinear form. Multiplication by i
  satisfies K(Jx,y) = K(x,Jy). An imaginary partner contributes a second
  real string because the two probes have determinant −(t²+s²) with
  t nonzero. Polarization proves both components of the wrong-parity
  self-pairing vanish. A second complex string then has to fit.
* If only one complex copy fits, the proof subtracts the unique complex
  multiple matching two dual coordinates. A live residual would give
  four independent real strings. Commuting J through the action gives
  the required transposition sign even when the two heads differ by a
  nonreal scalar. This derives the hypotheses of the same tensor test
  used for real isometries.

`rangeBound` first applies the unconditional bound. Its only additional
premise is the existence of one classified quotient for a competitor
in **18–35** or **15–23** respectively. It also accepts a quotient of
dimension at least 52, which the rank comparison immediately excludes.
No classification axiom has been added to the kernel.

For the separate `rangeBound` interface, the images of a source basis
span the quotient over ℂ. Taking their real and imaginary multiples
gives the columns in `factor.span`, with coefficients obtained by
choosing a basis among the columns. The newer `diagramBound` uses
the quotient presentation directly.

By [classification](https://prclare.people.wm.edu/m410f23/FH_lecture_21.pdf)
and the [dimension formulas](https://nair.ccny.cuny.edu/LectureAG.pdf#page=143),
the classical factors have their usual defining actions with
q = r²−1, r(r−1)/2 or r(r+1)/2. The exceptional factors have q ≥ 52
except for [G₂ inside SO(7)](https://math.ucr.edu/home/baez/octonions/octonions.pdf#page=36),
which has q = 14 and r = 7. The real part of each nondegenerate
complex bilinear form is nondegenerate since testing against both y
and iy detects both components. These facts supply the witnesses for
`rangeBound`.

An independent [character check](carrier_checks.rb) enumerates partitions
of the natural dimension subject to the invariant form parity rule.
It counts the weights in the tensor square, symmetric square or exterior
square and subtracts the multiplicity at k+2 from that at k. A second
check covers every q ≤ n in the two ranges using the complex simple
types A₁, A₂, B₂, G₂, A₃, B₃, C₃, A₄, D₄ and A₅. It checks 141
dimension and type pairs for the quintic and 51 for the octic.

The second check enumerates [weighted Dynkin labels](https://www.math.uzh.ch/sepp/magma-2.18.5-cr/html/text1055.htm)
in {0,1,2} once per possible factor type. Evaluating both signs of
each root and including the Cartan subalgebra gives the adjoint
weights. They must contain both the triple and the marked string,
with even multiplicities for odd strings. Of 516 quintic labelings,
ten pass this test (three A₄, three D₄, four A₅). Of 111 octic
labelings, one passes (B₃). None give a possible defining character.
For example B₃ with labels (0,2,2) gives weights 4,4,2,0,−2,−4,−4.
Two strings starting at 4 would require at least two copies of 2.
At the endpoints the same tests accept so₉ and sp₈ for the quintic
and sl₅ for the octic. This diagnostic is independent of the kernel
proof, which does not enumerate labels.

##### Unitary competitors

The statement that *every* competitor admits a real representation
within the `carrier.Model` budget is false. The following two
competitors contain the marked triple and module.

| Input | Simple real algebra | Ambient dimension | Complex defining dimension | Minimum nontrivial real dimension | Largest real dimension allowed by the budget |
| --- | --- | ---: | ---: | ---: | ---: |
| Quintic | su(4,3) | 48 | 7 | 14 | 10 |
| Octic | su(3,2) | 24 | 5 | 10 | 7 |

[UnitaryCertificate](../../lib/discovery/unitary_certificate.w) compresses the
marked matrices, retaining one trivial line in the odd case. It solves
AᵀB + BA = 0 on the irreducible block. A symmetric B gives the real
part of a Hermitian form G, and an alternating B contributes iB.
The trivial line has norm one. It tries the skew-Hermitian projections
of X and iX, retaining a projection with a left inverse on the full
marked space. The emitted proofs check recovery, the bracket and
module restrictions, trace zero, Hermitian symmetry, invertibility
and preservation of G. The [independent harness](carrier_checks.rb)
checks G² = I and trace G = 1, hence the signatures in the table.
It closes the real span of the generators under commutators, reaching
the full dimension in each case.

The identification of these algebras as simple real forms of slᵣ(ℂ)
uses [Etingof, §§40–42](https://live.ocw.mit.edu/courses/18-755-lie-groups-and-lie-algebras-ii-spring-2024/mit18_755_s24_lec_full.pdf).
The real representation minima use [Ólafsson and Quiroga-Barranco,
Lemma A.1](https://archive.intlpress.com/site/pub/files/_fulltext/journals/ajm/2017/0021/0005/AJM-2017-0021-0005-a005.pdf#page=27)
and complete reducibility. These results are external. The kernel
theorem `linear.no_model` takes the real minimum as an explicit premise
and rules out every cost branch. Both examples attain the sharp
representation bounds over ℂ. Neither lies strictly below the known
extension dimension. The quotient argument accommodates both real
forms via their complex defining actions.

#### The binary cubic

For the displayed inputs the final theorem `sourceBound` proves 14 ≤ n.
The competitor provides a simple Lie algebra over ℚ or ℝ with a finite
dual frame of size n and linear maps A and Z preserving the original
stabilizer bracket and its action on the input module. The proof needs
injectivity only on Z. The conclusion places no restriction on other
summands.

**Checking arbitrary bases.** The [transport proof](../../lib/discovery/sl2_transport.w)
maps each computed generator M back by C M C⁻¹ for module chart C.
Reading the original free entries gives a separate three-dimensional
chart. The checker verifies both inverses and both intertwining identities
on arbitrary vectors. Pulling back linear functionals through the two
charts keeps the subsequent argument independent of their coefficients.
The theorem `basisBound` quantifies over arbitrary bracket and action
tables related to the computed ones by such linear maps, including real
changes of basis over ℝ. It derives the triple, padding, nonzero vector
and action hypotheses of [`simpleBound`](../../lib/discovery/metric_gap.w).
`sourceBound` instantiates those maps with the discovered charts.

**Representation theory.** The [sl₂ prelude](../../prelude/algebra/sl2.sat)
derives dependence of operator powers by eliminating the matrix entries
in an arbitrary frame. Since the commutator with the coroot acts on
Eⁱ with weight 2i, the first dependent power of E vanishes. The same
argument applies to F. If Eʳ⁺¹x = 0, commuting Eʳ⁺¹ through F shows
that Eʳx is a sum of highest vectors of weights at least r. The
raising formula lifts each of these through Eʳ. Subtracting the lifts
reduces the exponent and proves that highest-weight strings span.

The [complete reducibility proof](../../prelude/algebra/sl2_complete.sat)
shows that a nonzero vector of a string generates the entire string.
Raising by the last nonzero coefficient's index isolates its head.
Starting with an arbitrary invariant subspace, select a vector basis
from the union of strings. Whenever the next vector is missing, add its
whole string to the complement. Simplicity makes this a direct sum.
The theorem `sl2.complement` proves existence of the invariant
complement. The cubic calculation only needs the spanning result.

**From the input to the metric.** The [cubic prelude](../../prelude/algebra/sl2_cubic.sat)
applies the representation theorem to the adjoint action. Selecting a
weight basis makes the squared coroot trace a sum of squares. The
nonzero input vector of weight −3 forces this trace to be nonzero.
The Killing pairing K is normalized on the coroot. Its radical is an
ideal, so simplicity gives a vector pairing nontrivially with the input
vector. The pairing kills every lowered vector and can only detect
weight 3. Thus some string has a weight-three head with nonzero
pairing. Normalize that head and lower three times. The search
transports the result using the input's rational edge coefficients.

Elimination now recovers the symmetric pairing on the eight module
slots. Weights separate the three even stabilizer directions from the
odd slots. The proof checks eleven inverse coordinates and subtracts
their projection. [Symmetric elimination](../../prelude/algebra/orthogonal_rank.sat)
on the residual space gives at most two pivots if n < 14. Three
nonzero orthogonal pivots would extend the eleven coordinates to a
rank-fourteen identity. Polarization handles the case where no pivot
is left. Jacobi and invariance force the residual plane to commute
with the perfect stabilizer, for either signature.

There are three invariant alternating forms on the paired block.
Contracting Jacobi with a fourth vector gives equations linear in the
six entries of the symmetric Gram matrix of their residual coefficients.
The search selects six independent equations. For the displayed cubic
they force the matrix with rows (0, 0, −3/10), (0, 3/20, 0),
(−3/10, 0, 0). Its determinant is nonzero, whereas the sum of two
weighted outer products has determinant zero. The generated proof
checks both calculations. A separately verified simple bracket
attains 14. No external classification of Lie algebras is used for
the lower bound.

The `via sl2 strings` report includes the proof in the source basis.
Presentations for which only the metric argument succeeds can still
produce `via metric normal form`.
That weaker `dimensionBound` takes projection and frame data as
hypotheses. Check the scope printed with the result.

### Requiring an output dimension

`--dimension D` restricts constructions to exactly D dimensions. Fix
the displayed stabilizer of dimension m and a module of dimension d.
With r copies and an auxiliary algebra acting faithfully on their
copy space, the auxiliary dimension a satisfies a ≤ r². The emitted
`minimum` theorem proves a lower bound on r from this inequality and
D ≤ m + dr + a. The arithmetic allows all endomorphisms and imposes
no parity assumption. The layout and faithfulness are hypotheses of
the problem. A central extension with extra invisible directions
falls outside it.

For the [six-variable quadratic](tensor_quad.sat) we have m = 15.
Three copies can reach at most 15 + 18 + 9 = 42 dimensions.
`--prove-impossible --max-copies 3 --dimension 45` proves the gap.
At 42 the same test is inconclusive. With `--prove-minimal` the solver
also constructs a witness and checks its size, a nonzero bracket
between the first and last copies, every module action and Jacobi.

| Input | Target D | Algebra | Copies | Auxiliary dimension | Smaller-copy ceiling |
| --- | ---: | --- | ---: | ---: | ---: |
| Six-variable quadratic | 28 | D₄ | 2 | 1 | 22 |
| Six-variable quadratic | 36 | B₄ | 3 | 3 | 31 |
| Six-variable quadratic | 45 | D₅ | 4 | 6 | 42 |
| Five-variable quadratic | 36 | B₄ | 4 | 6 | 34 |

DETOUR tries a split form pairing opposite copies at a common scale
before the unrestricted fit. Jacobi still determines the auxiliary
matrices. If the relative grading is ambiguous, module parity gives
a candidate grading which must pass the same homogeneity checks.
The solver identifies the diagram only after building the bracket.

## Decomposing the tensor square

The [tensor solver](../../lib/discovery/tensor_discovery.w) starts from the action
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
[DETOUR](../../lib/discovery/construction_discovery.w) tries an alternating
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

For a single alternating adjoint projection A, the [mixed search](../../lib/discovery/vector_discovery.w)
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

The [coefficient solver](../../lib/discovery/vector_discovery.w) eliminates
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
of W. By default DETOUR tries one to four copies and charges one per copy and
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
probes are shared between routes. The default fit takes a unique
solution up to scale. With `--height N`, a larger kernel leads to a
search over primitive directions in its free coordinates. The solver
requires nondegenerate C in both cases. For the cubic discriminant and
the three norms the span of R gives H = diag(1,−1),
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

The [conic spec](../../spec/sl2_conic_spec.w) checks 576 signed coefficient
pairs against a small independent search. It checks primitivity, a large
square factor, an obstruction modulo 3 and a string of length five.

The [rational search spec](../../spec/rational_search_spec.w) compares
the primitive directions through height 5 in three dimensions to a
separate grid scan. With two free coefficients at height 3 it checks
all 49 pairs, including exactly 13 solutions of xy = 0.
For x² + y² = 13/961, height 32 fails and height 33
finds x = 2/31 after more than 512 branches. Solving for y gives 3/31,
which has height 34.

The [extension search spec](../../spec/extension_search_spec.w) checks
all 760 primitive directions through height 3 in ten dimensions, forcing
every downstream fit to fail. Of those, 356 fail the trace test,
114 share a failed spectrum by signs and 46 by permutations,
leaving 244 eigenvalue calculations.
It compares the matrix enumerator with an
independent grid scan of the 88 invertible primitive 2×2 matrices through
height 4 up to sign. It also requests a specific normalization of the
zero weight of xz + 7y² and recovers xz + 28y² via the matrix fallback.
Sign reduction cuts the 384 matrices through height 4 to 192.
Permutations reduce that count to 102. All three scans recover the
same 90 distinct rewritten polynomials.
With the cheaper support patterns disabled, it recovers B₃ from a
two-copy coefficient kernel of dimension greater than one.

The benchmark replays thirteen selected theorems twice. Changing a contraction
coefficient breaks stationarity, changing a degree breaks homogeneity,
and doubling the coefficient of [E,F] breaks Jacobi. The direct cases
alter a basis entry, duplicate the alternating projection in place
of the symmetric one, change a mixed bracket coefficient, reverse the
sign of the pure adjoint coefficient after a basis retry and replace
82/27 with 83/27 or −1279/16068 with −1278/16068 in the four-term fits.
Reversing the middle term of the three-copy metric breaks skew symmetry
of the auxiliary action. Doubling the shear breaks its coordinate recovery.
The obstruction tests flip an input cross term in the ellipsoid and
the exchange sign of the discriminant pairing. Each
unmodified theorem must pass and each mutation must yield a polynomial
mismatch on the intended theorem.

## Focused release checks

| Input | Generation and checking | Fresh audit | Generated proofs | Reference checks |
| --- | ---: | ---: | ---: | ---: |
| Binary cubic discriminant | 0.083 s | 0.193 s | 138 | 36 |
| Split quadratic | 0.140 s | 0.256 s | 274 | 57 |
| Triangular substitution | 0.082 s | 0.190 s | 147 | 36 |
| Scaled quadratic with cross terms | 0.153 s | 0.270 s | 287 | 57 |
| Dense substitution | 0.087 s | 0.196 s | 147 | 36 |
| Traceless determinant | 0.146 s | 0.258 s | 226 | 40 |
| Sheared traceless determinant | 0.160 s | 0.278 s | 243 | 40 |
| Paired substitutions | 0.173 s | 0.283 s | 243 | 40 |
| Dense rational eigenbasis | 0.198 s | 0.321 s | 243 | 40 |
| Three-generator direction | 0.312 s | 0.342 s | 243 | 40 |
| Four-generator direction | 0.478 s | 0.357 s | 243 | 40 |
| Five-generator direction | 0.550 s | 0.361 s | 243 | 40 |
| Coupled quartic | 0.183 s | 0.315 s | 420 | 45 |
| Four alternating maps | 0.342 s | 0.457 s | 420 | 45 |
| Factored Jacobi equations | 0.467 s | 0.572 s | 420 | 45 |
| Hidden 3 + 5 | 0.197 s | 0.327 s | 437 | 45 |
| Binary sextic catalecticant | 0.112 s | 0.230 s | 200 | 44 |
| Zero weight in dimension five | 0.127 s | 0.244 s | 275 | 46 |
| Inferred coefficient 2 | 0.125 s | 0.242 s | 275 | 46 |
| One copy, height one | 0.124 s | 0.243 s | 275 | 46 |
| Interchangeable pairs | 0.127 s | 0.242 s | 275 | 46 |
| Two copies, dimension 21 | 0.125 s | 0.246 s | 237 | 59 |
| Six trace obstructions | 0.683 s | 0.978 s | 24 | 7 |
| Discriminant, one copy | 0.114 s | 0.248 s | 47 | 30 |
| Triangular substitution, one copy | 0.117 s | 0.252 s | 56 | 30 |
| Sextic, exclude two | 0.061 s | 0.169 s | 78 | 17 |
| Traceless determinant, exclude two | 0.092 s | 0.200 s | 110 | 19 |
| Discriminant, exclude three | 0.054 s | 0.150 s | 54 | 11 |
| Triangular substitution, exclude four | 0.049 s | 0.164 s | 63 | 11 |
| Discriminant, minimum two | 0.166 s | 0.308 s | 161 | 56 |
| Dense substitution, minimum two | 0.176 s | 0.306 s | 170 | 56 |
| Traceless determinant, minimum one | 0.146 s | 0.260 s | 227 | 40 |
| Sextic, minimum one | 0.109 s | 0.226 s | 201 | 44 |
| Five-variable quadratic, minimum one | 0.131 s | 0.248 s | 276 | 46 |
| Quartic catalecticant, minimum one | 0.075 s | 0.187 s | 159 | 34 |
| Discriminant, mixed exclusion at three | 0.266 s | 0.390 s | 56 | 27 |
| Triangular substitution, mixed exclusion at four | 0.280 s | 0.423 s | 65 | 27 |
| Sextic, mixed exclusion at two | 0.074 s | 0.186 s | 93 | 17 |
| Sextic, mixed exclusion at four | 0.082 s | 0.401 s | 93 | 17 |
| Six-variable quadratic, minimum two at 28 | 0.407 s | 0.458 s | 389 | 71 |
| Six-variable quadratic, minimum three at 36 | 0.351 s | 0.480 s | 469 | 87 |
| Six-variable quadratic, minimum four at 45 | 0.450 s | 0.578 s | 604 | 104 |
| Five-variable quadratic, minimum four at 36 | 0.300 s | 0.434 s | 432 | 83 |
| Six-variable quadratic, exclude up to three at 45 | 0.049 s | 0.154 s | 94 | 13 |
| Traceless determinant, mixed minimum three | 0.570 s | 0.769 s | 736 | 124 |
| Sheared determinant, mixed minimum three | 0.579 s | 0.784 s | 753 | 124 |
| Paired coordinate changes, mixed at 35 | 0.579 s | 0.745 s | 746 | 123 |
| Quartic catalecticant, mixed minimum three | 0.231 s | 0.387 s | 378 | 76 |
| Traceless determinant, singular allowed | 0.415 s | 0.563 s | 321 | 76 |
| Sheared determinant, singular allowed | 0.395 s | 0.548 s | 338 | 76 |
| Paired coordinate changes, singular allowed | 0.406 s | 0.546 s | 338 | 76 |
| Quartic catalecticant, singular allowed | 0.110 s | 0.234 s | 163 | 46 |
| Split binary | 4.899 s | 6.016 s | 1,322 | 259 |
| Split quaternion | 21.507 s | 22.019 s | 2,490 | 442 |
| Split octonion | 100.849 s | 147.680 s | 5,095 | 831 |

The 57 direct cases cover 13,605 generated theorems and 2,537 reference
checks. They ran in 45.551 s on a shared Mac, including startup,
generation, fresh audits, independent checks, mutations, refusal
controls and the separate 35 inference tasks with 42 controls.
The six trace cases share one invocation. Including the
three norm cases gives 22,512 theorems and 4,069 reference checks.
The norm rows retain measurements from an earlier `--exceptional` run.
Load varied considerably, so use paired comparisons for performance.
Four direct inputs and five norm inputs outside the search bounds
must be rejected.

### Timing discovery and replay

The simplifier now checks an entire chain of literal coordinate tests
with opaque branches. It reuses that equation only after comparing each
guard, instantiating the branches with the current terms. A bounded
128-slot cache stores no vector bodies. Named definition rules also
reuse the theorem in scope, with separate entries for head rewriting
and deferred expansion.

For a named coordinate equation with a literal final natural-number
argument, the simplifier first substitutes the index and proves the
selected branch with the vector arguments still free. A 1,024-slot
cache checks the theorem and index on each hit. Instantiating the
result then visits just the selected branch, which saves repeated
work in nested applications. Guards that still depend on a vector
argument remain in the equation. All steps use existing kernel rules.

For a binary definition applied to two free variables, a 512-slot
cache can reuse the checked beta conversion. It verifies the definition
theorem and full term at every hit. Nested applications and polymorphic
definitions still go through the ordinary simplifier.

Run `ruby "$D/run.rb" --compare-tensor BASELINE CANDIDATE` with two
release executables. Add `--higher` before the paths for dimension
targets and mixed exclusions. These groups require byte-identical
certificates. The `--moments` comparison permits a different basis
across releases. It checks each basis against the original polar form
during warmup and requires deterministic output on each release.

After one warmup the runner alternates the order over five timed
pairs. Every timed run includes discovery, startup of both processes
and a fresh audit. Extra reference proofs and refusal controls run
outside that interval. These are medians of sums across each group,
using `--release --no-lto` and the baseline at `88932d5a6`.

| Inputs | Elapsed before | Elapsed after | CPU before | CPU after |
| --- | ---: | ---: | ---: | ---: |
| Cubic, twisted, hidden pair, height five | 2.423 s | 2.412 s | 2.567 s | 2.552 s |
| Dimension 45 and four-copy mixed exclusion | 1.706 s | 1.625 s | 1.846 s | 1.771 s |
| Three changes of basis | 1.234 s | 1.074 s | 1.210 s | 1.055 s |

Inferring the scale from the moment equation cuts end-to-end elapsed
time by 12.9% and child CPU time by 12.8% on the three changes of
basis. Discovery alone fell from 0.203 to 0.129 s for `deepframe`
and from 0.193 to 0.126 s for `swaps`. The four standard cases
stayed within 1% on elapsed and CPU time. The higher-copy pair
improved by 4.8% on elapsed time in this run and by 0.5% in an earlier
five-pair run, so the size of that gain is less certain.

### Permutation reuse

The following measurements predate scale inference.

To measure permutation reuse, we ran the old and new release binaries
with `--height 3 --max-copies 1` in alternating order. Each row gives
the median of five paired runs after a warmup. The search does fewer
spectrum calculations, with little change to end-to-end time.

| Input | Spectra before | Spectra after | Before (40cecd1d2) | With permutations |
| --- | ---: | ---: | ---: | ---: |
| ae + bd + 7c² | 185 | 143 | 256.6 ms | 254.7 ms |
| ae + 2bd + 7c² | 185 | 176 | 260.3 ms | 257.1 ms |

The following unsuccessful searches were measured during the earlier
trace and sign pass using the same paired timing method.
These commands search for a construction and
stop at an obstruction or a height bound. Generating and auditing the
separate certificates is timed above.

| Input | Options | Before (e24797c0a) | With pruning | Outcome |
| --- | --- | ---: | ---: | --- |
| x² + y² + z² + u² | `--height 4` | 48.7 ms | 20.6 ms | Nonpositive trace form |
| Binary cubic discriminant | `--max-copies 1 --height 4` | 56.3 ms | 21.2 ms | Both alternating map spaces vanish |
| ae + 2bd + 7c² | `--max-copies 1 --height 2` | 67.3 ms | 65.2 ms | Bounded miss on 18 split forms |

## Search coverage

By default the general spectrum search tries up to 256 generators and
short combinations first, then continues through height 5. It stops at
4,096 directions or 32 distinct split forms. Each simultaneous
coefficient fit uses height 5 and at most 512 branches. The full matrix
search and enumeration of larger parity kernels require an explicit
height. The optional `--max-copies K` sets the maximum number of copies
of V in a construction. K may be any positive integer. The default
is four unless a target dimension or `--unbounded` is given. For
target D and stabilizer dimension m, at most ⌊(D−m)/dim V⌋ copies
fit, apart from the single-copy vector route that can omit H.

`discover-extension --unbounded FILE.sat` runs successive positive
heights h. It tries through h+1 copies at each height, or uses the
limit determined by K or D. This covers the union of finite searches
in the same grammar. A permanent obstruction stops the search. In
the absence of a witness or obstruction it can run indefinitely.
Use this option only for construction. The separate proof modes
require finite certificates and never infer exclusion from elapsed time.

`discover-extension --height N FILE.sat` takes a positive integer and
removes all three caps. The search stops on the first successful
construction or an obstruction valid at every height.
Before reporting a bounded miss, it covers the following
choices together.

* The basis search accounts for every primitive stabilizer direction of height
  at most N. Shortcuts still run first and may succeed at greater height.
  For [height five](tensor_height5.sat), `--height 4` exits with
  `search: no split basis through height 4`. Retrying at height 5 finds A₂.
* For an n-dimensional input, the fallback covers every invertible n×n
  integer matrix of total absolute entry sum at most N, up to common
  factors, sign and the form's coordinate sign and permutation symmetries.
  A matrix needs at least n nonzero entries. The
  fallback therefore starts at N = n. Write each column as a primitive
  direction times a signed integer. Require a positive first scale
  and gcd one across the scales. Reject dependent prefixes by exact
  elimination. A later column cannot restore the missing rank.
* At each split form, a simultaneous fit tries every reduced fraction
  p/q with q positive and |p| + q ≤ N for each remaining free coordinate.
  Elimination, exact roots, linear factors and eigenvalue constraints may
  supply values of any height.
* For parity constructions, try every primitive kernel direction with
  absolute entry sum at most N. A common scaling of C and R preserves
  the auxiliary span, the chosen torus action and the vanishing of
  Jacobi. The final check covers every triple, including those omitted
  from the linear probes.

Any invertible rational basis has a primitive integer representative
after clearing denominators. A common rescaling changes a homogeneous
form by a scalar and preserves its stabilizer. For a rational solution
within the supported grammar, take the maximum of its matrix height and
the heights of its free parameters or kernel direction after normalization.
At that bound the search reaches the solution or has already found one.
This is an eventual coverage argument for the search space. A finite miss
does not establish nonexistence. The number of matrices and coefficient
tuples can rise quickly, especially when many parameters remain free.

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
* The direct split path accepts homogeneous forms of degrees two through four
  in two to eight scalar arguments over ℚ or ℝ, up to eleven for
  `--prove-input` with a three-dimensional stabilizer above nine.
  It requires a split torus
  in one of the rational bases it tries. The eigenvalue calculation is
  exact for a chosen rational split element.
* The following search limits apply to the split construction modes.
  The [arbitrary auxiliary space modes](#arbitrary-auxiliary-spaces)
  instead use the original stabilizer matrices and allow a radical.
  The simultaneous fit uses all alternating vector and adjoint maps for
  one copy of V. The multi-copy parity grammar uses one scalar and one
  adjoint projection. Mixed construction currently tries one symmetric
  vector projection at a time with the three-copy volume product.
  It can miss other products and combinations of projections.
* Split search coverage assumes the supported tensor decomposition, split torus,
  output types and grading checks. It excludes other bracket grammars,
  coefficients requiring field extensions and arbitrary changes
  to the supported output types.
  The command does not classify real forms or construct global groups.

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
/tmp/satori discover-extension "$D/tensor_adjoint.sat" > /tmp/a2.sat &&
  /tmp/satori --audit --no-cache /tmp/a2.sat
/tmp/satori discover-extension "$D/tensor_sextic.sat" > /tmp/b2.sat &&
  /tmp/satori --audit --no-cache /tmp/b2.sat
/tmp/satori discover-extension "$D/tensor_hiddenpair.sat" > /tmp/combined.sat &&
  /tmp/satori --audit --no-cache /tmp/combined.sat
/tmp/satori discover-extension --height 5 "$D/tensor_height5.sat" > /tmp/split.sat &&
  /tmp/satori --audit --no-cache /tmp/split.sat
/tmp/satori discover-extension --height 3 --max-copies 1 "$D/tensor_deepframe.sat" > /tmp/a3.sat &&
  /tmp/satori --audit --no-cache /tmp/a3.sat
/tmp/satori discover-extension --height 2 --max-copies 2 "$D/tensor_deepframe.sat" > /tmp/b3.sat &&
  /tmp/satori --audit --no-cache /tmp/b3.sat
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
intermediate has at most 330 distinct terms in eight variables through
degree four. The proof file includes the two inverse identities in every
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

| Input | Height | Maximum copies | Successful basis | Result |
| --- | ---: | ---: | --- | --- |
| [k = 2](tensor_quint.sat) | 2 | 1 | Original basis, pure adjoint bracket | A₃ |
| [k = 1](tensor_reframe.sat) | 2 | 1 | Second distinct split form, 6 reused | A₃ |
| [k = 7](tensor_deepframe.sat) | 3 | 1 | 19th distinct split form, 83 reused | A₃ |
| [k = 7](tensor_deepframe.sat) | 2 | 2 | Original basis, one auxiliary generator | B₃ |

For k = 7, one copy exhausts all 18 split forms reached through height 2.
At height 3, the 587th direction gives ae − 28bd + 7c². The trace
test prunes 299 directions, signs skip 91 and permutations skip 21,
leaving 176 spectrum calculations. With [equal coefficients on both
pairs](tensor_swaps.sat), the solver reaches the same rewritten
polynomial on the 18th split form. Of the same 587 directions, 299
fail by trace, 41 by signs and 104 by permutations, leaving 143.
Writing P for the polar form of the rewritten quadratic, the independent
checks verify all five coordinates of

```text
56 [x,y]z = x P(y,z) − y P(x,z).
```

Here [x,y] acts via the stabilizer. For the two-copy solution the check
uses x and y in opposite copies, verifies the stabilizer component with
factor 2 and identifies the auxiliary coordinate as P(x,y)/2.

## Proving obstructions

`discover-extension --prove-impossible` emits a [checked certificate](../../lib/split_obstruction.w)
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

With `--mixed`, the [obstruction solver](../../lib/split_obstruction.w)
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

With free output types these certificates cover minima one and two. For
[the five-variable quadratic](tensor_deepframe.sat) a two-copy
solution is available at height 2, but the one-copy lower bound fails.
The command reports `no certified minimum`. At height 3 it certifies
one copy. Neither a bounded miss nor DETOUR's ordering supplies a
minimality proof.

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

With `--prove-minimal` the [lower bound](../../lib/mixed_minimum.w)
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

The benchmark replays twelve selected theorems twice. Changing a contraction
coefficient breaks stationarity, changing a degree breaks homogeneity,
and doubling the coefficient of [E,F] breaks Jacobi. The direct cases
alter a basis entry, duplicate the alternating projection in place
of the symmetric one, change a mixed bracket coefficient, reverse the
sign of the pure adjoint coefficient after a basis retry and replace
82/27 with 83/27 or −1279/16068 with −1278/16068 in the four-term fits.
Reversing the middle term of the three-copy metric breaks skew symmetry
of the auxiliary action.
The obstruction tests flip an input cross term in the ellipsoid and
the exchange sign of the discriminant pairing. Each
unmodified theorem must pass and each mutation must yield a polynomial
mismatch on the intended theorem.

## Focused release checks

| Input | Generation and checking | Fresh audit | Generated proofs | Reference checks |
| --- | ---: | ---: | ---: | ---: |
| Binary cubic discriminant | 0.091 s | 0.193 s | 138 | 36 |
| Split quadratic | 0.157 s | 0.341 s | 274 | 57 |
| Triangular substitution | 0.107 s | 0.213 s | 147 | 36 |
| Scaled quadratic with cross terms | 0.170 s | 0.299 s | 287 | 57 |
| Dense substitution | 0.098 s | 0.210 s | 147 | 36 |
| Traceless determinant | 0.156 s | 0.271 s | 226 | 40 |
| Sheared traceless determinant | 0.162 s | 0.283 s | 243 | 40 |
| Paired substitutions | 0.174 s | 0.281 s | 243 | 40 |
| Dense rational eigenbasis | 0.195 s | 0.321 s | 243 | 40 |
| Three-generator direction | 0.302 s | 0.397 s | 243 | 40 |
| Four-generator direction | 0.504 s | 0.348 s | 243 | 40 |
| Five-generator direction | 0.551 s | 0.354 s | 243 | 40 |
| Coupled quartic | 0.186 s | 0.320 s | 420 | 45 |
| Four alternating maps | 0.350 s | 0.464 s | 420 | 45 |
| Factored Jacobi equations | 0.637 s | 0.640 s | 420 | 45 |
| Hidden 3 + 5 | 0.205 s | 0.335 s | 437 | 45 |
| Binary sextic catalecticant | 0.114 s | 0.230 s | 200 | 44 |
| Zero weight in dimension five | 0.132 s | 0.244 s | 275 | 46 |
| Second split form | 0.132 s | 0.246 s | 286 | 46 |
| One copy, height three | 0.194 s | 0.247 s | 286 | 46 |
| Interchangeable pairs | 0.192 s | 0.247 s | 286 | 46 |
| Two copies, height two | 0.131 s | 0.257 s | 237 | 59 |
| Six trace obstructions | 0.681 s | 0.926 s | 24 | 7 |
| Discriminant, one copy | 0.116 s | 0.246 s | 47 | 30 |
| Triangular substitution, one copy | 0.117 s | 0.300 s | 56 | 30 |
| Sextic, exclude two | 0.062 s | 0.169 s | 78 | 17 |
| Traceless determinant, exclude two | 0.094 s | 0.201 s | 110 | 19 |
| Discriminant, exclude three | 0.043 s | 0.152 s | 54 | 11 |
| Triangular substitution, exclude four | 0.049 s | 0.165 s | 63 | 11 |
| Discriminant, minimum two | 0.175 s | 0.317 s | 161 | 56 |
| Dense substitution, minimum two | 0.185 s | 0.326 s | 170 | 56 |
| Traceless determinant, minimum one | 0.159 s | 0.271 s | 227 | 40 |
| Sextic, minimum one | 0.113 s | 0.238 s | 201 | 44 |
| Five-variable quadratic, minimum one | 0.197 s | 0.257 s | 287 | 46 |
| Discriminant, mixed exclusion at three | 0.280 s | 0.409 s | 56 | 27 |
| Triangular substitution, mixed exclusion at four | 0.292 s | 0.447 s | 65 | 27 |
| Sextic, mixed exclusion at two | 0.074 s | 0.188 s | 93 | 17 |
| Sextic, mixed exclusion at four | 0.080 s | 0.209 s | 93 | 17 |
| Six-variable quadratic, minimum two at 28 | 0.226 s | 0.376 s | 389 | 71 |
| Six-variable quadratic, minimum three at 36 | 0.334 s | 0.476 s | 469 | 87 |
| Six-variable quadratic, minimum four at 45 | 0.464 s | 0.637 s | 604 | 104 |
| Five-variable quadratic, minimum four at 36 | 0.335 s | 0.510 s | 432 | 83 |
| Six-variable quadratic, exclude up to three at 45 | 0.078 s | 0.162 s | 94 | 13 |
| Traceless determinant, mixed minimum three | 0.588 s | 0.767 s | 736 | 124 |
| Sheared determinant, mixed minimum three | 0.617 s | 0.784 s | 753 | 124 |
| Paired coordinate changes, mixed at 35 | 0.605 s | 0.752 s | 746 | 123 |
| Split binary | 4.899 s | 6.016 s | 1,322 | 259 |
| Split quaternion | 21.507 s | 22.019 s | 2,490 | 442 |
| Split octonion | 100.849 s | 147.680 s | 5,095 | 831 |

The 51 direct cases cover 11,952 generated theorems and 2,153 reference
checks. They ran in 30.965 s on a shared Mac, including startup,
generation, fresh audits, independent checks, mutations and refusal
controls. The six trace cases share one invocation. Including the
three norm cases gives 20,859 theorems and 3,685 reference checks.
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

Run `ruby "$D/run.rb" --compare-tensor BASELINE CANDIDATE` with two
release executables. Add `--higher` before the paths when both versions
support dimension targets and mixed exclusions. Each pair must emit
byte-identical scripts and pass fresh audits of all generated theorems.
After one warmup the runner alternates the order for five pairs by
default. It measures elapsed and child CPU time for both CLI processes
including startup. The measurements omit
the benchmark's additional reference proofs and refusal controls.

These medians compare the release at `f8397e6c2` with the new solver
over five timed pairs. All six certificates matched byte for byte.

| Input | Elapsed before | Elapsed after | CPU before | CPU after |
| --- | ---: | ---: | ---: | ---: |
| Binary cubic | 0.307 s | 0.277 s | 0.302 s | 0.269 s |
| Twisted 3 + 5 | 0.909 s | 0.798 s | 0.986 s | 0.876 s |
| One copy at height three | 0.480 s | 0.426 s | 0.473 s | 0.419 s |
| Height five | 0.944 s | 0.871 s | 1.014 s | 0.924 s |
| Minimum four in dimension 45 | 1.605 s | 1.012 s | 1.785 s | 1.087 s |
| Four-copy mixed exclusion in hidden coordinates | 0.707 s | 0.683 s | 0.767 s | 0.741 s |

The median summed elapsed time fell from 2.656 to 2.372 s (10.7%) for
the first four inputs and from 2.323 to 1.694 s (27.1%) for the last
two. CPU time fell by 11.1% and 28.4% respectively. Medians of sums
can differ from sums of medians.

In an earlier three-pair run under heavier load, summed CPU time
fell by 7.8% and 27.9%. One copy at height three took longer on the
clock in that run (3.174 to 3.462 s) despite using slightly less CPU.

### Permutation reuse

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
of V in a construction, from 1 to 4. It defaults to 4.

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
* The direct path accepts homogeneous forms of degrees two through four
  in two to eight scalar arguments over ℚ or ℝ. It requires a split torus
  in one of the rational bases it tries. The eigenvalue calculation is
  exact for a chosen rational split element.
* The simultaneous fit uses all alternating vector and adjoint maps for
  one copy of V. The multi-copy parity grammar uses one scalar and one
  adjoint projection. Mixed construction currently tries one symmetric
  vector projection at a time with the three-copy volume product.
  It can miss other products and combinations of projections.
* Coverage assumes the supported tensor decomposition, split torus,
  output types and grading checks. It excludes other bracket grammars,
  larger copy spaces and coefficients requiring field extensions.
  The command does not classify real forms or construct global groups.

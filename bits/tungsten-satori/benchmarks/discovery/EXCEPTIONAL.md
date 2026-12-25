# Discovering symmetries, exceptional Lie brackets and gradings

Start with a [split binary norm](roots_binary.sat), a [scaled split
quaternion norm](roots_small.sat) or a [split octonion norm](roots_split.sat).
The command prints a self-contained Satori proof file. The benchmark
replays it with additional [reference checks](exceptional_checks.rb).

```sh
bin/tungsten --release --no-lto -o /tmp/satori bits/tungsten-satori/bin/satori.w
D=bits/tungsten-satori/benchmarks/discovery
export SATORI_GC=1 SATORI_IN_SUBBUILD=1
/tmp/satori discover-exceptional "$D/roots_split.sat" > /tmp/graded.sat &&
  /tmp/satori --audit --no-cache /tmp/graded.sat
ruby "$D/run.rb" --exceptional /tmp/satori
```

## Discovering the two symmetries and the invariant

The [invariant grammar](../../lib/exceptional_discovery.w) starts from
two scalar blocks a,b and a pair of dual Jordan blocks A,B. It uses
the trace pairing, the polarized adjoint × and the alternating form
on this direct sum. These choices, the operator types, normalization
and degree bound are supplied.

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

## Discovering the larger bracket

Let V be the discovered module with alternating form ω, and 𝔤 its
matrix stabilizer. The trace form on the computed matrices determines
the symmetric moment map M by tr(M(x,y) D) = ω(Dx,y). The extension
search assumes a multiplicity space W and the following alternating
bracket on copies of V, with an unknown skew form C and symmetric
family of unknown endomorphisms R of W.

```text
[x_a,y_b] = C_ab M(x,y) + ω(x,y) R_ab
```

DETOUR considers one to four copies, with zero, diagonal or unrestricted
matrix support. A route costs the number of copies plus the number of
unknown coefficients. A nondegenerate C rules out odd multiplicity.
For a symplectically paired x,y the solver tries z=x and an orthogonal
third input. Expanding the cyclic sum of

```text
[[x_a,y_b],z_c] = C_ab M(x,y)z ⊗ e_c + ω(x,y) z ⊗ R_ab e_c
```

gives linear equations. The probes are shared between routes.
The search requires a unique solution up to scale, normalizes the first
nonzero moment coefficient and checks nondegeneracy. It takes the row
space of the flattened R matrices as the auxiliary algebra and checks
closure under ordinary commutators. A route also has to pass a grading
test and Jacobi on every increasing triple of the assembled bracket.

On all three inputs the winning route has two copies and unrestricted
matrix support, costing 15. Thirteen unknowns reduce to one ray. Row
reduction yields H = diag(1,−1), E = e₁₂ and F = e₂₁. The benchmark
checks the coefficients R₁₁ = 2k E, R₁₂ = −k H and R₂₂ = −2k F by
restricting the emitted bracket to each pair of module inputs.

## Recovering gradings from structure constants

For each nonzero coefficient of basis element k in [i,j], impose
dᵢ + dⱼ = dₖ. The kernel gives the space of diagonal derivations.
Setting all degrees of 𝔤 to zero leaves one primitive grading up to
sign. The five pieces and their sizes follow from the resulting vector.
For each simple root the solver also finds a grading with that root
in degree one and every other simple root in degree zero. Multiplying
the resulting degree coordinates by the Cartan matrix recovers every
root's coroot evaluations. Ruby checks this independently, including
the zero weights. The 6, 7 and 8 fundamental gradings have respective
maximum depths 3, 4 and 6.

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

## Focused release run

| Input | Generation and checking | Fresh audit | Generated proofs | Reference checks |
| --- | ---: | ---: | ---: | ---: |
| Split binary | 4.495 s | 5.207 s | 1,305 | 251 |
| Split quaternion | 18.760 s | 21.616 s | 2,473 | 434 |
| Split octonion | 109.335 s | 130.424 s | 5,078 | 823 |

One local run took 290.80 seconds including independent rank
computations and five rejected inputs. Peak resident memory was
about 2.15 GiB. These are single measurements on a shared Mac.
After the run, extending the coefficient search to rescaled pairings,
removing a redundant probe and sharing candidate derivatives gave
byte-identical scripts on all three inputs. The three mutation tests
were timed separately from this run.

## Audit boundaries

* The printed functions use slots 1 through the reported dimension.
  The kernel checks skew symmetry, relative homogeneity, Jacobi, simple
  coroot brackets and the action of the diagonal subalgebra.
  The benchmark checks the restriction to the original stabilizer on
  both copies of V and compares every reported root to its weight function.
* The root finder computes Cartan integers from opposite brackets.
  It traces all three arms of the tree before assigning a label.
  Ruby checks the canonical Cartan matrix, the reflection permutations
  and a single orbit of roots. The identification with the named split
  Lie algebras uses the usual classification outside the kernel.
* The `ring [definitions]` tactic substitutes the named constants at
  their original occurrences in a single proof-producing traversal.
  It retains the kernel conversion through beta and eta normalization,
  then uses the existing polynomial checker. Selecting the inner bracket
  coordinates with `simp only` first avoids repeated simplification of
  partially applied coordinate polynomials. No new trusted rules or
  increases to the simplifier step limit are needed.
* The search is bounded by its typed operators, coefficient choices,
  matrix supports and probe equations. An underdetermined probe can
  discard a valid extension. Failure gives no impossibility theorem.
  The command does not classify real forms or construct global groups.

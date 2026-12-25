# Discovering an invariant, its stabilizer and a five-graded Lie algebra

Start with a [split octonion norm](roots_split.sat) or a
[scaled split quaternion norm](roots_small.sat). The new command
prints a self-contained Satori proof file. The benchmark replays it
with additional [reference checks](exceptional_checks.rb).

```sh
bin/tungsten --release --no-lto -o /tmp/satori bits/tungsten-satori/bin/satori.w
D=bits/tungsten-satori/benchmarks/discovery
export SATORI_GC=1 SATORI_IN_SUBBUILD=1
/tmp/satori discover-exceptional "$D/roots_split.sat" > /tmp/graded.sat &&
  /tmp/satori --audit --no-cache /tmp/graded.sat
ruby "$D/run.rb" --exceptional /tmp/satori
```

## Scope of the search

The [previous construction](CUBICS.md) specifies six quartic terms.
The [new search](../../lib/exceptional_discovery.w) starts with the
two scalar blocks a,b and two Jordan blocks A,B. It uses the trace
pairing and the polarized adjoint × recovered from the multiplication
table. The output degree, contractions and coefficients are search
results. The block decomposition, two infinitesimal shears, operator
types, normalization and degree bound are supplied.

The two vector types are a module and its dual. A pair of opposite
types contracts to a scalar. Two of the same type produce their
polarized adjoint in the other type. Scalars can multiply. Scalar
factors can be pulled outside either bilinear operation, so the grammar
needs no scalar multiplication rule for vectors. Exact polynomial
values merge equivalent factorizations in a directed acyclic graph.

[Weighted DETOUR](../../lib/discovery_frontier.w) offers degrees one
through four. Each degree requires a joint null vector of the two
infinitesimal variations. One variation sends (a,b,A,B) to
((B,C),0,bC,A×C) for arbitrary C. Interchanging the scalar and Jordan
blocks gives the other. Differentiate each scalar candidate, collect
coefficients of all state and direction monomials, and eliminate over
the rationals. A successful degree must have a one-dimensional solution
space with a nonzero value at (1,1,0,0).

Every surviving term must also have a construction. The frontier chooses
among alternative factorizations, charging one for an input or product,
two for a pairing and three for a cross product. Repeated subproblems
share labels. On both examples the frontier settled at cost 60 with 38
label reuses. The four degrees produced 2, 4, 8 and 14 scalar candidates.
Only degree four gave a solution. Six terms occur in it.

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
Satori checks the alternating pairing afterwards. For the two inputs
the calculation gives the following results.

| Jordan dimension | Module dimension | Quartic monomials | Matrix entries | Rank | Free entries | Roots | Diagram |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 15 | 32 | 256 | 1,024 | 958 | 66 | 60 | D₆ |
| 27 | 56 | 1,036 | 3,136 | 3,003 | 133 | 126 | E₇ |

The proof checks stationarity, the infinitesimal symplectic identity,
independence by projection onto free entries, simple coroot brackets,
diagonal action, root eigenvalues and reflection identities.
The dimension upper bound comes from finite elimination. Ruby recomputes
the rank independently with a different pivot order, constructing the
quartic from the determinant and the trace pairing at the unit. Neither
rank computation is a kernel proof of the upper bound.

## Fitting the larger bracket

Let V be the discovered module with alternating form ω over K, and
let 𝔤 be the matrix stabilizer. Use five graded pieces, in increasing
degree,

```text
K·F,  V⁻,  𝔤 ⊕ K·H,  V⁺,  K·E.
```

The three generators E, F, H act by the usual two-dimensional representation
on the pair of copies of V. The stabilizer acts on both copies.
Recover a symmetric bilinear map M with values in 𝔤 by inverting the
trace form of the computed matrices,

```text
tr(M(x,y) D) = ω(Dx,y).
```

The remaining brackets have one unknown relative coefficient k.

```text
[x⁺, y⁻] = M(x,y) − k ω(x,y) H
[x⁺, y⁺] =  2k ω(x,y) E
[x⁻, y⁻] = −2k ω(x,y) F
```

A mixed Jacobi coefficient fixes k. The solver checks the grading and
Jacobi on every increasing basis triple, including triples whose inner
brackets vanish. For each output coordinate it also generates a Satori
proof of the Jacobi polynomial in three arbitrary vectors.

| Starting algebra | Graded dimensions | k | Dimension | Basis triples | Rank | Roots | Diagram |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| D₆ | 1, 32, 67, 32, 1 | −1/16 | 133 | 383,306 | 7 | 126 | E₇ |
| E₇ | 1, 56, 134, 56, 1 | −1/24 | 248 | 2,511,496 | 8 | 240 | E₈ |

The [small engine spec](../../spec/exceptional_discovery_spec.w)
uses the real symmetric 3×3 product. It recovers C₃ and F₄ and rejects
a changed bracket that still respects the grading and alternation.
As a separate replay test, doubling the output of coordinate 134 in
the generated E₈ bracket broke Jacobi in coordinates 135 through 137.
All four tested coordinates passed on the original bracket.

## Focused release run

| Input | Generation and checking | Fresh audit | Generated proofs | Reference checks |
| --- | ---: | ---: | ---: | ---: |
| Split quaternion | 14.524 s | 17.800 s | 2,271 | 361 |
| Split octonion | 92.331 s | 108.887 s | 4,713 | 702 |

One local run took 234.49 seconds including the independent rank
computations and five rejected inputs. The peak reported resident set
was about 1.81 GiB. These are single measurements on a shared Mac.

## Audit boundaries

* The printed functions use slots 1 through the reported dimension.
  The kernel checks skew symmetry, every coordinate of Jacobi, simple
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
* This is a bounded construction of Lie algebras. Discovering the
  five-grading itself, classifying real forms and constructing global
  algebraic groups are separate problems.

# From a split norm to a Dynkin diagram

The [Cayley example](roots_split.sat) supplies just the polynomial
a² + b² + c² + d² − e² − f² − g² − h². There are no supplied matrices,
bracket, root vectors, rank or diagram. The [solver](../../lib/discovery/root_discovery.w)
builds the split algebra and its 3×3 Hermitian Jordan algebra. Run from
the repository root with a release build.

```sh
D=bits/tungsten-satori/benchmarks/discovery
/tmp/satori discover-roots "$D/roots_split.sat" > /tmp/cayley.sat &&
  /tmp/satori --audit --no-cache /tmp/cayley.sat
/tmp/satori discover-roots "$D/roots_small.sat" > /tmp/quat.sat &&
  /tmp/satori --audit --no-cache /tmp/quat.sat
/tmp/satori discover-jordan "$D/albert.sat" > /tmp/albert.sat &&
  /tmp/satori --audit --no-cache /tmp/albert.sat
/tmp/satori prove "$D/hyperbolic.sat"
```

## Discoveries

| Input or construction | Dimension | Derivations | Split rank found | Roots | Diagram | Weyl group order |
| --- | ---: | ---: | ---: | ---: | --- | ---: |
| Split quaternions over ℚ | 4 | 3 | 1 | 2 | A₁ | 2 |
| Hermitian lift over ℚ | 15 | 21 | 3 | 18 | C₃ | 48 |
| Split octonions over ℝ | 8 | 14 | 2 | 12 | G₂ | 12 |
| Split Albert algebra over ℝ | 27 | 52 | 4 | 48 | F₄ | 1,152 |
| Real Albert algebra from the positive norm | 27 | 52 | — | — | — | — |

For the split octonions and their Hermitian lift, the generated diagrams
use parameter indices of the computed derivations. The arrows point
toward the shorter root.

```text
G₂    p7 ⇛ p9
F₄    p14 — p35 ⇒ p37 — p26
```

For the positive norm, `discover-jordan` works in the original orthogonal
basis. It computes and certifies the 52-dimensional derivation space.
The identification with compact 𝔣₄ uses the classical description in
[Baez, *The Octonions*, §4.2](https://math.ucr.edu/home/baez/octonions/node15.html).
The split real calculation produces the F₄ diagram directly.
For background on the two constructions see
[Alberca Bjerregaard and Martín González on split 𝔤₂](https://arxiv.org/abs/math/0206028)
and [Petyt on octonion matrix derivations](https://arxiv.org/abs/1809.02222).

## From multiplication to roots

1. [Learn the multiplication table](INVARIANTS.md) from the norm.
   Find a pure axis that scales rationally to u² = 1. The idempotents
   (1 ± u)/2 and pairs v ± uv give an eigenbasis for left multiplication
   by u. The script proves both inverse changes of coordinates and
   transport of multiplication. The separate [statement problems](hyperbolic.sat)
   ask for linear coordinates writing the form as a sum of weighted
   products. The solver can assign these pairs to nonadjacent slots.
2. Build Hermitian matrices from three scalar diagonal entries and three
   copies of the source algebra. Multiply by (XY + YX)/2. Prove the
   unit law, commutativity and the Jordan identity
   (x² ∘ (x ∘ y)) = x ∘ (x² ∘ y) component by component.
   The product construction is supplied by the program.
3. Compute the general linear derivation by sparse rational elimination
   on the product rule. The split Albert system has 729 entries and
   677 pivots. The `leibniz` laws prove the product rule for arbitrary
   parameters. The `independent` laws read back each parameter. Conversely
   `span` specializes an arbitrary matrix's product rule at basis pairs
   and replays the elimination as exact linear combinations.
4. Search the free entries for diagonal generators. On a matrix entry
   (i,j) the adjoint action of H has weight Hᵢᵢ − Hⱼⱼ. Require a common
   weight throughout each generator, a diagonal zero space and distinct
   nonzero weights. Choose positive roots lexicographically and take the
   indecomposables under addition.
5. Compute opposite-root commutators and normalize each to give
   α(Hα) = 2. The `coroot` proofs use independent coefficients for all
   simple positive and negative generators. The `torus` and `eigen`
   proofs check the diagonal action and simultaneous eigenvalue equation.
   The `cartan` and `reflect` proofs check every Cartan integer and
   each simple reflection β ↦ β − β(Hα)α. Matrix rows index coroots.
   Diagram names come from matching the resulting chain in either order.

## Verification and limits

The [independent checks](root_checks.rb) reconstruct all nine Hermitian
entries, including conjugates and zero components. They compare them
with matrix multiplication using the base product, read each printed
root from the certified eigenvalue action and check the Cartan matrix
up to path order. Ruby enumerates the reflection group on the root set.
The finite enumeration and type labels are external checks. No Lie
classification theorem is assumed by the proof checker.

Vectors use functions on natural numbers with finite active coordinates
starting at one. The equalities concern those coordinates. The simplifier
reuses checked conversions for shared applications of fixed definitions
and chooses literal index branches before simplifying their bodies.
The ordinary kernel checks the resulting polynomial proofs.

The search requires a full homogeneous linear chart of dimension four
or eight. It currently looks for a split axis in the learned basis.
It can miss split forms needing more general rational changes of basis.
It does not complexify compact algebras, find arbitrary Cartan subalgebras,
or classify general Lie algebras. Rejection means that the current search found no supported construction.
It leaves the existence question open.

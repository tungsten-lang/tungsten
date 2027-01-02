# From a composition norm to the Freudenthal identity

The [split input](roots_split.sat) is a single quadratic form in eight
variables. It supplies no multiplication, trace, determinant, group,
quartic coefficients or triple product. The search uses the Hermitian
3×3 construction, a degree-three characteristic identity and a
six-dimensional space of candidate quartics. Those choices are part of
the algorithm. All polynomial constraints use exact rationals.

Run the focused benchmark from the Tungsten root. The full discovery
suite includes these same cases.

```sh
bin/tungsten --release --no-lto -o /tmp/satori bits/tungsten-satori/bin/satori.w
bin/tungsten --release --no-lto -o /tmp/satori-discover bits/tungsten-satori/bin/satori-discover.w
D=bits/tungsten-satori/benchmarks/discovery
SATORI_IN_SUBBUILD=1 ruby "$D/run.rb" --cubic /tmp/satori
SATORI_GC=1 /tmp/satori discover-cubic "$D/roots_split.sat" > /tmp/cubic.sat &&
  SATORI_GC=1 /tmp/satori --audit --no-cache /tmp/cubic.sat
```

## Finding the trace and determinant

The [norm and root search](ROOTS.md) constructs a composition product
and the Jordan algebra J of Hermitian matrices with unit e. Write
x² = x ∘ x and x³ = x² ∘ x. The [cubic solver](../../lib/discovery/cubic_discovery.w)
looks for a linear τ, quadratic S and cubic N satisfying

```text
x³ − τ(x) x² + S(x) x = N(x) e.
```

For two off-diagonal indices i, j, take the minor
M(v) = vᵢ xⱼ − vⱼ xᵢ. Both M(e) and M(x) vanish. Matching coefficients
in M(x³) = τ(x) M(x²) determines all trace weights at once. The search rejects
missing or nonunique fits. Recover S by exact division of
(τ(x) x² − x³)ᵢ by xᵢ. Read N at a nonzero unit coordinate and check
the identity on every coordinate. The split Albert calculation gives
3, 15 and 45 terms in τ, S and N respectively.

The script checks Newton's identities and the associative trace pairing
B(x,y) = τ(x ∘ y). It constructs x♯ = x² − τ(x)x + S(x)e, proves
x ∘ x♯ = N(x)e and (x♯)♯ = N(x)x and checks the derivative of the
latter identity. The derivative of N in direction y is B(x♯,y).
The [benchmark](cubic_checks.rb) independently computes the determinant
from the diagonal entries a, b, c and upper entries u, v, w in row order.
Its formula is abc − a‖w‖² − b‖v‖² − c‖u‖² + 2 Re((uw) conjugate(v)).
The parentheses specify the octonion multiplication order.

## From the cubic to E₆

Let P(x,y) be the covector obtained by filling two slots of the third
derivative of N. Its contraction with x at (x,x) is 6N(x). To find
the infinitesimal stabilizer, the solver imposes

```text
−Dᵀ P(x,y) = P(Dx,y) + P(x,Dy).
```

The transpose is essential. This is a covector action, whereas Jordan
derivations have an ordinary vector output. Both equations use the same
sparse elimination and proof reconstruction. For both Albert products,
651 pivot columns leave 78 free entries. The certificate reads those
entries back from the proposed action and proves the converse for an
arbitrary matrix satisfying the displayed law. It also directly proves
B(x♯,Dx) = 0.

There is a distinction between the determinant and the trace. For an
infinitesimal determinant symmetry the script proves

```text
τ(Dx)                    = B(x,De)
B(Dx,y) + B(x,Dy)        = 2 B(x ∘ y,De).
```

In particular both trace expressions are invariant when De = 0.
The [Jordan experiment](ROOTS.md) separately solves for the
52-dimensional algebra of derivations.

For the split input, diagonalizing the commutator action yields six
diagonal directions and 72 nonzero roots. Simple roots, coroots and
reflection permutations come from the matrices. The E₆ label requires
a simply laced diagram with arms of lengths 2, 2 and 1. The [independent
check](root_checks.rb) compares the entire Cartan matrix in diagram order,
recomputes every reflection and checks that the roots form a single
orbit. It does not enumerate the E₆ Weyl group. The quaternion control
yields A₅. The positive-definite octonion input gets a dimension and
a basis without a split diagram.

The kernel checks identities about concrete matrices. The diagram
classification is a finite computation outside the kernel. The group
interpretation uses [Krutelevich, §2.5](https://arxiv.org/pdf/math/0411104).
This experiment does not classify real forms or construct a global
algebraic group.

## From the determinant to a triple product

Use coordinates v = (a,b,A,B) on F ⊕ F ⊕ J ⊕ J. The first two coordinates
are scalars, followed by two contiguous Jordan blocks. Write (A,B) for
the trace pairing and A × C for the polarization of the adjoint.
Put t = (A,B), p = N(A), q = N(B) and r = (A♯,B♯).
The search asks which linear combination of

```text
(ab)²,  abt,  t²,  ap,  bq,  r
```

is stationary under the infinitesimal change ((B,C), 0, bC, A × C).
The differentiated adjoint identity reduces the derivative of r.
Coefficient matching leaves a single scale. Normalizing at (1,1,0,0)
gives the coefficients (−2, 4, −2, −8, −8, 8). This search establishes
uniqueness within the chosen formal constraints. The construction and
signs follow [Krutelevich, equations 32–38](https://arxiv.org/pdf/math/0411104).

The alternating form is ω(v,w) = ad − bc + (A,D) − (B,C) for
w = (c,d,C,D). The generator polarizes the quartic Q and raises one
index with the inverse pairing to produce T. It supplies a dual basis
witness for every coordinate and proves that ω(T(x,y,z),w) is symmetric
under a transposition and a four-cycle. Linearity in the fourth slot
then gives linearity in all slots. On the diagonal this form is Q.
Finally Satori proves the [Freudenthal identity, Definition 1](https://arxiv.org/pdf/1308.2168)
with arbitrary vectors x and y.

```text
3 ω(T(x,x,y), T(y,y,y)) = ω(x,y) ω(T(y,y,y), x).
```

The coordinate functions have type ℕ → F. Only slots 1 through
2 + 2 dim J are observed, so nondegeneracy is certified on that finite
coordinate space. No new kernel rules are used. An E₇ stabilizer
calculation remains outside this experiment.

## Local release run

A focused run with `SATORI_IN_SUBBUILD=1` took 227 seconds including
fresh audits, reference checks and four rejected inputs. The largest
reported resident set was about 2.0 GiB. These are single observations
on a shared Mac with other checks running concurrently.

| Norm | Generate and check | Fresh audit including comparisons |
| --- | ---: | ---: |
| Split quaternion | 3.722 s | 3.837 s |
| Split octonion | 33.470 s | 34.409 s |
| Positive-definite octonion | 75.933 s | 75.376 s |

The generated trace pairing uses a balanced sum to limit the size of
intermediate additions when pairing two cubic expressions. The four-slot
symmetry proofs simplify each contraction separately. The simplifier
keeps its standard 20,000-step limit.

## Checking the checks

On the split quaternion example I doubled the coefficient of the first
monomial in the recovered determinant. The checker rejected both
`newtonThree` and `quarticValue`. In a separate copy I changed one
coefficient of the triple product from −8 to −7. The checker rejected
`quarticValue` and `freudenthal`. The unmodified script passed all three
checks.

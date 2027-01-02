# What Satori can discover from a statement

A successful `prove` run takes a formal specification, proposes terms and
intermediate facts, and emits a proof. The benchmark replays that text in
a fresh process with `--audit --no-cache`. The theorem statement, vocabulary,
imports and local hypotheses are inputs. The solver does not read a paper
or decide which mathematical question to formalize.

## Reproducing the focused suite

From the Tungsten root, run

```sh
bin/tungsten -o /tmp/satori --release --no-lto bits/tungsten-satori/bin/satori.w
bin/tungsten -o /tmp/satori-discover --release --no-lto bits/tungsten-satori/bin/satori-discover.w
D=bits/tungsten-satori/benchmarks/discovery
TUNGSTEN_MEMORY_LIMIT=2400M ruby "$D/run.rb" /tmp/satori
/tmp/satori prove "$D/numerators.sat"
/tmp/satori prove "$D/weights.sat" > /tmp/weights.sat && /tmp/satori --audit --no-cache /tmp/weights.sat
/tmp/satori discover-exchange "$D/raw_exchange.sat" > /tmp/exchange.sat &&
  /tmp/satori --audit --no-cache /tmp/exchange.sat
/tmp/satori discover-structure "$D/actions.sat" > /tmp/actions.sat &&
  /tmp/satori --audit --no-cache /tmp/actions.sat
/tmp/satori prove "$D/composition.sat"
/tmp/satori discover-invariant "$D/invariants.sat" > /tmp/forms.sat &&
  /tmp/satori --audit --no-cache /tmp/forms.sat
/tmp/satori prove "$D/lifts.sat"
/tmp/satori discover-algebra "$D/algebras.sat" > /tmp/algebras.sat &&
  /tmp/satori --audit --no-cache /tmp/algebras.sat
/tmp/satori prove "$D/products.sat"
/tmp/satori prove "$D/hyperbolic.sat"
/tmp/satori discover-roots "$D/roots_split.sat" > /tmp/cayley.sat &&
  /tmp/satori --audit --no-cache /tmp/cayley.sat
/tmp/satori discover-jordan "$D/albert.sat" > /tmp/albert.sat &&
  /tmp/satori --audit --no-cache /tmp/albert.sat
SATORI_GC=1 /tmp/satori discover-cubic "$D/roots_split.sat" > /tmp/cubic.sat &&
  SATORI_GC=1 /tmp/satori --audit --no-cache /tmp/cubic.sat
ruby "$D/run.rb" --cubic /tmp/satori
ruby "$D/run.rb" --pivots /tmp/satori
ruby "$D/run.rb" --statements /tmp/satori
ruby "$D/run.rb" --inference /tmp/satori
ruby "$D/run.rb" --characters /tmp/satori
ruby "$D/run.rb" --realize /tmp/satori
ruby "$D/run.rb" --complements /tmp/satori
ruby "$D/run.rb" --simple /tmp/satori
ruby "$D/run.rb" --tensor /tmp/satori
ruby "$D/run.rb" --exceptional /tmp/satori
```

Use `--statements` to run the 227 statement-only problems, 82 controls
and seven additional tests with a single missing premise. The statement
and inference suites check that discovery preserves the declarations and
imports and adds only indented proof steps. A replay with an admission
or a named axiom receives no credit. The permitted arithmetic, ring and
SAT checker tags are the same ones allowed by proof automation.

The release at
`1c2446cb8` left all three [paired-coordinate statements](hyperbolic.sat)
open. This pass solved all three and the old checker replayed the proofs.
These are development examples. The [historical survey](../history/README.md)
measures a separate selection including problems that remain open.

In one local release run bare `auto` solved 18/227. Discovery solved
227/227 in 23.410 seconds and printed 661 witnesses including 597
lambda expressions, plus 17 intermediate lemmas. All 82 controls stayed
open in 23.665 seconds. The seven missing-premise variants also remained
open. An uncached audit replayed all 227 proofs and 181 reference
comparisons in 21.460 seconds. These are single observations with
focused specs running concurrently and imports built in-process
(`SATORI_IN_SUBBUILD=1`). Timings include loading the proof libraries
and are not comparable with the earlier warm-import measurements. An open goal
alone does not establish that a statement is false. In particular, the
control with x² = y² = 0 tests the absence of a polynomial power basis.

An earlier comparison of `e617c7304` and `2afd71f54` on 206 shared
statements and 74 controls found identical output. With the previous sources
rebuilt using the current toolchain, a warm run took 3.478 seconds for
the statements. The build at `2afd71f54` took 3.446 and 3.456 seconds. Controls took
3.791 and 3.948 seconds before, 3.708 and 3.721 seconds after. The
original binary built with an earlier toolchain was faster on both
sets. These small samples do not establish a speedup.

An earlier matched timing check ran 67 statements and
23 controls unchanged with releases at `33690c92c` and `15081b5eb`. After warming
imports I ran the old, new, new and old binaries in that order. Each
run checked every result. Times include process startup and loading
the cached imports. The percentages compare two-run means on one Mac.

| Input | `33690c92c` (s) | Weighted search (s) | Reduction in elapsed time |
| --- | ---: | ---: | ---: |
| 67 solved problems | 4.295, 4.235 | 2.926, 2.890 | 32% |
| 23 open controls | 3.679, 3.696 | 3.241, 3.217 | 12% |

| Added problems | What search must produce |
| --- | --- |
| [Four inequalities and identities](invention.sat) | A shifted square, a proportionality, a quadratic decomposition and an equality multiplied by a chosen variable |
| [Five constrained functions](synthesis.sat) | Polynomials satisfying interpolation, a finite difference, reflection, signs and bounds |
| [Two numerator problems](numerators.sat) | Homogeneous forms satisfying normalization and two transformation conditions |
| [Two inversion problems](inversion.sat) | Compositions of checked S and T laws, including the upper half-plane guard |
| [Four exponent problems](weights.sat) | Two packing degrees and weights, an unrelated scaling law and a joint fit to two data points |
| [Five recursive problems](recursive.sat) | Proofs with nested intermediate facts or successive independent lemmas |
| [Six refinement problems](refinement.sat) | Functions with global upper or lower bounds, strict positivity, prescribed zeros or an unknown exponent |
| [Three branching problems](dag.sat) | Simultaneous obligations with shared subproofs and distinct local contexts |
| [Five rational functions](rational.sat) | Circle coordinates and kernels with shifted, repeated or redundant factors |
| [Nine norm identities](norms.sat) | Explicit square terms, including three unknown quadratic extension parameters |
| [Nine series problems](orders.sat) | Six leading terms, a symbolic product and two joint searches for orders, degrees, weights and functions |
| [Five weighted routes](weighted.sat) | Prefer applicable library rules to expensive general-purpose tactics |
| [Ten coordinates](coordinates.sat) | Two translations, five hidden compositions and three norm identities |
| [Twelve algebraic extensions](extensions.sat) | Seven relations, two inverse maps and three choices of generator |
| [Five representations](representations.sat) | Competing degrees and translated coordinates with side conditions |
| [Eight ideal computations](ideals.sat) | Direct multipliers, elimination polynomials and equalities using higher-degree multipliers |
| [Six primitive elements](primitive.sat) | Three free generators with simultaneous inverses and three parameter searches |
| [Eight larger systems](systems.sat) | Eliminate up to six variables and track up to eight original equations |
| [Nine larger quotients](quotients.sat) | High powers, a repeated root, inverse coordinates and a nine-point grid |
| [Ten free generators](generators.sat) | Nonlinear combinations, rational normalizations and simultaneous recovery of up to six coordinates |
| [Ten ordering problems](ordering.sat) | Nonlinear triangular systems, permuted variables, four independent blocks and twelve original labels |
| [Eight constrained generators](representatives.sat) | Signed, rational and zero parameters, repeated points and samples outside the variety |
| [Four products from roots](roots.sat) | A cubic with the Frey roots, moving roots with duplicates, a symmetric quartic and three free parameters |
| [Two error bounds](rational.sat) | Positive-denominator inequalities over the reals and rationals |
| [Two symbolic powers](weighted.sat) | Distribute an unknown power over a product and use a local equality |
| [Six curve problems](curves.sat) | Recover Weierstrass coefficients, select a sign, infer a scalar, prove nonsingularity and check a coordinate change |
| [Three transport problems](transport.sat) | Synthesize coordinate actions and connect local implications using an invented curve |
| [Eight physics problems](physics.sat) | Recover linear factors, exchange coefficients in two and four coordinates and an effective bond weight |
| [Seven bridge problems](bridges.sat) | Invent missing arguments, compose maps, join two implications and check side conditions |
| [Six symmetries](symmetry.sat) | Solve polynomial constraints on linear and affine maps and an infinitesimal generator |
| [Four ordered product problems](exchange.sat) | Specialize exchange and covariance to arbitrary lists, check Jacobi and recover a missing operation |
| [Six bracket problems](brackets.sat) | Recover an unknown bilinear operation, choose an orientation and fit a rational scale |
| [Six composition problems](composition.sat) | Infer 14 functions jointly from polynomial observations, including coupled and cubic changes of coordinates |
| [Eight norm compositions](lifts.sat) | Recover 30 coordinates of products, including a nonlinear chart, reversed order and a lift to eight dimensions |
| [Four larger products](products.sat) | Synthesize 32 functions of up to 16 arguments, including a reversed product and a permuted weighted norm |
| [Three hyperbolic forms](hyperbolic.sat) | Recover 20 linear coordinates paired into products, with scaling and nonadjacent slots |

[Auxiliary objects and physics](OBJECTS.md) gives the inputs and the
limits of each experiment, including which modular results are explicit
hypotheses. The modular contradiction is conditional. The general
Fermat statement in the historical survey remains open.

### From an exchange polynomial to a proof file

The [six inputs](raw_exchange.sat) are expanded scalar polynomials with
no supplied theorem statements. The command sees each input as three
blocks of coordinates. The examples include a negative update scale, a
three-dimensional form with an unused coordinate and a dense four-dimensional
form with six independent nonzero entries.

For each input, `discover-exchange` generates 16 checked theorems. They
include the bracket reconstruction, the Jacobi relation, a parameterized
symmetry with its inverse, preservation of the original polynomial,
and induction for a swap at any position in an ordered word. A separate
audit runs the printed file, then checks the bracket, the matrix defining
the symmetry and the exchange coefficient against independent formulas.
It also checks the exact swap and covariance signatures with arbitrary
terminal functions. These 96 generated theorems and 30 comparisons are
counted separately from the statement-only results. All seven
[out-of-model polynomials](bad_exchange.sat) must be rejected.
On the same run, generation took 0.927 seconds and uncached replay
with reference checks took 0.942 seconds.

See [the search model and its limits](OBJECTS.md#discovery-from-a-polynomial).
The command imports only `list`, so the existing exchange theorems
are unavailable to the generated proof.

### From a single update to an algebra

The [12 input families](actions.sat) supply polynomial updates. Satori
learns a closed family of transformations, infers an ordered composition
law and compares representations with DETOUR. The examples include
complex and dual number multiplication, a three-round cascade, an
ordered central extension and a cubic shear. The [method and limits](ACTIONS.md)
describe what is inferred, what is assumed and which identities the
checker verifies.

In the same release run, generation took 0.086 seconds. An uncached
audit replayed 238 generated laws and 58 independent checks of the
embeddings, products and quadratic forms in 0.187 seconds. All nine
[unsupported families](bad_actions.sat) were rejected. The release
at `e617c7304` replayed the generated file and failed at `central.compose3`
when the ordered cross term was reversed. These counts are separate
from the statement-only and exchange results.

### From an invariant to a representation

For each of [13 scalar forms](invariants.sat), the search recursively
discovers coordinates, embeds them in a weighted quadratic form and
solves for a multiplication table. It also checks whether the product
stays inside the original coordinates. [The construction and limits](INVARIANTS.md)
describe the search grammar, the two-sided chart checks, the distinction
between associative and alternative products, and the independent
reference calculation.

In the same run, generation took 0.333 seconds. A fresh audit replayed
370 laws and 113 reference checks in 0.475 seconds. All nine
[unsupported forms](bad_invariants.sat) were rejected. The release at
`2afd71f54` also checked the new proofs and rejected a flipped sign in
`five.mul8`, including a failure at `five.normMul1`. These results are
separate from the eight statement-only problems.

### From a quadratic form to a product and its derivations

For [six forms](algebras.sat), `discover-algebra` gives a constructive
upper bound and an impossibility proof. Five examples have matching
bounds. For the five-variable rational form the solver proves that at
least five weighted bilinear squares are necessary and constructs eight.
The [algebra notes](ALGEBRAS.md) describe the bounds, the recovered
derivation spaces of dimensions three and fourteen, and the generated
Lie bracket proofs.

Generation took 7.686 seconds. A separate audit replayed 533 laws and
39 checks in 7.739 seconds. The checks compare every product component
to an independent formula and test infinitesimal preservation of the
ambient norm. The command rejected all five [unsupported inputs](bad_algebras.sat).
The checker at `73d0d8d7f` replayed all 533 laws. Doubling a coefficient
in the first Gram equation caused `binary.lower`, `triple.lower` and
`tilted.lower` to fail. Adding p₁q₁ to `oct.bracket1` caused the first
commutator mismatch at `oct.closed3`. These counts are separate from
the statement-only problems.

### From a split norm to a root system

The [split quaternion](roots_small.sat) and [split octonion](roots_split.sat)
inputs contain one norm apiece. `discover-roots` learns a multiplication
and a split basis, lifts each algebra to Hermitian 3×3 matrices, and
finds a diagonal subalgebra of each derivation space. The [construction
notes](ROOTS.md) describe the output and limits of the search.

The quaternion case gives A₁ and C₃ with 275 generated proofs and
56 independent comparisons. The octonion case gives G₂ and F₄ with
652 proofs and 132 comparisons. The benchmark reconstructs every
matrix entry from the original product and checks each weight against
the eigenvalue action. It also enumerates the groups generated by the
simple reflections. Corrupting an elimination coefficient, a Cartan
entry and a reflection made the checker reject `cayleyHerm.span27`,
`cayleyHerm.cartan0_0` and `cayleyHerm.reflect3_1` respectively.

The [positive-definite input](albert.sat) uses `discover-jordan`.
It checks the real Albert product and the complete space of linear
derivations in 249 proofs, with 72 matrix-entry comparisons. The
[unsupported inputs](bad_roots.sat) exercise rejection in the split
search, including a definite form, a proper lift and a nonlinear chart.

| Input | Generation and checking | Fresh audit with reference checks |
| --- | ---: | ---: |
| Split quaternion | 2.247 s | 2.403 s |
| Split octonion | 28.927 s | 28.551 s |
| Positive-definite octonion | 65.460 s | 67.071 s |

These are observations from the same local release run. The two larger
cases spend much of their time proving that the computed derivations
span the whole space. Both replay the general matrix product rule on
basis vectors.

### From a Jordan product to a cubic and a triple system

The [cubic benchmark](CUBICS.md) reuses the three norm inputs above.
`discover-cubic` recovers the characteristic coefficients by eliminating
two unknowns from the generic matrix identity. It computes the full
infinitesimal stabilizer of the polarized determinant and derives the
A₅ and E₆ diagrams in split coordinates. A separate search solves for
six quartic coefficients up to scale. The generated proofs include the
Freudenthal identity for two arbitrary vectors.

| Input | Stabilizer dimension | Triple system dimension | Proofs | Reference checks |
| --- | ---: | ---: | ---: | ---: |
| Split quaternion | 35 | 32 | 514 | 74 |
| Split octonion | 78 | 56 | 1,123 | 162 |
| Positive-definite octonion | 78 | 56 | 460 | 78 |

The [independent checks](cubic_checks.rb) reconstruct the determinant
using the three octonion norms and a mixed real part. They compare the
quartic to a fixed normalization. Four inputs outside the supported
chart family must fail. Run just this part with `run.rb --cubic`.
These are structured discovery experiments, separate from the 227
statement-only goals.

### Discovering representation decompositions, brackets and gradings

The [exceptional benchmark](EXCEPTIONAL.md) starts with three split
norms and twenty direct polynomial inputs. Weighted DETOUR compares
self-dual sums of primitive types in the norm cases and rational changes
of basis for the polynomials. Both paths recover the stabilizer and
decompose the tensor square, retaining independent projections for
repeated summands. DETOUR searches over bracket outputs, copy counts and
index patterns. The solver imposes Jacobi on linear combinations of
alternating projections and uses rational eigenvalue constraints to
select among solutions. With `discover-extension --height N`, it enumerates
primitive directions for a splitting element, rational changes of basis
and free coefficients through height N. The five-generator case
exhausts height 4 and succeeds at height 5. The tilted quartic succeeds
at height 1 because factoring Jacobi equations and solving the splitting
condition determine the large fractions directly.

The [five-variable quadratic](tensor_deepframe.sat) runs twice.
With `--max-copies 1 --height 1` the solver finds A₃ in the original
basis. Requiring dimension 21 gives B₃ on two copies. The benchmark
checks both actions against the polar form. The split condition on a
double weight determines the one-copy coefficient 2/7, or 1/7 with
[interchangeable pairs](tensor_swaps.sat). Earlier runs needed 19
and 18 distinct bases respectively. A focused spec retains the
backtracking test by requiring a fixed coefficient of −1.

The benchmark also asks `discover-extension --prove-impossible` for
[six proofs of a split obstruction](tensor_obstructions.sat). They
include a quartic with a nonzero nilpotent symmetry. With
`--max-copies 1`, Satori proves that the [binary cubic discriminant](tensor_cubic.sat)
and a [change of coordinates](tensor_hidden.sat) admit no nonzero
alternating equivariant map into the module or its stabilizer. Jacobi
then forces the scalar action of any auxiliary output to vanish. The
same two inputs yield G₂ constructions on two copies.

Four `--prove-impossible --copies N` cases check that projected Jacobi
forces the entire matrix of adjoint coefficients to vanish in the
parity family. The benchmark derives this from three independently
written cyclic terms. Six ordinary `--prove-minimal` cases pair a positive
witness with the obstruction for every smaller positive copy count.
The binary cubic still fails with a one-copy cap.

Four mixed exclusions allow module outputs. For the discriminant the
benchmark checks all 16 ordered input pairs of a general bilinear map.
For the sextic it substitutes actual products of vector coefficients
and sums over every intermediate copy. The two-copy discriminant and
traceless determinant are refusal controls for different reasons. The
former has a construction and the latter leaves the enlarged linear
system inconclusive.

The [mixed construction](EXCEPTIONAL.md#three-active-outputs) recovers
A₅ from three presentations of the traceless determinant. Two runs ask
for the minimum with no dimension target. The third asks for dimension
35 and leaves the construction choice to DETOUR. Independent checks
cover every module action, the three cyclic products, both projections
in matrix coordinates, and all eight coefficients of a competing
two-copy bilinear map. The same determinant also has a one-copy minimum
when the output types are free.

With [singular pairings allowed](EXCEPTIONAL.md#singular-pairings) all three
presentations have mixed minimum two. A [catalecticant on binary
quartics](tensor_quartic.sat) exercises the three choices on a
five-dimensional representation. The benchmark computes its second,
third and fourth transvectants independently from binomial coefficients.

The [arbitrary auxiliary space](EXCEPTIONAL.md#arbitrary-auxiliary-spaces)
suite runs with `--complements`. Eight minimum proofs and five
obstructions cover arbitrary complements, invariant complements, forms
with compact stabilizer and a form with no infinitesimal symmetries.
The [independent checks](complement_checks.rb) compare the graph
coordinates, test centrality on smaller examples and change one
coefficient of a wedge. A second mutation removes the input action
from the proof that derives a rank obstruction from Jacobi.
The two [weight tests](tensor_complements.sat)
isolate an adjoint channel available only on ordered pairs and one
that is impossible for every finite multiplicity.

Use `ruby "$D/run.rb" --compare-tensor --complements BASELINE CANDIDATE 3`
with release binaries that support both modes. This alternates process
order, requires byte-identical certificates and measures generation and
fresh audit separately for the cubic, quartic and traceless determinant.
In a local three-pair release comparison, enabling the ring checker's
factor reuse and accumulator changes reduced median total time from
2.697 s to 2.227 s. The traceless determinant accounted for most of
the reduction. Both binaries included the projected Jacobi proofs.

The [simple extension suite](simple_checks.rb) runs with `--simple`.
It covers A₂, B₂, G₂, C₃ and A₅ over ℚ, C₃ and D₅ over ℝ, and
requires a nonidentity change of basis on the shifted A₅ problem.
The D₅ case asks for exactly 45 dimensions. Four copies are necessary
under the faithful copy-action bound in that dimension.
For each bracket, Ruby reads the structure constants, squares the
reported adjoint matrix and computes both orbit ranks independently
with rational arithmetic. A fresh audit checks every generated theorem.
Seven mutations separately break the rank-one identity, ideal stability,
the one-copy coordinate, the commuting action, Jacobi, auxiliary
activity and reconstruction by the dual frame. Each must fail at the
intended theorem. See the [scope of the lower bounds](EXCEPTIONAL.md#simple-extensions).

The same command runs 16 inference problems with bare `auto`,
statement-only `prove` and a fresh replay. The [predicate cases](predicate_inference.sat)
include left and right radicals, equality of intertwining maps and
separation from cyclic trace identities. The [projection cases](projected_identities.sat)
exercise Jacobi on two copies, a product derivation and indexed trace
entries. Removing a necessary local law in each case must leave the
goal open.

Run `ruby "$D/run.rb" --total /tmp/satori` for the
[ambient dimension suite](total_checks.rb). It independently reads
the change of basis, structure constants and scalar response, checks
the centralizer and response rank by rational elimination and audits
the generated proofs.
The eight cases include repeated adjoint copies, a sheared input,
a real specialization and a 45-dimensional target. A full run
replays 3,914 generated theorems. Five controls break the restriction,
action, response, inverse and lower bound one at a time.
The [two dimension questions](EXCEPTIONAL.md#total-dimension) have
different hypotheses. The suite reports the bound from the embedded
inputs separately from the minimum for the full observed response.

Use `ruby "$D/run.rb" --input /tmp/satori` for the
[independent input suite](input_checks.rb). It passes only the polynomial
to `discover-extension --prove-input`. Its 23 input-only cases cover coordinate
changes, both scalar fields, quadratic extensions and the cubic
[metric obstruction](EXCEPTIONAL.md#the-binary-cubic). The harness checks
the bracket, seed rank, primal and dual spans, centralizer dimension
and the rank of the forced Gram matrix when present. It replays each
certificate without the module cache and requires damaged statements
to fail at the intended theorem.

Use `ruby "$D/run.rb" --sl2 /tmp/satori` for the representation
theorems and 16 input-only sl₂ cases. The harness reconstructs the three
generators as rational matrices in the source basis and checks their
commutators and every weight line. For the [dense cubic](tensor_tall.sat)
and [dense quartic](tensor_skewquartic.sat) it checks that all pencils
through the former height limit of 16 fail, then requires a certificate
with `--height 1`. The [binary decic](tensor_decic.sat) and its
[shear](tensor_decic_shear.sat) exercise the eleven-dimensional string.
Separate audits cover complete reducibility and the finite rank argument.
Negative tests change the intertwining identities, the embedding
hypotheses and the dimension lower bound.

Use `ruby "$D/run.rb" --minima /tmp/satori` to test the sharp bounds
with plain `--prove-input`. The first session combines the rational
quintic and real octic. The second combines [degree 12 over ℚ](tensor_dodecic.sat)
and [degree 14 over ℝ](tensor_tetradecic.sat). The third takes a
[degree-22 form over ℚ](tensor_degree22.sat) to F₄. The benchmark requires
`rootBound` to have the same hypotheses as `abstractBound`. It verifies
the source generators, simple witnesses, Cartan data and adjoint
characters, then audits each script. Raising any minimum by one must fail.
For degree 22 the equality theorem also has to construct a symmetric
26-dimensional representation. Replacing its form by an alternating
one must fail.

The degree-12 and degree-14 cases check 126 and 95 classical characters respectively.
The independent weighted diagram enumeration covers 921 and 516 diagrams.
For degree 12 one B₄ candidate passes the adjoint test but fails the
defining character test. For degree 14 no smaller candidate passes the
adjoint test. Both B₄ and C₄ admit the degree-14 string at dimension 36.
For degree 22 the independent checks cover 126 classical characters
and 1,650 weighted diagrams below the F₄ endpoint. The reference F₄
calculation uses the long and short roots in four Euclidean coordinates.

Both suites also run ten [dimension tests](carrier_checks.rb) on the
[binary quintic and octic](EXCEPTIONAL.md#binary-quintic-and-octic).
Each runs over ℚ and ℝ, after a rational shear, a real coordinate
permutation and a signed rational rescaling with an axis swap.
Each proves an unconditional interval, 18–36 or 15–24. The first three
presentations use `--classified` to check both `rootBound` and the
additional conditional proofs.
The last two use `--bounds` alone. The harness reads the
marked generators and the adjoint character from the printed brackets
and verifies the Cartan matrix, Weyl group and simplicity witnesses.
It checks 95 classical characters for the quintic and 47 for the octic
by taking differences of weight multiplicities.
For each source dimension in 18–35 and 15–23 it also checks every
possible simple complex quotient type of at most that dimension.
This covers 141 and 51 pairs respectively. A scan of 516 and 111
weighted Dynkin diagrams leaves eleven labelings with possible adjoint characters.
All eleven fail the defining character test. The same check accepts
the B₄, C₄ and A₄ endpoint examples. The generated `factorBound`
and `rangeBound` proofs derive the quotient dimension comparison and
the two sharp bounds under the explicit
[classification hypothesis](EXCEPTIONAL.md#excluding-the-remaining-dimensions).
Both modes check the unconditional `simpleQuotient` construction.
Only real sources get the extra conclusion q = n or 2q = n, leaving
eight and five dimension and type pairs respectively. The harness
also enumerates 10,588 labeled trees through rank five with Cartan
edge products in {1,2,3}. It checks the leading principal minors
exactly and verifies the family counts of all 305 positive cases,
grouping dual edge orientations together. A separate `diagramBound`
test requires the generated proof to use the constructed quotient
and the [diagram recognition premise](EXCEPTIONAL.md#constructing-a-simple-complex-quotient).
It independently reads the complex matrices, checks the signature and
closes their real Lie span in exact rational arithmetic. The results
have dimensions 48 for su(4,3) and 24 for su(3,2). The harness audits
the multiplicity, pairing, representation and Jacobi arguments. It
also weakens hypotheses, raises claimed lower bounds and damages
the Hermitian identities to check rejection. Additional mutations
remove an imaginary pairing test, change the transpose sign, break
the projection law and weaken the size restriction on exceptional types.
Further tests remove the nonzero bracket, corrupt scalar extension,
drop directness or spanning in the dimension proof, and allow an
incorrect diagram or a quotient of the wrong dimension.

Use `ruby "$D/run.rb" --cartan /tmp/satori` for the
[Killing form and root spaces](EXCEPTIONAL.md#killing-form-and-root-spaces).
This checks the new prelude proofs and their rejection cases, then
processes a rational quintic and a real octic in one discovery session.
For a focused rerun use `ruby "$D/run.rb" --basis /tmp/satori`. It starts
with the simple-root proofs and includes the diagram tests and the same
two discovery problems. [Independent checks](fundamental_checks.rb)
compute dimensions by Weyl's product, recover the joint kernel of the
simple raising operators, close the orbit of its generator and compare
dual weights with multiplicities. Mutations damage the bracket, highest
weight, isolating word, invariant subspace and bilinear forms.

The ten carrier tests also check both sides of the centralizer calculation.
The harness reconstructs the full Killing matrix from the emitted brackets,
checks that each root pairs only with its opposite, verifies weight addition
for every nonzero structure constant and compares the restriction of the
matrix to the generated trace duals. It tests that one regular element
separates all the roots. The search receives only the invariant polynomials.

Use `ruby "$D/run.rb" --topology /tmp/satori` for the abstract
quotient and diagram checks alone. The [Dynkin checks](dynkin_checks.rb)
start from 30 Cartan matrices through E₈ and A₉, close the simple roots
under reflections and check 187,936 ordered root pairs. They hide the
node order and change coordinates by a signed shear. After recovering
the simple roots and Cartan entries they reconstruct the paths or forks
and send the arm heights, shapes and dimensions to Satori for audit.
For each recovered diagram, Satori checks that a permutation maps
every directed entry to the canonical matrix and derives the family
layout. The benchmark rejects a repeated node and reversed bonds.
The [exceptional tables](exceptional_tables.rb) enumerate all 498 roots
of G₂, F₄, E₆, E₇ and E₈. The harness compares the regenerated tables
byte for byte with the prelude. Satori checks the tables by reflection
and rejects damaged counts or bond directions. To regenerate them, run

```sh
ruby "$D/exceptional_tables.rb" > /tmp/exceptional_inventory.sat
cmp /tmp/exceptional_inventory.sat "$D/../../prelude/algebra/exceptional_inventory.sat"
```

The [inventory checks](inventory_checks.rb) produce a proof of the
complete root list on any matching quotient for each diagram. Root
subtraction and highest-root labels independently identify the same
16 fundamental adjoints. Satori certifies each on the abstract quotient.

For every ordered pair of distinct simple roots, the benchmark walks
from αⱼ in direction αᵢ until it reaches the first missing root.
It checks the resulting exponent against the Cartan entry. Each
`diagram.Serre` proof gives the raising and lowering relations and
the direct sum of the negative, Cartan and positive spaces modulo
the ideal. Transposing the B₃ exponent table must fail.

The [independent checks](classical_checks.rb) match all 1,326 classical
roots against signed vectors paired with their coroots. Coverage includes
B₂–B₈, C₃–C₈ and D₄–D₈, with the rank-two double bond counted once.
The [signed inventory checks](signed_checks.rb) apply the arbitrary-rank
theorem to these 18 diagrams and to each of B, C and D at ranks 9, 12,
16, 24 and 32. The 15 additional cases compare the resulting counts
with independent ambient root lists. They skip the full root-pair and
module searches.

The benchmark recovers 61 minuscule orbits on 2,502 weight lines and
checks both the coroot criterion and the Weyl dimension product.
Satori derives the generator relations, highest line, irreducibility
and matching Cartan weights for each. It certifies 14 symmetric forms,
15 alternating forms and 32 pairings with dual modules. For each of
the 61 tables, `diagram.Descends` constructs actions preserving the
pairing in every frame of a matching quotient. Tests damage the
top coefficient, the zero padding and the path independence claim.
Every A diagram exercises the arbitrary-rank
natural module construction. Negative controls include truncated lists,
repeated rows, a false reflection loop, a reversed bond, an incorrect
opposite weight, a changed lowering parity and a false transpose sign.
The quotient tests also change the root-string step, remove a generator
row, alter an ideal representative and swap the two transported actions.

### Highest-weight discovery

Supply a finite Dynkin type. Omit the labels to search in increasing
dimension, optionally fixing the exact dimension or the form. With
explicit comma-separated labels the solver constructs that module.
The first example has dimension 15 and a two-dimensional weight space
at (1,0).

```sh
/tmp/satori discover-highest A2 2,1 > /tmp/mixed-weight.sat &&
  /tmp/satori --audit --no-cache /tmp/mixed-weight.sat
/tmp/satori discover-highest --dimension 14 --form alternating C3 > /tmp/alternating.sat &&
  /tmp/satori --audit --no-cache /tmp/alternating.sat
ruby "$D/run.rb" --topology /tmp/satori
```

Nodes follow the path in order. In Dₙ, node n attaches to node n−2.
In Eₙ, node n attaches to node 3. Both use one-based numbering. For B and C the short and long end node,
respectively, comes last. In F₄ and G₂ the long roots come first.
The zero weight as input would give the trivial module and is excluded
from this faithful-action command. The default limit of 64 independent
columns bounds the size of the emitted matrix checks. Set
`--max-dimension N` before the type to change it.

The [search](../../lib/discovery/highest_certificate.w) reflects simple coroots
to generate the positive coroots. It visits each nonzero dominant
weight once by adding nodes in nondecreasing order. The Weyl product
increases on every branch, so a dimension above the cap rules out all
descendants. The solver builds the module by lowering and checks the
dimension again before testing its pairing. `--form` accepts `symmetric`,
`alternating` or `none` (a non-self-dual module). A failed search or the
order of the candidates is a solver result. The audit certifies the
returned module and any exhibited pairing.

The [highest-weight benchmark](highest_checks.rb) covers seven explicit
weights and eight searches without labels. It distinguishes the two
14-dimensional C₃ modules by symmetry, finds the A₂ adjoint and recovers
the A₆, B₄, C₄, D₅ and G₂ defining weights. It compares all 142 reported
multiplicities with the Weyl character formula by multiplying each
character by the signed orbit sum of ρ. Satori audits the local matrices,
invariant forms for self-dual cases, irreducibility, and eigenspace
dimensions on matching quotients. The controls corrupt a recovery
row, a repeated label, a multiplicity, a transpose sign and a Gram
inverse. The same run tests the 16 models used in `torus.read`.

Use `ruby "$D/run.rb" --highest /tmp/satori` to check the dimension-52
quotient and both F₄ orientations, including the two zero weights. The
standalone command starts at the long end, while the quotient numbering
starts at the short end. The benchmark also audits seven exclusions
in A₂, B₃, C₃, G₂ and F₄. It then requests the degree-22 proof with
`--classified`. Starting from eight simple generators in reverse order,
the independent checker reconstructs all 52 action matrices, with 372
dependent commutator paths through depth 11.

```sh
/tmp/satori discover-highest --prove-impossible --max-dimension 25 F4 > /tmp/f4-small.sat &&
  /tmp/satori --audit --no-cache /tmp/f4-small.sat
/tmp/satori discover-highest --prove-impossible --dimension 7 A2 > /tmp/a2-seven.sat &&
  /tmp/satori --audit --no-cache /tmp/a2-seven.sat
```

The [gap checker](../../prelude/algebra/highest_gap.sat) verifies the
coroot inventory against the transposed Cartan matrix. It multiplies
the Weyl factors with denominators cleared. Each split fixes one label
at its current lower bound or increments that bound. Monotonicity cuts
off an entire branch when its smallest product exceeds the target.
A low product closes a branch only after every label is fixed.

The resulting theorem quantifies over all natural label vectors. It
excludes solutions to the Weyl dimension equation and hence principal
characters satisfying the specialized Weyl identity.
The command rejects pairing constraints and reports a witness if a
requested dimension is attained.

Run `ruby "$D/run.rb" --discharge /tmp/satori` to test automatic
hypothesis discharge. The [four statements](discharge.sat) supply
stability, leading weight and support facts. The solver retrieves
checked rules by conclusion, matches missing parameters against
hypotheses and possible intermediate facts, and sends each premise
to DETOUR. The final square requires transporting stability through
a local implication before applying the character and Pieri formulas.
An independent serial audit checks the generated steps. The
[controls](discharge_failures.sat) omit a premise, offer an unrelated
spectrum or provide circular evidence.

The search is bounded. It visits up to eight predicate heads, follows
up to eight leading arguments and eight premises per imported rule,
and keeps at most 32 rules. Candidate facts guide instantiation only.
Each application has to prove its actual premises in the current scope.

Use `ruby "$D/run.rb" --characters /tmp/satori` for the
[Casimir and constructive tensor checks](character_checks.rb).

```sh
/tmp/satori discover-highest --casimir F4 0,0,0,1 > /tmp/character.sat &&
  /tmp/satori --audit --no-cache /tmp/character.sat
/tmp/satori discover-highest --tensor A2 1,1 1,1 > /tmp/adjoint.sat &&
  /tmp/satori --audit --no-cache /tmp/adjoint.sat
```

* Seven spectra in A₁, A₂, B₂, C₃, G₂, F₄ and E₆ exercise the
  [general formula](../../prelude/algebra/weyl_casimir.sat). The
  [generator](../../lib/discovery/casimir.w) constructs the positive
  roots, metric, dual covectors and trace flow. A flow entry describes
  how much trace passes between rows. The construction distributes the
  trace across repeated weights without choosing individual root operators.
  The checker verifies these data and the gap at the highest weight.
  `wc.productFormula` derives the radial identities from the denominator
  product and a linear operator acting by squared norm on orbit monomials.
  These properties and a unital signed Weyl action remain hypotheses.
  `cas.quotient` additionally requires a regular evaluation point.
* Six [tensor products](../../lib/discovery/highest_tensor.w) exercise
  the joint kernel of the raising operators, lowering along basis paths
  and inversion of the full embedding matrix. The columns of `cg.J` map
  summand coordinates into tensor coordinates in left-major order.
  `cg.P` maps back. The adjoint square splits as 27 + 10 + 10 + 8 + 8 + 1.
  The two 8s have separate columns and projectors. Each test checks
  labels against the actual rows, idempotence, separation and recovery.
  The default limit of 64 applies to the whole product. Increasing the
  limit can also exceed the checker's finite evaluation budget.
* Eight altered claims must evaluate to false. The runner also rejects
  five malformed, incompatible or over-budget requests.

Use `ruby "$D/run.rb" --weyl /tmp/satori` to audit the following cases.

- Synthesize 14 spectra across A₁–A₄, B₃, C₃, C₄, D₄, G₂, F₄, E₆
  and E₇. These include both E₆ duals, the alternating E₇ 56 and
  repeated weights in A₂ and A₃. The [independent check](weyl_checks.rb)
  recovers lowering depths by inverting the Cartan matrix and compares
  every coefficient of the principal character polynomials.
- Check the translated character formula for all 14 spectra. For the
  eight minuscule squares independently rebuild the reflection orbit,
  select the dominant translates and compare every label and dimension.
  The E₇ square gives 1 + 133 + 1,463 + 1,539 = 3,136.
- Prove the E₆ dimension gaps 2–26 and 28 and the E₇ gap 2–55.
  Reject attempts to exclude 27 and 56 and 17 damaged claims, including
  omitted and spurious terms, wrong sizes, invalid orbit assumptions,
  broken cancellations and an incorrect moment identity.
- Starting from a [ternary contraction of a binary form](tensor_degree16.sat),
  recover the 78-dimensional bracket, its six principal strings, both
  27-dimensional actions and their invariant pairing. Audit the sharp
  bound of 78 from the input embeddings alone. Independently check
  296 classical characters, 5,133 diagrams and all 8,349 residual
  partitions in the F₄ moment exclusion.

```sh
/tmp/satori discover-highest --weyl --form alternating E7 > /tmp/e7.sat &&
  /tmp/satori --audit --no-cache /tmp/e7.sat
/tmp/satori discover-highest --weyl E6 > /tmp/e6.sat &&
  /tmp/satori --audit --no-cache /tmp/e6.sat
/tmp/satori discover-extension --prove-input --classified "$D/tensor_degree16.sat" > /tmp/degree16.sat &&
  /tmp/satori --audit --no-cache /tmp/degree16.sat
```

To reproduce the prelude tables from the repository root, run

```sh
bin/tungsten -o /tmp/highest-models --release --no-lto "$D/highest_models.w"
/tmp/highest-models > /tmp/highest-tables.sat
cmp /tmp/highest-tables.sat "$D/../../prelude/algebra/highest_tables.sat"
bin/tungsten -o /tmp/highest-f4 --release --no-lto "$D/highest_f4.w"
/tmp/highest-f4 > /tmp/highest-f4.sat
cmp /tmp/highest-f4.sat "$D/../../prelude/algebra/highest_f4.sat"
bin/tungsten -o /tmp/highest-e6 --release --no-lto "$D/highest_e6.w"
/tmp/highest-e6 > /tmp/highest-e6.sat
cmp /tmp/highest-e6.sat "$D/../../prelude/algebra/highest_e6.sat"
for table in highest_e7 highest_middle; do
  bin/tungsten -o "/tmp/$table" --release --no-lto "$D/$table.w" &&
    "/tmp/$table" > "/tmp/$table.sat" &&
    cmp "/tmp/$table.sat" "$D/../../prelude/algebra/$table.sat" || exit 1
done
```

### Realizing the Weyl character

Run the [realization checks](realization_checks.rb) or generate and audit
a single proof from the Tungsten root.

```sh
ruby "$D/run.rb" --realize /tmp/satori
/tmp/satori discover-highest --realize G2 0,1 > /tmp/g2-real.sat &&
  /tmp/satori --audit --no-cache /tmp/g2-real.sat
```

The inputs are the Dynkin type and highest weight. The nine cases cover
A₁ through A₄, B₂, B₃, C₃, D₄ and G₂. Each generates a theorem
`ch.character` whose sole parameter is the real torus point. The
[search](../../lib/discovery/weyl_realization.w) supplies finite
witnesses for the following proofs.

* **Signed action.** Right multiplication by a simple reflection changes
  one matrix column. The checker verifies the starting matrix, all
  transitions, involutions, predecessor indices and sign changes.
  `wd.Weyl` proves that all reflection words occur and their signs are
  well-defined. Distinct images of ρ separate the transformations.
* **Linear operator.** [The torus proof](../../prelude/algebra/weyl_torus.sat)
  uses Zorn’s lemma to extend differentiation at zero to a linear
  functional on all real functions of one variable. It differentiates
  along Cartan coordinates twice and contracts with the weight metric.
  Although the extension uses choice, its action on each exponential
  monomial is fixed. Simple-root duality implies that the squared-norm
  eigenvalue is invariant under every chamber transition.
* **Denominator.** [The product proof](../../prelude/algebra/weyl_denominator.sat)
  keeps twice each exponent in a sparse coefficient table. Two
  permutations with checked inverses account for the positive and
  negative shifts at every step. The endpoint rows must be exactly the
  signed Weyl translates of ρ, with zero coefficients on all remaining
  rows. D₄ needs at most 320 slots per step for 4,096 possible terms.
  Each case checks the vanishing denominator at the origin and a
  nonvanishing value at an independently chosen regular point.
* **Abstract quotient.** [The descent proof](../../prelude/algebra/weyl_quotient.sat)
  identifies the simple-root combinations with the complete quotient
  root list and verifies their Dynkin coordinates. It uses `hw.Spectrum`
  to obtain an irreducible action and reads each label from its
  simultaneous eigenvectors. These conclusions quantify over all
  `diagram.Nodes` with the certified Cartan entries.

The finite search has a 256-chamber limit in addition to the usual
representation dimension limit. It reports an error before emitting
a partial table. The benchmark tests this limit on F₄ and checks four
incompatible command lines. Fifteen damaged claims must evaluate to
false, including duplicated chambers, wrong root lengths, a lost
negative shift, an incorrect inverse and a spurious residual term.

### Concrete quotient actions

In the mixed C₄ and A₄ run the [operator checks](operator_checks.rb)
read the simple generator matrices from each printed action. A second
traversal reverses their order, eliminates using the largest pivot
first, and reconstructs every other matrix independently. It checks
1,040 dependent paths across four C₄ modules and 704 across four A₄
modules. The longest selected words have lengths seven and four.
The mixed script also proves abstract descent for the 8-dimensional
C₄ module and all four A₄ modules.

The Tungsten specs cover [inventory and order](../../spec/dynkin_discovery_spec.w)
and [fundamental modules](../../spec/fundamental_module_spec.w). Cases
include both multiple-bond orientations, a missing root replaced by a
duplicate, an inconsistent reflection cycle, the 252-dimensional A₉
exterior power, B₇ spin, D₈ half-spin and the 27- and 56-dimensional
E₆ and E₇ modules. The solver receives no expected dimensions.
The [quotient spec](../../spec/operator_paths_spec.w) removes the scalar
center from gl₂, gl₃ and gl₄ and compares the recovered matrices with
the trace-free action. Cases include rational changes of basis, shifted
representatives, redundant generators, inconsistent images, a missing
direction and a proposed kernel that fails the ideal condition.

Use `ruby "$D/run.rb" --carriers /tmp/satori` for those ten cases and
four search checks shared with `--input`. These cover automatic
deepening through height five, the 55-dimensional B₅ construction on
five copies and impossibility proofs for the binary cubic on five and
eleven copies. The last case checks that indices (1,11) and (11,1)
remain distinct.

Use `ruby "$D/run.rb" --compare-tensor --simple BASELINE CANDIDATE 3`
for alternating release runs on G₂, C₃ and A₅. Both executables must
support the same proof format. The harness checks byte identity and
includes process startup, discovery, certificate generation and a fresh
uncached audit.

In an earlier three-pair release check, enabling the simplifier's closed
coordinate evaluation reduced the median time for those three inputs
from 4.297 s to 3.414 s (20.6%). Median child CPU time fell from
4.866 s to 3.810 s. Both executables generated the same simplicity and
trace proofs. Those measurements predate the derivation of the
projected laws from the abstract decomposition.

The tensor runner also checks 35 statement-only problems with bare
`auto`, `prove` and a fresh audit. Run just these with `--pivots`.

* [Fifteen field equations](pivots.sat) use only the core prelude.
  They cover a skew action, repeated factors, determinants through
  order four and recovery of one mass among five locations.
* [Four discrete problems](discrete_pivots.sat) import `arith`.
  The integer and natural proofs use a checked cross-sum implication.
* [Four applications](moment_recovery.sat) import the new finite
  moment theorems. Two ask for a coordinate on an arbitrary finite
  set of distinct points. Two require only one isolated location.
* [Two transfer problems](moment_transfer.sat) reuse the
  [proof for different supports](../../prelude/algebra/moment_transfer.sat).
  The weighted sums must agree for an arbitrary test function and for
  the indicator of a point. The controls remove the highest moment.
* [Ten simultaneous witness problems](affine_witnesses.sat) include
  a sharpness test for that bound. Satori finds weights 1 and 3 at
  locations 0 and 2, and weights 3 and 1 at locations 1 and 3. Both
  have moments 4, 6 and 12 through order two, but the cubic moments
  are 24 and 30. It also finds two probability distributions by
  requiring unit mass. The other tests cover fractional solutions,
  strict inequalities, disequalities and integrality.

The release at `88932d5a6` solved 0/29 with `auto` and 2/29 with
`prove` on the three groups independent of the new prelude. Both
commands now solve all 29, plus the six applications of new lemmas.
The runner removes 33 individual separation conditions or index bounds
and two highest moments. Together with [seven infeasible systems](affine_failures.sat)
that makes 42 controls, all of which must stay open. These counts
are separate from the 227 earlier problems and the generated brackets.

Run `ruby "$D/run.rb" --compare-open BASELINE CANDIDATE` to time
the 22 field omissions and seven infeasible systems together. Each
version must return the same 29 open names. Across five pairs after
warmup, median elapsed time fell from 0.597 s at `88932d5a6` to
0.046 s and median child CPU time from 0.659 s to 0.044 s. These
cases favor sparse counterexamples. For instance, with two coincident
locations, moving one unit from one to the other preserves every
moment. This comparison measures unsuccessful search on that group
and includes startup.

Four dimension targets check minimality against the full space of
auxiliary matrices. The benchmark checks every module block, the first
and last copies' nonzero bracket, the root data and an independent
statement of the dimension bound. A standalone exclusion checks the
strict gap at three copies and refuses the equality case.
The [proof notes](EXCEPTIONAL.md#proving-obstructions) describe the
scope of these tests.

The [reference checks](exceptional_checks.rb) compare the tensor
dimensions with Weyl's dimension formula, check the weights and exchange
signs in Satori, and restrict the discovered brackets to each module
copy. Separate identities compare the two adjoint projections with
matrix products and the mixed bracket with binary sextic transvectants.
For four quartics on a 3 + 5 representation, the benchmark compares
the combined bracket with all nine entries of a matrix commutator.
The norm cases also check the inferred symmetries, auxiliary algebra,
quartic and stabilizer rank.

| Input | Stabilizer | Result | Fundamental gradings | Proofs | Reference checks |
| --- | --- | --- | ---: | ---: | ---: |
| [Binary cubic discriminant](tensor_cubic.sat) | A₁ | G₂ | 2 | 138 | 36 |
| [Split quadratic](tensor_quad.sat) | A₃ | B₃ | 3 | 274 | 57 |
| [Triangular change of coordinates](tensor_hidden.sat) | A₁ | G₂ | 2 | 147 | 36 |
| [Scaled quadratic with cross terms](tensor_diagonal.sat) | A₃ | B₃ | 3 | 287 | 57 |
| [Dense change of coordinates](tensor_dense.sat) | A₁ | G₂ | 2 | 147 | 36 |
| [Traceless determinant](tensor_adjoint.sat) | A₂ | A₂ | 2 | 226 | 40 |
| [Sheared traceless determinant](tensor_shifted.sat) | A₂ | A₂ | 2 | 243 | 40 |
| [Paired coordinate changes](tensor_crossing.sat) | A₂ | A₂ | 2 | 243 | 40 |
| [Dense rational eigenbasis](tensor_swap.sat) | A₂ | A₂ | 2 | 243 | 40 |
| [Three-generator direction](tensor_rotated.sat) | A₂ | A₂ | 2 | 243 | 40 |
| [Four-generator direction](tensor_height4.sat) | A₂ | A₂ | 2 | 243 | 40 |
| [Five-generator direction](tensor_height5.sat) | A₂ | A₂ | 2 | 243 | 40 |
| [Coupled quartic on 3 + 5](tensor_coupled.sat) | A₁ | A₂ | 2 | 420 | 45 |
| [Four alternating projections](tensor_twisted.sat) | A₁ | A₂ | 2 | 420 | 45 |
| [Factored Jacobi equations](tensor_tilted.sat) | A₁ | A₂ | 2 | 420 | 45 |
| [Hidden 3 + 5 representation](tensor_hiddenpair.sat) | A₁ | A₂ | 2 | 437 | 45 |
| [Binary sextic catalecticant](tensor_sextic.sat) | A₁ | B₂ | 2 | 200 | 44 |
| [Zero weight in dimension five](tensor_quint.sat) | B₂ | A₃ | 3 | 275 | 46 |
| [Inferred scale 2](tensor_reframe.sat) | B₂ | A₃ | 3 | 275 | 46 |
| [One copy, height one](tensor_deepframe.sat) | B₂ | A₃ | 3 | 275 | 46 |
| [Interchangeable pairs](tensor_swaps.sat) | B₂ | A₃ | 3 | 275 | 46 |
| [Two copies, dimension 21](tensor_deepframe.sat) | B₂ | B₃ | 3 | 237 | 59 |
| [Split binary](roots_binary.sat) | A₅ | E₆ | 6 | 1,322 | 259 |
| [Split quaternion](roots_small.sat) | D₆ | E₇ | 7 | 2,490 | 442 |
| [Split octonion](roots_split.sat) | E₇ | E₈ | 8 | 5,095 | 831 |

| Copy certificate | Input | Copies | Proofs | Reference checks |
| --- | --- | ---: | ---: | ---: |
| Exclusion | Binary cubic | 1 | 47 | 30 |
| Exclusion | Triangular substitution | 1 | 56 | 30 |
| Parity exclusion | Binary sextic | 2 | 78 | 17 |
| Parity exclusion | Traceless determinant | 2 | 110 | 19 |
| Parity exclusion | Binary cubic | 3 | 54 | 11 |
| Parity exclusion | Triangular substitution | 4 | 63 | 11 |
| Minimum | Binary cubic | 2 | 161 | 56 |
| Minimum | Dense substitution | 2 | 170 | 56 |
| Minimum | Traceless determinant | 1 | 227 | 40 |
| Mixed minimum | Traceless determinant | 3 | 736 | 124 |
| Mixed minimum | Sheared determinant | 3 | 753 | 124 |
| Construction in dimension 35 | Paired coordinate changes | 3 | 746 | 123 |
| Minimum | Binary sextic | 1 | 201 | 44 |
| Minimum | Five-variable quadratic | 1 | 276 | 46 |
| Minimum | Quartic catalecticant | 1 | 159 | 34 |
| Mixed minimum | Quartic catalecticant | 3 | 378 | 76 |
| Mixed, singular allowed | Traceless determinant | 2 | 321 | 76 |
| Mixed, singular allowed | Sheared determinant | 2 | 338 | 76 |
| Mixed, singular allowed | Paired coordinate changes | 2 | 338 | 76 |
| Mixed, singular allowed | Quartic catalecticant | 2 | 163 | 46 |
| Mixed exclusion | Binary cubic | 3 | 56 | 27 |
| Mixed exclusion | Triangular substitution | 4 | 65 | 27 |
| Mixed exclusion | Binary sextic | 2 | 93 | 17 |
| Mixed exclusion | Binary sextic | 4 | 93 | 17 |
| Minimum in dimension 28 | Six-variable quadratic | 2 | 389 | 71 |
| Minimum in dimension 36 | Six-variable quadratic | 3 | 469 | 87 |
| Minimum in dimension 45 | Six-variable quadratic | 4 | 604 | 104 |
| Minimum in dimension 36 | Five-variable quadratic | 4 | 432 | 83 |
| Exclusion in dimension 45 | Six-variable quadratic | ≤ 3 | 94 | 13 |

Nine unsupported inputs must fail. The audit also rejects thirteen changes
to input polynomials, symmetries, gradings, bases, projections, metrics and bracket
coefficients. Use `run.rb --tensor` for 23 constructions, 17
obstructions and 17 minimum certificates (13,605 proofs and 2,537
reference checks) or `run.rb --exceptional` for all 60 cases (22,512 proofs and 4,069
reference checks).

To [compare release executables](EXCEPTIONAL.md#timing-discovery-and-replay),
run `ruby "$D/run.rb" --compare-tensor BASELINE CANDIDATE`. Both must emit
identical certificates and pass fresh audits. Add `--higher` before the
paths for the four-copy tasks. Use `--moments` for the three changes of
basis. This mode permits different scripts across versions after auditing
both against the polar form, and requires repeatability within each version. The optional last argument is an odd
number of timed pairs, default five. The comparison reports elapsed time
and child-process CPU time for discovery plus fresh audit, including startup.

### Weighted DETOUR enumeration

[The proof graph](../../lib/discovery/discovery_frontier.w) uses a separate
arrival time for each route. At an alternative, the next possible
completion has the lowest cost of any live route. When a tactic has
several obligations its bound is the tactic weight plus the sum of
their bounds. Even a repeated obligation contributes at every use in
the printed script. Search itself runs only once for a shared goal.

Each label keeps a small list of offers. Search follows the least
bound to the next probe, then updates every affected ancestor.
A generated proof can settle a goal when no alternative has a lower
bound. Unused branches need no further probes. Sharing requires the
same conclusion, named hypotheses, local variables, depth and unfolding
allowance. Routes reaching that state can have different prior costs.

[The weights](../../lib/discovery/discovery.w) are heuristics. A structural step
costs one unit, an application two and `nlinarith` eight. `ring` costs
three for ordinary scalar equalities and ten for complex ones because
it normalizes both projections. Unfolding costs more on large goals.
Retrieval checks both ends of a relation and indexes arithmetic lemmas
by the heads of both operands.
For example, `0 ≤ x^4` with `0 ≤ x` available costs three units through
`pow_nonneg.rat` and `assumption`. Each of the first five weighted fixtures requires a
library application without falling back to `auto` or arithmetic search.

The [focused spec](../../spec/discovery_spec.w) tests an expensive
direct tactic against two competing reductions. Reversing the cost
ranking changes the winning proof. A separate test reduces a 31-node
conjunction tree to five distinct goals and still replays all 16 leaves.
The implementation is single-threaded. Bounded candidate generation,
probe limits and fixed-cost macros such as recursive lemma invention
preclude a guarantee of global optimality or minimum running time.

### Automatic coordinates

[Coordinate search](../../lib/discovery/coordinates.w) matches P = F(G) over ℚ
or ℝ with up to eight input variables. It normalizes G to be monic with
zero constant term and tries outer degrees k from two through eight.
Each exponent in the leading monomial of P must be divisible by k.
If L leads G and A leads F, a new lower term u of G first contributes
A k L^(k−1) u. This determines successive terms by exact division.
The solver then subtracts powers of G to recover F. Any leftover
coefficient rejects the decomposition.

Every successful degree supplies a route. When the subleading
coefficient of F is nonzero, translating its argument to remove that
coefficient supplies a second route. DETOUR charges one extra unit per
addition, multiplication or power in a function proposal. It also
accounts for the proof obligations from that proposal. For (x+2y)⁴,
search selects G = x+2y. Adding G(0,1) = 4 makes this route fail,
leaving G = (x+2y)² and F(t) = t². The separate audit checks both
choices. For x¹² with G(2) = 8, the surviving coordinate is x³.

In a translated power F((x−a)^k), the two highest coefficients give
the center a. After translating, all surviving exponents must be
multiples of k. Norm search can discover a coordinate without an
explicit composition in the goal. For example, it recovers t = x−2y+1
in the expanded skew quartic and proves
(t²−9)² + 3(4t)² = t⁴ + 30t² + 81.

### Products from prescribed roots

Given two to eight polynomial roots depending on parameters, coordinate
search normalizes and deduplicates the roots. It tries the product of
the corresponding monic linear factors in the last argument. The
remaining obligations can reject this choice. For example, prescribing
0, a and −b and requiring f(0,0,1) = 1 leads to x(x−a)(x+b). The
runner checks the resulting polynomial independently. The constraints
alone do not uniquely determine f. See the [history probes](../history/README.md)
for how much of the Frey construction this supplies.

### Algebraic extensions and inverse coordinates

[Extension search](../../lib/discovery/extension_witness.w) reduces successive
powers of a proposed generator H modulo the supplied polynomials Dᵢ.
Exact elimination seeks a dependence through degree 32. For a requested
coordinate T, search stops as soon as the remainders span T. Repeated
products use a sparse table of monomial reductions shared across all
generator trials for this ideal.

Every success produces an identity P(H) − T = Σ Qᵢ Dᵢ with T = 0 for
a relation. Small cases use direct division. For dense or high-degree
powers the solver reduces each step of Horner evaluation. A multiplier
q obtained at coefficient i contributes Hⁱq to the final multiplier.
This keeps the powers factored in the proof and lets the checker
independently expand both sides. For example, given x³ = 2 and y³ = 3,
the relation for x+y is (t³−5)³−162t³. The runner checks 26 relations,
including t³²−2 from a chain of five squarings. The degree-12 example
has an independent reference computed as a cubic norm.

### Choosing a primitive element

For a free generator the statement asks for H, one inverse polynomial
for each coordinate and a matrix of cofactors.
[Primitive search](../../lib/discovery/primitive_search.w) enumerates standard
monomials up to quotient dimension n = 32. Their span contains every
element of the quotient. The search also keeps the original axes as
possible short representatives. Each prescribed point value of H
cuts the coefficient space by one linear equation. The solver updates
an origin and the remaining directions by exact rational elimination.

A sample outside the common zero set can distinguish representatives
of the same class. If the initial search fails, a second pass adds an
ideal element for each such point. Choose an input Dᵢ nonzero there
and multiply it by one linear factor per earlier distinct sample,
vanishing at that sample but nonzero at the new point. The result can
correct the new value without changing earlier ones or the class.
Samples on the common zero set constrain the class itself. Repeated
points must prescribe the same value.

The rank of 1,H,…,Hⁿ⁻¹ measures how many independent coordinates H
can express. Search tries individual directions first. From a candidate
of rank r it tests H+tD along each remaining direction D. A minor of
the first r+1 powers has degree at most r(r+1)/2 in t, with a known
zero at t = 0. This bounds the number of failed samples on a line
before restarting from a better candidate. The coefficients of
different directions can change independently.

Why is it enough to look along individual directions for a rank increase?
Suppose some admissible element generates the finite rational algebra.
Over an algebraic closure it then splits into factors K[u]/(uᵐ), one
per distinct root of that generator's minimum polynomial. The power
rank of H is the degree of its minimum polynomial. For each distinct
constant value of H take the largest nilpotency index of H minus that
value in the corresponding factors, then sum these maxima.

Below full rank, either two constants coincide or a factor with m > 1
has zero linear coefficient. Some admissible direction must separate
such a pair or restore that coefficient, since an admissible generator
does so. Away from finitely many t, existing separations and nonzero
coefficients persist along this line. The rank therefore increases.
The minor bound above gives a finite test for this increase.

This reasoning concerns rank in exact arithmetic with rational point
constraints. The implementation caps dimension, interpolation size,
reductions, multiplication, elimination and certificate size. The
[focused spec](../../spec/ideal_order_spec.w) distinguishes rank
exhaustion, incompatible samples and a dimension limit. A search
failure supplies no kernel-checked impossibility proof. Extra side
conditions can reject all the proposed generators.

Only full rank qualifies for simultaneous recovery. For x³ = 2 and
y⁴ = 3, DETOUR selects H = xy³, giving x = H⁴/54 and y = H³/18.
On the Boolean cube it finds x+4y+2z and recovers all three bits.
The largest example has six variables and quotient dimension 32.
Its proof prints 43 functions, including the 36 multipliers checked
against the original equations. The [focused spec](../../spec/quotient_discovery_spec.w)
requires this proof to replay with `ring` alone.

For a supplied scalar family only the requested projection needs
to be recoverable. With parameter degree d, the determinant of the
power matrix has degree at most d n(n−1)/2. Search tries up to one
more positive integer than that bound. A guard fixing the parameter to a
closed rational value is tried directly, including zero or a negative
value. Otherwise the search falls back to six trials
outside the dimension limit. Both modes offer at most three successful
choices to DETOUR. The identities do not establish irreducibility,
minimal degree or field structure.

### Gröbner bases and proof replay

[Ideal reduction](../../lib/solvers/polynomial_ideal.w) accepts up to eight
variables and twelve equations. Pairwise coprime leading terms allow
direct division. For overlapping heads, search chooses a variable
occurring as a pure power in just one term of a row. A variable absent
from all other rows costs zero to eliminate. Shared pivots must be linear
and their rows may contain at most four terms. The score is the sum of
the variable's exponents elsewhere times the squared row size. Search
recomputes the scores after each substitution and drops redundant rows.
For x⁵ = y and xy = 1 this chooses y, leaving x⁶ = 1. Swapping the
inputs or the variable names still yields the same relation.

Rows that share a variable belong to the same connected component.
Distinct components have coprime leading terms across components.
For each multi-row component the solver orders the variables by
increasing total exponent, breaking ties in input order. It computes
[Tungsten's labelled Gröbner basis](../../../../core/algebra/groebner_certificates.w)
in that lexicographic order over the rationals, then reverses the
permutation in both the basis and its multipliers. Each component
allows ten terms per input, degree four per equation, a product of
degrees up to 64 and a budget of 64 pairs. The four-block example
splits a degree product of 6561 into four products of nine.
Direct division and triangular substitutions can handle higher degrees.
The ordering is a heuristic. Other orderings can produce smaller bases.

Search matches each multiplier by its binder, so the terms may be
reordered, grouped or subtracted. For each basis element Bⱼ the
labels express Bⱼ = Σᵢ Rⱼᵢ Dᵢ.
A reduction by M Bⱼ adds M Rⱼᵢ to the multiplier of Dᵢ.
For example, y³−1 has no leading term divisible by x² or xy.
Completion finds y³−1 = −y²(x²−y) + (xy+1)(xy−1).
The original identity is what `ring` checks. The basis criterion
and the rank calculation stay outside the trusted base. The same
multipliers also feed `auto` on rational and real equalities when
direct division and the quadratic multiplier search both fail.

### Polynomial and rational functions

[The generator](../../lib/discovery/invention.w) handles
univariate polynomials and homogeneous binary forms of degree at most seven
over ℚ and ℝ. It groups coefficients of the universal variables, splits
signed unknowns into differences of nonnegative ones, and solves a bounded
linear problem with exact rational simplex. Strict bounds share a positive
margin. Search tries smaller bases first. Nonlinear coefficient constraints
and nested applications of the unknown function can defeat it.

After a failed polynomial fit, univariate equality constraints can
suggest P/Q with degrees at most four and Q(0) = 1. Each equality must
be affine in f evaluated at one common input. Clearing Q gives linear
coefficient constraints on P and Q. The proof checks the original
formula with `field_simp`, including nonvanishing. In particular, the
control (x−1) f(x) = 1 must remain open.

### Exact witnesses, transport, contractions and descent

`--inference` checks 110 statements and 56 open controls. All 110 pass
through `prove` and a fresh audit. The runner also checks bare `auto`
on 97 of them. The rest use discovery for [two translations](translations.sat),
[four imported-rule applications](discharge.sat) and [seven recurrence
inequalities](conservation.sat).

The [recurrence search](../../lib/discovery/conservation.w) starts with
quadratics vanishing at the initial state. For each candidate P it tests
P(Tx) − P(x) at zero, signed coordinate vectors and pairwise sums of
coordinate vectors. For affine T this separates all coefficients through
degree two. A failing state adds an exact linear constraint and restarts
the search. Each retained lemma must pass induction before DETOUR can use
it. The last case needs two independent lemmas. Among the
[negative controls](conservation_failures.sat) is a sequence with
q(n) = n(24 − n), whose claimed lower bound first fails at n = 25.

* [Eleven equations](polynomial_roots.sat) require explicit witnesses.
  The solver removes zero factors, reduces polynomials in a common
  power and uses the coefficient solver's exact rational root search.
  It can also test sign changes on integer rays through 2⁴⁸ when
  enumeration exceeds its bounds. Kernel evaluation checks each witness.
  A missed sign change says nothing about existence.
* [Twelve polynomial problems](signed_factors.sat) require cancellation
  under strict bounds, justified natural subtraction, or sums of
  squares with signed factors. For Jensen's inequality the solver
  divides the difference by t and 1−t, leaving (x−y)².
* [Ten diagonal problems](diagonal_maps.sat) use function equality or
  pointwise agreement. The solver constructs a missing row or a fixed
  point by applying a candidate row to its own index.
* [Twenty transport problems](map_transport.sat) derive identities in
  images, through compositions and under reversed products. Examples
  include a derivation identity and Jacobi. [Twelve controls](map_failures.sat)
  test omitted laws, swapped inverse assumptions and invalid cancellations.
  [Six more cases](named_transport.sat) and [three controls](named_transport_failures.sat)
  use the function prelude's named predicates.
* [Eleven cyclic identities](cyclic_identities.sat) exercise skew
  symmetry, Jacobi, invariant pairings and the first Bianchi identity.
  Satori instantiates the local identities on terms occurring in the
  goal, adds newly exposed terms and stops when the resulting linear
  combination proves the goal. [Eight controls](cyclic_failures.sat)
  remove a premise or change a sign or constant.
* [Eight contractions](contractions.sat) use polynomial weights, squares,
  lists and nested finite sums. [Four square sums](symmetric_sums.sat)
  import the [symmetrization lemma](../../prelude/algebra/symmetric_sum.sat)
  and pair (i,j) with (j,i). The contracted Bianchi problem assumes
  two skew laws and the differential Bianchi relation. Fusing the sums
  and grouping the two orders proves the factor of two algebraically.
  [Seven controls](contraction_failures.sat) vary the coefficients,
  ranges, symmetries or output channels.
* [Eight discrete problems](natural_products.sat) use `arith`. In
  u a² = v b², the solver computes the integer square root of uv and
  proves both strict bounds before using descent.
* [Seven Fermat cases](fermat_cases.sat) use the Pythagorean prelude.
  The [historical benchmark](../history/README.md) reports the effect
  of this library separately.

For homogeneous scalar identities on an abstract type the solver can
also propose a finite countermodel. It tries a singleton for constant
offsets. Otherwise it interprets operations as tree constructors with
an overflow element and scalar functions as zero off a finite support.
A law `b x y = neg (b y x)` can be modeled by reversing the children of
a bracket node. Each scalar occurrence in a hypothesis must determine
every bound variable. Matching the support against every occurrence
then checks all instances that could have nonzero value.

For contractions, the solver tries one or two indices, or a singleton
list, preserving repeated uses of each sequence entry. It declines
this shortcut when a premise mentions a sampled parameter. Unsupported
equations and failed checks leave ordinary search available. A verified
countermodel stops the search and the goal stays open. Compare negative
cases using `--compare-open --cyclic BASELINE CANDIDATE 5` or
`--compare-open --contractions BASELINE CANDIDATE 5`.
In local release comparisons against the build before each shortcut,
the median of five pairs fell from 0.548 s to 0.026 s for the eight
cyclic controls and from 1.592 s to 0.401 s for the seven contractions.
The original 29 controls took 0.044 s and 0.043 s respectively.

The [basic controls](inference_failures.sat) and [arithmetic controls](natural_failures.sat)
cover wrong types of roots, missing guards, invalid diagonals and
square ratios where the descent hypotheses fail.

### Detecting zeros and constructing squares

[Norm search](../../lib/discovery/norm_witness.w) looks for U² + d V².
A factor (x−a)² + d b² gives a pair of conjugate roots, or a repeated
real root when b = 0. Exact division tries integer centers from −4 to
4 and heights b from 0 to 4 through degree eight. Multiplication uses
the relation j² = −d to combine factors as U + jV. For an even quartic in a discovered coordinate t, completing
(At² ± C)² leaves a multiple of t² that can supply d. A second method completes squares over ℚ
and moves square factors out of a positive rational pivot. For example,
x² − 11x + 87/2 becomes (x−11/2)² + 53(1/2)². The proposed extension
is a way to generate rational coordinates. Replay needs only the
expanded polynomial identity and positivity of d.

For multivariate sums, [the Gram search](../../lib/solvers/semidefinite.w)
tests sign points on up to six axes. At a real zero, the basis vector v
must satisfy Gv = 0 for any positive semidefinite Gram matrix G.
Averaging over sign changes that preserve the input removes entries
between different parities. These constraints are exact. A complex
zero alone would not justify the nullspace step. For a prescribed
number of squares the solver also tries small integral values for at
most four free entries after elimination. A positive constant margin
must be restored when printing an equality certificate.

### Recursive lemmas

A common factor on both sides suggests an unscaled inequality. Satori
first tries to prove that inequality, inventing a completing square if
necessary. Only a proved statement becomes a local hypothesis. A missing
sign on the multiplier can still prevent the outer proof. The search also
tries chains of independently proved facts, such as two relations between
radicals. Lemma invention shares the tactic budget, checks for cycles
and stops at three levels. The runner requires a three-level proof.

### Counterexample-guided synthesis

For a univariate sign condition, each power of the input has a coefficient
that is affine in the unknowns. Evaluating a candidate at a violating
rational input gives a new linear constraint. Search checks that the row
excludes the current candidate and fits again. It retains point constraints
when raising the degree. It also tests the necessary leading sign in each
basis and can infer a zero derivative at a forced zero of a nonnegative
polynomial. For example, requiring f(0) = 1, f(3) = 0 and f ≥ 0 rules
out the interpolating line. The resulting witness is (1 − x/3)².

The search tests up to eight univariate signs and adds at most 16
counterexamples per synthesis. It uses the exact vertex for a convex
quadratic, then bounded rational search for other polynomials. Every
witness must pass a proof of its full specification even when sampling
finds no violation.

### A packing calculation with the answer removed

The first two declarations run before any packing imports. They give only
the degree d, the value f(1,0) = 2 and the equations

```text
f(sa,sb) = s^d f(a,b)
f(a+b,−b) − f(b,a) = f(a,b).
```

The basis order favors higher powers of a. The results are
2a⁵ + 5a⁴b + 5a³b² and 2a⁷ + 7a⁶b + 7a⁵b². The runner extracts the
actual witnesses from the output. After loading the packing library, it
proves equality with `packing.psi8` and `packing.psi24` for arbitrary real
arguments. This avoids a textual comparison or a handful of point tests.
It supplies no uniqueness certificate. The choice of coordinates,
degrees, normalization and transformation equation came from the known
proofs. [The complex S proof](../../prelude/packing_inversion.sat) is
library work. Discovery uses it to solve new goals.

### Recovering the weights

[The harder version](weights.sat) removes the supplied degrees and makes
both the numerator degree d and reciprocal scaling exponent w existential.
The inputs include the pole order m, a required extra zero after cancelling
the pole, and the transformation equation. Search fits g in
F(a,b) = a^(2m+1) g(a,b). The [packing notes](../../SPHERE_PACKING.md)
give the cleared denominator identity and the sign convention.

| Dimension | Supplied m | Recovered d | Recovered modular weight −w |
| --- | ---: | ---: | ---: |
| 8 | 1 | 5 | −2 |
| 24 | 2 | 7 | −10 |

Search tries up to two natural exponents in 0 through 24, with a shared
budget of 128 exponent choices. Each assignment introduces new coefficient
equations. A full-basis feasibility test rejects incompatible choices
before trying the next exponent. For example, f(1) = 1 and f(2) = 8 admit
the line 7x − 6. Adding f(t) = t^d and t^w f(t) = t⁹ instead yields
f(t) = t³ with (d,w) = (3,6). The emitted proof checks the identities for
every t. The procedure does not claim uniqueness or minimality.

### Discovering the orders as well

[Formal inputs](../../prelude/packing_orders.sat) define the series
without giving their leading coefficients. Search inspects indices
0 through 12 and stops at the first unknown coefficient. Symbolic
Cauchy products can instead use hypotheses and `fps.initial.mul`.
The witness proves the entire vanishing prefix, the coefficient at
the chosen index and its nonvanishing.

[Two combined statements](orders.sat) use the discovered order n in
the remaining constraints on a^(n+1) g(a,b). The extra zero is a
requirement. The two resulting values of n are 2 and 4 in the theta
coordinate r. The separate numerator calculations give 3 and 5 in r
and the Eisenstein numerators give 2 and 3 in q = r². The runner checks
all six synthesized forms against the reference polynomials during a
fresh audit. [Series and coordinate conventions](../../SPHERE_PACKING.md)

## Research archive experiment

The local December 13 review of the [December 12 OpenAI snapshot](https://github.com/openai/math/blob/0a7d702ba75db81ba09de7600adeefcd637588c1/CONTENTS.md)
lists 748 manuscripts across 379 families. Its inventory records 632 Satori
files in 375 families and 1,621 axiom declarations. All 375 have at least
one such declaration somewhere in the family. That statistic alone says
nothing about the dependencies of an individual proof. The remaining
four families are covered in notes.

[The sampler](sample.rb) screens 165 families in eight subject areas.
It takes the first eligible single-line declaration in sorted file order
per family per batch, excluding exact header repeats. Headers must be
short scalar comparisons, use only locally bound identifiers, and fit
the literal and exponent limits in the script. It discards the original
name, imports, helpers, named axioms and proof body. Local hypotheses
remain part of the theorem. [The runner](replay_sample.rb) starts fresh
for each target and each audit and checks that the input header survives.
The sample is strongly biased toward elementary algebra. It omits most
definitions and almost all of the difficult mathematics.

| Batch | Landed `03bde2ce4` | This pass | Use during development |
| --- | ---: | ---: | --- |
| First | 100/104 | 104/104 | Four misses informed the arithmetic and lemma search |
| Next distinct | 77/78 | 78/78 | Initially 77/78, then used the remaining miss to develop the multiplier rule |
| Third distinct | 51/54 | 52/54 | Held out until the implementation was fixed |
| Total | 228/236 | 234/236 | 104 families contributed at least one statement |

The third batch has unseen statements from familiar families. That makes
it a test of transfer within this narrow sample. There is no independent
paper-level success rate here. The two remaining goals are monotonicity of
natural powers of nonnegative reals and a strict inequality that requires
multiplying by a positive monomial. The restricted environment matters.

| Subject | Statements | Before | After |
| --- | ---: | ---: | ---: |
| Real and complex analysis | 30 | 29 | 30 |
| Convex and metric geometry | 19 | 19 | 19 |
| Combinatorics | 32 | 31 | 31 |
| Dynamics and ergodic theory | 27 | 26 | 27 |
| Probability and statistical mechanics | 25 | 24 | 25 |
| Partial differential equations | 29 | 28 | 29 |
| Differential geometry | 52 | 50 | 51 |
| Functional analysis | 22 | 21 | 22 |

Of the 234 successful scripts, 127 start with `ring`, 52 with `linarith`,
30 with `nlinarith`, 15 with `constructor`, six with `auto` and four with
a generated `have`. For example, the solver used a zero-sum constraint on
three variables to derive its product with the middle variable. Subtracting
a multiple of that equality leaves a square in a path-graph Rayleigh bound.

To regenerate locally, keep the extracted files outside the checkout.
The same JSON inputs can be replayed with a second build.

```sh
D=bits/tungsten-satori/benchmarks/discovery
A="$HOME/math/openai"
O=$(mktemp -d)
ruby "$D/sample.rb" "$A" "$O/1"
ruby "$D/sample.rb" "$A" "$O/2" "$O/1/sample.json"
ruby "$D/sample.rb" "$A" "$O/3" "$O/1/sample.json" "$O/2/sample.json"
for i in 1 2 3; do
  ruby "$D/replay_sample.rb" /tmp/satori "$O/$i/sample.json" > "$O/$i/results.jsonl" || exit 1
done
ruby -rjson -e 'p ARGF.each_line.map { |s| JSON.parse(s).fetch("result") }.tally' "$O"/*/results.jsonl
```

See [the research comparison](RESEARCH.md) for the gaps between these
experiments and independent mathematical discovery.

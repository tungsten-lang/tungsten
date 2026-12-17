# Finite combinatorics

`use combinatorics` loads exact finite graph and coding-theory foundations.
The module is intended for replayable finite objects and certificates. It does
not import asymptotic bounds merely because their finite definitions are
available.

## Reusing assignment bounds

`Assignment.minimize(costs).certificate` snapshots the complete integer
cost matrix and its dual prices. For a restricted problem use
`AssignmentCertificate.new(costs, allowed, rows, columns, bound = nil)`.
Bit `j` of `allowed[i]` permits assigning row `i` to column `j`. Both indices
start at zero. A nil initial mask permits every cell. Changing costs
requires a new snapshot.

```tungsten
costs = [[0, 5], [-2, 0]]
saved = AssignmentCertificate.new(costs, [3, 2], [0, 0], [0, 0])
fresh = [2, 3]
<< saved.invalidated_rows(fresh)          # [1]
<< saved.transfer(fresh, 0)               # nil
<< saved.reprice(fresh, [0, 1], 0, 3)     # [5, -2]
```

Reopening the edge of cost −2 invalidates row 1. Restricting row 0
raises its price by 5, enough to certify 3. Both lookup methods return a
fresh row vector on success. Pair it with `saved.column_potential`. A nil
result leaves the assignment unresolved. The lookup can decline even
when another choice of prices would work.

* The constructor checks dimensions, integer inputs, and `x[i] + y[j] ≤ c[i][j]`
  on every allowed cell. Rectangular problems with more columns than rows
  require nonpositive column prices. In a square matching every column is
  used. The saved bound defaults to the dual objective and may be lower.
* `transfer(allowed, limit)` checks the saved bound and only the newly
  permitted inequalities. `invalidated_rows(allowed)` lists every failing row.
* `reprice(allowed, assigned, departure, limit)` takes an injective reference
  matching. Only the departure may have lost its matched edge. Columns
  stay fixed. Each changed row gets the minimum live cost minus its column
  price. Unchanged rows keep their original prices.
* The ceiling starts at the reference cost. Process the departure first.
  Replace each matched cost by the new row price plus its paired column
  price. Every pending matched edge still bounds that row's contribution.
  A strict miss during a scan ends this attempt. Final acceptance uses the
  saved bound plus the sum of row changes, preserving any initial discount.

The [Satori module](../bits/tungsten-satori/prelude/combinatorics/assignment.sat)
proves the integer inequalities for arbitrary finite dimensions. It models
allowed cells as predicates and matchings by a map with an inverse on used
columns. It uses the arithmetic and ring oracles and introduces no new
axioms. The [Tungsten spec](../spec/core/combinatorics_assignment_certificate_spec.w)
checks the implementation separately, including mask decoding, cutoff
decisions and indexing. Run the [proof audit](../bits/tungsten-satori/spec/assignment_certificate.sat)
with `bits/tungsten-satori/bin/satori check --audit bits/tungsten-satori/spec/assignment_certificate.sat`.

## Simple graphs

`FiniteSimpleGraph` owns an undirected loop-free adjacency matrix and exposes
exact `edge_count`, `connected?`, `bipartite?`, `acyclic?`, `triangle`, and
`degeneracy` queries.

```tungsten
use combinatorics

cycle = FiniteSimpleGraph.new([
  [0, 1, 0, 1],
  [1, 0, 1, 0],
  [0, 1, 0, 1],
  [1, 0, 1, 0]])

<< cycle.bipartite?                    # true
<< cycle.degeneracy                    # 2
<< cycle.degeneracy_certificate.verified? # true
```

The degeneracy certificate proves both directions. Its elimination ordering
gives the upper bound, while a recorded induced vertex set with minimum degree
at least the claim gives the lower bound. This is stronger than returning the
result of a greedy pass without a witness.

`CompleteGraphEdgeColoring` checks a finite symmetric color matrix and finds a
monochromatic triangle. `TriangleRamseyAudit` can exhaust every coloring only
under an explicit `coloring_limit`; a completed bounded exhaustion is an exact
finite Ramsey certificate, not an asymptotic Ramsey theorem.

Missing graph layers include canonical sparse storage, graph/hypergraph
homomorphisms, extremal-number objects, graph limits, flag algebras, and
probabilistic-family certificates.

## Binary and spherical codes

`BinaryBlockCode` validates a finite set of distinct binary words and computes
exact pairwise distances, the minimum distance, Hamming-ball volume, and the
normalized distance distribution

```text
A_i = |C|^-1 |{(x,y) in C^2 : d(x,y)=i}|.
```

`Krawtchouk.binary(k, i, n)` evaluates the binary Krawtchouk polynomial with
integer arithmetic. `delsarte_transform(k)` computes

```text
sum_i A_i K_k(i),
```

and `delsarte_feasible?` replays nonnegativity for every degree. This checks
the association-scheme inequalities for a supplied finite code; it does not
solve the Delsarte LP, prove the MRRW bound, or take an asymptotic rate limit.

`ConstantNormCode` handles distinct integer-coordinate vectors, checks their
common squared norm, and returns the exact maximum normalized inner product as
a `Rational`. General exact algebraic coordinates, semidefinite hierarchies,
and rigorous angular optimization remain future layers.

## Trust boundary

These classes use `exact` or `certified` in the terminology of
[`mathematics.md`](mathematics.md). They provide no Lean proof object. A future
Lean bridge should identify a named theorem and a pinned kernel-checked
artifact separately from these finite replay certificates.

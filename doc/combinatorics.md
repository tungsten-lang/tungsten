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

### Sparse assignment graphs

`AssignmentEdges.new(edges, height, width, first = 0)` borrows an adjacency
list. Rows are zero-based. Each edge starts with `[row, column, cost]`.
Extra fields are ignored. Columns in each row must be strictly increasing.
Only the first `height` rows are used, so a terminal sink may follow them.

```tungsten
graph = AssignmentEdges.new([[[0, 1, 0], [0, 2, 5]], [[1, 1, -2], [1, 2, 0]]], 2, 2, 1)
saved = AssignmentCertificate.new(graph, [6, 4], [0, 0], [0, 0, 0])
<< saved.reprice([4, 6], [1, 2], 0, 3)     # [5, -2]
```

When `first` is 1, bits and assigned columns start at 1 and column
price index 0 is scratch space. It contributes nothing to the objective.
A nil initial mask permits all existing edges. Every explicit mask must
be a subset of its row's domain.

Keep the graph's rows, edge order, endpoints and costs fixed while the
view or its certificates are in use. Multiple certificates can share
one graph. Ordinary certificates copy their masks and dual vectors. The view stores
one domain mask per row. It uses binary search for individual prices and
scans existing edges for a changed row minimum. By default the constructor
checks every saved inequality.

### Reusing validation

To validate another snapshot on the same sparse view, pass the preceding
`AssignmentCertificate` as the sixth constructor argument.

```tungsten
next_cert = AssignmentCertificate.new(graph, [4, 4], [0, 0], [0, 0, 0], 0, saved)
<< next_cert.transfer([6, 4], 0, true)    # [0, 0]
```

A cell inherits its earlier check only when the parent covered it and
neither price has risen. The constructor validates the remaining cells,
the full domain, dimensions, signs and new objective. The child keeps
no parent reference. A different view requires a fresh validation, even
when it has the same dimensions. The fixed graph lifetime still applies.

The optional third argument to `transfer` remembers the union of successful
direct checks at fixed prices. The original domains remain available
for repricing. Failures and repairs never extend the union. Use a local
snapshot when accumulating evidence because this option mutates its cache.

Satori proves these rules in `assignment.inherit`, `assignment.inherit_bound`
and `assignment.extend`. The proof assumes that all previously covered
cells satisfied their inequalities on the same costs. The executable
tests exercise that invariant across mask changes and rejected transfers.

### Persistent sparse certificates

Use `AssignmentCertificate.persistent(edges, allowed, rows, columns, bound = nil, previous = nil)`
to share immutable masks and prices between snapshots on a fixed
`AssignmentEdges` view. Frozen inputs are shared. Each mutable input is
copied once and frozen. The price accessors and successful transfers
return frozen arrays, as does repricing. Repricing copies the row vector
only when a price changes and leaves the column vector alone.

```tungsten
graph = AssignmentEdges.new([[[0, 1, 0], [0, 2, 5]], [[1, 1, -2], [1, 2, 0]]], 2, 2, 1)
base = AssignmentCertificate.persistent(graph, [2, 4], [0, 0], [0, 0, 0])
branch = base.extend([2, 4], 0, 0, 6)
<< branch.transfer([6, 4], 0)           # [0, 0]
<< base.reprice([2, 6], [1, 2], 0, 3, 4) # [5, -2]
```

Use `extend(allowed, limit, departure = nil, forced = nil)` to retain
additional coverage. It returns nil on failure, the same certificate
when nothing grows, or a wider certificate sharing both price vectors.
Keep the original version for repairs relative to the initial masks.
A persistent certificate rejects `transfer` with `remember = true`.

An optional departure index and replacement mask at the end of
`transfer(allowed, limit, false, departure, forced)` or `extend` substitute
one row for the call. In `reprice(allowed, assigned, departure, limit, forced)`
the final mask applies to the existing departure. These operations leave
the caller's masks untouched. `same_domain?(allowed, departure, forced)`
compares that substituted domain with the saved masks.

### Row updates and single-pass extension

`AssignmentCertificate.persistent_rows(edges, allowed, rows, columns, bound = nil, previous = nil, departure = nil, forced = nil)`
uses frozen blocks of four row masks. A snapshot can substitute one
departure directly from a live working array. When the preceding
certificate on the same sparse view also has blocks, unchanged blocks
are shared. The directory is copied on the first edit and each affected
block is copied once. The last block may be shorter. Mask sharing and
price validation are independent. Changed prices still require the
checks described above.

```tungsten
graph = AssignmentEdges.new([[[0, 1, 0], [0, 2, 5]], [[1, 1, -2], [1, 2, 0]]], 2, 2, 1)
working = [6, 4]
base = AssignmentCertificate.persistent_rows(graph, working, [0, 0], [0, 0, 0], 0, nil, 0, 2)
wide = base.extend_once(working, 0)
<< wide.same_domain?(working, 0, 6)   # true
<< base.same_domain?(working, 0, 2)   # true
<< wide.extend_once([6, 6], 0) == nil # true
```

Both persistent representations support
`extend_once(allowed, limit, departure = nil, forced = nil)`. It returns
the same results as `extend` and omits the second check of newly covered
cells. Only a successful direct transfer at fixed prices permits growth
under `assignment.extend`. The branch takes the graph, objective, bound
and frozen prices from the parent. No unchecked union is accepted from
the caller. A cutoff failure or a violating cell discards the tentative
edits. Keep the original certificate for repricing.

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

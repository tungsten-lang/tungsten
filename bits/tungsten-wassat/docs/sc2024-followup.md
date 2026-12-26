# SC2024 follow-up on the 144 open inputs

Wassat decided **123 of 144** inputs left open by the
[first sweep](sc2024-coverage.md). The longest successful decision took
1,173.614 seconds on `j3037_9_rggt_b.cnf.xz`. All successful attempts
finished within the [5,000-second limit](https://satcompetition.github.io/2024/tracks.html).

| Coverage | SAT | UNSAT | Decided |
| --- | ---: | ---: | ---: |
| First sweep | 102 | 109 | 211 |
| Additional decisions | 45 | 78 | 123 |
| Combined | 147 | 187 | 334 |

Of the 355 inputs in scope, 21 remain open. The other 45 were excluded
from both passes. The [follow-up ledger](sc2024-followup.csv) combines
192 completed trials on 17 release builds with several configurations
on a shared machine. Shorter timeouts guided subsequent retries.
Of the 21 remaining inputs, 12 received at most 350 seconds, one received
585 seconds, two received 1,190 seconds and six received 1,200 seconds.
A full run of one release with 5,000 seconds
per input remains unmeasured. As a regression check, the final build
reproduced all 54 decisions whose recorded times were under five seconds.
Its SHA-256 is
`e18dcfa11eeb558ccf9cb430bd670e06221bf22174dea53d9e309d2124c1743b`.

## Evidence

| Check on the new decisions | Count |
| --- | ---: |
| Full model checked against every original clause | 45 |
| Wassat DRAT replayed against the original CNF | 6 |
| Independent checks of the mathematical bounds or exhaustive searches | 25 |
| UNSAT matching the published answer only | 47 |

The 25 structural checks cover nine triangle transversal searches, six
subset bounds, three round robins, three cyclic schedules, two packing
bounds, one clique-width bound and one subgraph enumeration. Both the
repository's forward checker and `drat-trim` verified all six DRAT proofs.
Across both sweeps, 241 decisions have independent local evidence.

All 18 new decisions marked unknown in the
[main-track results](https://satcompetition.github.io/2024/results.html)
have independent local evidence. Three have checked SAT models, three
have replayed DRAT proofs and twelve have separate structural checks.
Together with the first sweep, that gives 33 independently checked
decisions on the 43 main-track unknowns in scope.

## Where the gains came from

* All 35 outstanding knight's tours were decided. For four cyclic
  exactly-one rows the counts of selected variables in opposite
  intersections must be equal. Branching on those pairs and propagating
  the resulting choices settled 20 UNSAT and two SAT instances.
  Local search found models for the other 13.
* All nine outstanding Kochen–Specker instances were refuted. The solver
  checks the square exclusions, triangle conditions and forbidden
  independent transversals before enumerating graphs up to relabeling.
* The packing solver handled all 15 remaining PCMax instances. A simplex
  search suggests prices. Only integer weights checked on the decision
  diagrams can establish the capacity contradiction. The ledger includes
  both new weight vectors for independent replay.
* The project solver can now turn a successful event search into a
  model. It reverses completion times into start thresholds, sets the
  chosen modes, propagates the CNF and checks the original clauses.
  This produced a model for `j3045_10_rggt_b` in 677.278 seconds.
* Three double round robins require every pair to meet in each half.
  With no consecutive home games or consecutive away games, a team must
  follow one of two alternating strings. Two teams with the same string
  cannot meet. The halves therefore force at least 24, 28 and 32 breaks
  in the 14-, 16- and 18-team instances. The checker independently
  verifies the venue implications and propagates every split of the
  required total through the encoded counter.
* All three CTL schedules contain a contradictory set of 12 ordered
  variables with period 120. A clause on two chains forbids a rectangle
  of dates. The solver removes a relative displacement only if **every**
  absolute shift is forbidden. This permits fixing one origin in the
  relaxed search. Signed implication chains also recover the shuffled
  encoding.
* The subgraph solver can reverse the embedding when the pattern nearly
  fills the host. It leaves four of 30 host vertices unused and maps each
  remaining host nonedge to a pattern nonedge. The separate checker
  works directly from the forbidden pairs on the logarithmic domains.
* The Dodecahedron instance cannot meet its seven-label limit. The
  solver checks the component and label equivalences, the implications
  on neighbors and the representative counter. It then considers binary
  refinements of component merges. Vertices sharing a label must see
  each other's neighbors outside their respective previous components.
  Enlarging either side only weakens that requirement. With no four-cycle,
  two vertices cannot share two neighbors, so two external neighbors
  force a private label and distinct single external neighbors force
  distinct labels. The resulting lower bound rules out every merge tree.
* Further improvements cover shuffled small truth tables, modulo
  totalizers with no forbidden remainder at the root, longer triple
  walks, Hall deficits in disjoint rows and ternary capacity bounds.
  The six proof replays comprise two worker instances, one Sgen instance
  and three Tseitin instances.

## Independent sets on binary subsets

Six cases require more selected subsets than possible under the
exclusions for a single insertion, deletion or exchange. The checker
verifies every required edge. It follows both polarities of the original
ordered counter forward, tracking minimum costs. Wassat instead computes
the minimum demand backwards. Both compare it with an upper bound on
the number of selected subsets.

For each layer of equal-size subsets, deleting an element gives disjoint
lower shadows. At a fixed subset two sizes smaller, the possible pairs
of added elements form a matching. With an odd number of available
elements it misses at least one. Apply the same bounds to complements
and sum bounds on one-, two- and three-layer windows over coordinate
sections. Dynamic programming on the last two layer sizes gives an
upper bound of 62 on nine points. The ten-point bound improves from
116 to 115 as follows.

1. Any packing of 17 four-sets on nine points with no repeated triple
   extends to 18. A point occurs at most eight times by pair counting.
   Some point occurs eight times since the sum of degrees is 68.
   The eight triples there leave a perfect matching among the other
   eight points. Label its pairs consecutively and enumerate all
   decompositions of the remaining pairs into triples. Both programs
   enumerate 240 normalized packings of 17 blocks and verify an
   extension for each.
2. Write `p,q,z` for the numbers of selected three-, four- and five-sets
   on ten points. A positive section at a point contains at most 18
   four-sets, at most 13 two- and three-sets combined, and at most 30
   sets in those three layers. Thus each point belongs to between
   `z-18` and 18 five-sets by complementation. If `z=34` and
   `3p+4q+5z >= 298`, at most two points have degree 16, since their
   sections contribute at most 29 each.
3. At 34 under that condition, or at 35, there is a point of degree
   17. Extend its section by one block. In a full section each other
   point occurs eight times and each pair three times, by saturation
   of the packing bounds. The four other points in the proposed
   five-set therefore have degree below 18. At least one also has
   degree 17. Its extension must include the first point, since their
   shared count is seven. The same three further points are forced
   by the deficient triple counts. The two extensions agree, and every
   four-subset of the new block contains at least one of the two points.
   The new block is legal for the five-set packing. Repeat at 35.
4. At 36 five-sets, each triple occurs three times. Exactly one of
   its seven four-set extensions is uncovered. There are 30 uncovered
   four-sets. Each can accommodate at most one selected triple or
   four-set. Each added block can cover at most one originally selected
   four-set. This gives `p+q <= 30+36-z` in the cases above and at 36.
   Applying this constraint in both orientations rules out 116.
   These are upper bounds, with no assumption that they are attainable.

## Checking the nine Kochen–Specker results

The [independent checker](../benchmarks/check_transversal.cpp) verifies
the clauses excluding every four-cycle and requiring the three edges of
each marked triangle. It checks that every vertex belongs to a triangle
and that the formula excludes every independent set of size one through
the specified limit that meets all triangles. It uses only these symmetric
conditions and, where present, the requirement that every edge belongs
to a triangle. Other clauses can only restrict the possible graphs further.

Two triangles cannot share an edge because that would form a four-cycle.
The checker therefore builds triangles at a vertex by pairing distinct
neighbors. It names vertices as it reaches them and starts a new component
when all named vertices are finished. For each family it searches for an
independent set meeting all the triangles, starting with a triangle with
the fewest available vertices. Where extra edges are allowed, any graph
that invalidates the set must join two of its vertices. The checker
branches on the first such edge and repeats the search.

| Vertices | Limits checked | Triangle families per input | Edges outside triangles |
| ---: | --- | ---: | --- |
| 16 | 5, 7, 8 | 81,564 | Allowed |
| 17 | 6, 7, 9 | 364,163 | Forbidden |
| 18 | 6, 8, 9 | 1,631,690 | Forbidden |

All nine original CNFs passed in 10.912 seconds combined. Each ledger
entry records the vertex count, limit, number of completed triangle
families and number of graphs tested including extra edges. These counts
can include isomorphic graphs. The original decision times are unchanged.

## Reproducing the checks

Each completed benchmark attempt has its own row with the input and
binary SHA-256 digests, elapsed wall time, cutoff and result. A retry
starts a fresh process. The timer covers parsing, solving and output.
Decompression, certificate generation and independent verification are
separate. A timeout includes process termination overhead. No decision
is counted twice. Development tests and subsequent smoke checks are
separate from the measured attempts.

The default flags and environment come from
[the standalone settings](sc2025-standalone.json), with the per-trial
cutoff in the ledger. The `race`, `portfolio` and `calendar` trials omit
`--sequential`. The `triangle`, `paired`, `hall` and `triple` trials omit
`WASSAT_PROFILE`. The `extended` trial sets
`WASSAT_TABLE_CIRCUIT_MS=1100000`. None supplies model bits or scheduling
hints. The two preliminary trials `layers` and `breaks` timed out before
their respective decoders were corrected.

Run these commands in the bit directory.

```sh
python3 benchmarks/sc2024_coverage.py
python3 benchmarks/sc2024_followup.py --open
python3 benchmarks/sc2024_followup_test.py
python3 benchmarks/sc2024_followup.py --archives DIR --inputs CNFS
```

The first two commands audit the tracked metadata. The second also
lists each unresolved input and its longest cutoff. The last command
also verifies uncompressed artifact hashes in
`DIR/TRIAL/INSTANCEID.model.gz` and `DIR/proof/INSTANCEID.drat.gz`.
For the structural checks, supply the original decompressed inputs
as `CNFS/INSTANCEID.cnf`. Their SHA-256 digests are checked before
replay. With `--inputs`, the audit compiles the transversal checker once
with `c++ -std=c++17 -O3` in a temporary directory. For the other
structural checks the certificate column holds the dimension, ordered job weights,
team count, period, vertex and label counts, or expected enumeration
node count used by the corresponding checker. For DRAT, run
`wassat certify INPUT --GENERATOR proof.drat` using the generator
column and check the resulting proof against the original input.
The ledger's `finalchecker22` is the local build of the
[forward DRAT checker](../competition/check_extensions.cpp).
Benchmark inputs, executables and archives stay outside Git.

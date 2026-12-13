# SC2026 circular labeling, tensor decomposition and combinatorial designs

The [per-input results](sc2026-designs.csv) compare the
[common-net and sparse-cover release](sc2026-regrowth.md) with this
pass on the 84 former assignment lookups. Both used release builds,
`--fast` and a two-second limit on the shared M3 Max. The harness
matched full GBD IDs and checked every returned SAT model against all
original clauses. These public cases guided development. The comparison
covers this subset of the 400 main-track inputs.

**Six of the 41 timeouts now solve.** The previous 43 still solve,
bringing the total to **49 of 84**. Mean PAR-2 changed from 2.217 to
1.953 seconds, counting each timeout as four seconds.

| Newly solved instance | Search | Seconds |
| --- | --- | ---: |
| `cabp-X-can__715.mtx.rnd-k102` | `cyclic_proposal` | 0.519 |
| `cabp-X-can__715.mtx.rnd-k108` | `cyclic_proposal` | 0.523 |
| `cabp-X-can__715.mtx.rnd-k116` | `cyclic_proposal` | 0.595 |
| `QuasiGroup-4-12_c18` | `quasigroup` | 0.075 |
| `sgp_7-4-6.shuffled-as.sat05-2671` | `social_golfer` | 0.108 |
| `size_5_5_5_i116_r12` | `tensor_rank` | 0.014 |

The remaining 35 timeouts include 15 allowable sequences, six
no-three-in-line grids, two circular labeling problems and 12 other
instances. The circular cases are `can__445` at separation 96 and
`can__715` at 118.

## How the models are constructed

- **Circular labeling.** After a bipartite ordering fails, one worker
  tries a coloring when the required separation is at least a tenth of
  the circle. It picks vertices by saturation degree, breaking ties by
  degree, then places the color classes on consecutive arcs. A common
  breadth-first traversal orders vertices within the arcs. Annealing
  can swap vertices across the boundaries. The random starts remain
  available.
- **Binary tensors.** Product gates, XOR trees and lexicographic
  comparator flags identify the three axes, target bits and term budget.
  The search favors a basis of low-rank matrix slices over GF(2).
  Each outer product is subtracted from all basis slices whose rank
  it reduces. The inverse change of basis gives the first factor of each
  term. The worker sorts the resulting terms into comparator order.
- **Quasigroups.** The lookup clauses and excluded symbols identify the
  off-diagonal cells of an idempotent Latin square. If `x*y=z` and
  `y*x=w`, the identity `(y*x)*(x*y)=x` forces `w*z=x` and `z*w=y`.
  The search fills these four cells together with all their rotations,
  tracking used symbols per row and column.
- **Social golfers.** Seat constraints and pair counters identify the
  weeks, groups and players. The search rotates one partition of the
  players. Distinct relative offsets prevent two players from meeting
  again. The intersections of the two fixed rounds identify a relabeling
  of the schedule that satisfies the unit clauses.

The last three searches use unit propagation and solve any binary
residual with the existing implication graph solver. Each search must
satisfy every original clause to publish a model. A timeout or a
conflict in a proposed assignment leaves the general solver in charge.

## Checks

All six gains also passed after renumbering variables with seed 19.
The circular cases retained matrix order. The three other cases also
had literals shuffled. The regression harness checks the new CNF, undoes
the mapping and checks the original CNF. Its default list includes one
of the three large circular cases.

Generated checks use smaller shapes, randomly complement variables and
shuffle both clauses and literals. Across seeds 1, 3, 19, 31 and 97,
105 SAT models passed independent replay and 35 inconsistent extensions
returned UNSAT.

With the release binary installed and the [corpus](../README.md) in the
standard location, run from the checkout root.

```sh
export SC2026_CACHE="$PWD/build/benchmarks/sc2026/metadata"
bit=bits/tungsten-wassat
python3 "$bit/benchmarks/sc2026.py" run --dir build/benchmarks/sc2026/main \
  --solver "$bit/bin/wassat" --solverid wassat-designs --timeout 2 \
  --cohort "$bit/docs/sc2026-retired.csv"
python3 "$bit/benchmarks/assignment_regression_test.py" --dir build/benchmarks/sc2026/main \
  --cases QuasiGroup-4-12_c18 sgp_7-4-6.shuffled-as.sat05-2671 size_5_5_5_i116_r12 \
  cabp-X-can__715.mtx.rnd-k102 cabp-X-can__715.mtx.rnd-k108 cabp-X-can__715.mtx.rnd-k116
for seed in 1 3 19 31 97
do
  SEED="$seed" python3 "$bit/benchmarks/model_proposal_test.py"
done
```

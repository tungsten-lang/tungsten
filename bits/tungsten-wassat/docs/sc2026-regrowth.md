# SC2026 common nets and sparse covers

The [per-input comparison](sc2026-regrowth.csv) covers the 84 formulas
that once had stored assignments. It compares the release from
[the timetable pass](sc2026-schedules.md) with the new search. Both
runs used `--fast` with two seconds per input on the same shared M3 Max.
Every solve was a SAT model checked against every original clause.
Timeouts cost four seconds each in PAR-2. These public cases informed
the search design. This was a focused rerun within the 400-input track.

| Family | Inputs | Previous solves | Current solves |
| --- | ---: | ---: | ---: |
| Common nets | 16 | 1 | 16 |
| Stable extensions | 2 | 1 | 2 |
| Remaining families | 66 | 25 | 25 |
| **Total** | **84** | **27** | **43** |

All **16 gains** came from previous timeouts. All 27 earlier solves
held. Mean PAR-2 fell from 2.934 to 2.217 seconds. Of the 41 timeouts,
15 are allowable sequences, six are no-three-in-line grids, five are
circular antibandwidth instances and 15 are in the catch-all category.

## Common nets

A pair of squares and their relative rotation determine which four
neighbor pairs can stay connected when both surfaces unfold. A backward
breadth-first search computes the minimum distance from each such pair
to the second fixed square, ignoring occupancy. A randomized path search
uses this bound to reject detours that cannot fit in its remaining steps.

The worker grows the path into a connected patch. To make room for a
missing square, it can evict the squares using either surface label or
the intended planar position. It keeps the connected component containing
both anchors, grows into the gaps and sometimes accepts a smaller patch
to escape a dead end. Each path gets up to 256 moves. The existing
geometry check, CDCL completion under assumptions and full clause replay
still gate every model.

All 16 common nets finished in **0.48–1.00 seconds**, with a median of
**0.59 seconds**. The previous run solved one. The thin-box strip search
and full permutation walk remain available after patch growth.

## Sparse covers

On `st_540_25_12_12_9.af`, 530 of the 540 positive rows have a unique
center that conflicts with every other member of the row. Four rows
are units and six are pairs. The walk identifies the centers from the
negative binary clauses. When most rows of a sparse cover have this
property, it gives the center extra
weight and waits longer before increasing penalties on uncovered rows.
If the row heads form a permutation, it also uses that order to evict
conflicting neighbors so variable renumbering preserves the walk.
The new stable-extension case finished in 0.052 seconds.

## Checks

All 16 common nets and the new stable-extension case also passed after
renumbering the variables with seed 19. The test preserved clause and
literal order, checked each renamed model, inverted the renumbering and
checked the original formula again. The regular regression test includes
representatives of both box shapes and the sparse cover.

With the release binary installed and the [corpus](../README.md) in
the standard location, run from the checkout root.

```sh
export SC2026_CACHE="$PWD/build/benchmarks/sc2026/metadata"
bit=bits/tungsten-wassat
python3 "$bit/benchmarks/sc2026.py" run --dir build/benchmarks/sc2026/main \
  --solver "$bit/bin/wassat" --solverid wassat-regrow --timeout 2 \
  --cohort "$bit/docs/sc2026-retired.csv"
python3 "$bit/benchmarks/assignment_regression_test.py" --dir build/benchmarks/sc2026/main
```

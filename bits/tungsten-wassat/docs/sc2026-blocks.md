# SC2026 course schedules, union circuits and exact covers

Wassat solved **3 of the 35 remaining cases** and retained all 49
previous solves. That brings the total to **52 of 84** former assignment
lookups. Mean PAR-2 fell from 1.953 to 1.849 seconds, with a four-second
penalty per timeout.

| Newly solved instance | Search | Seconds |
| --- | --- | ---: |
| `SC21_Timetable_C_527_E_71_Cl_35_S_35` | `course_blocks` | 0.347 |
| `jkkk-one-one-11-38-sat` | `union_circuit` | 0.023 |
| `qwh.60.1728.shuffled-as.sat03-1659` | `triple_cover` | 0.121 |

The [per-input results](sc2026-blocks.csv) compare the
[previous release](sc2026-designs.md) and this pass by full GBD ID.
Both ran with `--fast` and a two-second budget per input on the shared
M3 Max. These public inputs guided development. This comparison covers
the 84 former lookups within the 400-input main track. The 32 timeouts
include 15 allowable sequences, six no-three-in-line grids, two circular
labeling problems and nine other inputs.

## What changed

- **Timetables.** Positive choice clauses identify rooms and teachers.
  Shared flags reveal resource conflicts and classes. Contiguity clauses
  order periods within each day, and the sequential counters give course
  loads and daily and weekly limits. The search assigns a room per class,
  schedules the busiest classes first and retries a class when a course
  cannot fit.
- **Union circuits.** Lexicographic comparisons identify sorted bit sets
  and their columns. To make every union missing one input, pair adjacent
  inputs and recursively construct unions missing a pair. Adding back
  the sibling gives each requested output. The search shares intermediate
  sets and checks that they fit the available gates.
- **Triple covers.** In Latin square completion, placing a symbol satisfies
  a cell, a row-symbol requirement and a column-symbol requirement.
  The search works directly on triples of clauses. It inserts a choice
  covering an open requirement, removes conflicting choices and briefly
  discourages undoing the move. Near completion it compares moves for
  several open requirements at once.
- **Propagation.** After each pass, the solver can keep only the indices
  of clauses that still need work. Fixed values persist through the sweep.
  The final model check still scans every original clause.

Each search can propose SAT. A failed proposal leaves the formula for
the other solvers. The benchmark harness independently checked all 52
models. The three new cases also passed after variable renaming and
literal shuffling with seeds 19 and 71, with the models mapped back to
the original inputs. Generated tests shuffle clause order, vary signs
where supported and add contradictory controls.

## Reproduction

Use a release build and the verified SC2026 main-track download.

```sh
bit=bits/tungsten-wassat
corpus=build/benchmarks/sc2026/main
export SC2026_CACHE=build/benchmarks/sc2026/metadata
python3 "$bit/benchmarks/sc2026.py" run --dir "$corpus" \
  --solver "$bit/bin/wassat" --solverid wassat-blocks --timeout 2 \
  --cohort "$bit/docs/sc2026-retired.csv"
for seed in 19 71
do
  python3 "$bit/benchmarks/assignment_regression_test.py" --dir "$corpus" \
    --seed "$seed" --timeout 2 --cases SC21_Timetable_C_527_E_71_Cl_35_S_35 \
    jkkk-one-one-11-38-sat qwh.60.1728.shuffled-as.sat03-1659
done
for seed in 1 3 19 31 97
do
  SEED="$seed" python3 "$bit/benchmarks/model_proposal_test.py"
done
```

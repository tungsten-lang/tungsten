# Direct DRAT proofs for the SC2026 helper cases

After [replacing all ten CaDiCaL proofs](sc2026-wassat-drat.md), 84
UNSAT results still relied on a separate proof generator. Wassat now
produces independently replayed DRAT for **58 of those 84**. Each run
starts with the original DIMACS formula and writes a single ASCII DRAT
file. The operator selects the mode. No external solver, proof
converter, stored solution or instance list is consulted during a run.

| Evidence for the 193 UNSAT results | Before | After |
| --- | ---: | ---: |
| Wassat DRAT | 45 | 103 |
| Wassat VeriPB | 43 | 43 |
| Wassat circuit certificate | 21 | 21 |
| Separate proof tools | 84 | 26 |

Together with 207 SAT models, Wassat directly generated evidence for
**374 of 400** inputs. The aggregate retains verified evidence for
the other 26. All 400 generation times are within 5,000 seconds per
input. Replay is timed separately. This is a collection of selected
local trials across builds and modes. It does not measure an automatic
single-configuration competition run.

## Measurements

The 58 files total **7,060,793,543 bytes**. The selected trials took a
combined 1,686.070 seconds to generate and 777.445 seconds to replay.
The largest proof was for the binary word encoding of subgraph
isomorphism. Wassat took 350.477 seconds to generate 3,323,700,368 bytes.
The checker verified 83,501,161 additions in 89.148 seconds. Wassat took
98.426 seconds on the direct encoding with 22 domains. Generation
includes recognition, search and writing the file. There is no second
proof-building phase, so every replacement has a zero `proof_s`.

Seven runs used ordinary `--drat`. Four produced byte-for-byte matches
for DRAT files already included in the older pigeonhole bundles. We
regenerated these and verified that the DRAT files alone close the
original formulas. They no longer need the separate VeriPB step.
The other 51 used `certify` modes.

| Generator | Inputs | Longest generation (s) | Proof bytes |
| --- | ---: | ---: | ---: |
| `branch-drat` | 11 | 233.505 | 2,515,176,895 |
| `chain-drat` | 1 | 0.015 | 335,797 |
| `cover-drat` | 4 | 0.280 | 341,856,519 |
| `crossing-drat` | 1 | 0.064 | 10,748,082 |
| `drat` | 7 | 25.781 | 436,737,163 |
| `order-drat` | 3 | 0.209 | 26,673,580 |
| `paired-drat` | 1 | 0.016 | 1,658,398 |
| `quotient-drat` | 1 | 0.213 | 23,093,854 |
| `rectangle-drat` | 1 | 0.122 | 18,686,991 |
| `residue-drat` | 10 | 0.141 | 70,013,582 |
| `resource-drat` | 11 | 0.142 | 12,520,707 |
| `rotation-drat` | 1 | 0.322 | 22,153,816 |
| `syndrome-drat` | 3 | 0.236 | 196,900,561 |
| `timetable-drat` | 1 | 0.410 | 38,649,389 |
| `transition-drat` | 1 | 0.112 | 21,887,841 |
| `tuple-drat` | 1 | 350.477 | 3,323,700,368 |

The [manifest](sc2026-direct-drat.csv) records each input hash,
evidence digest, generator, checker and time. Its header binds the
instance IDs to six release executables. We regenerated and replayed
39 cases with the consolidated build. The remaining 19 measurements
come from the preceding ordinary and search builds. The trials used
the [same isolated compiler and runtime copy](sc2026-wassat-proofs.md#reproduction)
as the earlier experiments. Changes to the runtime diagnostic strings
stayed in the build copy. Replay times include different checker builds.

We checked all the new proofs against their original formulas and
matched all 400 CNF and evidence hashes. For the retained trials we
reused the prior verification records. The audit applies the ten
CaDiCaL replacements first, then accepts direct DRAT only for an
unchanged UNSAT input previously using a separate generator.

## How Wassat derives the clauses

* For a resource shortage Wassat groups alternatives into slots and
  checks competing uses by propagation. It also handles a choice that
  requires a second selection, such as a room. The planning proof
  groups the producers of each required fact by time step. Both
  arguments end with a pigeonhole refutation.
* The rectangle, timetable and rotation modes share a counter over
  occupied columns. A merge proves that the union of disjoint rows
  preserves the sum of their counts. The 13 by 32 coloring needs only
  a 6 by 31 subgrid. Each line needs at least two matching pairs in
  four colors. The 31 lines need 62 distinct pairs and only 60 exist.
  The timetable forces 88 events into 86 slots. The cyclic code has
  48 single-bit changes spread equally across nine rotated columns.
  Wassat proves that either all nine counts reach six or all fall short.
* The residue proof tracks a sum modulo two or three. It uses complete
  parity tables or exact-one rows, with a separate projection for
  disjunctions of pairs. The syndrome mode also splits an error counter
  and proves the equations left on the free bits after elimination.
* The sorting proof uses the smaller of two unequal outputs as a
  threshold. Wassat derives the comparison and multiplexer clauses
  for the predicate that a word exceeds that threshold. Its own CDCL
  solver then refutes the smaller circuit. The quotient proof also
  uses Wassat's CDCL solver, after resolving complete XOR blocks.
* The grid crossing proof tracks two noncommuting swaps of three states.
  Each cell preserves the state, yet the alternating boundary conditions
  require different final states. The chain proof transports truth
  through a sequence of selector layers. The cover proof counts omitted
  vertices in a family of cliques.
* The branch proof records conflicts during propagation search. Wassat
  selects inputs of a circuit, variables of short unsatisfied clauses,
  or members of a set that must be hit. For forbidden tuples it first
  introduces one literal per word value and proves that each word takes
  a value.

## Independent checks

The [measurement table](sc2026-direct-drat.csv) names each checker.
`drat-trim` checked three ordinary search proofs and five propagation
trees. The standalone [extension checker](../competition/check_extensions.cpp)
verified the other 50. It checks reverse unit propagation (RUP) and a
restricted form of resolution asymmetric tautology (RAT). For RAT it
verifies all resolvents on the newest extension variable. It requires
the empty clause and has no knowledge of the problem families.

For large depth-first proofs, `check_prefix` in the table means
`check_extensions CNF PROOF --prefix`. The checker keeps the implications
of a proved clause while its other literals remain false along the
current path. It drops them when leaving that path. The tuple proof
begins with extension definitions and uses a DRAT comment to switch to
this stricter RUP check. At that point the checker drops clauses that
mix original and extension variables. The refutation must work with
those premises removed. The comment cannot justify a clause. Small
examples also passed stock `drat-trim`.

## Reproduction

From the repository root, build Wassat and the checker. A trial takes
a generator name, the original CNF and a new output directory. The
example generates and replays a sorting proof.

```sh
bit=bits/tungsten-wassat
sc=build/benchmarks/sc2026
work=$(mktemp -d)
bin/tungsten compile "$bit/bin/wassat.w" --out "$work/wassat" --release --fast --clang --lto
c++ -O3 -std=c++17 "$bit/competition/check_extensions.cpp" -o "$work/check_extensions"
python3 -B "$bit/benchmarks/sc2026_generate.py" order-drat \
  "$sc/main/BubbleVsPancakeSort_6_7--4f09ef861ee7.cnf" "$work/order" \
  --solver "$work/wassat" --tools "$work" --clausal-checker check_extensions
```

The generator uses the [long-search settings](../benchmarks/sc2026-long.env).
For `drat` it invokes `wassat CNF --drat PROOF`. The other modes use
`wassat certify CNF --MODE PROOF`. Recognition or search failure in a
specialized mode returns `UNKNOWN` and leaves no proof. For a row naming
`drat-trim`, put the checker on `PATH` or supply `--drat-trim`.

With the retained local bundles, check the aggregate input and evidence
hashes and the timing arithmetic as follows.

```sh
python3 -B "$bit/benchmarks/sc2026_certified.py" "$sc/main" \
  "$sc/no-cadical/direct/evidence" --hashes-only \
  --replacements "$bit/docs/sc2026-wassat-drat.csv" \
  --direct-drat "$bit/docs/sc2026-direct-drat.csv"
```

To replay one of these proofs, omit `--hashes-only` and pass
`--tools "$work" --only` followed by its full instance ID. The original
[replay instructions](sc2026-certified.md#reproduction) describe the tools
needed for the other evidence formats.

## Remaining cases

The 26 helper cases include six circular labelings, two word reachability
problems, two modular squares, the 19 by 19 rectangle, and the larger
4/8 interval coloring on 147 sites. The remaining 14 have distinct
generators. The list can be recovered from the manifests without the
corpus or the proofs.

```sh
(
  cd bits/tungsten-wassat/benchmarks
  python3 -B - <<'PY'
import sc2026_certified as audit
docs = audit.DOCS
rows, _ = audit.measurements(docs / "sc2026-certified.csv", docs / "sc2026-wassat-drat.csv",
                             docs / "sc2026-direct-drat.csv")
for r in rows:
    if r["generator"] not in audit.SINGLE:
        print(r["instanceid"], r["generator"])
PY
)
```

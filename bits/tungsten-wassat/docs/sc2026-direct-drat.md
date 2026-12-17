# Direct DRAT proofs for the SC2026 helper cases

After [replacing all ten CaDiCaL proofs](sc2026-wassat-drat.md), 84
UNSAT results still relied on a separate proof generator. Wassat now
produces independently replayed DRAT for **74 of those 84**. Each run
starts with the original DIMACS formula and writes a single ASCII DRAT
file. The operator selects the mode. No external solver, proof
converter, stored solution or instance list is consulted during a run.

| Evidence for the 193 UNSAT results | Before | First pass | Second pass | Third pass |
| --- | ---: | ---: | ---: | ---: |
| Wassat DRAT | 45 | 103 | 116 | 119 |
| Wassat VeriPB | 43 | 43 | 43 | 43 |
| Wassat circuit certificate | 21 | 21 | 21 | 21 |
| Separate proof tools | 84 | 26 | 13 | 10 |

Together with 207 SAT models, Wassat directly generated evidence for
**390 of 400** inputs. The aggregate retains verified evidence for
the other ten. All 400 generation times are within 5,000 seconds per
input. Replay is timed separately. These are selected local trials
across builds and explicitly chosen modes.

## Third pass on the remaining 13

One release binary generated **three more proofs** totaling 288,055,609
bytes in 209.781 seconds. All three files matched the proofs replayed
against the original inputs during development, byte for byte. The
table pairs the final build's generation times with the independent
replay times for those same files.

| Input | Mode | Generation (s) | Replay (s) | Additions |
| --- | --- | ---: | ---: | ---: |
| `128.smt2` | `reach-drat` | 45.667 | 363.910 | 1,317,124 |
| `168.smt2` | `reach-drat` | 158.248 | 949.698 | 3,485,899 |
| `SocialGolfers-6-6-7-cp_c18` | `design-drat` | 5.866 | 29.039 | 431,617 |

## Second pass on the remaining 26

One release build generated **13 additional proofs** totaling
5,834,029,133 bytes in 35.923 seconds. We replayed the treewidth proof
from that build. For the other 12 we matched the SHA-256 digests to the
files independently replayed during development. The manifest uses the
consolidated build's generation times and the replay times for those
identical files. Replay took 1,356.597 seconds in total. The longest
replay checked 19,900,948 additions for the 63-site covering problem.

| Generator | Inputs | Longest generation (s) | Total replay (s) | Proof bytes |
| --- | ---: | ---: | ---: | ---: |
| `bin-drat` | 1 | 0.208 | 10.023 | 7,394,185 |
| `cyclic-drat` | 6 | 1.897 | 466.349 | 1,088,167,866 |
| `even-drat` | 1 | 7.220 | 538.169 | 2,193,810,810 |
| `guard-drat` | 1 | 17.378 | 99.586 | 739,145,063 |
| `rank-drat` | 2 | 0.052 | 0.163 | 9,744,383 |
| `rectangle-drat` | 1 | 4.056 | 190.582 | 1,386,239,475 |
| `treewidth-drat` | 1 | 2.024 | 51.726 | 409,527,351 |

## First 58 proofs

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

These measurements used six release executables. We regenerated and
replayed 39 cases with the consolidated build of that pass. The other
19 measurements come from the preceding ordinary and search builds.

## Measurement records

The [manifest](sc2026-direct-drat.csv) records each input hash,
evidence digest, generator, checker and time. Its header binds each
input to the release executable that generated the proof. The trials
used the [same isolated compiler and runtime copy](sc2026-wassat-proofs.md#reproduction)
as the earlier experiments. Changes to the runtime diagnostic strings
stayed in the build copy. Replay times include different checker builds.

We checked all the new proofs against their original formulas and
matched all 400 CNF and evidence hashes. For the retained trials we
reused the prior verification records. The audit applies the ten
CaDiCaL replacements first, then accepts direct DRAT only for an
unchanged UNSAT input previously using a separate generator.

## How Wassat derives the clauses

* In a [word circuit](../lib/reach_drat.w), each step picks a result
  from a required set of 12-bit words. A pigeonhole proof establishes
  that every slot holds one of those words. Wassat proposes a reachable
  set for each of the 4,096 possible initial words. Each set omits a
  required word, so a model must have a first step outside its set.
  Wassat maps the inputs, controls and gates of that step to a shared
  circuit. Its CDCL solver refutes the combination of a legal start and
  an escaping step. Replay checks the mapping and the refutation without
  needing to trust the simulation.
* For [Social Golfers](../lib/affine_design/drat.w), Wassat takes a fixed
  partition of the players and three free rounds. It names the groups
  in each round by their member in the first fixed class. The first
  free round gives the columns of two Latin squares. The other rounds
  give their entries. A repeated pair of entries would require two
  players to meet twice. Wassat proves the row and symbol permutations
  used to normalize the squares, then refutes the existence of this
  orthogonal pair of order six with CDCL.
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
* For circular labeling, Wassat proves that each participating vertex
  has a label. It uses the input's implication chains to establish which
  labels exclude one another. Three cliques reduce to pigeonholes after
  fixing an interval for one vertex. In two other graphs, even walks
  constrain too many vertices to a short arc. The sixth graph has a
  four-clique. Wassat considers each circular order of its vertices and
  propagates the permitted intervals until a set of vertices needs more
  distinct labels than it can use.
* In the shuffled 19 by 19 grid, at least one of four colors occupies
  91 cells. A row with `h` cells of that color consumes `h(h-1)/2`
  column pairs, at least `4h-10`. This requires at least 174 pairs
  across the rows. The grid has only 171, and a repeated pair makes a
  monochromatic rectangle.
* For binary matrix products, Wassat introduces wires for conditional
  basis changes over GF(2). It proves that each change preserves the
  dot products. The tensor case would factor a 9 by 9 identity through
  eight coordinates. In the square inverse case Wassat reduces both
  matrices to the identity and undoes the operations to prove that
  `AB = I` also requires `BA = I`.
* The bin proof picks the first true membership for each item and
  derives conflicts between pairs that share a bin. The first item of
  each occupied bin contributes one to a counter. Wassat proves the
  counter cannot exceed the number of bins and refutes the resulting
  constraints with its CDCL solver.
* In a guarded circuit, every merge of two equivalent wires becomes
  a pair of implications under the current control literals. Wassat
  adds the same conditions to the remaining CDCL proof and discharges
  them when both branches close.
* For a covering problem, Wassat transports a count of selected sites
  through the comparator network. It partitions the sites so every
  four-site constraint intersects each side in an even number of sites.
  After fixing one side, each unsatisfied crossing constraint requires
  at least one of two sites on the other side. A propagation tree
  refutes each possible split of the selection budget.
* For treewidth, Wassat contracts a graph on 181 vertices to a minor
  on 13 connected sets. The elimination time of a set is the time of
  its last vertex. A path through earlier vertices forces an edge
  between its endpoints in the completed graph. Wassat derives this
  fact recursively by considering the last interior vertex on the
  path. It uses the original sequential counters to show that at most
  eight later sets can be neighbors. Every possible elimination order
  violates the bound.

## Independent checks

The [measurement table](sc2026-direct-drat.csv) names each checker.
`drat-trim` checked three ordinary search proofs and five propagation
trees. The standalone [extension checker](../competition/check_extensions.cpp)
verified the other 66. It checks reverse unit propagation (RUP) and a
restricted form of resolution asymmetric tautology (RAT). For RAT it
verifies all resolvents on the newest extension variable. It requires
the empty clause and has no knowledge of the problem families.

For large depth-first proofs, `check_prefix` in the table means
`check_extensions CNF PROOF --prefix`. The checker keeps the implications
of a proved clause while its other literals remain false along the
current path. It drops them when leaving that path. The tuple and
even-cut proofs begin with extension definitions and use a DRAT comment
to switch to this stricter RUP check. The checker then drops clauses that
mix original and extension variables. The refutation must work with
those premises removed. The comment cannot justify a clause. Small
examples also passed stock `drat-trim`.

For long runs of clauses over the original variables, the checker can
cache propagation under up to four common leading literals, negated as
in a RUP check. It discards that cache when the prefix changes. A cache
miss falls back to the full clause database. RAT checks always use the
full database. Wassat removes repeated literals from projected proof
clauses while preserving the first occurrence of each literal. It
omits tautologies. Stock `drat-trim` also checked the two matrix proofs
and the bin proof.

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
  "$sc/no-cadical/tail13/verified" --hashes-only \
  --replacements "$bit/docs/sc2026-wassat-drat.csv" \
  --direct-drat "$bit/docs/sc2026-direct-drat.csv"
```

To replay one of these proofs, omit `--hashes-only` and pass
`--tools "$work" --only` followed by its full instance ID. The original
[replay instructions](sc2026-certified.md#reproduction) describe the tools
needed for the other evidence formats.

## Remaining cases

Two of the ten remaining cases are modular squares. The other eight use
functional circuit elimination, product cancellation, threshold diffusion,
packing, project scheduling, signed multiplication, sorting and 4/8
interval coloring on 147 sites. To list their input hashes and generators
from the manifests alone, run the following command.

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

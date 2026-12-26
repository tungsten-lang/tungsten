# Wassat on the SC2024 main track

The first local sweep returned **166 decisions in 355 trials** at
15 seconds per input. Targeted circuit checks and longer retries raised
the combined result to **211 decisions**, including **165 with independent local checks**.
Of the 400 inputs, 144 remain open and 45 were excluded.
These measurements used two releases on a shared machine. They do not
estimate a full [5,000-second competition run](https://satcompetition.github.io/2024/tracks.html).

| Trial | Inputs | SAT | UNSAT | Timeouts | New decisions |
| --- | ---: | ---: | ---: | ---: | ---: |
| `seq15` | 355 | 81 | 85 | 189 | 166 |
| `miter30` | 15 | 0 | 15 | 0 | 13 |
| `seq60` | 176 | 21 | 11 | 144 | 32 |

The [ledger](sc2024-coverage.csv) records each attempt and the evidence
for the selected decision. Every SAT model satisfied every original clause.
All decisions on inputs with published answers agreed.

| Evidence | Decisions |
| --- | ---: |
| Checked SAT model | 102 |
| Independently replayed Wassat DRAT proof | 47 |
| Separate exhaustive check | 16 |
| UNSAT supported by a published verdict only | 46 |
| UNSAT report awaiting confirmation | 0 |

Both measured releases predate the obligation search fix in `6c4c38a60`.
That search could incorrectly return UNSAT after propagation covered
the row being searched. All 13 decisions from the obligation search
agree with published UNSAT results. Eight had independently verified
DRAT proofs in this sweep. The [later checks](sc2024-review.md#additional-unsat-checks)
verified fresh proofs for the other five against the original inputs.

## Inputs left open by the main track

The [official results](https://satcompetition.github.io/2024/results.html)
mark 53 entries unknown in the main track. Of the 43 tested here, **15**
have independent local checks. This comparison only uses the main-track
results. It makes no claim of priority.

| Family | SAT models | DRAT | Exhaustive |
| --- | ---: | ---: | ---: |
| binary-tree-parity | 1 | 0 | 0 |
| hardware-miter | 0 | 0 | 6 |
| independent-set | 0 | 2 | 0 |
| random-circuits | 1 | 0 | 0 |
| rbsat | 1 | 0 | 0 |
| scheduling | 1 | 0 | 0 |
| tseitin | 0 | 1 | 0 |
| tseitin-formulas | 0 | 1 | 0 |
| waerden | 0 | 0 | 1 |

## Where the retries helped

The 60-second runs added eight hardware comparisons. The largest,
`128_125.sanitized.cnf.xz`, took 30.61 seconds. Its model satisfied
all 130,975,382 clauses. The adaptive walk also found three knight’s
tour models among 38 retries. The two largest remaining groups are
scheduling with 36 open inputs and knight’s tours with 35.

## Circuit comparisons

An output clause says that two circuits disagree on at least one bit.
The original short circuit budget missed 13 of 15 multiplier comparisons.
With long search enabled, Wassat now gives a single disjunction of signed
XOR differences up to 2³¹ gate and assertion operations on 64-bit words.
It derives each truth table from the defining clauses. Every output must
be unique for every assignment to its inputs. Only a complete enumeration
with no surviving assignment can yield UNSAT.

The second release took 0.097–1.886 seconds per comparison. Across all
15 inputs, [check_miter.py](../competition/check_miter.py) independently
checked 118,489,088 assignments. It reconstructs both forced polarities
directly from the clauses in batches of up to 65,536 assignments.

## Interval coloring

Wassat refuted `VanDerWaerden_2-3-14_186` in 55.94 seconds. Each site
uses one Boolean variable. Positive triples prohibit three equally
spaced false sites, and negative clauses prohibit fourteen equally
spaced true sites. The [interval checker](../benchmarks/verify_vdw.cpp)
verified the original premises and searched 116,722,593 nodes in 93.36
seconds. An [independent replay](../benchmarks/replay_vdw.cpp) checked
all 843 subtrees in 42.31 seconds. This is a separate certificate format.

```sh
c++ -std=c++17 -O3 -pthread benchmarks/verify_vdw.cpp -o verify_vdw
c++ -std=c++17 -O3 -pthread benchmarks/replay_vdw.cpp -o replay_vdw
./verify_vdw input.cnf 186 14 1 new-trace 3
./replay_vdw input.cnf 186 14 1 new-trace 3
```

## Clique coloring and relayed pigeonholes

Wassat supplied nine more proofs for decisions from the first sweep.
Seven show that the vertices of a clique require more distinct colors
than are available. In the other two, eight choices pass through 160 or
170 relay positions to just seven classes. For each position the proof
combines the condition that activates it with the selected class. That
lets the generator check a pair of positions for a shared class once,
regardless of which rows chose them. The guarded path now accepts up
to 256 positions. The unguarded path still checks pairs of rows and
retains its limit of 128 positions.

Generation took 0.466 seconds in total. The independent forward checker
replayed all nine proofs against the original formulas in 1.627 seconds.
The seven clique proofs also matched proofs accepted by `drat-trim` byte
for byte. These checks leave the original decision times unchanged.

## Measurement

The [benchmark list](https://satcompetition.github.io/2024/) and the
[GBD corpus](https://benchmark-database.de/?track=main_2024) were joined
to `detailed_main.csv` on the 400 distinct instance IDs. The published
column is the main-track `vresult`. Exclusions cover cryptography,
minimum-disagreement parity and potential factorization inputs.
The harness checked the normalized GBD identity, dimensions and SHA-256
of each original DIMACS before selecting results. The release builds
used `--release --fast --clang --lto`.

All timed decision runs used `wassat INPUT --fast --sequential` with the
[SC2025 standalone settings](sc2025-standalone.json) except for removing
`WASSAT_PROFILE` and applying the indicated timeout. The limit includes
startup, input parsing, search and output. Input decompression and
independent checks are separate. Multiple processes ran concurrently.
Timeout measurements include process termination overhead.

* `seq15` and `seq60` use SHA-256
  `49b128e101990c0b00359b3e054aff16f622643a5b2d96cd14efc55ca230a3cb`.
  The second trial gives unresolved inputs outside the circuit retry
  60 seconds from a fresh process.
* `miter30` uses SHA-256
  `603f2dad1553750d1508547e33a96fd60b62fbec1e6cbc21da768be49173d4b9`
  and a 30-second limit. The ledger selects this run for all 15
  comparisons, including the two already decided by the first release.
* The nine `resource-drat` proofs use release SHA-256
  `3bb37162ec876ae4560ecf830b7e62f4e760af2c49fd765598d5491b042eb4b6`.
  Run `WASSAT_LONG_SEARCH=1 WASSAT_PROFILE=1 wassat certify INPUT --resource-drat proof.drat`
  and `check_extensions INPUT proof.drat`. The [checker](../competition/check_extensions.cpp)
  binary had SHA-256
  `103bd917efb589d3354b2dfc0da5b6e76c4eca64ec61e0e5e2b9279933511714`.
* The other DRAT checks use separate runs of the first release. For a structural
  generator run `wassat certify INPUT --GENERATOR proof.drat`. For
  `heavy` run `WASSAT_DRAT_ARM=heavy wassat INPUT --sequential --drat proof.drat`.
  The named checker replayed the proof against the original CNF.
  Artifact hashes cover the uncompressed bytes. The model and proof
  archives are local and are excluded from Git.

Run `python3 benchmarks/sc2024_coverage.py` from the bit directory to
audit the ledger. Add `--archives DIR` to check the compressed model
and proof files under `DIR/seq15`, `DIR/seq60` and `DIR/proof`.

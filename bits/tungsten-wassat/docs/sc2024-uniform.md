# SC2024 with one Wassat build and direct DRAT

The [fresh ledger](sc2024-uniform.json) contains **332 of 400** checked
results, including 152 SAT models and 180 direct DRAT proofs. Of the
68 gaps, 26 have [verified UNSAT decisions on earlier builds](sc2024-review.md)
and 42 have no timed Wassat decision in the track ledger. The table
below measures progress on the 358 previously decided inputs.

| Result | Checked | Added since the 313-result run | Remaining | Longest solver run (s) |
| --- | ---: | ---: | ---: | ---: |
| SAT models | 152 | 0 | 0 | 4196.833 |
| Direct DRAT proofs | 180 | 19 | 26 | 3538.745 |

## Compressed direct search

The [compressed run](sc2024-stream.json) covered all 13 inputs left by
the subset and two-color release. After string comparison, the remaining
12 yielded **two more verified proofs**, nine timeouts and one memory-limit
exit. The [attempt log](sc2024-stream-attempts.csv) also records three
interruptions from sleep and two from system memory pressure. All five
received fresh, uninterrupted runs. The table above remains specific to
the original build.

`WASSAT_PROOF_FIRST=1` starts a single proof-producing search on the
original CNF. It skips the preliminary decision run. Wassat compresses
each buffer of DRAT as it goes. The launcher limits each physical file
to 64 GiB, replacing the previous 15 GiB limit for this release. The
5,000-second wall clock includes preprocessing, search and compression.
The audit checks the compressed size and the length and SHA-256 of the
complete decoded proof. Each run uses the same executable and settings.

| Input | Solver (s) | Replay (s) | DRAT bytes | Gzip bytes |
| --- | ---: | ---: | ---: | ---: |
| `string_compare_safety_cbmc_unwinding_900` | 657.625900 | 6045.876418 | 6,941,361,197 | 2,039,053,730 |
| `sokoban-p16.sas.ex.15-sc2016` | 1752.216129 | 828.212675 | 13,044,257,938 | 3,612,478,843 |
| `g2-hwmcc15deep-6s161-k17` | 3059.703533 | 3867.682735 | 5,181,781,394 | 1,703,969,339 |

String comparison previously hit the 15 GiB limit. The new search
finished before the machine slept. After an interrupted replay, the
runner matched the archive to the original generation record and
restarted `drat-trim -w` from byte zero against the original CNF.
The successful replay includes 4,739.55 seconds of sleep. Replay is
timed separately from proof generation.

`sokoban-p20.sas.cr.33` exceeded the old file limit. Its last sample
was 17,442,895,730 compressed bytes (16.24 GiB). At 3,283.598908 seconds
the worker reported that it had reached `TUNGSTEN_MEMORY_LIMIT=18G`.
The portfolio returned UNKNOWN and published no completed proof. This
is the `memory limit` row in the log. The two `memory` rows refer to
the supervisor stopping searches when system memory was low.

The nine timeouts were both 1-ZC-1024 inputs, Schur, scheduling,
subgraph isomorphism, the two bit-vector inputs, the hardware miter
`hwmcc17miters-xits-iso-6s281b35` and `2dlx_ca_bp_f_liveness`.
Run `python3 benchmarks/sc2024_uniform.py --stream` to audit this
release separately.

## Serial clause capacity

At the pause, the [trial log](sc2024-capacity-attempts.csv) covered 13
of the 20 gaps shared by the original and candidate builds. Two proofs
passed replay and nine runs timed out. Three attempts stopped for memory
and two for the coordinated pause. Two inputs still need uninterrupted
retries and seven await their first trial. The [proof records](sc2024-capacity.json)
use the release with growing serial clause tables. Run
`python3 benchmarks/sc2024_uniform.py --capacity` to audit this build.
All trials used the same executable, environment, 15 GiB file limit and
5,000-second wall clock limit for `compete`, including proof generation.
Each replay ran separately against the original CNF.

| Input | Solver (s) | Replay (s) | DRAT bytes | Final clause slots used | Final capacity |
| --- | ---: | ---: | ---: | ---: | ---: |
| `ctl_4291_567_2_unsat-sc2013` | 1028.910770 | 1806.258419 | 1,398,439,121 | 429,025 | 1,120,964 |
| `Dodecahedron-k7` | 3979.105509 | 2993.380236 | 6,842,138,037 | 1,020,471 | 2,854,752 |

Both traces passed `drat-trim -w`. The two searches finished with more
clauses than the earlier tables could hold (280,241 and 356,844 slots).
Both 1-ZC-1024 searches ran to the time limit. They had stopped in
under 507 seconds on the earlier build.

The runner released the Dodecahedron trace after successful replay to
conserve space. A fresh run took 3824.986091 seconds and reproduced
the verified byte count and SHA-256. The archive contains that copy.
The result counts once, with the first generation and replay times.

## Subset and two-color proofs

This release attempted all 20 gaps and produced [seven checked proofs](sc2024-layers.json).
All runs use the same executable and configuration as each
other, with only the executable digest changed from the earlier releases.
Each run starts with the original CNF and an empty output directory.
The 5,000-second limit includes discovery and proof generation. Replay
is timed separately. Run `python3 benchmarks/sc2024_uniform.py --layers`
to audit this release on its own.

| Input | Solver (s) | Replay (s) | DRAT bytes before compression |
| --- | ---: | ---: | ---: |
| `1-ZC-512-K-63` | 0.838095 | 31.615598 | 309,295,368 |
| `1-ZC-512-K-64` | 0.842584 | 31.194165 | 309,345,180 |
| `1-ZC-512-K-65` | 0.850800 | 32.370175 | 309,392,792 |
| `1-ZC-512-K-67` | 0.843443 | 31.059487 | 309,484,878 |
| `VanDerWaerden_2-3-14_186` | 143.311543 | 239.994210 | 1,023,795,390 |
| `ctl_4291_567_2_unsat-sc2013` | 921.662989 | 1612.541459 | 1,398,439,121 |
| `Dodecahedron-k7` | 4040.507209 | 3721.473557 | 6,842,138,037 |

Scheduling and Dodecahedron reproduced the earlier proof digests and
passed fresh replays. After three interrupted checks of Dodecahedron,
the runner verified the saved generation record, matched the exact
uncompressed size and SHA-256 of the archived trace, then streamed it
through `drat-trim -w` against the original CNF. The table records the
successful replay from the beginning. The results from the two executables
are audited separately.

The [remaining 13 cases](sc2024-layers-attempts.csv) produced no additional
checked proof. Ten reached the 5,000-second limit. The three other workers
exited with status 1 and no verdict. Both `string_compare_safety_cbmc_unwinding_900`
(1,412.29 s) and `sokoban-p20.sas.cr.33` (557.62 s) left exactly 15 GiB of
proof output, the per-file limit. For `Schur_161_5_d38` (4,036.27 s) the
last sample was 6.7 MiB below that limit and the final size is unknown.
The CSV records sampled sizes. It retains two memory stops and one disk
stop on the hardware cases, both of which subsequently ran to timeout.
No trial crossed a sleep interval.

### Model repair on a separate build

After the fixed sweep, a separate release tested one-variable model
repair in the [DRAT preprocessor](../lib/preprocess.w). The prefix checks
below used SHA-256 `cbdc7189da8584ecd44b07a5cfa0a075ff26ca6914c4a14626279b6aa18a6978`.
For a controlled comparison, run the following command with
`WASSAT_MODEL_REPAIR` set to
zero and then one, using the same original CNF.

```sh
WASSAT_DRAT_ARM=heavy WASSAT_PRE_TICKS=130000000 WASSAT_PROFILE=1 \
  WASSAT_MODEL_REPAIR=1 wassat input.cnf --sequential --conflicts 4096 --drat proof.drat
```

The short searches returned UNKNOWN. The runner captured the initial
sequence of unit additions from the temporary stream before Wassat
discarded the incomplete proof. Independent forward replay with
`drat-trim input.cnf units.drat -f -v` accepted all four prefixes with
`s DERIVATION`. Adding `-U` accepted both controls and rejected both
repair prefixes at the first RAT step.

| Input | Units without repair | Units with repair | RAT steps with repair | Repair time (ms) |
| --- | ---: | ---: | ---: | ---: |
| `j3037_9_mdd_bm1` | 660 | 692 | 29 | 129 |
| `Dodecahedron-k7` | 608 | 610 | 2 | 154 |

These prefixes establish that the steps preserve satisfiability.
Neither is a refutation.

A separate full `compete` trial on `j3037_9_mdd_bm1` timed out at
5,000 seconds with 8,374,136,072 bytes of proof output sampled. Discovery
took 181.85 s and the 29 repairs took 128 ms. The pilot added
`WASSAT_MODEL_REPAIR=1` and `WASSAT_PRE_TICKS=130000000` to the saved
environment. Its executable SHA-256 was
`686c6b59e97af235da6e7834be5746659bf895e408e97bbcb8c5a55ea8e83ceb`.
A short screen of the other 12 gaps on that pilot with 128 conflicts
found no repairs on ten inputs. The pass did not run on string
comparison or 15-step Sokoban.

The pilot preceded a fix to skip pivots whose opposite occurs in a
live tautology, since `drat-trim` checks those clauses too. Neither
input in the table has such a clause. All four unit prefixes matched
byte for byte across the two repair builds. The 692-unit prefix also
matched the live output of the full trial.

### Counting selected subsets

For the 512-vertex cases, the [layer proof](../lib/layer_drat.w) checks
the insertion, deletion and exchange exclusions on subsets of nine
points. Partition the family into sets of size at most four and complements
of the larger sets. Consider either half and write P, T and Q for its
counts of pairs, triples and four-sets.

* At most one empty set or singleton can be selected. Selected pairs
  are disjoint, so P ≤ 4.
* Fix a point. Removing it from triples containing it gives disjoint
  pairs on the eight other points. A selected pair through that point
  consumes its remaining endpoint and a shared dummy point. This is
  still a matching with at most four edges. Summing the nine bounds
  gives 2P + 3T ≤ 36, so P + T ≤ 13.
* Each four-set occupies its four triples. A selected pair also gets
  an unused triple. The four-sets containing it form a matching on the
  other seven points and leave at least one point unmatched. Adding
  that point to the pair gives a triple that cannot be selected. Two
  selected pairs cannot claim the same triple. Hence P + T + 4Q ≤ 84,
  which gives P + T + Q ≤ 30.

Each half therefore has at most 31 selections. The proof introduces
witness variables for unused triples, refutes local matching overflows
and updates all counters in the input automaton's order. It derives the
bound of 62 from the input clauses on each run.

### Two-color search

The [color proof](../lib/monochrome_drat.w) searches both orientations
of the interval. It records only choices with a remaining alternative.
Once a subtree fails, the disjunction of the negated choices excludes
that branch. Earlier siblings and the original clause force the last
alternative by unit propagation, so even a long chain of forced choices
adds no decisions to the proof. The forward checker replays the resulting
clauses against the original formula.

## Candidate release

The [candidate ledger](sc2024-candidate.json) contains 78 checked runs
of the release with binary Hall and round-robin proofs. The executable
digest is the only change to the [original configuration](sc2024-uniform-config.json).
The 5,000-second limit includes proof generation. All 43 models and
35 proofs passed independent checks on the original inputs.

| Build | Checked | Overlap | Only on this build | Previously decided inputs still needed |
| --- | ---: | ---: | ---: | ---: |
| Original | 332 | 72 | 260 | 26 |
| Candidate | 78 | 72 | 6 | 280 |

The first candidate run covered the four new proof cases below and
72 short regression cases. The four new proof hashes match the earlier
30-second trials. On the overlapping cases, 28 of the 29 proofs matched
byte for byte. For `Break_unsat_04_03.xml`, the new roster proof replaced
the original CDCL proof and passed independent replay. The candidate
still needs fresh measurements for 260 cases covered by the original
build and 20 previously decided cases missing from both builds.
The 42 inputs without a timed decision remain outside both ledgers.

### Two more direct proofs on the candidate release

Wassat generated both proofs within 5,000 seconds using the same release,
environment, arguments and 15 GiB file cap as the first 76 checked
results. Each invocation started in a fresh directory with the original
CNF checked by competition ID and SHA-256. Both proofs passed independent
replay with `drat-trim -w`. Replay time is separate from generation time.

| Input | Wassat mode | Proof bytes | Solver (s) | Replay (s) |
| --- | --- | ---: | ---: | ---: |
| `Kakuro-easy-097-ext.xml.hg_4` | `scout` | 1,053,134,813 | 1760.289357 | 169.033288 |
| `sokoban-p20.sas.cr.25` | `heavy` | 9,391,078,621 | 1580.841289 | 797.789258 |

The [attempt ledger](sc2024-candidate-attempts.csv) covers the 22 UNSAT
inputs originally missing from both releases. It numbers attempts per
input, retaining interrupted trials and the largest observed trace size
in bytes. Zero means no proof data was observed. The table counts each
input once, using its latest run unaffected by sleep or resource stops.

| Group | Inputs | Verified | Timeout | UNKNOWN | Exit 1 without verdict |
| --- | ---: | ---: | ---: | ---: | ---: |
| First batch, unaffected by sleep | 8 | 0 | 5 | 2 | 1 |
| Fresh retries after sleep | 3 | 0 | 3 | 0 | 0 |
| Previously unattempted | 11 | 2 | 6 | 2 | 1 |
| Total | 22 | 2 | 14 | 4 | 2 |

The subgraph-isomorphism input and both hardware miters reached the
full time limit on retry without sleep. The first runs of both 1-ZC-1024
instances returned `UNKNOWN` in under 480 seconds. The four 1-ZC-512 cases
timed out. The last sampled traces for 33-step Sokoban and string
comparison were within 8 MiB and 2 MiB of the file cap, respectively.
Both exited with status 1. The logs did not establish the cause.

### Clause capacity on the four UNKNOWN results

Before the capacity change, three of the 20 remaining inputs were
retried. Both 1-ZC-1024 cases
reproduced all 15 final profiling lines from their first runs, including
the conflict counts below. The memory guard stopped Dodecahedron after
1,031.165 seconds. Its first 42 inprocessing rounds matched the earlier
run on all non-timing counters.

| Input | Latest uninterrupted run (s) | Conflicts | Clause slots used | Capacity |
| --- | ---: | ---: | ---: | ---: |
| `1-ZC-1024-K-116` | 506.139 | 1,088,983 | 7,652,747 | 7,652,749 |
| `1-ZC-1024-K-117` | 489.957 | 1,089,675 | 7,750,853 | 7,750,855 |
| `Dodecahedron-k7` | 1845.075 | 6,682,773 | 356,842 | 356,844 |
| `ctl_4291_567_2_unsat-sc2013` | 3866.219 | 18,645,575 | 280,239 | 280,241 |

All four candidate runs stopped with two clause slots left, well before
5,000 seconds. The profiles recorded the final counts without an explicit
retirement reason. On that release the sequential DRAT search used the
[fixed-capacity check](../lib/solver.w#L4904) for worker threads. It
retired a search if reduction still left at most two slots.

The [serial light and heavy searches](../lib/solver.w#L5359) now allow
clause tables to grow. The [regression test](../spec/flat_units_spec.w#L39)
starts with two spare slots and checks that resuming after one conflict
produces the same DRAT proof as an uninterrupted search with room to spare.
The candidate measurements above predate this change.

## Four additional proofs on a separate release

The [four trial records](sc2024-breaks-hall.json) use a new executable
with the same `compete` arguments, environment and file limit. A 30-second
supervisor covered each invocation, including proof output. The forward
checker replayed each DRAT file against the original uncompressed formula.
All four are still gaps for the pinned executable. These results leave
the 332 above and the historical total of 358 decisions unchanged.

| Input | Mode | Proof bytes | Solver (s) | Replay (s) |
| --- | --- | ---: | ---: | ---: |
| `bphp_p23_h22.sanitized` | `hall-drat` | 655,423 | 0.044470 | 0.022833 |
| `Break_unsat_14_23.xml` | `roster-drat` | 22,172,012 | 0.593243 | 1.313733 |
| `Break_unsat_16_27.xml` | `roster-drat` | 38,067,248 | 1.348605 | 2.731825 |
| `Break_unsat_18_31.xml` | `roster-drat` | 67,017,489 | 2.330122 | 5.673248 |

The [binary pigeonhole proof](../lib/signed_hall_drat.w) introduces
indicators for the codes available to a set of rows. Splitting on the
original bits proves that every row uses a code. Pairwise exclusions
then allow the Hall counter to show that there are too few codes.

The [round-robin proof](../lib/round_robin_drat.w) uses the fact that a
team without a break alternates between home and away. In each half
there are two possible alternating sequences, and teams following the
same sequence cannot meet. At least `n − 2` teams therefore have a
break in each half. The proof counts the flags in team order and
derives the corresponding signals of the input's counter, even when
it groups the flags differently. The 14-team case previously exited
near the 15 GiB file limit.

## Latest pass on the pinned release

Wassat generated 19 more direct proofs within 5,000 seconds per input.
They cover all nine remaining Kochen–Specker cases, all eight remaining
MaxSAT cases and two scheduling cases. Each passed independent replay
with `drat-trim -w` against the original CNF. Solver time includes proof
output. Replay is timed separately.

| Input | Wassat mode | Written (MiB) | Solver (s) | Replay (s) |
| --- | --- | ---: | ---: | ---: |
| `af-synthesis_stb_50_100_9_unsat` | `heavy` | 893.1 | 476.473 | 619.524 |
| `af-synthesis_stb_50_140_0_unsat` | `heavy` | 927.1 | 564.429 | 645.811 |
| `af-synthesis_stb_50_140_1_unsat` | `heavy` | 1,762.9 | 1027.311 | 1163.355 |
| `af-synthesis_stb_50_140_3_unsat` | `heavy` | 274.1 | 144.423 | 156.019 |
| `af-synthesis_stb_50_200_0_unsat` | `heavy` | 760.5 | 498.728 | 536.456 |
| `af-synthesis_stb_50_200_4_unsat` | `heavy` | 408.5 | 253.761 | 227.589 |
| `af-synthesis_stb_50_40_2_unsat` | `heavy` | 612.9 | 311.131 | 367.500 |
| `af-synthesis_stb_50_40_9_unsat` | `heavy` | 2,367.4 | 1377.494 | 1561.464 |
| `constraints_16_0.3_1.sanitized` | `heavy` | 543.8 | 148.188 | 165.395 |
| `constraints_16_0.4_1.sanitized` | `heavy` | 331.5 | 78.725 | 81.180 |
| `constraints_16_0.5_1.sanitized` | `heavy` | 322.2 | 82.942 | 74.648 |
| `constraints_17_0.3_2.sanitized` | `heavy` | 321.2 | 43.344 | 38.060 |
| `constraints_17_0.4_2.sanitized` | `heavy` | 382.7 | 45.445 | 39.382 |
| `constraints_17_0.5_2.sanitized` | `heavy` | 561.5 | 59.358 | 47.304 |
| `constraints_18_0.3_2.sanitized` | `heavy` | 982.0 | 214.910 | 205.727 |
| `constraints_18_0.4_2.sanitized` | `heavy` | 1,519.7 | 364.184 | 211.337 |
| `constraints_18_0.5_2.sanitized` | `heavy` | 1,593.6 | 384.831 | 260.158 |
| `ctl_4201_555_unsat_pre` | `heavy` | 2,496.8 | 1466.723 | 1395.354 |
| `ctl_4291_567_9_unsat` | `heavy` | 717.6 | 458.170 | 661.450 |

The queue started 31 of the 45 outstanding inputs. The table accounts
for all 26 inputs that still need direct DRAT proofs.

| Outstanding | Inputs |
| --- | ---: |
| Reached the 5,000-second limit | 5 |
| Exited near the 15 GiB file limit | 2 |
| Interrupted for memory or battery use | 4 |
| Returned UNKNOWN | 1 |
| Unattempted this pass | 14 |

The memory guard stopped three runs. With the Mac on battery, the
operator stopped `mulhs016-sc2009` to run the shorter Kochen–Specker
cases. The two runs near the file limit exited with status 1 after
writing within 2 MiB of the 15 GiB cap. Neither reported the cause.

| Unverified input | Outcome | Wall time (s) |
| --- | --- | ---: |
| `1-ZC-512-K-63.sanitized` | Timeout | 5000.003 |
| `1-ZC-512-K-65.sanitized` | Timeout | 5000.002 |
| `SGI_30_80_26_70_4-log.shuffled-as.sat03-208` | Timeout | 5000.003 |
| `hwmcc17miters-xits-iso-6s281b35.sanitized` | Timeout | 5000.002 |
| `j3037_9_mdd_bm1` | Timeout | 5000.002 |
| `Break_unsat_14_23.xml` | Near file limit | 1689.553 |
| `string_compare_safety_cbmc_unwinding_900` | Near file limit | 2267.458 |
| `ctl_4291_567_2_unsat-sc2013` | UNKNOWN | 2310.297 |
| `g2-hwmcc15deep-6s161-k17` | Memory | 4785.444 |
| `mulhs016-sc2009` | Battery | 544.567 |
| `sokoban-p16.sas.ex.15-sc2016` | Memory | 473.526 |
| `sokoban-p20.sas.cr.25` | Memory | 68.074 |

## Proofs added between 311 and 313 results

Wassat wrote two more proofs within 5,000 seconds per input. A power
interruption stopped both checks. The harness matched each saved proof
and solver output to the hashes recorded at generation, then restarted
`drat-trim -w` from the beginning. Both proofs passed against the
original CNFs. Solver time includes proof output. Replay is timed separately.

| Input | Wassat mode | Solver (s) | Completed replay (s) |
| --- | --- | ---: | ---: |
| `SGI_30_60_19_60_6-dir.shuffled-as.sat03-112` | `heavy` | 1069.662 | 1251.788 |
| `IBM_FV_2004_rule_batch_1_31_1_SAT_dat.k40.debugged` | `heavy` | 3538.745 | 527.055 |

## Proofs added between 303 and 311 results

This pass added six newly generated proofs and completed the
interrupted checks for `bmc_QICE_snp_vld_30` and `urq45`. In each of
the four interrupted checks, the harness verified the original hashes
before restarting replay.

| Input | Wassat mode | Solver (s) | Completed replay (s) | Interruption |
| --- | --- | ---: | ---: | --- |
| `or_randxor_k3_n510_m510.sanitized` | `paired-drat` | 0.471 | 0.077 | None |
| `pcmax-scheduling-m19-10199-62102-UNSAT.sanitized` | `mdd-drat` | 2.182 | 2.918 | None |
| `pcmax-scheduling-m30-14113-167638-UNSAT.sanitized` | `mdd-drat` | 5.604 | 0.471 | None |
| `constraints_25_4_5_12_12_0_0_0.sanitized` | `regular-drat` | 174.289 | 282.408 | None |
| `bmc_QICE_snp_vld_30` | `staged` | 395.421 | 880.195 | Power |
| `urq45` | `heavy` | 454.811 | 1066.786 | Power |
| `g2-hwmcc15deep-bob12s02-k16` | `heavy` | 1800.913 | 847.882 | Disk space |
| `bvsub_19952.smt2` | `heavy` | 1806.290 | 2178.741 | Disk space |

## Earlier knight's tour checks

The pinned build finished two knight's tour proofs before a power stop
interrupted replay. Both runs recorded the proof digest and size before
the stop. The [earlier archive](sc2024-direct-drat.json) contained copies
with identical uncompressed SHA-256 hashes, byte counts and compressed
sizes for those inputs. The three lines of solver status were also
restored by exact output digest. Both proofs passed fresh forward replay
against their original CNFs. Generation times come from the pinned runs.

| Input | Generation (s) | New replay (s) | Checked additions |
| --- | ---: | ---: | ---: |
| `x9-10084.sat` | 51.593195 | 29.679227 | 4,441,654 |
| `x9-10096.sat` | 53.390750 | 32.215967 | 4,810,083 |

## Fixed entry

All trials use [one configuration](sc2024-uniform-config.json) and
the same Clang release build with LTO and fast math. The harness
stages the uncompressed formula as `input.cnf` and creates an empty
`work` directory. Every invocation runs `wassat compete input.cnf work`.
The [portfolio](../lib/proof_portfolio.w) knows neither the benchmark ID
nor the expected result. Historical timings and file sizes guide the
order and concurrency of the queue only.

The first worker runs Wassat's sequential search. A model can finish
the trial. An UNSAT answer from this worker only suggests which DRAT
generator to try. For example, finding a small circuit leads to a proof
tree over the circuit inputs. If no specialist completes a proof,
Wassat tries proof-logging CDCL. Every worker runs the same executable
on the original formula. The portfolio publishes a single final verdict.

The 5,000-second wall limit covers the entire command, including worker
startup, repeated parsing and proof output. Input decompression, identity
checks and independent replay have separate timings. The ledger records
the method selected at runtime and hashes of the input, binary, configuration,
output and checker report. For DRAT it also records the uncompressed
proof hash, byte count and actual bytes written, which can differ for gzip.

The harness checks every SAT assignment against every original clause.
It checks CDCL and BVA proofs with `drat-trim -w` and structural proofs
with [the forward checker](../competition/check_extensions.cpp), using
`--guards` for case splits. Only a successful independent check counts.
The harness keeps all model outputs and replay reports. It also retains
the 27 proof files of at most 2 MiB as written and the 8 larger proofs
whose checks resumed after an interruption. Other traces are temporary.
Their replay receipts can be audited. Repeating those checks requires
regenerating the proofs.

## Reproduction

From the bit directory, `--remaining` lists all 68 gaps by ID and name.
`--missing` limits the list to the 26 previously decided inputs. `ARCHIVES`
contains one directory per competition ID with `ok.json`, `out.gz`,
`report` and, for retained proofs, `proof.drat.gz`. For rows marked
`recovered_trial_sha256`, the audit also requires the pre-replay
`trial.json`, verifies its hash and compares its measurements with
the ledger.

```sh
python3 benchmarks/sc2024_uniform.py --remaining
python3 benchmarks/sc2024_uniform.py --missing
python3 benchmarks/sc2024_uniform.py --archives "$ARCHIVES"
python3 benchmarks/sc2024_uniform.py --candidate --remaining
python3 benchmarks/sc2024_uniform.py --candidate --archives "$CANDIDATE_ARCHIVES"
python3 benchmarks/sc2024_uniform.py --stream --archives "$STREAM_ARCHIVES"
python3 benchmarks/sc2024_uniform_test.py
```

For an individual run, supply the pinned release and a fresh working
directory. Add the corresponding build option before `--solve`, such
as `--stream` for compressed direct search.
Apply a 5,000-second supervisor timeout to the entire process
group. The launcher checks the executable digest and sets the recorded
environment and file limit. The solver returns 10 for SAT or 20 for
UNSAT. The checker runs outside that limit.

```sh
mkdir work
python3 benchmarks/sc2024_uniform.py --solve "$WASSAT" input.cnf work > output
case $? in
  10) python3 competition/check_output.py input.cnf output SAT 10 ;;
  20) grep '^c portfolio: ' output ;;
  *) exit 1 ;;
esac
```

For UNSAT use the checker and arguments recorded in the ledger. These
commands cover compressed structural proofs, plain structural proofs,
plain CDCL proofs and compressed direct search, respectively.

```sh
c++ -std=c++17 -O3 -pthread competition/check_extensions.cpp -o check
gzip -dc work/proof.drat.gz | ./check input.cnf /dev/stdin
./check input.cnf work/proof.drat
drat-trim input.cnf work/proof.drat -w
gzip -dc work/proof.drat.gz | drat-trim input.cnf -w
```

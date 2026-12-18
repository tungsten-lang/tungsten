# Wassat on the SC2025 Main Track

The [longer follow-up](sc2025-long.md) covers all 164 inputs left open
by the runs below.

On December 16, 2026, one release build running `INPUT --fast --sequential`
for up to 15 seconds per input returned **218 decisions out of 400**.
All 87 SAT models satisfied the original clauses. Of 131 UNSAT reports,
76 have freshly checked Wassat proofs from separate runs and another 44
agree with published verdicts. That gives **207 results** with a model,
proof or published verdict in this sweep. The other 182 inputs timed out.

The [per-input results](sc2025-coverage.csv) record both complete runs
and the additional trials. These are short local measurements on a shared
Mac. The [SC2025 rules](https://satcompetition.github.io/2025/tracks.html)
give sequential solvers 5,000 seconds and require certificates. Proof
generation and replay here ran separately from the decision timers.

| Run | Checked SAT | Reported UNSAT | Decisions | Model, proof or published verdict |
| --- | ---: | ---: | ---: | ---: |
| 2 s, default parallel search | 74 | 117 | 191 | 180 |
| 15 s, single thread | 87 | 131 | 218 | 207 |
| Either complete run | 98 | 134 | 232 | 221 |
| Including targeted retries | 101 | 135 | 236 | 225 |

The single-thread run added 24 SAT and 17 UNSAT decisions. It missed
11 SAT and three UNSAT decisions from the parallel run. The two runs
differ in timeout, concurrency and a memory ownership fix. Every shared
decision agreed. No reported answer conflicted with the [archived
verdicts](../../../archives/sat-results/verdicts.csv).

## What the retries added

* Wassat solved the largest input, `17.normalised`, in 33.906 seconds
  with a 60-second single-thread limit. Its model satisfied 315,573,317
  clauses over 117,295,030 variables.
* Eight GBD IDs appear in both SC2025 and SC2026. All eight finished
  under 120 seconds with the [SC2026 settings](../benchmarks/sc2026-long.env)
  and no hints. This added `case10`, `case19.normalised` and
  `oski15a01b15s_opt`. The last took 41.025 seconds. Among the other
  392 inputs, the single-thread sweep returned 213 decisions and all
  trials combined returned 228. Several SC2025 families were also used
  in [earlier development](sc2025-specialists-2026-11-18.md).

## Evidence across all trials

| Strongest evidence recorded per input | Inputs |
| --- | ---: |
| Replayed SAT model | 101 |
| Wassat DRAT | 49 |
| Wassat VeriPB | 16 |
| Wassat circuit certificate | 11 |
| Published UNSAT verdict without a fresh proof | 48 |
| Separate mathematical cross-check | 7 |
| UNSAT report only | 4 |
| No decision | 164 |

Wassat directly produced **177 checked models or proofs**. Bounded
proof trials on all 135 reported UNSAT inputs yielded 76 independently
replayed certificates, including 15 for entries previously marked
unknown in the archive and four previously supported only by a solver
report. Each proof starts with the original DIMACS. We chose proof
modes separately, with no external solver. The DRAT total includes
22 ordinary, 14 resource, six order, four naked-single and three XOR
quotient proofs. All three `xor_op` inputs passed
[extension checking](../competition/check_extensions.cpp).

We kept seven mathematical checks separate from the model, proof and
published-verdict count. For each of six Ramsey formulas, we numbered
edges in lexicographic order and matched every positive and negative
clause to the corresponding complete subgraph, with no missing or
duplicate clauses. The orders reach the [published Ramsey numbers](https://www.ramseygraphs.org/numbers)
of 18 for (3,6), 23 for (3,7) and 18 for (4,4). For
`clqcl_100_6_5.normalised`, a separate clause scan confirmed six
distinct, pairwise adjacent choices and only five available colors.
Replay of a separate counting proof for that case hit a 240-second limit.

The four remaining reports without corroboration are
`3b5d7ec34701` (a Dijkstra transition), `41f507717c7c` and
`87f093067622` (independent sets), and `46355da78571` (reg-n).
The [fifth pass](sc2025-fifth.md#four-earlier-unsat-results-checked)
subsequently checked all four against their original formulas.
Of the 164 inputs with no decision, the largest groups are
`belpyramid-puzzle` (23 of 32), argumentation (12 of 20),
equivalence checking (11 of 12), hardware model checking (10 of 19)
and mechanical master keys (10 of 12).

## Reproduction and checks

The [official download list](https://satcompetition.github.io/2025/downloads.html)
matched all 400 distinct hashes in the
[local index](../../../archives/sat-results/satbench-2025-all/index.json).
We validated every header, literal range, clause count and GBD hash on
the expanded DIMACS. The inputs contain 2,406,374,772 clauses in
56,512,614,098 bytes. A fresh process per input ran with inherited
`WASSAT_*` and `TUNGSTEN_*` variables cleared. Only `overlap120` loaded
the long-search settings. No run received a model, hint file or verdict.
Wall time includes startup, parsing, search and output. It excludes
decompression, input validation and replay. Independent single-thread
processes could run concurrently, with at most one formula above
180 MB solving at a time in that sweep. Other work shared the machine.

Read the CSV trials left to right. `fast2` uses `INPUT --fast`.
`seq15` and `seq60` use `INPUT --fast --sequential`. `overlap120` uses
`INPUT --fast`. The first decision supplies `selected` and `lane`.
Empty trial fields mean the input was outside that retry. Timeout times
include termination. For a successful proof, `generator=drat` means
`INPUT --drat PROOF`. Other generator names mean
`certify INPUT --GENERATOR PROOF`. The checker column identifies the
replay tool. The SHA-256 covers the selected SAT stdout or the verified
proof before compression. Where only a decision is available the digest
is blank.

The releases used the [isolated SC2026 toolchain](sc2026-wassat-proofs.md)
with `--release --fast --clang --lto`. Executable SHA-256 digests follow.

| Use | Digest |
| --- | --- |
| `fast2` and proof trials | `40ff9b542794b06b90a1fabba3b713eba951008c971e8e593745919162a669a6` |
| `seq15`, `seq60` and `overlap120` | `acab12a24b6d0ea4c5af08b1c2aedbc85adb7413e7b524a996fa3706685c9079` |
| Certificate parser retest only | `bcc7c18a89a4c753533aa3be7219ea6ff14281a0dc60c6637e36dc5dc4923dbe` |

The two-second run had 208 timeouts and one error. A scout consumed
shared parser storage on `oddball_80_5_tto_zp.normalised` before other
workers could load it. Requiring explicit single-consumer ownership
fixed the error. The input still timed out. A separate VeriPB attempt
on `linked_list_swap_contents_safety_unwind50` crashed when a reader
expected explicit clause lengths from compact storage. The certificate
path now requests the full layout. It returned `UNKNOWN` cleanly on
that input, and three positive controls passed independent replay.

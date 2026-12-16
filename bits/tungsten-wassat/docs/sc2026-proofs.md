# SC2026 offline UNSAT proofs

**All 30 fresh refutations passed.** The [DIMACS-only run](sc2026-no-hints.md)
left 30 UNSAT decisions without a published verdict. The [proof manifest](sc2026-proofs.csv)
covers those same 30 full GBD IDs. Each refutation was generated anew
and checked against the original file. No previous trace or verdict
served as a proof.

This is an offline proof run. The [timing CSV](sc2026-no-hints.csv)
retains its original statuses and PAR-2 penalties. It records 207 SAT
model replays, 163 matches to published UNSAT verdicts and the 30
decisions checked here. The proof checks have their own time and
memory costs. They do not establish a competition proof score or
a 5,000-second bound for producing proofs.

## What was checked

| Inputs | Evidence | Checker |
| ---: | --- | --- |
| 4 | Two proofs apiece for reconf20 and three schooltt inputs | VeriPB plus dsr-trim followed by lsr-check on the separate Wassat DRAT proofs |
| 7 | Original-CNF cutting planes for three covers, two rectangles, one timetable and openstacks | VeriPB 3.0.2 with `--cnf` |
| 2 | Product cancellation and exhaustive circuit evaluation | [Integer balance](../benchmarks/verify_product_balance.py) and [gate replay](../competition/check_circuit.py) |
| 13 | Algebraic, combinatorial and reachability witnesses | [Structural replay](../benchmarks/structural_proof.py) |
| 1 | Forbidden-tuple split tree for SGI | [Tuple replay](../benchmarks/tuple_proof.py) |
| 1 | Nine scheduling event trees at horizon 58 | [Scheduling projection and replay](../benchmarks/j3037/verified58/README.md) |
| 1 | Sorting projection, first-layer cover and 45 suffix DRAT proofs | [Projection checker](../benchmarks/verify_sorting_bound.py) and drat-trim |
| 1 | Interval coloring split tree | [Independent C++ replay](../benchmarks/replay_vdw.cpp) |

All eleven counting proofs use VeriPB on the original CNFs. Acceptance
of the other 19 also depends on family-specific mathematical checks.
For sorting, the clausal proofs apply to the reconstructed suffixes.
The checker first establishes the reduction on 964 original input
patterns and covers all 35,696 first layers.

The [counting generator](../benchmarks/counting_proof.py) uses the
input's structure to propose inequalities. VeriPB reads only the
original DIMACS and the proof. For example, the planning proof sums
the binary counter clauses to bound each group of actions by one.
It then proves that different groups cannot fire together. The
frame clauses force 36 events in 35 steps.

For reconf20 and schooltt, the counting generator reads Wassat’s
DRAT prefix up to the first extension variable. It reproves each
prefix clause by reverse unit propagation (RUP), identifies the
mandatory rows, and replaces the extended-resolution tail with a
capacity argument. For reconf20 this changes 1,352,944 DRAT lines
into 66,603 VeriPB steps. VeriPB checked that proof in 0.94 seconds
on the shared host. An extra check with drat-trim in its default mode
hit a 600-second cutoff on this input. The DRAT proof passed dsr-trim
and independent LSR replay. VeriPB checks the shorter proof directly.

The JSON proofs contain two families of closed sets for word
reachability, three edge subgraphs for circular packing, one set of
agreement tables for the order-six plane obstruction, three lists of
XOR derivations, a left inverse witnessing rank 13 against eight tensor
terms, two square elimination orders with prime nonresidues, and the
wiring of a 128-bit signed product. Their verifiers extract the
premises from DIMACS. For example, each word invariant must cover
every admitted start, be closed under all applicable operations, and
omit at least one required value. The verifier never needs to find
the least fixed point.

The SGI trace specifies a word to branch on at each of 110,162,002
nodes. Replay checks each remaining word value and only prunes when the original forbidden
tuples empty a domain. The interval trace has 185 subtrees. Its
checker replayed 3,432,054,926 nodes. It reads each split from the
proof and independently computes which choices are blocked by
earlier red points.

The scheduling replay uses the original PSPLIB job description,
the checked-in mode partition and price profiles, and 195,906,614
fresh event instructions. It checks the projection and the bounds
before replaying the trees. These extra inputs are confined to the
offline check. The timed solver received no hints.

## Replay

The 273 proof files total 8,734,748,939 bytes and live outside Git.
Each subdirectory of the
evidence directory is named by its full GBD ID. The manifest records
the original file's SHA-256, proof kind, file count, bytes and SHA-256
over a sorted inventory of relative paths, lengths and file hashes.
The [runner](../benchmarks/sc2026_proofs.py) checks the exact set of
unverified rows, validates each DIMACS file and recomputes its GBD ID.
It requires both a successful exit and a verification verdict from each
external checker. It uses checker code from the checkout.

Run from the repository root with Python 3.10+, C and C++17 compilers,
`drat-trim` and `veripb` on PATH. The original run used VeriPB
`ba129dfe` and dsr-trim `e90f708b`. Set `DSR_BIN` to the directory
with `dsr-trim` and `lsr-check`. Omitting `--dsr-tools` checks all 30 decisions
and skips the four additional DRAT replays. Sorting still needs
drat-trim for its 45 suffixes.

```sh
bit=bits/tungsten-wassat
bench="$bit/benchmarks"
sc=build/benchmarks/sc2026
proofs="$sc/proofs-2026-12-15"
c++ -std=c++17 -O3 -pthread "$bench/replay_vdw.cpp" -o "$sc/replay_vdw"
python3 -B "$bench/sc2026_proofs.py" "$sc/main" "$proofs" \
  --dsr-tools "$DSR_BIN" --vdw-replay "$sc/replay_vdw" --jobs 4
```

The 11 VeriPB files reproduced byte for byte in a second generation
pass. As negative controls, the individual proof checkers rejected
11 altered or truncated artifacts supplied directly, without comparing
file hashes first.

Use `--only FULL_GBD_ID` for one proof. Use `--hashes-only` for a
quick comparison with the saved inventory. This last command runs
no proof checkers.

## Generate new artifacts

Use new output paths. The proof scripts take a family as a parsing
hint. Verification still requires the original formula. A newly
generated proof may be valid with different bytes, so check it directly
before preparing a new manifest. This example regenerates the planning
proof and checks it with VeriPB.

```sh
for input in "$sc"/main/*--f1d1a4fee20e.cnf
do
  out=$(mktemp -d)
  python3 -B "$bench/counting_proof.py" transitions "$input" "$out/proof.pbp"
  veripb --cnf "$input" "$out/proof.pbp"
done
```

For the other inputs, set `input` to the corresponding original file.
Use the release binary from the [DIMACS-only build](sc2026-no-hints.md).
The following commands show the generators by proof kind.

| Kind | Generator |
| --- | --- |
| `veripb-pigeonhole` | First run `"$wassat" "$input" --drat "$out/proof.drat"`. Then use `pigeonhole` as the family below and append `--drat "$out/proof.drat"`. |
| `veripb-*` | `python3 "$bench/counting_proof.py" FAMILY "$input" "$out/proof.pbp"` with the suffix after `veripb-` |
| `balance` | `WASSAT_PRODUCT_DUMP=1 "$wassat" "$input" --fast > "$out/proof.cert"` |
| `circuit` | `"$wassat" certify "$input" --circuit "$out/proof.cert"` |
| JSON | `python3 "$bench/structural_proof.py" write KIND "$input" "$out/proof.json"` with the manifest kind. For `circular` add `--gap` with the separation proposed by the instance name. |
| `tuples` | `python3 "$bench/tuple_proof.py" write "$input" "$out/proof.tree"` |
| `schedule` | `python3 "$bench/j3037/verified58/regenerate.py" "$input" "$out/schedule" --project "$job_mm" --jobs 3` |
| `sorting` | [Export and check the partition](sc2026-coverage.md#sorting-network-projection), then run Wassat with `--drat` on each emitted CNF. Keep `partition.txt` and `case-0.drat` through `case-44.drat`. |
| `interval` | Compile `verify_vdw.cpp` with the same flags as the replay binary, then run `"$generator" "$input" 147 8 4 "$out/interval"`. |

A Wassat UNSAT exit has code 20. The writers for JSON and tuple
proofs support `replay` in place of `write`. To replay a scheduling
bundle, omit `--project`. The verifier regenerates the two RUP lists
in a temporary directory and leaves the proof bundle untouched.

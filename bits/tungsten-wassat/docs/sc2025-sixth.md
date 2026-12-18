# SC2025 sixth pass

Cumulative local coverage is **399/400** across builds and retries.
The regular solver accounts for 398 decisions. An optional Wassat
benchmark driver adds one more, starting with the original DIMACS
file and reconstructing an arithmetic contradiction. That makes
183 checked models and 216 UNSAT results. The
[fifth pass](sc2025-fifth.md) details the earlier 214 UNSAT decisions.

| New result | Method | Elapsed |
| --- | --- | ---: |
| `16_2` | SAT, Wassat with independent model check | 1,067.77 s |
| `test_v7_r12_vr10_c1_s18160.smt2-stp212` | UNSAT, affine comparison with Wassat | 755.35 s |
| `SAT_dat.k100-24_1_rule_2` | UNSAT, Wassat with separately verified DRAT | 2,127.60 s |

Only `dislog_a14_x14_n24` remains open. All eight regular trials on
this input reached 5,000 seconds, as did eleven in the fifth pass.
Its published status is SAT. Coverage requires a model from Wassat
that satisfies the original 120,226 clauses.
The [seventh pass](sc2025-seventh.md) retries this formula, checks all
earlier models and replaces the parallel decision times with sequential
measurements.

The [ledger](sc2025-sixth.csv) contains 17 regular trials across the
four inputs. Two produced new decisions and 15 timed out. It also
records the faster successful affine run. Across all six ledgers,
each pass covers exactly the inputs left open by its predecessor.
The longest selected time is 4,970.04 seconds for
`2018D_VexRiscv-regch0-20-p1_step`. The cumulative results include
different configurations and separate proof runs. They do not establish
a single competition submission score.

| Evidence | Cumulative inputs |
| --- | ---: |
| SAT model checked on the original clauses | 183 |
| UNSAT with an independently checked proof or certificate on the original | 83 |
| UNSAT with checked cases or circuit projections and residual proofs | 6 |
| UNSAT with separate mathematical or circuit checks from earlier passes | 10 |
| UNSAT with the affine comparison driver | 1 |
| Other UNSAT results matching published verdicts | 116 |
| Open | 1 |

The archive listed `16_2` as unknown. Wassat returned SAT on the original
DIMACS file. The independent checker verified the GBD ID and dimensions
and checked the assignment against all 8,896 clauses over 2,688 variables.
The ledger records the hashes of the original files and of the evidence
for each new decision. For SAT the evidence is the
uncompressed solver output.

Each regular trial starts a fresh release process with `--fast --sequential`.
The [5,000-second limit](https://satcompetition.github.io/2025/tracks.html)
applies separately to each input. The monotonic wall clock includes
parsing, solving and output on a shared Mac. Decompression and independent
checking happen outside the timed run. These are local measurements.

## Search settings

The SAT run used the fifth pass's Core configuration on the
`coreplus` release with `WASSAT_LEARNED_WINDOW=32768`,
`WASSAT_LEARNED_KEEP_SIZE=3` and `WASSAT_KVIVIFY=0`. Clauses of up to
three literals survive the age cutoff. The search took 20,038,968
conflicts. Its release SHA-256 was
`75f0e179a370cc38304d7bd01070ea65da0efd7054bd199b80de402c99982c86`.

The second configuration enabled `WASSAT_RECYCLE_SUFFIX=1` and changed
the window to 16,384 conflicts and `WASSAT_WATCH_EXTRA` to 200.
Its release SHA-256 was
`3143dfc5db4a3996a860d2b16e7f3c868d3c417e46b37bade27ea935ac8c62b3`.

A third experimental build tried a faster variable activity decay
on the three remaining inputs. It increased the integer EVSIDS bump
by one quarter on each conflict instead of one sixteenth. The run
kept the second configuration except for a 65,536-conflict window
and 100 percent extra watch space. This was an isolated build in the
benchmark directory. Its SHA-256 was
`0ace783c162293930fca33c75543b0603d0f06f96f85e6d3dac663756fcecd74`.
The choice was motivated by the discussion of SAT_dat in
[Glucose and Syrup in the SAT’16](https://www.labri.fr/perso/lsimon/downloads/papers/glucose-booklet-2016.pdf).

The mixed run used the suffix binary and the second configuration,
enabled gate sweeping and shifted clauses, raised the BVE margin to 24
and alternated search modes with a 32,768-conflict window. On the
hardware input, a 250,000-conflict comparison with only shifting
enabled accepted 79,176 of 83,758 candidates by propagation. Decisions
fell from 854,211 to 737,792, but propagations rose from 227.8 to
340.4 million and elapsed time from 45.99 to 56.12 seconds.

The full mixed run solved `SAT_dat` after 9,472,331 conflicts in
the final search. Preprocessing reduced 1,621,756 variables to 113,959.
The solver accepted 986,251 of 1,096,881 shifted candidates. The
result matches the published UNSAT status for GBD ID
`b27017cae233481c679e3c3be6f00af8`. This timed run generated no proof.

Four further trials on the last input used the suffix release.
The table shows the requested overrides relative to the second
configuration. A setting only applies when that stage runs.

| Trial | Changes from the second configuration |
| --- | --- |
| Focus | Focused only, `WASSAT_KCHRONO=0`, target phases off, window 8,192 |
| Direct | Staged preprocessing and gate closure off, alternating search |
| Vivify | Alternating search, vivification and shrinking on, window 65,536, BVE margin 0 |
| Phases | Walk and target phases off, rephase base and step 8,192, nested probing, BVE margin 8 |

## Checking the hardware result against the original

A separate instrumented replay of the mixed run recorded the search
after preprocessing. It took 1,957.37 seconds and repeated all 9,472,331
search conflicts and 36,898,955 decisions. The reduced CNF had 113,959
variables and 1,453,885 clauses. Its proof passed drat-trim in 564.00
seconds.

The proof for the original also needs the preprocessing steps. A local
build recorded the ordered gate merges, branching choices from gate
sweeping, probe implications, intermediate clauses and variable map.
A separate proof builder used those records to derive every clause of
the reduced formula. For equivalences that needed a case split it
emitted the intermediate clauses first. It translated the search proof
back to the original variable numbers and joined the two parts. These
steps ran separately from the decision timer. The regular CLI does
not yet emit this combined proof.

On the raw DIMACS file, drat-trim verified the 3,377,032,595-byte
binary proof in 1,994.81 seconds with only reverse unit propagation
allowed. Its core used 3,031,493 of the original 6,356,692 clauses and
373,217,694 resolution steps. The file is a local benchmark artifact.
The ledger records its SHA-256. From the checkout root, replay it with
the original file and drat-trim on PATH.

```sh
drat-trim "$CNF" build/benchmarks/sc2025/recordtrial6/SAT_dat.bdrat -i -U -w
```

## Recovering a floating-point contradiction

The [affine comparison driver](../benchmarks/affine_miter/README.md)
takes only the original DIMACS input. It inferred seven variables and
twelve rows, then used Wassat to solve two product projections. Those
models exposed the significands, exponents and column order. The
driver recovered signs and thresholds by varying the sign and
comparison inputs in the original Boolean graph. Each inferred value
is a proposal that the circuit comparison must subsequently justify.

For development, we inspected the
[archived QF_BV encoding](https://zenodo.org/records/11061097)
and [related floating-point source](https://explore.smt-lib.org/benchmark/82967.html).
An earlier run supplied with the QF_BV source took 466.34 seconds.
It contributes no additional decision. The 755.35-second run generated
its own formula from the CNF. As a separate cross-check, all 2,980
conjuncts match the archived formula after renaming terms and sorting
arguments of commutative operations.

The driver found a nonnegative rational combination cancelling every
variable. The constant was 0.05097949 against a maximum rounding
allowance of 119/1,048,576, about 0.00011349. STP 2.1.2 exported the
generated bit-vector system to a new CNF and stopped before search.
Its gate layout differed from the input. Exhaustive 31-bit comparisons
merged 8,906 signals. The driver verified that the original implies
the regenerated circuit using 2,024 primary bit implications checked by
reverse unit propagation and 1,420 local Wassat DRAT proofs. Every
proof passed drat-trim.

The single elapsed time includes both Wassat probes, reconstruction,
the arithmetic check, export, circuit comparison, sequential Wassat
queries and proof checking. This is a separate local method with
a trusted STP exporter and a mathematical error bound. The regular
Wassat executable alone has no such result. The individual proofs do
not constitute a competition DRAT proof against the entire original.

A second DIMACS-only trial with fewer signed-zero and ordering
constraints verified 2,646 implications, including 1,158 fresh Wassat
proofs, in 2,446.59 seconds. Only the faster run counts in the ledger.

The ledger's affine evidence hash covers the run log, including every
local query and proof digest. The generated SMT SHA-256 was
`e0a8ae86ca31e2d71f19c3a8068c1d835c2df7ab72a602425ac65c7937ddd101`.
The exporter SHA-256 was
`84d44b5a786e31e27e664cb3fdf0ea29a782d96012a6245a90091bd78b9c1e44`
and the circuit helper SHA-256 was
`cca01bea7d74d20d11a5bf45ce98141777a7512dd99d0865a5a478535c5a8e0c`.
Wassat used the suffix release named above.

## Recycling learned clause slots

The [solver](../lib/solver.w) can now recycle holes in the learned
clause table while keeping the current decision trail. It uses a map
covering only the learned suffix and updates trail reasons, binary
watches and inprocessing cursors. The input prefix stays in place.
This is opt-in for growing solvers using Kissat-style reduction with
proof logging off. Private queries and fixed-capacity solvers keep
their existing behavior. `WASSAT_RECYCLE_CLAUSES=0` disables it.

Two instrumented release comparisons stopped at 1,250,000 conflicts
each. Both variants used the first configuration, changing only suffix
recycling. Decisions, propagations, restarts and live learned counts
matched at all 23 sampled checkpoints and both endpoints.

| Input | Compaction visits before | Visits after | Solve time before | Solve time after |
| --- | ---: | ---: | ---: | ---: |
| `test_v7_r12_vr10_c1_s18160.smt2-stp212` | 97,216,131 | 13,462,923 | 109.46 s | 114.21 s |
| `SAT_dat.k100-24_1_rule_2` | 97,216,917 | 11,762,685 | 128.28 s | 132.84 s |

The shorter scans saved table space. Both short trials took longer.
In a longer comparison on the bit-vector input with a 16,384-conflict
window, the counters agreed through 3,257,292 conflicts. At the next
sample the original table had doubled from 4,515,426 to 9,030,852
slots and rebuilt the watches. The recycling run kept the original
capacity. Search paths diverged after that rebuild.

At 7.5 million conflicts on the same input, compaction visits fell from
6,864,290,177 to 237,543,823. Elapsed time increased from 896.88 to
925.09 seconds, so suffix recycling remains opt-in.

## Further hardware experiments

On the original `SAT_dat` formula, a separate trial used simulation to
propose constant signals and incremental Wassat queries to refute the
opposite polarity. After ordinary gate probing it tested 9,312 candidates
at up to 64 conflicts each and proved 4,455 additional constants.
With shifting and gate sweeping enabled, that reduced the packed search
from 113,959 to 105,429 variables. At 250,000 conflicts the main search
fell from 29.02 to 22.74 seconds. Probing took 180 seconds, raising
the total from 59.66 to 229.23 seconds.

A second experiment removed literals from learned clauses using binary
resolution, used the last 50 literal block distances for restarts and
varied the EVSIDS decay during the first 75,000 conflicts. At one million
conflicts it removed 241,709 literals. The two release runs used the
second configuration on the original hardware formula. Elapsed time
rose from 116.09 to 122.56 seconds. Neither experimental change was
adopted. The fixed-conflict comparisons are excluded from the ledger.

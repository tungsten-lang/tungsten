# SC2024 with one Wassat build and direct DRAT

The [fresh ledger](sc2024-uniform.json) contains 303 checked results,
including 152 SAT models and 151 direct DRAT proofs. The target is the
[358 previously decided inputs](sc2024-review.md) in the 400-input
main track. Only new measurements with the pinned build and configuration
count here.

| Result | Checked | Added since the 195-result run | Remaining | Longest solver run (s) |
| --- | ---: | ---: | ---: | ---: |
| SAT models | 152 | 56 | 0 | 4196.833 |
| Direct DRAT proofs | 151 | 52 | 55 | 1379.510 |

The latest pass verified 108 of the 163 outstanding inputs. All 152
eligible SAT models now pass independent checking. The longest SAT run,
`j3045_4_gmto_b`, finished with 803 seconds to spare. The 52 new proofs
include all 13 linked-list cases and the last eight small hardware
comparisons. The longest proof generation was the software-equivalence
check on `post-cbmc-aes-ee-r3-noholes`.

All 55 remaining inputs need direct DRAT proofs. The power guard stopped
the queue after 116 distinct attempts. No attempt reached 5,000 seconds.

| Status at the stop | Inputs |
| --- | ---: |
| Wassat finished writing the proof, but independent replay did not finish | 2 |
| Search or proof generation interrupted | 6 |
| Not reached in this pass | 47 |

The two uncounted proofs are for `bmc_QICE_snp_vld_30` (395.421 seconds)
and `urq45` (454.811 seconds). The harness retained both original traces
and solver outputs. Their sizes and digests matched the generation records
before replay restarted. A second power stop interrupted both checks.
The six interrupted runs were `VanDerWaerden_2-3-14_186`, `mulhs016-sc2009`,
`Schur_161_5_d38`, `bphp_p23_h22`, `bvsub_19952.smt2` and
`string_compare_safety_cbmc_unwinding_900`.

## Resumed proof checks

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
the 26 proof files of at most 2 MiB as written and the two restored
proofs. Other traces are temporary. Their replay receipts can be
audited, but repeating those checks requires regenerating the proofs.

## Reproduction

From the bit directory, run the following commands to audit the ledger,
list gaps against the target, or verify the retained files. `ARCHIVES`
contains one directory per competition ID with `ok.json`, `out.gz`,
`report` and, for retained proofs, `proof.drat.gz`. For rows marked
`recovered_trial_sha256`, the audit also requires the pre-replay
`trial.json`, verifies its hash and compares its measurements with
the ledger.

```sh
python3 benchmarks/sc2024_uniform.py --missing
python3 benchmarks/sc2024_uniform.py --archives "$ARCHIVES"
python3 benchmarks/sc2024_uniform_test.py
```

For an individual run, supply the pinned release and a fresh working
directory. Apply a 5,000-second supervisor timeout to the entire process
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
commands cover the compressed structural proofs, plain structural proofs
and plain CDCL proofs, respectively.

```sh
c++ -std=c++17 -O3 -pthread competition/check_extensions.cpp -o check
gzip -dc work/proof.drat.gz | ./check input.cnf /dev/stdin
./check input.cnf work/proof.drat
drat-trim input.cnf work/proof.drat -w
```

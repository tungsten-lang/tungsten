# SC2024 with one Wassat build and direct DRAT

The [fresh ledger](sc2024-uniform.json) contains 195 checked results,
including 96 SAT models and 99 direct DRAT proofs. The target is the
[358 previously decided inputs](sc2024-review.md) in the 400-input
main track. Only new measurements with the pinned build and configuration
count here. The longest checked invocation took 300.226 seconds for
`ITC2021_Early_3.xml`. The longest checked proof generation took 53.391
seconds for `x9-10096.sat`. Seven small hardware comparisons
previously checked by exhaustive enumeration now have direct DRAT proofs.

Of the 163 remaining inputs, 158 have yet to run. Disk or power limits
interrupted search on `g2-hwmcc15deep-6s161-k17`, `j3037_1_mdd_b`,
`mp1-Nb5T15` and `lru_6`, and replay on `lec_mult_CvK_11x11`. No trial
reached the competition timeout. The queue favored smaller inputs, so
these timings describe only the completed set.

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
the 24 proof files of at most 2 MiB as written and the two restored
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

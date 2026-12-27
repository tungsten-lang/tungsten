# SC2024 with one Wassat build and direct DRAT

The [fresh ledger](sc2024-uniform.json) contains 313 checked results,
including 152 SAT models and 161 direct DRAT proofs. The target is the
[358 previously decided inputs](sc2024-review.md) in the 400-input
main track. Only results from the pinned build and configuration count.

| Result | Checked | Added since the 311-result run | Remaining | Longest solver run (s) |
| --- | ---: | ---: | ---: | ---: |
| SAT models | 152 | 0 | 0 | 4196.833 |
| Direct DRAT proofs | 161 | 2 | 45 | 3538.745 |

## Latest pass

Wassat wrote two more proofs within 5,000 seconds per input. A power
interruption stopped both checks. The harness matched each saved proof
and solver output to the hashes recorded at generation, then restarted
`drat-trim -w` from the beginning. Both proofs passed against the
original CNFs. Solver time includes proof output. Replay is timed separately.

| Input | Wassat mode | Solver (s) | Completed replay (s) |
| --- | --- | ---: | ---: |
| `SGI_30_60_19_60_6-dir.shuffled-as.sat03-112` | `heavy` | 1069.662 | 1251.788 |
| `IBM_FV_2004_rule_batch_1_31_1_SAT_dat.k40.debugged` | `heavy` | 3538.745 | 527.055 |

Of the 47 inputs outstanding at the start of this pass, 45 still
need direct DRAT proofs. Each input appears once, using its latest
attempt. Resource interruptions do not count as timeouts.

| Outstanding | Inputs |
| --- | ---: |
| Unattempted this pass | 42 |
| Stopped for power or memory | 3 |
| Reached the 5,000-second limit | 0 |

The memory guard stopped `string_compare_safety_cbmc_unwinding_900`.
The loss of external power interrupted `g2-hwmcc15deep-6s161-k17`
and `sokoban-p16.sas.ex.15-sc2016`. None of the three had finished
writing a proof.

## Proofs added between 303 and 311 results

The previous pass added six newly generated proofs and completed the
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

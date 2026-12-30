"""Compare linked functions on the same workload paths as the preceding profile."""
import csv
import json
import os
from functools import lru_cache
from pathlib import Path
import statistics
import sys

out = Path(__file__).resolve().parent
previous = out.parent / "armreuse"
sys.path.insert(0, str(previous))
import regions
from regions import Image, digest, nonpadding, normalized, summary

previous = Path(regions.__file__).resolve().parent

root = Path(sys.argv[1])
if len(sys.argv) == 3:
    out = Path(sys.argv[2])


@lru_cache(maxsize=None)
def image(suite, backend):
    if suite == "results":
        return Image(root / ("w" if backend == "cinder" else "llvm"))
    return Image(root / suite / backend)


@lru_cache(maxsize=None)
def changes(suite):
    data = {}
    with (out / f"{suite}.csv").open() as f:
        for row in csv.DictReader(f):
            x, y = ("w_ns", "llvm_ns") if suite == "results" else ("cinder_ns", "clang_ns")
            a, b = int(row[x]), int(row[y])
            if b > 0:
                data.setdefault(row["case"], []).append(100 * (a - b) / b)
    return data


symbols = {}


@lru_cache(maxsize=None)
def inspect(suite, backend, label):
    binary = image(suite, backend)
    base = binary.names[label]
    code = nonpadding(binary.instructions(base))
    fingerprint = digest(code)
    symbols[suite, backend, label] = [hex(base), *summary(code), fingerprint]
    return fingerprint, normalized(code)


def compare(suite, label):
    x, y = (inspect(suite, backend, label) for backend in ("cinder", "clang"))
    if x[0] == y[0]:
        return "same words"
    return "same assembly" if x[1] == y[1] else "different"


# Resolve source names through the runtime symbol map, independent
# of the path and revision used to build each release.
def runtime_labels():
    available = image("results", "cinder").names.keys() & image("results", "clang").names.keys()
    labels = {}
    for file in Path(os.environ['TUNGSTEN_CACHE_DIR']).glob("runtime*.sidemap"):
        for entry in json.loads(file.read_text())["hashes"].values():
            symbol = "_" + entry["symbol"]
            if symbol not in available:
                continue
            for item in entry["originals"]:
                if item.get("file") == "core/runtime/bigint_rt.w":
                    labels[item["method"]] = symbol
    return labels

labels = runtime_labels()
cases = []
with (previous / "regions.csv").open() as source:
    for r in csv.DictReader(source):
        case, suite, caller, kernel = (r[k] for k in ("case", "suite", "caller", "kernel"))
        # Module-assembly labels are content hashes. Find this build's
        # quotient leaf from the raw kernel's unique multiply-subtract.
        if r["source"] == "__bigint_div_equal_raw":
            prefix = (root / "match.ll").read_text().split('module asm "  msub x7, x10, x9, x7"')
            assert len(prefix) == 2
            kernel = prefix[0].rsplit('module asm ".globl ', 1)[1].split('"')[0]
        if r["source"] in ("__bi_dec_write_tail", "__bi_dec_parse_small", "__asm_bn_bitwise"):
            kernel = labels[r["source"]]
        if case == "increment" or case == "append-1":
            # The current Cinder folds these helpers into the caller.
            kernel = caller
            r["source"] = caller
        if case == "capture":
            kernel = r["source"] = "_w:callback_loop [0f38ff55]"
        ratios = changes(suite)[case]
        cases.append([suite, case, statistics.median(ratios), sum(d > 0 for d in ratios), len(ratios),
                      caller, compare(suite, caller), kernel, r["source"], compare(suite, kernel)])
assert len(cases) == len({r[1] for r in cases}) == 146
with (out / "regions.csv").open("w") as f:
    writer = csv.writer(f, lineterminator="\n")
    writer.writerow("suite case gap_percent slower_rounds paired_rounds caller caller_match kernel source kernel_match".split())
    writer.writerows(cases)
with (out / "symbols.csv").open("w") as f:
    writer = csv.writer(f, lineterminator="\n")
    writer.writerow("suite backend symbol address instructions mov stack_accesses calls conditional_branches carry umulh pairs text_sha256".split())
    for key, values in sorted(symbols.items()):
        writer.writerow([*key, *values])

slower = sorted([r for r in cases if r[2] > 0], key=lambda r: -r[2])
same = sum(r[-1] == "same words" for r in slower)
with (out / "GAPS.md").open("w") as f:
    f.write(f"""# Cinder gaps on ARM64

[All functions](symbols.csv) · [All 146 cases](regions.csv) · [Selected instructions](ASSEMBLY.md) · [Timings](MEASUREMENTS.md)

Cinder had a higher paired median time in {len(slower)} cases. In {same} of those
the selected function contains identical linked instructions on both backends.
The selection follows the [prior profiling study](../armreuse/regions.csv).
This is a static comparison of the current executables. The function
executing most often may have changed. A shared kernel leaves the calls,
checks, allocation paths, alignment and the timing harness to investigate.
The table includes results below the timer resolution of a single operation
and cases where the compiler removed the loop.

The comparison covers each function in full after removing trailing padding.
Same assembly allows addresses of named branches to differ. All other
operands must match. The round count shows how often Cinder took longer.
The caller column and the function column can refer to the same symbol.

| Workload | Gap | Slower rounds | Caller | Function on path | Function match |
|---|---:|---:|---|---|---|
""")
    for suite, case, gap, n, total, caller, match, kernel, label, result in slower:
        f.write(f"| {case} | {gap:+.2f}% | {n}/{total} | {match} | `{label}` | {result} |\n")

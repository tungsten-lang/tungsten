"""Recheck the original dot regression against both earlier release binaries."""
import csv
import os
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parents[3] / "build/blood"
programs = {
    "pre": Path(os.environ["PRE_REGRESSION"]),
    "old": Path(os.environ["BASELINE"]) / "w",
    "w": root / "w",
    "llvm": root / "llvm",
    "b": root / "b",
}
n = 10000
y = [(i * 131) & 255 for i in range(4096)]
total = sum(((i + 131) & 255) * y[i] for i in range(4096))
expected = 0
for i in range(n):
    total += y[i & 4095]
    expected += total

writer = csv.writer(sys.stdout, lineterminator="\n")
writer.writerow(["round", "iterations", "program", "cpu_ns", "kernel_wall_ns", "checksum"])
for i in range(15):
    order = list(programs)
    if (i // len(order)) % 2:
        order.reverse()
    offset = i % len(order)
    for key in order[offset:] + order[:offset]:
        command = [programs[key], "dot", str(n), "131", "a"]
        with subprocess.Popen(command, stdout=subprocess.PIPE) as child:
            output = child.stdout.read()
            _, status, usage = os.wait4(child.pid, 0)
            child.returncode = os.waitstatus_to_exitcode(status)
        wall, answer, *_ = map(int, output.split())
        if status or answer != expected:
            raise ValueError((key, status, answer, expected))
        ns = round((usage.ru_utime + usage.ru_stime) * 1e9)
        writer.writerow([i + 1, n, key, ns, wall, answer])

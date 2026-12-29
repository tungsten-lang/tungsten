"""One isolated process per measurement. Peak RSS includes startup and parsing."""
import csv
import operator
import os
from pathlib import Path
import random
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2] / "build/blood"
BASE = os.environ.get("BASELINE")
PROGRAMS = ("w", "old" if BASE else "reuse", "llvm", "b")
rng = random.Random(1131)
xs = [(3 << 1022) | rng.getrandbits(1022) for _ in range(4)]
rhs = (2 << 1022) | rng.getrandbits(1022) | 1
inputs = list(map(str, [rhs, *xs]))
writer = csv.writer(sys.stdout, lineterminator="\n")
writer.writerow(["case", "iterations", "round", "program", "ns", "peak_bytes", "checksum"])

for op, fn in [("add", operator.add), ("xor", operator.xor), ("mul", operator.mul)]:
    for n in (10_000, 500_000):
        check = sum(fn(x, rhs) & 0xffffff for x in xs) * (n // 4)
        for i in range(8):
            for program in PROGRAMS[i % 4:] + PROGRAMS[:i % 4]:
                exe = Path(BASE) / "w" if program == "old" else ROOT / program
                with subprocess.Popen([exe, op, str(n), *inputs], stdout=subprocess.PIPE) as proc:
                    output = proc.stdout.read()
                    _, status, usage = os.wait4(proc.pid, 0)
                    proc.returncode = os.waitstatus_to_exitcode(status)
                    if proc.returncode:
                        raise RuntimeError((program, op, proc.returncode))
                ns, result, *_ = map(int, output.split())
                if result != check:
                    raise ValueError((program, op, result, check))
                peak = usage.ru_maxrss * (1 if sys.platform == "darwin" else 1024)
                writer.writerow([op, n, i + 1, program, ns, peak, result])

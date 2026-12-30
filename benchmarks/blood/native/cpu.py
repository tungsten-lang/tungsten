"""Longer fixed-work CPU checks on a shared machine. Keep the latency run separate."""
import csv
import os
from pathlib import Path
import random
import subprocess
import sys

root = Path(__file__).resolve().parents[3] / "build/blood"
baseline = Path(os.environ["BASELINE"])
programs = {"old": baseline / "w", "w": root / "w", "llvm": root / "llvm", "b": root / "b"}
work = []
for bits, n in [(256, 4000000), (1024, 3000000), (4096, 1500000)]:
    rng = random.Random(107 + bits)
    xs = [(3 << (bits - 2)) | rng.getrandbits(bits - 2) for _ in range(4)]
    y = (2 << (bits - 2)) | rng.getrandbits(bits - 2) | 1
    for op in ("add", "sub"):
        expected = sum((x + y if op == "add" else x - y) & 0xffffff for x in xs) * (n // 4)
        work.append((f"{op}-{bits}", [op, n, y, *xs], expected))
for op, n in [("idiv", 8000000), ("float_method", 20000000), ("map", 16000000),
              ("render", 6000000), ("increment", 1500000), ("recursion", 35), ("dot", 7000), ("update", 10000000)]:
    work.append((op, [op, n, 131, "a"], None))

if "--recheck" in sys.argv:
    # Cases with a median paired elapsed-time increase over 5%. Keep
    # these exploratory follow-ups separate from the original sample.
    if hasattr(sys, "set_int_max_str_digits"):
        sys.set_int_max_str_digits(24000)
    work = [(op, [op, n, 131, "a"], None) for op, n in [("scan", 4500), ("sieve", 8000000), ("dot", 10000)]]
    for bits, width, n in [(2048, 2048, 120000), (65536, 65536, 640),
                           (16384, 16352, 400000), (16384, 8192, 6000)]:
        rng = random.Random(107 + bits)
        xs = [(3 << (bits - 2)) | rng.getrandbits(bits - 2) for _ in range(4)]
        ys = [(2 << (width - 2)) | rng.getrandbits(width - 2) | 1 for _ in range(4)]
        op = "square" if bits == width else "div"
        cycle = width == bits // 2
        args = [0, *xs, *ys] if cycle else [ys[0], *xs]
        values = [x * x if op == "square" else x // ys[i if cycle else 0] for i, x in enumerate(xs)]
        name = f"{op}-{bits}-{width}" + ("-cycle" if cycle else "")
        work.append((name, [op, n, *args], sum(x & 0xffffff for x in values) * (n // 4)))

writer = csv.writer(sys.stdout, lineterminator="\n")
writer.writerow(["case", "round", "iterations", "program", "cpu_ns", "kernel_wall_ns", "checksum_mod"])
rng = random.Random(3271)
for i in range(12):
    order = list(programs)
    if (i // 4) % 2:
        order.reverse()
    offset = i % len(order)
    rng.shuffle(work)
    for name, args, expected in work:
        for key in order[offset:] + order[:offset]:
            exe = programs[key]
            if name.endswith("-cycle"):
                exe = exe.parent / "divisors" / exe.name
            with subprocess.Popen([exe, *map(str, args)], stdout=subprocess.PIPE) as child:
                output = child.stdout.read()
                _, status, usage = os.wait4(child.pid, 0)
                child.returncode = os.waitstatus_to_exitcode(status)
                if child.returncode:
                    raise RuntimeError((key, name, child.returncode))
            wall, answer, *_ = map(int, output.split())
            if expected is None:
                expected = answer
            if answer != expected:
                raise ValueError((key, name, answer, expected))
            ns = round((usage.ru_utime + usage.ru_stime) * 1e9)
            writer.writerow([name, i + 1, args[1], key, ns, wall, answer % 1000000007])
    sys.stdout.flush()

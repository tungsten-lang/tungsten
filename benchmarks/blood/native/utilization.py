"""Darwin only. Profile fresh child processes separately from the latency suite."""
import csv
import os
from pathlib import Path
import subprocess
import sys
import time

root = Path(__file__).resolve().parents[3]
build = root / "build/blood"
pool = Path(sys.argv[1])
writer = csv.writer(sys.stdout, lineterminator="\n")
writer.writerow(["workload", "program", "pool_width", "round", "wall_s", "cpu_s", "cpu_per_wall",
                 "threads_at_sample", "rss_bytes", "kernel_ns", "checksum"])
expected = {}


def run(name, exe, args, width, trial):
    env = dict(os.environ)
    if width:
        env["BLOOD_THREADS"] = str(width)
    start = time.monotonic()
    child = subprocess.Popen([exe, *args], stdout=subprocess.PIPE, env=env)
    time.sleep(0.050)
    # One row per kernel thread, including parked runtime helpers.
    sample = subprocess.run(["ps", "-M", "-p", str(child.pid)], capture_output=True, text=True)
    threads = len(sample.stdout.splitlines()) - 1
    data = child.stdout.read().decode().strip().splitlines()
    _, status, usage = os.wait4(child.pid, 0)
    child.returncode = os.waitstatus_to_exitcode(status)
    elapsed = time.monotonic() - start
    cpu = usage.ru_utime + usage.ru_stime
    assert child.returncode == 0 and threads > 0, (exe, status, sample.stderr)
    ns, checksum = data[-1].split()[:2]
    assert expected.setdefault(name, checksum) == checksum
    writer.writerow([name, exe.name, width, trial, round(elapsed, 6), round(cpu, 6),
                     round(cpu / elapsed, 3), threads, usage.ru_maxrss, ns, checksum])
    sys.stdout.flush()


xs = [str((3 << 1022) + 313 * k) for k in range(4)]
rhs = str((2 << 1022) + 77)
for r in range(3):
    names = ["w", "llvm", "b"]
    for program in names[r:] + names[:r]:
        run("add1024", build / program, ["add", "24000000", rhs, *xs], "", r)
        run("scan", build / program, ["scan", "60000", "131", "a"], "", r)
    widths = [1, 2, 4, 8]
    for width in widths[r:] + widths[:r]:
        run("workers", pool, [], width, r)

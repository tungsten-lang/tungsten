"""Build independent release executables, then verify every timed process."""
import csv
import os
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
W = ROOT / "bin/tungsten"
BUILDS = {
    "rust": ["rustc", "--edition=2024", "-Copt-level=3", "-Ctarget-cpu=native",
             "-Clto=thin", "-Ccodegen-units=1", HERE / "kernels.rs"],
    "cinder": [W, "--release", "--native", "--cinder", HERE / "kernels.w"],
    "clang": [W, "--release", "--native", "--clang", HERE / "kernels.w"],
    "strict": [W, "--release", "--native", "--cinder", "--strict-math", HERE / "kernels.w"],
}

if os.getenv("BASELINE"):
    for backend in ["cinder", "clang", "strict"]:
        BUILDS[f"before-{backend}"] = [os.environ["BASELINE"], *BUILDS[backend][1:]]

if os.getenv("CINDER_ONLY"):
    BUILDS = {k: v for k, v in BUILDS.items() if k != "clang" and k != "before-clang"}


def collatz(n):
    # Reuse the first previously counted suffix of each trajectory.
    lengths = [0, 0]
    for start in range(2, n + 1):
        x, steps = start, 0
        while x >= start:
            x = 3 * x + 1 if x % 2 else x // 2
            steps += 1
        lengths.append(steps + lengths[x])
    return sum(lengths)


def sieve(n):
    # Only store odd candidates 1, 3, ... . The bit for 1 stands in for 2.
    flags = bytearray([1]) * (n // 2)
    for p in range(3, int(n**0.5) + 1, 2):
        if flags[p // 2]:
            start = p * p // 2
            flags[start::p] = bytes(len(range(start, len(flags), p)))
    return sum(flags)


def dot(n):
    # Every unit increment contributes y[j] to all remaining passes.
    initial = sum(((j + 17) % 256) * (j * 17 % 256) for j in range(4096))
    return initial * n + sum((n - i) * (i * 17 % 256) for i in range(n))


def run(args):
    start = time.monotonic_ns()
    with subprocess.Popen(args, stdout=subprocess.PIPE) as proc:
        output = proc.stdout.read()
        _, status, usage = os.wait4(proc.pid, 0)
        elapsed = time.monotonic_ns() - start
        proc.returncode = os.waitstatus_to_exitcode(status)
        if proc.returncode:
            raise RuntimeError((args, proc.returncode, output))
    rss = usage.ru_maxrss * (1 if sys.platform == "darwin" else 1024)
    return output.strip(), round(elapsed / 1e6, 3), rss


def measure(folder, operation, n, expected, count):
    results = {tool: [] for tool in BUILDS}
    order = list(BUILDS)
    for i in range(count + 1):
        for tool in order:
            binary = folder / tool
            if operation == "build":
                _, ms, rss = run([*BUILDS[tool], "-o", binary])
                if run([binary, "sieve", "100"])[0] != b"25":
                    raise ValueError(f"{tool} failed sieve(100)")
            else:
                output, ms, rss = run([binary, operation, str(n)])
                if output != str(expected).encode():
                    raise ValueError((operation, tool, n, output, expected))
            if i:
                results[tool].append((ms, rss))
        order = order[1:] + order[:1]
    for tool, samples in results.items():
        times, memory = zip(*samples)
        writer.writerow([operation, tool, n, expected, statistics.median(times),
                         statistics.median(memory), *times, *(["-"] * (9 - count))])
        sys.stdout.flush()


if __name__ == "__main__":
    writer = csv.writer(sys.stdout, delimiter="\t", lineterminator="\n")
    writer.writerow(["work", "tool", "n", "output", "median_ms", "median_peak_bytes",
                     *(f"ms{i}" for i in range(1, 10))])
    with tempfile.TemporaryDirectory(prefix="release-") as tmp:
        os.environ.update(TUNGSTEN_CACHE_DIR=f"{tmp}/compile", TUNGSTEN_INCREMENTAL="0")
        measure(Path(tmp), "build", "", "", 9 if os.getenv("BASELINE") else 5)
        for kernel, size in [(collatz, 1_500_000), (sieve, 30_000_000), (dot, 40_000)]:
            measure(Path(tmp), kernel.__name__, size, kernel(size), 9)

#!/usr/bin/env python3
"""Public CPU checkpoint, writer isolation and bank failure regressions."""
import fcntl
import os
from pathlib import Path
import subprocess
import tempfile
import time

BIT = Path(__file__).resolve().parents[1]
BINARY = Path(os.environ.get("METAFLIP_TEST_BINARY", BIT / "bin/metaflip")).resolve()
RUNTIME = BIT / "lib/metaflip"
ENV = {**os.environ, "METAFLIP_REFINEMENT": "0"}


def command(root, shape, *extra):
    return [BINARY, "--runtime-root", RUNTIME, "--no-gpu", "--no-tui", "--state-dir", root,
            "--tensor", shape, "-J", "1", "--steps", "1", "--rounds", "1", *extra]


def run(root, shape, *extra, expected=0):
    result = subprocess.run(command(root, shape, *extra), env=ENV, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=20)
    assert result.returncode == expected, result.stdout
    return result.stdout


def malformed(text):
    rank, first, *rows = text.splitlines()
    word, rest = first.split(" ", 1)
    for field in (word + "oops", str(2**64 + int(word)), "+" + word, "0"):
        yield text.replace(first, field + " " + rest, 1)
    yield text + "1 1 1\n"
    yield text.replace(first, first + " 1", 1)
    yield text.replace(rank, rank + "oops", 1)
    yield text.replace(first, "Q " + first, 1)
    yield "R " + first + "\n" + "\n".join(rows) + "\n"


with tempfile.TemporaryDirectory(prefix="metaflip-checkpoints-") as tmp:
    root = Path(tmp)
    for shape in ("2x2", "2x2x5"):
        case = root / shape
        best = case / "best"
        case.mkdir()
        run(case, shape, "--best", best)
        good = best.read_text()
        for bad in malformed(good):
            best.write_text(bad)
            run(case, shape, "--best", best, expected=2)
            assert best.read_text() == bad
        rank, *rows = good.splitlines()
        prefixed = "".join("R " + row + "\r\n" for row in rows)
        for text in (prefixed, rank + "\r\n" + prefixed, good.rstrip("\n")):
            best.write_text(text)
            run(case, shape, "--best", best)
        best.write_text(good)
        run(case, shape, "--best", best, "--naive")
        assert best.read_text() == good

    case = root / "isolated"
    best = case / "checkpoints/gf2/3x3x3/best.txt"
    sidecar = best.with_name("best.txt.provenance")
    run(case, "3x3", "--run-tag", "strong")
    winner = best.read_bytes(), sidecar.read_bytes()
    assert winner[0].startswith(b"23\n")
    banks = case / "banks/gf2/3x3x3"
    before = {path: path.read_bytes() for path in banks.rglob("*.txt")}
    assert before
    output = run(case, "3x3", "--run-tag", "naive", "--naive")
    assert "near_loaded=0 " in output and "best_rank=27 " in output, output
    assert before == {path: path.read_bytes() for path in banks.rglob("*.txt")}
    assert (best.read_bytes(), sidecar.read_bytes()) == winner

    alias = root / "alias"
    alias.symlink_to(best.parent, target_is_directory=True)
    for name in ("best.txt", "best.txt.lock", "best.txt.provenance"):
        run(case, "3x3", "--status", alias / name, expected=2)
    assert (best.read_bytes(), sidecar.read_bytes()) == winner
    blocked = root / "blocked"
    blocked.write_text("occupied")
    run(case, "3x3", "--near-dir", blocked, expected=2)
    for name in ("near1_00.txt", "near1_manifest.txt"):
        bank = root / name
        (bank / "near1" / name).mkdir(parents=True)
        run(case, "3x3", "--near-dir", bank, expected=2)

    # Hold the same lock a competing shard holds. Install a better winner after
    # the worker started but before it can publish its stale schoolbook result.
    race = root / "race"
    race.mkdir()
    stale = race / "best"
    status = race / "live"
    seed = race / "schoolbook"
    seed.write_text("27\n" + "".join(
        f"{1 << (i*3+j)} {1 << (j*3+k)} {1 << (i*3+k)}\n"
        for i in range(3) for j in range(3) for k in range(3)))
    with (race / "best.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        process = subprocess.Popen(command(race, "3x3", "--best", stale, "--status", status,
                                           "--seed", seed, "--run-tag", "weak"),
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=ENV)
        deadline = time.monotonic() + 10
        while not status.exists() and process.poll() is None and time.monotonic() < deadline:
            time.sleep(0.01)
        assert status.exists() and process.poll() is None and not stale.exists()
        try:
            process.wait(timeout=0.2)
        except subprocess.TimeoutExpired:
            pass
        else:
            raise AssertionError("writer did not wait for the checkpoint lock")
        stale.write_bytes(winner[0])
        (race / "best.provenance").write_bytes(winner[1])
    output, _ = process.communicate(timeout=15)
    assert process.returncode == 0, output
    assert (stale.read_bytes(), (race / "best.provenance").read_bytes()) == winner

print("PASS checkpoint validation, naive isolation, writer exclusion and bank failures")

#!/usr/bin/env python3
"""Exercise serial declaration reuse in a private, initially empty store."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile


def check(binary):
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        path = root / "check.sat"
        library = root / "fixture.sat"
        env = dict(os.environ, SATORI_CACHE_DIR=folder, SATORI_IN_SUBBUILD="1", SATORI_NO_CACHE="0")

        def run(source, expected, *flags, ok=True):
            path.write_text(source)
            result = subprocess.run([binary, "check", "--incremental", *flags, str(path)],
                                    env=env, text=True, capture_output=True, timeout=30)
            log = result.stdout + result.stderr
            assert result.returncode == (0 if ok else 1), log
            if expected is None:
                assert "⋯ incremental" not in log, log
            else:
                assert f"⋯ incremental {expected[0]} reused, {expected[1]} checked" in log, log
            return log

        library.write_text("+ imported (P : Prop) (h : P) : P := h\n")
        source = """import fixture
+ first (P : Prop) (h : P) : P := imported P h

+ middle (P : Prop) (h : P) : P
  exact first P h
+ last (P : Prop) (h : P) : P := middle P h
#axioms last
"""
        run(source, (0, 3))
        run(source, (3, 0))
        edit = source.replace("exact first P h", "assumption")
        run(edit, (2, 1))
        run(edit, (3, 0))
        bad = edit.replace("assumption", "exact unknown")
        assert "unknown" in run(bad, (1, 1), ok=False)
        run(edit, (3, 0))
        run(edit, None, "--audit")
        run(edit, None, "--no-cache")
        # A changed import invalidates local declarations even with identical text.
        library.write_text("+ imported (P : Prop) (h : P) : P := by assumption\n")
        run(edit, (0, 3))
        run(edit, (3, 0))
        # The statement remains unchanged, but its dependencies now include sorry.
        admitted = edit.replace("assumption", "sorry")
        assert "sorry" in run(admitted, (1, 2))
        assert "sorry" in run(admitted, (1, 2))
        run(edit, (1, 2))
        # A damaged cache is disposable. A hit must never suppress a bad proof.
        cache, = (root / "mod").glob("file-*.satc")
        cache.write_text("D1\tbroken\tentry\n")
        run(edit, (0, 3))
        assert "unknown" in run(bad, (1, 1), ok=False)
        print("Checked cold, warm, body, dependency, trust, corruption and bypass cases")


if __name__ == "__main__":
    check(sys.argv[1])

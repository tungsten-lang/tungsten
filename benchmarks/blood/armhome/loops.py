"""Count the instructions on cycles in each timed arm of the arithmetic driver."""
import csv
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "armreuse"))
from regions import Image

# Each arm of big_ops in match.w calls clock before and after its loop.
# Cold blocks may be laid out beyond the second clock in the executable.
ARMS = "read add sub mul square div rem xor shl pow5 parse format".split()


def successors(ins):
    pc, _, op, arg = ins
    if op in ("ret", "udf", "brk"):
        return
    if op == "br":
        raise ValueError(f"unresolved indirect branch at {pc:x}")
    if op != "b":
        yield pc + 4
    if op == "b" or op.startswith(("b.", "cb", "tb")):
        dest = re.search(r"\+0x([0-9a-f]+)$", arg)
        if not dest:
            raise ValueError(f"unresolved jump at {pc:x}: {op} {arg}")
        yield int(dest[1], 16)


def reachable(graph, start):
    todo, seen = [start], set()
    while todo:
        pc = todo.pop()
        if pc not in seen and pc in graph:
            seen.add(pc)
            todo.extend(graph[pc])
    return seen


def timed_cycles(code, start, end):
    graph, reverse = {}, {}
    todo = [start + 4]
    while todo:
        pc = todo.pop()
        if pc == end or pc in graph:
            continue
        ins = code[pc]
        assert ins[3] != "___w_clock", "unexpected clock in timed arm"
        graph[pc] = list(successors(ins))
        for nxt in graph[pc]:
            reverse.setdefault(nxt, []).append(pc)
            todo.append(nxt)
    assert end in reverse, "end clock unreachable"
    # Every cycle has an edge to an equal or lower PC. Include precisely
    # the nodes on a path from its destination back to its source.
    cyclic = set()
    for pc, edges in graph.items():
        for nxt in edges:
            if nxt <= pc and nxt != end:
                cyclic.update(reachable(graph, nxt) & reachable(reverse, pc))
    assert cyclic, "expected a loop"
    return [code[pc] for pc in sorted(cyclic)]


out = csv.writer(sys.stdout, lineterminator="\n")
out.writerow("build,arm,words,moves,stack,calls".split(","))
for arg in sys.argv[1:]:
    name, exe = arg.split("=", 1)
    image = Image(Path(exe))
    items = image.instructions(image.names["_w:big_ops"])
    assert all(row[0] == i * 4 for i, row in enumerate(items)), "incomplete disassembly"
    code = {row[0]: row for row in items}
    clocks = [pc for pc, _, op, target in items if op == "bl" and target == "___w_clock"]
    assert len(clocks) == 2 * len(ARMS)
    for arm, start, end in zip(ARMS, clocks[::2], clocks[1::2]):
        loop = timed_cycles(code, start, end)
        moves = sum(op == "mov" for _, _, op, _ in loop)
        stack = sum(bool(re.search(r"\[(sp|x29)\b", arg)) for _, _, _, arg in loop)
        calls = sum(op in ("bl", "blr") for _, _, op, _ in loop)
        out.writerow([name, arm, len(loop), moves, stack, calls])

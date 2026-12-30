"""Print and verify the relevant AArch64 words from the measured executables."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "armreuse"))
from inspect_code import Image
from regions import nonpadding, normalized

previous, current = (Path(p) for p in sys.argv[1:])


def window(rows, index, length):
    print("\n```asm")
    for pos, word, op, args in rows[index:index + length]:
        print(f"+{pos:04x}  {word}  {op:<6} {args}".rstrip())
    print("```\n")


def body(image, label):
    return image.instructions(image.names[label])


print("""# Linked ARM64 instructions

These are offsets from the named symbol in the [measured binaries](binaries.csv).
The second column is the actual 32-bit instruction word. Branch targets
within a symbol are relative to its start.

## BigInt ownership after division

In `_w:big_ops`, the previous Cinder code tested the same high bits
twice. The equality on the first edge proves the second test on that
SSA word. The new code shifts and compares against −5 in three
instructions including the branch. The pointer and ownership checks
remain. Clang already has the signed tag in a register.
""")
images = [Image(str(previous / "w")), Image(str(current / "w")), Image(str(current / "llvm"))]
names = ["Previous Cinder", "Cinder", "Clang"]
for i, image in enumerate(images):
    rows = body(image, "_w:big_ops")
    at = max(j for j, row in enumerate(rows) if row[2:] == ("bl", "___w_bigint_div_src"))
    if i == 1:
        assert [r[2] for r in rows[at + 2:at + 5]] == ["asr", "cmn", "b.ne"]
        assert "#48" in rows[at + 2][3] and "#0x5" in rows[at + 3][3]
    print("### " + names[i])
    window(rows, at, 10 if not i else 7)

print("""## Recurrence with an alternating XOR

For an even starting index, two successive iterations always apply
the XOR to the second result. Both calls are still executed in order.
The Cinder pair loop in `_w:measure` tests whether a second iteration
exists, leaving the original scalar loop to cover an odd tail.
Clang hoists the mask and rounds the bound once. Its pair loop has
fewer instructions, including fewer transfers through x0.
""")
for i, path in enumerate([previous / "flow/cinder", current / "flow/cinder", current / "flow/clang"]):
    rows = body(Image(str(path)), "_w:measure")
    calls = [j for j, row in enumerate(rows) if row[2:] == ("bl", "_w:advance_call")]
    pairs = [j for j in calls if j + 1 in calls]
    assert len(pairs) == (0 if i == 0 else 1)
    print("### " + names[i])
    window(rows, calls[-1] if i == 0 else pairs[0] - (4 if i == 1 else 2), 9 if i != 1 else 11)

print("""## Reusing the normalized divisor prefix

The reciprocal in `__bdiv_mag_div_q_tri_cert` depends on the leading
two normalized words. Both must match. A changing divisor still runs
the full quotient algorithm. On a failed certificate the runtime
discards the trial result and falls back. Cinder reloads the expected
words from the stack while Clang keeps them in registers.
""")
for name, image in zip(names[1:], images[1:]):
    rows = body(image, "___wy_a773b129")
    at = next(j for j, row in enumerate(rows) if "#0x220" in row[3] and row[2] in ("add", "ldr"))
    print("### " + name)
    window(rows, at, 13 if name == "Cinder" else 8)

print("""## Short shift in `_w_bigint_shl_limb`

The new Cinder path pairs two source words, matching Clang on that load.
Clang also pairs the stores. Cinder still issues separate stores here.
The group kernel for multiples of eight words is selected separately.
""")
for i, image in enumerate(images):
    rows = body(image, "_w_bigint_shl_limb")
    loads = [j for j, row in enumerate(rows) if row[2] == "ldp" and "[x" in row[3]]
    assert bool(loads) == bool(i)
    if i == 1:
        assert any(op == "tst" and "#0x7" in args for _, _, op, args in rows)
    print("### " + names[i])
    window(rows, loads[0] if loads else 0x104 // 4, 10)

print("""## Nearly equal operands

Both backends use the 40-instruction `__bigint_div_equal_raw` helper for
the one-word estimate. The first 39 machine words agree. The final jump
to the exact fallback has the same target name at different distances.
Here are the estimate and the last four instructions. In particular, the
short quotient reciprocal change does not affect this path.
""")
equal = [nonpadding(body(img, "___wy_fbece532")) for img in images[1:]]
assert len(equal[0]) == len(equal[1]) == 40
assert normalized(equal[0]) == normalized(equal[1])
assert equal[0][:-1] == equal[1][:-1]
for label, rows in zip(names[1:], equal):
    print("### " + label)
    window(rows, 5, 10)
    window(rows, 36, 4)

print("""## Clang dispatch placement

The fast path of `w_method_call_pic_1_any` has the same instructions
through the indirect branch to the cached method. The last jump takes
the slow path. The linker changes where these instructions sit in
relation to their caller. See the [placement control](dispatch-layout.csv).
""")
fast = []
for label, folder in [("Previous Clang", previous), ("Clang", current)]:
    image = Image(str(folder / "flow/clang"))
    name = "_w_method_call_pic_1_any"
    address = image.names[name]
    caller = image.names["_w:receiver_loop"]
    rows = nonpadding(body(image, name))
    print(f"### {label}\n\nHelper at `{address:#x}`, caller at `{caller:#x}`.")
    fast.append(rows[:-1])
    window(rows, len(rows) - 9, 9)
assert fast[0] == fast[1]

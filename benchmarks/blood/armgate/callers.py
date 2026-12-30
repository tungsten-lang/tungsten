"""Follow the hot entry points to their first instruction in both Mach-O builds."""
import csv
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "armreuse"))
from regions import Image, digest, nonpadding, summary


def body(image, name):
    return nonpadding(image.instructions(image.names[name]))


def worker(image, name):
    # Cinder inlines some of the wrappers Clang keeps as tail branches.
    code = body(image, name)
    if code[0][2] == "b" and code[0][3] in image.names:
        return code[0][3]
    return name


out = csv.writer(sys.stdout, lineterminator="\n")
out.writerow("release backend entry body instructions mov stack_accesses calls conditional_branches carry umulh pairs ldp_q stp_q text_sha256".split())
for release, folder in zip(("armkeep", "current"), sys.argv[1:], strict=True):
    for backend, executable in (("cinder", "w"), ("clang", "llvm")):
        image = Image(Path(folder) / executable)
        for entry in ("_w:big_ops", "___w_bigint_xor_src", "_w_bigint_alloc_hot4_raw",
                      "_w_bigint_alloc_hot16_raw", "_w:BigInt#%__ovl_BigInt",
                      "_w_rt_bigint_mod_word", "___wy_9a44d6b0"):
            symbol = worker(image, entry)
            code = body(image, symbol)
            vector_pairs = [sum(op == mnemonic and arg.startswith("q") for _, _, op, arg in code)
                            for mnemonic in ("ldp", "stp")]
            out.writerow([release, backend, entry, symbol, *summary(code), *vector_pairs, digest(code)])

#!/usr/bin/env python3
"""Regenerate compact binary runtime tables in data/ from C table definitions."""
import os
import re
import struct

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RT = os.path.join(ROOT, "runtime")
DATA = os.path.join(ROOT, "data")


def strip_comments(src: str) -> str:
    src = re.sub(r"/\*.*?\*/", "", src, flags=re.S)
    src = re.sub(r"//[^\n]*", "", src)
    return src


def extract_c_array(src: str, name: str) -> list[int]:
    m = re.search(rf"\b{re.escape(name)}\b[^=]*=\s*\{{", src)
    if not m:
        raise ValueError(f"Array {name} not found")
    pos = m.end()
    depth = 1
    end = pos
    n = len(src)
    while end < n and depth > 0:
        ch = src[end]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
        end += 1
    body = src[pos : end - 1]
    tokens = re.findall(r"-?(?:0x[0-9a-fA-F]+|\d+)[uUlL]*", body)
    return [int(tok.rstrip("uUlL"), 0) for tok in tokens]


def align8(b: bytearray) -> None:
    rem = len(b) & 7
    if rem:
        b.extend(b"\x00" * (8 - rem))


def build_ssmr() -> None:
    src = strip_comments(open(os.path.join(RT, "ssmr_witness.c")).read())
    vals = extract_c_array(src, "w_ssmr_witness")
    assert len(vals) == 262144
    out_path = os.path.join(DATA, "ssmr_witness.bin")
    raw = struct.pack(f"<{len(vals)}H", *vals)
    with open(out_path, "wb") as f:
        f.write(raw)
    print(f"ssmr_witness.bin: {len(raw)} bytes ({len(vals)} u16s) OK")


def build_lexchar() -> None:
    src = strip_comments(open(os.path.join(ROOT, "implementations", "c", "src", "w_lexchar_cache.inc")).read())
    blocks = extract_c_array(src, "w_lexchar_block_data")
    index = extract_c_array(src, "w_lexchar_block_index")
    assert len(blocks) == 174 * 256 and len(index) == 4352
    out_path = os.path.join(DATA, "lexchar_tables.bin")
    with open(out_path, "wb") as f:
        f.write(struct.pack(f"<{len(blocks)}Q", *blocks))
        f.write(struct.pack(f"<{len(index)}H", *index))
    print(f"lexchar_tables.bin: {os.path.getsize(out_path)} bytes OK")


def build_unicode() -> None:
    csrc = strip_comments(open(os.path.join(RT, "w_char_table.c")).read())
    usrc = strip_comments(open(os.path.join(RT, "unicode_tables.c")).read())
    specs = [
        ("w_char_block_data", csrc, "I", 173 * 256),
        ("w_char_block_index", csrc, "H", 4352),
        ("un_comp_keys", usrc, "Q", 961),
        ("un_comp_vals", usrc, "I", 961),
        ("un_nfd_keys", usrc, "I", 2081),
        ("un_nfd_idx", usrc, "I", 2081),
        ("un_nfd_pool", usrc, "I", 3450),
        ("un_nfkd_keys", usrc, "I", 5913),
        ("un_nfkd_idx", usrc, "I", 5913),
        ("un_nfkd_pool", usrc, "I", 9192),
        ("un_ccc_keys", usrc, "I", 934),
        ("un_ccc_vals", usrc, "B", 934),
        ("un_gcb_lo", usrc, "I", 1419),
        ("un_gcb_hi", usrc, "I", 1419),
        ("un_gcb_cls", usrc, "B", 1419),
        ("un_extpic_lo", usrc, "I", 517),
        ("un_extpic_hi", usrc, "I", 517),
        ("un_incb_lo", usrc, "I", 439),
        ("un_incb_hi", usrc, "I", 439),
        ("un_incb_val", usrc, "B", 439),
    ]
    header_words = [0] * 48
    header_words[0] = 0x57554E49
    header_words[1] = 1
    header_words[2] = len(specs)
    payload = bytearray(192)
    for idx, (name, src, fmt, expected_len) in enumerate(specs):
        align8(payload)
        vals = extract_c_array(src, name)
        assert len(vals) == expected_len
        header_words[4 + 2 * idx] = len(payload)
        header_words[4 + 2 * idx + 1] = len(vals)
        payload.extend(struct.pack(f"<{len(vals)}{fmt}", *vals))
    align8(payload)
    payload[0:192] = struct.pack("<48I", *header_words)
    out_path = os.path.join(DATA, "unicode_tables.bin")
    with open(out_path, "wb") as f:
        f.write(payload)
    print(f"unicode_tables.bin: {len(payload)} bytes OK")


if __name__ == "__main__":
    build_ssmr()
    build_lexchar()
    build_unicode()

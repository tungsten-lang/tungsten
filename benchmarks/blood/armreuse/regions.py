"""Compare the linked code for all paired cases. Run after inspect_code.py."""
import argparse
from collections import defaultdict
import csv
import hashlib
import json
import re
import statistics
from pathlib import Path

from inspect_code import Image

# Offsets from the symbols of this release. In the large dispatchers these
# identify individual operations, including paths too short for sampling.
numeric = {
    'read': (0x4b8, 0x43c), 'add': (0xbd8, 0xcd8), 'sub': (0x10c0, 0x10d0),
    'mul': (0x15a8, 0x8a0), 'square': (0x1780, 0x15b4), 'div': (0x28d0, 0x1bd8),
    'rem': (0x2db8, 0x2030), 'xor': (0x32a8, 0x2b88), 'shl': (0x34f0, 0x2ffc),
    'pow5': (0x3928, 0x328c), 'parse': (0x3d5c, 0x232c), 'format': (0x44a8, 0x2638)
}
scalar = {
    'lcg': (0x88, 0x9c), 'bits': (0x134, 0x1e0), 'idiv': (0x168, 0x234),
    'float': (0x21c, 0x13c), 'float_fma': (0x21c, 0x13c), 'float_method': (0x2c8, 0x308),
    'recursion': (0x340, 0x564), 'sieve': (0x4c8, 0x640), 'dot': (0x740, 0xd64),
    'scan': (0x9d8, 0x7f4), 'gather': (0xc30, 0xa84), 'update': (0xca8, 0xb18),
    'map': (0xd90, 0xf6c), 'bytes': (0x1418, 0x9ac), 'buffer': (0x15fc, 0x10f8),
    'render': (0x1774, 0x11b0), 'append': (0x17ac, 0x1a48), 'fib': (0x189c, 0x1538),
    'factorial': (0x2718, 0x167c), 'increment': (0x19e4, 0x1848), 'collatz': (0x390, 0x49c)
}
flow = {
    'call': (0xe0, 0x188), 'closed': (0x120, 0x270), 'inline': (0x98, 0x11c),
    'table': (0x1a4, 0x598), 'select': (0x200, 0x5f0), 'dense': (0x2ac, 0x648),
    'sparse': (0x310, 0x69c)
}
fixed = {
    'idiv': '_w_try_iterate_indexed_mod', 'lcg': '_w_iterate_affine_i64',
    'bytes': '_w_string_byte_sum', 'scan': '_w_array_range_bit_sum',
    'recursion': '_w:tree', 'append': '_w_strbuf_try_fill', 'increment': '_w_bit_shl',
    'fib': '_w_bigint_add_dest', 'inline': '_w_iterate_affine_i64',
    'callback': '_w:callback_loop [23d143c4]', 'capture': '_w:callback_loop [82df2c6b]',
    'alternating': '_w:receiver_loop', 'mono': '_w:receiver_loop',
    'shl': '___wy_bd073c7a', 'xor': '___wy_da61fd33',
}
backends = ('cinder', 'clang')


def focus(images, group, name):
    op = name.split('-')[0]
    if group in ('append', 'pairs', 'alternating'):
        width = int(name.split('-')[1])
        # The switch layouts and default arms differ. Use the branch
        # targets for the two binaries, including the packed 40-byte pair.
        sites, helpers = [], set()
        for image, order in zip(images, ([1, 40, 5, 6, 10, 23, 24], [23, 6, 40, 1, 10, 24, 5])):
            index = 0 if group == 'alternating' else order.index(width)
            code = image.instructions(image.names['_w:measure'])
            calls = [(off, arg) for off, _, ins, arg in code if ins == 'bl' and arg.startswith('_w_strbuf_try_fill')]
            assert len(calls) == (1 if group == 'alternating' else 7)
            address, helper = calls[index]
            helpers.add(helper)
            sites.append(address)
        assert len(helpers) == 1
        return '_w:measure', sites, helpers.pop()
    if group == 'flow':
        if name in flow:
            return '_w:measure', flow[name], fixed.get(name, '_w:measure')
        if name in ('callback', 'capture'):
            return '_w:measure', ((0xa8c, 0x2e8) if name == 'callback' else (0xac4, 0x41c)), fixed[name]
        return '_w:measure', ((0xb04, 0x80c) if name == 'mono' else (0xb44, 0x860)), fixed[name]
    if op in numeric:
        bits = int(name.split('-')[1])
        helper = fixed.get(op)
        if op == 'xor' and bits < 4096:
            helper = None
        if op == 'shl' and bits == 256:
            helper = '_w_bigint_shl_limb'
        return '_w:big_ops', numeric[op], helper
    if name in ('map', 'update', 'gather', 'dot', 'sieve', 'collatz'):
        return '_w:other', scalar[name], '_w:other'
    return '_w:other', scalar[name], fixed.get(name)


def summary(code):
    assert code and all(ins[0] == i * 4 for i, ins in enumerate(code)), 'incomplete disassembly'
    ops = [op for _, _, op, _ in code]
    mem = [op for _, _, op, arg in code if re.search(r'\[(sp|x29)\b', arg)]
    return [len(code), ops.count('mov'), len(mem),
            sum(op in ('bl', 'blr') for op in ops),
            sum(op.startswith(('b.', 'tb', 'cb')) for op in ops),
            sum(op.startswith(('adc', 'sbc')) for op in ops), ops.count('umulh'),
            sum(op in ('ldp', 'stp') for op in ops)]


def normalized(code):
    # Include the operands, even on instructions with the same mnemonic.
    return [f'{op} {args}' for _, _, op, args in code]


def digest(code):
    return hashlib.sha256(b''.join(bytes.fromhex(row[1])[::-1] for row in code)).hexdigest()


def nonpadding(code):
    end = len(code)
    while end and code[end-1][2] in ('nop', 'udf', 'brk'):
        end -= 1
    return code[:end]


def record(symbols, aliases, group, backend, image, label):
    key = (group, backend, label)
    if key not in symbols:
        start = image.names[label]
        body = nonpadding(image.instructions(start))
        symbols[key] = [aliases.get(label, label), hex(start), *summary(body), digest(body)]


def controls(images, group, labels, aliases, symbols, windows):
    for label in labels:
        if not all(label in img.names for img in images):
            continue
        for backend, image in zip(backends, images):
            record(symbols, aliases, group, backend, image, label)
            start = image.names[label]
            code = nonpadding(image.instructions(start))
            for target in (r'bl _w_bigint_loop_add', r'bl _w_strbuf_try_fill', r'bl _w_strbuf_clear',
                           r'bl _w_strbuf_size', r'madd ', r'udiv ', r'ldp .*\[x[0-9]+,'):
                for idx, (off, _, op, args) in enumerate(code):
                    if re.match(target, f'{op} {args}') and '[x29,' not in args:
                        windows[group, label, backend, off] = (start, code[max(0, idx-6):idx+7])
                        break
            windows[group, label, backend, 0] = (start, code[:13])
            # End of the raw quotient and the short-shift loads and stores.
            extra = {'___wy_fbece532': (0x50, 0x84),
                     '_w_bigint_shl_limb': (0x10c, 0x134) if backend == 'cinder' else (0xc4, 0xfc),
                     '_w:big_ops': (0xc0c,) if backend == 'cinder' else (0xd34,),
                     '_w:other': (0x2518, 0x380c) if backend == 'cinder' else (0x11b0,),
                     '___wy_f2a327e3': (0xc8, 0x104) if backend == 'cinder' else (0x70, 0x98),
                     '___wy_179409ff': (0x17c,) if backend == 'cinder' else (0x134,),
                     '_w_bit_shl': (0x1cc, 0x23c, 0x280) if backend == 'cinder' else (0x130, 0x184),
                     '_w:fresh': (0x5c, 0x15c) if backend == 'cinder' else (0x124, 0x134),
                     '_w:receiver_loop': (0xf4, 0x12c, 0x158) if backend == 'cinder' else (0xd0,),
                     '_w_method_call_pic_1_any': (0x48,) if backend == 'clang' else (),
                     '_w:measure': (0x1a4, 0x2ac, 0x310) if backend == 'cinder' else (0x598, 0x648, 0x69c)}
            if group == 'resident':
                extra = {'_w:measure': (0x80,) if backend == 'cinder' else (0x124,)}
            for off in extra.get(label, ()):
                i = off // 4
                assert code[i][0] == off
                windows[group, label, backend, off] = (start, code[i-7:i+9])


def compare(images, profiles, aliases, group, name, site, sites, helper, windows, symbols):
    # Prefer a shared hot kernel to unrelated functions at the top of two short stacks.
    counts = defaultdict(float)
    seen = set()
    samples = []
    for backend in backends:
        entries = profiles[(name, backend)]
        samples.append(entries[0]['total'] if entries else 0)
        # Earlier profiles only guide selection. Addresses, sample totals
        # and PC offsets always refer to the final image.
        for row in entries or profiles[name, backend, 'prior'] or profiles[name, backend, 'initial']:
            symbol = row['symbol']
            if symbol != site and all(symbol in image.names for image in images):
                if entries:
                    seen.add(symbol)
                counts[symbol] += int(row['self']) / int(row['total'])
    kernel = helper or (max(counts, key=lambda k: (k in seen, counts[k])) if counts else site)
    # The same one-word kernels process all lengths. The middle
    # multiplication range uses the same block routine on each size.
    if kernel == site and group == 'results':
        op, *sizes = name.split('-')
        if len(sizes) == 2 and sizes[1] == '63':
            kernel = {'mul': '___wy_eba19fab', 'div': '___wy_db43dd72',
                      'rem': '___wy_9a44d6b0'}[op]
        if name == 'mul-1536-1536':
            kernel = '___wy_de49eb29'
    evidence_source = 'final' if kernel in seen else ('pilot' if kernel in counts else 'static')
    if kernel == site and any(row['symbol'] == site for b in backends for row in profiles[name, b]):
        evidence_source = 'final'
    pcs, code, addresses = [], [], []
    for i, (backend, image) in enumerate(zip(backends, images)):
        start = image.names[kernel]
        body = nonpadding(image.instructions(start))
        addresses.append(hex(start))
        code.append(body)
        evidence = [int(row['offset'], 16) for row in profiles[(name, backend)]
                    if row['symbol'] == kernel and row['offset']]
        offset = evidence[0] if evidence else (sites[i] if kernel == site else 0)
        pcs.append(hex(offset))
        record(symbols, aliases, group, backend, image, site)
        record(symbols, aliases, group, backend, image, kernel)
        for label, sym, anchor in [('caller', site, sites[i]), ('kernel', kernel, offset)]:
            if label == 'kernel' and kernel == site and anchor == sites[i]:
                continue
            text = image.instructions(image.names[sym])
            idx = next(j for j, ins in enumerate(text) if ins[0] == anchor)
            after = 16 if label == 'caller' and group == 'results' else 7
            window = text[max(idx - 6, 0):idx + after]
            windows[group, sym, backend, anchor] = (image.names[sym], window)
    equal = digest(code[0]) == digest(code[1])
    return [*samples, site, *map(hex, sites), kernel, aliases.get(kernel, kernel), *addresses, *pcs,
            int(equal), int(normalized(code[0]) == normalized(code[1])), evidence_source]


def generate(root, dest, maps):
    # The runtime declares several of the ARM64 assembly entry points
    # under their local names. They have no public side map entry.
    aliases = {'___wy_05ae5a89': '__asm_bn_add_blocks', '___wy_dc68e6ff': '__asm_bn_sub_blocks',
               '___wy_bd073c7a': '__asm_bn_shl_groups', '___wy_3d75a6cf': '__asm_bn_mul8',
               '___wy_0a3324b7': '__asm_bn_mul4'}
    for path in maps:
        for entry in json.loads(path.read_text())['hashes'].values():
            aliases['_' + entry['symbol']] = entry['originals'][0]['method'] or entry['originals'][0]['symbol']
    profiles = defaultdict(list)
    for r in csv.DictReader((dest / 'profiles.csv').open()):
        profiles[r['case'], r['backend']].append(r)
    if (dest / 'profiles-before.csv').exists():
        for r in csv.DictReader((dest / 'profiles-before.csv').open()):
            profiles[r['case'], r['backend'], 'prior'].append(r)
    if (dest / 'profiles-initial.csv').exists():
        for r in csv.DictReader((dest / 'profiles-initial.csv').open()):
            profiles[r['case'], r['backend'], 'initial'].append(r)
    symbols, windows = {}, {}
    with (dest / 'regions.csv').open('w') as out:
        writer = csv.writer(out, lineterminator='\n')
        writer.writerow('suite case gap_percent slower_rounds paired_rounds cinder_samples clang_samples caller cinder_site clang_site kernel source cinder_address clang_address cinder_pc clang_pc same_words same_assembly evidence'.split())
        for group in ('results', 'flow', 'append', 'pairs', 'alternating'):
            files = ('w', 'llvm') if group == 'results' else ('cinder', 'clang')
            images = [Image((root if group == 'results' else root/group) / file) for file in files]
            times = defaultdict(list)
            for row in csv.DictReader((dest / (group + '.csv')).open()):
                x, y = (int(row[f + '_ns']) for f in files)
                if y:
                    times[row['case']].append(100.0 * (x - y) / y)
            for name, deltas in sorted(times.items()):
                site, sites, helper = focus(images, group, name)
                data = compare(images, profiles, aliases, group, name, site, sites, helper, windows, symbols)
                writer.writerow([group, name, statistics.median(deltas),
                                 sum(x > 0 for x in deltas), len(deltas), *data])
            if group == 'results':
                labels = ['_w:BigInt#' + op + '__ovl_BigInt' for op in '/*+-%']
                labels += ['_w:big_ops', '___wy_f2a327e3', '_w_bigint_shl_limb', '_w_rt_bigint_mul_split_small', '_w_bigint_loop_add',
                           '___wy_fbece532', '_w_bit_shl', '_w_string_to_i_direct', '___wy_3d75a6cf',
                           '___wy_0a3324b7', '___wy_de49eb29', '___wy_8401b8f3', '___wy_da61fd33',
                           '___wy_bd073c7a', '___wy_dc68e6ff', '___wy_05ae5a89', '___wy_8e04497a',
                           '___wy_ef084c8f', '___wy_179409ff', '___wy_3e8fd387', '___wy_d4c28ece',
                           '___wy_4809271a', '___wy_7773edaf', '___wy_356ecde0', '___wy_cc136c2e',
                           '___wy_d3a987d4', '___wy_1570c325', '___wy_eba19fab', '_w_rt_bigint_from_dec_digits',
                           '_w:__bigint_times_general_raw', '_w_bigint_release_extern',
                           '_w_decimal_byte_i64', '_w_decimal_width_i64', '_w:other']
                controls(images, group, labels, aliases, symbols, windows)
            if group == 'flow':
                controls(images, group, ['_w:advance_call', '_w:receiver_loop', '_w_method_call_pic_1_any'], aliases, symbols, windows)
        for group in ('flow-4', 'flow-25', 'increment', 'resident'):
            paths = [root / group / b for b in backends]
            labels = ['_w:measure']
            if group == 'increment':
                paths = [root / ('inc-' + b) for b in backends]
                labels = ['_w:fresh', '_w:borrowed', '_w_bigint_loop_add', '_w_bit_shl',
                          '_w_bigint_add_small_mut', '_w_bigint_add_mut']
            if group == 'resident':
                paths = [root.parent / 'resident-release' / 'after' / b / 'measure' for b in backends]
                labels.extend(['_w_strbuf_try_fill', '_w_strbuf_clear', '_w_strbuf_size'])
            if all(path.is_file() for path in paths):
                controls([Image(p) for p in paths], group, labels, aliases, symbols, windows)
    with (dest / 'symbols.csv').open('w') as out:
        writer = csv.writer(out, lineterminator='\n')
        writer.writerow('suite backend symbol source address instructions mov stack_accesses calls conditional_branches carry umulh pairs text_sha256'.split())
        for key, data in sorted(symbols.items()):
            writer.writerow([*key, *data])
    with (dest / 'instructions.txt').open('w') as out:
        for (group, sym, backend, anchor), (start, window) in sorted(windows.items()):
            out.write(f'\n{group} {backend} {sym} +{anchor:#x}\n')
            for off, word, op, args in window:
                mark = '>' if anchor == off else ' '
                out.write(f'{mark} {start+off:x}  {word}  {op:9} {args}'.rstrip() + '\n')


def gap_index(dest):
    rows = list(csv.DictReader((dest / 'regions.csv').open()))
    assert len(rows) == len({r['case'] for r in rows}) == 146
    gaps = [row for row in rows if float(row['gap_percent']) > 0]
    same = sum(int(r['same_words']) for r in gaps)
    with (dest / 'GAPS.md').open('w') as out:
        out.write(f"""# Every positive Cinder gap

[Analysis](ASSEMBLY.md) · [Linked words and disassembly](instructions.txt) · [Hashes and counts](symbols.csv) · [All cases](regions.csv) · [Stack samples](profiles.csv)

Of {len(rows)} main pairs, {len(gaps)} have a positive median Cinder overhead relative to Clang.
In {same} of those cases the entire selected function has the same machine words.
The table includes sub-percent differences. The win count for Clang is the number
of strictly slower Cinder measurements over rounds with positive Clang times.
A split count offers little evidence that one implementation is consistently faster.
[Additional control comparisons](MEASUREMENTS.md#control-comparisons) cover
the repeat runs, other switch spacings, increment batches and reused buffers.

The two site columns are offsets within the caller, in hexadecimal. Use them
with the suite and backend in [the disassembly](instructions.txt). The word
comparison covers the selected function in full after trimming trailing padding.
Evidence states whether that function appeared in the final profiles, only in a
pilot, or was chosen by static analysis.
For a side with no samples we also use [earlier profiles](profiles-before.csv)
and [the first pilot](profiles-initial.csv) to guide selection, then inspect the final linked code. For short runs without
profiles the function comes from the static call path.
For each side the sample count includes all sampled main-thread frames after
subtracting child weights. An exact code match still allows different layout,
different paths through a function and different callers.

| Case | Cinder overhead | Clang wins | Samples C / Clang | Cinder site | Clang site | Compared function | Same words | Evidence |
|---|---:|---:|---:|---|---|---|---|---|
""")
        for row in sorted(gaps, key=lambda r: -float(r['gap_percent'])):
            family = row['case'].split('-')[0]
            if family in ('add', 'sub', 'shl', 'xor', 'fib', 'factorial'):
                topic = 'limbs'
            elif family in ('div', 'rem'):
                topic = 'division'
            elif family in ('mul', 'square', 'pow5'):
                topic = 'products'
            elif family in ('parse', 'format', 'render'):
                topic = 'decimal'
            elif row['suite'] == 'flow':
                topic = 'calls' if family not in ('inline', 'callback') else 'short-runs'
            elif family in ('append', 'alternating', 'pair'):
                topic = 'literals'
            else:
                topic = 'short-runs' if family in ('idiv', 'lcg', 'read') else 'other-loops'
            delta = float(row['gap_percent'])
            gap = f'{delta:.2f}%' if delta >= 0.01 else '<0.01%'
            words = 'yes' if int(row['same_words']) else 'no'
            out.write(f"| [{row['case']}](ASSEMBLY.md#{topic}) | {gap} | {row['slower_rounds']}/{row['paired_rounds']} "
                      f"| {row['cinder_samples']} / {row['clang_samples']} | {row['cinder_site']} | {row['clang_site']} "
                      f"| `{row['source']}` | {words} | {row['evidence']} |\n")


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('release', type=Path)
    parser.add_argument('directory', type=Path)
    parser.add_argument('sidemaps', type=Path, nargs='*')
    opts = parser.parse_args()
    generate(opts.release, opts.directory, opts.sidemaps)
    gap_index(opts.directory)

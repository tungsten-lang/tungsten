"""Read linked ARM64 text, Cinder maps, Mach-O symbols and optional macOS sample reports."""
import argparse
import bisect
import collections
import csv
import functools
import os
from pathlib import Path
import re
import subprocess

here = Path(__file__).parent
objdump = os.environ.get('X', 'llvm-objdump')
nm = Path(objdump).with_name('llvm-nm')


class Image:
    def __init__(self, path):
        self.path = path
        self.symbols = {}
        if Path(str(path) + '.map').is_file():
            for row in Path(str(path) + '.map').read_text().splitlines():
                start, size, name = row.split(None, 2)
                self.symbols[int(start, 16)] = (name, int(size, 16))
        else:
            rows = subprocess.check_output([nm, '-n', path], text=True).splitlines()
            text = [(int(row[:16], 16), row[19:]) for row in rows if re.match(r'[\da-f]{16} [tT] ', row)]
            for (a, label), (b, _) in zip(text, text[1:]):
                if b > a:
                    self.symbols[a] = (label, b - a)
        self.starts = sorted(self.symbols)
        self.names = {name: start for start, (name, size) in self.symbols.items()}

    def containing(self, pc):
        index = bisect.bisect_right(self.starts, pc) - 1
        if index >= 0:
            start = self.starts[index]
            if pc < start + self.symbols[start][1]:
                return start

    @functools.lru_cache(None)
    def instructions(self, start):
        name, size = self.symbols[start]
        cmd = [objdump, '-d', f'--start-address={start}', f'--stop-address={start + size}', self.path]
        result = []
        for row in subprocess.check_output(cmd, text=True).splitlines():
            match = re.match(r'([0-9a-f]+): ([\da-f]{8})\s+(\S+)\s*(.*)$', row)
            if not match:
                continue
            address, word, op, operands = match.groups()
            operands = operands.split(' ;')[0].split(' <')[0].strip()
            target = re.search(r'0x[\da-f]{8,}', operands)
            if target and (op.startswith(('b', 'cb', 'tb')) or op == 'adr'):
                pc = int(target.group(), 16)
                if pc in self.symbols:
                    operands = operands.replace(target.group(), self.symbols[pc][0])
                elif start <= pc < start + size:
                    operands = operands.replace(target.group(), f'+0x{pc-start:x}')
            result.append((int(address, 16) - start, word, op, operands))
        return result


def profile(path, image):
    # The first PC of an aggregated frame is a representative point only.
    # Subtract child counts so an expensive callee doesn't also count as its caller.
    text = path.read_text(errors='replace')
    base = re.search(r'Load Address:\s*0x(\w+)', text)
    if not base or 'Call graph:' not in text:
        return []
    slide = int(base[1], 16) - 0x100000000
    stack, frames = [], []
    for line in text.split('Call graph:')[1].split('\n\n')[0].splitlines():
        m = re.match(r'^(\D+)(\d+) (.*)', line)
        if not m:
            continue
        if 'Thread_' in m[3] and 'main-thread' not in m[3]:
            break
        level = len(m[1])
        while stack and stack[-1][0] >= level:
            stack.pop()
        if stack:
            stack[-1][1] -= int(m[2])
        frame = [level, int(m[2]), m[3]]
        stack.append(frame)
        frames.append(frame)
    counts, pcs = collections.Counter(), collections.defaultdict(collections.Counter)
    for _, hits, desc in frames:
        if hits <= 0 or 'Thread_' in desc:
            continue
        addr = re.search(r'\[0x([\da-f]+)', desc)
        if not addr:
            continue
        pc = int(addr[1], 16) - slide
        start = image.containing(pc)
        name = image.symbols[start][0] if start else desc.split('  (in ')[0]
        counts[name] += hits
        if start:
            pcs[name][pc - start] += hits
    return [(name, hits, sum(counts.values()), pcs[name].most_common(1)[0][0] if pcs[name] else None)
            for name, hits in counts.most_common(5)]


def read_profiles(release, dirs, dest):
    with dest.open('w') as out:
        writer = csv.writer(out, lineterminator='\n')
        writer.writerow(['case', 'backend', 'symbol', 'self', 'total', 'offset'])
        for binary in ('w', 'llvm', 'flow/cinder', 'flow/clang'):
            img = Image(release / binary)
            backend = 'cinder' if img.path.name in ('w', 'cinder') else 'clang'
            suffix = '-' + img.path.name + '.txt'
            cases = collections.defaultdict(list)
            for folder in dirs:
                for path in folder.glob('*' + suffix):
                    cases[path.name[:-len(suffix)]].append(profile(path, img))
            for case, reports in sorted(cases.items()):
                for name, hits, total, offset in max(reports, key=lambda r: r[0][2] if r else 0):
                    writer.writerow([case, backend, name, hits, total, hex(offset) if offset is not None else ''])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('release', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('profiles', type=Path, nargs='+')
    opts = parser.parse_args()
    read_profiles(opts.release, opts.profiles, opts.output)

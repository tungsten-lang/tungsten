#!/usr/bin/env python3
"""Project a threshold network and generate or check its seed split tree."""

import argparse
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "competition"))
from check_output import parse_cnf


def require(ok):
    if not ok:
        raise ValueError("invalid threshold-network premise")


def project(nv, rows):
    it = iter(rows)
    n = -rows[0][0]-1
    require(2 <= n <= 126)

    def need(*args):
        require(next(it) == list(args))

    for x in range(1, n+1):
        need(-n-x, x)
        need(n+x, -x)
    first, aux = n+1, rows[2*n][1]
    end = aux
    require(3*n < end <= nv and (end-1) % n == 0)
    head = next(it)

    def counter(source):
        nonlocal aux, head
        # Each wire j in a block denotes at least j+1 true leaves.
        # Check the forward and reverse merge implications for every
        # pair of counts. Never merge two trees that share a leaf.
        sets = {source+i: {i} for i in range(n)}
        start = None
        while len(head) == 2 and head[0] < 0 and head[1] == aux:
            start = aux
            right = -head[0]
            b = len(sets[right])
            for j in range(1, b):
                need(-right-j, start+j)
            left, z = next(it)
            left = -left
            a = len(sets[left])
            require(z == start and sets[left].isdisjoint(sets[right]))
            for i in range(1, a):
                need(-left-i, start+i)
            for i in range(a):
                for j in range(b):
                    need(-left-i, -right-j, start+i+j+1)
            for i in range(a+1):
                for j in range(b+1):
                    if i+j < a+b:
                        terms = ([left+i] if i < a else []) + ([right+j] if j < b else [])
                        need(*terms, -start-i-j)
            sets[start] = sets[left] | sets[right]
            aux += a+b
            head = next(it)
        require(start is not None)
        return start, sets[start]

    network = None
    while first+n < end:
        layer = []
        for seed in range(1, n+1):
            z = first+n+seed-1
            if head[0] in (z, -aux):
                flag = head[0]
                inputs = []
                while len(head) == 2 and head[0] == flag:
                    inputs.append(-head[1])
                    head = next(it)
                if flag == z:
                    require(inputs.pop() == seed and head == inputs + [seed, -z])
                    threshold = 1
                    head = next(it)
                else:
                    inputs = [-x for x in inputs]
                    require(head == [-x for x in inputs] + [aux])
                    threshold = len(inputs)
                    head = next(it)
                sites = {x-first for x in inputs}
                require(len(sites) == len(inputs) and sites and min(sites) >= 0 and max(sites) < n)
                if flag != z:
                    require(head == [-z, aux, seed])
                    need(z, -aux)
                    need(z, -seed)
                    aux += 1
                    head = next(it)
            else:
                start, sites = counter(first)
                require(len(head) == 3 and head[0] == -z and head[2] == seed)
                threshold = head[1]-start+1
                require(1 <= threshold <= len(sites))
                need(z, -head[1])
                need(z, -seed)
                head = next(it)
            require(seed-1 not in sites)
            layer.append((threshold, sorted(sites)))
        require(network is None or network == layer)
        network = layer
        first += n
    start, sites = counter(1)
    require(len(sites) == n and len(head) == 1)
    cap = -head[0]-start
    head = next(it)
    start, sites = counter(first)
    require(len(sites) == n and len(head) == 1)
    target = head[0]-start+1
    require(next(it, None) is None and aux == nv+1 and 0 <= cap < target <= n)
    lines = [f"{n} {cap} {target}"]
    for threshold, group in network:
        lines.append(" ".join(map(str, (threshold, len(group), *group))))
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("write", "replay"))
    parser.add_argument("cnf", type=Path)
    parser.add_argument("proof", type=Path)
    parser.add_argument("engine", type=Path)
    args = parser.parse_args()
    data = project(*parse_cnf(args.cnf))
    subprocess.run([args.engine, args.action, args.proof], check=True, input=data, text=True)

"""Check equivalence of two sorting circuits by an order-preserving projection.

The certificate partitions the gates into word copies, multiplexers,
unsigned comparisons and scalar functions. Local truth tables establish
every operation directly on the original clauses. No sortedness theorem
is assumed for either circuit.
"""

from collections import defaultdict
from functools import lru_cache


def require(ok, msg):
    if not ok:
        raise ValueError(msg)


@lru_cache(maxsize=64)
def inputs(count):
    # A truth table with one bit for every possible input tuple.
    mask, values = 1, []
    for k in range(count):
        shift = 1 << k
        values = [x | (x << shift) for x in values] + [mask << shift]
        mask |= mask << shift
    return mask, values


def gate(rows, v, values, mask):
    allowed = [mask, mask]
    for row in rows[v]:
        others = 0
        for x in row:
            if abs(x) != v:
                others |= values[abs(x)] ^ (mask if x < 0 else 0)
        for bit in (0, 1):
            if (v if bit else -v) not in row:
                allowed[bit] &= others
    require(allowed[0] ^ allowed[1] == mask, f"not a function at gate {v}")
    return allowed[1]


def greater(a, b, mask):
    result = 0
    for x, y in zip(a, b):
        result = (x & ~y) | (result & (mask ^ x ^ y))
    return result


def sources(rows, v):
    return sorted({abs(x) for row in rows[v] for x in row if abs(x) != v})


def propose(rows, n, k, end):
    words = set(range(1, 1+n*k, k))
    ops = []
    v = n*k+1
    while v < end:
        args = sources(rows, v)
        ws = [x for x in args if x in words]
        if len(ws) == 1 and len(args) == 1:
            ops.append(["copy", *ws])
            words.add(v)
            v += k
        elif len(ws) == 2 and len(args) == 3:
            sel, = set(args)-set(ws)
            if gate(rows, v, {sel: 0, ws[0]: 1, ws[1]: 0}, 1) == 0:
                ws.reverse()
            ops.append(["mux", sel, *ws])
            words.add(v)
            v += k
        elif len(args) == 2 and all(x-k+1 in words for x in args):
            a, b = args
            if gate(rows, v, {a: 1, b: 0}, 1) == 0:
                a, b = b, a
            ops.append(["gt", a-k+1, b-k+1])
            v += k*(k+1)//2
        else:
            ops.append(["bit"])
            v += 1
    return ops


def check(nv, clauses, proof, replay):
    rows = defaultdict(list)
    for c in clauses:
        rows[max(map(abs, c))].append(c)
    require([nv] in rows[nv], "missing output assertion")
    n = len(rows[nv])-2
    k = len(rows[nv-n])-1
    end = nv-n-n*k
    require(3 <= n <= 8 and 3 <= k <= 8 and end > n*k, "invalid dimensions")
    if not replay:
        proof["operations"] = propose(rows, n, k, end)

    # Replace the distinct input values by their ranks. No operation
    # observes a word except by comparison or equality. Enumerating all
    # rank assignments includes all weak orders, including ties.
    width = (n-1).bit_length()
    mask, bits = inputs(n*width)
    words = {1+i*k: bits[i*width:(i+1)*width] for i in range(n)}
    scalars = {}
    v = 1+n*k
    for op, *args in proof["operations"]:
        require(v < end, "extra operation")
        if op == "bit":
            require(not args, "unexpected scalar arguments")
            scalars[v] = gate(rows, v, scalars, mask)
            v += 1
        elif op == "gt":
            a, b = args
            require(a != b and a in words and b in words, "bad comparator sources")
            local_mask, data = inputs(2*k)
            values = {x+i: data[j*k+i] for j, x in enumerate((a, b)) for i in range(k)}
            for z in range(v, v+k*(k+1)//2):
                values[z] = gate(rows, z, values, local_mask)
            require(values[z] == greater(data[:k], data[k:], local_mask), "invalid comparator")
            scalars[z] = greater(words[a], words[b], mask)
            v = z+1
        elif op == "copy":
            a, = args
            for i in range(k):
                require(gate(rows, v+i, {a+i: 2}, 3) == 2, "invalid copy")
            words[v] = words[a]
            v += k
        elif op == "mux":
            s, a, b = args
            require(a != b and s in scalars, "bad mux sources")
            for i in range(k):
                values = {s: 0xf0, a+i: 0xcc, b+i: 0xaa}
                require(gate(rows, v+i, values, 255) == 0xac, "invalid mux")
            select = scalars[s]
            words[v] = [(x & ~select) | (y & select) for x, y in zip(words[a], words[b])]
            v += k
        else:
            raise ValueError("unknown operation")
    require(v == end, "wrong miter offset")
    original = {frozenset(c) for c in clauses}

    def need(*row):
        require(frozenset(row) in original, "missing miter premise")

    need(-nv, *range(nv-n, nv))
    for i in range(n):
        start = end+i*k
        a, b = sources(rows, start)
        require(words[a] == words[b], "word outputs can differ")
        need(-nv+n-i, *range(start, start+k))
        for j in range(k):
            need(a+j, b+j, -start-j)
            need(-a-j, -b-j, -start-j)
    return f"agreement for all orders of {n} {k}-bit words"

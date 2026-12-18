"""Check a restricted QF_BV encoding of bounded binary32 dot products.

Only expressions present in the input graph can be instantiated. A failed
lookup or a missing asserted constraint declines the proposed interpretation.
The real-valued error bound used after recognition is given in README.md.
"""

import itertools
import re
from collections import defaultdict
from fractions import Fraction as F
from pathlib import Path


# Read the straight-line declarations directly from the companion.
def checked(b, key=None):
    if not b:
        raise ValueError(key)


def indexed(op, *xs):
    if op in ("=", "or", "and", "bvcomp", "bvadd", "bvand", "bvor", "bvmul"):
        xs = tuple(sorted(xs))
    return (op,) + xs


defs = {}
index = {}
width = {}
asserts = []
top = set()
constraints = defaultdict(list)


def load(path):
    global top
    source = Path(path).read_text()
    # Ignore quoted metadata including the expected result. Reject other scripts
    # rather than inferring a formula from a fragment of an incremental trace.
    source = re.sub(r"\(set-info :[\w-]+ (?:\|[^|]*\||[^()|\n]+)\)", "", source)
    for line in source.splitlines():
        if line.startswith("(declare-fun"):
            symbol, n = re.fullmatch(
                r"\(declare-fun (fp\.[if]\d+) \(\) \(_ BitVec (\d+)\)\)", line
            ).groups()
            checked(symbol not in width)
            width[symbol] = int(n)
        if line.startswith("(assert"):
            asserts.append(re.fullmatch(r"\(assert def_(\d+)\)", line)[1])
            continue
        if not line.startswith("(define-fun"):
            checked(
                not line.strip()
                or line in ("(set-logic QF_BV)", "(check-sat)", "(exit)")
                or line.startswith("(declare-fun "),
                line,
            )
            continue
        i, w, body = re.fullmatch(
            r"\(define-fun def_(\d+) \(\) (?:\(_ BitVec (\d+)\)|Bool) (.*)\)", line
        ).groups()
        checked(i not in defs)
        body = re.sub(r"\(_ bv(\d+) (\d+)\)", r"#\1:\2", body.replace("def_", ""))
        body = re.sub(
            r"\(_ (extract|zero_extend|sign_extend) (\d+)(?: (\d+))?\)",
            lambda m: "_".join(v for v in m.groups() if v),
            body,
        )
        op, *args = re.fullmatch(r"\(([^()]+)\)", body)[1].split()
        checked(all(a in width or a.startswith("#") for a in args), body)
        defs[i] = op, *args
        key = indexed(op, *args)
        checked(key not in index, key)
        index[key] = i
        width[i] = int(w or "0")
    checked(len(asserts) == 1)
    top = set()
    work = asserts.copy()
    while work:
        x = work.pop()
        if defs[x][0] == "and":
            work.extend(defs[x][1:])
        else:
            top.add(x)

    for u in top:
        for term in defs[u][1:]:
            if term in defs and defs[term][0] == "=":
                for atom in defs[term][1:]:
                    if atom.startswith("fp.i"):
                        constraints[atom].append(u)


emitting = False


def g(op, *xs):
    if emitting:
        return emit(op, *xs)
    return index[indexed(op, *xs)]


def active(x):
    if emitting:
        acts.append(x)
        return
    checked(x in top, ("not asserted", x))


def C(x, n):
    return f"#{x % (1 << n)}:{n}"


def const(k, w):
    n, _ = map(int, k[1:].split(":"))
    checked(C(n, w) == k, k)
    return n


def b(i):
    return C(i, 1)


def aux(i, n):
    x = f"fp.i{i}"
    if emitting:
        width.setdefault(x, n)
    checked(width[x] == n, x)
    return x


def inv(x):
    return g("bvnot", x)


def nx(x):
    return g("not", x)


def both(x, y):
    return g("bvand", x, y)


def anybit(x, y):
    return g("bvor", x, y)


def eq(x, y):
    return g("=", x, y)


def bc(x, y):
    return g("bvcomp", x, y)


def zero(x, n):
    return bc(x, C(0, n))


def add(x, y):
    return g("bvadd", x, y)


def neg(x):
    return g("bvneg", x)


def cat(x, y):
    return g("concat", x, y)


def part(x, i, j):
    return g(f"extract_{i}_{j}", x)


def bit(x, i):
    return part(x, i, i)


def sx(x, n):
    return g(f"sign_extend_{n}", x)


def zx(x, n):
    return g(f"zero_extend_{n}", x)


def slt(x, y):
    return g("bvslt", x, y)


def ult(x, y):
    return g("bvult", x, y)


def bor(x, y):
    return g("or", x, y)


def land(x, y):
    return g("and", x, y)


def shl(x, y):
    return g("bvshl", x, y)


def shr(x, y):
    return g("bvlshr", x, y)


def ite(i, n, cond, a, d):
    x = aux(i, n)
    active(bor(nx(cond), eq(x, a)))
    active(bor(cond, eq(x, d)))
    return x


def unpack(x):
    return bit(x, 31), part(x, 30, 23), part(x, 22, 0)


def fields(e, m):
    all_ones = bc(e, C(255, 8))
    absent = zero(e, 8)
    raw = add(e, zx(absent, 7))
    exp = add(C(-127, 8), raw)
    hidden = both(inv(all_ones), inv(absent))
    return exp, cat(hidden, m), all_ones, raw


def leading(value, w):
    # Binary search for floor(log2(max(1,value))).
    n = 1 << (w - 1).bit_length()
    v = zx(value, n - w)
    shift = None
    p = n // 2
    while p:
        test = both(C(((1 << p) - 1) << p, n), v)
        off = both(C(p, n), sx(inv(zero(test, n)), n - 1))
        if p > 1:
            v = shr(v, off)
        shift = off if shift is None else anybit(shift, off)
        p //= 2
    return add(C(w - 1, n), neg(shift))


# Prove each conditional assignment by locating both asserted implications.
# Integers w and p are the significand and signed exponent widths.
def normalize(i, w, p, value, exp, adjust, nan, inf):
    count = leading(value, w)
    up = shl(value, part(count, w - 1, 0))
    exponent = add(sx(exp, p - 8), neg(part(count, p - 1, 0)))
    if adjust:
        exponent = add(C(adjust, p), exponent)
    gap = add(C(-126, p), neg(exponent))
    sub = slt(C(0, p), gap)
    actual = ite(i, p, sub, C(-127, p), exponent)
    narrow = zx(gap, w - p)
    limit = C(w - 1, w)
    down = ite(i + 1, w, ult(narrow, limit), narrow, limit)
    m = ite(i + 2, w, sub, shr(up, down), up)
    # Nearest rounding with ties to even.
    cut = w - 24
    more = anybit(inv(zero(part(m, cut - 2, 0), cut - 1)), bit(m, cut))
    inc = both(bit(m, cut - 1), more)
    rounded = add(zx(part(m, w - 1, cut), 1), zx(inc, 24))
    result_exp = add(actual, zx(bit(rounded, 24), p - 1))
    small = zero(part(rounded, 24, 23), 2)
    normal = cat(inv(small), part(rounded, 22, 0))
    overflow = land(nx(eq(normal, C(0, 24))), nx(slt(result_exp, C(128, p))))
    ov = ite(i + 3, 1, overflow, b(1), b(0))
    e = both(add(C(127, 8), part(result_exp, 7, 0)), inv(sx(small, 7)))
    infinity = anybit(inf, ov)
    special = anybit(nan, infinity)
    e = anybit(e, sx(special, 7))
    hi = both(part(rounded, 22, 1), sx(inv(special), 21))
    lo = anybit(nan, both(bit(rounded, 0), inv(infinity)))
    return e, cat(hi, lo)


# The input coefficient is (-1)^negative * m * 2^(k-24).
def multiply(i, x, m, k, negative):
    sign, e, a = unpack(x)
    ex, mant, ones, _ = fields(e, a)
    empty = zero(a, 23)
    nan = both(inv(empty), ones)
    inf = both(empty, ones)
    raw = g("bvmul", C(m, 48), zx(mant, 24))
    e, a = normalize(i, 48, 10, raw, ex, k, nan, inf)
    sign = both(inv(bc(sign, b(int(negative)))), inv(nan))
    return sign, e, a


# Align, add or subtract signed magnitudes, then normalize. The first
# adder has a constant +0 input. Later adders use the previous result.
def plus(i, left, right):
    if left:
        sign, e, m = unpack(left)
        a, u, ones, raw = fields(e, m)
    else:
        sign, a, u = b(0), C(-126, 8), C(0, 24)
    other, en, mn = right
    d, v, ones2, _ = fields(en, mn)
    lt = slt(a, d)
    diff = add(C(-127, 8), add(raw, neg(d))) if left else add(a, neg(d))
    ex = ite(i, 8, lt, d, a)
    delta = ite(i + 1, 8, lt, neg(diff), diff)
    big = ite(i + 2, 24, lt, v, u)
    small = ite(i + 3, 24, lt, u, v)
    gap = zx(delta, 16)
    limit = C(26, 24)
    shift = ite(i + 4, 24, ult(gap, limit), gap, limit)
    hi = zx(cat(big, C(0, 3)), 2)
    sticky = inv(zero(shl(small, add(limit, neg(shift))), 24))
    lo = zx(cat(shr(cat(small, C(0, 2)), zx(shift, 2)), sticky), 2)
    same = bc(sign, other)
    total = ite(i + 5, 29, eq(same, b(1)), add(hi, lo), add(hi, neg(lo)))
    negative = bit(total, 28)
    value = ite(i + 6, 29, eq(negative, b(0)), total, neg(total))
    polarity = ite(i + 7, 1, lt, other, sign)
    nan = both(ones2, inv(zero(mn, 23)))
    inf = both(ones2, zero(mn, 23))
    if left:
        an = both(ones, inv(zero(m, 23)))
        ai = both(ones, zero(m, 23))
        nan = anybit(anybit(an, nan), both(inv(same), both(ai, inf)))
        inf = anybit(ai, inf)
        infsign = both(anybit(other, ai), anybit(sign, inv(ai)))
    else:
        infsign = other
    inf = both(inf, inv(nan))
    sign = both(
        inv(nan),
        both(anybit(inf, inv(bc(polarity, negative))), anybit(infsign, inv(inf))),
    )
    e, a = normalize(i + 8, 29, 9, value, ex, 2, nan, inf)
    out = aux(i + 12, 32)
    # Retain the source encoding's explicit signed-zero constraints.
    # These strengthen the candidate only. The implication checker
    # must prove them from the original circuit like all other guards.
    if emitting:
        rhs_zero = zero(cat(en, mn), 31)
        if left:
            zeros = eq(both(zero(part(left, 30, 0), 31), rhs_zero), b(1))
            minus = land(eq(bit(left, 31), b(1)), eq(other, b(1)))
            active(bor(eq(out, C(0, 32)), nx(land(zeros, nx(minus)))))
            active(bor(eq(out, C(1 << 31, 32)), nx(land(zeros, minus))))
        else:
            active(bor(eq(out, C(0, 32)), nx(eq(rhs_zero, b(1)))))
    active(eq(cat(sign, cat(e, a)), out))
    return out


def upper(x, t):
    s = bit(x, 31)
    one = eq(s, b(1))
    cn = C(t, 32)
    less = ult(x, cn)
    if t >> 31:
        strict = land(one, bor(nx(one), nx(eq(one, less))))
    else:
        z = eq(s, b(0))
        strict = land(bor(nx(z), less), bor(one, z))
    active(bor(eq(x, cn), strict))


def lower(x, t):
    s = bit(x, 31)
    cn = C(t, 32)
    less = ult(cn, x)
    if t >> 31:
        one = eq(s, b(1))
        strict = bor(nx(one), nx(eq(one, less)))
    else:
        z = eq(s, b(0))
        strict = land(z, bor(nx(z), less))
    active(bor(eq(x, cn), strict))


def bounds(x):
    upper(x, 0x41200000)  # +10
    lower = C(0xC1200000, 32)
    neg = eq(bit(x, 31), b(1))
    active(bor(eq(x, lower), bor(nx(neg), nx(eq(neg, ult(lower, x))))))


def dependencies(x):
    work = [x]
    seen = set()
    while work:
        x = work.pop()
        if x in seen:
            continue
        seen.add(x)
        if x in defs:
            work.extend(defs[x][1:])
    return seen


def parameters(i):
    x = aux(i, 10)
    hit = []
    for j in constraints[x]:
        d = dependencies(j)
        products = [defs[a] for a in d if a in defs and defs[a][0] == "bvmul"]
        inputs = [a for a in d if a.startswith("fp.f")]
        if not products:
            continue
        (m,) = products
        (v,) = inputs
        offset = [
            const(a, 10)
            for a in d
            if a.startswith("#")
            and a.endswith(":10")
            and a not in (C(-126, 10), C(-127, 10), C(0, 10))
        ]
        if not offset:
            offset = [0]
        (k,) = offset
        m = const(m[1], 48)
        checked(2**23 <= m < 2**24 and (k == 0 or 1024 - 20 <= k < 1024))
        hit.append((v, m, k - 1024 if k else 0))
    (key,) = set(hit)
    return key


def row(start, n):
    offset = start + 4 * n
    left = None
    co = {}
    for j in range(n):
        i = start + 4 * (n - 1 - j)
        x, m, k = parameters(i)
        ways = []
        for negative in (False, True):
            try:
                v = multiply(i, x, m, k, negative)
                new = plus(offset + 13 * j, left, v)
            except (KeyError, ValueError) as e:
                err = e
                continue
            ways.append((new, negative))
        if not ways:
            print(start, i, x, m, k)
            raise err
        ((left, negative),) = ways
        checked(x not in co)
        co[x] = (-1 if negative else 1) * F(m, 1 << (24 - k))
    (rhs,) = [
        int(term[1:-3])
        for d in defs.values()
        if d[0] == "=" and left in d
        for term in d
        if term.startswith("#")
        and term.endswith(":32")
        and term not in ("#0:32", "#2147483648:32")
    ]
    if indexed("bvult", left, C(rhs, 32)) in index:
        upper(left, rhs)
    else:
        lower(left, rhs)
        co = {x: -v for x, v in co.items()}
        rhs ^= 1 << 31
    e = rhs >> 23 & 255
    checked(0 < e < 127)
    t = F((rhs & 0x7FFFFF) | 0x800000, 1 << (150 - e))
    return co, t if rhs >> 31 else -t


def rows():
    inputs = sorted(x for x in width if x.startswith("fp.f"))
    for x in inputs:
        bounds(x)
    checked(all(width[x] == 32 for x in inputs))
    n = len(inputs)
    checked(0 < n <= 7)
    r = len([k for k in width if k.startswith("fp.i")]) // (17 * n)
    for i in range(r):
        co, rhs = row(i * 17 * n + 1, n)
        yield [co[x] for x in inputs] + [rhs]


# A convex combination cancelling all variables is enough. Reject
# candidates unless the constant exceeds the full error allowance.
def dual(M):
    d = len(M[0])
    checked(d <= 8)
    for support in itertools.combinations(range(len(M)), d):
        system = [list(s) + [F(0)] for s in zip(*(M[i] for i in support))][:-1]
        system.append([F(1)] * (d + 1))
        for k in range(d):
            pivot = next((j for j in range(k, d) if system[j][k]), None)
            if pivot is None:
                break
            system[pivot], system[k] = system[k], system[pivot]
            col = system[k]
            system[k] = [a / col[k] for a in col]
            for j in range(d):
                if k != j:
                    a = system[j][k]
                    system[j] = [u - a * v for u, v in zip(system[j], system[k])]
        else:
            weights = [F(0)] * len(M)
            for i, r in zip(support, system):
                weights[i] = r[-1]
            if min(weights) < 0:
                continue
            coeff = [sum(a * v for a, v in zip(weights, col)) for col in zip(*M)]
            checked(sum(weights) == 1 and not any(coeff[:-1]))
            allowance = (d - 1) * (F(1, 2**20) + F(1, 2**16))
            if coeff[-1] > allowance:
                print(
                    "positive weights",
                    *[f"{i + 1}={w}" for i, w in enumerate(weights) if w],
                )
                print(
                    "bound",
                    coeff[-1],
                    float(coeff[-1]),
                    "error",
                    allowance,
                    float(allowance),
                )
                return
    raise ValueError("no contradiction")


def wt(x):
    return int(x.split(":")[1]) if x.startswith("#") else width[x]


def emit(op, *xs):
    key = indexed(op, *xs)
    if key in index:
        return index[key]
    if op in ("=", "and", "not", "or", "bvult", "bvslt"):
        w = 0
    elif op == "bvcomp":
        w = 1
    elif op == "concat":
        w = wt(xs[0]) + wt(xs[1])
    elif op.startswith("extract_"):
        a, b = map(int, op.split("_")[1:])
        w = a - b + 1
    elif "_extend_" in op:
        w = int(op.split("_")[-1]) + wt(xs[0])
    else:
        w = wt(xs[0])
    i = str(len(defs) + 1)
    index[key] = i
    defs[i] = (op, *xs)
    width[i] = w
    return i


acts = []


def fmt(x):
    if x.startswith("#"):
        a, n = x[1:].split(":")
        return f"(_ bv{a} {n})"
    if x in defs:
        return "def_" + x
    return x


def ordered(x):
    e, m = part(x, 30, 23), part(x, 22, 0)
    return nx(eq(both(inv(zero(m, 23)), bc(e, C(255, 8))), b(1)))


def synthesize(path, n, rows):
    global emitting
    checked(not defs and not width)
    emitting = True
    data = [f"fp.f{j + 1}" for j in range(n)]
    comparisons = []
    for x in data:
        width[x] = 32
        bounds(x)
        high, low = acts
        valid = ordered(x)
        comparisons.extend([high, valid, valid, low])
        acts.clear()
    for r, (params, (v, up)) in enumerate(rows):
        first = 1 + 17 * n * r
        terms = []
        for j, (col, m, k, sg) in enumerate(params):
            terms.append(multiply(first + 4 * j, data[n - 1 - col], m, k, sg))
        left = None
        for j, t in enumerate(reversed(terms)):
            left = plus(first + 4 * n + 13 * j, left, t)
        (upper if up else lower)(left, v)
        comparisons.extend([acts.pop(), ordered(left)])
    root = comparisons[0]
    for x in comparisons[1:]:
        root = land(root, x)
    for x in acts:
        root = land(x, root)
    with open(path, "w") as f:
        print("(set-logic QF_BV)", file=f)
        for x in width:
            if x.startswith("fp."):
                print(f"(declare-fun {x} () (_ BitVec {wt(x)}))", file=f)
        for i, (op, *xs) in defs.items():
            name = op
            if op.startswith("extract_"):
                name = "(_ " + op.replace("_", " ") + ")"
            if "_extend_" in op:
                name = "(_ " + op.replace("_extend_", "_extend ") + ")"
            sort = f"(_ BitVec {wt(i)})" if wt(i) else "Bool"
            print(
                f"(define-fun def_{i} () {sort} ({name} {' '.join(map(fmt, xs))}))",
                file=f,
            )
        print(f"(assert def_{root})\n(check-sat)\n(exit)", file=f)


if __name__ == "__main__":
    load("source.smt2")
    M = list(rows())
    for line in M:
        print(*[round(float(x), 5) for x in line])
    dual(M)

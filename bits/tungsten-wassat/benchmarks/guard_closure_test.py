#!/usr/bin/env python3
"""Check guarded equalities against all assignments of small generated circuits."""

from comparison_split_test import check_circuits


def circuit(rng, index):
    # The wires defined by implications count as free inputs here. Each bit
    # of the mask is one assignment, including every possible choice of
    # those wires. Intersect the truth tables of all asserted literals.
    inputs = rng.randint(7, 10)
    mask = (1 << (1 << inputs)) - 1
    values = [0] + [mask // ((1 << (1 << j)) + 1) for j in range(inputs)]
    rows = []
    allowed = mask

    def value(x):
        return values[x] if x > 0 else mask ^ values[-x]

    def literal():
        return rng.choice([-1, 1]) * rng.randrange(1, len(values))

    def conjunction(a, b):
        v = len(values)
        values.append(value(a) & value(b))
        rows.extend([[-a, -b, v], [-v, a], [-v, b]])
        return v

    def mux(g, x, y):
        v = len(values)
        values.append((value(g) & value(x)) | (value(-g) & value(y)))
        tails = [[v, -g, -x], [v, g, -y]]
        rng.shuffle(tails)
        rows.extend([[-v, g, y], [-v, -g, x], *tails])
        return v

    def require(x):
        nonlocal allowed
        allowed &= value(x)
        rows.append([x])

    def imply(g, x):
        require(-conjunction(g, -x))

    def equal(x, y):
        return mux(x, y, -y)

    for _ in range(rng.randrange(2, 12)):
        a, b = literal(), literal()
        if rng.randrange(2):
            conjunction(a, b)
        else:
            mux(literal(), a, b)

    g, h, k, x, y, left, right = rng.sample(range(1, inputs + 1), 7)
    g *= rng.choice([-1, 1])
    parity = equal(h, k)
    imply(parity, equal(left, right) if index % 5 == 0 else x)
    imply(-parity, y)
    # A nested conditional under g, then two sets of guarded equalities.
    nested = conjunction(-conjunction(h, -x), -conjunction(-h, -y))
    imply(g, nested)
    a, b = literal(), literal()
    for guard, wire in [(g, a), (-g, b)]:
        other = wire if index % 3 == 0 else literal()
        imply(guard, equal(left, wire))
        imply(guard, equal(right, other))
    # Sometimes compare with a true mux to exercise both encodings.
    target = mux(g, a, b) if index % 2 else left
    require(-equal(target, right))
    for row in rows:
        if len(row) > 1:
            bits = 0
            for x in row:
                bits |= value(x)
            assert bits == mask
    header = f"p cnf {len(values)-1} {len(rows)}\n"
    body = "".join(" ".join(map(str, row)) + " 0\n" for row in rows)
    return header + body, "sat" if allowed else "unsat"


if __name__ == "__main__":
    check_circuits(circuit, "guard_closure")

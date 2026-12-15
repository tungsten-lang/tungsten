#!/usr/bin/env python3
"""Check functional elimination against all primary inputs of small circuits."""

from comparison_split_test import check_circuits


def circuit(rng, index):
    inputs = rng.randrange(9, 13)
    mask = (1 << (1 << inputs)) - 1
    values = [0] + [mask // ((1 << (1 << i)) + 1) for i in range(inputs)]
    rows = []

    def value(x):
        return values[x] if x > 0 else mask ^ values[-x]

    def signed(x):
        return rng.choice((-x, x))

    def gate(args, parity=False):
        y = signed(len(values))
        if parity:
            a, b = args
            bits = value(a) ^ value(b)
            rows.extend([[a, b, -y], [-a, -b, -y], [a, -b, y], [-a, b, y]])
        else:
            bits = mask
            long = [y]
            for x in args:
                bits &= value(x)
                long.append(-x)
                rows.append(rng.sample([-y, x], 2))
            rng.shuffle(long)
            rows.append(long)
        values.append(bits if y > 0 else mask ^ bits)
        return y

    assertions = []
    for first in (1, 3):
        a, b = rng.sample([first, first + 1], 2)
        # Mix reversed directions, non-injective functions and ambiguous
        # relations. A signed singleton also exercises alias recognition.
        x = gate([signed(a)])
        y = gate([signed(a), signed(b)]) if rng.randrange(2) else signed(b)
        u = gate([x, first + 2], True)
        v = gate([y, first + 3], True)
        assertions.append(-gate([u, -v if first == 1 and index % 4 == 0 else v]))
        assertions.append(-gate([u, v], True))

    assertions.extend([signed(1), signed(2), signed(7), signed(8)])
    # Vary the predicate on the final word without changing its support.
    test = gate([signed(5), signed(6)], bool(index % 2))
    condition = gate([signed(7), signed(8)])
    # Feed the predicate through a signed alias so parity-heavy cases
    # meet the same binary-clause admission threshold as larger circuits.
    assertions.append(gate([gate([signed(test)]), -condition, *range(9, inputs + 1)]))
    rng.shuffle(assertions)
    out = gate(assertions)
    for row in rows:
        bits = 0
        for x in row:
            bits |= value(x)
        assert bits == mask
    rows.append([out])
    rng.shuffle(rows)
    text = f"p cnf {abs(out)} {len(rows)}\n" + "".join(" ".join(map(str, row)) + " 0\n" for row in rows)
    return text, "sat" if value(out) else "unsat"


if __name__ == "__main__":
    check_circuits(circuit, "functional_circuit")

"""Check a small branching set by parallel unit propagation.

One bit in each integer represents one branch. The witness gives a list
of failed literals and a partition of the branches by the variable on
which positive and negative unit consequences meet. No gate recognition
or completeness of the supplied variable order is assumed.
"""

from collections import Counter, defaultdict


def simplify(clauses, units):
    true = set()
    occurrences = defaultdict(list)
    sizes = []
    queue = list(units)
    for i, row in enumerate(clauses):
        sizes.append(len(row))
        if len(row) == 1:
            queue.extend(row)
        for x in row:
            occurrences[x].append(i)
    for x in queue:
        if x in true:
            continue
        if -x in true:
            return None
        true.add(x)
        for i in occurrences[x]:
            sizes[i] = -1
        for i in occurrences[-x]:
            sizes[i] -= 1
            if sizes[i] == 1:
                queue.append(next(y for y in clauses[i] if -y not in true))
            elif sizes[i] == 0:
                return None
    return [tuple(x for x in c if -x not in true) for i, c in enumerate(clauses) if sizes[i] > 0]


def probes(clauses):
    # Small low-numbered constraints often restrict an input range.
    # Use a subset for discovery. A conflict on a subset is sufficient.
    prefix = [c for c in clauses if max(map(abs, c)) <= 256]
    units = []
    for x in reversed(sorted({abs(x) for c in prefix for x in c})):
        for y in (x, -x):
            if simplify(prefix, units+[y]) is None:
                units.append(-y)
                break
    return units


def check(nv, clauses, proof, replay):
    if not replay:
        proof["units"] = probes(clauses)
    prefix = [c for c in clauses if max(map(abs, c)) <= 256]
    assumptions = []
    for x in proof["units"]:
        if type(x) is not int or not 1 <= abs(x) <= nv or simplify(prefix, assumptions+[-x]) is not None:
            raise ValueError("unproved unit")
        assumptions.append(x)

    active = simplify(clauses, assumptions)
    if active is None:
        return "unit contradiction"
    if not replay:
        defined = {max(map(abs, c)) for c in clauses}
        uses = Counter(abs(x) for c in active for x in c if abs(x) not in defined)
        proof["inputs"] = sorted(x for x, _ in uses.most_common(16))
    inputs = proof["inputs"]
    if not (1 <= len(inputs) <= 16 and all(type(x) is int and 1 <= x <= nv for x in inputs)
            and len(set(inputs)) == len(inputs)):
        raise ValueError("invalid branch variables")

    # Propagate a clause into its highest-numbered variable only. This
    # is a sufficient (possibly incomplete) collection of unit steps.
    ordered = defaultdict(list)
    last = {}
    for row in active:
        v = max(map(abs, row))
        if sum(abs(x) == v for x in row) != 1:
            continue
        ordered[v].append((v if v in row else -v, [-x for x in row if abs(x) != v]))
        for x in row:
            last[abs(x)] = max(last.get(abs(x), 0), v)
    forget = defaultdict(list)
    for x, v in last.items():
        forget[v].append(x)
    full, patterns = 1, []
    for i in range(len(inputs)):
        patterns = [x | (x << (1 << i)) for x in patterns] + [full << (1 << i)]
        full |= full << (1 << i)
    bits = defaultdict(int)
    for x, mask in zip(inputs, patterns):
        bits[x], bits[-x] = mask, full ^ mask
    remaining = full
    if not replay:
        proof["conflicts"] = {}
    for v in sorted(ordered):
        for x, negated in ordered[v]:
            forced = full
            for y in negated:
                forced &= bits[y]
            bits[x] |= forced
        bad = remaining & bits[v] & bits[-v]
        if bad:
            if not replay:
                proof["conflicts"][str(v)] = hex(bad)
            claimed = int(proof["conflicts"].get(str(v), "0"), 16)
            if claimed < 0 or claimed & ~bad:
                raise ValueError("invalid conflict mask")
            remaining ^= claimed
            if not remaining:
                return f"{1 << len(inputs)} branches closed by propagation"
        for x in forget[v]:
            bits.pop(x, None)
            bits.pop(-x, None)
    raise ValueError(f"{remaining.bit_count()} branches not closed")

// Replay a guarded binary32 contradiction against an original DIMACS file.
// The scopes, port positions and weights are untrusted suggestions.
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <map>
#include <numeric>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>
#include <z3++.h>

using namespace std;
using z3::expr;
using Bits = vector<int>;

static void require(bool good, string what) {
    if (!good)
        throw runtime_error(what);
}
struct Term {
    int col, factor, power, neg;
    Bits raw;
};
struct Row {
    long long weight, bound;
    bool upper;
    vector<Term> terms;
    Bits ports, scope;
};
struct Problem {
    int n, width;
    vector<Bits> cnf;
    Bits inputs, bounds;
    vector<Row> rows;

    Problem(const char *dimacs, const char *hints) {
        ifstream f(dimacs);
        string line;
        do {
            require(bool(getline(f, line)), "header");
        } while (line.empty() || line[0] == 'c');
        istringstream h(line);
        string p, cnf_name;
        int m;
        require(bool(h >> p >> cnf_name >> n >> m) && p == "p" && cnf_name == "cnf" && n > 0 &&
                    n <= 1000000 && m > 0 && m <= 6 * n,
                "header");
        cnf.resize(m);
        for (auto &cl : cnf) {
            int x;
            for (;;) {
                require(bool(f >> x) && x >= -n && x <= n, "literal");
                if (!x)
                    break;
                cl.push_back(x);
            }
        }
        ifstream g(hints);
        auto read = [&](string name) {
            require(bool(getline(g, line)) && line.find("c float " + name + " ") == 0, "missing " + name);
            for (char &c : line)
                if (c == '[' || c == ']' || c == ',')
                    c = ' ';
            istringstream a(line.substr(9 + name.size()));
            vector<long long> v;
            long long x;
            while (a >> x)
                v.push_back(x);
            return v;
        };
        auto bits = [&](string name) {
            Bits v;
            for (long long x : read(name)) {
                require(x >= -n && x <= n + 1, "out of range " + name);
                v.push_back(int(x));
            }
            return v;
        };
        inputs = bits("inputs");
        width = int(inputs.size()) / 32;
        require(width >= 1 && width <= 7 && inputs.size() == size_t(32 * width), "width");
        for (int x : inputs)
            require(x >= 1 && x <= n, "input");
        bounds = bits("scope");
        rows.resize(width + 1);
        for (auto &r : rows) {
            auto a = read("row");
            require(a.size() == 3 && a[0] >= 0 && a[0] <= 1048576 && a[1] >= 0 && a[1] <= 4294967295LL,
                    "row");
            r.weight = a[0];
            r.bound = a[1];
            r.upper = a[2] != 0;
            int e = (r.bound >> 23) & 255;
            require(e >= 106 && e <= 127, "threshold");
            int cols = 0;
            for (int i = 0; i < width; i++) {
                auto u = read("product");
                require(u.size() == 52 && u[0] >= 0 && u[0] < width && u[1] >= 8388608 && u[1] < 16777216 &&
                            u[2] >= -20 && u[2] <= 0 && (u[3] == 0 || u[3] == 1),
                        "coefficient");
                Term t{int(u[0]), int(u[1]), int(u[2]), int(u[3]), {}};
                cols |= 1 << t.col;
                for (int j = 4; j < 52; j++) {
                    auto x = u[j];
                    require(x != 0 && x != 1 && x >= -n - 1 && x <= n + 1, "product literal");
                    t.raw.push_back(x == -1 ? 0 : int(x > 0 ? x - 1 : x + 1));
                }
                r.terms.push_back(t);
            }
            require(cols == (1 << width) - 1, "columns");
            r.ports = bits("ports");
            r.scope = bits("scope");
        }
    }
    // At scale 2^44 all admitted binary32 coefficients and thresholds
    // are exact. Use a looser 2^-15 per term for arithmetic error.
    void margin() const {
        using Wide = __int128;
        vector<Wide> a(width);
        Wide b = 0;
        for (auto &r : rows) {
            Wide w = r.weight * (r.upper ? 1 : -1);
            for (auto &t : r.terms)
                a[t.col] += w * (t.neg ? -1 : 1) * (Wide(t.factor) << (20 + t.power));
            int e = (r.bound >> 23) & 255;
            Wide mag = Wide(8388608 + (r.bound & 8388607)) << (e - 106);
            b += w * (r.bound >> 31 ? mag : -mag) - Wide(r.weight) * width * (1 << 29);
        }
        for (auto x : a)
            b -= 10 * (x < 0 ? -x : x);
        require(b > 0, "insufficient margin");
    }
};

struct Float {
    expr e, m, sign;
};
struct Replay {
    const Problem &p;
    z3::context c;
    z3::solver solver;
    vector<int> ids;
    vector<expr> vars;
    const Bits *ports = nullptr;
    size_t at = 0;
    Replay(const Problem &p, const Bits &scope) : p(p), solver(c, "QF_FD"), ids(p.n + 1, -1) {
        require(scope.size() % 2 == 0, "scope");
        int prev = 0;
        for (size_t j = 0; j < scope.size(); j += 2) {
            require(scope[j] > prev && scope[j + 1] > scope[j] && scope[j + 1] <= p.n + 1, "range");
            prev = scope[j + 1];
            for (int v = scope[j]; v < prev; v++) {
                ids[v] = int(vars.size());
                vars.push_back(c.constant(c.int_symbol(v), c.bool_sort()));
            }
        }
        for (auto &cl : p.cnf) {
            if (any_of(cl.begin(), cl.end(), [&](int x) { return ids[abs(x)] < 0; }))
                continue;
            z3::expr_vector disj(c);
            for (int x : cl)
                disj.push_back(bit(x));
            solver.add(z3::mk_or(disj));
        }
    }
    expr bit(int x) {
        if (!x)
            return c.bool_val(false);
        require(abs(x) <= p.n && ids[abs(x)] >= 0, "unmapped literal");
        auto b = vars[ids[abs(x)]];
        return x < 0 ? !b : b;
    }
    expr num(long long x, int w) { return c.bv_val(int64_t(x), w); }
    expr u(expr b, int w) { return ite(b, num(1, w), num(0, w)); }
    expr word(const Bits &a, size_t pos, int size) {
        require(pos + size <= a.size(), "missing bits");
        expr result = u(bit(a[pos + size - 1]), 1);
        for (int j = size - 2; j >= 0; j--)
            result = concat(result, u(bit(a[pos + j]), 1));
        return result;
    }
    void prove(expr good) {
        expr bad = !good;
        require(solver.check(1, &bad) == z3::unsat, "implication at " + to_string(at));
        solver.add(good);
    }
    expr match(expr expected) {
        int w = expected.get_sort().bv_size();
        auto actual = word(*ports, at, w);
        at += w;
        if (w == 29) {
            for (int i = 0; i < w; i++)
                prove(test(actual, i) == test(expected, i));
        } else
            prove(actual == expected);
        return actual;
    }
    expr bounded() {
        expr limits = c.bool_val(true);
        for (int i = 0; i < p.width; i++)
            limits = limits && ule(word(p.inputs, i * 32, 31), num(1092616192, 31));
        return limits;
    }
    expr test(expr x, int k) { return x.extract(k, k) == num(1, 1); }
    expr exponent(expr e) { return ite(e == 0, num(-126, 8), e - 127); }
    expr mant(expr e, expr m) { return concat(u(e != 0, 1), m); }
    Float normalize(expr x, expr e, int scale, expr sign) {
        int w = x.get_sort().bv_size(), q = w == 48 ? 10 : 9;
        expr count = num(w - 1, q);
        for (int j = 1; j < w; j++)
            count = ite(test(x, j), num(w - 1 - j, q), count);
        expr high = shl(x, zext(count, w - q));
        expr power = sext(e, q - 8) + scale - count;
        expr sub = slt(power, num(-126, q));
        expr exp = match(ite(sub, num(-127, q), power));
        expr gap = num(-126, q) - power;
        expr down = match(zext(ite(ult(gap, num(w - 1, q)), gap, num(w - 1, q)), w - q));
        expr bits = match(ite(sub, lshr(high, down), high));
        int cut = w - 24;
        expr frac = bits.extract(w - 1, cut);
        expr inc = test(bits, cut - 1) && (test(frac, 0) || bits.extract(cut - 2, 0) != 0);
        expr rounded = zext(frac, 1) + u(inc, 25);
        expr carry = test(rounded, 24);
        expr norm = carry || test(rounded, 23);
        expr result = exp + u(carry, q);
        // The already verified arithmetic on inputs of magnitude at most
        // ten is finite. This is also true for the sum of up to seven terms.
        require(ports->at(at++) == 0, "overflow port");
        expr biased = ite(norm, result.extract(7, 0) + 127, num(0, 8));
        solver.add(ule(biased, num(133, 8)));
        return {biased, rounded.extract(22, 0), sign};
    }
    void check(const Row &r) {
        solver.add(bounded());
        ports = &r.ports;
        vector<Float> products;
        for (auto &t : r.terms) {
            auto x = word(p.inputs, 32 * t.col, 32);
            auto e = exponent(x.extract(30, 23));
            products.push_back(normalize(word(t.raw, 0, 48), e, t.power, test(x, 31) != c.bool_val(t.neg)));
        }
        Float prev{num(0, 8), num(0, 23), c.bool_val(true)};
        for (auto &f : products) {
            auto a = exponent(prev.e), b = exponent(f.e);
            auto x = mant(prev.e, prev.m), y = mant(f.e, f.m);
            auto low = slt(a, b);
            auto ex = match(ite(low, b, a));
            auto d = match(ite(low, b - a, a - b));
            auto big = match(ite(low, y, x));
            auto small = match(ite(low, x, y));
            auto amt = match(zext(ite(ult(d, num(26, 8)), d, num(26, 8)), 16));
            auto extended = concat(small, num(0, 2));
            auto shifted = lshr(extended, zext(amt, 2));
            auto sticky = shl(shifted, zext(amt, 2)) != extended;
            auto left = zext(concat(big, num(0, 3)), 2);
            auto right = zext(concat(shifted, u(sticky, 1)), 2);
            auto total = match(ite(prev.sign == f.sign, left + right, left - right));
            auto neg = test(total, 28);
            auto magnitude = match(ite(neg, -total, total));
            auto pol = match(u(ite(low, f.sign, prev.sign), 1));
            prev = normalize(magnitude, ex, 2, (pol != 0) != neg);
            require(ports->at(at++) == 0, "unused port");
        }
        require(at == ports->size(), "extra fields");
        auto value = concat(prev.e, prev.m);
        auto limit = num(r.bound & 2147483647, 31);
        auto negative = c.bool_val((r.bound >> 31) != 0);
        expr lt = ite(prev.sign != negative, prev.sign, ite(prev.sign, ugt(value, limit), ult(value, limit)));
        prove(r.upper ? (lt || (prev.sign == negative && value == limit)) : !lt);
    }
};
// Collapse equivalent literals using the implication graph of binary
// clauses. Each nontrivial definition must itself force a unique value.
struct Definition {
    Bits args;
    int table = 0; // -1 for a conjunction, -2 for its complement
};

struct Network {
    const Problem &p;
    Bits alias;
    vector<Definition> gates;
    int canonical(int x) const { return x < 0 ? -alias[-x] : alias[x]; }
    void equivalents() {
        vector<Bits> edges(2 * p.n);
        auto id = [](int x) { return 2 * (abs(x) - 1) + (x < 0); };
        for (auto &cl : p.cnf)
            if (cl.size() == 2) {
                edges[id(-cl[0])].push_back(id(cl[1]));
                edges[id(-cl[1])].push_back(id(cl[0]));
            }
        Bits seen(edges.size()), order, stack;
        for (int v = 0; v < int(edges.size()); v++) {
            stack.push_back(v);
            while (!stack.empty()) {
                int x = stack.back();
                stack.pop_back();
                if (x < 0) {
                    order.push_back(~x);
                    continue;
                }
                if (seen[x])
                    continue;
                seen[x] = 1;
                stack.push_back(~x);
                for (int y : edges[x])
                    if (!seen[y])
                        stack.push_back(y);
            }
        }
        Bits comp(edges.size(), -1);
        for (auto it = order.rbegin(); it != order.rend(); it++) {
            int v = *it;
            if (comp[v] >= 0)
                continue;
            stack.push_back(v);
            while (!stack.empty()) {
                int x = stack.back();
                stack.pop_back();
                if (comp[x] >= 0)
                    continue;
                comp[x] = v;
                for (int y : edges[x ^ 1])
                    stack.push_back(y ^ 1);
            }
        }
        Bits first(edges.size());
        for (int i = 1; i <= p.n; i++) {
            int a = comp[id(i)], b = comp[id(-i)];
            require(a != b, "binary conflict");
            if (!first[a]) {
                first[a] = i;
                first[b] = -i;
            }
            alias[i] = first[a];
        }
    }
    void block(int i, int end, int v) {
        int out = canonical(v);
        auto &def = gates[abs(out)];
        if (!def.args.empty())
            return;
        // Test a candidate long clause against the binary implications
        // in its block. A conjunction need not have ordered inputs.
        for (int k = i; k < end; k++) {
            auto &a = p.cnf[k];
            if (a.size() < 3 || a.size() > 65)
                continue;
            Bits xs;
            for (size_t j = 0; j + 1 < a.size(); j++) {
                int x = -a[j];
                bool found = false;
                for (int t = i; t < end; t++) {
                    auto &b = p.cnf[t];
                    if (b.size() == 2 && b[0] == x && b[1] == -a.back()) {
                        found = true;
                        break;
                    }
                }
                if (!found)
                    break;
                xs.push_back(canonical(x));
            }
            if (xs.size() + 1 == a.size()) {
                def = {xs, canonical(a.back()) > 0 ? -1 : -2};
                return;
            }
        }
        Bits vars;
        for (int k = i; k < end; k++) {
            auto &cl = p.cnf[k];
            for (size_t j = 0; j + 1 < cl.size(); j++) {
                int x = abs(cl[j]);
                if (x == v)
                    return;
                if (find(vars.begin(), vars.end(), x) == vars.end())
                    vars.push_back(x);
                if (vars.size() > 4)
                    return;
            }
            if (vars.size() < 2)
                continue;
            int table = 0;
            bool ok = true;
            for (int t = 0; t < (1 << vars.size()); t++) {
                int forced = 0;
                for (int h = i; h <= k; h++) {
                    auto &a = p.cnf[h];
                    bool sat = false;
                    for (size_t j = 0; j + 1 < a.size(); j++) {
                        int b = int(find(vars.begin(), vars.end(), abs(a[j])) - vars.begin());
                        if (((t >> b) & 1) == (a[j] > 0))
                            sat = true;
                    }
                    if (!sat)
                        forced |= canonical(a.back()) > 0 ? 1 : 2;
                }
                if (forced != 1 && forced != 2) {
                    ok = false;
                    break;
                }
                if (forced == 1)
                    table |= 1 << t;
            }
            if (ok) {
                for (int &x : vars)
                    x = canonical(x);
                def = {vars, table};
                return;
            }
        }
    }
    explicit Network(const Problem &p) : p(p), alias(p.n + 1), gates(p.n + 1) {
        equivalents();
        for (int i = 0; i < int(p.cnf.size());) {
            require(!p.cnf[i].empty(), "empty clause");
            int v = abs(p.cnf[i].back()), j = i + 1;
            while (j < int(p.cnf.size()) && !p.cnf[j].empty() && abs(p.cnf[j].back()) == v)
                j++;
            if (j > 1 + i && j - i <= 96)
                block(i, j, v);
            i = j;
        }
    }
};

// Compile the needed gates into Boolean operations. Use independent
// 64-way simulation, including every finite bounded exponent for the
// cones represented by the implicit bit.
struct Program {
    const Network &net;
    using U = uint64_t;
    struct Op {
        int a, b, c;
    };
    vector<Op> ops;
    Bits addr, state;
    static constexpr int base = 26;
    int select(int a, int b, int c) {
        if (b == c)
            return b;
        if (!a)
            return c;
        if (a == 1)
            return b;
        if (b == 1 && !c)
            return a;
        ops.push_back({a, b, c});
        return base + int(ops.size()) - 1;
    }
    int invert(int a) { return select(a, 0, 1); }
    int gate(int x) {
        if (x < 0)
            return invert(gate(-x));
        if (addr[x] >= 0)
            return addr[x];
        require(!state[x] && !net.gates[x].args.empty(), "undefined multiplier wire " + to_string(x));
        state[x] = 1;
        auto &d = net.gates[x];
        int z = 1;
        if (d.table < 0) {
            for (int y : d.args)
                z = select(gate(y), z, 0);
            if (d.table == -2)
                z = invert(z);
        } else {
            int pool[16], len = 1 << d.args.size();
            for (int i = 0; i < len; i++)
                pool[i] = (d.table >> i) & 1;
            for (int y : d.args) {
                int s = gate(y);
                len /= 2;
                for (int i = 0; i < len; i++)
                    pool[i] = select(s, pool[2 * i + 1], pool[2 * i]);
            }
            z = pool[0];
        }
        return addr[x] = z;
    }
    // A node depending exclusively on the exponent is replaced by a
    // constant or by the hidden bit only if its full table permits it.
    void exponents(int col) {
        using E = array<U, 3>;
        E all{~U(0), ~U(0), 7}, zero{}, hidden{~U(1), ~U(0), 7}, sub{1, 0, 0};
        vector<E> table(addr.size());
        auto inv = [&](E a) {
            for (int j = 0; j < 3; j++)
                a[j] ^= all[j];
            return a;
        };
        auto fetch = [&](int x) { return x < 0 ? inv(table[-x]) : table[x]; };
        Bits seen(addr.size());
        for (int k = 0; k < 8; k++) {
            int x = net.canonical(net.p.inputs[32 * col + 23 + k]);
            E a{};
            for (int i = 0; i <= 130; i++)
                a[i / 64] |= U((i >> k) & 1) << (i % 64);
            table[abs(x)] = x > 0 ? a : inv(a);
            seen[abs(x)] = 1;
        }
        for (int pass = 0; pass < 32; pass++) {
            int count = 0;
            for (int v = 1; v <= net.p.n; v++) {
                auto &d = net.gates[v];
                if (seen[v] || d.args.empty() ||
                    any_of(d.args.begin(), d.args.end(), [&](int x) { return !seen[abs(x)]; }))
                    continue;
                E r{};
                if (d.table < 0) {
                    r = all;
                    for (int x : d.args)
                        for (int j = 0; j < 3; j++)
                            r[j] &= fetch(x)[j];
                    if (d.table == -2)
                        r = inv(r);
                } else {
                    for (int e = 0; e <= 130; e++) {
                        int code = 0;
                        for (int j = int(d.args.size()) - 1; j >= 0; j--)
                            code = 2 * code + ((fetch(d.args[j])[e / 64] >> (e % 64)) & 1);
                        r[e / 64] |= U((d.table >> code) & 1) << (e % 64);
                    }
                }
                table[v] = r;
                seen[v] = 1;
                count++;
            }
            if (!count)
                break;
        }
        int neg = invert(25);
        for (int v = 1; v <= net.p.n; v++)
            if (seen[v]) {
                auto &a = table[v];
                if (a == all)
                    addr[v] = 1;
                if (a == zero)
                    addr[v] = 0;
                if (a == hidden)
                    addr[v] = 25;
                if (a == sub)
                    addr[v] = neg;
            }
    }
    explicit Program(const Network &net, int col) : net(net), addr(net.p.n + 1, -1), state(net.p.n + 1) {
        exponents(col);
        for (int k = 0; k < 23; k++) {
            int x = net.canonical(net.p.inputs[32 * col + k]);
            require(addr[abs(x)] < 0, "aliased significand");
            addr[abs(x)] = x < 0 ? invert(k + 2) : k + 2;
        }
        vector<Bits> outputs;
        Bits factors;
        for (auto &r : net.p.rows)
            for (auto &t : r.terms)
                if (t.col == col) {
                    Bits pins;
                    for (int x : t.raw)
                        pins.push_back(x ? gate(net.canonical(x)) : 0);
                    outputs.push_back(pins);
                    factors.push_back(t.factor);
                }
        constexpr int lanes = 8;
        using Block = array<U, lanes>;
        vector<Block> buffer(base + ops.size());
        buffer[1].fill(~U(0));
        for (int k = 0; k < 6; k++) {
            U mask = 0;
            for (int j = 0; j < 64; j++)
                mask |= U((j >> k) & 1) << j;
            buffer[k + 2].fill(mask);
        }
        for (int i = 0; i < (1 << 24); i += 64 * lanes) {
            for (int k = 6; k < 24; k++)
                for (int j = 0; j < lanes; j++)
                    buffer[2 + k][j] = U(0) - U(((i + 64 * j) >> k) & 1);
            int at = base;
            for (auto op : ops) {
                auto &r = buffer[at++];
                for (int j = 0; j < lanes; j++) {
                    U mask = buffer[op.a][j];
                    r[j] = (mask & buffer[op.b][j]) | (~mask & buffer[op.c][j]);
                }
            }
            for (size_t t = 0; t < outputs.size(); t++) {
                // Compare ordinary integer products in transposed blocks.
                for (int j = 0; j < lanes; j++) {
                    U m[64];
                    for (int k = 0; k < 64; k++)
                        m[k] = U(factors[t]) * (i + 64 * j + k);
                    U mask = 0x5555555555555555ULL;
                    for (int d = 1; d < 64; d *= 2) {
                        for (int k = 0; k < 64; k = (k + d + 1) & ~d) {
                            U diff = ((m[k] >> d) ^ m[k + d]) & mask;
                            m[k] ^= diff << d;
                            m[k + d] ^= diff;
                        }
                        if (d == 1)
                            mask = 0x3333333333333333ULL;
                        if (d == 2)
                            mask = 0x0f0f0f0f0f0f0f0fULL;
                        if (d == 4)
                            mask = 0x00ff00ff00ff00ffULL;
                        if (d == 8)
                            mask = 0x0000ffff0000ffffULL;
                        if (d == 16)
                            mask = 0x00000000ffffffffULL;
                    }
                    for (int k = 0; k < 48; k++)
                        if (m[k] != buffer[outputs[t][k]][j])
                            throw runtime_error("bad multiplier bit " + to_string(k));
                }
            }
        }
    }
};

int main(int argc, char **argv) try {
    require(argc == 3, "usage: check_guarded_float ORIGINAL.cnf WASSAT_OUTPUT");
    Problem p(argv[1], argv[2]);
    p.margin();
    {
        Replay replay(p, p.bounds);
        replay.prove(replay.bounded());
    }
    cerr << "verified bounds and margin\n";
    {
        Network net(p);
        for (int j = 0; j < p.width; j++) {
            Program program(net, j);
            cerr << "verified products for column " << j << "\n";
        }
    }
    for (size_t i = 0; i < p.rows.size(); i++) {
        Replay replay(p, p.rows[i].scope);
        replay.check(p.rows[i]);
        cerr << "verified inequality " << i << "\n";
    }
    cout << "VERIFIED UNSAT " << p.width << " inputs " << p.rows.size() << " inequalities\n";
    return 0;
} catch (const exception &e) {
    cerr << "verification failed: " << e.what() << "\n";
    return 1;
}

// Check a weighted demand refutation. A zero byte must close the branch.
// A positive byte splits on a label, with both subtrees in preorder.
#include "check_formula.hpp"

namespace {
using Mask = uint64_t;

struct Counter {
    const Formula& f;
    int mod, cap, next;

    struct Digits {
        Row high, low;
    };

    Digits reserve(int start, int n) {
        Digits d;
        if (n == 1) d.low.push_back(start);
        else {
            for (int i = 0; i < min(n/mod, cap); ++i) d.high.push_back(next++);
            for (int i = 0; i < min(n, mod-1); ++i) d.low.push_back(next++);
        }
        require(next <= f.nv+1, "bad counter layout");
        return d;
    }

    void merge(int start, int n, const Digits& out) {
        if (n == 1) return;
        int a = (n+1)/2, b = n-a;
        Digits left = reserve(start, a);
        if (n >= mod && a < mod) merge(start, a, left);
        Digits right = reserve(start+a, b);
        if (n >= mod && b < mod) merge(start+a, b, right);
        int carry = n >= mod ? next++ : 0;
        require(carry <= f.nv, "missing carry");
        // Each pair of true prefixes forces at least their sum. A carry
        // can replace a small low digit, but must then add a high digit.
        auto add = [&](const Row& l, const Row& r, const Row& z, bool low) {
            for (size_t i = 0; i <= l.size(); ++i) {
                for (size_t j = 0; j <= r.size(); ++j) {
                    Row reason;
                    if (i) reason.push_back(-l[i-1]);
                    if (j) reason.push_back(-r[j-1]);
                    size_t k = i+j;
                    Row clause = reason;
                    if (low) {
                        if (!k) continue;
                        if (carry && k <= size_t(mod)) clause.push_back(carry);
                        if (k%mod) clause.push_back(z.at(k%mod-1));
                        f.axiom(clause);
                    } else {
                        if (k) {
                            if (k <= z.size()) clause.push_back(z[k-1]);
                            f.axiom(clause);
                        }
                        reason.push_back(-carry);
                        if (k < z.size()) reason.push_back(z[k]);
                        f.axiom(reason);
                    }
                }
            }
        };
        add(left.low, right.low, out.low, true);
        if (carry) add(left.high, right.high, out.high, false);
        if (n < mod || b >= mod) merge(start+a, b, right);
        if (n < mod || a >= mod) merge(start, a, left);
    }
};

struct Demand {
    vector<Mask> choices;
};

struct Proof {
    vector<Demand> demands;
    vector<int> weights;
    vector<vector<int>> affected;
    int limit;
    size_t nodes = 0;
    istream& in;

    Proof(const Formula& f, istream& input) : in(input) {
        int version, base, n, mod, cap;
        string kind;
        require(in >> kind >> version >> base >> n >> mod >> cap >> limit &&
                kind == "demands" && version == 1, "bad demand header");
        require(1 <= base && base < f.nv && n >= 2 && n <= 8192 && base+n < f.nv &&
                mod >= 2 && mod <= 64 && cap >= 1 && cap <= n/mod &&
                limit >= cap*mod && limit < (cap+1)*mod && limit < n, "invalid dimensions");
        Counter counter{f, mod, cap, base+n+1};
        auto root = counter.reserve(base+1, n);
        counter.merge(base+1, n, root);
        // At the maximum quotient, rule out each remainder above
        // the limit. When every remainder fits, the merges suffice.
        for (size_t i = limit%mod; i < root.low.size(); ++i)
            f.axiom({-root.high.back(), -root.low[i]});

        // Each allocated wire is charged at most once. Negative links
        // contribute nothing to our lower bound.
        vector<Mask> labels(base+1), blocked(base+1);
        for (int i = 1; i <= n; ++i) {
            int v;
            require(in >> v && v && -base <= v && v <= base, "bad label");
            f.axiom({v, base+i});
            if (v < 0) continue;
            if (!labels[v]) {
                require(weights.size() < 63, "too many labels");
                labels[v] = Mask(1) << weights.size();
                weights.push_back(0);
            }
            ++weights[__builtin_ctzll(labels[v])];
        }
        require(in.get() == ' ' && in.get() == '\n', "expected tree");
        affected.resize(weights.size());
        for (int i = 1; i <= base; ++i)
            for (int x : f.implies[f.nv+i])
                if (x < 0 && -x <= base) blocked[i] |= labels[-x];

        // If a literal is true, every label in its mask is false.
        // Thus each original row requires at least one such alternative.
        for (const Row& clause : f.rows) {
            if (clause.size() < 2 || clause.size() > 63 ||
                count_if(clause.begin(), clause.end(), [](int x) { return x < 0; }) != 1) continue;
            Demand d;
            for (int x : clause) {
                if (abs(x) > base) break;
                Mask forbid = x < 0 ? labels[-x] : blocked[x];
                if (!forbid) break;
                d.choices.push_back(forbid);
            }
            if (d.choices.size() != clause.size()) continue;
            sort(d.choices.begin(), d.choices.end(), [](Mask x, Mask y) {
                return __builtin_popcountll(x) < __builtin_popcountll(y);
            });
            Mask used = 0, unconditional = ~Mask(0);
            for (Mask m : d.choices) { used |= m; unconditional &= m; }
            // A demand forcing a label even before the first decision
            // must be visited whichever label the proof keeps first.
            if (unconditional) used = (Mask(1) << weights.size())-1;
            for (; used; used &= used-1)
                affected[__builtin_ctzll(used)].push_back(int(demands.size()));
            demands.push_back(std::move(d));
        }
    }

    void visit(Mask kept, Mask free, int cost, int last = -1) {
        ++nodes;
        int x = in.get();
        require(x >= 0 && x <= int(weights.size()), "invalid or truncated tree");
        bool conflict = cost > limit;
        if (!conflict && last >= 0) {
            for (int i : affected[last]) {
                Mask forced = free;
                bool possible = false;
                for (Mask option : demands[i].choices) {
                    if (option & kept) continue;
                    possible = true;
                    forced &= option;
                    if (!forced) break;
                }
                if (!possible) {
                    conflict = true;
                    break;
                }
                free &= ~forced;
                for (; forced; forced &= forced-1) cost += weights[__builtin_ctzll(forced)];
                if (cost > limit) {
                    conflict = true;
                    break;
                }
            }
        }
        if (x == 0) {
            require(conflict, "unproved leaf");
            return;
        }
        --x;
        Mask bit = Mask(1) << x;
        require(!conflict && (free & bit), "unnecessary or repeated split");
        visit(kept | bit, free ^ bit, cost, x);
        visit(kept, free ^ bit, cost+weights[x]);
    }
};
}

int main(int argc, char** argv) {
    try {
        require(argc == 3, "usage: check_demands CNF PROOF");
        ifstream input(argv[1]), trace(argv[2], ios::binary);
        Formula f(input);
        Proof proof(f, trace);
        proof.visit(0, (Mask(1) << proof.weights.size())-1, 0);
        require(trace.peek() == EOF && !trace.bad(), "extra proof data or read error");
        cout << "s VERIFIED UNSAT (" << proof.weights.size() << " labels, "
             << proof.nodes << " nodes)\n";
    } catch (const exception& e) {
        cerr << e.what() << '\n';
        return 1;
    }
}

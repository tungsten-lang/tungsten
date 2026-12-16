// Verify a naked-single proof directly on the original order encoding.
// No search or Wassat runtime is linked. The certificate proposes the
// wires and a clue decision tree. Every use of a wire needs a proof
// from an original clause, possibly via binary implications.
#include "check_formula.hpp"

namespace {
struct Proof {
    const Formula& f;
    int rank, n, cells, steps, count, start, xend, yend;
    Row clue, rule, single, wide, domain;
    using Term = pair<int,int>; // a AND b, with 0 denoting true
    vector<Term> terms;
    int checks = 0;

    explicit Proof(const Formula& formula, istream& in) : f(formula) {
        string tag;
        int version;
        require(in >> tag >> version >> rank >> steps >> count && tag == "naked" && version == 1 &&
                (rank == 2 || rank == 3) && steps > 0 && steps <= 64, "bad certificate");
        n = rank*rank;
        cells = n*n;
        require(count > 0 && count < cells, "invalid clue count");
        start = count*(n-1)+1;
        xend = start-1 + steps*cells*n;
        yend = xend+(steps+1)*cells*n;
        require(yend < f.nv, "invalid domain layout");
        auto read = [&](Row& values, int length, int maximum) {
            values.resize(length);
            for (int& x : values)
                require(in >> x && x >= 0 && x <= maximum, "bad certificate entry");
        };
        read(clue, cells, start-1);
        read(rule, 4*(steps+1)*cells*n, f.nv);
        read(single, steps*cells*n, f.nv);
        read(wide, steps, int(f.rows.size())-1);
        Row roots;
        for (int x : clue) if (x) roots.push_back(x);
        sort(roots.begin(), roots.end());
        require(int(roots.size()) == count, "wrong number of clues");
        for (int i = 0; i < count; ++i)
            require(roots[i] == 1+i*(n-1), "invalid clue domain");
        domain.resize(xend+1);
        for (int i = 1; i <= xend;) {
            int width = i < start ? n-1 : n;
            for (int k = 0; k < width; ++k) {
                domain[i+k] = i;
                if (k) f.axiom({1-i-k, i+k});
            }
            i += width;
        }
    }

    bool direct(int a, int b) const {
        return a == b || (abs(a) <= xend && abs(b) <= xend && (a > 0) == (b > 0) &&
                         domain[abs(a)] == domain[abs(b)] && a <= b);
    }

    bool reaches(int a, int b) const {
        if (!b || direct(a, b)) return true;
        for (int y : f.implies[f.nv+a]) {
            if (direct(y, b)) return true;
            if (abs(a) > yend)
                for (int z : f.implies[f.nv+y]) if (direct(z, b)) return true;
        }
        return false;
    }

    bool contains(int a) const {
        return find(terms.begin(), terms.end(), Term(a, 0)) != terms.end();
    }

    bool entails(int a) const {
        if (contains(a)) return true;
        for (auto [x, y] : terms)
            if (reaches(a, x) && reaches(a, y)) return true;
        // An auxiliary literal may imply a disjunction of singletons.
        if (abs(a) > yend)
            for (int i : f.occurs[f.nv-a]) {
                bool ok = true;
                for (int y : f.rows[i]) if (y != -a && !contains(y)) { ok = false; break; }
                if (ok) return true;
            }
        return false;
    }

    // Establish an OR of terms. It suffices that each literal of one
    // original clause implies the requested disjunction.
    bool covered() const {
        int best = 0;
        for (auto [x, y] : terms) if (!y) {
            if (!x || contains(-x)) return true;
            if (!best || f.occurs[f.nv+x].size() < f.occurs[f.nv+best].size()) best = x;
        }
        auto test = [&](int x) {
            for (int i : f.occurs[f.nv+x]) {
                bool ok = true;
                for (int a : f.rows[i]) if (!entails(a)) { ok = false; break; }
                if (ok) return true;
            }
            return false;
        };
        if (best && test(best)) return true;
        for (auto [x, y] : terms) if (!y && x != best && test(x)) return true;
        return false;
    }

    void prove() {
        ++checks;
        if (!covered()) {
            for (auto [a,b] : terms) cerr << " (" << a << ',' << b << ')';
            throw runtime_error("unjustified relation " + to_string(checks));
        }
        terms.clear();
    }

    void lit(int x) { terms.emplace_back(x, 0); }

    // Order threshold X(t,c) <= d. At time zero a clue starts at
    // digit one and every other cell is empty.
    void value(int t, int c, int d, bool negate = false) {
        if (!t && !clue[c]) {
            if ((d == 0) != negate) lit(0);
            return;
        }
        int low = t ? 0 : 1;
        int first = t ? start+n*((t-1)*cells+c) : clue[c];
        int lower = d > low ? -(first+d-low-1) : 0;
        int upper = d < n ? first+d-low : 0;
        if (negate) {
            if (lower) lit(-lower);
            if (upper) lit(-upper);
        } else {
            terms.emplace_back(lower ? lower : upper, lower ? upper : 0);
        }
    }

    int y(int t, int c, int d) const { return xend+1+n*cells*t+cells*d+c; }
    int box(int i) const { return (i/n/rank)*rank+(i%n/rank); }
    bool member(int c, int j, int k) const {
        if (j == c) return k == 0;
        return (k == 1 && c%n == j%n) || (k == 2 && c/n == j/n) || (k == 3 && box(c) == box(j));
    }

    void definitions() {
        for (int t = 0; t <= steps; ++t) for (int c = 0; c < cells; ++c) {
            for (int d = 0; d < n; ++d) lit(y(t,c,d));
            prove();
            for (int d = 0; d < n; ++d) {
                int cur = y(t,c,d), old = y(t-1,c,d);
                if (t) {
                    int z = single[((t-1)*cells+c)*n+d];
                    require(clue[c] ? z == 0 : z > yend, "bad strategy variable");
                    value(t,c,d+1,true); value(t-1,c,d+1); if (z) lit(z);
                    prove();
                    value(t-1,c,d+1,true); value(t,c,d+1); prove();
                    if (z) {
                        lit(-z); value(t,c,d+1); prove();
                        lit(z);
                        for (int e = 0; e < n; ++e) if (e != d) lit(y(t-1,c,e));
                        prove();
                        for (int e = 0; e < n; ++e) if (e != d) {
                            lit(-z); lit(-y(t-1,c,e)); prove();
                        }
                    }
                    lit(-cur); lit(old); prove();
                    if (clue[c]) {
                        lit(-old); lit(cur); prove();
                        continue;
                    }
                }
                // A candidate disappears exactly when a placed digit
                // rules it out or the preceding stage already did.
                int index = 4*(cur-xend-1);
                lit(cur);
                if (t) lit(-old);
                for (int k = 0; k < 4; ++k) {
                    int z = rule[index+k];
                    require(z > yend, "missing elimination rule");
                    lit(z);
                }
                prove();
                for (int k = 0; k < 4; ++k) {
                    int z = rule[index+k];
                    lit(-cur); lit(-z); prove();
                    vector<pair<int,int>> reasons;
                    if (!k) {
                        for (int e = 0; e < n; ++e) if (e != d) reasons.emplace_back(c,e+1);
                    } else {
                        for (int j = 0; j < cells; ++j) if (member(c,j,k)) reasons.emplace_back(j,d+1);
                    }
                    lit(-z);
                    for (auto [j,e] : reasons) value(t,j,e);
                    prove();
                    for (auto [j,e] : reasons) { lit(z); value(t,j,e,true); prove(); }
                }
            }
        }
    }

    // At each transition, either every cell is filled, or there is
    // a genuine change to at least one non-clue candidate.
    void progress() const {
        Row stages(steps+1);
        for (int w : wide) {
            const auto& big = f.rows[w];
            int size = (cells-count)*n;
            require(int(big.size()) == size+1 && w > 0 && f.rows[w-1].size() == 2 &&
                    w+5*size < int(f.rows.size()), "bad progress block");
            int g = -big.back(), h = f.rows[w-1][1];
            require(g > yend && h > yend && f.rows[w-1][0] == g, "invalid progress selector");
            int t = 0;
            for (int i = 0; i < size; ++i) {
                int diff = big[i], j = w+1+5*i;
                require(diff > yend && f.rows[j].size() == 4, "invalid difference");
                int a = f.rows[j][0], b = f.rows[j][1], old = f.rows[j+1][0], cur = old+cells*n;
                require(a > yend && b > yend && old > xend && cur <= yend, "invalid candidates");
                int stage = (old-xend-1)/(cells*n)+1;
                if (!t) t = stage;
                require(stage == t && !clue[(old-xend-1)%cells], "inconsistent stage");
                f.axiom({a,b,-diff,-g});
                f.axiom({old,-a,-diff,-g});
                f.axiom({-cur,-a,-diff,-g});
                f.axiom({-old,-b,-diff,-g});
                f.axiom({cur,-b,-diff,-g});
            }
            require(t > 0 && !stages[t]++, "missing progress stage");
            for (int c = 0; c < cells; ++c)
                if (!clue[c]) f.axiom({-h, -start-n*((t-1)*cells+c)});
        }
    }

    // The proof specifies the next clue, never its value. Replay
    // branches over every legal digit. A zero closes an inconsistent
    // board or proves that no further non-clue can be filled.
    int nodes = 0;
    Row fixed;
    vector<Row> peers;

    int used(const Row& board, int i) const {
        int mask = 0;
        for (int j : peers[i]) mask |= board[j];
        return mask;
    }

    void branch(istream& in, Row board) {
        int code;
        require(++nodes <= 1000000 && in >> code && code >= 0 && code <= cells, "incomplete tree");
        int full = (1<<n)-1;
        bool change;
        do {
            change = false;
            for (int i = 0; i < cells; ++i) if (!board[i]) {
                int mask = full & ~used(board,i);
                if (!mask) {
                    require(!code, "split on impossible board");
                    return;
                }
                if (!(mask & (mask-1))) { board[i] = mask; change = true; }
            }
        } while (change);
        if (code) {
            int i = code-1;
            require(fixed[i] && !board[i], "invalid clue choice");
            int options = full & ~used(board,i);
            while (options) {
                board[i] = options & -options;
                options ^= board[i];
                branch(in, board);
            }
            return;
        }
        int placed = 0;
        for (int i = 0; i < cells; ++i) if (!fixed[i]) {
            if (board[i]) { ++placed; continue; }
            // Each unknown clue can contribute at most one digit to
            // the peer set, even granting mutually incompatible choices.
            int possible = __builtin_popcount(unsigned(used(board,i)));
            for (int j : peers[i]) possible += fixed[j] && !board[j];
            require(possible < n-1, "leaf admits further progress");
        }
        require(placed < steps && placed < cells-count, "insufficient progress bound");
    }

    void tree(istream& in) {
        // Transpose the column-major domain assignment to row-major.
        fixed.resize(cells);
        peers.resize(cells);
        for (int i = 0; i < cells; ++i) {
            fixed[i] = clue[(i%n)*n+i/n];
            for (int j = 0; j < cells; ++j)
                if (member(i,j,1) || member(i,j,2) || member(i,j,3)) peers[i].push_back(j);
        }
        Row first;
        for (int i = 0; i < cells; ++i) if (!fixed[i]) {
            Row given;
            for (int j : peers[i]) if (fixed[j]) given.push_back(j);
            if (int(given.size()) < n-1) continue;
            require(first.empty() && int(given.size()) == n-1, "ambiguous first step");
            first = given;
        }
        // If a first placement exists, exactly these n-1 clues
        // must have pairwise different digits. Rename them 1..n-1.
        if (!first.empty()) {
            Row board(cells);
            for (int i = 0; i < n-1; ++i) board[first[i]] = 1 << i;
            branch(in, board);
        }
        string extra;
        require(!(in >> extra), "unused branch data");
    }
};
}

int main(int argc, char** argv) {
    try {
        require(argc == 3, "usage: check_naked CNF PROOF");
        ifstream input(argv[1]), trace(argv[2]);
        Formula cnf(input);
        Proof proof(cnf, trace);
        proof.definitions();
        proof.progress();
        proof.tree(trace);
        cout << "s VERIFIED UNSAT (" << proof.checks << " relations, " << proof.nodes << " nodes)\n";
        return 0;
    } catch (const exception& e) {
        cerr << e.what() << '\n';
        return 1;
    }
}

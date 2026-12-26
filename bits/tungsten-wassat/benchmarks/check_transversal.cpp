// Independent check of square-free graph obstructions. An UNSAT result
// uses only the symmetric premises below, even on a CNF with additional
// clauses breaking the symmetry. No graph or search trace is assumed.
#include "../competition/check_formula.hpp"
#include <set>

namespace {
int bit(int x) { return 1 << x; }
int first(int s) { return __builtin_ctz(unsigned(s)); }
int size_of(int s) { return __builtin_popcount(unsigned(s)); }
int edge(int i, int j) { return j*(j-1)/2 + i + 1; }  // i < j

// Check every square and triangle directly by clause lookup. The
// positive clauses can be shorter than the full transversal exclusions.
bool premises(const Formula& f, int n, int k) {
    const int all = bit(n)-1, m = n*(n-1)/2;
    vector<int> support(m+1);
    set<Row> needed;
    auto demand = [&](Row row) {
        sort(row.begin(), row.end());
        needed.insert(row);
    };
    for (int a=0; a<n; ++a) for (int b=a+1; b<n; ++b) {
        support[edge(a,b)] = bit(a) | bit(b);
        for (int c=b+1; c<n; ++c) {
            int t = int(support.size());
            support.push_back(bit(a) | bit(b) | bit(c));
            demand({-t,edge(a,b)});
            demand({-t,edge(a,c)});
            demand({-t,edge(b,c)});
            for (int d=c+1; d<n; ++d) {
                // Each of the three perfect matchings omitted in turn.
                int ab = -edge(a,b), ac = -edge(a,c), ad = -edge(a,d);
                int bc = -edge(b,c), bd = -edge(b,d), cd = -edge(c,d);
                demand({ac,ad,bc,bd});
                demand({ab,ad,bc,cd});
                demand({ab,ac,bd,cd});
            }
        }
    }
    require(int(support.size()) <= f.nv+1, "missing graph variables");
    vector<bool> guarded(m+1), excluded(all+1);
    int incident = 0, covered = 0;
    for (const Row& row : f.rows) {
        if (row.size() == 2 || row.size() == 4) {
            Row key = row;
            sort(key.begin(), key.end());
            needed.erase(key);
        }
        int guard = 0, edges = 0, triples = 0, common = all;
        bool valid = true;
        for (int x : row) {
            if (x < 0 && x >= -m && !guard) {
                guard = -x;
            } else if (x > 0 && x < int(support.size())) {
                (x <= m ? edges : triples) |= support[x];
                common &= support[x];
            } else {
                valid = false;
                break;
            }
        }
        if (!valid) continue;
        if (guard) {
            if (!edges && (common & support[guard]) == support[guard])
                guarded[guard] = true;
        } else {
            if (!triples) incident |= common;
            if (!edges) covered |= common;
            // If S is independent and hits every triangle, no edge
            // inside S or marked triangle outside S can be true.
            if (!(edges & triples)) {
                excluded[all ^ triples] = true;
                // With fewer than three vertices outside S, the
                // exclusion may consist solely of edges inside S.
                excluded[edges] = true;
            }
        }
    }
    require(needed.empty(), "missing square exclusion or triangle implication");
    bool tight = find(guarded.begin()+1, guarded.end(), false) == guarded.end();
    require((covered | (tight ? incident : 0)) == all, "vertex may have no triangle");
    for (int s=1; s<=all; ++s)
        if (size_of(s) <= k) require(excluded[s], "missing transversal exclusion");
    return tight;
}

struct Search {
    int n, limit;
    bool tight;
    int adj[18]{}, blocked[18]{};
    int triple[51]{};
    uint64_t through[18]{};
    uint64_t leaves = 0, tests = 0;

    // Add a pair only if it cannot complete a square or an unintended
    // triangle. The three vertices of a new triangle have to pass this
    // test pairwise before adding any of its edges.
    bool compatible(int a, int b) const {
        if (adj[a] & (bit(b) | adj[b])) return false;
        for (int q=adj[a]; q; q &= q-1)
            if (adj[first(q)] & adj[b]) return false;
        return true;
    }

    // Exact cover of the triangle columns. Pick a column with fewest
    // available vertices and remove the columns it hits in one step.
    int cover(uint64_t todo, int available, int left) const {
        if (!todo || !left) return 0;
        int options = triple[__builtin_ctzll(todo)] & available;
        for (uint64_t u=todo & (todo-1); u; u &= u-1) {
            int r = triple[__builtin_ctzll(u)] & available;
            if (size_of(r) < size_of(options)) options = r;
        }
        for (int q=options; q; q &= q-1) {
            int v = first(q);
            uint64_t rest = todo & ~through[v];
            if (!rest) return bit(v);
            int s = cover(rest, available & ~adj[v], left-1);
            if (s) return s | bit(v);
        }
        return 0;
    }

    // A graph extending these triangles must break the current cover
    // by an extra edge. Partition extensions by the first such edge.
    // Mark earlier alternatives absent during the rest of this call.
    void extras(uint64_t todo) {
        ++tests;
        int s = cover(todo, bit(n)-1, limit);
        if (!s) throw runtime_error("graph without a small independent transversal");
        if (tight) return;
        int saved[18];
        for (int q=s; q; q &= q-1) {
            int a = first(q);
            saved[a] = blocked[a];
            for (int r=(q & (q-1)) & ~blocked[a]; r; r &= r-1) {
                int b = first(r);
                if (!compatible(a,b)) continue;
                adj[a] |= bit(b);
                adj[b] |= bit(a);
                extras(todo);
                adj[a] ^= bit(b);
                adj[b] ^= bit(a);
                blocked[a] |= bit(b);
            }
        }
        for (int q=s; q; q &= q-1) blocked[first(q)] = saved[first(q)];
    }

    // Finish one vertex at a time. Give unseen vertices consecutive
    // names as they are reached. The pairs at a vertex are disjoint
    // (two triangles sharing an edge contain a square), so take pairs
    // with a known endpoint first, then pairs of two new vertices.
    void extend(int done, int v, int used, int lo, int count) {
        if (adj[v]) {
            int rest = (bit(n)-1) ^ (done | bit(v));
            if (!rest) {
                ++leaves;
                extras((uint64_t(1) << count)-1);
            } else {
                // Start another component only after all named vertices
                // are complete. Among them prefer a most constrained one.
                int w = first(rest);
                for (int q=rest & (bit(used)-1); q; q &= q-1)
                    if (size_of(adj[first(q)]) > size_of(adj[w])) w = first(q);
                extend(done | bit(v), w, max(used,w+1), 0, count);
            }
        }
        int free = (bit(n)-1) & ~(done | bit(v) | adj[v]);
        for (int a=lo; a<=used && a<n-1; ++a) {
            if (!(free & bit(a)) || !compatible(v,a)) continue;
            for (int b=a+1; b<n && b<=max(used,a+1); ++b) {
                if (!(free & bit(b)) || !compatible(v,b) || !compatible(a,b)) continue;
                int mask = bit(v) | bit(a) | bit(b);
                triple[count] = mask;
                for (int u : {a,b,v}) {
                    adj[u] |= mask ^ bit(u);
                    through[u] |= uint64_t(1) << count;
                }
                extend(done, v, max(used,b+1), a+1, count+1);
                for (int u : {a,b,v}) {
                    adj[u] ^= mask ^ bit(u);
                    through[u] ^= uint64_t(1) << count;
                }
            }
        }
    }
};
}

int main(int argc, char** argv) {
    try {
        require(argc == 4, "usage: check_transversal INPUT.cnf VERTICES LIMIT");
        int n = stoi(argv[2]), k = stoi(argv[3]);
        require(3 <= n && n <= 18 && 1 <= k && k <= n, "unsupported dimensions");
        ifstream in(argv[1]);
        require(bool(in), "cannot open input");
        Search search{n,k,premises(Formula(in),n,k)};
        search.extend(0,0,1,0,0);
        require(search.leaves > 0, "empty enumeration");
        cout << "VERIFIED UNSAT " << n << " vertices " << k << " limit "
             << search.leaves << " triangle families " << search.tests << " graphs\n";
    } catch (const exception& e) {
        cerr << e.what() << '\n';
        return 1;
    }
}

// Replay an order-seven Latin proof. The signed cell map is a proposal.
// Prove the Latin axioms after unit propagation, project private selectors
// by exhaustive splitting, and check each row or column split in order.
#include "check_formula.hpp"
#include <array>
#include <bitset>
#include <map>
#include <numeric>
#include <set>

namespace {
using CNF = vector<Row>;
using Alternatives = vector<CNF>;
using Grid = array<int,49>;
using Perm = array<int,7>;
using Bits = bitset<5040>;

int cell(int x) { return (abs(x)-1)/7; }
int bit(int x) { return 1 << ((abs(x)-1)%7); }
int index_of(int line, int pos) { return line < 7 ? 7*line+pos : 7*pos+line-7; }

CNF reduce(const Formula& f, const Row& mapping) {
    Row fixed(f.nv+1);
    bool changed;
    do {
        changed = false;
        for (const Row& r : f.rows) {
            int n = 0, last = 0;
            for (int x : r) {
                if (fixed[abs(x)] == x) { n = 2; break; }
                if (!fixed[abs(x)]) { ++n; last = x; }
            }
            require(n, "unexpected root conflict");
            if (n == 1) {
                fixed[abs(last)] = last;
                changed = true;
            }
        }
    } while (changed);
    CNF rows;
    for (const Row& r : f.rows) {
        Row row;
        for (int x : r) {
            if (fixed[abs(x)] == x) { row.clear(); break; }
            if (fixed[abs(x)]) continue;
            int y = mapping[abs(x)];
            if (!y) y = 343+abs(x);
            row.push_back(x < 0 ? -y : y);
        }
        if (!row.empty()) rows.push_back(std::move(row));
    }
    return rows;
}

void project(const CNF& rows, Alternatives& result, int depth = 0) {
    require(depth < 64 && result.size() <= 64, "selector overflow");
    set<int> common;
    bool found = false;
    for (const Row& row : rows) {
        if (row.empty()) return;
        set<int> aux;
        for (int x : row) if (abs(x) > 343) aux.insert(abs(x));
        if (aux.empty()) continue;
        if (!found) common = aux;
        else {
            set<int> both;
            set_intersection(common.begin(), common.end(), aux.begin(), aux.end(),
                             inserter(both, both.end()));
            common.swap(both);
        }
        found = true;
    }
    if (!found) { result.push_back(rows); return; }
    require(!common.empty(), "no shared selector");
    for (int x : {*common.begin(), -*common.begin()}) {
        CNF next;
        for (const Row& row : rows) {
            if (find(row.begin(), row.end(), x) != row.end()) continue;
            Row r;
            for (int y : row) if (y != -x) r.push_back(y);
            next.push_back(std::move(r));
        }
        project(next, result, depth+1);
    }
}

// Propagate single-literal clauses on the current product of cell domains.
bool propagate(Grid& grid, const CNF& clauses) {
    bool changed;
    do {
        changed = false;
        for (const Row& row : clauses) {
            int open = 0;
            bool skip = false;
            for (int x : row) {
                int mask = grid[cell(x)], value = bit(x);
                if (x > 0 ? mask == value : !(mask & value)) { skip = true; break; }
                if ((mask & value) && mask != value) {
                    if (open) { skip = true; break; }
                    open = x;
                }
            }
            if (skip) continue;
            if (!open) return false;
            int& m = grid[cell(open)];
            m = open > 0 ? bit(open) : m & ~bit(open);
            changed = true;
        }
    } while (changed);
    return true;
}

struct Proof {
    Grid initial{};
    CNF primary;
    vector<Alternatives> groups;
    vector<Perm> perms;
    Bits valid[14], supports[7][7];
    Row trace;
    size_t nodes = 0;

    Proof(const Formula& f, istream& in) {
        string tag;
        int version, size;
        require(in >> tag >> version >> size && tag == "latin" && version == 1 &&
                size > 0 && size <= 2000000, "bad header");
        Row mapping(f.nv+1);
        for (int v = 1; v <= f.nv; ++v) {
            int& x = mapping[v];
            require(in >> x && x >= -343 && x <= 343, "bad cell map");
            if (x) {
                require(!(initial[cell(x)] & bit(x)), "duplicate cell literal");
                initial[cell(x)] |= bit(x);
            }
        }
        trace.resize(size);
        for (int& x : trace) require(in >> x && x >= 0 && x <= 14, "bad tree");
        require(!(in >> tag) && in.eof(), "extra instructions");
        CNF rows = reduce(f, mapping);
        Row parent(f.nv+344);
        iota(parent.begin(), parent.end(), 0);
        auto root = [&](int x) {
            while (parent[x] != x) x = parent[x];
            return x;
        };
        for (const Row& row : rows) {
            int first = 0;
            for (int x : row) if (abs(x) > 343) {
                if (first) parent[root(abs(x))] = root(first);
                else first = abs(x);
            }
        }
        map<int,CNF> components;
        set<Row> axioms;
        for (Row& row : rows) {
            int aux = 0;
            for (int x : row) if (abs(x) > 343) aux = root(abs(x));
            if (aux) components[aux].push_back(std::move(row));
            else {
                primary.push_back(row);
                sort(row.begin(), row.end());
                axioms.insert(row);
            }
        }
        for (int i = 0; i < 49; ++i) {
            Row cell_row;
            for (int j = 0; j < 7; ++j) if (initial[i] & (1 << j)) {
                int x = 7*i+j+1;
                for (int y : cell_row) require(axioms.count({-x,-y}), "missing cell exclusion");
                cell_row.push_back(x);
            }
            require(axioms.count(cell_row), "missing cell domain");
        }
        // Seven nonempty cells and coverage of seven symbols imply a
        // permutation. Values absent from the cell map are never assumed.
        for (int l = 0; l < 14; ++l) {
            for (int s = 0; s < 7; ++s) {
                Row row;
                for (int j = 0; j < 7; ++j) {
                    int i = index_of(l,j);
                    if (initial[i] & (1 << s)) row.push_back(7*i+s+1);
                }
                require(axioms.count(row), "missing symbol coverage");
            }
        }
        Perm p{0,1,2,3,4,5,6};
        do {
            for (int j = 0; j < 7; ++j) supports[j][p[j]].set(perms.size());
            perms.push_back(p);
        } while (next_permutation(p.begin(), p.end()));
        for (auto& mask : valid) mask.set();
        for (auto& entry : components) {
            int line = -1;
            for (int l = 0; l < 14 && line < 0; ++l) {
                bool inside = true;
                for (const Row& row : entry.second)
                    for (int x : row) if (abs(x) <= 343)
                        inside &= l < 7 ? cell(x)/7 == l : cell(x)%7 == l-7;
                if (inside) line = l;
            }
            Alternatives alts;
            project(entry.second, alts);
            if (line < 0) {
                groups.push_back(std::move(alts));
                continue;
            }
            Bits allowed;
            for (const CNF& leaf : alts) {
                Bits yes;
                yes.set();
                for (const Row& row : leaf) {
                    Bits hit;
                    for (int x : row) {
                        int pos = line < 7 ? cell(x)%7 : cell(x)/7;
                        const Bits& m = supports[pos][(abs(x)-1)%7];
                        hit |= x > 0 ? m : ~m;
                    }
                    yes &= hit;
                }
                allowed |= yes;
            }
            valid[line] &= allowed;
        }
    }

    bool filter(Grid& grid, int line, Bits& live) const {
        live = valid[line];
        for (int j = 0; j < 7; ++j) {
            int mask = grid[index_of(line,j)];
            if (mask == 127) continue;
            Bits allowed;
            for (int s = 0; s < 7; ++s) if ((mask >> s) & 1) allowed |= supports[j][s];
            live &= allowed;
            if (live.none()) return false;
        }
        for (int j = 0; j < 7; ++j) {
            int& mask = grid[index_of(line,j)];
            if (!(mask & (mask-1))) continue;
            for (int s = 0; s < 7; ++s)
                if ((mask & (1 << s)) && (live & supports[j][s]).none()) mask &= ~(1 << s);
        }
        return true;
    }

    bool close(Grid& grid) const {
        Grid before;
        do {
            before = grid;
            Bits live;
            for (int l = 0; l < 14; ++l) if (!filter(grid,l,live)) return false;
            if (!propagate(grid,primary)) return false;
            for (const Alternatives& alts : groups) {
                Grid possible{};
                for (const CNF& leaf : alts) {
                    Grid copy = grid;
                    if (propagate(copy,leaf))
                        for (int i = 0; i < 49; ++i) possible[i] |= copy[i];
                }
                if (possible[0] == 0) return false;
                grid = possible;
            }
        } while (grid != before);
        return true;
    }

    void verify(Grid grid, int depth = 0) {
        require(nodes < trace.size() && depth <= 7, "incomplete Latin tree");
        int line = trace[nodes++]-1;
        bool open = close(grid);
        if (line < 0) { require(!open, "unproved leaf " + to_string(nodes)); return; }
        Bits choices;
        require(open && filter(grid,line,choices) && choices.count() > 1, "invalid split");
        for (size_t i = 0; i < perms.size(); ++i) if (choices[i]) {
            Grid child = grid;
            for (int j = 0; j < 7; ++j) child[index_of(line,j)] = 1 << perms[i][j];
            verify(child, depth+1);
        }
    }
};
}

int main(int argc, char** argv) {
    try {
        require(argc == 3, "usage: check_latin CNF PROOF");
        ifstream input(argv[1]), trace(argv[2]);
        Formula f(input);
        Proof proof(f, trace);
        proof.verify(proof.initial);
        require(proof.nodes == proof.trace.size(), "unused subtree");
        cout << "s VERIFIED UNSAT (" << proof.nodes << " nodes)\n";
    } catch (const exception& e) {
        cerr << e.what() << '\n';
        return 1;
    }
}

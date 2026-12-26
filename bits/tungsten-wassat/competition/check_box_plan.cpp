// Independently project layered action clauses and enumerate the relaxed
// puzzle breadth first. Variable order suggests the domains only. Each
// implication used below must occur at every applicable time in the CNF.
#include "check_formula.hpp"
#include <set>

namespace {
using Mask = uint64_t;
Mask bit(int x) { return Mask(1) << x; }

struct Puzzle {
    const Formula& f;
    int h, boxes, cells, actions, flags, clear, end, vars, player;
    Mask pieces = 0, targets = 0;
    vector<set<int>> edges;
    vector<Row> push;

    // Time zero is the final state. A row from that layer can be
    // instantiated at all earlier steps by shifting each variable.
    void all(const Row& row, bool previous = false) const {
        for (int i = 0; i < h-previous; ++i) {
            Row copy;
            for (int x : row) copy.push_back(x > 0 ? x+i : x-i);
            f.axiom(copy);
        }
    }
    int id(int x) const { return 1+h*x; }
    int field(int v) const {
        require(v > 0 && (v-1)%h == 0, "expected a final-layer value");
        return (v-1)/h;
    }
    Row supports(int x, int lo, int hi) const {
        for (int c : f.occurs[f.nv-id(x)]) {
            const auto& row = f.rows[c];
            if (row.size() < 2 || row.front() != -id(x)) continue;
            Row s;
            for (size_t j = 1; j < row.size(); ++j) {
                int v = row[j];
                if (v < id(lo) || v >= id(hi) || (v-1)%h) break;
                s.push_back(field(v));
            }
            if (s.size()+1 == row.size()) {
                all(row);
                return s;
            }
        }
        throw runtime_error("missing support");
    }

    explicit Puzzle(const Formula& formula) : f(formula) {
        Row goals;
        actions = -1;
        for (const auto& row : f.rows) {
            if (row.size() == 1 && row[0] > 0) goals.push_back(row[0]);
            if (row.size() > 2 && actions == -1) actions = -row[0];
        }
        boxes = int(goals.size());
        require(2 <= boxes && boxes <= 30, "bad goals");
        h = (goals[1]-goals[0])/2;
        require(3 <= h && h <= 64 && f.nv%h == 0, "bad horizon");
        vars = f.nv/h;
        flags = field(goals[0]);
        require(actions > 0 && actions%h == 0, "bad actions");
        actions = actions/h-1;
        cells = (flags-actions)/(boxes+1);
        require(0 < actions && boxes < cells && cells <= 55 &&
                flags == actions+cells*(boxes+1), "bad layout");
        clear = flags+2*boxes;
        end = clear+2*cells;
        require(vars-end >= end-actions && vars <= 16000, "missing transitions");
        for (int i = 0; i < boxes; ++i) f.axiom({id(flags+2*i)});
        edges.resize(cells);
        push.assign(cells,Row(cells,-1));
        decode();
    }

    void decode() {
        // A predecessor test absent at the initial boundary must be
        // replaced by a unit excluding the transition if the test fails.
        vector<bool> blocked(vars), initial(end);
        for (const auto& r : f.rows)
            if (r.size() == 1 && r[0] < 0 && (-r[0])%h == 0) blocked[-r[0]/h-1] = true;
        for (int x = actions; x < end;) {
            int width = x < flags ? cells : 2;
            int at = -1;
            for (int j = 0; j < width; ++j) {
                for (int k = 0; k < j; ++k) all({-id(x+j),-id(x+k)});
                if (!blocked[vars-end+x+j]) {
                    require(at == -1, "multiple initial values");
                    at = j;
                }
            }
            require(at != -1, "missing initial value");
            initial[x+at] = true;
            if (x == actions) player = at;
            else if (x < flags) {
                require(!((pieces|bit(player)) & bit(at)), "overlap");
                pieces |= bit(at);
            } else if (x < clear) require(at == 1, "initial goal");
            else require(at == bool((pieces|bit(player)) & bit((x-clear)/2)), "bad occupancy");
            x += width;
        }

        vector<int> before(vars,-1), after(vars,-1);
        vector<set<int>> effects(actions);
        for (int t = end; t < vars; ++t) {
            for (int y : f.implies[f.nv+id(t)]) {
                if (y < id(actions) || y >= id(end)) continue;
                if ((y-1)%h == 0) after[t] = field(y);
                if ((y-1)%h == 1) before[t] = field(y-1);
            }
            require(after[t] >= 0, "no effect");
            all({-id(t),id(after[t])});
            if (before[t] >= 0) {
                all({-id(t),id(before[t])+1},true);
                require(initial[before[t]] || blocked[t], "missing initial exclusion");
            }
            if (before[t] == after[t]) continue;
            for (int a : supports(t,0,actions)) {
                all({-id(a),id(t)});
                effects[a].insert(t);
            }
        }
        for (int x = actions; x < end; ++x)
            for (int t : supports(x,end,vars)) require(after[t] == x, "wrong support");

        // A true fact either persists or has an action witness. Actions
        // must agree on the player move. A push and a walk require
        // opposite occupancy, and all pushes agree on the destination.
        for (const auto& list : effects) {
            set<pair<int,int>> arcs;
            int u = -1, v = -1, box = -1, w = -1;
            for (int t : list) {
                int x = before[t], y = after[t];
                arcs.emplace(x,y);
                if (y < actions+cells) {
                    u = x-actions; v = y-actions;
                } else if (y < flags) {
                    box = (y-actions)/cells;
                    w = (y-actions)%cells;
                }
            }
            require(u >= 0 && u < cells && u != v && v >= 0, "bad player move");
            int dest = w < 0 ? v : w;
            set<pair<int,int>> expected{{actions+u,actions+v},{-1,clear+2*u},
                                        {clear+2*dest,clear+2*dest+1}};
            if (w >= 0) {
                require(w != u && w != v && (push[u][v] < 0 || push[u][v] == w), "bad push");
                push[u][v] = w;
                expected.emplace(actions+box*cells+v,actions+box*cells+w);
                int flag = flags+2*(box-1);
                if (arcs.count({-1,flag})) targets |= bit(w);
                else ++flag;
                expected.emplace(-1,flag);
            }
            require(expected == arcs, "unexpected action");
            edges[u].insert(v);
        }
    }

    void verify() const {
        Row distance(cells,cells);
        for (int i = 0; i < cells; ++i) if (targets & bit(i)) distance[i] = 0;
        for (int r = 0; r < cells; ++r)
            for (const auto& from : push)
                for (int i = 0; i < cells; ++i)
                    if (from[i] >= 0) distance[i] = min(distance[i],1+distance[from[i]]);
        // Removing an idle step or a loop cannot lengthen a shortest
        // solution. Keep only the last two frontiers for loop detection.
        vector<Mask> layer{(pieces<<6)|Mask(player)}, previous;
        for (int depth = 0; depth <= h && !layer.empty(); ++depth) {
            vector<Mask> next;
            for (Mask key : layer) {
                Mask board = key >> 6;
                require(board & ~targets, "goal reachable");
                int u = key & 63;
                for (int v : edges[u]) {
                    Mask child = board;
                    if (board & bit(v)) {
                        int w = push[u][v];
                        if (w < 0 || (board & bit(w))) continue;
                        child ^= bit(v)|bit(w);
                    }
                    int need = 0;
                    for (Mask z = child; z; z &= z-1) need += distance[__builtin_ctzll(z)];
                    if (depth+1+need <= h) next.push_back((child<<6)|Mask(v));
                }
            }
            sort(next.begin(),next.end());
            next.erase(unique(next.begin(),next.end()),next.end());
            vector<Mask> fresh;
            set_difference(next.begin(),next.end(),previous.begin(),previous.end(),back_inserter(fresh));
            previous.swap(layer);
            layer.swap(fresh);
        }
    }
};
}

int main(int argc, char** argv) {
    try {
        require(argc == 2, "usage: check_box_plan CNF");
        ifstream in(argv[1]);
        Formula f(in);
        Puzzle puzzle(f);
        puzzle.verify();
        cout << "s VERIFIED UNSAT (" << puzzle.boxes << " boxes, " << puzzle.h << " steps)\n";
    } catch (const exception& e) {
        cerr << e.what() << '\n';
        return 1;
    }
}

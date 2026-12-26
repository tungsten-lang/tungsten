// Replay an inferred multi-mode project certificate without a job file.
// Every admissible model projects to the relaxation checked below.
#include "check_propagation.hpp"
#include <array>
#include <map>
#include <unordered_set>

namespace {
using Pattern = uint64_t;
using Cost = int64_t;

struct Mode { int duration, x, y; Cost price = 0; };
struct Job {
    int first, last, origin, active, width, succ, pred = 0, shortest = 65;
    Mode modes[3];
};

// A ternary decision diagram maps mode choices to sufficient conditions
// for Horn consequences. Terminals 0 and 1 mean false and true.
struct Diagram {
    using Node = array<int,4>;
    vector<Node> nodes{{31,0,0,0},{31,1,1,1}};
    map<Node,int> ids;
    map<array<int,3>,int> memo;

    int make(Node node) {
        if (node[1] == node[2] && node[2] == node[3]) return node[1];
        auto p = ids.emplace(node, int(nodes.size()));
        if (p.second) nodes.push_back(node);
        return p.first->second;
    }
    int combine(int a, int b, bool either) {
        if (a > b) swap(a,b);
        if (a == b) return a;
        if (a < 2) return a == int(either) ? a : b;
        array<int,3> key{a,b,either};
        auto it = memo.find(key);
        if (it != memo.end()) return it->second;
        int level = min(nodes[a][0], nodes[b][0]);
        Node n{level,0,0,0};
        for (int k = 1; k <= 3; ++k) {
            int x = nodes[a][0] == level ? nodes[a][k] : a;
            int y = nodes[b][0] == level ? nodes[b][k] : b;
            n[k] = combine(x,y,either);
        }
        return memo[key] = make(n);
    }
};

struct Proof {
    Propagation up;
    istream& in;
    int n, horizon, first, cap_x, cap_y, root_x, root_y;
    vector<Job> jobs;
    Cost u, v, ceiling = 0;
    unordered_set<Pattern> allowed;
    Row trace, finish, mode;
    size_t nodes = 0;
    map<Row, vector<array<int,3>>> closed;

    // Version 2 omits the per-event reasons. Recompute the whole tree
    // with a bounded transposition table. A hash collision only evicts
    // an old entry, since the waiting set and running modes and times
    // must match exactly before a completed subtree is reused.
    struct Entry {
        uint64_t running;
        int waiting, time, x, y;
    };
    vector<Entry> cache;

    int number(int lo, int hi) {
        int x;
        require(in >> x && lo <= x && x <= hi, "invalid project field");
        return x;
    }
    Proof(const Formula& f, istream& stream) : up(f), in(stream) {
        string tag;
        require(in >> tag && tag == "project", "bad project header");
        int version = number(1,2);
        n = number(1,30);
        horizon = number(1,64);
        first = number(1,f.nv-3*n+1);
        cap_x = number(0,1024); cap_y = number(0,1024);
        root_x = number(first+3*n,f.nv); root_y = number(first+3*n,f.nv);
        jobs.resize(n);
        for (int i = 0; i < n; ++i) {
            Job& j = jobs[i];
            j.first = number(1,f.nv); j.last = number(j.first,min(f.nv,j.first+63));
            j.origin = number(0,horizon-1); j.active = number(1,f.nv);
            j.width = number(1,horizon-j.origin);
            require(j.active+3*j.width-1 <= f.nv, "activity outside formula");
            j.succ = number(0,(1<<n)-1);
            require(!(j.succ & ((2<<i)-1)), "backwards edge");
            for (auto& m : j.modes) {
                m.duration = number(1,horizon);
                j.shortest = min(j.shortest,m.duration);
                m.x = number(0,1024); m.y = number(0,1024);
            }
        }
        for (int i = n-1; i >= 0; --i)
            for (auto& m : jobs[i].modes) m.price = number(0,100000000);
        u = number(0,100000000); v = number(0,100000000);
        int count = number(1,65536);
        while (count--) {
            Pattern mask;
            require(in >> mask && mask < (Pattern(1) << (2*n)) && allowed.insert(mask).second,
                    "bad simultaneous pattern");
        }
        require(allowed.count(0), "missing empty pattern");
        for (Pattern mask : allowed) {
            Cost sum = 0;
            for (int i = 0; i < n; ++i) {
                int k = (mask >> (2*i)) & 3;
                if (k) {
                    require(allowed.count(mask ^ (Pattern(k) << (2*i))), "missing subpattern");
                    sum += jobs[n-1-i].modes[k-1].price;
                }
            }
            ceiling = max(ceiling,sum);
        }
        if (version == 1) {
            trace.resize(number(1,2000000));
            for (int& reason : trace) reason = number(0,3);
        } else {
            cache.resize(1<<21);
        }
        require(!(in >> tag) && in.eof(), "extra project data");
    }

    bool impossible(const Row& assumptions) {
        size_t mark = up.trail.size();
        bool possible = true;
        for (int x : assumptions) possible &= up.push(x);
        possible = possible && up.propagate(mark);
        up.restore(mark);
        return !possible;
    }
    void starts() {
        for (int i = 0; i < n; ++i) {
            const Job& j = jobs[i];
            int m = first+3*i;
            require(up.conflict({-m,-m-1,-m-2}), "missing mode");
            for (int k = 0; k < 3; ++k)
                require(up.conflict({m+k,m+(k+1)%3}), "multiple modes");
            for (int x = j.first; x < j.last; ++x)
                require(up.conflict({x,-x-1}), "nonmonotone start");
            for (int x = j.first; x <= j.last+1; ++x) for (int k = 0; k < 3; ++k) {
                Row assume{m+k};
                if (x > j.first) assume.push_back(1-x);
                if (x <= j.last) assume.push_back(x);
                int end = x-j.first+j.modes[k].duration;
                if (end > j.width) {
                    require(impossible(assume), "activity past horizon");
                    continue;
                }
                for (int t = x-j.first; t < end; ++t) {
                    assume.push_back(-(j.active+k*j.width+t));
                    require(impossible(assume), "unproved activity");
                    assume.pop_back();
                }
                for (int b = i+1; b < n; ++b) if ((j.succ >> b) & 1) {
                    const Job& other = jobs[b];
                    int early = other.first+j.origin+end-1-other.origin;
                    if (early < other.first) continue;
                    Row test = assume;
                    if (early <= other.last) test.push_back(early);
                    require(impossible(test), "unproved precedence");
                }
            }
        }
    }
    void budgets() {
        Diagram d;
        // Track sufficient conditions for signed consequences. In a
        // decision diagram, falsifying a child and selecting a mode
        // falsifies its parent. In a totalizer, overflow is positive.
        int zero = up.f.nv, low = first+3*n;
        Row forced(2*zero+1);
        for (int i = 0; i < 3*n; ++i)
            forced[zero+first+i] = d.make({i/3, i%3==0, i%3==1, i%3==2});
        auto imply = [&](int z, const Row& row) {
            int term = 1;
            for (int x : row) if (x != z) {
                term = d.combine(term, forced[zero-x], false);
                if (!term) return;
            }
            int& result = forced[zero+z];
            result = d.combine(result,term,true);
        };
        if (up.get(root_x) > 0 || up.get(root_y) > 0) {
            // Read the original clauses in emission order, independently
            // of the polarity guesses used by the solver.
            for (const Row& row : up.f.rows) if (row.size() >= 2) {
                for (int x : row) if (x >= low) imply(x,row);
                if (row.back() <= -low) imply(row.back(),row);
            }
        } else {
            for (int z = low; z <= max(root_x,root_y); ++z)
                for (int r : up.f.occurs[zero+z]) imply(z,up.f.rows[r]);
        }
        for (int axis : {0,1}) {
            int root = axis ? root_y : root_x;
            if (up.get(root) > 0) root = -root;
            require(up.conflict({root}), "overflow root not excluded");
            // Maximize the total cost among paths avoiding the forbidden
            // terminal. A skipped job can independently use any mode.
            Row best(d.nodes.size(),-1000000);
            best[0] = 0;
            for (int i = n-1; i >= 0; --i) {
                const Row suffix = best;
                for (size_t z = 0; z < best.size(); ++z) {
                    const auto& node = d.nodes[z];
                    if (node[0] < i) continue;
                    int value = -1000000;
                    for (int k = 0; k < 3; ++k) {
                        auto& m = jobs[i].modes[k];
                        value = max(value, (axis ? m.y : m.x) + suffix[node[0] == i ? node[k+1] : z]);
                    }
                    best[z] = value;
                }
            }
            require(best[forced[zero+root]] <= (axis ? cap_y : cap_x), "unproved project budget");
        }
    }

    // Every missing simultaneous set must have no common slot. Exclude
    // comparable jobs by precedence and the remaining omissions by UP.
    void cover(int from, int lo, int hi, Pattern mask, int successors, Row& active) {
        if (!allowed.count(mask)) {
            for (int t = lo; t < hi; ++t) {
                Row test;
                for (int x : active) test.push_back(x+t);
                require(impossible(test), "possible pattern omitted");
            }
            return;
        }
        for (int i = from; i < n; ++i) if (!(successors & (1<<i))) {
            const Job& j = jobs[i];
            int a = max(lo,j.origin), b = min(hi,j.origin+j.width);
            if (a >= b) continue;
            for (int k = 0; k < 3; ++k) {
                active.push_back(j.active+k*j.width-j.origin);
                cover(i+1,a,b,mask | (Pattern(k+1) << (2*(n-1-i))),successors | j.succ,active);
                active.pop_back();
            }
        }
    }

    // Work backwards from the deadline after checking the projection.
    // A leftmost feasible schedule starts only at completion events.
    // Starting a ready job before skipping it gives the earlier branch
    // priority, including when replaying a dominance claim.
    void pick(int t, int waiting, int ready, int next, Pattern active, Pattern previous,
              int ended, int x, int y) {
        while (ready) {
            int i = __builtin_ctz(ready);
            ready &= ready-1;
            const Job& j = jobs[i];
            for (int k = 0; k < 3; ++k) {
                const Mode& m = j.modes[k];
                int done = t+m.duration;
                Pattern add = Pattern(k+1) << (2*i);
                if (!allowed.count(active | add) || done > horizon ||
                    x+m.x > cap_x || y+m.y > cap_y) continue;
                if (previous && !(j.pred & ended) && allowed.count(previous | add)) continue;
                finish[i] = done; mode[i] = k;
                pick(t,waiting^(1<<i),ready,min(next,done),active|add,previous,ended,x+m.x,y+m.y);
                finish[i] = 0;
            }
        }
        if (next <= horizon) event(next,waiting,active,x,y);
    }

    void event(int t, int waiting, Pattern previous, int x, int y) {
        bool replay = !trace.empty();
        require(waiting && (!replay || nodes < trace.size()), "feasible schedule or missing node");
        int op = replay ? trace[nodes] : 0;
        ++nodes;
        int next = horizon+1, busy = waiting, ready = 0, ended = 0;
        Pattern active = 0;
        Row key;
        if (replay) key.push_back(waiting);
        uint64_t running = 0;
        int count = 0;
        Cost lower = u*(x-cap_x) + v*(y-cap_y);
        for (int i = 0; i < n; ++i) {
            if (finish[i] == t) ended |= 1 << i;
            if (finish[i] <= t) continue;
            next = min(next,finish[i]);
            busy |= 1 << i;
            // A nonzero code is at most 65*89+64, fitting in 13 bits.
            int code = 65*(3*i+mode[i])+finish[i]-t;
            if (replay) key.push_back(code);
            if (++count <= 4) running = (running << 13) | code;
            active |= Pattern(mode[i]+1) << (2*i);
            lower += (finish[i]-t)*jobs[i].modes[mode[i]].price;
        }
        if (op == 3) {
            for (auto old : closed[key])
                if (old[0] <= t && old[1] <= x && old[2] <= y) return;
            throw runtime_error("invalid dominance");
        }
        Entry* slot = nullptr;
        if (!replay && count <= 4) {
            uint64_t hash = (running ^ (running >> 26) ^ waiting) * 0x9e3779b97f4a7c15ULL;
            slot = &cache[hash >> 43];
            if (slot->waiting == waiting && slot->running == running &&
                slot->time <= t && slot->x <= x && slot->y <= y) return;
        }
        int lo[30], hi[30];
        fill_n(lo,n,t);
        fill_n(hi,n,horizon);
        for (int i = 0; i < n; ++i) if ((waiting >> i) & 1) {
            int pred = jobs[i].pred & busy;
            if (!pred) ready |= 1 << i;
            for (; pred; pred &= pred-1) {
                int p = __builtin_ctz(pred);
                lo[i] = max(lo[i], finish[p] ? finish[p] : lo[p]+jobs[p].shortest);
            }
        }
        bool clash = false;
        for (int i = n-1; i >= 0; --i) if ((waiting >> i) & 1) {
            for (int s = jobs[i].succ; s; s &= s-1) {
                int j = __builtin_ctz(s);
                hi[i] = min(hi[i],hi[j]-jobs[j].shortest);
            }
            Cost best = INT64_MAX;
            for (const auto& m : jobs[i].modes)
                if (lo[i]+m.duration <= hi[i]) best = min(best, m.price*m.duration+u*m.x+v*m.y);
            if (best == INT64_MAX) clash = true;
            else lower += best;
        }
        if (!replay && (clash || lower > ceiling*(horizon-t))) return;
        if (op == 1) { require(clash, "false timing cut"); return; }
        if (op == 2) { require(lower > ceiling*(horizon-t), "false price cut"); return; }
        pick(t,waiting,ready,next,active,previous,ended,x,y);
        if (replay) closed[key].push_back({t,x,y});
        if (slot) *slot = {running,waiting,t,x,y};
    }

    void verify() {
        starts();
        budgets();
        for (int i = n-1; i >= 0; --i)
            for (int j = i+1; j < n; ++j)
                if ((jobs[i].succ >> j) & 1) jobs[i].succ |= jobs[j].succ;
        Row active;
        cover(0,0,horizon,0,0,active);
        reverse(jobs.begin(),jobs.end());
        for (int j = 0; j < n; ++j) {
            int old = jobs[j].succ;
            jobs[j].succ = 0;
            for (int i = 0; i < j; ++i) if ((old >> (n-1-i)) & 1) {
                jobs[i].succ |= 1<<j;
                jobs[j].pred |= 1<<i;
            }
        }
        finish.resize(n); mode.resize(n);
        event(0,(1<<n)-1,0,0,0);
        require(trace.empty() || nodes == trace.size(), "unused event");
    }
};
}

int main(int argc, char** argv) {
    try {
        require(argc == 3, "usage: check_project CNF PROOF");
        ifstream input(argv[1]), trace(argv[2]);
        Formula f(input);
        Proof proof(f,trace);
        proof.verify();
        cout << "s VERIFIED UNSAT (" << proof.allowed.size() << " patterns, " << proof.nodes << " events)\n";
    } catch (const exception& e) {
        cerr << e.what() << '\n';
        return 1;
    }
}

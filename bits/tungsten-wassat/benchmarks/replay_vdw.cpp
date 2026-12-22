// Replay a red/blue coloring proof from verify_vdw.cpp. Each little-endian
// 16-bit token selects a blue progression. It must contain a red site.
// Children cover the rightmost red choice in decreasing order. With no
// eligible site the token is a contradiction. 65535 in the root file
// delegates one entire subtree to the next numbered file.
#include <algorithm>
#include <array>
#include <atomic>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <set>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

namespace {
using namespace std;
constexpr int bound = 192;
using Row = vector<int>;
using Triple = array<int, 3>;
using Mask = array<uint64_t, 3>;

bool has(const Mask& s, int i) { return (s[i/64] >> (i%64)) & 1; }
void mark(Mask& s, int i) { s[i/64] |= uint64_t{1} << (i%64); }

struct State {
    Mask red{}, blocked{};
};

struct Rules {
    vector<Triple> forbid[bound];
    vector<Row> splits;
    Rules(const string& path, int n, int k, int width) {
        ifstream input(path);
        string p, cnf;
        int vars, count;
        if (!(input >> p >> cnf >> vars >> count) || p != "p" || cnf != "cnf" ||
            (vars != n && vars != 2*n) || count <= 0) throw runtime_error("invalid header");
        set<Row> clauses;
        for (int i=0; i<count; ++i) {
            Row row;
            int x;
            while (input >> x && x) {
                if (x < -vars || x > vars) throw runtime_error("bad literal");
                row.push_back(x);
            }
            if (!input) throw runtime_error("truncated CNF");
            sort(row.begin(), row.end());
            clauses.insert(row);
        }
        if (input >> p) throw runtime_error("extra input");
        auto need = [&](Row row) {
            sort(row.begin(), row.end());
            if (!clauses.count(row)) throw runtime_error("missing premise");
        };
        if (vars == 2*n) {
            for (int i=0; i<n; ++i) need({2*i+1, 2*i+2});
        }
        for (int i=0; i<n; ++i) for (int d=1; i+(width-1)*d<n; ++d) {
            Row row;
            for (int j=0; j<width; ++j) {
                int site=i+d*j;
                row.push_back(vars == n ? site+1 : -1-2*site);
            }
            need(row);
            for (int j=0; j<width; ++j) {
                // With width three, point(3) is the red site just marked.
                auto point = [&](int r) { return i+d*((j+r)%width); };
                forbid[point(0)].push_back({point(1), point(2), point(3)});
            }
        }
        // Decode the generator's numbering. No step relies on its search
        // heuristic, bitset representation or propagation decisions.
        for (int d=1; (k-1)*d<n; ++d) {
            int m=n-(k-1)*d;
            for (int r=0; r<m; ++r) {
                int start=m/2 + (r%2 == 0 ? r/2 : -1-r/2);
                Row row, sites;
                for (int j=k-1; j>=0; --j) {
                    sites.push_back(start+d*j);
                    row.push_back(vars == n ? -1-sites.back() : -2-2*sites.back());
                }
                need(row);
                splits.push_back(sites);
            }
        }
    }
};

struct Replay {
    const Rules& rules;
    ifstream file;
    vector<State>* children;
    uint64_t nodes = 0;

    void visit(State s) {
        int lo=file.get(), hi=file.get();
        if (lo<0 || hi<0) throw runtime_error("incomplete trace");
        unsigned index=lo+256*hi;
        if (index==65535 && children) {
            children->push_back(s);
            return;
        }
        if (index>=rules.splits.size()) throw runtime_error("bad split");
        const Row& choices=rules.splits[index];
        ++nodes;
        for (int x : choices)
            if (has(s.red,x)) throw runtime_error("split already satisfied");
        for (int x : choices) {
            if (has(s.blocked,x)) continue;
            mark(s.blocked,x);
            State next=s;
            mark(next.red,x);
            for (auto [a,b,c] : rules.forbid[x]) {
                if (has(next.red,a)) {
                    if (has(next.red,b)) mark(next.blocked,c);
                    if (has(next.red,c)) mark(next.blocked,b);
                } else if (has(next.red,b) && has(next.red,c)) mark(next.blocked,a);
            }
            visit(next);
        }
    }

    uint64_t check(State s) {
        visit(s);
        if (file.get()!=EOF || file.bad()) throw runtime_error("extra or unreadable trace data");
        return nodes;
    }
};
}

int main(int argc, char** argv) try {
    if (argc!=6 && argc!=7) throw runtime_error("expected CNF n blue_width threads trace-directory [red_width]");
    int width=argc==7 ? stoi(argv[6]) : 4;
    if (width!=3 && width!=4) throw runtime_error("unsupported red width");
    int n=stoi(argv[2]), k=stoi(argv[3]), threads=stoi(argv[4]);
    if (n<4 || n>bound || k<3 || k>n || threads<1 || threads>64)
        throw runtime_error("unsupported dimensions");
    filesystem::path dir=argv[5];
    Rules rules(argv[1],n,k,width);
    vector<State> pending;
    Replay root{rules, ifstream(dir/"root",ios::binary), &pending};
    atomic<uint64_t> nodes{root.check(State{})};
    atomic<size_t> next{0}, done{0};
    atomic<bool> failed{false};
    vector<thread> pool;
    for (int i=0; i<threads; ++i) pool.emplace_back([&] {
        try {
            while (!failed) {
                size_t id=next++;
                if (id>=pending.size()) break;
                Replay sub{rules, ifstream(dir/to_string(id),ios::binary), nullptr};
                nodes+=sub.check(pending[id]);
                ++done;
            }
        } catch (const exception&) { failed=true; }
    });
    for (auto& worker:pool) worker.join();
    if (failed || done!=pending.size()) throw runtime_error("subtree verification failed");
    cout << "s VERIFIED UNSAT (" << nodes << " nodes, " << done << " subtrees)\n";
    return 0;
} catch (const exception& e) {
    cerr << e.what() << '\n';
    return 1;
}

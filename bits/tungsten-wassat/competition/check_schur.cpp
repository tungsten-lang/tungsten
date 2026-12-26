// A model must supply a color at every position. Reconstruct the ordered
// domains and check all addition constraints, allowing stronger clauses.
// Then search the larger problem with only the fifth-color delay retained.
#include "check_formula.hpp"
#include <array>
#include <atomic>
#include <set>
#include <thread>

namespace {
using Prefix = array<uint64_t,4>;
using Bits = unsigned __int128;

pair<int,int> recover(const Formula& f) {
    vector<Row> domains{{}, {-1}, {0,-1}};
    set<Row> forbid;
    for (Row r : f.rows) {
        if (*min_element(r.begin(), r.end()) > 0) {
            if (r.size() == 3) continue; // surplus symmetry breaking
            if (domains.size() == 4 && r.size() == 2) r.insert(r.begin()+1,0);
            require(r.size() <= 5, "large domain");
            domains.push_back(r);
        } else if (*max_element(r.begin(), r.end()) < 0) {
            for (int& x : r) x = -x;
            sort(r.begin(), r.end());
            forbid.insert(r);
        }
    }
    int n = int(domains.size())-1, h = n;
    for (int x = 1; x <= n; ++x) {
        if (domains[x].size() == 5) h = min(h,x-1);
        domains[x].resize(5);
    }
    require(h >= 4 && h <= 44 && n > h && n-h < 128, "unsupported dimensions");
    for (int z = 2; z <= n; ++z) for (int x = 1; 2*x <= z; ++x) for (int c = 0; c < 5; ++c) {
        Row r{domains[x][c],domains[z-x][c],domains[z][c]};
        if (find(r.begin(),r.end(),0) != r.end()) continue;
        sort(r.begin(),r.end());
        r.erase(remove(r.begin(),r.end(),-1),r.end());
        r.erase(unique(r.begin(),r.end()),r.end());
        bool ok = forbid.count(r);
        if (r.size() == 3) for (int j = 0; j < 3; ++j) {
            Row pair = r;
            pair.erase(pair.begin()+j);
            if (forbid.count(pair)) ok = true;
        }
        require(ok,"uncovered sum ending at " + to_string(z));
    }
    return {n,h};
}

// Enumerate restricted-growth strings. Test a prospective sum against
// earlier members using both a forward and a reflected copy of each set.
void prefixes(int x, int h, int used, Prefix& p, Prefix& mirror, vector<Prefix>& out) {
    if (x > h) { out.push_back(p); return; }
    for (int c = 0; c < min(used+1,4); ++c) {
        if (p[c] & (mirror[c] >> (63-x))) continue;
        uint64_t a = uint64_t(1)<<x, b = uint64_t(1)<<(63-x);
        p[c] |= a; mirror[c] |= b;
        prefixes(x+1,h,max(used,c+1),p,mirror,out);
        p[c] ^= a; mirror[c] ^= b;
    }
}

int first(Bits w) {
    auto lo = uint64_t(w);
    return lo ? __builtin_ctzll(lo) : 64+__builtin_ctzll(uint64_t(w>>64));
}

struct Search {
    int n, start;
    Bits open[5], occupied[5]{}, reflected[5]{}, edges[5][128];
    uint64_t nodes = 0;
    Search(int n, int h) : n(n), start(h+1) {}

    bool extend(Bits rest) {
        if (!rest) return true;
        ++nodes;
        Bits a=open[0], b=open[1], c=open[2], d=open[3], e=open[4];
        Bits some = a|b|c|d;
        if (rest & ~(some|e)) return false;
        Bits pair = (a&b)|(c&d)|((a|b)&(c|d));
        Bits singletons = rest & ~(pair|(some&e));
        Bits choices = singletons;
        if (!choices) {
            Bits triple = ((a&b)&(c|d))|((c&d)&(a|b));
            choices = rest & ~(triple|(pair&e));
            if (!choices) choices = rest & ~((a&b&c&d)|(triple&e));
            if (!choices) choices = rest;
            if (choices & ~e) choices &= ~e;
        }
        int i = first(choices), x=start+i;
        Bits bit = Bits(1)<<i, rev = Bits(1)<<(127-i);
        for (int k=4; k>=0; --k) if (open[k]&bit) {
            Bits saved = open[k], members=occupied[k];
            Bits blocked = edges[k][i];
            if (x<128) blocked |= (members<<x) | (members>>x);
            if (i>=start) blocked |= reflected[k]>>(127+start-i);
            open[k] &= ~blocked;
            occupied[k] |= bit; reflected[k] |= rev;
            if (extend(rest^bit)) return true;
            occupied[k] ^= bit; reflected[k] ^= rev;
            open[k] = saved;
        }
        return false;
    }

    bool check(const Prefix& p) {
        Bits all = (Bits(1)<<(n-start+1))-1;
        for (int c=0;c<5;c++) {
            uint64_t v = c==4 ? 0 : p[c];
            Bits sums = 0;
            for (auto m=v; m; m&=m-1) sums |= Bits(v)<<__builtin_ctzll(m);
            open[c] = all & ~(sums>>start);
            for (int x=start; x<=n; ++x) {
                int i=x-start;
                Bits block = Bits(v)<<i;
                for (auto m=v; m; m&=m-1) {
                    int y=__builtin_ctzll(m);
                    if (y<=i) block |= Bits(1)<<(i-y);
                }
                if (2*x<=n) block |= Bits(1)<<(2*x-start);
                if (x%2==0 && x/2>=start) block |= Bits(1)<<(x/2-start);
                edges[c][i]=block;
            }
        }
        return !extend(all);
    }
};
}

int main(int argc,char** argv) try {
    require(argc==2 || argc==3,"check_schur INPUT [WORKERS]");
    int threads = argc==3 ? stoi(argv[2]) : 1;
    require(threads>0 && threads<=32,"bad worker count");
    ifstream in(argv[1]);
    const auto dimensions = recover(Formula(in));
    const int n = dimensions.first, h = dimensions.second;
    Prefix p{}, mirror{};
    vector<Prefix> todo;
    prefixes(1,h,0,p,mirror,todo);
    cerr<<"n="<<n<<" prefix="<<h<<" cases="<<todo.size()<<endl;
    atomic<size_t> ticket{0};
    atomic<uint64_t> nodes{0};
    atomic<bool> found{false};
    vector<thread> pool;
    for (int k=0;k<threads;k++) pool.emplace_back([&,n,h] {
        Search s(n,h);
        while (!found) {
            size_t i=ticket++;
            if (i>=todo.size()) break;
            if (i && i%25000==0) cerr<<"scheduled "<<i<<endl;
            if (!s.check(todo[i])) found=true;
        }
        nodes+=s.nodes;
    });
    for (auto& worker:pool) worker.join();
    require(!found,"relaxation has a coloring");
    cout<<"VERIFIED UNSAT "<<todo.size()<<" prefixes "<<nodes<<" tail nodes\n";
    return 0;
} catch (const exception& ex) {
    cerr<<ex.what()<<"\n";
    return 1;
}

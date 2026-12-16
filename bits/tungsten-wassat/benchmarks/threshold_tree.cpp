// Generate or replay a tree for the monotone relaxation in threshold_proof.py.
// Each byte names a seed to include/exclude, or a leaf bound. Closure over
// arbitrarily many rounds overestimates the permitted finite-round spread.
#include <cstdint>
#include <fstream>
#include <filesystem>
#include <iostream>
#include <stdexcept>
#include <string>

namespace {
using Sites = unsigned __int128;
Sites bit(int i) { return Sites(1) << i; }
int first(Sites x) {
    return uint64_t(x) ? __builtin_ctzll(x) : 64+__builtin_ctzll(x>>64);
}
int count(Sites x) { return __builtin_popcountll(x)+__builtin_popcountll(x>>64); }

struct Network {
    Sites all, neighbors[126]{};
    int n, cap, target, threshold[126];
    Network() {
        if (!(std::cin >> n >> cap >> target) || cap<0 || cap>=target || target>n || n>126)
            throw std::runtime_error("bad bounds");
        all = bit(n)-1;
        for (int i=0; i<n; ++i) {
            int size;
            if (!(std::cin >> threshold[i] >> size) || threshold[i]<1 || threshold[i]>size || size>=n)
                throw std::runtime_error("bad threshold");
            for (int j=0; j<size; ++j) {
                int v;
                if (!(std::cin >> v) || v<0 || v>=n || v==i || (neighbors[i] & bit(v)))
                    throw std::runtime_error("bad neighbor");
                neighbors[i] |= bit(v);
            }
        }
    }
    int need(int i, Sites reached) const {
        return threshold[i]-count(neighbors[i] & reached);
    }
    Sites closure(Sites reached) const {
        Sites old;
        do {
            old = reached;
            for (Sites rest=all ^ old; rest; rest &= rest-1) {
                int i=first(rest);
                if (need(i,reached)<=0) reached |= bit(i);
            }
        } while (old!=reached);
        return reached;
    }
    // A seed with exactly one missing predecessor can be replaced by
    // that predecessor. Remove sequentially to retain a representative
    // even for cyclic dependencies.
    Sites candidates(Sites reached, Sites available) const {
        available &= ~reached;
        for (Sites x=available; x; x &= x-1) {
            int i=first(x);
            if (need(i,reached)==1 && (neighbors[i] & available)) available ^= bit(i);
        }
        return available;
    }
};

struct Writer {
    const Network& g;
    std::ofstream stream;
    void visit(Sites reached, Sites available, int left) {
        if (count(reached)>=g.target) throw std::runtime_error("bound inconclusive");
        if (!left) { stream.put(char(254)); return; }
        available=g.candidates(reached,available);
        if (count(g.closure(reached|available))<g.target) { stream.put(char(255)); return; }
        int best=-20000, pick=-1;
        for (Sites x=available; x; x &= x-1) {
            int i=first(x);
            int score=128*g.need(i,reached|available)+g.need(i,reached);
            if (score>best) { best=score; pick=i; }
        }
        if (pick<0) throw std::runtime_error("empty split");
        stream.put(char(pick));
        available ^= bit(pick);
        visit(g.closure(reached|bit(pick)),available,left-1);
        visit(reached,available,left);
    }
};

struct Reader {
    const Network& g;
    std::ifstream stream;
    uint64_t nodes=0;
    void check(Sites reached, Sites available, int left) {
        ++nodes;
        int code=stream.get();
        if (code==254 && !left && count(reached)<g.target) return;
        if (!left || code<0) throw std::runtime_error("invalid leaf or incomplete tree");
        available=g.candidates(reached,available);
        if (code==255) {
            if (count(g.closure(reached|available))>=g.target)
                throw std::runtime_error("insufficient upper bound");
            return;
        }
        if (code>=g.n || !(available & bit(code))) throw std::runtime_error("invalid branch");
        available &= ~bit(code);
        check(g.closure(reached|bit(code)),available,left-1);
        check(reached,available,left);
    }
};
}

int main(int argc,char** argv) try {
    if (argc!=3) throw std::runtime_error("expected write|replay and tree path");
    Network g;
    if (std::string(argv[1])=="write") {
        if (std::filesystem::exists(argv[2])) throw std::runtime_error("output exists");
        Writer writer{g,std::ofstream(argv[2],std::ios::binary)};
        writer.stream.exceptions(std::ios::failbit | std::ios::badbit);
        writer.visit(0,g.all,g.cap);
        writer.stream.close();
        std::cout << "Generated seed tree\n";
    } else if (std::string(argv[1])=="replay") {
        Reader reader{g,std::ifstream(argv[2],std::ios::binary)};
        reader.check(0,g.all,g.cap);
        if (reader.stream.get()!=EOF || reader.stream.bad()) throw std::runtime_error("bad end of tree");
        std::cout << "s VERIFIED UNSAT (" << reader.nodes << " nodes)\n";
    } else throw std::runtime_error("unknown action");
} catch (const std::exception& e) {
    std::cerr << e.what() << '\n';
    return 1;
}

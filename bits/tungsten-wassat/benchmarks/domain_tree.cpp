// Split on a wide clause. A model must choose at least one of its
// literals. Each binary clause forbids one pair of such choices.
// Store only the split row, in preorder. The checker recomputes every
// residual domain directly from the binary clauses.
#include <algorithm>
#include <array>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
constexpr int capacity = 64;
using Mask = uint64_t;
using State = std::array<Mask, capacity>;

struct Problem {
    int size = 0;
    State full{}, weights{};
    std::vector<State> forbidden[capacity];

    explicit Problem(const char *path) {
        std::ifstream input(path);
        std::string token, format;
        int n, m;
        while (input >> token && token == "c") std::getline(input, token);
        if (token != "p" || !(input >> format >> n >> m) || format != "cnf" ||
            n < 1 || n > 1000000 || m < 1) throw std::runtime_error("invalid header");
        std::vector<std::pair<int,int>> pairs;
        std::vector<int> row(2*n+1, -1), column(2*n+1);
        for (int i=0; i<m; ++i) {
            std::vector<int> clause;
            int x;
            while (input >> x && x) {
                if (x < -n || x > n) throw std::runtime_error("invalid literal");
                clause.push_back(n+x);
            }
            if (!input || clause.size()<2) throw std::runtime_error("invalid row");
            if (clause.size()==2) {
                pairs.emplace_back(2*n-clause[0], 2*n-clause[1]);
                continue;
            }
            if (size==capacity || clause.size()>64) throw std::runtime_error("oversize");
            forbidden[size].resize(clause.size());
            for (int v:clause) {
                if (row[v]!=-1) throw std::runtime_error("overlapping rows");
                row[v]=size;
                column[v]=__builtin_popcountll(full[size]);
                full[size]=(full[size]<<1) | 1;
            }
            ++size;
        }
        if (!size || input >> token) throw std::runtime_error("invalid instance");
        for (auto [u,v]:pairs) if (row[u]>=0 && row[v]>=0 && row[u]!=row[v]) {
            forbidden[row[u]][column[u]][row[v]] |= Mask(1)<<column[v];
            forbidden[row[v]][column[v]][row[u]] |= Mask(1)<<column[u];
            ++weights[row[u]];
            ++weights[row[v]];
        }
    }
};

struct Tree {
    const Problem &problem;
    std::ifstream source;
    std::ofstream dest;
    bool replay;
    uint64_t nodes = 0;

    Tree(const Problem &p, bool read, const char *path): problem(p), replay(read) {
        if (read) {
            source.open(path, std::ios::binary);
            if (!source) throw std::runtime_error("missing proof");
        } else {
            if (std::filesystem::exists(path)) throw std::runtime_error("output exists");
            dest.exceptions(std::ios::badbit | std::ios::failbit);
            dest.open(path, std::ios::binary);
        }
    }
    void visit(const State &domains, Mask left) {
        if (!left) throw std::runtime_error("unrefuted assignment");
        int a = -1;
        if (replay) {
            a = source.get();
            if (a<0 || a>=problem.size || !(left & (Mask(1)<<a)))
                throw std::runtime_error("missing or invalid split");
        } else {
            if (nodes>=2000000000) throw std::runtime_error("tree too large");
            int best = 65;
            for (Mask r=left; r; r&=r-1) {
                int i=__builtin_ctzll(r);
                int count=__builtin_popcountll(domains[i]);
                if (count<best || (count==best && problem.weights[i]>problem.weights[a])) {
                    a=i;
                    best=count;
                }
            }
            dest.put(char(a));
        }
        ++nodes;
        left ^= Mask(1)<<a;
        for (Mask choices=domains[a]; choices; choices&=choices-1) {
            const auto &bad=problem.forbidden[a][__builtin_ctzll(choices)];
            State child;
            Mask r=left;
            for (; r; r&=r-1) {
                int b=__builtin_ctzll(r);
                child[b]=domains[b] & ~bad[b];
                if (!child[b]) break;
            }
            if (!r) visit(child, left);
        }
    }
    void run() {
        visit(problem.full, ~Mask(0) >> (64-problem.size));
        if (replay) {
            if (source.get()!=EOF || !source.eof()) throw std::runtime_error("trailing data");
        } else dest.close();
        std::cout << "c nodes " << nodes << "\n"
                  << (replay ? "s VERIFIED UNSAT" : "s GENERATED") << "\n";
    }
};
}

int main(int argc, char **argv) try {
    if (argc!=4 || (std::string(argv[1])!="write" && std::string(argv[1])!="replay"))
        throw std::runtime_error("expected write|replay formula proof");
    Problem problem(argv[2]);
    Tree(problem, std::string(argv[1])=="replay", argv[3]).run();
} catch (const std::exception &error) {
    std::cerr << error.what() << "\n";
    return 1;
}

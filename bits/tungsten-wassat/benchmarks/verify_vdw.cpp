// Independent exhaustive check for a single- or paired-variable interval coloring.
// c++ -O3 -std=c++17 -pthread verify_vdw.cpp -o verify_vdw
// ./verify_vdw input.cnf n blue_width threads [new_trace_directory [red_width]]
//
// Check that every site must have a color, all red 3- or 4-APs are forbidden,
// and all blue k-APs are forbidden. Additional clauses may only strengthen
// these requirements. Dropping duplicate colors preserves each prohibition.
// Search this necessary subproblem with no reflection or symmetry cut.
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
constexpr int capacity = 192;
constexpr int words = 64;
using Word = std::uint64_t;
using Row = std::vector<int>;
using Triple = std::array<unsigned char, 3>;
using Open = std::array<Word, words>;
struct Set {
    Word x[3]{};
    void add(int i) { x[i/64] |= Word{1} << (i%64); }
    void erase(int i) { x[i/64] &= ~(Word{1} << (i%64)); }
    int size() const {
        return __builtin_popcountll(x[0]) + __builtin_popcountll(x[1]) + __builtin_popcountll(x[2]);
    }
    Set intersect(const Set& b) const {
        return {x[0] & b.x[0], x[1] & b.x[1], x[2] & b.x[2]};
    }
    int last() const {
        for (int i=2; i>=0; --i)
            if (x[i]) return 64*i + 63 - __builtin_clzll(x[i]);
        return -1;
    }
};

struct Problem {
    std::vector<Triple> red[capacity];
    std::vector<Set> blue;
    Open contains[capacity]{};
    int blocks;
};

struct Node {
    Open open{};
    Set free;
    std::array<unsigned char, capacity> selected{};
};

Node read_problem(Problem& p, std::istream& input, int n, int k, int r) {
    std::string header, format;
    int nv, nc;
    if (!(input >> header >> format >> nv >> nc) || header!="p" || format!="cnf" ||
        (nv != n && nv != 2*n) || nc < 1) throw std::runtime_error("bad header");
    std::set<Row> clauses;
    for (int i=0; i<nc; ++i) {
        Row clause;
        int lit;
        while (input >> lit && lit!=0) {
            if (lit < -nv || lit > nv) throw std::runtime_error("literal out of range");
            clause.push_back(lit);
        }
        if (!input) throw std::runtime_error("short file");
        std::sort(clause.begin(),clause.end());
        clauses.insert(clause);
    }
    if (input >> header) throw std::runtime_error("extra tokens");
    auto require = [&](Row clause) {
        std::sort(clause.begin(),clause.end());
        if (!clauses.count(clause)) throw std::runtime_error("missing required clause");
    };
    Node root;
    // With one variable per site, false means red and true means blue.
    // With two variables, each positive pair requires at least one color.
    const bool paired = nv == 2*n;
    for (int i=0; i<n; ++i) {
        if (paired) require({2*i+1,2*i+2});
        root.free.add(i);
    }
    // Index what remains of a red progression by its latest choice.
    // For triples, pad with the newly selected (hence red) point.
    for (int a=0; a<n; ++a) for (int d=1; a+(r-1)*d<n; ++d) {
        Row row;
        for (int j=0; j<r; ++j) {
            int x=a+j*d;
            row.push_back(paired ? -2*x-1 : x+1);
        }
        require(row);
        for (int j=0; j<r; ++j) {
            Triple t;
            int u=0;
            for (int h=0; h<r; ++h) if (h!=j) t[u++]=a+h*d;
            if (r==3) t[2]=a+j*d;
            p.red[a+j*d].push_back(t);
        }
    }
    // Each remaining blue threat is a bit. Visit short steps first,
    // breaking ties by proximity to the center.
    for (int d=1; (k-1)*d<n; ++d) {
        int count=n-(k-1)*d;
        for (int rank=0; rank<count; ++rank) {
            int a=count/2 + (rank%2 ? -(rank+1)/2 : rank/2);
            int index=p.blue.size();
            if (index>=64*words) throw std::runtime_error("too many progressions");
            Word bit=Word{1}<<(index%64);
            root.open[index/64] |= bit;
            Row row;
            Set mask;
            for (int x=a; x<a+k*d; x+=d) {
                mask.add(x);
                row.push_back(paired ? -2*x-2 : -x-1);
                p.contains[x][index/64] |= bit;
            }
            require(row);
            p.blue.push_back(mask);
        }
    }
    p.blocks=(p.blue.size()+63)/64;
    return root;
}

struct Search {
    const Problem& p;
    std::uint64_t visits=0;
    std::ofstream trace;
    explicit Search(const Problem& problem) : p(problem) {}

    void record(int index) {
        if (trace.is_open()) {
            trace.put(static_cast<char>(index & 255));
            trace.put(static_cast<char>(index >> 8));
        }
    }
    // Returns true only for a coloring of the required subproblem.
    // Optionally collect all unfinished prefixes at a given depth.
    bool visit(const Open& open, Set free, unsigned char* red,
               int depth, std::vector<Node>* frontier) {
        ++visits;
        Set branch;
        int best=capacity+1;
        int split=-1;
        for (int i=0; i<p.blocks; ++i) {
            Word bits=open[i];
            while (bits) {
                int j=64*i+__builtin_ctzll(bits);
                bits &= bits-1;
                Set choices=free.intersect(p.blue[j]);
                int count=choices.size();
                if (!count) { record(j); return false; }
                if (count<best) { branch=choices; best=count; split=j; }
            }
        }
        if (best>capacity) return true;
        if (frontier && depth==3) {
            record(65535);
            frontier->emplace_back();
            auto& node=frontier->back();
            node.open=open;
            node.free=free;
            std::copy_n(red,capacity,node.selected.begin());
            return false;
        }
        record(split);
        // Every coloring selects at least one red site of this threat.
        // Split by the rightmost such site, excluding it from later cases.
        for (int v=branch.last(); v>=0; v=branch.last()) {
            branch.erase(v);
            free.erase(v);
            red[v]=1;
            Set available=free;
            for (auto t:p.red[v]) {
                if (red[t[0]]+red[t[1]]+red[t[2]]==2) {
                    int x=red[t[0]] ? (red[t[1]] ? t[2] : t[1]) : t[0];
                    available.erase(x);
                }
            }
            Open next{};
            for (int i=0; i<p.blocks; ++i) next[i]=open[i] & ~p.contains[v][i];
            if (visit(next,available,red,depth+1,frontier)) return true;
            red[v]=0;
        }
        return false;
    }
};
}

int main(int argc,char** argv) try {
    if (argc<5 || argc>7) throw std::runtime_error("expected CNF n blue_width threads [trace-directory [red_width]]");
    int r=argc==7 ? std::stoi(argv[6]) : 4;
    if (r!=3 && r!=4) throw std::runtime_error("unsupported red width");
    int n=std::stoi(argv[2]), k=std::stoi(argv[3]), threads=std::stoi(argv[4]);
    if (n<4 || n>capacity || k<3 || k>n || threads<1 || threads>64)
        throw std::runtime_error("unsupported dimensions");
    std::ifstream input(argv[1]);
    Problem p;
    Node root=read_problem(p,input,n,k,r);
    Search setup{p};
    if (argc>=6) {
        if (!std::filesystem::create_directory(argv[5])) throw std::runtime_error("trace directory exists");
        setup.trace.exceptions(std::ios::failbit | std::ios::badbit);
        setup.trace.open(std::filesystem::path(argv[5])/"root", std::ios::binary);
    }
    std::vector<Node> frontier;
    if (setup.visit(root.open,root.free,root.selected.data(),0,&frontier))
        throw std::runtime_error("coloring exists");
    if (argc>=6) setup.trace.close();
    std::cerr << "checking " << frontier.size() << " prefixes\n";
    std::atomic<unsigned> ticket{0}, completed{0};
    std::atomic<std::uint64_t> count{setup.visits-frontier.size()};
    std::atomic<bool> found{false}, io_error{false};
    std::vector<std::thread> pool;
    for (int i=0; i<threads; ++i) pool.emplace_back([&] {
        while (!found && !io_error) {
            unsigned id=ticket++;
            if (id>=frontier.size()) break;
            Node& node=frontier[id];
            Search search{p};
            if (argc>=6) {
                search.trace.open(std::filesystem::path(argv[5])/std::to_string(id), std::ios::binary);
                if (!search.trace) { io_error=true; break; }
            }
            if (search.visit(node.open,node.free,node.selected.data(),3,nullptr)) {
                found=true;
                break;
            }
            if (argc>=6) {
                search.trace.close();
                if (!search.trace) { io_error=true; break; }
            }
            count+=search.visits;
            unsigned done=++completed;
            if (done%16==0) std::cerr << done << " prefixes checked, " << count << " nodes\n";
        }
    });
    for (auto& worker:pool) worker.join();
    if (io_error) throw std::runtime_error("failed to write trace");
    if (found) throw std::runtime_error("coloring exists");
    if (completed!=frontier.size()) throw std::runtime_error("incomplete search");
    std::cout << "UNSAT verified, " << completed << " prefixes, " << count << " nodes\n";
    return 0;
} catch (const std::exception& error) {
    std::cerr << error.what() << '\n';
    return 1;
}

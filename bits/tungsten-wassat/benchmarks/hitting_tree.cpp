// A positive triple forbids choosing all three of its sites (setting
// them false). A negative row needs at least one chosen site. Each
// 16-bit proof token names an unhit negative row in input order.
// Children exhaust its possible first chosen sites, from left to right.
#include <algorithm>
#include <bitset>
#include <fstream>
#include <filesystem>
#include <iostream>
#include <numeric>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
constexpr int capacity=768;
using Row=std::vector<int>;
using Mask=std::bitset<capacity>;

struct Formula {
    std::vector<Row> needs;
    std::vector<std::pair<int,int>> pairs[capacity];
    Formula(const char* file) {
        std::ifstream input(file);
        std::string p,cnf;
        int n,m;
        if (!(input>>p>>cnf>>n>>m) || p!="p" || cnf!="cnf" || n<1 || n>=capacity || m<1)
            throw std::runtime_error("invalid header");
        for (int i=0; i<m; ++i) {
            int x;
            Row r;
            while (input>>x && x) {
                if (x < -n || x > n) throw std::runtime_error("invalid literal");
                r.push_back(x);
            }
            if (!input || r.empty()) throw std::runtime_error("invalid clause");
            std::sort(r.begin(),r.end());
            if (std::adjacent_find(r.begin(),r.end())!=r.end()) continue;
            if (r.back()<0) {
                for (int& v:r) v=-v;
                std::reverse(r.begin(),r.end());
                needs.push_back(r);
            } else if (r.size()==3 && r.front()>0) {
                for (int j=0;j<3;++j) pairs[r[j]].emplace_back(r[(j+1)%3],r[(j+2)%3]);
            }
        }
        if (input>>p || needs.empty() || needs.size()>65535) throw std::runtime_error("unsupported formula");
    }
};

struct Search {
    const Formula& f;
    std::ofstream proof;
    Row order;
    Mask chosen,blocked;
    uint64_t nodes=0;
    // Prioritize constraints in one connected component. There is
    // no need to branch on the others if this component is impossible.
    void prepare() {
        int degree[capacity]{}, parent[capacity];
        std::iota(parent,parent+capacity,0);
        auto root=[&](int x) { while (parent[x]!=x) x=parent[x]; return x; };
        for (auto& r:f.needs) for (int x:r) {
            ++degree[x];
            parent[root(x)]=root(r[0]);
        }
        for (int x=1;x<capacity;++x) if (degree[x])
            for (auto [a,b]:f.pairs[x]) if (degree[a] && degree[b])
                parent[root(a)]=root(x);
        Row weights(f.needs.size());
        int start=1;
        while (!degree[start]) ++start;
        for (int i=0;i<int(f.needs.size());++i) if (root(f.needs[i][0])==root(start)) {
            order.push_back(i);
            for (int x:f.needs[i]) weights[i]+=degree[x];
        }
        std::stable_sort(order.begin(),order.end(),[&](int a,int b){return weights[a]>weights[b];});
    }
    void visit() {
        ++nodes;
        int best=capacity+1, split=-1;
        for (int i:order) {
            int count=0;
            for (int x:f.needs[i]) {
                if (chosen[x]) {count=capacity+1; break;}
                count+=!blocked[x];
                if (count>=best) break;
            }
            if (count<best) { best=count; split=i; }
            if (!count) break;
        }
        if (split<0) throw std::runtime_error("component admits a cover");
        proof.put(char(split&255));
        proof.put(char(split>>8));
        if (!best) return;
        Mask before=blocked;
        for (int x:f.needs[split]) if (!blocked[x]) {
            blocked.set(x);
            Mask siblings=blocked;
            chosen.set(x);
            for (auto [a,b]:f.pairs[x]) {
                if (chosen[a]) blocked.set(b);
                if (chosen[b]) blocked.set(a);
            }
            visit();
            blocked=siblings;
            chosen.reset(x);
        }
        blocked=before;
    }
};

struct Replay {
    const Formula& f;
    std::ifstream proof;
    uint64_t nodes=0;
    void visit(Mask selected, Mask excluded) {
        ++nodes;
        int a=proof.get(), b=proof.get();
        if (a<0 || b<0 || a+256*b>=int(f.needs.size())) throw std::runtime_error("bad split");
        auto& row=f.needs[a+256*b];
        for (int x:row)
            if (selected[x]) throw std::runtime_error("clause already satisfied");
        for (int x:row) if (!excluded[x]) {
            excluded.set(x);
            // Recompute each blocked choice from its original clauses.
            bool forbidden=false;
            for (auto [u,v]:f.pairs[x]) if (selected[u] && selected[v]) {
                forbidden=true;
                break;
            }
            if (!forbidden) {
                auto child=selected;
                child.set(x);
                visit(child,excluded);
            }
        }
    }
};
}

int main(int argc,char** argv) try {
    if (argc!=4) throw std::runtime_error("expected write|replay CNF tree");
    Formula f(argv[2]);
    if (std::string(argv[1])=="write") {
        if (std::filesystem::exists(argv[3])) throw std::runtime_error("output exists");
        Search s{f,std::ofstream(argv[3],std::ios::binary),{},{},{}};
        s.proof.exceptions(std::ios::badbit | std::ios::failbit);
        s.prepare();
        s.visit();
        s.proof.close();
        std::cout<<"Generated "<<s.nodes<<" splits\n";
    } else if (std::string(argv[1])=="replay") {
        Replay r{f,std::ifstream(argv[3],std::ios::binary)};
        r.visit({},{});
        if (r.proof.get()!=EOF || r.proof.bad()) throw std::runtime_error("bad end of proof");
        std::cout<<"s VERIFIED UNSAT ("<<r.nodes<<" splits)\n";
    } else throw std::runtime_error("invalid action");
} catch (const std::exception& e) {
    std::cerr<<e.what()<<'\n';
    return 1;
}

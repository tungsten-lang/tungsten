// Project a circuit with guarded equalities into an exhaustive list of
// smaller CNFs. The verifier rederives the entire projection before
// checking a clausal refutation of each remaining case.
#include <algorithm>
#include <array>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

namespace {
using Row = std::vector<int>;
using Key = std::array<int, 3>;
using Facts = std::vector<std::pair<int,int>>;
namespace fs = std::filesystem;
enum Kind { INPUT, AND, EQUAL, SELECT };
struct Gate { Kind kind = INPUT; int a=0, b=0, c=0; };

void require(bool ok) {
    if (!ok) throw std::runtime_error("invalid guarded circuit");
}

struct Formula {
    int n;
    std::vector<Row> rows;
    std::vector<Gate> gates;
    Row units;
    std::map<int,Facts> implications;
    std::vector<Row> branches;

    explicit Formula(const char *path) {
        std::ifstream in(path);
        std::string p, cnf;
        int m;
        require((in>>p>>cnf>>n>>m) && p=="p" && cnf=="cnf" &&
                n>0 && n<=1000000 && m>0 && m<=3000000);
        rows.resize(m);
        gates.resize(n+1);
        for (Row &row:rows) {
            int x;
            while (in>>x && x) {
                require(x>=-n && x<=n && row.size()<3);
                row.push_back(x);
            }
            require(in && !row.empty());
        }
        require(!(in>>p));
        for (int i=0;i<m;) {
            const auto &r=rows[i];
            if (r.size()==1) {
                units.push_back(r[0]);
                ++i;
                continue;
            }
            require(r.size()==3 && i+2<m);
            int x=r[0], y=r[1], z=r[2];
            if (rows[i+1].size()==2) {
                require(z>std::max(abs(x),abs(y)) && gates[z].kind==INPUT);
                require(rows[i+1]==Row{-z,-x} && rows[i+2]==Row{-z,-y});
                gates[z]={AND,-x,-y};
                i+=3;
            } else {
                require(i+3<m && rows[i+1].size()==3 && rows[i+1][0]==x && rows[i+1][1]==-y);
                int t=rows[i+1][2];
                require(-x>std::max({abs(y),abs(z),abs(t)}) && gates[-x].kind==INPUT);
                Row u{-x,y,-z}, v{-x,-y,-t};
                require((rows[i+2]==u && rows[i+3]==v) || (rows[i+2]==v && rows[i+3]==u));
                gates[-x]=t==-z ? Gate{EQUAL,y,t} : Gate{SELECT,y,t,z};
                i+=4;
            }
        }
        // !(a & b) & !(!a & !b) is equivalent to a == !b.
        for (int i=n;i>0;--i) {
            auto &g=gates[i];
            if (g.kind!=AND || g.a>0 || g.b>0) continue;
            Gate u=gates[-g.a], v=gates[-g.b];
            if (u.kind==AND && v.kind==AND &&
                ((u.a==-v.a && u.b==-v.b) || (u.a==-v.b && u.b==-v.a)))
                g={EQUAL,u.a,-u.b};
        }
        plan();
    }

    void imply(int guard, int x) {
        auto &facts=implications[guard];
        Row todo{x};
        while (!todo.empty()) {
            int l=todo.back();
            todo.pop_back();
            require(facts.size()<size_t(4*n));
            facts.emplace_back(l,n+1);
            const auto &g=gates[abs(l)];
            if (g.kind==EQUAL) facts.emplace_back(g.a,l>0 ? g.b : -g.b);
            if (g.kind==AND && l>0) {
                todo.push_back(g.a);
                todo.push_back(g.b);
            }
        }
    }
    int fork(int x) const {
        if (x<=0) return 0;
        Gate g=gates[x];
        if (g.kind!=AND || g.a>0 || g.b>0) return 0;
        Gate u=gates[-g.a], v=gates[-g.b];
        return u.kind==AND && v.kind==AND && u.a==-v.a ? u.a : 0;
    }
    void descend(Row assumptions, int x) {
        int guard=fork(x);
        if (!guard || assumptions.size()>=4) {
            branches.push_back(assumptions);
            return;
        }
        // Both polarities are always visited. Gate recognition here
        // determines only which variable to branch on next.
        assumptions.push_back(guard);
        descend(assumptions,-gates[-gates[x].a].b);
        assumptions.back()=-guard;
        descend(assumptions,-gates[-gates[x].b].b);
    }
    void plan() {
        Row count(2*n+1);
        for (int l:units) if (l<0 && gates[-l].kind==AND) {
            Gate g=gates[-l];
            ++count[n+g.a]; ++count[n+g.b];
            imply(g.a,-g.b);
            imply(g.b,-g.a);
        }
        int best[2]{}, split[2]{};
        for (int i=1;i<=n;++i) {
            int k=gates[i].kind==EQUAL;
            int score=std::min(count[n+i],count[n-i]);
            if (score>best[k]) { best[k]=score; split[k]=i; }
        }
        require(split[0] && split[1]);
        int when=0, nested=0;
        for (int l:units) if (l<0) {
            Gate g=gates[-l];
            if (g.kind==AND && abs(g.a)==split[0] && fork(-g.b)) {
                when=g.a;
                nested=-g.b;
                break;
            }
        }
        for (int a:{split[0],-split[0]}) for (int b:{split[1],-split[1]})
            descend({a,b},a==when ? nested : 0);
    }
};

// Signed disjoint sets. Negative parent means complemented equality.
struct Classes {
    Row parent;
    int one;
    bool clash=false;
    explicit Classes(int n):parent(n+2),one(n+1) {}
    int find(int x) {
        if (x<0) return -find(-x);
        int r=x;
        int sign=1;
        while (parent[r]) {
            if (parent[r]<0) sign=-sign;
            r=abs(parent[r]);
        }
        if (x!=r) parent[x]=sign*r;
        return sign*r;
    }
    std::pair<int,int> merge(int x, int y) {
        x=find(x); y=find(y);
        if (x==-y) clash=true;
        if (abs(x)==abs(y)) return {0,0};
        if (abs(x)==one || (abs(y)!=one && abs(x)<abs(y))) std::swap(x,y);
        parent[abs(x)]=x>0 ? y : -y;
        return {abs(x),abs(y)};
    }
};

struct Hash {
    size_t operator()(const Key &k) const {
        uint64_t h=14695981039346656037ULL;
        for (int x:k) h=(h^uint32_t(x))*1099511628211ULL;
        return h;
    }
};

struct Closure:Classes {
    const Formula &f;
    Classes yes,no;
    std::unordered_map<Key,int,Hash> memo;
    std::vector<Row> uses;
    Row queue;
    std::vector<char> dirty;
    size_t changes=0;
    explicit Closure(const Formula &p):Classes(p.n),f(p),yes(p.n),no(p.n),
            uses(p.n+2),dirty(p.n+1) {
        memo.reserve(2*f.n);
        for (int i=f.n;i>=1;--i) {
            Gate g=f.gates[i];
            if (g.kind==INPUT) continue;
            for (int v:{i,g.a,g.b,g.c}) if (v) uses[abs(v)].push_back(i);
            queue.push_back(i);
            dirty[i]=true;
        }
    }
    void join(int x, int y) {
        auto [a,b]=merge(x,y);
        if (!a) return;
        ++changes;
        for (int i:uses[a]) if (!dirty[i]) {
            dirty[i]=true;
            queue.push_back(i);
        }
        if (b!=one) uses[b].insert(uses[b].end(),uses[a].begin(),uses[a].end());
        uses[a].clear();
    }
    void remember(Key key, int out) {
        auto [entry,added]=memo.emplace(key,out);
        if (!added) join(entry->second,out);
    }
    void mux(int guard,int x,int y,int out) {
        if (guard<0) { guard=-guard; std::swap(x,y); }
        if (guard==one || x==y) { join(out,x); return; }
        if (x<0) { x=-x; y=-y; out=-out; }
        remember({guard,x,y},out);
    }
    void gate(int i) {
        Gate g=f.gates[i];
        int v=find(i), x=find(g.a), y=find(g.b);
        if (g.kind==SELECT) return mux(x,y,find(g.c),v);
        if (g.kind==AND) {
            if (x==-one || y==-one || x==-y) return join(v,-one);
            if (x==one || x==y) return join(v,y);
            if (y==one) return join(v,x);
            if (v==one) { join(x,one); join(y,one); return; }
            remember({std::min(x,y),std::max(x,y),0},v);
        } else {
            int sign=((v<0)^(x<0)^(y<0)) ? -1 : 1;
            x=abs(x); y=abs(y); v=abs(v);
            if (x==y) return join(v,sign*one);
            if (x==v) return join(y,sign*one);
            if (y==v) return join(x,sign*one);
            if (x==one) return join(v,sign*y);
            if (y==one) return join(v,sign*x);
            if (v==one) return join(x,sign*y);
            // x*y*v = sign in the convention true=1 and false=-1.
            remember({0,std::min(x,y),std::max(x,y)},sign*v);
            remember({0,std::min(x,v),std::max(x,v)},sign*y);
            remember({0,std::min(y,v),std::max(y,v)},sign*x);
        }
    }
    void guards() {
        std::map<int,std::vector<const Facts *>> groups;
        for (auto &[guard,facts]:f.implications)
            groups[find(guard)].push_back(&facts);
        for (const Facts *facts:groups[one]) for (auto [x,y]:*facts) join(x,y);
        for (auto &[g,lists]:groups) {
            if (g<=0 || g==one || !groups.count(-g)) continue;
            Row touched{g,one};
            auto assume=[&](Classes &local, int literal) {
                local.clash=false;
                local.merge(literal,one);
                for (const Facts *facts:groups.at(literal)) for (auto [a,b]:*facts) {
                    int x=find(a), y=find(b);
                    if (x==y) continue;
                    touched.push_back(abs(x));
                    touched.push_back(abs(y));
                    local.merge(x,y);
                }
            };
            assume(yes,g);
            assume(no,-g);
            if (yes.clash) join(g,-one);
            else if (no.clash) join(g,one);
            else for (int v:touched) {
                int x=yes.find(v), y=no.find(v);
                if (v!=x || v!=y) mux(g,x,y,v);
            }
            for (int v:touched) yes.parent[v]=no.parent[v]=0;
        }
    }
    void project(const Row &branch, const fs::path &file) {
        for (int l:f.units) join(l,one);
        for (int l:branch) join(l,one);
        while (!clash) {
            while (!queue.empty() && !clash) {
                int i=queue.back();
                queue.pop_back();
                dirty[i]=false;
                gate(i);
            }
            size_t before=changes;
            guards();
            if (before==changes) break;
        }
        // A model of this branch induces a model of these rows by
        // restriction to the surviving representatives.
        Row map(one+1);
        int vars=0;
        std::vector<Row> result;
        if (clash) result.emplace_back();
        else for (const Row &row:f.rows) {
            Row reduced;
            bool skip=false;
            for (int l:row) {
                int r=find(l);
                if (r==one || std::find(reduced.begin(),reduced.end(),-r)!=reduced.end()) {
                    skip=true;
                    break;
                }
                if (r!=-one && std::find(reduced.begin(),reduced.end(),r)==reduced.end())
                    reduced.push_back(r);
            }
            if (skip) continue;
            for (int &x:reduced) {
                if (!map[abs(x)]) map[abs(x)]=++vars;
                x=x>0 ? map[x] : -map[-x];
            }
            result.push_back(std::move(reduced));
        }
        std::ofstream out(file);
        out.exceptions(std::ios::failbit|std::ios::badbit);
        out<<"p cnf "<<std::max(1,vars)<<" "<<result.size()<<"\n";
        for (auto &row:result) {
            for (int x:row) out<<x<<" ";
            out<<"0\n";
        }
        out.close();
        std::cout<<"c merged "<<changes<<", residual "<<vars<<" "<<result.size()<<std::endl;
    }
};
}

int main(int argc,char **argv) try {
    if (argc!=3) throw std::runtime_error("expected formula output-directory");
    Formula f(argv[1]);
    fs::path folder(argv[2]);
    require(fs::create_directory(folder));
    int index=0;
    std::ofstream manifest(folder/"cases");
    manifest.exceptions(std::ios::failbit|std::ios::badbit);
    for (const Row &branch:f.branches) {
        for (int x:branch) manifest<<x<<" ";
        manifest<<"0\n";
        Closure(f).project(branch,folder/(std::to_string(index++)+".cnf"));
    }
    manifest.close();
} catch (const std::exception &error) {
    std::cerr<<error.what()<<"\n";
    return 1;
}

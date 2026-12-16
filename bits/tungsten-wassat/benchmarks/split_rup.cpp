// Emit a binary DRUP proof by splitting a CNF on uncovered rows.
// Only a refuted first child needs a new clause. Its negated decision
// then propagates under the parent prefix, so the entire right branch
// can omit that decision from every subsequent blocking clause.
#include <algorithm>
#include <cstdint>
#include <fstream>
#include <filesystem>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>
#include <stdexcept>
using namespace std;
using Row=vector<int>;
struct Search {
    ofstream proof;
    int n;
    uint64_t steps=0, limit;
    vector<Row> rows, watch;
    vector<signed char> values;
    Row order, trail, prefix, targets, degree;
    mutable Row scores;
    int mode;
    bool impossible=false;

    Search(const char* file,const char* out,int strategy,uint64_t budget)
       : limit(budget),mode(strategy) {
        ifstream f(file);
        string s;
        int m=0;
        while (getline(f,s)) {
            if (s.empty() || s[0]=='c') continue;
            istringstream line(s);
            string p,cnf;
            if (!(line>>p>>cnf>>n>>m) || p!="p" || cnf!="cnf" ||
                n<1 || n>200000 || m<1 || m>10000000) throw runtime_error("invalid header");
            break;
        }
        if (!m) throw runtime_error("missing header");
        rows.reserve(m);
        watch.resize(2*n+1); values.resize(2*n+1); degree.resize(n+1);
        if (mode==3) scores.resize(2*n+1);
        for (int i=0;i<m;++i) {
            Row r;
            int x;
            while (f>>x && x) {
                if (x < -n || x > n) throw runtime_error("invalid literal");
                r.push_back(x);
                ++degree[abs(x)];
            }
            if (!f) throw runtime_error("missing clause");
            if (r.empty() || (r.size()==1 && !push(r[0]))) impossible=true;
            if (r.size()>=2) {
                for (int j=0;j<2;++j) watch[n+r[j]].push_back(i);
                if ((mode==2 && r.size()>2) ||
                    (mode==1 && all_of(r.begin(),r.end(),[](int v){return v>0;})))
                    targets.push_back(i);
            }
            rows.push_back(std::move(r));
        }
        if (f>>s) throw runtime_error("extra tokens");
        // Only the static branching mode consults this permutation.
        if (!mode && n>2048) throw runtime_error("too many static choices");
        if (!mode) for (int i=1;i<=n;++i) order.push_back(i);
        if (!mode) for (int i=0;i<n;++i) {
            auto first=order.begin()+i;
            iter_swap(first,max_element(first,order.end(),[&](int x,int y){return degree[x]<degree[y];}));
        }
        if (filesystem::exists(out)) throw runtime_error("output exists");
        proof.exceptions(ios::badbit | ios::failbit);
        proof.open(out,ios::binary);
    }
    bool push(int x) {
        if (values[n+x]) return values[n+x]>0;
        values[n+x]=1; values[n-x]=-1;
        trail.push_back(x);
        return true;
    }
    void undo(size_t at) {
        while (trail.size()>at) {
            int x=trail.back();
            values[n+x]=values[n-x]=0;
            trail.pop_back();
        }
    }
    bool propagate(size_t at) {
        while (at<trail.size()) {
            int x=-trail[at++];
            auto& waiting=watch[n+x];
            for (size_t i=0;i<waiting.size();) {
                auto& row=rows[waiting[i]];
                if (row[0]==x) swap(row[0],row[1]);
                if (values[n+row[0]]>0) {++i;continue;}
                size_t k=2;
                while (k<row.size() && values[n+row[k]]<0) ++k;
                if (k==row.size()) {
                    if (!push(row.front())) return false;
                    ++i;
                } else {
                    swap(row[k],row[1]);
                    watch[n+row[1]].push_back(waiting[i]);
                    waiting[i]=waiting.back();waiting.pop_back();
                }
            }
        }
        return true;
    }
    int branch() const {
        if (mode==3) {
            // Score both polarities. Newly binary clauses dominate
            // untouched triples in a compact random 3-CNF.
            fill(scores.begin(), scores.end(), 1);
            for (auto &row:rows) {
                int size=0;
                for (int x:row) {
                    if (values[n+x]>0) {size=0; break;}
                    size+=!values[n+x];
                }
                if (size) for (int x:row) if (!values[n+x])
                    scores[n+x]+=(size==2 ? 11 : 1);
            }
            int choice=0;
            int64_t best=0;
            for (int x=1;x<=n;++x) if (!values[n+x]) {
                int64_t score=int64_t(scores[n+x])*scores[n-x];
                if (score>best) {choice=x; best=score;}
            }
            return choice;
        }
        if (!mode) {
            for (int x:order) if (!values[n+x]) return x;
            return 0;
        }
        int best=n+1, choice=0;
        for (int i:targets) {
            int count=0, pick=0;
            for (int x:rows[i]) {
                if (values[n+x]>0) {count=n+1;break;}
                if (!values[n+x]) {
                    if (++count>=best) break;
                    if (degree[abs(x)]>degree[abs(pick)]) pick=x;
                }
            }
            if (count<best) {
                best=count;choice=pick;
                if (count==2) break;
            }
        }
        return choice;
    }
    void close_branch() {
        proof.put('a');
        for (int p:prefix) {
            unsigned code=2*abs(p)+(p>0);
            while (code>=128) {
                proof.put(char(128 | (code&127)));
                code>>=7;
            }
            proof.put(char(code));
        }
        proof.put(0);
    }
    void visit(size_t at,int depth) {
        if (++steps>limit || depth>4096) throw runtime_error("search limit");
        if (impossible || !propagate(at)) {
            close_branch();
            return;
        }
        int x=branch();
        if (!x) throw runtime_error("no contradiction");
        auto base=trail.size();
        prefix.push_back(x);
        push(x);
        visit(base,depth+1);
        undo(base);
        prefix.pop_back();
        push(-x);
        visit(base,depth+1);
        undo(base);
    }
};
int main(int argc,char** argv) try {
    if (argc!=5) throw runtime_error("expected CNF output.drat strategy node_limit");
    int mode=stoi(argv[3]);
    if (mode<0 || mode>3) throw runtime_error("expected 0 (degree), 1 (positive), 2 (wide) or 3 (weighted)");
    Search search(argv[1],argv[2],mode,stoull(argv[4]));
    search.visit(0,0);
    search.proof.close();
    cout<<"s UNSATISFIABLE\nc nodes "<<search.steps<<"\n";
    return 20;
} catch (const exception& e) {
    cerr<<e.what()<<"\n";
    return 1;
}

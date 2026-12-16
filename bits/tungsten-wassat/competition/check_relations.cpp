// Replay a circuit trace using unit propagation on the original clauses.
// Expressions are XORs of indicators of finite function arguments. This
// checker does not need a gate decoder, optimizer or SAT solver.
#include "check_propagation.hpp"
#include <map>
#include <set>

namespace {
// (0,0) is the constant one. For a given nonzero cut the remaining
// indicators are disjoint. Omitting row zero fixes a unique polarity.
using Term = pair<int,int>;
using Expr = set<Term>;
using Inputs = vector<Expr>;
const Term unit{0,0};

void toggle(Expr& e, Term t) {
    if (!e.erase(t)) e.insert(t);
}

struct Algebra {
    map<Inputs,int> cuts;
    int count = 0;
    Row sizes{1};

    int fresh(int n) {
        sizes.push_back(n);
        return ++count;
    }

    Inputs apply(const Inputs& args, int n, const vector<uint64_t>& images) {
        set<int> supports;
        set<Expr> signals;
        for (Expr e : args) {
            e.erase(unit);
            if (!e.empty()) signals.insert(e);
            for (auto t : e) supports.insert(t.first);
        }
        int id = 0;
        bool shared = supports.size() == 1;
        Inputs ordered(signals.begin(), signals.end());
        if (shared) id = *supports.begin();
        else if (!ordered.empty()) {
            require(ordered.size() <= 8, "wide cut");
            int& k = cuts[ordered];
            if (!k) k = fresh(1 << ordered.size());
            id = k;
        }
        Inputs result(n);
        for (int i = 0; i < sizes[id]; ++i) {
            size_t index = 0;
            for (size_t j = 0; j < args.size(); ++j) {
                const Expr& e = args[j];
                bool bit = e.count(unit);
                if (shared) bit ^= e.count({id,i});
                else if (e.size() > size_t(bit)) {
                    Expr key = e;
                    key.erase(unit);
                    auto pos = lower_bound(ordered.begin(), ordered.end(), key) - ordered.begin();
                    bit ^= (i >> pos) & 1;
                }
                if (bit) index |= size_t(1) << j;
            }
            uint64_t image = images.at(index);
            for (int j = 0; j < n; ++j) {
                bool value = (image >> j) & 1;
                if (!i && value) result[j].insert(unit);
                if (i && value != bool(result[j].count(unit))) result[j].insert({id,i});
            }
        }
        return result;
    }
};

struct Proof {
    Propagation up;
    Algebra algebra;
    Row parent;
    map<int,Expr> known;
    map<int,pair<Row,Inputs>> tables;
    struct Lemma {
        vector<Row> additions, checked;
    };
    struct Region { int lemma, begin, end; };
    map<int,Lemma> lemmas;
    map<int,Region> regions;
    istream& in;
    int equalities = 0, gates = 0;

    Proof(const Formula& f, istream& trace) : up(f), parent(up.one+1), in(trace) {}

    int number(int lo, int hi) {
        int x;
        require(in >> x && lo <= x && x <= hi, "bad number");
        return x;
    }
    int literal(int top) {
        int x = number(-top, top);
        require(x != 0, "zero wire");
        return x;
    }
    Row wires(int n) {
        Row row;
        while (n--) row.push_back(literal(up.f.nv));
        return row;
    }
    int root(int x) {
        while (parent[abs(x)]) x = x > 0 ? parent[x] : -parent[-x];
        return x;
    }
    Expr expression(int x) {
        int r = root(x);
        require(known.count(abs(r)), "missing expression on " + to_string(x));
        Expr e = known.at(abs(r));
        if (r < 0) toggle(e, unit);
        return e;
    }
    Inputs expressions(const Row& row) {
        Inputs args;
        for (int x : row) args.push_back(expression(x));
        return args;
    }
    void bind(int x, Expr e) {
        int r = root(x);
        if (r < 0) toggle(e, unit);
        require(known.emplace(abs(r), std::move(e)).second, "duplicate definition");
    }

    void gate() {
        int y = literal(up.f.nv), type = number(1,3), truth = number(0,65535);
        Row row = wires(number(1,64));
        Inputs args = expressions(row);
        Expr e;
        if (type == 1) {
            for (int x : row) require(up.conflict({y,-x}), "bad conjunction");
            size_t mark = up.trail.size();
            bool ok = up.push(-y);
            for (int x : row) ok &= up.push(x);
            require(!ok || !up.propagate(mark), "bad reverse conjunction");
            up.restore(mark);
            require(args.size() <= 8, "unsupported conjunction");
            vector<uint64_t> images(1 << args.size());
            images.back() = 1;
            e = algebra.apply(args, 1, images)[0];
        } else {
            require(args.size() <= 4, "wide gate");
            vector<uint64_t> images(1 << args.size());
            for (size_t i = 0; i < images.size(); ++i) images[i] = (truth >> i) & 1;
            up.table(row, {y}, images);
            if (type == 2) {
                require(row.size() == 2 && (truth == 6 || truth == 9), "invalid parity");
                e = args[0];
                for (Term t : args[1]) toggle(e,t);
                if (truth == 9) toggle(e,unit);
            } else e = algebra.apply(args, 1, images)[0];
        }
        bind(y, std::move(e));
        ++gates;
    }
    void lemma() {
        int id = number(0,3);
        require(!lemmas.count(id), "repeated lemma");
        auto& proof = lemmas[id].additions;
        string line;
        getline(in, line);
        while (getline(in, line) && line != "end") {
            if (line.rfind("d ",0) == 0) continue; // keep every proved clause
            istringstream text(line);
            int x;
            Row row;
            while (text >> x && x) row.push_back(x);
            string extra;
            require(text && !(text >> extra), "invalid lemma clause");
            proof.push_back(std::move(row));
        }
        require(line == "end" && !proof.empty() && proof.back().empty(), "incomplete lemma");
    }

    void region() {
        int id = number(0,511), ref = number(0,3);
        int start = number(0,int(up.f.rows.size())-1);
        int end = number(start+1,int(up.f.rows.size()));
        require(lemmas.count(ref) && !regions.count(id) && !tables.count(id), "bad region");
        regions[id] = {ref,start,end};
    }

    // Renumber the selected original clauses bijectively. Add fresh XOR
    // definitions and an assertion that some output differs. The same
    // lemma applies again only to an identical local mismatch formula.
    void linear(Region r, const Row& args, const Row& outs, const vector<uint64_t>& values) {
        require(args.size() == 8 && outs.size() == 8, "invalid byte dimensions");
        map<int,int> names;
        auto wire = [&](int x) {
            int id = names.emplace(abs(x), int(names.size())+1).first->second;
            return x < 0 ? -id : id;
        };
        for (int j = 0; j < 8; ++j) require(wire(args[j]) == j+1, "bad byte inputs");
        vector<Row> clauses;
        for (int i = r.begin; i < r.end; ++i) {
            Row row;
            for (int x : up.f.rows[i]) row.push_back(wire(x));
            clauses.push_back(std::move(row));
        }
        for (int y : outs) require(names.count(abs(y)), "missing output wire");
        int nv = int(names.size());
        auto parity = [&](int a, int b) {
            int z = ++nv;
            clauses.push_back({a,b,-z});
            clauses.push_back({-a,-b,-z});
            clauses.push_back({a,-b,z});
            clauses.push_back({-a,b,z});
            return z;
        };
        Row mismatch;
        for (int k = 0; k < 8; ++k) {
            int y = 0;
            for (int j = 0; j < 8; ++j)
                if (((values[1 << j] ^ values[0]) >> k) & 1) y = y ? parity(y,j+1) : j+1;
            if (!y) {
                y = ++nv;
                clauses.push_back({-y});
            }
            if ((values[0] >> k) & 1) y = -y;
            mismatch.push_back(parity(y, wire(outs[k])));
        }
        clauses.push_back(mismatch);
        for (int i = 0; i < 256; ++i) {
            uint64_t y = values[0];
            for (int j = 0; j < 8; ++j)
                if ((i >> j) & 1) y ^= values[1 << j] ^ values[0];
            require(y == values[i], "non-affine image");
        }
        auto& lemma = lemmas.at(r.lemma);
        if (!lemma.checked.empty()) {
            require(lemma.checked == clauses, "different lemma instance");
            return;
        }
        Formula f(nv);
        for (const Row& row : clauses) f.add(row);
        Propagation local(f);
        for (const Row& row : lemma.additions) local.learn(f, row);
        lemma.checked = std::move(clauses);
    }

    void table() {
        int id = number(0,511), ni = number(0,8), no = number(1,32);
        Row args = wires(ni), outputs = wires(no);
        vector<uint64_t> values(1 << ni);
        for (auto& v : values) require(in >> v && v < (uint64_t(1) << no), "invalid truth table");
        if (regions.count(id)) linear(regions.at(id), args, outputs, values);
        else up.table(args, outputs, values);
        Inputs results = algebra.apply(expressions(args), no, values);
        require(tables.emplace(id, make_pair(outputs, std::move(results))).second, "repeated table");
    }
    void verify() {
        string tag;
        require(in >> tag && tag == "relations" && number(1,1), "invalid header");
        while (in >> tag && tag == "eq") {
            int a = literal(up.one), b = literal(up.one), pivot = number(-up.f.nv, up.f.nv);
            require(abs(a) < abs(b) && root(a) == a && root(b) == b, "bad merge");
            up.equal(a, b, pivot);
            parent[abs(b)] = b < 0 ? -a : a;
            ++equalities;
        }
        bind(up.one, {unit});
        while (in && tag != "conflict") {
            if (tag == "input") bind(literal(up.f.nv), {{algebra.fresh(2),1}});
            else if (tag == "lemma") lemma();
            else if (tag == "region") region();
            else if (tag == "gate") gate();
            else if (tag == "table") table();
            else if (tag == "bit") {
                auto& t = tables.at(number(0,511));
                int j = number(0, int(t.first.size())-1);
                bind(t.first[j], t.second[j]);
            } else throw runtime_error("unexpected proof instruction " + tag);
            in >> tag;
        }
        int index = number(0, int(up.f.rows.size()));
        if (!index) require(!up.consistent, "false root conflict");
        else for (int x : up.f.rows[index-1]) require(expression(x).empty(), "open residual clause");
        require(!(in >> tag) && in.eof(), "trailing instructions");
    }
};
}

int main(int argc, char** argv) {
    try {
        require(argc == 3, "usage: check_relations CNF PROOF");
        ifstream input(argv[1]), trace(argv[2]);
        Formula f(input);
        Proof proof(f, trace);
        proof.verify();
        cout << "s VERIFIED UNSAT (" << proof.equalities << " equalities, " << proof.gates
             << " gates, " << proof.tables.size() << " tables)\n";
    } catch (const exception& e) {
        cerr << e.what() << '\n';
        return 1;
    }
}

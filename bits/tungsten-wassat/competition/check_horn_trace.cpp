// Check each projected clause independently by reverse unit propagation.
// The propagation database only contains the input rules. These checks
// validate individual inferences and leave the final verdict unverified.
#include "check_propagation.hpp"

int main(int argc, char** argv) try {
    require(argc == 3, "usage: check_horn_trace input.cnf trace.txt");
    ifstream input(argv[1]), trace(argv[2]);
    require(input && trace, "cannot open input or trace");
    int nv = 0, nc = 0;
    string line, p, kind, extra;
    while (getline(input, line)) {
        istringstream header(line);
        if (!(header >> p) || p == "c") continue;
        require(p == "p" && header >> kind >> nv >> nc && kind == "cnf" && !(header >> extra), "bad header");
        break;
    }
    require(nv > 0 && nv <= 1000000 && nc > 0, "bad dimensions");
    Formula rules(nv);
    bool suffix = false;
    Row row;
    for (int i = 0; i < nc; ++i) {
        row.clear();
        int x;
        while (input >> x && x) {
            require(-nv <= x && x <= nv, "literal out of range");
            row.push_back(x);
        }
        require(input && !row.empty(), "empty or incomplete clause");
        if (suffix) {
            require(row.size() == 3 && count_if(row.begin(), row.end(), [](int y){ return y > 0; }) == 1,
                    "expected a ternary Horn rule");
            rules.add(row);
        } else if (row.size() == 1) {
            suffix = true;
        }
    }
    require(!rules.rows.empty() && !(input >> extra), "missing rules or extra formula data");

    Propagation check(rules);
    size_t count = 0, widest = 0;
    bool ended = false;
    while (getline(trace, line)) {
        // The optional activation trace has its own checker. Never add
        // its claims to the database used to verify these clauses.
        if (line.empty() || line.rfind("c blocked ", 0) == 0) continue;
        if (line == "s UNKNOWN" || line == "s UNSATISFIABLE" || line == "s SATISFIABLE") {
            require(!ended, "multiple result lines");
            ended = true;
            continue;
        }
        if (ended && line.rfind("v ", 0) == 0) continue;
        require(!ended && line.rfind("c horn ", 0) == 0, "unexpected trace line");
        istringstream lits(line.substr(7));
        size_t mark = check.trail.size(), width = 0;
        bool ok = true;
        int x;
        while (lits >> x && x) {
            require(-nv <= x && x <= nv, "invalid trace literal");
            ok &= check.push(-x);
            ++width;
        }
        require(lits && width && !(lits >> extra), "malformed trace clause");
        require(!ok || !check.propagate(mark), "not RUP at clause " + to_string(count + 1));
        check.restore(mark);
        widest = max(widest, width);
        ++count;
    }
    require(ended && count, "incomplete or empty trace");
    cout << "verified " << count << " clauses from " << rules.rows.size() << " rules, maximum width " << widest << '\n';
} catch (const exception& e) {
    cerr << e.what() << '\n';
    return 1;
}

// Forward checker for the restricted DRAT emitted by the AND sweep.
// The only non-RUP steps allowed are complete fresh-variable definitions.
// A definition preserves satisfiability by setting g = (a AND b).
#include "check_propagation.hpp"

int main(int argc, char** argv) {
    try {
        require(argc == 3, "usage: check_aig CNF PROOF");
        ifstream input(argv[1]), trace(argv[2]);
        Formula original(input);
        int maximum = original.nv;
        Formula f(max(maximum,400000));
        for (const Row& row : original.rows) f.add(row);
        Propagation up(f);
        int additions = 0, definitions = 0;
        auto read = [&]() {
            Row row;
            int x;
            while (trace >> x && x) {
                require(-f.nv <= x && x <= f.nv && row.size() < 3, "invalid proof clause");
                row.push_back(x);
            }
            require(bool(trace), "truncated DRAT");
            return row;
        };
        for (;;) {
            Row r = read();
            if (r.size() == 2 && r[0] < -maximum) {
                int g = -r[0], a = r[1];
                Row s = read();
                require(s.size() == 2 && s[0] == -g && abs(a) <= maximum &&
                        abs(s[1]) <= maximum, "invalid extension");
                Row t = read();
                require(t == Row{g,-a,-s[1]}, "incomplete definition");
                maximum = g;
                up.learn(f,r,true);
                up.learn(f,s,true);
                up.learn(f,t,true);
                ++definitions;
            } else {
                for (int x : r) require(abs(x) <= maximum, "unknown extension variable");
                up.learn(f,r);
                ++additions;
                if (r.empty()) break;
            }
        }
        string extra;
        require(!(trace >> extra) && trace.eof(), "trailing data");
        cout << "s VERIFIED UNSAT (" << definitions << " definitions, " << additions << " RUP steps)\n";
    } catch (const exception& e) {
        cerr << e.what() << '\n';
        return 1;
    }
}

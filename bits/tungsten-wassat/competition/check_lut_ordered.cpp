// Check a forward circuit with signed decision diagrams. Give every
// distinct preceding signal an independent Boolean input when evaluating
// a clause group. This over-approximation can only lose contradictions.
#include <algorithm>
#include <array>
#include <fstream>
#include <iostream>
#include <map>
#include <stdexcept>
#include <vector>

namespace {
using namespace std;
using Row = vector<int>;

void require(bool ok) {
    if (!ok) throw runtime_error("invalid ordered circuit");
}

struct Circuit {
    vector<int> value;
    map<array<int,3>, int> nodes;
    vector<Row> rows;
    Row pins;
    bool possible, functional;

    // +/-1 are constants. Fresh selectors have IDs above all input IDs.
    // A selector and its complement share an ID with opposite signs.
    int select(int pin, int a, int b) {
        if (a == b) return a;
        if (a > 0) return -select(pin,-a,-b);
        if (a == -1 && b == 1) return pin;
        int fresh = int(value.size()+nodes.size()+1);
        return nodes.emplace(array<int,3>{pin,a,b}, fresh).first->second;
    }

    int decide(int depth, int bits) {
        if (depth < int(pins.size())) {
            int a = decide(depth+1,bits);
            int b = decide(depth+1,bits | (1 << depth));
            return select(pins[depth],a,b);
        }
        int allowed = 3;
        for (const auto& row : rows) {
            bool satisfied = false;
            for (size_t j = 1; j < row.size(); ++j) {
                int x = row[j];
                int id = x > 0 ? value[x] : -value[-x];
                auto i = find(pins.begin(),pins.end(),abs(id));
                bool on = abs(id) == 1 || (bits & (1 << (i-pins.begin())));
                satisfied |= on == (id > 0);
            }
            if (!satisfied) allowed &= row.front() > 0 ? 2 : 1;
        }
        if (allowed != 0) possible = true;
        if (allowed == 0 || allowed == 3) functional = false;
        return allowed == 2 ? 1 : -1;
    }

    bool contradiction(int v) {
        pins.clear();
        for (const auto& row : rows) {
            for (size_t j = 1; j < row.size(); ++j) {
                require(abs(row[j]) < v);
                int pin = abs(value[abs(row[j])]);
                if (pin > 1) pins.push_back(pin);
            }
        }
        sort(pins.begin(),pins.end());
        pins.erase(unique(pins.begin(),pins.end()), pins.end());
        require(pins.size() <= 4);
        possible = false;
        functional = true;
        int result = decide(0,0);
        if (functional) value[v] = result;
        rows.clear();
        return !possible;
    }

    bool check(istream& in) {
        string p, cnf;
        int nv, nc;
        require(in >> p >> cnf >> nv >> nc && p == "p" && cnf == "cnf");
        require(nv > 0 && nv <= 4000000 && nc > 0 && nc <= 16000000);
        value.resize(nv+1);
        for (int i = 1; i <= nv; ++i) value[i] = i+1;
        int prev = 0;
        bool conflict = false;
        for (int c = 0; c < nc; ++c) {
            Row row;
            int x;
            do {
                require(in >> x && x >= -nv && x <= nv && row.size() <= 5);
                if (x) row.push_back(x);
            } while (x);
            require(!row.empty());
            int v = abs(row.front());
            require(v >= prev);
            if (prev && v > prev) conflict |= contradiction(prev);
            rows.push_back(row);
            require(rows.size() <= 17);
            prev = v;
        }
        require(!(in >> p) && in.eof());
        return contradiction(prev) || conflict;
    }
};
}

int main(int argc, char** argv) {
    try {
        if (argc != 2) throw std::runtime_error("usage: check_lut_ordered CNF");
        std::ifstream input(argv[1]);
        Circuit c;
        if (!c.check(input)) return 1;
        std::cout << "s VERIFIED UNSAT (" << c.nodes.size() << " selectors)\n";
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}

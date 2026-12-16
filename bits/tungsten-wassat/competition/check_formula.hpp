#pragma once

// Shared DIMACS clause and implication index for the native proof checkers.
#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
using namespace std;
using Row = vector<int>;

void require(bool ok, const string& message) {
    if (!ok) throw runtime_error(message);
}

struct Formula {
    int nv = 0;
    vector<Row> rows, occurs, implies;
    explicit Formula(int variables) : nv(variables), occurs(2*nv+1), implies(2*nv+1) {}

    void add(const Row& row) {
        for (int x : row) {
            require(x && -nv <= x && x <= nv, "invalid clause");
            occurs[nv+x].push_back(int(rows.size()));
        }
        rows.push_back(row);
    }

    explicit Formula(istream& in) {
        int nc = 0;
        string s;
        while (getline(in, s)) {
            istringstream line(s);
            string p, cnf;
            if (!(line >> p) || p == "c") continue;
            require(p == "p" && line >> cnf && cnf == "cnf" && line >> nv >> nc &&
                    nv > 0 && nv <= 1000000 && nc > 0 && nc <= 3000000, "bad header");
            break;
        }
        require(nc > 0, "missing formula");
        rows.resize(nc);
        occurs.resize(2*nv+1);
        implies.resize(2*nv+1);
        for (int i = 0; i < nc; ++i) {
            int x;
            while (in >> x && x) {
                require(-nv <= x && x <= nv && rows[i].size() < 4096, "bad literal");
                rows[i].push_back(x);
                occurs[nv+x].push_back(i);
            }
            require(in && !rows[i].empty(), "empty or incomplete clause");
            const Row& r = rows[i];
            if (r.size() == 2) {
                implies[nv-r[0]].push_back(r[1]);
                implies[nv-r[1]].push_back(r[0]);
            }
        }
        require(!(in >> s), "extra formula data");
    }

    void axiom(Row r) const {
        sort(r.begin(), r.end());
        for (int i : occurs[nv+r[0]]) {
            if (rows[i].size() != r.size()) continue;
            Row c = rows[i];
            sort(c.begin(), c.end());
            if (c == r) return;
        }
        throw runtime_error("missing input clause for " + to_string(r[0]));
    }
};
}

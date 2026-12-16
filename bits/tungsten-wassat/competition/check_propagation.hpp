#pragma once

#include "check_formula.hpp"

namespace {
struct Propagation {
    const Formula& f;
    int one;
    Row trail, value;
    vector<Row> links;
    bool consistent;

    explicit Propagation(const Formula& cnf) : f(cnf), one(f.nv+1),
            value(one+1), links(2*one+1), consistent(true) {
        push(one);
        for (const auto& row : f.rows)
            if (row.size() == 1 && !push(row[0])) consistent = false;
        consistent &= propagate(0);
    }

    int get(int x) const { return x < 0 ? -value[-x] : value[x]; }
    bool push(int x) {
        if (get(x)) return get(x) == 1;
        value[abs(x)] = x < 0 ? -1 : 1;
        trail.push_back(x);
        return true;
    }
    void restore(size_t start) {
        while (trail.size() > start) {
            value[abs(trail.back())] = 0;
            trail.pop_back();
        }
    }
    bool propagate(size_t head) {
        while (head < trail.size()) {
            int x = trail[head++];
            for (int y : links[one+x]) if (!push(y)) return false;
            if (abs(x) == one) continue;
            for (int i : f.occurs[f.nv-x]) {
                int remaining = 0, last = 0;
                for (int y : f.rows[i]) {
                    if (get(y) > 0) { remaining = 2; break; }
                    if (!get(y)) {
                        last = y;
                        if (++remaining == 2) break;
                    }
                }
                if (!remaining || (remaining == 1 && !push(last))) return false;
            }
        }
        return true;
    }
    bool conflict(initializer_list<int> assumptions) {
        size_t start = trail.size();
        bool ok = true;
        for (int x : assumptions) ok &= push(x);
        ok = ok && propagate(start);
        restore(start);
        return !ok;
    }
    // A new clause can already be unit under the root assignment.
    // Feed it to the propagation queue before checking the next step.
    void learn(Formula& db, const Row& row, bool extension = false) {
        require(&db == &f, "wrong propagation database");
        size_t mark = trail.size();
        if (!extension) {
            bool ok = consistent;
            for (int x : row) {
                require(-db.nv <= x && x <= db.nv && x, "invalid lemma literal");
                ok &= push(-x);
            }
            require(!ok || !propagate(mark), "non-RUP lemma");
            restore(mark);
        }
        db.add(row);
        int unknown = 0, last = 0;
        for (int x : row) {
            if (get(x) > 0) return;
            if (!get(x)) { ++unknown; last = x; }
        }
        if (!unknown) consistent = false;
        if (unknown == 1) consistent &= push(last) && propagate(mark);
    }
    void equal(int a, int b, int pivot) {
        auto check = [&](int x, int y) {
            return conflict({x, -y}) || (pivot && conflict({x, -y, pivot}) && conflict({x, -y, -pivot}));
        };
        require(check(a,b) && check(b,a), "unproved equality " + to_string(a) + " " + to_string(b));
        for (int s : {-1,1}) {
            links[one+s*a].push_back(s*b);
            links[one+s*b].push_back(s*a);
        }
    }
    void table(const Row& args, const Row& outputs, const vector<uint64_t>& values) {
        for (size_t i = 0; i < values.size(); ++i) {
            size_t mark = trail.size();
            bool ok = true;
            for (size_t j = 0; j < args.size(); ++j) ok &= push((i >> j) & 1 ? args[j] : -args[j]);
            if (ok && propagate(mark)) {
                for (size_t j = 0; j < outputs.size(); ++j) {
                    int y = (values[i] >> j) & 1 ? outputs[j] : -outputs[j];
                    if (get(y) != 1 && !conflict({-y}))
                        throw runtime_error("unproved image " + to_string(i) + " on wire " + to_string(y));
                }
            }
            restore(mark);
        }
    }
};
}

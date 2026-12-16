// Forward checker for addition-only ASCII DRAT. We accept RUP anywhere,
// and RAT only on the newest extension variable, where we can afford to
// retain a complete occurrence list. No problem-specific rules are used.
#include <algorithm>
#include <charconv>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
using namespace std;
using Row = vector<int>;
constexpr int limit = 8000000;

void require(bool ok, const char* why) {
    if (!ok) throw runtime_error(why);
}

int idx(int x) { return 2*abs(x)+(x < 0); }

struct Database {
    struct Watch { int other, offset; };
    vector<vector<Watch>> lists, cold;
    vector<signed char> value;
    Row data, trail;
    bool conflict = false;
    int tick = 0;

    void reserve(int v) {
        if (v >= int(value.size())) {
            size_t n = min(limit+1, max(v+1, int(value.size())*2));
            value.resize(n);
            lists.resize(2*n);
        }
    }
    int get(int x) const { return x < 0 ? -value[-x] : value[x]; }
    bool push(int x) {
        if (get(x)) return get(x) > 0;
        value[abs(x)] = x < 0 ? -1 : 1;
        trail.push_back(x);
        return true;
    }
    bool propagate(size_t head) {
        size_t delayed = head;
        while (head < trail.size() || (!cold.empty() && delayed < trail.size())) {
            bool defer = head == trail.size();
            auto& watches = defer ? cold : lists;
            int x = -trail[defer ? delayed++ : head++];
            auto& ws = watches[idx(x)];
            for (size_t i = 0; i < ws.size();) {
                Watch w = ws[i];
                if (get(w.other) > 0) { ++i; continue; }
                if (w.offset < 0) {
                    if (!push(w.other)) return false;
                    ++i;
                    continue;
                }
                int* p = &data[w.offset];
                if (p[0] == x) swap(p[0], p[1]);
                require(p[1] == x, "invalid watch");
                int y = p[0];
                if (get(y) <= 0) {
                    int j = 2;
                    while (p[j] && get(p[j]) < 0) ++j;
                    if (p[j]) {
                        swap(p[1], p[j]);
                        watches[idx(p[1])].push_back({y, w.offset});
                        ws[i] = ws.back();
                        ws.pop_back();
                        continue;
                    }
                    data[w.offset-1] = tick;
                    if (!push(y)) return false;
                }
                ws[i++].other = y;
            }
        }
        return true;
    }
    bool rup(const Row& row) {
        size_t mark = trail.size();
        bool ok = !conflict;
        for (int x : row) if (!push(-x)) { ok = false; break; }
        if (ok) ok = propagate(mark);
        while (trail.size() > mark) {
            value[abs(trail.back())] = 0;
            trail.pop_back();
        }
        return !ok;
    }
    // Discard root-false literals permanently. The RAT test below uses
    // the original, unsimplified clauses, including satisfied ones.
    void add(Row& row) {
        if (conflict) return;
        size_t n = 0;
        for (int x : row) {
            if (get(x) > 0) return;
            if (!get(x)) row[n++] = x;
        }
        if (n < 2) {
            size_t mark = trail.size();
            conflict = !n || !push(row[0]) || !propagate(mark);
            return;
        }
        int off = -1;
        if (n > 2) {
            require(data.size()+n < 2000000000, "clause store full");
            data.push_back(tick);
            off = int(data.size());
            data.insert(data.end(), row.begin(), row.begin()+n);
            data.push_back(0);
        }
        lists[idx(row[0])].push_back({row[1], off});
        lists[idx(row[1])].push_back({row[0], off});
    }

    // Delay seldom-used search lemmas until the recent clauses have
    // stopped propagating. Both watches of each lemma travel together
    // at sweep time. A useful old clause rejoins the priority lists.
    void prioritize(int start, int cutoff) {
        cold.resize(lists.size());
        for (size_t i = 0; i < lists.size(); ++i) {
            auto& hot = lists[i];
            auto& old = cold[i];
            size_t n = 0;
            for (Watch w : hot) {
                if (w.offset >= start && data[w.offset-1] < cutoff) old.push_back(w);
                else hot[n++] = w;
            }
            hot.resize(n);
            n = 0;
            for (Watch w : old) {
                if (data[w.offset-1] >= cutoff) hot.push_back(w);
                else old[n++] = w;
            }
            old.resize(n);
        }
    }
};

struct Checker {
    Database db;
    unique_ptr<Database> branch;
    Row base;
    int learned = 0;
    int guard = 0;
    size_t run = 0;
    int original = 0, largest = 0;
    size_t steps = 0, rat = 0;
    vector<Row> recent[2];
    vector<int> seen;
    int stamp = 0;

    // A long block on original variables usually represents a search
    // under one assumption. Try RUP first on just the original-variable
    // premises and search lemmas, under the same first literal.
    // This cache can only prove RUP. Every miss and every RAT check
    // goes to the complete, unconditional database.
    bool check(const Row& row) {
        int first = row.empty() ? 0 : row.front();
        bool plain = all_of(row.begin(),row.end(),[&](int x) { return abs(x) <= original; });
        if (first != guard || !plain) {
            branch.reset();
            guard = first;
            run = 0;
        }
        if (!plain) return extension(row) || db.rup(row);
        if (first && ++run == 1024 && !db.get(first) && !db.conflict) {
            branch = make_unique<Database>();
            branch->reserve(original);
            Row assumption{-first};
            branch->add(assumption);
            Row premise;
            for (int x : base) {
                if (x) premise.push_back(x);
                else { branch->add(premise); premise.clear(); }
            }
            learned = int(branch->data.size())+1;
        }
        if (!branch) {
            if (!db.rup(row)) return false;
            remember(row);
            return true;
        }
        if (++branch->tick % 4096 == 0) branch->prioritize(learned,branch->tick-8192);
        if (!branch->rup(row) && !db.rup(row)) return false;
        Row local(row);
        branch->add(local);
        return true;
    }

    void remember(const Row& row) {
        if (base.size() >= 16000000) return;
        base.insert(base.end(),row.begin(),row.end());
        base.push_back(0);
    }

    // An extension can only be introduced above the DIMACS maximum.
    // All clauses mentioning that variable, with either sign and in
    // any position, are recorded until it ceases to be the newest.
    bool extension(const Row& row) {
        if (row.empty() || largest == original || abs(row[0]) != largest) return false;
        int pivot = row[0];
        const auto& opposite = recent[pivot > 0];
        if (opposite.size() > 128) return false;
        for (const auto& prev : opposite) {
            Row resolvent(row.begin()+1, row.end());
            for (int x : prev) if (x != -pivot) resolvent.push_back(x);
            if (!db.rup(resolvent)) return false;
        }
        ++rat;
        return true;
    }

    void consume(Row& row, bool proof) {
        if (proof) ++steps;
        int hi = largest;
        for (int x : row) hi = max(hi, abs(x));
        if (hi > largest) {
            require(proof, "variable outside DIMACS header");
            largest = hi;
            recent[0].clear();
            recent[1].clear();
            branch.reset();
            run = 0;
            db.reserve(hi);
        }
        if (seen.size() < db.lists.size()) seen.resize(db.lists.size());
        require(stamp < 2000000000, "too many clauses");
        ++stamp;
        size_t n = 0;
        int side = 0;
        for (int x : row) {
            if (seen[idx(-x)] == stamp) return; // tautology
            if (seen[idx(x)] == stamp) continue;
            seen[idx(x)] = stamp;
            row[n++] = x;
            if (abs(x) == largest) side = x;
        }
        row.resize(n);
        if (!proof) remember(row);
        if (proof && !check(row)) {
            cerr << "unproved clause";
            for (int x : row) cerr << " " << x;
            cerr << "\n";
            throw runtime_error("failed RUP and restricted RAT");
        }
        if (side && largest > original) recent[side < 0].push_back(row);
        db.add(row);
    }

    void read(const char* path, bool proof) {
        ifstream in(path);
        require(bool(in), "cannot open input");
        bool progress = proof && getenv("WASSAT_CHECK_PROGRESS");
        string line;
        int count = -1;
        bool done = false;
        Row row;
        while (getline(in, line)) {
            const char *p = line.data(), *end = p + line.size();
            auto space = [&]() {
                while (p < end && (*p == ' ' || *p == '\t' || *p == '\r')) ++p;
            };
            auto number = [&]() {
                space();
                int x;
                auto r = from_chars(p, end, x);
                require(r.ec == errc() && (r.ptr == end || *r.ptr <= ' '), "invalid integer");
                p = r.ptr;
                return x;
            };
            space();
            if (p == end || *p == 'c') continue;
            require(!done, "trailing data");
            if (!proof && count < 0) {
                require(end-p > 5 && string(p,5) == "p cnf" && p[5] == ' ', "missing DIMACS header");
                p += 5;
                original = largest = number();
                count = number();
                space();
                require(p == end && largest >= 1 && largest <= limit && count >= 0, "bad header");
                db.reserve(original);
                continue;
            }
            while (p < end) {
                int x = number();
                space();
                if (x) {
                    require(x >= -limit && x <= limit && row.size() < 1000000, "invalid literal");
                    row.push_back(x);
                    continue;
                }
                if (proof) {
                    require(p == end, "extra proof literals");
                    done = row.empty();
                } else {
                    require(count > 0, "extra input clause");
                    --count;
                }
                consume(row,proof);
                if (progress && steps % 50000 == 0)
                    cerr << "c checked " << steps << " additions\n";
                row.clear();
            }
            require(!proof || row.empty(), "unterminated proof clause");
        }
        require(in.eof() && row.empty() && (proof ? done : count == 0), "incomplete input");
    }
};
}

int main(int argc, char** argv) {
    Checker checker;
    try {
        require(argc == 3, "usage: check_extensions CNF PROOF");
        checker.read(argv[1], false);
        checker.read(argv[2], true);
        cout << "s VERIFIED UNSAT (" << checker.steps << " additions, "
             << checker.rat << " RAT)\n";
    } catch (const exception& e) {
        cerr << "step " << checker.steps << ": " << e.what() << "\n";
        return 1;
    }
}

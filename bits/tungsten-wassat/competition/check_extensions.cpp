// Forward checker for addition-only ASCII DRAT. We accept RUP anywhere,
// and RAT on the newest extension variable. With --blocked we also index
// all original literals to check blocked clauses on input pivots.
// --guards accepts RUP only, caching a shared first literal between steps.
#include <algorithm>
#include <charconv>
#include <cstdlib>
#include <fstream>
#include <future>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace {
using namespace std;
using Row = vector<int>;
constexpr int limit = 8000000;
constexpr int large_limit = 75000000; // explicit opt-in for large gate projections
constexpr int gate_limit = 16000000; // maximum ordered circuit size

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

    void reserve(int v, int maximum = limit) {
        if (v >= int(value.size())) {
            size_t n = max(v+1, min(maximum+1, int(value.size())*2));
            value.resize(n);
            lists.resize(2*n);
            if (!cold.empty()) cold.resize(lists.size());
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

    // Once the projection is proved, its search needs only the
    // consequences over projected variables. Stop propagating between
    // that vocabulary and the original bits. Removing mixed premises
    // can only make a subsequent RUP check more restrictive.
    void separate(int original) {
        for (size_t i = 0; i < lists.size(); ++i) {
            bool input = int(i/2) <= original;
            auto mixed = [&](Watch w) {
                if (w.offset < 0) return (abs(w.other) <= original) != input;
                for (int j = w.offset; data[j]; ++j)
                    if ((abs(data[j]) <= original) != input) return true;
                return false;
            };
            auto& ws = lists[i];
            ws.erase(remove_if(ws.begin(), ws.end(), mixed), ws.end());
        }
    }
    // Discard root-false literals permanently. The RAT test below uses
    // the original, unsimplified clauses, including satisfied ones.
    void add(Row& row, bool temporary = false) {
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
        // Even a temporary binary needs an offset so both watches
        // can be discarded before the assumption is withdrawn.
        int off = -1;
        if (n > 2 || temporary) {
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
    unique_ptr<Database> branch, projection, path_basis;
    Row base;
    int learned = 0;
    int guard = 0;
    size_t run = 0;
    Row common;
    int original = 0, largest = 0;
    size_t steps = 0, rat = 0;
    vector<Row> recent[2];
    vector<int> seen;
    int stamp = 0;

    // A blocked clause is RAT because every resolvent on its first
    // literal is tautological. Index the unsimplified input AND every
    // accepted addition before propagation can shorten or drop it.
    // Even an extension clause can constrain a subsequent input pivot.
    bool large = false;
    bool blocked = false;
    struct Occurrence { int offset, next; };
    vector<Occurrence> occurrences;
    Row heads, clauses;

    void index_clause(const Row& row) {
        if (heads.empty()) heads.resize(2*original+2, -1);
        require(clauses.size()+row.size() < 2000000000, "occurrence store full");
        int offset = int(clauses.size());
        for (int x : row) {
            if (abs(x) > original) continue;
            int& head = heads[idx(x)];
            occurrences.push_back({offset, head});
            head = int(occurrences.size())-1;
        }
        clauses.insert(clauses.end(), row.begin(), row.end());
        clauses.push_back(0);
    }

    bool is_blocked(const Row& row) {
        if (row.empty() || abs(row.front()) > original) return false;
        int opposite = -row.front();
        int i = heads.empty() ? -1 : heads[idx(opposite)];
        for (; i >= 0; i = occurrences[i].next) {
            int p = occurrences[i].offset;
            while (int x = clauses[p]) {
                if (x != opposite && seen[idx(-x)] == stamp) break;
                ++p;
            }
            if (!clauses[p]) return false;
        }
        ++rat;
        return true;
    }

    // Optional streaming RUP check for depth-first refutations. At depth d
    // the first d literals of path are false. After checking P or x by
    // propagation under -P and -x, pop -x and propagate x under -P using
    // that newly proved clause. Forget it when leaving P. This can reject
    // proofs needing older lemmas but never assumes an unchecked clause.
    bool prefix = false, subtree = false;
    int rat_floor = 0;
    struct Level { int literal; size_t mark; bool conflict; };
    vector<Level> path;

    void assume(int x) {
        size_t mark = db.trail.size();
        db.conflict = db.conflict || !db.push(x) || !db.propagate(mark);
    }
    void pop() {
        auto level = path.back();
        path.pop_back();
        while (db.trail.size() > level.mark) {
            db.value[abs(db.trail.back())] = 0;
            db.trail.pop_back();
        }
        db.conflict = level.conflict;
    }
    void check_prefix(const Row& row) {
        for (int x : row) require(abs(x) <= largest, "unexpected extension in prefix proof");
        size_t i = 0;
        while (i < row.size() && i < path.size() && row[i] == path[i].literal) ++i;
        while (path.size() > i) pop();
        for (; i < row.size(); ++i) {
            path.push_back({row[i], db.trail.size(), db.conflict});
            assume(-row[i]);
        }
        require(db.conflict, "failed prefix RUP");
        if (!row.empty()) {
            pop();
            assume(row.back());
        }
    }

    // A long block on original variables often shares a short prefix
    // of assumptions. Cache them only while every tested clause has
    // that prefix, so its RUP check already assumes all of them.
    // This cache can only prove RUP. Every miss and every RAT check
    // goes to the complete, unconditional database.
    bool check(const Row& row) {
        if (blocked) return extension(row) || db.rup(row);
        int first = row.empty() ? 0 : row.front();
        bool plain = all_of(row.begin(),row.end(),[&](int x) { return abs(x) <= original; });
        if (first != guard || !plain || (branch &&
                (row.size() < common.size() || !equal(common.begin(), common.end(), row.begin())))) {
            branch.reset();
            guard = first;
            run = 0;
        }
        if (!plain) return extension(row) || db.rup(row);
        if (!run) common.assign(row.begin(), row.begin()+min<size_t>(4,row.size()));
        else if (run < 1024) {
            size_t i = 0;
            while (i < row.size() && i < common.size() && row[i] == common[i]) ++i;
            common.resize(i);
        }
        if (first && ++run == 1024 && !db.get(first) && !db.conflict) {
            branch = make_unique<Database>();
            branch->reserve(original);
            for (int x : common) {
                Row assumption{-x};
                branch->add(assumption);
            }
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
        if (row.empty() || largest == original || largest <= rat_floor || abs(row[0]) != largest) return false;
        int pivot = row[0];
        const auto& opposite = recent[pivot > 0];
        // A factored clause product can have thousands of rows on one
        // side of a fresh pivot. Bound work per addition, and check every
        // resolvent even when the opposite side spans the whole product.
        if (opposite.size() > 4096) return false;
        for (const auto& prev : opposite) {
            Row resolvent(row.begin()+1, row.end());
            for (int x : prev) if (x != -pivot) resolvent.push_back(x);
            if (!db.rup(resolvent)) return false;
        }
        ++rat;
        return true;
    }

    // Every RUP check in a block assumes -guard. Retain precisely that
    // assumption and its consequences. A unit ending a block is tested
    // before backtracking and then installed at the unconditional root.
    bool guards = false;
    Row projected, local;
    int variables = 0, worker = 0, workers = 1;
    size_t units = 0;

    bool assigned() const { return units % workers == size_t(worker); }
    size_t root = 0, saved_data = 0;
    bool root_conflict = false;
    void backtrack() {
        if (!guard) return;
        // Local clauses were simplified under -guard. Forget them
        // (including relocated watches) before changing branches.
        if (db.data.size() != saved_data) {
            for (auto& ws : db.lists) {
                ws.erase(remove_if(ws.begin(), ws.end(), [&](Database::Watch w) {
                    return w.offset > int(saved_data);
                }), ws.end());
            }
            db.data.resize(saved_data);
        }
        while (db.trail.size() > root) {
            db.value[abs(db.trail.back())] = 0;
            db.trail.pop_back();
        }
        db.conflict = root_conflict;
        branch.reset();
        guard = 0;
    }
    void guarded(Row& row) {
        int first = row.empty() ? 0 : row.front();
        if (guard != first) backtrack();
        if (!guard && row.size() > 1) {
            guard = first;
            root = db.trail.size();
            saved_data = db.data.size();
            root_conflict = db.conflict;
            db.conflict = root_conflict || !db.push(-guard) || !db.propagate(root);
        }
        // A projection may mention only a small fraction of the
        // input wires. Rename them injectively in a smaller database. Drop
        // the guard only while its negation is assumed. Backtracking
        // discards the whole cache, including all simplified clauses.
        if (branch) {
            local.clear();
            for (size_t i = guard ? 1 : 0; i < row.size(); ++i) {
                int x = row[i];
                int& v = projected[abs(x)];
                if (!v) v = ++variables;
                local.push_back(x < 0 ? -v : v);
            }
            branch->reserve(variables);
            if (++branch->tick % 4096 == 0 && variables <= 65536)
                branch->prioritize(1, branch->tick-8192);
        }
        require((branch && branch->rup(local)) || db.rup(row), "failed guarded RUP");
        if (branch) branch->add(local);
        if (row.size() <= 1) backtrack();
        db.add(row, guard != 0);
    }

    void consume(Row& row, bool proof) {
        if (proof) ++steps;
        if (proof && prefix) {
            check_prefix(row);
            if (subtree && row.size() == 1) {
                // The last pop restored the root. check_prefix has
                // installed the proved unit there. No sibling survives.
                require(path.empty(), "unfinished subtree");
                prefix = subtree = false;
            }
            return;
        }
        int hi = largest;
        for (int x : row) hi = max(hi, abs(x));
        if (hi > largest) {
            require(proof && !guards, "variable outside DIMACS header");
            projection.reset();
            largest = hi;
            recent[0].clear();
            recent[1].clear();
            branch.reset();
            run = 0;
            db.reserve(hi, large ? large_limit : limit);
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
        if (proof && guards) {
            // Each unit ends a block, including the proof of that unit.
            // Only units survive backtracking. A worker can therefore
            // check its blocks given just the earlier units. The other
            // workers must independently prove all those premises, in
            // the same strictly forward dependency order.
            bool unit = row.size() == 1;
            if (assigned()) guarded(row);
            else if (unit) db.add(row);
            if (unit) {
                branch.reset();
                ++units;
            }
            return;
        }
        if (!proof && !prefix && !blocked && !guards) remember(row);
        // A local RUP witness is sufficient because this database
        // contains only earlier validated clauses. All misses and
        // all RAT obligations still go to the complete database.
        if (proof && !(projection && projection->rup(row)) &&
            !(blocked && is_blocked(row)) && !check(row)) {
            cerr << "unproved clause";
            for (int x : row) cerr << " " << x;
            cerr << "\n";
            throw runtime_error("failed RUP and restricted RAT");
        }
        if (projection) {
            Row copy(row);
            projection->add(copy);
        }
        if (path_basis) {
            // Only unconditional, verified additions enter the replacement
            // database. It cannot help check any part of its own derivation.
            Row copy(row);
            path_basis->reserve(largest, large ? large_limit : limit);
            path_basis->add(copy);
        }
        if (blocked) index_clause(row);
        if (side && largest > original) recent[side < 0].push_back(row);
        db.add(row);
    }

    void read(const char* path, bool proof) {
        ifstream in(path);
        require(bool(in), "cannot open input");
        bool separated = false, paths = false;
        bool progress = proof && getenv("WASSAT_CHECK_PROGRESS");
        string line;
        const int maximum = large ? large_limit : (guards ? gate_limit : limit);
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
            // A path proof defines its extensions up front, then uses
            // only guarded RUP. Forget the branch-local clauses before
            // checking the covering argument. As with subtrees, never
            // allow RAT on a pivot that may occur in a forgotten clause.
            if (paths && p != end && *p == 'c') {
                if (line == "c wassat cover") {
                    backtrack();
                    guards = paths = false;
                }
                continue;
            }
            if (proof && !guards && !blocked && !prefix && line == "c wassat basis") {
                path_basis = make_unique<Database>();
                path_basis->reserve(largest, maximum);
                continue;
            }
            if (proof && !guards && !blocked && !prefix && line == "c wassat paths") {
                branch.reset();
                projection.reset();
                run = guard = 0;
                rat_floor = largest;
                // A subset suffices for RUP. The RAT floor also covers
                // pivots occurring in the discarded original database.
                if (path_basis) {
                    path_basis->reserve(largest, maximum);
                    db = std::move(*path_basis);
                    path_basis.reset();
                }
                guards = paths = true;
                continue;
            }
            if (proof && !guards && !blocked && !prefix && line == "c wassat projection") {
                projection = make_unique<Database>();
                projection->reserve(largest, large ? large_limit : limit);
            }
            if (proof && guards && assigned() && line == "c wassat projection") {
                branch = make_unique<Database>();
                projected.assign(original+1, 0);
                variables = 0;
            }
            // The arithmetic proof can finish before the gate proof.
            // Drop mixed watches once, keeping every RAT occurrence.
            // An inaccurate boundary can only cost us a RUP witness.
            if (proof && !guards && !prefix && !separated && line.compare(0, 18, "c wassat separate ") == 0) {
                int bound = 0;
                auto r = from_chars(p+18, end, bound);
                if (r.ec == errc() && r.ptr == end && bound >= original && bound < largest) {
                    db.separate(bound);
                    separated = true;
                }
            }
            // A postorder subtree ends at its first proved unit. Its
            // temporary clauses are forgotten, so any later RAT pivot
            // must be fresh even relative to the forgotten clauses.
            if (proof && !guards && !blocked && !prefix && line == "c wassat subtree") {
                branch.reset();
                run = 0;
                rat_floor = largest;
                subtree = prefix = true;
            }
            // An optional DRAT comment lets a producer switch to the
            // restricted check after the initial extension definitions.
            if (proof && !guards && !prefix &&
                (line == "c wassat prefix" || line == "c wassat tree")) {
                // A slot tree still propagates between input hits and
                // count extensions. A projected prefix needs only one side.
                if (line == "c wassat prefix") db.separate(original);
                prefix = true;
            }
            if (p == end || *p == 'c') continue;
            require(!done, "trailing data");
            if (!proof && count < 0) {
                require(end-p > 5 && string(p,5) == "p cnf" && p[5] == ' ', "missing DIMACS header");
                p += 5;
                original = largest = number();
                count = number();
                space();
                require(p == end && largest >= 1 && largest <= maximum && count >= 0, "bad header");
                db.reserve(original);
                continue;
            }
            while (p < end) {
                int x = number();
                space();
                if (x) {
                    require(x >= -maximum && x <= maximum && row.size() < 1000000, "invalid literal");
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
                try {
                    consume(row,proof);
                } catch (const exception& e) {
                    throw runtime_error("step " + to_string(steps) + ": " + e.what());
                }
                if (progress && steps % 50000 == 0 && (workers == 1 || assigned()))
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
    try {
        Checker checker;
        checker.prefix = argc == 4 && string(argv[3]) == "--prefix";
        checker.large = argc == 4 && string(argv[3]) == "--large";
        checker.blocked = argc == 4 && string(argv[3]) == "--blocked";
        if (argc == 4 && string(argv[3]) == "--guards=3") checker.workers = 3;
        checker.guards = argc == 4 && (string(argv[3]) == "--guards" || checker.workers > 1);
        require(argc == 3 || checker.prefix || checker.blocked || checker.guards || checker.large,
                "usage: check_extensions CNF PROOF [--prefix|--blocked|--guards[=3]|--large]");
        vector<future<size_t>> jobs;
        for (int i = 1; i < checker.workers; ++i) {
            jobs.push_back(async(launch::async, [argv, i, count = checker.workers]() {
                Checker part;
                part.guards = true;
                part.worker = i;
                part.workers = count;
                part.read(argv[1], false);
                part.read(argv[2], true);
                return part.steps;
            }));
        }
        checker.read(argv[1], false);
        checker.read(argv[2], true);
        for (auto& job : jobs) require(job.get() == checker.steps, "inconsistent proof size");
        cout << "s VERIFIED UNSAT (" << checker.steps << " additions, "
             << checker.rat << " RAT)\n";
    } catch (const exception& e) {
        cerr << e.what() << "\n";
        return 1;
    }
}

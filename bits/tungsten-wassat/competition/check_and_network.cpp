// Verify an equivalence miter by exhausting its primary inputs. Each
// reconstructed node must be justified by three original Tseitin clauses.
// Any ignored clauses can only remove valuations.
#include "check_formula.hpp"
#include <array>
#include <set>

int main(int argc, char** argv) {
    try {
        require(argc == 2, "usage: check_and_network CNF");
        ifstream in(argv[1]);
        Formula f(in);
        require(f.nv <= 16000, "network too large");
        Row units, pins, order;
        set<pair<int,int>> binary;
        for (const auto& r : f.rows) {
            if (r.size() == 1) units.push_back(r[0]);
            if (r.size() == 2) binary.insert(minmax(r[0],r[1]));
        }
        Row left(f.nv+1), right(f.nv+1), sign(f.nv+1);
        for (const Row& r : f.rows) if (r.size() == 3) {
            for (int i = 0; i < 3; ++i) {
                int v = r[i], x = -r[(i+1)%3], y = -r[(i+2)%3];
                if (!binary.count(minmax(-v,x)) || !binary.count(minmax(-v,y))) continue;
                left[abs(v)] = x;
                right[abs(v)] = y;
                sign[abs(v)] = v;
            }
        }
        Row done(f.nv+1);
        for (int v : units) if (!left[abs(v)]) done[abs(v)] = v;
        for (int v = 1; v <= f.nv; ++v)
            if (!left[v] && !done[v]) { done[v] = v; pins.push_back(v); }
        require(pins.size() <= 32, "too many inputs");
        for (;;) {
            bool progress = false, complete = true;
            for (int v = 1; v <= f.nv; ++v) if (!done[v]) {
                if (done[abs(left[v])] && done[abs(right[v])]) {
                    done[v] = v;
                    order.push_back(v);
                    progress = true;
                } else complete = false;
            }
            if (complete) break;
            require(progress, "cycle");
        }

        using U = uint64_t;
        constexpr int width = 32;
        vector<array<U,width>> value(f.nv+1);
        for (int v : units) if (!left[abs(v)]) value[abs(v)].fill(v > 0 ? ~U(0) : 0);
        U size = U(1)<<pins.size();
        for (U base = 0; base < size; base += 64*width) {
            for (unsigned i = 0; i < pins.size(); ++i) {
                auto& a = value[pins[i]];
                if (i >= 6) {
                    for (int w = 0; w < width; ++w) a[w] = -((base+64*w)>>i & 1);
                } else if (!base) {
                    U mask = 0;
                    for (int j = 0; j < 64; ++j) if ((j>>i)&1) mask |= U(1)<<j;
                    a.fill(mask);
                }
            }
            for (int v : order) {
                int a = left[v], b = right[v];
                const auto& x = value[abs(a)];
                const auto& y = value[abs(b)];
                U m = a < 0 ? ~U(0) : 0, n = b < 0 ? ~U(0) : 0;
                for (int w = 0; w < width; ++w) value[v][w] = ((x[w]^m) & (y[w]^n)) ^ (sign[v] < 0 ? ~U(0) : 0);
            }
            for (int w = 0; w < width; ++w) {
                U possible = ~U(0);
                for (int v : units) possible &= value[abs(v)][w] ^ (v < 0 ? ~U(0) : 0);
                require(!possible, "counterexample to network bound");
            }
        }
        cout << "s VERIFIED UNSAT (" << size << " valuations)\n";
    } catch (const exception& e) {
        cerr << e.what() << '\n';
        return 1;
    }
}

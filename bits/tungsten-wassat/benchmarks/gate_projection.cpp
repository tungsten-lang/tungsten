// Independent check of a case cover or a single projection on the original DIMACS.
// No gate semantics are needed. Intersect the truth tables of adjacent
// clauses, then propagate all signed equalities common to surviving rows.
// Every model must satisfy each equality. For a live case substitute
// them into the original clauses and print a DIMACS for DRAT replay.
#include <algorithm>
#include <array>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>
using namespace std;
using Clause = array<int, 3>;
const int column[] = {0xaaaa, 0xcccc, 0xf0f0, 0xff00};

struct Table {
  int vars[4]{};
  int size = 0, allowed = 65535;
  void add(Clause clause) {
    int on = 0;
    for (int literal : clause)
      if (literal) {
        int i = 0;
        while (i < size && vars[i] != abs(literal))
          ++i;
        if (i == size) {
          if (size == 4)
            throw runtime_error("wide group");
          vars[size++] = abs(literal);
        }
        on |= literal > 0 ? column[i] : 65535 ^ column[i];
      }
    allowed &= on;
  }
};

struct Check {
  int n, changes;
  vector<Clause> clauses;
  vector<int> units, parents, small;
  vector<Table> table;
  bool conflict;
  void read(istream &fp) {
    string key, kind;
    int count;
    if (!(fp >> key >> kind >> n >> count) || key != "p" || kind != "cnf" ||
        n < 1 || n > 16000000 || count < 1 || count > 64000000)
      throw runtime_error("header");
    table.resize(n + 1);
    parents.resize(n + 1);
    clauses.reserve(count);
    for (int k = 0; k < count; k++) {
      Clause c{};
      int top = 0, length = 0, l;
      while (true) {
        if (!(fp >> l) || l > n || l < -n)
          throw runtime_error("literal");
        if (!l)
          break;
        if (length == 3)
          throw runtime_error("long clause");
        c[length++] = l;
        top = max(top, abs(l));
      }
      if (length == 0)
        throw runtime_error("empty input clause");
      if (length == 1)
        units.push_back(c[0]);
      else
        table[top].add(c);
      clauses.push_back(c);
    }
    if (fp >> key || find(units.begin(), units.end(), 1) == units.end())
      throw runtime_error("input");
    // This subset is only an accelerator. A contradiction from it suffices.
    vector<unsigned char> seen(n + 1);
    seen[n] = 1;
    for (int k = n; k >= 1; k--)
      if (seen[k]) {
        small.push_back(k);
        const auto &t = table[k];
        for (int j = 0; j < t.size; j++)
          seen[t.vars[j]] = 1;
      }
    reverse(small.begin(), small.end());
  }
  // Guess a useful cover from ternary clauses of the form (a b v).
  // The guess need not be right. Its negation must lead to a conflict
  // by truth table propagation on the original formula below.
  vector<int> propose() const {
    vector<array<int, 2>> inputs(n + 1);
    for (const Clause &c : clauses)
      if (c[2] > max(abs(c[0]), abs(c[1])))
        inputs[c[2]] = {-c[0], -c[1]};
    auto factors = [&](int x) {
      vector<int> stack{x}, out;
      while (!stack.empty()) {
        x = stack.back();
        stack.pop_back();
        if (x > 0 && inputs[x][0]) {
          stack.push_back(inputs[x][0]);
          stack.push_back(inputs[x][1]);
        } else
          out.push_back(x);
        if (stack.size() + out.size() > 4096)
          throw runtime_error("large conjunction");
      }
      return out;
    };
    auto [a, b] = inputs[n];
    if (a >= 0 || b >= 0)
      throw runtime_error("expected a final disjunction");
    vector<int> best;
    for (int x : factors(-b))
      if (x < 0) {
        auto row = factors(-x);
        if (row.size() > best.size() && row.size() <= 128)
          best = row;
      }
    if (best.size() < 2)
      throw runtime_error("no cover");
    vector<int> split{-a};
    for (auto p = best.rbegin(); p != best.rend(); ++p)
      split.push_back(-*p);
    return split;
  }

  // The input unit 1 makes representative +1 true and -1 false.
  int root(int x) {
    int v = abs(x), s = x < 0 ? -1 : 1;
    while (parents[v] != v) {
      int p = parents[v];
      if (p < 0)
        s = -s;
      v = abs(p);
    }
    parents[abs(x)] = x < 0 ? -s * v : s * v;
    return s * v;
  }
  void eq(int x, int y) {
    int a = root(x), b = root(y);
    if (a == b)
      return;
    if (a == -b) {
      conflict = true;
      return;
    }
    if (abs(a) < abs(b))
      swap(a, b);
    parents[abs(a)] = a < 0 ? -b : b;
    ++changes;
  }
  // A bit denotes a valuation of up to four variables. Remove rows
  // incompatible with known facts, then keep only facts true in
  // *every* remaining row. A round limit can only weaken propagation.
  void visit(const Table &t) {
    if (!t.size)
      return;
    int possible = t.allowed, r[4];
    for (int j = 0; j < t.size; j++) {
      r[j] = root(t.vars[j]);
      if (abs(r[j]) == 1)
        possible &= r[j] > 0 ? column[j] : 65535 ^ column[j];
      else
        for (int i = 0; i < j; i++) {
          if (r[i] == r[j])
            possible &= ~(column[i] ^ column[j]);
          if (r[i] == -r[j])
            possible &= column[i] ^ column[j];
        }
    }
    if (possible == 0) {
      conflict = true;
      return;
    }
    for (int j = 0; j < t.size; j++) {
      if (abs(r[j]) == 1)
        continue;
      int ones = possible & column[j];
      if (!ones || ones == possible)
        eq(r[j], ones ? 1 : -1);
      else
        for (int i = 0; i < j; i++) {
          if (abs(r[i]) == abs(r[j]))
            continue;
          int different = possible & (column[j] ^ column[i]);
          if (!different || different == possible)
            eq(r[j], different ? -r[i] : r[i]);
        }
    }
  }
  bool closes(const vector<int> &assumptions) {
    for (int i = 1; i <= n; i++)
      parents[i] = i;
    conflict = false;
    changes = 0;
    for (int x : units)
      eq(x, 1);
    for (int x : assumptions) {
      if (!x || x > n || x < -n)
        throw runtime_error("assumption");
      eq(x, 1);
    }
    for (int r = 0; r < 16 && !conflict; r++) {
      changes = 0;
      for (auto it = small.rbegin(); it != small.rend() && !conflict; it++)
        visit(table[*it]);
      for (int k : small)
        if (!conflict)
          visit(table[k]);
      if (!changes)
        break;
    }
    for (int r = 0; r < 12 && !conflict; r++) {
      changes = 0;
      for (int i = n; i > 0 && !conflict; i--)
        visit(table[i]);
      for (int i = 1; i <= n && !conflict; i++)
        visit(table[i]);
      if (!changes)
        break;
    }
    return conflict;
  }
  // Substitution preserves every candidate model. For the first case
  // we may also omit clauses outside the final variable's dependencies.
  // UNSAT of this relaxation suffices.
  void residual(string path, bool first) {
    vector<unsigned char> keep;
    if (first) {
      keep.resize(n + 1);
      for (int x : small)
        keep[x] = 1;
    }
    vector<int> ids(n + 1);
    vector<Clause> out;
    int nv = 0;
    for (const auto &c : clauses) {
      if (first && !keep[max({abs(c[0]), abs(c[1]), abs(c[2])})])
        continue;
      Clause d{};
      int len = 0;
      bool drop = false;
      for (int x : c)
        if (x) {
          int y = root(x);
          if (y == 1 || find(d.begin(), d.end(), -y) != d.end()) {
            drop = true;
            break;
          }
          if (y != -1 && find(d.begin(), d.end(), y) == d.end())
            d[len++] = y;
        }
      if (drop)
        continue;
      if (!len)
        throw runtime_error("unpropagated conflict");
      for (int &y : d)
        if (y) {
          int &v = ids[abs(y)];
          if (!v)
            v = ++nv;
          y = y < 0 ? -v : v;
        }
      out.push_back(d);
    }
    if (out.empty())
      throw runtime_error("possible model");
    ofstream fp(path);
    fp << "p cnf " << nv << " " << out.size() << "\n";
    for (auto &c : out) {
      for (int x : c)
        if (x)
          fp << x << " ";
      fp << "0\n";
    }
    fp.close();
    if (!fp)
      throw runtime_error("write");
    printf("residual %d %zu\n", nv, out.size());
  }

  // In increasing order, prefer a value of v when both values satisfy
  // the clauses with largest variable v and all later uses agree in
  // sign. Doing so preserves those clauses and can only help the rest.
  // Units are uses too. This gives a completion of every input model.
  void prefer_monotone() {
    vector<unsigned char> uses(n + 1);
    for (const auto &c : clauses) {
      int top = max({abs(c[0]), abs(c[1]), abs(c[2])});
      for (int x : c)
        if (x && (!c[1] || abs(x) < top))
          uses[abs(x)] |= x > 0 ? 1 : 2;
    }
    for (int v = 2; v <= n; ++v) {
      Table &t = table[v];
      for (int i = 0; i < t.size; ++i)
        if (t.vars[i] == v) {
          int shift = 1 << i;
          int both = t.allowed & (t.allowed >> shift) & ~column[i];
          if (uses[v] == 1)
            t.allowed &= ~both;
          if (uses[v] == 2)
            t.allowed &= ~(both << shift);
        }
    }
  }

  // Enumerate every valuation on the distinct remaining inputs. Record
  // a function only if its output is unique for every valuation. Two
  // tables computing the same function must agree on every model.
  void merge_functions() {
    map<array<int, 4>, int> functions;
    for (int v = 2; v <= n; ++v) {
      const auto &t = table[v];
      if (t.size == 0 || abs(root(v)) == 1)
        continue;
      array<int, 4> key{};
      int names[4], output = -1, count = 0;
      for (int i = 0; i < t.size; ++i) {
        names[i] = root(t.vars[i]);
        if (t.vars[i] == v)
          output = i;
        else if (abs(names[i]) != 1)
          key[count++] = abs(names[i]);
      }
      if (output == -1)
        throw runtime_error("missing output");
      sort(key.begin(), key.begin() + count);
      int high = 0, low = 0;
      for (int k = 0; k < 8; ++k) {
        int mask = 0;
        for (int i = 0; i < t.size; ++i) {
          if (i == output)
            continue;
          int x = names[i], j = 0;
          while (j < count && key[j] != abs(x))
            ++j;
          bool one = abs(x) == 1 || ((k >> j) & 1);
          if (one == (x > 0))
            mask |= 1 << i;
        }
        if (t.allowed & (1 << mask))
          low |= 1 << k;
        if (t.allowed & (1 << (mask | (1 << output))))
          high |= 1 << k;
      }
      if ((low ^ high) != 255)
        continue;
      key[3] = high;
      auto [entry, fresh] = functions.emplace(key, v);
      if (!fresh)
        eq(v, entry->second);
    }
  }

  // A contradiction under no assumptions proves the whole input. Report
  // that separately from a residual which still needs a proof.
  bool refuted() {
    prefer_monotone();
    if (closes({}))
      return true;
    for (int r = 0; r < 12; ++r) {
      changes = 0;
      merge_functions();
      for (int i = n; i > 0 && !conflict; --i)
        visit(table[i]);
      for (int i = 1; i <= n && !conflict; ++i)
        visit(table[i]);
      if (conflict)
        return true;
      if (!changes)
        break;
    }
    return false;
  }
};
int main(int argc, char **argv) try {
  bool fold = argc == 4 && string(argv[3]) == "--fold";
  if (argc != 3 && !fold)
    throw runtime_error("usage: gate_projection input.cnf new-directory [--fold]");
  ios::sync_with_stdio(false);
  ifstream fp(argv[1]);
  Check check;
  check.read(fp);
  if (fold) {
    if (!filesystem::create_directory(argv[2]))
      throw runtime_error("output directory exists");
    if (check.refuted())
      puts("s VERIFIED UNSAT");
    else
      check.residual(string(argv[2]) + "/fold.cnf", false);
    return 0;
  }
  auto split = check.propose();
  vector<int> excluded;
  for (int y : split)
    excluded.push_back(-y);
  if (!check.closes(excluded))
    throw runtime_error("case coverage not proved");
  if (!filesystem::create_directory(argv[2]))
    throw runtime_error("output directory exists");
  ofstream cover(string(argv[2]) + "/cover");
  for (size_t k = 0; k < split.size(); ++k)
    cover << (k ? " " : "") << split[k];
  cover << "\n";
  cover.close();
  if (!cover)
    throw runtime_error("write cover");
  puts("covered");
  // guard_proof.py pairs line i of 'cases' with i.cnf and i.drat.
  ofstream cases(string(argv[2]) + "/cases");
  int k = 0, live = 0;
  for (int y : split) {
    printf("case %d %d ", k, y);
    if (check.closes({y}))
      puts("closed");
    else {
      cases << y << "\n";
      check.residual(string(argv[2]) + "/" + to_string(live++) + ".cnf", k == 0);
    }
    k++;
    fflush(stdout);
  }
  cases.close();
  if (!cases)
    throw runtime_error("write cases");
  puts("done");
  return 0;
} catch (const exception &e) {
  cerr << e.what() << "\n";
  return 1;
}

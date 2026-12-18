// Read two definitional CNFs, share primary inputs, and factor both into
// a single Boolean DAG. The two outputs must be asserted conjunctions.
#include <algorithm>
#include <array>
#include <climits>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <map>
#include <set>
#include <sstream>
#include <stdexcept>
#include <tuple>
#include <unordered_map>
#include <unordered_set>
#include <vector>
using namespace std;

static void require(bool p) {
  if (!p)
    throw runtime_error("not a supported definitional circuit");
}
using U = uint64_t;
using V = vector<int>;
constexpr U col[] = {0xaaaaaaaaaaaaaaaa, 0xcccccccccccccccc,
                     0xf0f0f0f0f0f0f0f0, 0xff00ff00ff00ff00,
                     0xffff0000ffff0000, 0xffffffff00000000};
int sign(int x) { return x < 0 ? -1 : 1; }

struct Gate {
  V inputs;
  int yes = 0, no = 0;
  void clause(int output, const V &literals) {
    int mask = 65535;
    for (int lit : literals) {
      int k = find(inputs.begin(), inputs.end(), abs(lit)) - inputs.begin();
      require(k < 4);
      if (k == int(inputs.size()))
        inputs.push_back(abs(lit));
      mask &= lit > 0 ? ~col[k] : col[k];
    }
    (output > 0 ? yes : no) |= mask;
  }
};

struct Circuit {
  vector<Gate> gates;
  V order, inputs, height;
  int root = 0;
  Circuit(const string &path) {
    ifstream in(path);
    string line;
    do {
      require(bool(getline(in, line)));
    } while (line.empty() || line[0] == 'c');
    istringstream header(line);
    int n, m;
    string p, cnf;
    require(bool(header >> p >> cnf >> n >> m) && p == "p" && cnf == "cnf" &&
            n > 2 && n < 10000000 && m > 0);
    gates.resize(n + 1);
    V units, tail;
    for (int i = 0; i < m; i++) {
      int x, y;
      require(bool(in >> x) && x >= -n && x <= n && x != 0);
      tail.clear();
      for (;;) {
        require(bool(in >> y) && y >= -n && y <= n);
        if (!y)
          break;
        tail.push_back(y);
      }
      if (tail.empty())
        units.push_back(x);
      else
        gates[abs(x)].clause(x, tail);
    }
    require(!(in >> line));
    // A unit on a private, unused variable can be satisfied separately.
    for (int x : units)
      if (!gates[abs(x)].inputs.empty()) {
        require(!root && x > 0);
        root = x;
      }
    require(root != 0);
    height.resize(n + 1, -1);
    visit(root);
    for (int x : units)
      require(x == root || height[abs(x)] == -1);
    for (int x : units)
      require(find(units.begin(), units.end(), -x) == units.end());
    for (int i = 1; i <= n; i++) {
      if (!gates[i].inputs.empty())
        require(height[i] >= 0);
      else if (height[i] >= 0)
        inputs.push_back(i);
    }
  }
  void visit(int x) {
    int &h = height[x];
    require(h != -2);
    if (h >= 0)
      return;
    h = -2;
    auto &gate = gates[x];
    int level = 0;
    if (!gate.inputs.empty()) {
      // Each assignment must force exactly one polarity.
      require((gate.yes ^ gate.no) == 65535);
      for (int y : gate.inputs) {
        visit(y);
        level = max(level, height[y] + 1);
      }
    }
    h = level;
    order.push_back(x);
  }
};

// 1 is the true constant. Other positive IDs name leaves (empty),
// flattened AND / XOR (1 / 2), or a truth table (arity, mask, inputs).
struct HV {
  size_t operator()(V const &a) const {
    U v = 384729063;
    for (int x : a)
      v = (v ^ (x * 0x9ddfea08eb382d69ull)) * 0x429323087123d95dull;
    return v ^ (v >> 29);
  }
};
unordered_map<V, int, HV> intern;
vector<V> terms;

int save(V a) {
  auto [it, ok] = intern.emplace(a, terms.size());
  if (ok)
    terms.push_back(a);
  return it->second;
}
int both(int a, int b, int type) {
  V c;
  int sign = 1;
  for (int x : {a, b}) {
    if (type == 2 && x < 0)
      x = -x, sign = -sign;
    if (type == 1 && x == -1)
      return -1;
    if (abs(x) == 1) {
      if (type == 2)
        sign = -sign;
      continue;
    }
    auto &l = terms[abs(x)];
    if (x > 0 && l.size() && l[0] == type)
      c.insert(c.end(), l.begin() + 1, l.end());
    else
      c.push_back(x);
  }
  sort(c.begin(), c.end(), [](int x, int y) { return abs(x) < abs(y); });
  V z{type};
  for (int x : c) {
    if (z.size() > 1 && abs(x) == abs(z.back())) {
      if (type == 2)
        z.pop_back();
      else if (x != z.back())
        return -1;
    } else
      z.push_back(x);
  }
  if (z.size() == 1)
    return (type == 2 ? -1 : 1) * sign;
  if (z.size() == 2)
    return z[1] * sign;
  return sign * save(z);
}
// Absorb input polarities and substitutions, drop unused inputs, then
// factor disjoint supports if one side has only two distinct cofactors.
int eval(V p, int t) {
  require(p.size() <= 4);
  int k = p.size();
  V vars;
  for (int x : p)
    if (abs(x) != 1)
      vars.push_back(abs(x));
  sort(vars.begin(), vars.end());
  vars.erase(unique(vars.begin(), vars.end()), vars.end());
  int w = vars.size(), z = 0;
  int src[8];
  for (int j = 0; j < k; j++)
    src[j] = lower_bound(vars.begin(), vars.end(), abs(p[j])) - vars.begin();
  for (int i = 0; i < (1 << w); i++) {
    int s = 0;
    for (int j = 0; j < k; j++) {
      int v = p[j];
      bool b = abs(v) == 1 ? 1 : (i >> src[j] & 1);
      s |= (b ^ (v < 0)) << j;
    }
    z |= ((t >> s) & 1) << i;
  }
  for (int j = w - 1; j >= 0; j--) {
    int a = 0, b = 0;
    for (int i = 0; i < (1 << (w - 1)); i++) {
      int q = (i & ((1 << j) - 1)) | ((i >> j) << (j + 1));
      a |= (z >> q & 1) << i;
      b |= (z >> (q + (1 << j)) & 1) << i;
    }
    if (a == b) {
      vars.erase(vars.begin() + j);
      --w;
      z = a;
    }
  }
  if (!w)
    return z ? 1 : -1;
  if (w == 1)
    return (z == 2 ? 1 : -1) * vars[0];
  int mask = (1 << (1 << w)) - 1;
  if (w == 2) {
    if (z == 6 || z == 9)
      return both(vars[0], vars[1], 2) * (z == 6 ? 1 : -1);
    int pol = 1;
    if (__builtin_popcount(z) == 3)
      pol = -1, z ^= mask;
    require(__builtin_popcount(z) == 1);
    int s = __builtin_ctz(z);
    return pol *
           both((s & 1 ? 1 : -1) * vars[0], (s & 2 ? 1 : -1) * vars[1], 1);
  }
  for (int r = w - 1; r >= 2; r--)
    for (int m = 1; m < (1 << w) - 1; m++) {
      if (__builtin_popcount(m) != r)
        continue;
      V a, b;
      for (int j = 0; j < w; j++)
        if (m >> j & 1)
          a.push_back(vars[j]);
        else
          b.push_back(vars[j]);
      int left[16] = {}, n = 1 << r;
      for (int s = 0; s < (1 << w); s++)
        if (z >> s & 1) {
          int x = 0, y = 0;
          for (int j = w - 1; j >= 0; j--)
            if (m >> j & 1)
              x = 2 * x + (s >> j & 1);
            else
              y = 2 * y + (s >> j & 1);
          left[x] |= 1 << y;
        }
      int q = -1, st = 0;
      bool ok = true;
      for (int j = 1; j < n; j++)
        if (left[j] != left[0]) {
          if (q < 0)
            q = left[j];
          if (left[j] != q) {
            ok = false;
            break;
          }
          st |= 1 << j;
        }
      if (!ok || q < 0)
        continue;
      int x = eval(a, st);
      int tt = left[0] | (q << (1 << b.size()));
      b.push_back(x);
      return eval(b, tt);
    }
  int pol = (z & 1) ? -1 : 1;
  if (pol < 0)
    z ^= mask;
  V a{w, z};
  a.insert(a.end(), vars.begin(), vars.end());
  return pol * save(a);
}

void dump(const string &path, int left, int right) {
  require(left > 1 && right > 1 && terms[left].at(0) == 1 &&
          terms[right].at(0) == 1);
  V keep(terms.size()), number(terms.size());
  keep[left] = keep[right] = 1;
  for (int i = int(terms.size()) - 1; i >= 2; --i)
    if (keep[i]) {
      auto &row = terms[i];
      if (!row.empty())
        for (size_t j = row[0] <= 2 ? 1 : 2; j < row.size(); ++j)
          keep[abs(row[j])] = 1;
    }
  int n = 1;
  for (size_t i = 2; i < terms.size(); ++i)
    if (keep[i] || terms[i].empty())
      number[i] = ++n;
  ofstream out(path);
  out << number[left] << " " << number[right] << "\n";
  for (size_t i = 2; i < terms.size(); ++i)
    if (number[i]) {
      auto &r = terms[i];
      out << number[i];
      for (size_t j = 0; j < r.size(); ++j) {
        int x = r[j];
        if (j >= size_t(r[0] <= 2 ? 1 : 2)) {
          require(number[abs(x)] != 0);
          x = sign(x) * number[abs(x)];
        }
        out << " " << x;
      }
      out << "\n";
    }
  out.close();
  require(bool(out));
  cout << path << " has " << n - 1 << " terms" << endl;
}

// Primary input pairing is a proposed witness. Even an arbitrary
// permutation is safe as long as the implication is actually proved.
V primary;
pair<int, int> compare(const Circuit &a, const Circuit *b = nullptr) {
  if (b)
    require(a.inputs.size() == b->inputs.size());
  V pairing;
  ifstream map("order");
  int rank;
  while (b && map >> rank)
    pairing.push_back(rank);
  if (!pairing.empty()) {
    require(pairing.size() == a.inputs.size());
    V ordered = pairing;
    sort(ordered.begin(), ordered.end());
    for (size_t i = 0; i < ordered.size(); i++)
      require(ordered[i] == int(i));
  }
  terms.resize(2);
  V lhs(a.gates.size()), rhs(b ? b->gates.size() : 0);
  vector<pair<const Circuit *, int>> order;
  for (auto c : {&a, b})
    if (c)
      for (int v : c->order)
        order.emplace_back(c, v);
  stable_sort(order.begin(), order.end(), [](auto x, auto y) {
    return x.first->height[x.second] < y.first->height[y.second];
  });
  for (auto [c, v] : order) {
    V &ids = c == &a ? lhs : rhs;
    auto &gate = c->gates[v];
    if (gate.inputs.empty()) {
      if (c == &a) {
        ids[v] = terms.size();
        terms.emplace_back();
      } else {
        int pos = lower_bound(b->inputs.begin(), b->inputs.end(), v) -
                  b->inputs.begin();
        ids[v] = lhs[a.inputs.at(pairing.empty() ? pos : pairing[pos])];
        require(ids[v] > 1);
      }
    } else {
      V inputs;
      for (int u : gate.inputs)
        inputs.push_back(ids[u]);
      ids[v] = eval(inputs, gate.yes);
    }
  }
  primary.resize(terms.size());
  for (int v : a.inputs)
    primary[lhs[v]] = v;
  return {lhs[a.root], b ? rhs[b->root] : lhs[a.root]};
}

// Locate dense windows of 31 contiguous magnitude bits. The minimum
// count only controls where to spend work. Each merge is checked below.
map<int, V> windows(const vector<V> &table) {
  map<int, int> popularity;
  V lo(table.size(), INT_MAX), hi(table.size(), 0);
  for (size_t i = 2; i < table.size(); i++) {
    auto &r = table[i];
    if (r.empty())
      lo[i] = hi[i] = primary.at(i);
    else
      for (size_t j = r[0] <= 2 ? 1 : 2; j < r.size(); j++) {
        int x = abs(r[j]);
        lo[i] = min(lo[i], lo[x]);
        hi[i] = max(hi[i], hi[x]);
      }
    if (hi[i] - lo[i] == 30)
      ++popularity[lo[i]];
  }
  map<int, V> ports;
  int prev = -31;
  for (auto [base, count] : popularity)
    if (count >= 1000 && base >= prev + 31) {
      ports[base] = {};
      prev = base;
    }
  V owner(table.size());
  for (size_t i = 2; i < table.size(); i++) {
    auto it = ports.upper_bound(lo[i]);
    if (it != ports.begin() && hi[i] < (--it)->first + 31)
      owner[i] = it->first;
    auto &r = table[i];
    if (!r.empty())
      for (size_t j = r[0] <= 2 ? 1 : 2; j < r.size(); j++) {
        int v = abs(r[j]);
        if (owner[v] && owner[v] != owner[i])
          ports[owner[v]].push_back(v);
      }
  }
  for (auto &entry : ports) {
    V &ids = entry.second;
    sort(ids.begin(), ids.end());
    ids.erase(unique(ids.begin(), ids.end()), ids.end());
  }
  return ports;
}

int evalnode(V &r, V &rep) {
  int y = (r[0] == 1) ? 1 : -1;
  if (r[0] <= 2) {
    for (size_t j = 1; j < r.size(); j++) {
      int x = r[j];
      int a = rep[abs(x)] * sign(x);
      require(a);
      y = both(a, y, r[0]);
      if (y == -1 && r[0] == 1)
        break;
    }
    return y;
  }
  V q;
  for (size_t j = 2; j < r.size(); j++) {
    int x = r[j];
    int a = rep[abs(x)] * sign(x);
    require(a);
    q.push_back(a);
  }
  return eval(q, r[1]);
}
V needed;
void visit(int i, V &seen, vector<V> &table) {
  i = abs(i);
  if (seen[i]++ || i == 1)
    return;
  if (!table[i].empty()) {
    V &r = table[i];
    for (size_t j = (r[0] <= 2 ? 1 : 2); j < r.size(); j++)
      visit(r[j], seen, table);
  }
  needed.push_back(i);
}
using W = uint64_t;
constexpr int lanes = 64;
struct Block {
  W a[lanes];
};
struct Inst {
  int type, a, b;
};
vector<Inst> ops;
int emit(int code, int a, int b) {
  if (abs(a) == 1) {
    if (code == 1)
      return a > 0 ? b : -1;
    return a > 0 ? -b : b;
  }
  if (abs(b) == 1) {
    if (code == 1)
      return b > 0 ? a : -1;
    return b > 0 ? -a : a;
  }
  if (a == b)
    return code == 1 ? a : -1;
  if (a == -b)
    return code == 1 ? -1 : 1;
  int v = ops.size();
  ops.push_back({code, a, b});
  return v;
}
int shannon(V &args, int k, int t) {
  int m = (1 << (1 << k)) - 1;
  t &= m;
  if (!t)
    return -1;
  if (t == m)
    return 1;
  int z = 1 << (k - 1), a = t & ((1 << z) - 1), b = t >> z;
  if (a == b)
    return shannon(args, k - 1, a);
  int x = args[k - 1];
  if ((a ^ b) == ((1 << z) - 1))
    return emit(2, shannon(args, k - 1, a), x);
  return -emit(1, -emit(1, -x, shannon(args, k - 1, a)),
               -emit(1, x, shannon(args, k - 1, b)));
}

int canon(int x, V &d) { return sign(x) * d[abs(x)]; }
// Cofactor outputs become word-parallel AND/XOR programs. Signatures
// nominate pairs only. Compare every bit in every one of 2^23 lanes
// before accepting any equality. Splits never combine different parents.
void refine(const V &ports, map<int, V> &outs, unordered_set<int> &out,
            V &aliasesById) {
  V w(terms.size());
  w[1] = 1;
  ops.assign(25, {});
  for (int i = 2; i < 25; i++)
    w[i] = i;
  for (int i : needed)
    if (i >= 25) {
      auto &r = terms[i];
      int type = r[0];
      if (type <= 2) {
        int a = canon(r[1], w);
        for (size_t j = 2; j < r.size(); j++)
          a = emit(type, a, canon(r[j], w));
        w[i] = a;
      } else {
        V a;
        for (size_t j = 2; j < r.size(); j++)
          a.push_back(canon(r[j], w));
        w[i] = shannon(a, a.size(), r[1]);
      }
    }
  vector<Block> buf(ops.size());

  auto run = [&]() {
    for (size_t i = 25; i < ops.size(); i++) {
      auto [code, l, r] = ops[i];
      W a = -(W)(l < 0), b = -(W)(r < 0);
      auto &x = buf[abs(l)], &y = buf[abs(r)], &z = buf[i];
      if (code == 1) {
        for (int h = 0; h < lanes; h++)
          z.a[h] = (x.a[h] ^ a) & (y.a[h] ^ b);
      } else {
        for (int h = 0; h < lanes; h++)
          z.a[h] = x.a[h] ^ y.a[h] ^ a ^ b;
      }
    }
  };
  unsigned long long rng = 577647;
  for (int a = 2; a < 25; a++)
    for (int h = 0; h < lanes; h++) {
      rng ^= rng << 13;
      rng ^= rng >> 7;
      rng ^= rng << 17;
      buf[a].a[h] = rng;
    }
  for (W &word : buf[1].a)
    word = ~0ull;
  run();
  auto value = [&](int t) { return buf[abs(t)].a[0] ^ (-W(t < 0)); };
  V rep(ops.size());
  rep[1] = 1;
  unordered_map<W, int> byhash;
  V aliases;
  for (int x : out) {
    int t = abs(w[x]);
    if (rep[t])
      continue;
    W k = value(t);
    int pol = (k & 1) ? -1 : 1;
    int &v = byhash[k & 1 ? ~k : k];
    if (!v)
      v = pol * t;
    rep[t] = v * pol;
    if (rep[t] != t)
      aliases.push_back(t);
  }
  for (int start = 0; start < (1 << 23); start += lanes * 64) {
    for (int a = 0; a < 23; a++)
      for (int h = 0; h < lanes; h++)
        buf[2 + a].a[h] = a < 6 ? col[a] : -W(((start + h * 64) >> a) & 1);
    run();
    int len = 0;
    unordered_map<W, int> split;
    unordered_map<int, int> parent;
    for (int x : aliases) {
      int y = rep[x];
      auto &p = buf[x], &q = buf[abs(y)];
      W m = -W(y < 0);
      W bad = 0;
      for (int k = 0; k < lanes; k++)
        bad |= p.a[k] ^ q.a[k] ^ m;
      if (bad) {
        W hsh = abs(y);
        for (int k = 0; k < lanes; k++)
          hsh = (hsh ^ (p.a[k] ^ m)) * 0x9e3779b97f4a7c15ull;
        int &candidate = split[hsh];
        int tgt = candidate * sign(y);
        if (!candidate) {
          candidate = sign(y) * x;
          parent[x] = y;
          rep[x] = x;
          continue;
        }
        if (abs(parent[abs(tgt)]) != abs(y)) {
          rep[x] = x;
          continue;
        }
        auto &r = buf[abs(tgt)];
        W flip = -W(tgt < 0);
        bad = 0;
        for (int k = 0; k < lanes; k++)
          bad |= p.a[k] ^ r.a[k] ^ flip;
        if (bad) {
          rep[x] = x;
          continue;
        }
        rep[x] = tgt;
      }
      aliases[len++] = x;
    }
    aliases.resize(len);
  }
  unordered_map<V, int, HV> classes;

  for (int v : ports) {
    V list;
    for (int x : outs.at(v)) {
      int value = canon(canon(x, w), rep);
      require(value);
      list.push_back(value);
    }
    int pol = sign(list.at(0));
    for (int &x : list)
      x *= pol;
    int &r = classes[list];
    if (!r)
      r = v * pol;
    if (abs(r) != v) {
      require(abs(r) < v);
      aliasesById[v] = r * pol;
    }
  }
  cout << ports.size() << " ports, " << classes.size() << " distinct functions"
       << endl;
}

void fold(int base, const V &ports, vector<V> &original, V &aliases) {
  intern.clear();
  terms.clear();
  terms.resize(25);
  V seen(original.size()), rep(original.size());
  needed.clear();
  for (int v : ports)
    visit(v, seen, original);
  map<int, V> cofactors;
  for (int e = 0; e < 256; e++) {
    for (int i : needed) {
      if (primary[i]) {
        int a = primary[i] - base;
        require(a >= 0 && a < 31);
        rep[i] = (a < 23) ? a + 2 : (e >> (a - 23) & 1 ? 1 : -1);
      } else
        rep[i] = evalnode(original[i], rep);
    }
    for (int v : ports)
      cofactors[v].push_back(rep[v]);
  }
  needed.clear();
  seen.assign(terms.size(), 0);
  unordered_set<int> outputs;
  for (int v : ports)
    for (int i : cofactors[v]) {
      if (abs(i) > 1)
        outputs.insert(abs(i));
      visit(i, seen, terms);
    }
  refine(ports, cofactors, outputs, aliases);
}

int main(int argc, char **argv) try {
  if (argc == 2) {
    Circuit original(argv[1]);
    // Factor only the original in this pass. Number its primary
    // leaves exactly as in the eventual comparison.
    auto roots = compare(original);
    dump("input.dag", roots.first, roots.first);
    ofstream labels("labels");
    for (size_t i = 2; i < primary.size() && primary[i]; ++i)
      labels << primary[i] << "\n";
    labels.close();
    require(bool(labels));
    return 0;
  }
  require(argc == 3);
  int left, right;
  {
    Circuit original(argv[1]), candidate(argv[2]);
    tie(left, right) = compare(original, &candidate);
  }
  dump("before.dag", left, right);
  vector<V> original = std::move(terms);
  V rep(original.size()), aliases(original.size());
  for (auto &[base, ports] : windows(original)) {
    cout << "Testing window at " << base << endl;
    fold(base, ports, original, aliases);
  }
  intern.clear();
  terms.clear();
  terms.resize(2);
  int merged = 0;
  for (size_t i = 2; i < original.size(); i++) {
    int alias = aliases[i];
    if (primary[i]) {
      rep[i] = terms.size();
      require(rep[i] == int(i));
      terms.emplace_back();
    } else if (alias) {
      rep[i] = sign(alias) * rep[abs(alias)];
      merged++;
    } else
      rep[i] = evalnode(original[i], rep);
  }
  cout << "Merged " << merged << " signals" << endl;
  dump("after.dag", rep[left], rep[right]);
  return 0;
} catch (const exception &e) {
  cerr << e.what() << endl;
  return 1;
}

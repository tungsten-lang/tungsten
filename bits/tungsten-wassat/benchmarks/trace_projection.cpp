// Independent trace verifier. Read the original DIMACS from stdin,
// check every polarity needed to justify the output and emit complete
// AND definitions on stdout. Any original model induces a model of
// this file. Check a DRAT proof against this file to certify UNSAT.
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <stdexcept>
#include <unordered_map>
#include <vector>
using namespace std;

static void require(bool ok) {
  if (!ok)
    throw runtime_error("invalid formula or projection");
}

// Bounded reader for the DIMACS subset emitted by the trace benchmarks.
struct Input {
  FILE *file;
  int n, remaining;
  explicit Input(FILE *f) : file(f) {
    long long vars, rows;
    require(f != nullptr);
    require(fscanf(f, " p cnf %lld %lld", &vars, &rows) == 2);
    require(vars >= 2 && vars <= 50000000 && rows >= 2 && rows <= 150000001);
    n = int(vars);
    remaining = int(rows);
  }
  int literal() {
    int c;
    do {
      c = getc_unlocked(file);
    } while (c == ' ' || c == '\t' || c == '\r' || c == '\n');
    bool neg = c == '-';
    if (neg)
      c = getc_unlocked(file);
    require(c >= '0' && c <= '9');
    int v = 0;
    do {
      v = 10 * v + c - '0';
      require(v <= n);
      c = getc_unlocked(file);
    } while (c >= '0' && c <= '9');
    require(c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == EOF);
    return neg ? -v : v;
  }
  array<int, 3> row() {
    require(remaining-- > 0);
    array<int, 3> r{};
    int j = 0;
    while (int v = literal()) {
      require(j < 3);
      r[j++] = v;
    }
    require(j > 0);
    return r;
  }
  void finish() {
    char c;
    require(!remaining && fscanf(file, " %c", &c) == EOF && !ferror(file));
  }
};

static uint64_t key(int a, int b) {
  if (a > b)
    swap(a, b);
  return (uint64_t(uint32_t(a)) << 32) | uint32_t(b);
}

static void project(Input &src) {
  // Read definitions by output, independently of the projection order.
  // Check the polarity obligations backwards from the asserted output.
  struct Gate {
    int a, b;
    bool forward, reverse;
  };
  vector<Gate> gates(src.n + 1);
  require(src.row() == array<int, 3>{1, 0, 0});
  auto next = src.row();
  int first = abs(next[0]);
  require(first >= 3 && first <= src.n);
  int pins = first - 2;
  for (int v = first; v <= src.n; ++v) {
    Gate &g = gates[v];
    if (next[0] == -v) {
      g.forward = true;
      require(next[1] && !next[2]);
      g.a = next[1];
      next = src.row();
      require(next[0] == -v && next[1] && !next[2]);
      g.b = next[1];
      next = src.row();
    }
    if (next[0] == v && next[2]) {
      g.reverse = true;
      if (g.forward)
        require(key(g.a, g.b) == key(-next[1], -next[2]));
      g.a = -next[1];
      g.b = -next[2];
      next = src.row();
    }
    require(g.a && g.b && abs(g.a) < v && abs(g.b) < v);
  }
  require(next == array<int, 3>{src.n, 0, 0});
  src.finish();
  vector<unsigned char> need(src.n + 1);
  need[src.n] = 1;
  for (int v = src.n; v >= first; --v) {
    auto g = gates[v];
    for (int sign : {1, -1}) {
      if (!(need[v] & (sign > 0 ? 1 : 2)))
        continue;
      require(sign > 0 ? g.forward : g.reverse);
      for (int x : {g.a, g.b})
        need[abs(x)] |= x * sign > 0 ? 1 : 2;
    }
  }

  // Re-evaluate on symbolic inputs. True and false are outside the
  // entire range of projected literals.
  int one = src.n + 1;
  unordered_map<uint64_t, int> defs;
  defs.reserve((src.n - first + 1) / 2);
  vector<pair<int, int>> outputs;
  vector<int> image(src.n + 1);
  image[1] = one;
  for (int v = 2; v < first; ++v)
    image[v] = v - 1;
  auto value = [&](int x) { return x < 0 ? -image[-x] : image[x]; };
  for (int v = first; v <= src.n; ++v) {
    int a = value(gates[v].a), b = value(gates[v].b);
    if (a == -b || a == -one || b == -one)
      image[v] = -one;
    else if (a == b || b == one)
      image[v] = a;
    else if (a == one)
      image[v] = b;
    else {
      auto [it, fresh] = defs.emplace(key(a, b), pins + 1 + int(outputs.size()));
      if (fresh)
        outputs.emplace_back(min(a, b), max(a, b));
      image[v] = it->second;
    }
  }
  require(abs(image[src.n]) != one);
  int count = int(outputs.size());
  printf("p cnf %d %d\n%d 0\n", pins + count, 3 * count + 1, image[src.n]);
  int v = pins;
  for (auto [x, y] : outputs) {
    ++v;
    printf("%d %d %d 0\n%d %d 0\n%d %d 0\n", v, -x, -y, -v, x, -v, y);
  }
  require(!ferror(stdout) && fflush(stdout) == 0);
  fprintf(stderr, "verified %d inputs, %d ANDs, %d original variables\n", pins, count, src.n);
}

int main() try {
  Input src(stdin);
  project(src);
} catch (const exception &e) {
  fprintf(stderr, "%s\n", e.what());
  return 1;
}

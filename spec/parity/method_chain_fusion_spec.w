# Eager method chains may fuse only when callback order is unobservable.
-> check_chain(label, ok)
  raise "FAIL " + label if !ok

-> chain_counts(xs) (i64[]) i64
  xs.map(-> (x) x + 2).count(-> (v) v % 3 == 0)

-> chain_search(xs) (i64[]) i64
  xs.map(-> (x) x * 5).find(-> (v) v > 14)

-> chain_length(n) (i64) i64
  (1...n).map(-> (v) v * 2).length

-> chain_large_bounds(lo, hi)
  (lo..hi).map(-> (x) x + 4).find(-> (x) x > 1000000000000005)

-> chain_constant
  [1, 2, 3, 4].map(-> (x) x * 3).select(-> (v) v > 4).sum

-> chain_may_raise(x)
  raise "tail" if x == 3
  x

-> chain_raises_before_first
  begin
    [1, 2, 3].map(-> (x) chain_may_raise(x)).first
  rescue e
    return true
  false

xs = i64[6]
i = 0
while i < xs.size
  xs[i] = i + 1
  i += 1

check_chain("count predicate", chain_counts(xs) == 2)
check_chain("first match", chain_search(xs) == 15)
check_chain("detect", (xs.reject(-> (x) x < 2).detect -> (x) x % 2 == 1) == 3)
check_chain("first false", xs.map(-> (v) v > 4).first == false)
check_chain("first missing", xs.select(-> (v) v > 6).first == nil)
check_chain("empty", xs.reject(-> (v) v <= 6).empty?)
check_chain("false is present", !xs.map(-> (v) v > 6).empty?)
check_chain("count false", xs.map(-> (v) v > 4).count == 6)
check_chain("length", xs.map(-> (v) v + 2).length == 6)
check_chain("filtered size", xs.select(-> (v) v > 3).size == 3)
check_chain("empty count", chain_counts(i64[0]) == 0)
check_chain("any", xs.map(-> (v) v + 2).any?(-> (x) x == 5))
check_chain("none", !xs.map(-> (v) v + 2).none?(-> (x) x == 4))
check_chain("all", !xs.map(-> (v) v + 2).all?(-> (x) x >= 4))
check_chain("all empty", xs.select(-> (x) x > 6).all?(-> (x) x == 1))
check_chain("none empty", xs.select(-> (x) x > 6).none?(-> (x) x == 1))
check_chain("implicit item", (xs.map -> item * 2).find(-> (x) x > 6) == 8)
check_chain("exclusive size", chain_length(9) == 8 && chain_length(1) == 0)
check_chain("large bounds", chain_large_bounds(1000000000000000, 1000000000000004) == 1000000000000006)
check_chain("sum", chain_constant() == 27)
check_chain("large product", [1000000000000000, 1000000000000001].map(-> (x) x * x).sum == 2000000000000002000000000000001)
check_chain("min", (1..5).map(-> (x) x * 2).reject(-> (x) x < 4).min == 4)
check_chain("max", [1, 2, 3].map(-> (v) v + 1).max == 4)
check_chain("literal missing", [1, 2, 3].map(-> (v) v + 1).find(-> (v) v > 4) == nil)
check_chain("literal predicate", [1, 2, 3].map(-> (x) x + 1).none?(-> (x) x > 4))
check_chain("literal false", [1, 2, 3].map(-> (v) v < 0).first == false)
check_chain("materialize once", [1, 2, 3].map(-> (v) v * 2).reject(-> (v) v == 4) == [2, 6])
floats = %f64[1.5 2.5 3.5]
check_chain("typed floats", floats.map(-> (v) v * 2).count(-> (v) v > 4) == 2)

# The second map must see every effect of the first map. A later search
# must not skip the tail of an earlier effectful callback.
trace = []
values = [1, 2, 3].map(-> (x) trace.push(x).size).map(-> (y) trace.push(y + 10).size)
check_chain("callback order", trace == [1, 2, 3, 11, 12, 13])
check_chain("callback results", values == [4, 5, 6])
seen = []
hit = [1, 2, 3].map(-> (v) seen.push(v).size).find(-> (v) v == 1)
check_chain("eager before find", hit == 1 && seen == [1, 2, 3])
visited = []
n = [1, 2, 3].map(-> (v) visited.push(v).size).length
check_chain("eager before length", n == 3 && visited == [1, 2, 3])
check_chain("eager exception", chain_raises_before_first())
limit = 2
check_chain("capture", xs.select(-> (x) x > limit).count == 4)
<< "PASS method chain fusion"

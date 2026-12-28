# A block's parameters are its own variables. Compiled code lowers many blocks
# inline, and an equally named variable outside must neither change nor lend its
# type to the parameter.

-> t_each(xs)
  v = 5
  xs.each -> (v)
    q = v
  << "each [v]"

-> t_any(xs)
  v = 5
  xs.any? -> (v)
    v == 100
  << "any [v]"

-> t_find(xs)
  v = 5
  xs.find -> (v)
    v == 100
  << "find [v]"

-> t_range
  v = 5
  (0..3).each -> (v)
    q = v
  << "range [v]"

-> t_range_var(n)
  v = 5
  r = 0..n
  r.each -> (v)
    q = v
  << "range_var [v]"

-> t_times
  v = 5
  3.times -> (v)
    q = v
  << "times [v]"

-> t_size(xs)
  v = 5
  xs.size.times -> (v)
    q = v
  << "size.times [v]"

-> t_map(xs) (u8[])
  v = 5
  ys = xs.map -> (v)
    v + 1
  << "map [v]"

-> t_ewi(xs) (u8[])
  v = 5
  i = 6
  xs.each_with_index -> (v, i)
    q = v + i
  << "ewi [v] [i]"

-> t_each_index(xs) (u8[])
  i = 6
  xs.each_index -> (i)
    q = i
  << "each_index [i]"

-> t_reduce(xs) (u8[])
  v = 5
  a = 6
  s = xs.reduce(0) -> (a, v)
    a + v
  << "reduce [v] [a] [s]"

-> t_select(xs)
  v = 5
  ys = xs.select -> (v)
    v > 1
  << "select [v]"

-> t_hash(h)
  k = 5
  v = 6
  h.each -> (k, v)
    q = k
  << "hash [k] [v]"

# Two blocks naming their parameter alike each see their own element type.
-> tag(x) (f64) i64 : 1
-> tag(x) (u8) i64 : 2

-> t_tags(xs, ys) (f64[] u8[])
  total = 0
  xs.each -> (v)
    total += tag(v)
  ys.each -> (v)
    total += tag(v) * 100
  << "tags [total]"

-> t_param(v, xs) (i64 u8[])
  xs.each -> (v)
    q = v
  << "param [v]"

-> t_bound(n)
  total = 0
  (0..n).each -> (n)
    total += n
  << "bound [n] [total]"

-> t_zip(xs, ys) (u8[] u8[])
  x = 5
  y = 6
  total = 0
  xs.zip(ys).each -> (x, y)
    total += x * y
  << "zip [x] [y] [total]"

b = u8[2]
b[0] = 7
b[1] = 9
t_each([1, 2])
t_any([1, 2])
t_find([1, 2])
t_range()
t_range_var(3)
t_times()
t_size([1, 2])
t_map(b)
t_ewi(b)
t_each_index(b)
t_reduce(b)
t_select([1, 2])
t_hash({"a": 1})
w = f64[2]
w[0] = ~1.5
w[1] = ~2.5
t_tags(w, b)
t_param(5, b)
t_bound(4)
t_zip(b, b)

# Top-level variables are also visible to functions.
v = "outer"
i = 40
-> read_top
  << "seen [v] [i]"
b.each -> (v)
  q = v
(0..3).each -> (i)
  q = i
<< "top [v] [i]"
read_top()

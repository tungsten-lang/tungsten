# spec: compiled
+ EqualityToken
  ro :key
  -> new(@key)
    nil
  -> ==(other)
    other.is_a?(EqualityToken) && @key == other.key

+ EqualityIdentity
  -> new
    nil

-> check_equality(a, b, want)
  raise "wrong equality" if (a == b) != want
  raise "wrong inequality" if (a != b) == want

a = EqualityIdentity.new
t = EqualityToken.new(9)
check_equality(a, a, true)
check_equality(a, EqualityIdentity.new, false)
check_equality(t, EqualityToken.new(9), true)
check_equality(t, EqualityToken.new(10), false)
check_equality([t], [EqualityToken.new(9)], true)
[nil, false, true, "word", :name, 1, [], {}, a].each ->(v)
  check_equality(t, v, false)
  check_equality(v, t, false)
<< "PASS instance equality"
x = {}
y = {}
x[:back] = [x, 1]
y[:back] = [y, 1]
check_equality(x, y, true)
y[:back][1] = 2
check_equality(x, y, false)
<< "PASS cyclic container equality"

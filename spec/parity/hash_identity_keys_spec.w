# Arrays, hashes and objects are keyed by identity (doc/specification 4.2.2).
# Compiled code compared them with == whenever two probes met in the table,
# so equal keys merged or not depending on their addresses.
# The Ruby engine still keys arrays and hashes by content.
+ Point
  -> new(@x)
  ro :x
  -> ==(other)
    other.x == @x
  -> hash
    @x

-> fresh_hash
  {a: 1}

-> sizes(make)
  seen = {}
  k = 0
  while k < 100
    table = {}
    5.times -> (j)
      table[make.call(j)] = j
    seen[table.size] = true
    k += 1
  seen.keys

<< sizes(-> (j) [1, 2])
<< sizes(-> (j) fresh_hash)
<< sizes(-> (j) Point.new(1))

# The same object is the same key, and keeps its entry when it changes.
key = [1]
table = {key => "first"}
key.push(2)
<< table[key]
<< table[[1, 2]] == nil

# Numbers and strings are keyed by value.
numbers = {1 << 70 => "big", 1/2 => "half", "ab" + "c" => "text"}
<< numbers[1 << 70]
<< numbers[2/4]
<< numbers["abc"]

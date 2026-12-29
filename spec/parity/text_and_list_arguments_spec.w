# Text and list methods with arguments of another kind, with none, and without
# the block they call.
-> tr(f)
  begin
    << f.call(1)
  rescue e
    << "ERR [e]"
s = "ab1b"
sy = :abc
h = "hello"
a = [1, 2]
tr(-> (q) s.index("b", 2))
tr(-> (q) s.index("b", "x"))
tr(-> (q) s.index("b", nil))
tr(-> (q) s.index("b", ~1.5))
tr(-> (q) s.index("b", -1))
tr(-> (q) s.index("b", 99))
tr(-> (q) s.rindex("b", "x"))
tr(-> (q) "a".ljust(6, "é"))
tr(-> (q) "a".rjust(6, "éb"))
tr(-> (q) "a".center(6, "éb"))
tr(-> (q) "é".ljust(4, "x"))
tr(-> (q) "é".rjust(4, "x"))
tr(-> (q) "é".center(4, "x"))
tr(-> (q) "a".ljust(4, ""))
tr(-> (q) "abcdef".ljust(4, "é"))
tr(-> (q) sy.match?(/b/))
tr(-> (q) sy.match?("b"))
tr(-> (q) sy =~ /b/)
tr(-> (q) h.slice(1..2))
tr(-> (q) h.slice(1...3))
tr(-> (q) h.slice(1, 2))
tr(-> (q) h[1..2])
tr(-> (q) a.map_with_index)
tr(-> (q) a.each_with_index)
tr(-> (q) a.map)
tr(-> (q) h.gsub("l", -> (m) m.upcase))
tr(-> (q) h.gsub(/l/, -> (m) m.upcase))
tr(-> (q) h.sub(/l/, -> (m) m.upcase))
tr(-> (q) h.gsub("l", 5))
tr(-> (q) h.gsub("l", nil))
tr(-> (q) h.gsub("l", "L"))
out = []
h.each_byte -> (b)
  break if b == 108
  out.push(b)
<< out
out2 = []
h.each_character -> (c)
  break if c == "l"
  out2.push(c)
<< out2
+ Q
  -> new(@a)
  -> go1(&block)
    block(1)
  -> go2(&block)
    block(1, 2)
  -> go3(&b)
    b(3)
  -> go4(&b)
    b.call(3)
  -> go5
    yield 5
  -> size
    @a.size
-> f1(&block)
  block(1, 2)
q = Q.new([1])
table = {a: 1}
r = (1..3)
t = "ab"
tr(-> (x) q.go1)
tr(-> (x) q.go2)
tr(-> (x) q.go3)
tr(-> (x) q.go4)
tr(-> (x) q.go5)
tr(-> (x) f1())
tr(-> (x) a.map_with_index)
tr(-> (x) a.each_with_index)
tr(-> (x) a.map)
tr(-> (x) a.select)
tr(-> (x) a.reject)
tr(-> (x) a.each)
tr(-> (x) a.find)
tr(-> (x) a.all?)
tr(-> (x) a.any?)
tr(-> (x) a.none?)
tr(-> (x) a.count)
tr(-> (x) a.flat_map)
tr(-> (x) a.group_by)
tr(-> (x) a.partition)
tr(-> (x) a.sort_by)
tr(-> (x) a.min_by)
tr(-> (x) a.filter_map)
tr(-> (x) a.each_slice(2))
tr(-> (x) a.each_cons(2))
tr(-> (x) a.take_while)
tr(-> (x) table.map)
tr(-> (x) table.select)
tr(-> (x) table.each_pair)
tr(-> (x) table.any?)
tr(-> (x) r.each)
tr(-> (x) r.map)
tr(-> (x) r.each_with_index)
tr(-> (x) r.select)
tr(-> (x) a.find_index(2))
tr(-> (x) a.index(2))
tr(-> (x) a.slice(0, 1))
tr(-> (x) t.slice(0..0))
tr(-> (x) t.slice(5..6))
tr(-> (x) t.slice(1))

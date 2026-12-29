# `"[x]"` leaves the text alone that `to_s` of an object answers: the object
# may keep it, as an error keeps its message.
+ Named
  -> new(@name)
  -> to_s
    @name
-> fill(n)
  list = []
  i = 0
  while i < n
    list.push("filler text number [i] for the memory")
    i += 1
  nil
-> show(x)
  << "1 [x]"
  fill(300)
  << "2 [x]"
  fill(300)
  << "3 " + "[x]"
  fill(300)
  << "[x] 4 [x]"
show(Named.new("a name built at run time, number [3 * 7], and long"))
kept = nil
begin
  5.nothing_here
rescue e
  kept = e
show(kept)
<< "5 " + kept.to_s
begin
  raise "own text [3 * 7] which is long enough for the heap"
rescue e2
  show(e2)
show([1.5, "two", 10 ** 30])
show({"key" => "a value that is long enough for the heap"})
show(~2.5)
show(12.25)
show(10 ** 40)

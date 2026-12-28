# spec: compiled -- the interpreter's own garbage would hide the growth
#
# Heap addresses on ARM64 Linux have bit 47 set, which is more than an inline
# integer holds. A runtime function that keeps one in an untyped variable turns
# it into a big integer that nobody frees, so the process grows by some eighty
# bytes a call. A boxed value, such as the text of an error, does the same on
# every system. Linux only: the resident size comes from /proc.

-> resident_kb
  line = read_file("/proc/self/status").split("\n").find -> (l) l.starts_with?("VmRSS:")
  words = line.split(" ")
  words[words.size - 2].to_i

-> compare_strings(a, b, n)
  same = 0
  i = 0
  while i < n
    same += 1 if a == b
    i += 1
  same

-> append_strings(piece, n)
  size = 0
  round = 0
  while round < n / 1000
    buf = StringBuffer(16)
    i = 0
    while i < 1000
      buf << piece
      i += 1
    size += buf.size
    round += 1
  size

-> look_up_methods(things, n)
  hits = 0
  i = 0
  while i < n
    hits += 1 if things[i % 2].include?("needle")
    i += 1
  hits

-> raise_errors(n)
  caught = 0
  i = 0
  while i < n
    begin
      raise "an error"
    rescue e
      caught += 1
    i += 1
  caught

-> check(label, expected)
  before = resident_kb
  got = yield
  grown = resident_kb - before
  if got != expected
    << "FAIL [label]: got [got], want [expected]"
    exit(1)
  if before == 0 || grown > 12_000
    << "FAIL [label]: the process grew by [grown] KB"
    exit(1)

if file?("/proc/self/status")
  n = 300_000
  left = "a string on the heap, " + 7.to_s
  right = "a string on the heap, " + 7.to_s
  compare_strings(left, right, 1000)
  append_strings("longer than an inline one", 1000)
  things = ["hay needle hay", ["needle"]]
  look_up_methods(things, 1000)
  raise_errors(1000)
  check("comparing strings", n) -> compare_strings(left, right, n)
  check("appending to a buffer", n * 25) -> append_strings("longer than an inline one", n)
  check("looking up methods", n) -> look_up_methods(things, n)
  check("raising errors", n) -> raise_errors(n)

<< "PASS the runtime leaves no big integers behind"

# `a[from..to]` on a typed array is a view of the same element type. Compiled
# code took it for one element, or left the array on the stack where no view can
# reach it. The interpreter answered a plain Array that shared nothing.

-> check(name, got, want)
  if got == want
    << "PASS " + name
  else
    << "FAIL " + name + ": got " + got.to_s + ", want " + want.to_s

-> returned_bytes(n)
  a = u8[4]
  a[1] = n
  a[2] = n + 1
  v = a[1..2]
  v

-> returned_words(n)
  a = i64[4]
  a[1] = n
  a[2] = n + 1
  a[1...3]

-> returned_tail(n)
  a = i32[100]
  a[98] = n
  a[-3..-1]

-> cut(a)
  a[0...2]

# Reuses the memory of any array that was freed too early.
-> churn
  t = 0
  i = 0
  while i < 100000
    x = u8[4]
    x[0] = i % 7
    y = i64[4]
    y[1] = i
    t += x[0] + y[1]
    i += 1
  t

-> written(data)
  path = "/tmp/tungsten-range-view-[clock_ms()].bin"
  fp = ccall("__w_file_handle_open", path, "wb")
  n = ccall("__w_file_handle_write", fp, data)
  z = ccall("__w_file_handle_close", fp)
  File.delete(path)
  n

bytes = returned_bytes(10)
words = returned_words(20)
tail = returned_tail(30)
check("churn", churn(), 5000249995)
check("bytes", [bytes[0], bytes[1], bytes.size].to_s, "\[10, 11, 2\]")
check("words", [words[0], words[1], words.size].to_s, "\[20, 21, 2\]")
check("tail", [tail[1], tail.size].to_s, "\[30, 3\]")

b = u8[4]
v = b[0...2]
v[1] = 7
check("a view shares its array", b[1], 7)
check("size of a view", v.size, 2)
check("size of an argument's view", cut(b).size, 2)
check("a view of bytes is bytes", written(b[0..2]), 3)

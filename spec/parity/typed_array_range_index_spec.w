# Range subscripts return arrays. A scalar subscript still reads one element.
-> check(got, want)
  raise "got [got], expected [want]" if got != want

x = f32[3]
x[1] = ~1.25
x[2] = ~2.5
tail = x[1..2]
check(tail.size(), 2)
check(tail[0], ~1.25)
check(tail[1], ~2.5)
check(x[1], ~1.25)
check(tail.sum(), ~3.75)
check(x[1..2][0..1][1], ~2.5)
check(x[1...2].size(), 1)
check(x[1..][0], ~1.25)
check(x[-2..-1][1], ~2.5)
check(tail[0...0].size(), 0)

# A slice of a short local array must remain valid after the function returns.
-> local_slice()
  a = f32[4]
  a[1] = ~3.5
  a[2] = ~4.25
  a[1..2]

part = local_slice()
check(part.size(), 2)
check(part[0], ~3.5)
check(part[1], ~4.25)

words = i32[3]
words[1] = -7
middle = words[1...2]
check(middle.size(), 1)
check(middle[0], -7)
<< "PASS typed array range indexing"

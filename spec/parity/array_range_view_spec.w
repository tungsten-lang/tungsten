# Range subscripts share storage in both directions, including nested views.
-> check(got, want)
  raise "got [got], expected [want]" if got != want

x = f32[4]
x[1] = ~1.25
x[2] = ~2.5
tail = x[1..2]
tail[0] = ~3.75
check(x[1], ~3.75)
x[2] = ~5.5
check(tail[1], ~5.5)
check(x[0], ~0.0)
check(x[3], ~0.0)

a = [10, 20, 30, 40, 50]
middle = a[1...4]
middle[0] = 21
check(a[1], 21)
a[3] = 41
check(middle[2], 41)

# The child's open end stops at the end of middle, not at the end of a.
child = middle[1..]
sibling = a[-3..-1]
check(child.size(), 2)
child[0] = 31
check(a[2], 31)
check(middle[1], 31)
check(sibling[0], 31)
a[3] = 42
check(child[1], 42)
sibling[1] = 43
check(child[1], 43)
check(a[3], 43)
check(a[4], 50)

# An explicit copy stays independent.
separate = middle.copy(0, 2)
separate[0] = 99
check(a[1], 21)

# Growing a view detaches it. Its existing child still refers to a.
middle.push(60)
middle[1] = 32
check(a[2], 31)
a[2] = 33
check(child[0], 33)
check(middle[1], 32)
<< "PASS shared array range views"

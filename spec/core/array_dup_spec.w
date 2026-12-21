# A duplicate has independent slots but preserves the element references.
-> verify_dup(n)
  a = Array.new(n, nil)
  a[0] = [1]
  a[n - 1] = 17
  b = a.dup()
  c = b.dup()
  b[0][0] = 2
  raise "deep copy" if a[0][0] != 2 || c[0][0] != 2
  a[1] = 19
  b[0] = 5
  c[-1] = 27
  raise "original changed" if a[0][0] != 2 || a[n - 1] != 17
  raise "sibling changed" if b[1] != nil || b[n - 1] != 17 || c[1] != nil
  raise "lost write" if a[1] != 19 || b[0] != 5 || c[n - 1] != 27
  d = a.dup()
  d.fill(7)
  raise "fill" if d[1] != 7 || a[1] != 19
  e = a.dup()
  e.shift()
  e.pop()
  e[0] = 29
  raise "shift" if e.size != n - 2 || e[0] != 29 || a[1] != 19
  f = a.dup()
  f.shift()
  f.unshift(31)
  f.push(9)
  raise "growth" if f.size != n + 1 || f[0] != 31 || f[n] != 9 || a.size != n || a[0][0] != 2
  g = a.dup()
  g.clear()
  g.push(13)
  raise "clear" if g.size != 1 || g[0] != 13 || a[0][0] != 2

verify_dup(3)
verify_dup(255)
verify_dup(256)
verify_dup(4096)
empty = []
other = empty.dup()
other.push(1)
raise "empty dup" if empty.size != 0 || other.size != 1
<< "PASS array dup"

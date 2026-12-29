# Re-entering an allocation site must preserve views of its previous buffer.
-> typed(start)
  a = i64[0] ## reuse
  i = 0
  while i < 65
    a.push(start + i)
    i += 1
  a

-> boxed(start)
  a = [] ## reuse
  a.push(start)
  a.push(start + 1)
  a.push(start + 2)
  a

first = typed(10)
left = first[0...64]
right = first[1..]
second = typed(20)
raise "typed buffer reused with live views" if left[1] != 11 || right[0] != 11
left[1] = 77
raise "typed views lost their backing" if right[0] != 77 || second[1] != 21

values = boxed(30)
window = values[0..2]
child = window[1..]
other = boxed(40)
raise "boxed buffer reused with live views" if child[0] != 31 || other[1] != 41
other[1] = 88
raise "new buffer still aliases the old view" if window[1] != 31
<< "PASS array reuse with live views"

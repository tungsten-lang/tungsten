# `a || b` and `a && b` are the operand that decided, not true or false.
-> id(x)
  x
-> tail(q)
  q || 7
-> given(q)
  return q && q + 1
h = {t: 4}
a = nil
x = a || 5
<< x
<< (a || 5)
<< id(3 || 5)
<< id(4 && 6)
<< id(h[:f] || h[:t])
<< id(3 && nil) == nil
<< id(nil || false) == false
<< tail(nil)
<< tail(2)
<< given(2)
<< given(nil) == nil
a ||= 9
a ||= 10
<< a
<< (nil || nil || 12)
<< (1 && 2 && 13)
<< (nil && 2 || 14)
if (a || false) && !(nil || false)
  << "yes"
i = 0
while i < 3 && (h[:f] || true)
  i += 1
<< i

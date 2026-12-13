# spec: compiled -- a promoted alias must survive the slot's overwrite
# Every two iterations double b. The first step of each pair copies b into a.
# A read-only use of the old b after the overwrite must see the original
# integer even if arithmetic can reuse released BigInt storage.
a = 0
b = 1
n = 100
while n > 0
  old = b
  b = a + b * 1
  a = old - a
  text = old.to_s()
  n -= 1
if text != "562949953421312" || a.to_s() != "0" || b.to_s() != "1125899906842624"
  raise "an overwritten integer was released before its last read"
<< "PASS read a promoted copy after overwrite"

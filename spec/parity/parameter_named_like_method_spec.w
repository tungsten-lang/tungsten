# `half/2` names the method `half` with two arguments, but only where `half`
# is no variable. Compiled code took a parameter `half` divided by 2 for it.
-> half(a, b)
  a + b
-> root(n)
  n + 1
-> divide(half)
  half / 2
-> typed(root) (i64) i64
  root / 2
-> both(root)
  root = root * 3 if root > 100
  root / 2
<< divide(8)
<< typed(9)
<< both(8)
<< both(200)
[10, 20].each -> (half)
  << half / 2
<< [30, 40].map(-> (root) root / 10)
<< half(1, 2)
<< root(1)
<< 97.prime?

use ../lib/satori

# Collisions within each operand and across the union must preserve
# every distinct assumption. Compare to the simple structural scan.
a = mk_var("Aa", ty_bool)
b = mk_var("BB", ty_bool)
if a.h != b.h || tm_eq(a, b)
  raise "invalid hypothesis collision fixture"
terms = []
i = 0
while i < 96
  terms.push(mk_var("p" + i.to_s, ty_bool))
  i += 1
[15, 16, 17, 48, 96].each -> (n)
  left = arr_sub(terms, 0, 47) + [a]
  right = [b, a, b] + arr_sub(terms, 0, n - 3)
  original = left.dup
  expected = left.dup
  right.each -> (t)
    if !hyps_has?(expected, t)
      expected.push(t)
  merged = hyps_union(left, right)
  if merged != expected || original != left
    raise "hypothesis union changed membership, order or the left operand"

# Discharging one colliding hypothesis from a large conjunction must
# leave the other in the resulting theorem.
k = KKernel.new
lhs = k.assume(a)
rhs = k.assume(b)
terms.each_with_index -> (term, i)
  if i < 48
    lhs = k.conj(lhs, k.assume(term))
  else
    rhs = k.conj(rhs, k.assume(term))
proof = k.disch(a, k.conj(lhs, rhs))
if proof.hyps.size != 97 || hyps_has?(proof.hyps, a) || !hyps_has?(proof.hyps, b)
  raise "discharge dropped a colliding hypothesis"
<< "Hypothesis union checks passed"

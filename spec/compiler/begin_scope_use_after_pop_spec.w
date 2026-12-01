# spec: compiled
# A fresh value assigned inside `begin` and read after the begin/rescue. The
# begin body is a scope; when the rescue arm leaves (returns or raises) the
# value reaches its later use with no phi, and the ownership pass released it
# at the scope's pop while it was still in use (closed-world lowering knows
# `pair` returns a fresh Array): TLS 1.2 reads in Blade (TlsConn#read) got
# freed records. A value read after its scope's pop now escapes instead.
#
# Run: `bin/tungsten -o /tmp/bsu spec/compiler/begin_scope_use_after_pop_spec.w && /tmp/bsu`

-> check(name, got, want)
  if got == want
    << "PASS " + name
  else
    << "FAIL " + name + " got " + got.to_s() + " want " + want.to_s()
    exit 1

-> pair(i)
  [i, [i * 3, i * 5, i * 7]]

-> churn(n)
  t = 0
  k = 0
  while k < n
    a = [k, k + 1, k + 2]
    t += a[1]
    k += 1
  t

-> read_one(i)
  begin
    r = pair(i)
  rescue e
    return -1
  churn(50)
  return -2 if r[0] != i
  r[1][0] + r[1][1] + r[1][2]

total = 0
i = 0
while i < 2000
  total += read_one(i)
  i += 1
check("begin value used after the rescue", total, 15 * (1999 * 2000 / 2))

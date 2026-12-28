# A variable may hold values of different types at different calls. The compiler
# gives an unannotated parameter the type every call passes, and used to take
# the last type assigned to a variable for all of them: an i32[] was read as
# the f64[] the variable held later.

-> check(name, got, want)
  if got == want
    << "PASS [name]"
  else
    << "FAIL [name]: got [got], want [want]"

# One reader for each case: a second caller would hide a wrong type.
-> read1(a)
  a[1].to_s
-> read2(a)
  a[1].to_s
-> read3(a)
  a[1].to_s
-> read4(a)
  a[1].to_s
-> read5(a)
  a[1].to_s
-> read6(a)
  a[1].to_s
-> read7(a)
  a[1].to_s
-> read8(a)
  a[1].to_s
-> read9(a)
  a[1].to_s
-> read10(a)
  a[1].to_s
-> read11(a)
  a[1].to_s

-> small
  s = i32[4]
  s[1] = 7
  s
-> wide
  w = f64[4]
  w[1] = ~2.5
  w
-> mixed(n)
  n == 0 ? [1, "two"] : nil

a = i32[4]
a[1] = 7
check("top level, before", read1(a), "7")
a = f64[4]
a[1] = ~2.5
check("top level, after", read1(a), "2.5")

b = f64[4]
b[1] = ~2.5
check("a value of unknown type later, before", read2(b), "2.5")
b = mixed(0)
check("a value of unknown type later, after", read2(b), "two")

-> in_function
  c = i32[4]
  c[1] = 7
  first = read3(c)
  c = f64[4]
  c[1] = ~2.5
  first + " " + read3(c)
check("in a function", in_function(), "7 2.5")

-> parameter(c)
  first = read4(c)
  c = f64[4]
  c[1] = ~2.5
  first + " " + read4(c)
check("a parameter assigned later", parameter(small()), "7 2.5")

d = f64[4]
d[1] = ~2.5
seen = []
2.times ->
  seen.push(read5(d))
  d = i32[4]
  d[1] = 7
check("assigned in a block", seen.join(" "), "2.5 7")

e = f64[4]
e[1] = ~2.5
seen = [read6(e)]
[small()].each -> (e)
  seen.push(read6(e))
check("a block parameter of the same name", seen.join(" "), "2.5 7")

-> block_parameter(list)
  f = f64[4]
  f[1] = ~2.5
  out = [read7(f)]
  list.each -> (f)
    out.push(read7(f))
  out.join(" ")
check("the same in a function", block_parameter([small()]), "2.5 7")

g = f64[4]
h = i32[4]
g[1] = ~2.5
h[1] = 7
seen = [read8(g)]
g, h = h, g
seen.push(read8(g))
check("swapped", seen.join(" "), "2.5 7")

-> rescued
  k = f64[4]
  k[1] = ~2.5
  begin
    k = i32[4]
    k[1] = 7
    raise "stop"
  rescue err
    return read9(k)
  "not raised"
check("assigned before a rescue", rescued(), "7")

m = f64[4]
m[1] = ~2.5
seen = []
n = 0
while n < 2
  seen.push(read10(m))
  if n == 0
    m = i32[4]
    m[1] = 7
  n += 1
check("assigned in a loop, after the call", seen.join(" "), "2.5 7")

# Always one type: this one may be read as an f64[].
p = f64[4]
p[1] = ~2.5
seen = [read11(p)]
p = f64[8]
p[1] = ~3.5
seen.push(read11(p))
seen.push(read11(wide()))
check("two arrays of one type", seen.join(" "), "2.5 3.5 2.5")

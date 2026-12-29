# A class's own `<`, `<=`, `>` and `>=` answer the operators, whatever they
# return; without them its `<=>` does. Compiled code never called them, and the
# interpreter asked for `<=>`.
+ Version
  ro :n
  -> new(@n)
  -> <(o)
    @n < o.n
  -> >(o)
    "newer" if @n > o.n
  -> <=(o)
    @n <= o.n
+ Weight
  ro :n
  -> new(@n)
  -> <=>(o)
    @n <=> o.n
+ Mark < Version
+ Plain
a = Version.new(1)
b = Version.new(2)
<< [a < b, b < a, a <= a, b <= a].to_s
<< b > a
<< (a > b) == nil
<< a >= b
if a < b
  << "less"
<< "not" unless b < a
<< b > a ? "yes" : "no"
<< a > b ? "yes" : "no"
<< [Mark.new(1) < b, Mark.new(3) < b].to_s
x = Weight.new(1)
y = Weight.new(2)
<< [x < y, x > y, x <= y, x >= y].to_s
p = Plain.new
<< [p < p, p > 5, 5 > p].to_s

# The operator may keep what it is given.
+ Keeper
  ro :seen
  -> <(o)
    @seen = o
    true
  -> ==(o)
    @seen = o
    true
-> ask(k, i)
  k < Weight.new([i, i + 1])
-> same(k, i)
  k == Weight.new([i, i + 2])
k = Keeper.new
sum = 0
200.times -> (i)
  ask(k, i)
  junk = [i] * 20
  sum += k.seen.n[1]
  same(k, i)
  junk = [i] * 20
  sum += k.seen.n[1]
<< sum

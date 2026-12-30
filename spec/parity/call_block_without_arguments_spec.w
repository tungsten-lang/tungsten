# `b()` on a parameter answered the block itself in compiled code: the call was
# taken for a plain read of the variable. `b.call` and `b(1)` were right.
+ Keeper
  -> new(&b)
    @b = b
  -> run(&b)
    b()
  -> twice(&b)
    b() + b()
  -> later
    kept = @b
    kept()
  -> .make(&b)
    b()

-> read(b)
  b()
-> pass(&b)
  read(b)
-> stops(&b)
  b()
  "after"

n = 4
k = Keeper.new() -> n * 2
<< k.run() -> n
<< k.twice() -> n + 1
<< k.later()
<< Keeper.make() -> "m[n]"
<< pass() -> n - 1
<< stops() -> n = 9
<< n
<< read(-> () "lambda")

# Assigned in a branch or a loop, a variable may hold any block.
f = nil
if n > 3
  f = -> () n + 1
<< f()
sum = 0
i = 0
while i < 3
  g = -> () i * 10
  sum += g()
  i += 1
<< sum
squares = []
3.times -> (q)
  squares.push(pass() -> q * q)
<< squares.to_s

# A constructor takes a block, `super` passes one on and works in class methods,
# and an inherited method that does not exist is an error. The interpreter dropped
# the constructor's block; compiled code did nothing for such a `super`.
+ Base
  ro :log
  -> new(&b)
    @log = [b(2)]
  -> one(k, &b)
    b(k)
  -> plain(&b)
    yield 7
  -> add(x, y = 5)
    x + y
  -> .make(n)
    "made [n]"
+ Derived < Base
  -> new(&b)
    super(&b)
  -> one(k, &b)
    super(k + 1, &b)
  -> plain(&b)
    super(&b)
  -> add(x)
    [super(x), super(x, 9)]
  -> .make(n)
    super(n) + "!"
  -> missing(x)
    super(x)
d = Derived.new() -> (x)
  x * 10
<< d.log
<< d.one(5) -> (x)
  "one [x]"
<< d.plain() -> (x)
  "plain [x]"
<< d.add(1)
<< Derived.make(3)
begin
  d.missing(1)
rescue e
  << e

# A class without a constructor is built from no arguments.
+ Bare
+ Named < Bare
  -> new(@name)
    super()
  ro :name
<< Named.new("n").name
+ Lone
  -> go
    super()
begin
  Lone.new.go
rescue e
  << e
# A superclass can follow the class.
+ Early < Late
  -> g
    f + 1
+ Late
  -> f
    1
<< Early.new.g
# `new` in a class method makes an object of the class.
+ Made
  ro :n
  -> new(@n)
  -> .of(x)
    new(x + 1)
<< Made.of(1).n

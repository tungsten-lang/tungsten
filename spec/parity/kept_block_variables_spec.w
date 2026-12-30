# A block that the called method keeps goes on seeing its own variables after the
# call has ended, and after the method it was written in has returned. Compiled
# code left them on the stack of a call that was over.
+ Button
  -> new
    @handlers = []
  -> on(&b)
    @handlers.push(b)
    self
  -> press(n)
    @handlers.map -> (h)
      h(n)

+ Relay
  -> new(@button)
  -> listen(&b)
    @button.on(&b)

-> counter(button, start)
  total = start
  button.on() -> (n)
    total += n
    total
  nil

-> scribble(a, b, c, d)
  x = a * 3 + b
  y = b * 5 + c
  z = c * 7 + d
  [x, y, z].sum

b1 = Button.new
counter(b1, 10)
counter(b1, 1000)
<< scribble(9, 8, 7, 6)
<< b1.press(1)
<< scribble(1, 2, 3, 4)
<< b1.press(1)

-> relayed(button)
  seen = []
  Relay.new(button).listen() -> (n)
    seen.push(n)
    seen.size()
  seen
b2 = Button.new
log = relayed(b2)
<< scribble(9, 8, 7, 6)
b2.press("a")
b2.press("b")
<< log

# The same through a lambda in a local variable and through an array.
-> adders
  list = []
  3.times -> (i)
    base = i * 100
    add = -> (n)
      base += n
      base
    list.push(add)
  list
fs = adders()
<< scribble(9, 8, 7, 6)
<< fs.map(-> (f) f.call(5))
<< fs.map(-> (f) f.call(5))

# A kept block has nothing left to return from or to break out of.
-> leaves(button)
  button.on() -> (n)
    return n
  nil
b3 = Button.new
leaves(b3)
begin
  b3.press(1)
rescue e
  << e

# A block whose last expression is a `begin` gives the value of its body, or of
# its `rescue`. Compiled code gave nil.
xs = [1, 2, 3]
log = []
r = xs.map -> (x)
  begin
    x * 2
  ensure
    log.push(x)
<< r
<< log
r = xs.map -> (x)
  begin
    raise "no" if x == 2
    x
  rescue e
    "[x] [e]"
<< r
f = -> (x)
  begin
    if x > 0
      x
    else
      raise "small"
  rescue e
    e.to_s
<< f.call(1)
<< f.call(0)
<< xs.find -> (x)
  begin
    x > 1
  ensure
    log.push(x)

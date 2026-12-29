# A `return` or `break` that leaves a block runs the `ensure` bodies of every
# method in between. Compiled code skipped them all, so that a file or a lock
# taken around the block stayed open.
-> opened(log, &b)
  log.push("open")
  begin
    b(1)
    b(2)
    b(3)
  ensure
    log.push("close")
  :done
-> inner(log, &b)
  begin
    opened(log) -> (x)
      begin
        b(x)
      ensure
        log.push("in[x]")
  rescue e
    log.push("wrong rescue")
  ensure
    log.push("inner")
  :inner
-> first(log)
  inner(log) -> (x)
    return "got [x]" if x == 2
  "none"
log = []
<< [first(log), log]
log = []
r = inner(log) -> (x)
  break if x == 2
<< [r, log]
log = []
r = inner(log) -> (x)
  log.push(x)
<< [r, log]
-> nested(log)
  begin
    opened(log) -> (x)
      begin
        opened(log) -> (y)
          return [x, y] if y == 2
      ensure
        log.push("mid")
  ensure
    log.push("outer")
log = []
<< [nested(log), log]
# an ensure that raises replaces the exit
-> bad(log, &b)
  begin
    b(1)
  ensure
    log.push("raising")
    raise "from ensure"
-> replaced(log)
  begin
    bad(log) -> (x)
      return "never"
  rescue e
    log.push("caught [e]")
  "after"
log = []
<< [replaced(log), log]
# an ensure with its own loop and rescue
-> busy(log, &b)
  begin
    b(1)
  ensure
    begin
      raise "inside"
    rescue e
      log.push(e.to_s)
    [1, 2].each -> (q)
      log.push(q)
      break if q == 1
-> leaves(log)
  busy(log) -> (x)
    return "left"
  "after"
log = []
<< [leaves(log), log]
# a later error after a caught exit is an ordinary error
log = []
r = opened(log) -> (x)
  break
begin
  raise "plain"
rescue e
  log.push(e.to_s)
<< [r, log]
z = (1..5).each -> (v)
  v
<< z == nil
<< z
rg = (1..3)
z = rg.each -> (v)
  v
<< z == nil
<< z
z = [1, 2].each -> (v)
  v
<< z
f = -> (x)
  break if x == 2
  :kept
<< [1, 2, 3].map(f)
h = -> (x)
  next if x == 2
  :kept
<< [1, 2, 3].map(h)

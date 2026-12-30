# spec: compiled -- tests the native collector's roots
# An object, a hash and a closure that only local variables refer to when the
# collector is switched on. It has to learn about them then, or everything that
# is stored in them later is collected. On Linux it did not.
+ Holder
  rw :items
  -> new
    @items = nil

-> text(kind, i)
  kind + " text that is long enough for the heap, not for the slab, number " + i.to_s + "y" * 80

-> churn(n)
  n.times -> (i)
    other = [text("other", i), i]
  nil

# Overwrites what earlier calls left behind on the stack.
-> wipe(n)
  if n == 0
    return 0
  1 + wipe(n - 1)

-> fill(holder, table, cell)
  holder.items = (1..200).map -> (i) text("object", i)
  table[:later] = (1..200).map -> (i) text("hash", i)
  cell.call((1..200).map -> (i) text("closure", i))
  nil

-> work
  holder = Holder.new
  table = {first: 1}
  kept = nil
  cell = -> (v)
    kept = v if v != nil
    kept
  GC.enable
  fill(holder, table, cell)
  wipe(200)
  3.times -> (round)
    churn(4000)
    GC.major
    GC.wait_sweep
  churn(20000)
  lost = 0
  200.times -> (i)
    lost += 1 if holder.items[i] != text("object", i + 1)
    lost += 1 if table[:later][i] != text("hash", i + 1)
    lost += 1 if cell.call(nil)[i] != text("closure", i + 1)
  raise "FAIL " + lost.to_s + " of 600 values lost" if lost != 0
  << "PASS values held by adopted objects"
# The same for a variable that a closure captures, assigned here or by the
# closure: it lives in a cell that was made before the collector was on.
-> captured(direct)
  GC.enable
  kept = nil
  cell = -> (v)
    kept = v if v != nil
    kept
  if direct
    kept = (1..200).map -> (i) text("captured", i)
  else
    cell.call((1..200).map -> (i) text("captured", i))
  churn(4000)
  GC.major
  GC.wait_sweep
  churn(20000)
  lost = 0
  200.times -> (i)
    lost += 1 if cell.call(nil)[i] != text("captured", i + 1)
  raise "FAIL " + lost.to_s + " of 200 captured values lost" if lost != 0
  << "PASS values held by captured variables"
if argv().size > 0
  captured(argv()[0] == "direct")
else
  work
  # Only the first GC.enable of a program looks for older values.
  ["direct", "call"].each -> (how)
    << capture("'" + System.executable_path + "' " + how).strip

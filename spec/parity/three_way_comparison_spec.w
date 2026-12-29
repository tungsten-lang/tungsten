# `a <=> b` is nil for values without an order between them, and 0 for equal
# values of any kind. Compiled code gave 0 for a number and anything that is no
# number.
vals = [5, ~1.5, 2.5, 12345678901234567890123, "x", :s, nil, true, [1], {a: 1}, 'c']
vals.each -> (a)
  row = vals.map -> (b)
    r = a <=> b
    r == nil ? "-" : r.to_s
  << row.join(" ")
nan = ~0.0 / ~0.0
<< (nan <=> ~1.0) == nil
<< (~1.0 <=> nan) == nil
<< (5 <=> ~5.0)
<< (5 <=> 5.0)

# Control flow: non-local return from a block inside a method.
#
# Cross-engine parity spec (scripts/parity.sh).

-> find_first_even(xs)
  xs.each ->(x)
    return x if x % 2 == 0
  -1
<< "nonlocal [find_first_even([1, 3, 4, 5])] [find_first_even([1, 3])]"

# A return from a block uses the same exit slot as explicit returns from
# the other arms of a tail case. Exercise both function and method lowering.
-> first_or_size(mode, values)
  case mode
  when "first"
    values.each ->(v)
      return v if v > 0
    return 0
  else
    return 17 if mode == "other"
    return values.size

+ BlockResult
  -> choose(mode, values)
    case mode
    when "first"
      values.each ->(v)
        return v if v > 0
      return 0
    else
      return 17 if mode == "other"
      return values.size

values = [5, 6, 7]
chooser = BlockResult.new()
["size", "other", "first"].each ->(mode)
  << [first_or_size(mode, values), chooser.choose(mode, values)]

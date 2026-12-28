# A method's own block, passed on by closures in different branches. The
# compiled method filled the block's slot only in the first branch, so a
# closure made in a later one called whatever the slot held and crashed.

+ Grid
  -> new(@dim)

  -> fill(f = nil, &)
    if f == nil
      if @dim == 1
        f = -> (x) &(x)
      elsif @dim == 2
        f = -> (x, y) &(x, y)
      else
        f = -> (x, y, z) &(x, y, z)
    if @dim == 1
      return f.call(1)
    if @dim == 2
      return f.call(1, 2)
    f.call(1, 2, 3)

  -> with_yield(items)
    if items.size == 1
      items.each -> (i)
        yield i
    else
      items.each -> (i)
        yield i * 10
    nil

<< Grid.new(1).fill -> (x) [x]
<< Grid.new(2).fill -> (x, y) [x, y]
<< Grid.new(3).fill -> (x, y, z) [x, y, z]
<< Grid.new(2).fill(-> (x, y) x + y)
Grid.new(1).with_yield([1]) -> (v)
  << v
Grid.new(1).with_yield([1, 2]) -> (v)
  << v

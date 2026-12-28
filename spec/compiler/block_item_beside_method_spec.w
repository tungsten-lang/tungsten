# In a block without parameters, a method of the class named next to `item` in
# a collection stays a call to that method.
#
# spec: compiled -- the interpreter and Ruby bind the block's first free name, so `width` is the element there

+ Grid
  ro :width

  -> new
    @width = 5

  -> cells
    out = []
    2.times -> out.push([width, item])
    out

cells = Grid.new.cells
if cells.size != 2 || cells[0] != [5, 0] || cells[1] != [5, 1]
  raise "cells: got " + cells.to_s
<< "ok"

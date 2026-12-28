# spec: compiled -- tests the native collector's roots
# The compiler's passes keep values in arenas outside the collected heap: WIRE
# instructions, facts and class layouts attached to AST nodes, and one empty
# array shared by all nodes without children. A program that uses the compiler as
# a library with the collector on must not lose them.
-> text(kind, i)
  "a value of kind " + kind + " that only an arena refers to, number " + i.to_s

-> fill(wires)
  ccall("w_ast_children", nil)
  200.times ->(i)
    # Kind 4 has the one field :ptr, and no room for others.
    wire = ccall("w_wire_packed_1", 4, text("wire", i))
    12.times ->(k) ccall("w_wire_field_store", wire, ("extra_field_" + k.to_s).to_sym, text("extra" + k.to_s, i))
    ccall("w_ast_analysis_set", 7000 + i, text("fact", i))
    ccall("w_ast_ivar_offsets_set", 7000 + i, text("layout", i))
    wires.push(wire)
  nil

# Fills from deep in the stack, so that no stale copy of a value's address stays
# in a frame that is still in use.
-> fill_deep(wires, n)
  if n == 0
    fill(wires)
    return 0
  1 + fill_deep(wires, n - 1)

-> churn
  6000.times ->(i)
    other = text("other", i)
    numbers = i64[4]
    numbers[0] = 0 - 1
  nil

-> check(name, condition)
  raise "FAIL " + name if !condition
  << "PASS " + name

GC.enable
wires = []
fill_deep(wires, 3000)
3.times ->(round)
  GC.major
  GC.wait_sweep
  churn()
kept = [0, 0, 0, 0]
200.times ->(i)
  kept[0] += 1 if ccall("w_wire_field_load", wires[i], :ptr) == text("wire", i)
  kept[1] += 1 if ccall("w_wire_field_load", wires[i], :extra_field_11) == text("extra11", i)
  kept[2] += 1 if ccall("w_ast_analysis_get", 7000 + i) == text("fact", i)
  kept[3] += 1 if ccall("w_ast_ivar_offsets_get", 7000 + i) == text("layout", i)
check("wire fields", kept[0] == 200)
check("wire fields past the instruction's own", kept[1] == 200)
check("node facts", kept[2] == 200)
check("class layouts", kept[3] == 200)
check("shared empty array", ccall("w_ast_children", nil).size == 0)

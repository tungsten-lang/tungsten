# spec: compiled -- the allocator operates on parsed LLVM SSA
use ../lib/cinder

# Deliberately no loop. Disjoint cold arms used to get a private spill
# each once inlining left more than 2,000 value IDs.
ir = <<~LLVM
  define i64 @arms(i64 %x, i1 %c, double %f) {
  entry:
    br i1 %c, label %left, label %right
  left:
    %a = add i64 %x, 3
    %u = fadd double %f, %f
    br label %left2
  left2:
    %aa = add i64 %a, %x
    %uu = fadd double %u, %f
    br label %join
  right:
    %b = sub i64 %x, 3
    %v = fsub double %f, %f
    br label %right2
  right2:
    %bb = sub i64 %b, %x
    %vv = fsub double %v, %f
    br label %join
  join:
    %p = phi i64 [ %aa, %left2 ], [ %bb, %right2 ]
    %q = phi i64 [ %a, %left2 ], [ %b, %right2 ]
    %r = phi double [ %uu, %left2 ], [ %vv, %right2 ]
    %sum = add i64 %p, %q
    %out = add i64 %sum, %x
    ret i64 %out
  }
LLVM
info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
while func.n_vals < 32001
  func.alloc_anon_val(LLTY_I64)
idx = func.val_map
ll_assign_stack_slots(func, true)
slots = func.val_slot
raise "cold integers" if slots[idx["a"]] != slots[idx["b"]]
raise "cold doubles" if slots[idx["u"]] != slots[idx["v"]]
raise "banks" if slots[idx["a"]] == slots[idx["u"]]
raise "through value" if slots[idx["a"]] == slots[idx["x"]]
raise "parallel phi inputs" if slots[idx["a"]] == slots[idx["aa"]]
raise "parallel destinations" if slots[idx["p"]] == slots[idx["q"]]
func.has_returns_twice = true
ll_assign_stack_slots(func, true)
raise "nonlocal exception" if func.val_slot[idx["a"]] == func.val_slot[idx["b"]]

# A late hot value gets first choice. The 33rd overlapping integer needs
# a private home, while a float can still use its own bank.
weights = Array.new(34, 1)
weights[32] = 32
types = Array.new(34, LLTY_I64)
types[33] = LLTY_F64
colors = ll_large_colors([[]], Array.new(34, true), Array.new(34, -1), types, Array.new(34, 0), Array.new(34, nil), weights)
raise "hot value priority" if colors[32] != 0
raise "full bank" if colors[30] != 31 || colors[31] != -1 || colors[33] != 32

# An earlier loop arm must not consume the last color ahead of a
# later nested loop core. Cold code still gets a private home here.
weights = Array.new(34, 32)
weights[32] = 1
weights[33] = 16384
colors = ll_large_colors([[]], Array.new(34, true), Array.new(34, -1), Array.new(34, LLTY_I64), Array.new(34, 0), Array.new(34, nil), weights)
raise "latch priority" if colors[33] != 0 || colors[31] != -1 || colors[32] != -1

# %before is first used after the call. It can borrow the same saved
# register as the value on the other arm. The return value is born
# after the clobber and still belongs in the scratch pool.
ir = <<~LLVM
  declare i64 @opaque(i64)
  define i64 @survivor(i64 %x, i1 %choose) {
  entry:
    br i1 %choose, label %left, label %right
  left:
    %before = add i64 %x, 17
    %answer = call i64 @opaque(i64 %x)
    %result = xor i64 %before, %answer
    ret i64 %result
  right:
    %other = sub i64 %x, 19
    br label %cont
  cont:
    %result2 = mul i64 %other, 3
    ret i64 %result2
  }
LLVM
info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
while func.n_vals <= 2000
  func.alloc_anon_val(LLTY_I64)
ll_assign_stack_slots(func, true)
idx = func.val_map
before = func.val_slot[idx["before"]]
answer = func.val_slot[idx["answer"]]
raise "missed disjoint home" if before != func.val_slot[idx["other"]]
raise "crossed call in scratch" if func.fast_slots[before] != nil
raise "call result pinned" if func.fast_slots[answer] == nil
fc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
fc.compute_layout()
raise "missing saved register" if fc.slot_reg_g[before] == nil || fc.slot_reg_g[before] < R_X19

# Both inputs are live around the same loop and read once on each
# trip. A spilled PHI input needs an extra edge transfer. Keep it ahead
# of the ordinary operand when the two would otherwise tie.
ir = <<~LLVM
  define i64 @edge(i64 %ordinary, i64 %incoming) {
  entry:
    br label %body
  body:
    %value = phi i64 [ 0, %entry ], [ %incoming, %body ]
    %again = icmp ult i64 %value, %ordinary
    br i1 %again, label %body, label %done
  done:
    ret i64 %value
  }
LLVM
info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
while func.n_vals <= 2000
  func.alloc_anon_val(LLTY_I64)
ll_assign_stack_slots(func, true)
incoming = func.val_slot[func.val_map["incoming"]]
ordinary = func.val_slot[func.val_map["ordinary"]]
raise "lost loop edge priority" unless func.slot_uses[incoming] > func.slot_uses[ordinary]

# A partial liveness result is never safe to publish.
missing = ll_large_colors([[], []], [true], [-1], [LLTY_I64], [0], [[1]], [1])
raise "unrooted use" if missing[0] != -1
crowded = ll_large_colors([[], Array.new(97, 0)], [true], [-1], [LLTY_I64], [0], [[1]], [1])
raise "truncated walk" if crowded[0] != -1
<< "PASS large sparse slot coloring"

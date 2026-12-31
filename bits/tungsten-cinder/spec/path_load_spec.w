# spec: compiled -- tests the ARM64 allocator on parsed LLVM control flow
use ../lib/cinder

# Assign the same spill slot to a load through a series of guards and
# an unrelated call survivor. x13 is already used by the condition.
PATH_SRC = <<~LLVM
  declare i64 @drop(i64)
  define i64 @park(ptr %slot, i64 %fresh, i1 %pick) {
  entry:
    br i1 %pick, label %park, label %cold
  park:
    %old = load i64, ptr %slot
    store i64 %fresh, ptr %slot
    %empty = icmp eq i64 %old, 0
    br i1 %empty, label %done, label %check
  check:
    %aliased = icmp eq i64 %old, %fresh
    br i1 %aliased, label %done, label %replace
  replace:
    %released = call i64 @drop(i64 %old)
    ret i64 %released
  done:
    ret i64 %fresh
  cold:
    %saved = load i64, ptr %slot
    %result = call i64 @drop(i64 %fresh)
    %sum = add i64 %saved, %result
    ret i64 %sum
  }
LLVM

-> path_register(text, reserved = 0, twice = false)
  info = ll_scan_module_and_emit_globals(text, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(text) ## i64)
  f = ll_parse_function(text, src, info, info.fn_spans[0], false)
  ll_assign_stack_slots(f, true)
  fc = LLA64FuncCompiler.new(f, info, true, CinderOptConfig.new(3))
  bank = LLA64IntRegs.new(f, fc, true)
  # Model pressure from a larger caller. The two paths share a
  # single stack slot. The spare register is idle on the first path.
  ids = f.val_map
  slots = f.val_slot
  spill = slots[ids["old"]]
  slots[ids["saved"]] = spill
  homes = {}
  homes[slots[ids["empty"]]] = R_X13
  homes[f.frame_slots_bytes] = R_X14
  busy = bank.busy_registers([[spill, 100]], homes, 3)
  raise "live across a call" if busy == nil || busy[0] != -1
  f.has_returns_twice = twice
  bank.promote_path_loads(homes, reserved)
  raise "changed unrelated SSA value" if slots[ids["saved"]] != spill
  homes[slots[ids["old"]]]

raise "guarded load still spilled" if path_register(PATH_SRC) != R_X14
raise "stole another home" if path_register(PATH_SRC, 1 << R_X14) != nil
raise "implicit exceptional edge" if path_register(PATH_SRC, 0, true) != nil
call = "%oldcall = call i64 @drop(i64 %fresh)\n  "
raise "live across call" if path_register(PATH_SRC.gsub("%aliased =", call + "%aliased =")) != nil
raise "dead on call path" if path_register(PATH_SRC.gsub("done:\n", "done:\n  " + call)) != R_X14
raise "additional use at a join" if path_register(PATH_SRC.gsub("ret i64 %fresh", "ret i64 %old")) != nil
raise "PHI edge" if path_register(PATH_SRC.gsub("done:\n", "done:\n  %p = phi i64 \[ %old, %park ], \[ %old, %check ]\n")) != nil
# An ordinary field address cannot call a TLS resolver. A symbol can.
field = "%ptr = getelementptr i8, ptr %slot, i64 16\n  "
replace = PATH_SRC.gsub("store i64 %fresh, ptr %slot", field + "store i64 %fresh, ptr %ptr")
raise "constant field offset" if path_register(replace) != R_X14
raise "SSA field offset" if path_register(replace.gsub("i64 16", "i64 %fresh")) != R_X14
raise "symbol base" if path_register(replace.gsub("i8, ptr %slot", "i8, ptr @storage")) != nil
term = LLInst.new(:gep, 0, LLTY_PTR)
term.extra = [[LLOP_VAL, 0, 8], [LLOP_SYM, 1, 1]]
raise "symbol index" if !ll_symbol_operand?(term)
# Check a value that is still live on both sides of a fork.
fork = PATH_SRC.gsub("label %done, label %check", "label %left, label %check")
fork = fork.gsub("check:\n", "left:\n  ret i64 %old\ncheck:\n")
raise "two disjoint final reads" if path_register(fork) != R_X14
raise "missed clobber in second arm" if path_register(fork.gsub("left:\n", "left:\n  " + call)) != nil
# The path walk must stop at the work limit even in a single block.
long_arm = PATH_SRC.gsub("%aliased =", "store i64 %fresh, ptr %slot\n  " * 65 + "%aliased =")
raise "unbounded traversal" if path_register(long_arm) != nil
# The count of spare one-limb blocks is zero-extended from a byte.
byte = PATH_SRC.gsub("%old = load i64, ptr %slot", "%byte = load i8, ptr %slot\n  %old = zext i8 %byte to i64")
raise "extended byte" if path_register(byte) != R_X14
["add", "sub", "and", "lshr"].each ->(op)
  derived = PATH_SRC.gsub("%old = load i64, ptr %slot", "%old = [op] i64 %fresh, 3")
  raise "spilled guarded [op]" if path_register(derived) != R_X14
  raise "clobbered [op]" if path_register(derived.gsub("%aliased =", call + "%aliased =")) != nil
  chain = derived.gsub("  %empty =", "  br label %guard\nguard:\n  %empty =")
  raise "spilled across a single-entry edge" if path_register(chain) != R_X14
<< "PASS guarded load register selection"

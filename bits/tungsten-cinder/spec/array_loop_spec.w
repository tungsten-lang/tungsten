# spec: compiled -- Cinder uses inline LLVM IR trampolines
# A loop over a typed array reads the array's header once, in front of the loop, where that is safe (`ll_arrays.w`).
use spec
use ../lib/cinder

ARRAY_LOOP_TMP = "/tmp/cinder-array-loop-" + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()

# @w_array_zeros returns a new array with start index 3. @maybe returns one, or nil if z is 0. @push moves the elements to new memory
# with start index 5, as an array that grows does. @again calls @kernel twice.
ARRAY_LOOP_RUNTIME = <<~LLVM

  declare ptr @calloc(i64, i64)
  define i64 @w_array_zeros(i64 %bits, i64 %n) noinline {
  entry:
    %h = call ptr @calloc(i64 1, i64 24)
    %m = call ptr @calloc(i64 64, i64 8)
    %st = getelementptr i8, ptr %h, i64 4
    store i32 3, ptr %st, align 4
    %sz = getelementptr i8, ptr %h, i64 8
    %n32 = trunc i64 %n to i32
    store i32 %n32, ptr %sz, align 4
    %sl = getelementptr i8, ptr %h, i64 16
    store ptr %m, ptr %sl, align 8
    %a = ptrtoint ptr %h to i64
    %v = or i64 %a, -1407374883553280
    ret i64 %v
  }
  define i64 @maybe(i64 %z) noinline {
  entry:
    %c = icmp eq i64 %z, 0
    br i1 %c, label %none, label %some
  none:
    ret i64 0
  some:
    %v = call i64 @w_array_zeros(i64 66, i64 32)
    ret i64 %v
  }
  define i64 @push(i64 %v) noinline {
  entry:
    %a = and i64 %v, 281474976710640
    %h = inttoptr i64 %a to ptr
    %st = getelementptr i8, ptr %h, i64 4
    %sl = getelementptr i8, ptr %h, i64 16
    %old = load ptr, ptr %sl, align 8
    %s0 = load i32, ptr %st, align 4
    %s1 = sext i32 %s0 to i64
    %m = call ptr @calloc(i64 64, i64 8)
    br label %copy
  copy:
    %i = phi i64 \[ 0, %entry ], \[ %i1, %copy ]
    %f = add i64 %s1, %i
    %p = getelementptr i64, ptr %old, i64 %f
    %x = load i64, ptr %p, align 8
    store i64 -999, ptr %p, align 8
    %t = add i64 %i, 5
    %q = getelementptr i64, ptr %m, i64 %t
    store i64 %x, ptr %q, align 8
    %i1 = add i64 %i, 1
    %c = icmp slt i64 %i1, 32
    br i1 %c, label %copy, label %done
  done:
    store i32 5, ptr %st, align 4
    store ptr %m, ptr %sl, align 8
    ret i64 0
  }
LLVM

# The address of array\[index] in %NAME.p
-> array_loop_address(name, array, index)
  text = "  %N.a = and i64 ARRAY, 281474976710640\n  %N.h = inttoptr i64 %N.a to ptr\n  %N.f = getelementptr i8, ptr %N.h, i64 16\n  %N.s = load ptr, ptr %N.f, align 8, !tbaa !31416\n"
  text += "  %N.g = getelementptr i8, ptr %N.h, i64 4\n  %N.o = load i32, ptr %N.g, align 4, !tbaa !31416\n  %N.e = sext i32 %N.o to i64\n  %N.i = add i64 %N.e, INDEX\n  %N.p = getelementptr i64, ptr %N.s, i64 %N.i\n"
  text.gsub("%N.", "%" + name + ".").gsub("ARRAY", array).gsub("INDEX", index)

-> array_loop_load(name, array, index)
  array_loop_address(name, array, index) + "  %" + name + " = load i64, ptr %" + name + ".p, align 8, !tbaa !31417\n"

-> array_loop_store(name, array, index, value)
  array_loop_address(name, array, index) + "  store i64 " + value + ", ptr %" + name + ".p, align 8, !tbaa !31417\n"

# After `setup`: n times array\[i] += i + 1, then `extra`; s is the sum of the new elements.
-> array_loop_kernel(setup, array, extra = "", from = "entry")
  text = "define i64 @kernel(i64 %v, i64 %n, i64 %z) noinline {\nentry:\n" + setup + "  br label %head\nhead:\n  %i = phi i64 \[ 0, %" + from + " ], \[ %i1, %body ]\n  %s = phi i64 \[ 0, %" + from + " ], \[ %s1, %body ]\n"
  text += "  %more = icmp slt i64 %i, %n\n  br i1 %more, label %body, label %done\nbody:\n" + array_loop_load("x", array, "%i") + "  %i1 = add i64 %i, 1\n  %y = add i64 %x, %i1\n"
  text + array_loop_store("w", array, "%i", "%y") + extra + "  %s1 = add i64 %s, %y\n  br label %head\ndone:\n  ret i64 %s\n}\n"

ARRAY_LOOP_NEW = "  %a = call i64 @w_array_zeros(i64 66, i64 32)\n"
ARRAY_LOOP_DECLARE = "declare i64 @w_array_zeros(i64, i64)\ndeclare i64 @maybe(i64)\ndeclare i64 @push(i64)\n" + LL_WARRAY_TBAA

# @main calls the kernel with an array (or nil, as the integer 0), n and z, and compares.
-> array_loop_main(array, n, z, want)
  text = "define i32 @main() {\nentry:\n" + (array ? ARRAY_LOOP_NEW : "  %a = add i64 0, 0\n")
  text + "  %r = call i64 @kernel(i64 %a, i64 [n], i64 [z])\n  %ok = icmp eq i64 %r, [want]\n  %x = select i1 %ok, i32 0, i32 1\n  ret i32 %x\n}\n"

-> array_loop_optimized(ir)
  ir += ARRAY_LOOP_DECLARE
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  fn_ir = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  cfg = CinderOptConfig.new(3)
  ll_opt_function(fn_ir, LLInlineContext.new(ir, src, info, cfg), cfg, true)
  fn_ir

-> array_loop_repeats?(fn_ir, bid)
  seen = {}
  work = [bid]
  while !work.empty?()
    insts = fn_ir.blocks[work.pop()].insts
    term = insts[insts.size() - 1]
    si = 0
    while term.succ_at(si) >= 0
      to = term.succ_at(si)
      return true if to == bid
      work.push(to) if seen[to] == nil
      seen[to] = true
      si += 1
  false

# How many instructions in loops does the block take?
-> array_loop_count(fn_ir, wanted)
  n = 0
  fn_ir.blocks.each ->(blk)
    if array_loop_repeats?(fn_ir, blk.id)
      blk.insts.each ->(ins)
        n += 1 if wanted.call(ins)
  n

# Header reads that are still in a loop
-> array_loop_reads(ir)
  array_loop_count(array_loop_optimized(ir), -> (ins) (ins.op == :load && ins.pred == :array_header))

-> array_loop_runs?(ir, name)
  ccall("__w_mkdir_p", ARRAY_LOOP_TMP)
  path = ARRAY_LOOP_TMP + "/" + name + ".ll"
  write_file(path, ir + ARRAY_LOOP_RUNTIME + "\n" + LL_WARRAY_TBAA)
  ok = true
  [0, 2, 3].each ->(level)
    bin = ARRAY_LOOP_TMP + "/" + name + "-O" + level.to_s()
    ok = false if !cinder_compile_inputs([path], bin, false, "", false, CinderOptConfig.new(level)) || !system("'" + bin + "'")
  ok

# 1 + 2 + ... + n
-> array_loop_sum(n)
  n * (n + 1) / 2

describe "The header of a typed array" ->
  it "is read in front of the loop if the array is new" ->
    ir = array_loop_kernel(ARRAY_LOOP_NEW, "%a")
    fn_ir = array_loop_optimized(ir)
    expect(array_loop_count(fn_ir, -> (ins) (ins.op == :load && ins.pred == :array_header))).to eq(0)
    # The start index is part of the address by then: only i + 1, x + i1 and s + y are left to add.
    expect(array_loop_count(fn_ir, -> (ins) (ins.op == :add))).to eq(3)
    [0, 1, 7].each ->(n)
      expect(array_loop_runs?(ir + array_loop_main(true, n, 1, array_loop_sum(n)), "new[n]")).to eq(true)

  # The loop's first test guards the read, so that nil is never read when n is 0.
  it "is read once, behind the first test, if the value may be anything" ->
    ir = array_loop_kernel("", "%v")
    expect(array_loop_reads(ir)).to eq(0)
    expect(array_loop_runs?(ir + array_loop_main(false, 0, 0, 0), "nil")).to eq(true)
    expect(array_loop_runs?(ir + array_loop_main(true, 7, 1, 28), "param")).to eq(true)
    ir = array_loop_kernel("  %q = call i64 @maybe(i64 %z)\n", "%q")
    expect(array_loop_reads(ir)).to eq(0)
    expect(array_loop_runs?(ir + array_loop_main(false, 0, 0, 0), "maybe-nil")).to eq(true)
    expect(array_loop_runs?(ir + array_loop_main(false, 7, 1, 28), "maybe")).to eq(true)

  it "leaves the loop if the same header is read on every way to it" ->
    ir = array_loop_kernel(array_loop_store("first", "%v", "20", "%n"), "%v")
    expect(array_loop_reads(ir)).to eq(0)
    expect(array_loop_runs?(ir + array_loop_main(true, 7, 1, 28), "read")).to eq(true)
    # Not on every way: only if z is not 0
    ir = array_loop_kernel("  %c = icmp eq i64 %z, 0\n  br i1 %c, label %join, label %some\nsome:\n" + array_loop_store("first", "%v", "20", "%n") + "  br label %join\njoin:\n", "%v", "", "join")
    expect(array_loop_reads(ir) > 0).to eq(true)
    expect(array_loop_runs?(ir + array_loop_main(false, 0, 0, 0), "one-way-nil")).to eq(true)
    expect(array_loop_runs?(ir + array_loop_main(true, 7, 1, 28), "one-way")).to eq(true)

  it "is read again after a call and after a store that may change it" ->
    # The next round's element has to come from the new memory.
    ir = array_loop_kernel(ARRAY_LOOP_NEW, "%a", array_loop_store("later", "%a", "%i1", "100") + "  %u = call i64 @push(i64 %a)\n")
    expect(array_loop_reads(ir) > 0).to eq(true)
    expect(array_loop_runs?(ir + array_loop_main(false, 3, 1, 1 + 102 + 103), "push")).to eq(true)
    # Start index 3, 4, 5, ...: every round loads the element after the one that `later` wrote 100 to, which is 0.
    move = "  %b = and i64 %a, 281474976710640\n  %h = inttoptr i64 %b to ptr\n  %g = getelementptr i8, ptr %h, i64 4\n  %o = load i32, ptr %g, align 4\n  %o1 = add i32 %o, 1\n  store i32 %o1, ptr %g, align 4\n"
    ir = array_loop_kernel(ARRAY_LOOP_NEW, "%a", array_loop_store("later", "%a", "%i1", "100") + move)
    expect(array_loop_reads(ir) > 0).to eq(true)
    expect(array_loop_runs?(ir + array_loop_main(false, 3, 1, 6), "store")).to eq(true)

  it "gives each load and store of a swap its own scaled address" ->
    swap = "  %j = sub i64 20, %i\n" + array_loop_load("c", "%a", "%j") + array_loop_load("d", "%a", "%i") + array_loop_store("e", "%a", "%j", "%d") + array_loop_store("f", "%a", "%i", "%c")
    ir = array_loop_kernel(ARRAY_LOOP_NEW, "%a", swap)
    if cinder_host_arch() == "arm64"
      # Six accesses, minus the load of a\[i] that is known from the store before it
      expect(array_loop_count(array_loop_optimized(ir), -> (ins) (ins.op == :gep))).to eq(5)
    expect(array_loop_runs?(ir + array_loop_main(false, 7, 1, 28), "swap")).to eq(true)
    system("rm -rf '" + ARRAY_LOOP_TMP + "'")

spec_summary

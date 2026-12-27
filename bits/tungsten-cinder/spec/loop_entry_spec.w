# spec: compiled -- Cinder uses inline LLVM IR trampolines
# Loop motion finds the way into a loop wherever it comes from, and value numbering finds equal addresses (`ll_opt.w`).
use spec
use ../lib/cinder

LOOP_ENTRY_TMP = "/tmp/cinder-loop-entry-" + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()

# %sq does not change in the loop. FROM stands for the block before it.
LOOP_ENTRY_LOOP = <<~LLVM
  head:
    %i = phi i64 \[ 0, %FROM ], \[ %i1, %head ]
    %s = phi i64 \[ %x, %FROM ], \[ %s1, %head ]
    %sq = mul i64 %a, %b
    %t = xor i64 %s, %sq
    %s1 = add i64 %t, %i
    %i1 = add i64 %i, 1
    %more = icmp slt i64 %i1, %n
    br i1 %more, label %head, label %done
LLVM

# The block before the loop has a higher number, as inlined blocks do. The parser counts blocks as it meets their names.
LOOP_ENTRY_LATER = "define i64 @kernel(i64 %a, i64 %b, i64 %x, i64 %n) noinline {\nentry:\n  br label %first\n" + LOOP_ENTRY_LOOP.gsub("FROM", "setup") + "\ndone:\n  ret i64 %s1\nfirst:\n  %z = icmp eq i64 %n, 0\n  br i1 %z, label %none, label %setup\nnone:\n  ret i64 %x\nsetup:\n  %c = call i64 @other(i64 %x)\n  br label %head\n}\n"

# A branch leads straight into the loop, or past it.
LOOP_ENTRY_ARM = "define i64 @kernel(i64 %a, i64 %b, i64 %x, i64 %n) noinline {\nentry:\n  %some = icmp sgt i64 %n, 0\n  br i1 %some, label %head, label %done\n" + LOOP_ENTRY_LOOP.gsub("FROM", "entry") + "\ndone:\n  %r = phi i64 \[ %x, %entry ], \[ %s1, %head ]\n  ret i64 %r\n}\n"

# The same inside another loop. j * b changes there, but not in the inner loop.
LOOP_ENTRY_NEST = <<~LLVM
  define i64 @kernel(i64 %a, i64 %b, i64 %x, i64 %n) noinline {
  entry:
    br label %outer
  outer:
    %j = phi i64 \[ 0, %entry ], \[ %j1, %next ]
    %u = phi i64 \[ %x, %entry ], \[ %r, %next ]
    %some = icmp slt i64 %j, %n
    br i1 %some, label %head, label %next
  head:
    %i = phi i64 \[ %j, %outer ], \[ %i1, %head ]
    %s = phi i64 \[ %u, %outer ], \[ %s1, %head ]
    %sq = mul i64 %a, %b
    %jj = mul i64 %j, %b
    %t = xor i64 %s, %sq
    %t1 = add i64 %t, %jj
    %s1 = add i64 %t1, %i
    %i1 = add i64 %i, 1
    %more = icmp slt i64 %i1, %n
    br i1 %more, label %head, label %next
  next:
    %r = phi i64 \[ %u, %outer ], \[ %s1, %head ]
    %j1 = add i64 %j, 1
    %again = icmp slt i64 %j1, 6
    br i1 %again, label %outer, label %done
  done:
    ret i64 %r
  }
LLVM

# The store may hit p\[1], so the load stays in the loop, and it can include the offset of its address. Nothing hits
# p\[2] in the second loop; its load leaves with the address.
LOOP_ENTRY_OFFSET_NEST = <<~LLVM
  define i64 @kernel(ptr %p, ptr %o, i64 %n) noinline {
  entry:
    br label %outer
  outer:
    %j = phi i64 \[ 0, %entry ], \[ %j1, %next ]
    %t = phi i64 \[ 0, %entry ], \[ %s1, %next ]
    br label %head
  head:
    %i = phi i64 \[ 0, %outer ], \[ %i1, %head ]
    %s = phi i64 \[ %t, %outer ], \[ %s1, %head ]
    %q = getelementptr i64, ptr %p, i64 1
    %v = load i64, ptr %q, align 8
    %x = xor i64 %v, %i
    %s1 = add i64 %s, %x
    %i1 = add i64 %i, 1
    %more = icmp slt i64 %i1, %n
    br i1 %more, label %head, label %next
  next:
    store i64 %s1, ptr %o, align 8
    %j1 = add i64 %j, 1
    %more2 = icmp slt i64 %j1, %n
    br i1 %more2, label %outer, label %done
  done:
    ret i64 %s1
  }
  define i32 @main() {
  entry:
    %p = alloca i64, i64 3, align 8
    %q = getelementptr i64, ptr %p, i64 1
    store i64 5, ptr %q, align 8
    %r = call i64 @kernel(ptr %p, ptr %q, i64 3)
    %ok = icmp eq i64 %r, 265
    %x = select i1 %ok, i32 0, i32 1
    ret i32 %x
  }
LLVM

LOOP_ENTRY_OFFSET = <<~LLVM
  define i64 @kernel(ptr %p, ptr %o, i64 %n) noinline {
  entry:
    br label %head
  head:
    %i = phi i64 \[ 0, %entry ], \[ %i1, %head ]
    %s = phi i64 \[ 0, %entry ], \[ %s1, %head ]
    %q = getelementptr i64, ptr %p, i64 1
    %v = load i64, ptr %q, align 8
    %s1 = add i64 %s, %v
    store i64 %s1, ptr %o, align 8
    %i1 = add i64 %i, 1
    %more = icmp slt i64 %i1, %n
    br i1 %more, label %head, label %mid
  mid:
    br label %again
  again:
    %j = phi i64 \[ 0, %mid ], \[ %j1, %again ]
    %t = phi i64 \[ %s1, %mid ], \[ %t1, %again ]
    %w = getelementptr i8, ptr %p, i64 16
    %x = load i64, ptr %w, align 8
    %x1 = xor i64 %x, %j
    %t1 = add i64 %t, %x1
    %j1 = add i64 %j, 1
    %more2 = icmp slt i64 %j1, %n
    br i1 %more2, label %again, label %done
  done:
    ret i64 %t1
  }
  define i32 @main() {
  entry:
    %p = alloca i64, i64 3, align 8
    %q = getelementptr i64, ptr %p, i64 1
    store i64 5, ptr %q, align 8
    %w = getelementptr i64, ptr %p, i64 2
    store i64 8, ptr %w, align 8
    %r = call i64 @kernel(ptr %p, ptr %q, i64 3)
    %ok = icmp eq i64 %r, 47
    %x = select i1 %ok, i32 0, i32 1
    ret i32 %x
  }
LLVM

# p\[(k + 1) + j] is p\[(j + 1) + k].
LOOP_ENTRY_SAME = <<~LLVM
  define i64 @kernel(ptr %p, i64 %k, i64 %j, i64 %x) noinline {
  entry:
    %k1 = add i64 %k, 1
    %kj = add i64 %k1, %j
    %q = getelementptr i64, ptr %p, i64 %kj
    store i64 %x, ptr %q, align 8
    %j1 = add i64 %j, 1
    %jk = add i64 %j1, %k
    %o = getelementptr i64, ptr %p, i64 %jk
    %r = load i64, ptr %o, align 8
    %l = add i64 %k, %j
    %w = getelementptr i64, ptr %p, i64 %l
    store i64 7, ptr %w, align 8
    %v = load i64, ptr %q, align 8
    %sum = add i64 %r, %v
    ret i64 %sum
  }
  define i32 @main() {
  entry:
    %p = alloca i64, i64 8, align 8
    %r = call i64 @kernel(ptr %p, i64 2, i64 3, i64 21)
    %ok = icmp eq i64 %r, 42
    %x = select i1 %ok, i32 0, i32 1
    ret i32 %x
  }
LLVM

LOOP_ENTRY_OTHER = "define i64 @other(i64 %x) noinline {\nentry:\n  %r = add i64 %x, 1\n  ret i64 %r\n}\n"

-> loop_entry_main(n, want)
  "define i32 @main() {\nentry:\n  %r = call i64 @kernel(i64 3, i64 5, i64 40, i64 [n])\n  %ok = icmp eq i64 %r, [want]\n  %x = select i1 %ok, i32 0, i32 1\n  ret i32 %x\n}\n"

-> loop_entry_rounds(from, n, s, plus)
  while from < n
    s = (s ^ 15) + plus + from
    from += 1
  s

-> loop_entry_nest(n)
  s = 40
  j = 0
  while j < 6
    s = loop_entry_rounds(j, n, s, j * 5)
    j += 1
  s

-> loop_entry_optimized(ir)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  fn_ir = ll_parse_function(ir, cinder_heap_str_ptr(wvalue_bits(ir) ## i64), info, info.fn_spans[0], false)
  ll_opt_function(fn_ir, nil, CinderOptConfig.new(3), true)
  fn_ir

# Is this block in a loop: can it reach itself, without going through `except`?
-> loop_entry_repeats?(fn_ir, bid, except = -1)
  seen = {}
  seen[except] = true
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

# The numbers of the blocks with an instruction `op`
-> loop_entry_blocks(fn_ir, op)
  found = []
  fn_ir.blocks.each ->(blk)
    blk.insts.each ->(ins)
      found.push(blk.id) if ins.op == op
  found

-> loop_entry_runs?(ir, name)
  ccall("__w_mkdir_p", LOOP_ENTRY_TMP)
  path = LOOP_ENTRY_TMP + "/" + name + ".ll"
  write_file(path, ir)
  ok = true
  [0, 2, 3].each ->(level)
    bin = LOOP_ENTRY_TMP + "/" + name + "-O" + level.to_s()
    ok = false if !cinder_compile_inputs([path], bin, false, "", false, CinderOptConfig.new(level)) || !system("'" + bin + "'")
  ok

describe "Loop motion" ->
  it "takes code out of a loop that is entered from a block with a higher number" ->
    fn_ir = loop_entry_optimized(LOOP_ENTRY_LATER + "declare i64 @other(i64)\n")
    at = loop_entry_blocks(fn_ir, :mul)
    expect(at.size()).to eq(1)
    expect(loop_entry_repeats?(fn_ir, at[0])).to eq(false)
    [0, 1, 5].each ->(n)
      expect(loop_entry_runs?(LOOP_ENTRY_LATER + LOOP_ENTRY_OTHER + loop_entry_main(n, loop_entry_rounds(0, n, 40, 0)), "later[n]")).to eq(true)

  it "takes code out of a loop that is entered by a branch, but not in front of the branch" ->
    fn_ir = loop_entry_optimized(LOOP_ENTRY_ARM)
    at = loop_entry_blocks(fn_ir, :mul)
    expect(at.size()).to eq(1)
    expect(loop_entry_repeats?(fn_ir, at[0])).to eq(false)
    expect(at[0] != 0).to eq(true)
    [0, 1, 5].each ->(n)
      expect(loop_entry_runs?(LOOP_ENTRY_ARM + loop_entry_main(n, loop_entry_rounds(0, n, 40, 0)), "arm[n]")).to eq(true)

  it "takes code out of the inner of two loops when a branch of the outer one enters it" ->
    fn_ir = loop_entry_optimized(LOOP_ENTRY_NEST)
    insts = fn_ir.blocks[0].insts
    outer = insts[insts.size() - 1].v0
    at = loop_entry_blocks(fn_ir, :mul)
    # a * b leaves both loops, j * b only the inner one.
    expect(at.select(-> (bid) (loop_entry_repeats?(fn_ir, bid))).size()).to eq(1)
    expect(at.select(-> (bid) (loop_entry_repeats?(fn_ir, bid, outer))).size()).to eq(0)
    [0, 1, 4, 6].each ->(n)
      expect(loop_entry_runs?(LOOP_ENTRY_NEST + loop_entry_main(n, loop_entry_nest(n)), "nest[n]")).to eq(true)

  it "leaves an address where it is if the next load includes it" ->
    # s is 5, 10 and 20, as the store hits the loaded element. The second loop adds 8 ^ 0, 8 ^ 1 and 8 ^ 2.
    fn_ir = loop_entry_optimized(LOOP_ENTRY_OFFSET)
    expect(loop_entry_blocks(fn_ir, :gep).select(-> (bid) (loop_entry_repeats?(fn_ir, bid))).size()).to eq(1)
    expect(loop_entry_blocks(fn_ir, :load).select(-> (bid) (loop_entry_repeats?(fn_ir, bid))).size()).to eq(1)
    expect(loop_entry_runs?(LOOP_ENTRY_OFFSET, "offset")).to eq(true)

  it "leaves it with a load that has moved out of an inner loop" ->
    # The store in the outer loop hits the loaded element, so the load stays in that loop: 16, 67, then 265.
    fn_ir = loop_entry_optimized(LOOP_ENTRY_OFFSET_NEST)
    at = loop_entry_blocks(fn_ir, :load)
    expect(at.size()).to eq(1)
    expect(loop_entry_repeats?(fn_ir, at[0])).to eq(true)
    expect(loop_entry_blocks(fn_ir, :gep)).to eq(at)
    expect(loop_entry_runs?(LOOP_ENTRY_OFFSET_NEST, "offset-nest")).to eq(true)

describe "Value numbering" ->
  it "knows that two sums give the same address" ->
    # Both loads see the stored value; the store between them is to the element before.
    expect(loop_entry_blocks(loop_entry_optimized(LOOP_ENTRY_SAME), :load)).to eq([])
    expect(loop_entry_runs?(LOOP_ENTRY_SAME, "same")).to eq(true)
    system("rm -rf '" + LOOP_ENTRY_TMP + "'")

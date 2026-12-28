# spec: compiled -- Cinder uses inline LLVM IR trampolines
# The first round of a loop gets a copy in front of the loop if it stores what the loop around it reads
# (`ll_first_round.w`).
use spec
use ../lib/cinder

FIRST_ROUND_TMP = "/tmp/cinder-first-round-" + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()

# Swap p[i] and p[9 - i] in n - j rounds, for j from 0 to m - 1. q and i are used after the loop.
FIRST_ROUND_KERNEL = <<~LLVM
  define i64 @kernel(ptr %p, i64 %n, i64 %m) noinline {
  entry:
    br label %outer
  outer:
    %j = phi i64 \[ 0, %entry ], \[ %j1, %next ]
    %sum = phi i64 \[ 0, %entry ], \[ %sum4, %next ]
    %limit = sub i64 %n, %j
    br label %head
  head:
    %i = phi i64 \[ 0, %outer ], \[ %i1, %body ]
    %q = phi i64 \[ %j, %outer ], \[ %x, %body ]
    %more = icmp slt i64 %i, %limit
    br i1 %more, label %body, label %next
  body:
    %k = sub i64 9, %i
    %a = getelementptr i64, ptr %p, i64 %i
    %b = getelementptr i64, ptr %p, i64 %k
    %x = load i64, ptr %a, align 8
    %y = load i64, ptr %b, align 8
    %z = add i64 %y, %q
    store i64 %z, ptr %a, align 8
    store i64 %x, ptr %b, align 8
    %i1 = add i64 %i, 1
    br label %head
  next:
    %first = load i64, ptr %p, align 8
    %sum1 = mul i64 %sum, 3
    %sum2 = add i64 %sum1, %first
    %sum3 = add i64 %sum2, %q
    %sum4 = xor i64 %sum3, %i
    %j1 = add i64 %j, 1
    %again = icmp slt i64 %j1, %m
    br i1 %again, label %outer, label %done
  done:
    ret i64 %sum4
  }
LLVM

# The same rounds in Tungsten, on p = 1, 2, ..., 10
-> first_round_expected(n, m)
  p = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
  sum = 0
  j = 0
  while j < m
    i = 0
    q = j
    while i < n - j
      x = p[i]
      p[i] = p[9 - i] + q
      p[9 - i] = x
      q = x
      i += 1
    sum = (sum * 3 + p[0] + q) ^ i
    j += 1
  sum

# Move p[i + 1] to p[i] for i from 1 to n - j - 1 and put the value of the round before in its place. In the first
# round, both addresses are p plus a constant.
FIRST_ROUND_SHIFT = <<~LLVM
  define i64 @kernel(ptr %p, i64 %n, i64 %m) noinline {
  entry:
    %second = getelementptr i32, ptr %p, i64 1
    br label %outer
  outer:
    %j = phi i64 \[ 0, %entry ], \[ %j1, %next ]
    %sum = phi i64 \[ 0, %entry ], \[ %sum2, %next ]
    %limit = sub i64 %n, %j
    %seed = trunc i64 %j to i32
    br label %head
  head:
    %i = phi i64 \[ 1, %outer ], \[ %i1, %body ]
    %q = phi i32 \[ %seed, %outer ], \[ %x, %body ]
    %more = icmp slt i64 %i, %limit
    br i1 %more, label %body, label %next
  body:
    %a = getelementptr i32, ptr %p, i64 %i
    %b = getelementptr i8, ptr %a, i64 4
    %x = load i32, ptr %b, align 4
    store i32 %q, ptr %b, align 4
    store i32 %x, ptr %a, align 4
    %i1 = add i64 %i, 1
    br label %head
  next:
    %first = load i32, ptr %second, align 4
    %wide = sext i32 %first to i64
    %sum1 = mul i64 %sum, 3
    %sum2 = add i64 %sum1, %wide
    %j1 = add i64 %j, 1
    %again = icmp slt i64 %j1, %m
    br i1 %again, label %outer, label %done
  done:
    ret i64 %sum2
  }
LLVM

-> first_round_shifted(n, m)
  p = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
  sum = 0
  j = 0
  while j < m
    i = 1
    q = j
    while i < n - j
      x = p[i + 1]
      p[i + 1] = q
      p[i] = x
      q = x
      i += 1
    sum = sum * 3 + p[1]
    j += 1
  sum

-> first_round_main(n, m, want, ty = "i64")
  text = "define i32 @main() {\nentry:\n  %p = alloca [ty], i64 10, align 8\n"
  i = 0
  while i < 10
    text += "  %p[i] = getelementptr [ty], ptr %p, i64 [i]\n  store [ty] [i + 1], ptr %p[i], align 4\n"
    i += 1
  text + "  %r = call i64 @kernel(ptr %p, i64 [n], i64 [m])\n  %ok = icmp eq i64 %r, [want]\n  %x = select i1 %ok, i32 0, i32 1\n  ret i32 %x\n}\n"

-> first_round_parsed(ir)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  ll_parse_function(ir, cinder_heap_str_ptr(wvalue_bits(ir) ## i64), info, info.fn_spans[0], false)

-> first_round_copied?(ir)
  LLFirstRound.new(first_round_parsed(ir)).run()

-> first_round_runs?(ir, name)
  ccall("__w_mkdir_p", FIRST_ROUND_TMP)
  path = FIRST_ROUND_TMP + "/" + name + ".ll"
  write_file(path, ir)
  ok = true
  [0, 2, 3].each ->(level)
    bin = FIRST_ROUND_TMP + "/" + name + "-O" + level.to_s()
    ok = false if !cinder_compile_inputs([path], bin, false, "", false, CinderOptConfig.new(level)) || !system("'" + bin + "'")
  ok

# How many stores write to the parameter itself, without an offset or index?
-> first_round_plain_stores(fn_ir)
  n = 0
  fn_ir.blocks.each ->(blk)
    blk.insts.each ->(ins)
      n += 1 if ins.op == :store && ins.k1 == LLOP_VAL && ins.v1 == 0
  n

describe "The first round of a loop" ->
  it "gets its own store at the address that is read after the loop" ->
    fn_ir = first_round_parsed(FIRST_ROUND_KERNEL)
    ll_opt_function(fn_ir, nil, CinderOptConfig.new(3), true)
    expect(first_round_plain_stores(fn_ir)).to eq(cinder_host_arch() == "arm64" ? 1 : 0)

  it "is copied right in front of the loop" ->
    fn_ir = first_round_parsed(FIRST_ROUND_KERNEL)
    expect(LLFirstRound.new(fn_ir).run()).to eq(true)
    # The blocks are numbered as they are named: entry, outer, next, head, body. The copy's test and body come before
    # `head`, and the block that joins the values of both ways out follows `body`.
    expect(fn_ir.blocks[3].phis.size()).to eq(0)
    expect(fn_ir.blocks[3].insts[1].v1).to eq(4)
    expect(fn_ir.blocks[3].insts[1].v2).to eq(7)
    last = fn_ir.blocks[4].insts.pop()
    expect(last.op).to eq(:br)
    expect(last.v0).to eq(5)
    expect(fn_ir.blocks[5].phis.size()).to eq(2)
    expect(fn_ir.blocks[7].phis.size()).to eq(2)
    i = 0
    while i < fn_ir.blocks.size()
      expect(fn_ir.blocks[i].id).to eq(i)
      i += 1

  it "keeps the values that are used after the loop, for any number of rounds" ->
    [[0, 3], [1, 1], [1, 4], [2, 5], [10, 12]].each ->(c)
      ir = FIRST_ROUND_KERNEL + first_round_main(c[0], c[1], first_round_expected(c[0], c[1]))
      expect(first_round_runs?(ir, "swap" + c[0].to_s() + "-" + c[1].to_s())).to eq(true)

  it "keeps them if the loop is a single block or the test is reversed" ->
    turned = FIRST_ROUND_KERNEL.gsub("slt i64 %i, %limit", "sge i64 %i, %limit").gsub("%more, label %body, label %next", "%more, label %next, label %body")
    expect(first_round_copied?(turned)).to eq(true)
    expect(first_round_runs?(turned + first_round_main(4, 6, first_round_expected(4, 6)), "turned")).to eq(true)
    # One block: the test is at the end, so there is at least one round, as with n - j >= 1.
    one = FIRST_ROUND_KERNEL.gsub("  %more = icmp slt i64 %i, %limit\n  br i1 %more, label %body, label %next\nbody:\n", "").gsub("%body ]", "%head ]").gsub("  br label %head\nnext:", "  %more = icmp slt i64 %i1, %limit\n  br i1 %more, label %head, label %next\nnext:").gsub("%sum3, %i\n", "%sum3, %i1\n").gsub("%sum2, %q", "%sum2, %x")
    expect(first_round_copied?(one)).to eq(true)
    expect(first_round_runs?(one + first_round_main(6, 5, first_round_expected(6, 5)), "one")).to eq(true)

  it "stores and loads in the same order and at the same addresses" ->
    expect(first_round_copied?(FIRST_ROUND_SHIFT)).to eq(true)
    [[1, 2], [2, 3], [9, 11]].each ->(c)
      ir = FIRST_ROUND_SHIFT + first_round_main(c[0], c[1], first_round_shifted(c[0], c[1]), "i32")
      expect(first_round_runs?(ir, "shift" + c[0].to_s() + "-" + c[1].to_s())).to eq(true)

  it "is not copied if nothing around the loop reads what it stores" ->
    expect(first_round_copied?(FIRST_ROUND_KERNEL)).to eq(true)
    # Another address, another size, and an index that is not known in the first round
    expect(first_round_copied?(FIRST_ROUND_KERNEL.gsub("ptr %p, align 8", "ptr %far, align 8").gsub("  %first =", "  %far = getelementptr i64, ptr %p, i64 5\n  %first ="))).to eq(false)
    expect(first_round_copied?(FIRST_ROUND_KERNEL.gsub("  %first = load i64, ptr %p, align 8", "  %half = load i32, ptr %p, align 4\n  %first = sext i32 %half to i64"))).to eq(false)
    expect(first_round_copied?(FIRST_ROUND_KERNEL.gsub("0, %outer", "%m, %outer"))).to eq(false)
    # The loop around it runs once
    expect(first_round_copied?(FIRST_ROUND_KERNEL.gsub("br i1 %again, label %outer, label %done", "br label %done").gsub("%j = phi i64", "%j = add i64 0, 0 ;").gsub("%sum = phi i64", "%sum = add i64 0, 0 ;"))).to eq(false)
    # The pointer is another one in every round of the loop around it
    expect(first_round_copied?(FIRST_ROUND_KERNEL.gsub("  %limit =", "  %r = getelementptr i64, ptr %p, i64 %j\n  %limit =").gsub("i64, ptr %p, i64 %i", "i64, ptr %r, i64 %i").gsub("load i64, ptr %p", "load i64, ptr %r"))).to eq(false)

  it "is not copied from a loop with calls, exits, few rounds, or that an array idiom takes" ->
    call = FIRST_ROUND_KERNEL.gsub("  %z = add i64 %y, %q", "  %z = call i64 @other(i64 %y)") + "define i64 @other(i64 %x) noinline {\nentry:\n  ret i64 %x\n}\n"
    expect(first_round_copied?(call)).to eq(false)
    expect(first_round_copied?(FIRST_ROUND_KERNEL.gsub("%x = load i64", "%x = load volatile i64"))).to eq(false)
    # A way out of the body, and a constant number of rounds
    expect(first_round_copied?(FIRST_ROUND_KERNEL.gsub("  store i64 %x, ptr %b, align 8\n", "  %stop = icmp eq i64 %y, 77\n  br i1 %stop, label %next, label %rest\nrest:\n  store i64 %x, ptr %b, align 8\n").gsub("%body ]", "%rest ]"))).to eq(false)
    expect(first_round_copied?(FIRST_ROUND_KERNEL.gsub("%i, %limit", "%i, 9"))).to eq(false)
    # A fill: one store of a value that the loop did not load. A plain copy is no idiom.
    fill = FIRST_ROUND_KERNEL.gsub("  store i64 %x, ptr %b, align 8\n", "")
    expect(first_round_copied?(fill)).to eq(false)
    expect(first_round_copied?(fill.gsub("store i64 %z", "store i64 %y"))).to eq(true)
    system("rm -rf '" + FIRST_ROUND_TMP + "'")

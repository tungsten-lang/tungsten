# spec: compiled -- inspect jump threading after literal comparisons
use ../lib/cinder

# The slow path handles both a tagged representation and a contiguous
# interval. Check every path on each side of a masked equality. The two
# calls have observable, different results so neither may be reordered.
chain = <<~LLVM
  declare i64 @probe(i64)
  define i64 @dispatch(i64 %x, i64 %y) {
  entry:
    %bits = and i64 %x, 15
    %tag = icmp eq i64 %bits, 14
    %off = add i64 %x, -16
    %range = icmp ult i64 %off, 64
    %either = or i1 %tag, %range
    br i1 %either, label %slow, label %test
  slow:
    %r = call i64 @probe(i64 %x)
    %ok = icmp eq i64 %r, 2
    br i1 %ok, label %first, label %test
  first:
    ret i64 11
  test:
    %key = and i64 %x, -257
    %same = icmp eq i64 %key, 92
    br i1 %same, label %hit, label %next
  next:
    %more = and i64 %x, 15
    %check = icmp eq i64 %more, 14
    %offset = add i64 %x, -16
    %inside = icmp ult i64 %offset, 64
    %both = or i1 %check, %inside
    br i1 %both, label %fallback, label %miss
  fallback:
    %answer = call i64 @probe(i64 %y)
    ret i64 %answer
  hit:
    ret i64 12
  miss:
    ret i64 13
  }
LLVM

-> check_chain(ir, expected)
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], false)
  ll_thread_range_guards(func)
  n = 0
  func.blocks.each ->(blk)
    blk.insts.each ->(op)
      n += 1 if op.op == :icmp && op.pred == :ult
  raise "range tests [n] expected [expected]" if n != expected
  return unless cinder_host_arch() == "arm64" && expected == 1
  ll_assign_stack_slots(func, true)
  cfg = CinderOptConfig.new(3)
  cfg.bind_target("arm64", false)
  a = LLA64FuncCompiler.new(func, info, true, cfg).compile()
  raise "probe count" if a.rel_off.size() != 2
  a.rel_off.each ->(off)
    original = a.buf.read_u32_le(off)
    a.buf.patch_u32_le(off, original | ((a.buf.len - off) >> 2))
  a.movz_x(R_X9, 14)
  a.sub_r(R_X0, R_X0, R_X9)
  a.ret()
  fp = cinder_jit_emit_buf(a.buf)
  raise "dispatch JIT" if fp == 0
  [-2, 0, 14, 15, 16, 17, 78, 79, 80, 92, 94, 348, 350, 351].each ->(x)
    expected = 13
    if (x & 15) == 14 || (x >= 16 && x < 80)
      expected = x == 16 ? 11 : 87
    elsif (x & -257) == 92
      expected = 12
    got = cinder_raw_call2(fp, x, 101)
    raise "guard [x] got [got] expected [expected]" if got != expected

check_chain(chain, 1)
check_chain(chain.gsub("%key, 92", "%key, 94"), 2)
check_chain(chain.gsub("%key, 92", "%key, 64"), 2)
check_chain(chain.gsub("%key, 92", "%key, 4"), 2)
check_chain(chain.gsub("%more, 14", "%more, 15"), 2)
check_chain(chain.gsub("%more = and i64 %x", "%more = and i64 %y"), 2)
check_chain(chain.gsub("%offset, 64", "%offset, 65"), 2)
check_chain(chain.gsub("ret i64 13", "ret i64 %key"), 2)
check_chain(chain.gsub("ret i64 13", "ret i64 %more"), 2)
<< "PASS disjoint masked guards"

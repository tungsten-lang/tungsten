# spec: compiled -- Cinder native instruction buffers
use ../lib/cinder

# Pass statistics deliberately visit the full pipeline. Skipping control-flow
# work in a returning block must emit the same instructions, including after
# inlining, and leave loops introduced by a callee intact.
STRAIGHT_LINE_IR = <<~LLVM
  define internal i64 @scale(i64 %x) alwaysinline {
  entry:
    %r = mul i64 %x, 17
    ret i64 %r
  }
  define i64 @leaf(i64 %x) {
  entry:
    %a = alloca i64, align 8
    store i64 %x, ptr %a
    %v = load i64, ptr %a
    %scaled = call i64 @scale(i64 %v)
    %answer = add i64 %scaled, 42
    ret i64 %answer
  }
  define internal i64 @repeat(i64 %x) alwaysinline {
  entry:
    br label %body
  body:
    %i = phi i64 \[ %x, %entry ], \[ %n, %body ]
    %n = sub i64 %i, 1
    %more = icmp sgt i64 %n, 0
    br i1 %more, label %body, label %exit
  exit:
    ret i64 %n
  }
  define i64 @caller(i64 %x) {
  entry:
    %r = call i64 @repeat(i64 %x)
    ret i64 %r
  }
LLVM

-> straight_line_text(arm, cfg)
  obj = arm ? cinder_compile_ll_a64(STRAIGHT_LINE_IR, true, cfg) : cinder_compile_ll_x64(STRAIGHT_LINE_IR, cfg)
  obj.text

[true, false].each ->(arm)
  [2, 3].each ->(level)
    normal = straight_line_text(arm, CinderOptConfig.new(level))
    trace = CinderOptConfig.new(level)
    trace.print_passes = true
    measured = straight_line_text(arm, trace)
    raise "missing pass statistics" if trace.pass_agg["jump-threading"] == nil
    raise "wrong code size" if normal.len == 0 || normal.len != measured.len
    i = 0
    while i < normal.len
      raise "tracing changed emitted code" if normal.read_u8(i) != measured.read_u8(i)
      i += 1
<< "PASS straight-line optimization and traced pipeline agree"

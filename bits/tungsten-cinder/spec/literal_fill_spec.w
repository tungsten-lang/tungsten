# spec: compiled -- inspect ARM64 literal-fill guards and fallback calls
use ../lib/cinder

FILL_IR = <<~LLVM
  declare i64 @w_strbuf_try_fill(i64, i64, i64, i64)
  define i64 @fill(i64 %buf, i64 %n) {
  entry:
    %r = call i64 @w_strbuf_try_fill(i64 %buf, i64 u0xfff9000000000612, i64 0, i64 %n)
    %result = and i64 %r, 255
    ret i64 %result
  }
LLVM

-> fill_code(text, chip, simd, expected, level = 3, native = true)
  cfg = CinderOptConfig.new(level)
  cfg.lto_mode = :full
  cfg.mcpu = "apple-m3"
  cfg.mtune = chip
  cfg.disable_pass("simd") unless simd
  raise "fill target" unless cfg.bind_target("arm64", false)
  obj = cinder_compile_ll_a64(text, true, cfg, native)
  code = obj.text
  stores = 0
  i = 0
  while i < code.len
    # STP of two Q registers. The scalar fallback has no such store.
    stores += 1 if (code.read_u32_le(i) & 0xFFC00000) == 0xAD000000
    i += 4
  raise "literal fill schedule [chip] [level] [simd] [native] [stores] [expected]" if (stores >= 4) != expected
  raise "lost fill fallback" if expected && !obj.text_rel_sym.include?("_w_strbuf_try_fill")

fill_code(FILL_IR, "apple-m3-max", true, true)
fill_code(FILL_IR, "apple-m3-max", true, false, 3, false)
fill_code(FILL_IR, "apple-m3-max", false, false)
fill_code(FILL_IR, "apple-m3-max", true, false, 2)
fill_code(FILL_IR, "apple-m5-max", true, false)
fill_code(FILL_IR.gsub("0612", "0f12"), "apple-m3-max", true, false)
fill_code(FILL_IR.gsub("0612", "0614"), "apple-m3-max", true, false)
fill_code(FILL_IR.gsub("u0xfff9000000000612", "%n"), "apple-m3-max", true, false)
own = "define i64 @w_strbuf_try_fill(i64 %b, i64 %s, i64 %i, i64 %end) noinline {\n  ret i64 42\n}"
fill_code(FILL_IR.gsub("declare i64 @w_strbuf_try_fill(i64, i64, i64, i64)", own), "apple-m3-max", true, false)
<< "PASS literal fill schedule"

# spec: compiled -- both faults are in compiled lowering (the loader's autoload set and the WIRE guard CSE)
# Regression (2026-12-06): a Mmap#view_at view handed to typed-array parameters, in a program that never calls as_*.
# Found by the board-game engine (load_clips: `x = m.view_at(off, -32, n)`, then first_loud(x, …), last_loud(x, …)).
#
# 1. The loader autoloaded BigArray only for the as_* spellings, so `.size` on a view_at result raised
#    "undefined method 'size' for BigArray". view_at now loads BigArray too.
# 2. The WIRE pass that drops a repeated w_check_array_ebits replaced it with the guard's INPUT. For a BigArray the
#    guard returns a typed-array view, not its input, so every typed call after the first received the raw BigArray
#    and read "typed array of size 0". The repeat now reuses the first guard's result.

-> check(name, got, want)
  if got == want
    << "PASS " + name
  else
    << "FAIL " + name + " got " + got.to_s() + " want " + want.to_s()
    exit 1

-> f32_sum(v, n) (f32[] i64) f64
  s = ~0.0
  i = 0
  while i < n
    s += v[i]
    i += 1
  s

-> f32_last(v, n) (f32[] i64) f64
  v[n - 1] + ~0.0

-> f32_first(v) (f32[]) f64
  v[0] + ~0.0

tmp = Tempfile.new("tungsten-mmap-view-at")
path = tmp.path
tmp.close!()
# 4 header bytes, then 1.5, 2.25 and 4.0 as little-endian IEEE singles.
raw = u8[16]
raw[0] = 82
raw[6] = 192
raw[7] = 63
raw[10] = 16
raw[11] = 64
raw[14] = 128
raw[15] = 64
File.write_bytes(path, raw)
m = File.mmap(path)
n = (m.size - 4) / 4
v = m.view_at(4, -32, n)
check("view_at size without as_*", v.size, 3)
check("first typed call", f32_sum(v, n), ~7.75)
check("second typed call, same view", f32_last(v, n), ~4.0)
check("third typed call, same view", f32_first(v), ~1.5)
check("the same function again", f32_sum(v, n), ~7.75)
m.close
File.rm(path)

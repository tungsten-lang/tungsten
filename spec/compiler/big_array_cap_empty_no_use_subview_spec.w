# spec: compiled -- interpreter: unsupported ccall 'w_big_array_new'
# The loader maps the result of `ccall` and `ccall_rawargs`, not of
# `ccall_nobox`, so the seed below does not schedule BigArray. Only the exact
# w_big_array_subview hook can.

-> check(name, got, expected)
  if got != expected
    << "FAIL [name]: got=[got] expected=[expected]"
    exit(1)

base = ccall_nobox("w_big_array_new", 65 ## i64, 8 ## i64)
zero = 0 ## i64
value = ccall_rawargs("w_big_array_subview", base, zero, zero)
check("subview.cap", value.cap, 0)
check("subview.empty", value.empty?, true)
<< "big-array no-use subview: ok"

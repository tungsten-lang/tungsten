# spec: compiled -- interpreter: unsupported ccall 'w_big_array_new'
# The loader maps the result of `ccall` and `ccall_rawargs`, not of
# `ccall_nobox`, so the seed below does not schedule BigArray. Only the exact
# w_big_array_view_range hook can.

-> check(name, got, expected)
  if got != expected
    << "FAIL [name]: got=[got] expected=[expected]"
    exit(1)

base = ccall_nobox("w_big_array_new", 65 ## i64, 8 ## i64)
# Two nil bounds, exclusive: the whole eight-element seed. The address in `base`
# is a machine integer, so every argument is passed raw.
nothing = 0 ## i64
yes = 2 ## i64
value = ccall_rawargs("w_big_array_view_range", base, nothing, nothing, yes)
check("range.cap", value.cap, 8)
check("range.empty", value.empty?, false)
<< "big-array no-use range: ok"

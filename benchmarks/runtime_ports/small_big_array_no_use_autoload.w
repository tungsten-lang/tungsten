# spec: compiled -- interpreter: 'size' takes 0 arguments, got 3
# No `use` directives: this pins loader coverage for runtime-created receivers
# whose class is visible only in a low-level C factory name, plus ordinary
# constructor paths whose ClassRef already triggers core/tungsten autoload.

-> check(name, got, expected)
  if got != expected
    << "FAIL [name]: got=[got] expected=[expected]"
    exit(1)

# Arguments a method does not take are an error, on a receiver of any origin.
-> rejects_arguments(name, message)
  begin
    yield
    check(name, "no error", message)
  rescue err
    check(name, err.to_s().include?(message), true)

small_ebits = 8 ## i64
small_size = 7 ## i64
null_ptr = 0 ## i64
small_from_c = ccall_rawargs("w_small_array_new", small_ebits, small_size, null_ptr)
check("ccall.small.size", small_from_c.size, 7)
check("ccall.small.cap", small_from_c.cap, 7)
check("ccall.small.empty", small_from_c.empty?, false)
rejects_arguments("ccall.small.extra", "'size' takes 0 arguments, got 3") ->
  small_from_c.size(1, 2, 3)

big_ebits = 65 ## i64
big_size = 140_737_488_355_328 ## i64
big_from_c = ccall_rawargs("w_big_array_view", null_ptr, big_ebits, big_size)
check("ccall.big.size-overflow", big_from_c.size, 140_737_488_355_328)
rejects_arguments("ccall.big.extra", "'size' takes 0 arguments, got 3") ->
  big_from_c.size(1, 2, 3)

small_from_constructor = SmallArray.new(:u8, 7)
check("constructor.small.size", small_from_constructor.size, 7)
check("constructor.small.cap", small_from_constructor.cap, 7)
check("constructor.small.empty", small_from_constructor.empty?, false)

big_from_constructor = BigArray.new(:w64, 7)
check("constructor.big.size", big_from_constructor.size, 7)

<< "autoload: ok (no-use ccall factories and SmallArray/BigArray constructors)"

# spec: compiled -- interpreter: unsupported ccall 'w_array_new_empty'
# Deliberately no `use`, literal, typed-array syntax, or argv: exact native
# factory return-type hooks must schedule Array on their own.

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

empty = ccall("w_array_new_empty")
check("ccall.size", empty.size, 0)
check("ccall.cap", empty.cap, 8)
check("ccall.empty", empty.empty?, true)
check("ccall.first", empty.first, nil)
check("ccall.last", empty.last, nil)

ebits = 8 ## i64
length = 3 ## i64
zeros = ccall_rawargs("w_array_zeros", ebits, length)
check("raw.size", zeros.size, 3)
check("raw.cap", zeros.cap, 3)
check("raw.empty", zeros.empty?, false)
check("raw.first", zeros.first, 0)
check("raw.last", zeros.last, 0)
rejects_arguments("raw.last.extra", "'last' takes 0 arguments, got 3") ->
  zeros.last(1, 2, 3)

<< "autoload.factories: ok"

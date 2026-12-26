# spec: interpreter
# Candidate tree-walker smoke. No explicit core imports: primitive runtime-class
# lookup must autoload Float and BigInt after their native identity ICs vanish.

-> fail(name, got, expected)
  << "FAIL interpreter [name] got=[got] expected=[expected]"
  exit(1)

# Surplus arguments are an error on both engines (E_LOWER_ARITY at compile
# time where the callee is known; the interpreter raises at the call).
-> surplus_rejected?(f)
  begin
    f.call
    false
  rescue surplus_error
    true

-> check_bits(name, got, expected)
  got_bits = wvalue_bits(got)
  expected_bits = wvalue_bits(expected)
  if got_bits != expected_bits
    fail(name, got_bits, expected_bits)

float_value = ~1.5
check_bits("Float plain", float_value.to_f, float_value)
check_bits("Float surplus rejected", surplus_rejected?(->() float_value.to_f(1, 2, 3)), true)

bigint_value = 18_446_744_073_709_551_617
check_bits("BigInt plain", bigint_value.to_i, bigint_value)
check_bits("BigInt surplus rejected", surplus_rejected?(->() bigint_value.to_i(1, 2, 3)), true)

# These bodies take no block, so a trailing block iterates the result, as in
# compiled code, and neither a Float nor a BigInt has an each.
[float_value, bigint_value].each -> (value)
  block_error = nil
  begin
    if type(value) == "Float"
      value.to_f -> (ignored)
        fail("Float trailing block", "called", "not called")
    else
      value.to_i -> (ignored)
        fail("BigInt trailing block", "called", "not called")
  rescue error
    block_error = error.to_s
  expected = "undefined method 'each' for " + type(value)
  if block_error == nil || !block_error.include?(expected)
    fail("trailing block error", block_error, expected)

<< "PASS identity leaves: no-use interpreter autoload, receiver identity, surplus args, and block handling"

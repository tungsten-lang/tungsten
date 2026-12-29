# Direct, boxed runtime operations shared by lowering, escape analysis,
# temporary ownership and WIRE verification. Absence means unknown. In
# particular, a mutating helper must never inherit the arithmetic contract
# just because its name has the same prefix.
-> integer_runtime_call(op, guard, fallback)
  {arity: 2, op: op, guard: guard, fallback: fallback, allocates: :may, noescape: true, result: :integer_temp}

-> init_runtime_calls
  calls = {}
  calls["w_bigint_add"] = integer_runtime_call(:PLUS, :integers, "w_add")
  calls["w_bigint_sub"] = integer_runtime_call(:MINUS, :integers, "w_sub")
  calls["w_bigint_div"] = integer_runtime_call(:SLASH, :integers, "w_div")
  calls["w_bigint_mod"] = integer_runtime_call(:PERCENT, :integers, "w_mod")
  calls["w_bigint_mul_builtin_exact"] = integer_runtime_call(:STAR, :two_heap_bigints, "w_mul")
  calls["w_bigint_shl"] = integer_runtime_call(:LSHIFT, :runtime_checked, "w_bit_shl")
  calls["w_bigint_shr"] = integer_runtime_call(:RSHIFT, :runtime_checked, "w_bit_shr")
  limb = integer_runtime_call(:LSHIFT, :literal_count, "w_bigint_shl")
  limb[:min_count] = 1
  limb[:max_count] = 63
  calls["w_bigint_shl_limb"] = limb
  # A clear returns the receiver. Neither its argument nor its result
  # is an independent temporary. Keep dynamic fallback effects visible.
  calls["w_strbuf_clear"] = {arity: 1, result: :receiver, impure: true}
  calls["w_strbuf_size"] = {arity: 1, result: :value}
  calls

runtime_calls = init_runtime_calls()

-> runtime_call_contract(name)
  runtime_calls[name]

-> runtime_call_set(field, value, result)
  runtime_calls.keys().each ->(name)
    result[name] = true if runtime_calls[name][field] == value
  result

# Only exact, non-mutating arithmetic entries belong in this map.
# Shift specializations have their own guard and fallback below.
-> init_integer_direct_entries
  by_op = {}
  runtime_calls.keys().each ->(name)
    spec = runtime_calls[name]
    if spec[:guard] == :integers
      by_op[spec[:op]] = name
  by_op

integer_direct_entries = init_integer_direct_entries()

-> runtime_specialization_valid?(spec, op, count)
  return false if spec == nil || op != spec[:op]
  if spec[:guard] == :literal_count
    return count != nil && count >= spec[:min_count] && count <= spec[:max_count]
  spec[:guard] == :runtime_checked

# Caller proves the built-in binding and the receiver type. Only a
# literal count in range discharges the limb worker's other precondition.
-> bigint_shift_entry(op, count)
  name = op == :RSHIFT ? "w_bigint_shr" : "w_bigint_shl_limb"
  spec = runtime_calls[name]
  return name if runtime_specialization_valid?(spec, op, count)
  fallback = spec[:fallback]
  raise "invalid shift specialization" if !runtime_specialization_valid?(runtime_calls[fallback], op, count)
  fallback

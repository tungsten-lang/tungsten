# spec: compiled -- interpreter: Undefined method 'ccall_rawargs'
use ../../compiler/lib/content_hash

-> check(name, got, want)
  if got != want
    << "FAIL content hash " + name + " got=" + got + " want=" + want
    exit(1)
  << "PASS content hash " + name

-> encoded(value, temp_map)
  buf = StringBuffer(32)
  encode_val(buf, value, temp_map)
  buf.to_s()

-> encoded_instruction(inst)
  buf = StringBuffer(128)
  temp_map = ccall_rawargs("w_content_temp_map_new", 64, 0)
  encode_inst(inst, buf, temp_map, {}, {}, {string_index: {}}, "__self", {})
  buf.to_s()

+ PercentText
  -> to_s
    "%custom"

temps = ccall_rawargs("w_content_temp_map_new", 64, 0)
check("temp first", encoded("%t42", temps), "t0,")
check("temp repeat", encoded("%t42", temps), "t0,")
check("literal string", encoded("literal", temps), "lliteral,")
check("empty string", encoded("", temps), "l,")
check("integer fallback", encoded(17, temps), "l17,")
check("symbol fallback", encoded(:alpha, temps), "lalpha,")
check("custom percent fallback", encoded(PercentText.new(), temps), "t1,")

# Recycling changes allocation/release semantics, so two otherwise identical
# constructor bodies must not content-collapse across that boundary.
plain_ctor = wire_instruction({
  op: :call_method_i64,
  temp: "%result",
  receiver: "%klass",
  method_name_val: "0",
  args: ["%arg"],
  construct_class: "HashPoint",
  construct_fn: "__w_HashPoint_new__a2"
})
recycled_ctor = wire_clone_instruction(plain_ctor)
wire_set(recycled_ctor, :construct_recycle, true)
plain_encoding = encoded_instruction(plain_ctor)
recycled_encoding = encoded_instruction(recycled_ctor)
if plain_encoding == recycled_encoding || !recycled_encoding.include?(":recycle")
  << "FAIL content hash constructor recycle identity"
  exit(1)
<< "PASS content hash constructor recycle identity"

# Two instructions that differ in any one field must encode differently,
# whether they have a hand-written arm or are encoded field by field.
-> check_differs(name, inst, field, value)
  other = wire_clone_instruction(inst)
  wire_set(other, field, value)
  if encoded_instruction(inst) == encoded_instruction(other)
    << "FAIL content hash ignores " + name
    exit(1)
  << "PASS content hash reads " + name

memo = wire_instruction({op: :memo_call2_i64, temp: "%t1", table: "%t0", fn_name: "__w_plus", args: ["%x", "%y"]})
check_differs("memoized callee", memo, :fn_name, "__w_times")
check_differs("memoized arguments", memo, :args, wire_sequence(["%x", "%x"]))
check_differs("memo table", wire_instruction({op: :load_memo_ptr, temp: "%t0", global: "@memo_a"}), :global, "@memo_b")
check_differs("unboxed operand", wire_instruction({op: :nanunbox_int, temp: "%t2", temp_shl: "%t1", boxed: "1"}), :boxed, "2")
check_differs("i128 arguments", wire_instruction({op: :call_direct_i128, temp: "%t1", name: "f", args: ["1"]}), :args, wire_sequence(["2"]))
check_differs("registered method", wire_instruction({op: :class_add_method, class_temp: "%t0", fn_name: "__w_a", arity: 0}), :fn_name, "__w_b")
check_differs("string without text", wire_instruction({op: :string_i64, temp: "%t0", string_id: 1}), :string_id, 2)
check_differs("unknown branch target", wire_instruction({op: :br, label: "a"}), :label, "b")
check_differs("field added after construction", wire_instruction({op: :load_memo_ptr, temp: "%t0", global: "@memo_a"}), :some_new_field, 1)

# Inlining can leave a caller with exactly the body and ABI of the
# required runtime helper. Synthetic wrappers still look it up by name.
helper = {name: "__w___bigint_mul1_16_raw", source_class: nil, source_method: "__bigint_mul1_16_raw"}
caller = {name: "__w_BigInt_product", source_class: "BigInt", source_method: "product"}
other = {name: "__w_BigInt_copy", source_class: "BigInt", source_method: "copy"}
body = "same body"
key = content_hash_salted_content(helper, nil, body)
raise "lost source identity" if key == content_hash_salted_content(caller, nil, body)
check("ordinary duplicates still merge", content_hash_salted_content(caller, nil, body), content_hash_salted_content(other, nil, body))

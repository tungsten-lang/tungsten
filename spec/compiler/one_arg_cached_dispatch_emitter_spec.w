# spec: compiled -- interpreter: unsupported ccall_nobox 'w_is_wire_extern'
# Structural coverage for production scalar dispatch lowering. These checks
# cover the exact-source proof bits set by lowering: selected argc-one and
# argc-two calls use scalar helpers and need no scratch, while otherwise-
# identical unproven calls retain the generic ABI.

use ../../compiler/lib/emitter

-> check(name, condition)
  if !condition
    << "FAIL one-argument cached dispatch emitter: " + name
    exit(1)
  << "PASS one-argument cached dispatch emitter " + name

zero_inst = wire_instruction({
  op: :call_method_i64,
  temp: "%zero",
  temp_args_val: "%zero.args",
  receiver: "%recv",
  method_name_val: "%name",
  args: [],
  ic_id: 10,
  src_line: nil,
  src_col: nil
})
one_inst = wire_instruction({
  op: :call_method_i64,
  temp: "%one",
  temp_args_val: "%one.args",
  receiver: "%recv",
  method_name_val: "%name",
  args: ["%arg"],
  scalar_source_argc1: true,
  ic_id: 11,
  src_line: nil,
  src_col: nil
})
generic_one_inst = wire_instruction({
  op: :call_method_i64,
  temp: "%generic.one",
  temp_args_val: "%generic.one.args",
  receiver: "%recv",
  method_name_val: "%name",
  args: ["%arg"],
  scalar_source_argc1: false,
  ic_id: 14,
  src_line: nil,
  src_col: nil
})
two_inst = wire_instruction({
  op: :call_method_i64,
  temp: "%two",
  temp_args_val: "%two.args",
  receiver: "%recv",
  method_name_val: "%name",
  args: ["%arg0", "%arg1"],
  scalar_source_argc2: true,
  ic_id: 12,
  src_line: nil,
  src_col: nil
})
generic_two_inst = wire_instruction({
  op: :call_method_i64,
  temp: "%generic.two",
  temp_args_val: "%generic.two.args",
  receiver: "%recv",
  method_name_val: "%name",
  args: ["%arg0", "%arg1"],
  scalar_source_argc2: false,
  ic_id: 15,
  src_line: nil,
  src_col: nil
})

# Fixed offsets must agree with named reads even for a sparse Hash.
check("late slot", ccall_rawargs("w_wire_slot_load", one_inst, WIRE_SLOT_CALL_METHOD_I64_TEMP) == "%one")
check("omitted slot", ccall_rawargs("w_wire_slot_load", one_inst, WIRE_SLOT_CALL_METHOD_I64_DEVIRT_FN) == nil)
extra = wire_instruction({op: :add_i64, temp: "%sum", audit: 17, rhs: "%r"})
check("extra metadata", wire_get(extra, :audit) == 17 && wire_kind(extra) == :add_i64)
check("leading hole", ccall_rawargs("w_wire_slot_load", extra, WIRE_SLOT_ADD_I64_LHS) == nil)
check("metadata cannot shift slots", ccall_rawargs("w_wire_slot_load", extra, WIRE_SLOT_ADD_I64_RHS) == "%r")
wire_set(extra, :lhs, "%l")
check("late store", ccall_rawargs("w_wire_slot_load", extra, WIRE_SLOT_ADD_I64_LHS) == "%l")

decls = declare_runtime()
check("runtime declaration",
      decls.include?("declare i64 @w_method_call_pic_1(i64, i64, i64, ptr)"))
check("argc-two runtime declaration",
      decls.include?("declare i64 @w_method_call_pic_2(i64, i64, i64, i64, ptr)"))
check("argc-one-any runtime declaration",
      decls.include?("declare i64 @w_method_call_pic_1_any(i64, i64, i64, ptr)"))
check("argc-two-any runtime declaration",
      decls.include?("declare i64 @w_method_call_pic_2_any(i64, i64, i64, i64, ptr)"))
check("argc-three-any runtime declaration",
      decls.include?("declare i64 @w_method_call_pic_3_any(i64, i64, i64, i64, i64, ptr)"))

# Static slab WValues carry only identity. Runtime aliases may cache length,
# and the runtime masks that optional field for equality and hashing.
slab = build_string_wvalues([{id: 1, text: "has_key?"}])
expected_slab_wvalue = w_tag_stringsym + 12 + 16
check("static slab identity", slab[:wvalues][1] == expected_slab_wvalue)

zero_fns = runtime_fns_for_inst(zero_inst)
one_fns = runtime_fns_for_inst(one_inst)
two_fns = runtime_fns_for_inst(two_inst)
generic_two_fns = runtime_fns_for_inst(generic_two_inst)
generic_one_fns = runtime_fns_for_inst(generic_one_inst)
check("zero declaration selection",
      zero_fns.size() == 1 && zero_fns[0] == "w_method_call_pic_0")
check("one declaration selection",
      one_fns.size() == 1 && one_fns[0] == "w_method_call_pic_1")
check("unproven argc-one declaration uses register-passing any helper",
      generic_one_fns.size() == 1 && generic_one_fns[0] == "w_method_call_pic_1_any")
check("two declaration selection",
      two_fns.size() == 1 && two_fns[0] == "w_method_call_pic_2")
check("unproven argc-two declaration uses register-passing any helper",
      generic_two_fns.size() == 1 && generic_two_fns[0] == "w_method_call_pic_2_any")

one_ir = render_instruction(one_inst, nil, {}, nil, "")
check("argc-one helper call", one_ir.include?("@w_method_call_pic_1("))
check("argc-one generic count zero", !one_ir.include?("@w_method_call_cached("))
check("argc-one zero-helper count zero", !one_ir.include?("@w_method_call_pic_0("))
check("argument travels directly", one_ir.include?(", i64 %arg, ptr %one.ic)"))
check("argc-one first-store count zero", !one_ir.include?("store i64"))
check("argc-one scratch reference count zero", !one_ir.include?("%__mcall_args"))

generic_one_ir = render_instruction(generic_one_inst, nil, {}, nil, "")
check("unproven argc-one uses _1_any", generic_one_ir.include?("@w_method_call_pic_1_any("))
check("unproven argc-one omits source helper", !generic_one_ir.include?("@w_method_call_pic_1("))
check("unproven argc-one avoids stack spill", !generic_one_ir.include?("%__mcall_args"))

two_ir = render_instruction(two_inst, nil, {}, nil, "")
check("argc-two helper call", two_ir.include?("@w_method_call_pic_2("))
check("argc-two generic count zero", !two_ir.include?("@w_method_call_cached("))
check("argc-two direct first argument", two_ir.include?(", i64 %arg0, i64 %arg1, ptr %two.ic)"))
check("argc-two stores zero", !two_ir.include?("store i64"))
check("argc-two scratch reference zero", !two_ir.include?("%__mcall_args"))

generic_two_ir = render_instruction(generic_two_inst, nil, {}, nil, "")
check("unproven argc-two uses _2_any", generic_two_ir.include?("@w_method_call_pic_2_any("))
check("unproven argc-two omits source helper", !generic_two_ir.include?("@w_method_call_pic_2("))
check("unproven argc-two avoids stack spill", !generic_two_ir.include?("%__mcall_args"))

generic_three_inst = wire_instruction({
  op: :call_method_i64,
  temp: "%three_any",
  temp_args_val: "%three_any.args",
  receiver: "%recv",
  method_name_val: "%name",
  args: ["%a0", "%a1", "%a2"],
  scalar_source_argc1: false,
  scalar_source_argc2: false,
  ic_id: 16,
  src_line: nil,
  src_col: nil
})
generic_three_ir = render_instruction(generic_three_inst, nil, {}, nil, "")
check("argc-three uses _3_any", generic_three_ir.include?("@w_method_call_pic_3_any("))
check("argc-three avoids stack spill", !generic_three_ir.include?("%__mcall_args"))

generic_four_inst = wire_instruction({
  op: :call_method_i64,
  temp: "%four_any",
  temp_args_val: "%four_any.args",
  receiver: "%recv",
  method_name_val: "%name",
  args: ["%a0", "%a1", "%a2", "%a3"],
  scalar_source_argc1: false,
  scalar_source_argc2: false,
  ic_id: 17,
  src_line: nil,
  src_col: nil
})
generic_four_ir = render_instruction(generic_four_inst, nil, {}, nil, "")
check("argc-four uses generic vector helper", generic_four_ir.include?("@w_method_call_cached("))
check("argc-four stores args in scratch array", generic_four_ir.include?("store i64 %a0, ptr %__mcall_args"))

one_function = {
  name: "one_only",
  return_type: "i64",
  params: [],
  blocks: [
    {
      label: "entry",
      instructions: [one_inst, wire_instruction({op: :ret_i64, value: "%one"})]
    }
  ],
  var_slots: nil,
  var_slot_types: nil,
  promoted_vars: nil,
  fp_flags: ""
}
one_function_ir = emit_function(one_function, nil, nil, {}, false, "", nil)
check("one helper for one dynamic call",
      one_function_ir.split("@w_method_call_pic_1(").size() == 2)
check("function generic argc-one count zero",
      one_function_ir.split("@w_method_call_cached(").size() == 1)
check("function first-argument store count zero",
      !one_function_ir.include?("store i64 %arg, ptr %__mcall_args"))
check("one-only function scratch-alloca count zero",
      one_function_ir.split("%__mcall_args = alloca i64").size() == 1)

two_function = {
  name: "two_only",
  return_type: "i64",
  params: [],
  blocks: [
    {
      label: "entry",
      instructions: [two_inst, wire_instruction({op: :ret_i64, value: "%two"})]
    }
  ],
  var_slots: nil,
  var_slot_types: nil,
  promoted_vars: nil,
  fp_flags: ""
}
two_function_ir = emit_function(two_function, nil, nil, {}, false, "", nil)
check("arity-two helper emitted exactly once",
      two_function_ir.split("@w_method_call_pic_2(").size() == 2)
check("arity-two scratch alloca count zero",
      two_function_ir.split("%__mcall_args = alloca i64").size() == 1)

located_one = wire_instruction({
  op: :call_method_i64,
  temp: "%located",
  temp_args_val: "%located.args",
  receiver: "%recv",
  method_name_val: "%name",
  args: ["%arg"],
  scalar_source_argc1: true,
  ic_id: 13,
  src_line: 101,
  src_col: 7
})
located_ir = render_instruction(located_one, nil, {}, nil, "")
check("located call remains notail", located_ir.include?("= notail call i64 @w_method_call_pic_1("))
check("located call retains return label", located_ir.include?("cs.13.ret:"))

# The second way can miss independently. Both physical addresses should
# report the same source coordinates, with just one blockaddress label.
sites = []
files = {}
names = []
record_call_site_for_inst(located_one, "send", "cache.w", sites, files, names, true, true)
table = emit_call_site_table({}, {sites: sites, files: files, file_list: names}, true)
check("two cache locations", table.include?("@__w_ic_site_sparse_count = constant i32 2"))
check("primary miss location", table.include?("i32 13, i32 0, i32 101, i32 7"))
check("secondary miss location", table.include?("i32 14, i32 0, i32 101, i32 7"))
check("one return address", table.split("blockaddress(@send, %cs.13.ret)").size() == 2)

<< "PASS one-argument cached dispatch emitter"

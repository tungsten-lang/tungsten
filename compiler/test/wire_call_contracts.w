# Direct unit contract for emitter.w's pre-render WIRE verifier.

use ../lib/wire
use ../lib/emitter

fn wire_test_module(instructions)
  {functions: [{name: "wire_test", blocks: [{instructions: instructions}]}]}

same = [
  wire_instruction({op: :call_direct_i64, name: "w_demo", args: ["1"]}),
  wire_instruction({op: :call_direct_i64, name: "w_demo", args: ["2"], arg_types: ["i64"]})
]
if verify_wire_call_contracts(wire_test_module(same)) != nil
  raise "equal WIRE call contracts were rejected"

different_arity = [
  wire_instruction({op: :call_direct_i64, name: "w_demo", args: ["1"]}),
  wire_instruction({op: :call_direct_i64, name: "w_demo", args: ["1", "2"]})
]
arity_error = verify_wire_call_contracts(wire_test_module(different_arity))
if arity_error == nil || arity_error.index("i64(i64)") == nil || arity_error.index("i64(i64,i64)") == nil
  raise "WIRE arity mismatch was not diagnosed"

different_return = [
  wire_instruction({op: :call_direct_i64, name: "w_demo", args: ["1"]}),
  wire_instruction({op: :call_direct_void, name: "w_demo", args: ["1"]})
]
return_error = verify_wire_call_contracts(wire_test_module(different_return))
if return_error == nil || return_error.index("i64(i64)") == nil || return_error.index("void(i64)") == nil
  raise "WIRE return mismatch was not diagnosed"


# A single use must agree with the runtime even if there is no other
# call in the module with which to compare it.
bad = wire_instruction({op: :call_direct_i64, name: "w_bigint_shl_limb", args: ["1"]})
err = verify_wire_call_contracts(wire_test_module([bad]))
if err == nil || err.index("w_bigint_shl_limb") == nil || err.index("i64(i64,i64)") == nil
  raise "missing first-use runtime signature check"
bad = wire_instruction({op: :call_direct_void, name: "w_strbuf_clear", args: ["1"]})
raise "discarded alias" if verify_wire_call_contracts(wire_test_module([bad])) == nil
[0, 1, 63, 64, nil].each ->(count)
  expected = (count == 1 || count == 63) ? "w_bigint_shl_limb" : "w_bigint_shl"
  raise "count guard" if bigint_shift_entry(:LSHIFT, count) != expected
  raise "wrong direction" if bigint_shift_entry(:RSHIFT, count) != "w_bigint_shr"
temps = runtime_call_set(:result, :integer_temp, {})
borrows = runtime_call_set(:noescape, true, {})
decls = declare_runtime()
temps.keys().each ->(name)
  raise "missing escape contract" if borrows[name] != true
  raise "wrong declaration" if decls.index("declare i64 @" + name + "(i64, i64)") == nil
raise "mutable call acquired temp contract" if temps["w_bigint_add_mut"] || temps["w_strbuf_clear"]
<< "wire-call-contracts: ok"

# spec: compiled -- uses actual packed WIRE handles from the frontend
use ../lib/cinder
use ../../../compiler/lib/wire_schema

-> packed_1(op, a)
  ccall_rawargs("w_wire_packed_1", ccall_nobox("w_numeric_to_i64", wire_schema_kind_id(op)), a)

-> packed_2(op, a, b)
  ccall_rawargs("w_wire_packed_2", ccall_nobox("w_numeric_to_i64", wire_schema_kind_id(op)), a, b)

-> packed_3(op, a, b, c)
  ccall_rawargs("w_wire_packed_3", ccall_nobox("w_numeric_to_i64", wire_schema_kind_id(op)), a, b, c)

insts = [packed_1(:alloca_i64, "%vs.1"), packed_2(:store_i64, "%vs.1", "%.x"), packed_2(:load_i64, "%vs.1", "%x"),
         packed_3(:mul_i64, "%x", "%.y", "%p"), packed_3(:add_i64, "%p", "-7", "%r"), packed_2(:ret_i64, nil, "%r")]
f = {raw_i64_signature: true, raw_return_type: :i64, name: "product", params: ["x", "y"], blocks: [{instructions: insts}]}
ir = "define i64 @product(i64 %.x, i64 %.y) {\nentry:\n  %p = mul i64 %.x, %.y\n  %r = add i64 %p, -7\n  ret i64 %r\n}\n"
cfg = CinderOptConfig.new(3)
writer = cinder_compile_wire_leaf_a64(f, wire_kind_symbols, cfg)
raise "did not compile packed leaf" if writer == nil || writer.sym_map["_product"] == nil
expected = cinder_compile_ll_a64(ir, true, cfg).text
code = writer.text
raise "wrong code size" if code.len == 0 || code.len != expected.len
i = 0
while i < code.len
  raise "mismatching instruction" if code.read_u32_le(i) != expected.read_u32_le(i)
  i += 4
insts[1] = packed_2(:store_i64, "%external", "%.x")
raise "unsafe external store" if cinder_wire_leaf(f, wire_kind_symbols) != nil
insts[1] = packed_2(:load_i64, "%vs.1", "%bad")
raise "uninitialized slot" if cinder_wire_leaf(f, wire_kind_symbols) != nil
insts[1] = packed_2(:ret_i64, nil, "%.y")
raise "early return" if cinder_wire_leaf(f, wire_kind_symbols) != nil
<< "PASS direct packed WIRE code generation"

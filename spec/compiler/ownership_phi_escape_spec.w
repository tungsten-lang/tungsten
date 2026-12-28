# spec: compiled -- interpreter: unsupported ccall_nobox 'w_is_wire_extern'
# Regression coverage for the ownership pass's single-scan phi handling.
# WIRE phi operands are flat value/label pairs. Every incoming value and the
# result must be conservatively escaped in that scan, including values flowing
# through another phi and values arriving on loop backedges.

use ../../compiler/lib/ownership

-> check_escaped(escaped, name)
  if escaped[name] != true
    << "FAIL ownership phi escape: " + name
    exit(1)
  << "PASS ownership phi escape " + name

func = {
  name: "ownership_phi_shapes",
  params: ["cond"],
  blocks: [
    {
      label: "entry",
      instructions: [
        wire_instruction({op: :const_float, temp: "%owned", value: "1.5"}),
        wire_instruction({op: :cond_br, cond: "%cond", then_label: "left", else_label: "right"})
      ]
    },
    {
      label: "left",
      instructions: [
        wire_instruction({op: :add_i64, temp: "%left", lhs: "1", rhs: "2"}),
        wire_instruction({op: :br, label: "join"})
      ]
    },
    {
      label: "right",
      instructions: [
        wire_instruction({op: :add_i64, temp: "%right", lhs: "3", rhs: "4"}),
        wire_instruction({op: :br, label: "join"})
      ]
    },
    {
      label: "join",
      instructions: [
        wire_instruction({
          op: :phi_ssa,
          temp: "%joined",
          incoming: ["%left", "left", "%right", "right"]
        }),
        wire_instruction({op: :cond_br, cond: "%cond", then_label: "chain_left", else_label: "chain_right"})
      ]
    },
    {
      label: "chain_left",
      instructions: [
        wire_instruction({op: :br, label: "chain_join"})
      ]
    },
    {
      label: "chain_right",
      instructions: [
        wire_instruction({op: :add_i64, temp: "%late", lhs: "5", rhs: "6"}),
        wire_instruction({op: :br, label: "chain_join"})
      ]
    },
    {
      label: "chain_join",
      instructions: [
        wire_instruction({
          op: :phi_ssa,
          temp: "%chained",
          incoming: ["%joined", "chain_left", "%late", "chain_right"]
        }),
        wire_instruction({op: :br, label: "loop_header"})
      ]
    },
    {
      label: "loop_header",
      instructions: [
        wire_instruction({
          op: :phi_ssa,
          temp: "%loop_value",
          incoming: ["%chained", "chain_join", "%loop_next", "loop_body"]
        }),
        wire_instruction({op: :cond_br, cond: "%cond", then_label: "loop_body", else_label: "exit"})
      ]
    },
    {
      label: "loop_body",
      instructions: [
        wire_instruction({op: :add_i64, temp: "%loop_next", lhs: "%loop_value", rhs: "1"}),
        wire_instruction({op: :br, label: "loop_header"})
      ]
    },
    {
      label: "exit",
      instructions: [
        wire_instruction({op: :ret_i64, value: w_nil.to_s()})
      ]
    }
  ]
}

ownership_analyze(func, {})
escaped = func[:ownership][:escaped]

check_escaped(escaped, "%left")
check_escaped(escaped, "%right")
check_escaped(escaped, "%joined")
check_escaped(escaped, "%late")
check_escaped(escaped, "%chained")
check_escaped(escaped, "%loop_next")
check_escaped(escaped, "%loop_value")

if escaped["%owned"] == true
  << "FAIL ownership phi escape: unrelated producer escaped"
  exit(1)

<< "PASS ownership phi single scan"

# Lowering-emitted retention shapes: :phi_i64 carries (a_value, b_value)
# pairs rather than an incoming list, and the inline stores / cleanup /
# recycle ops retain a WValue without a runtime call the arg-escape arm
# would see. Each was a hole that let a still-live value be freed.
func2 = {
  name: "ownership_retention_shapes",
  params: [],
  blocks: [
    {
      label: "entry",
      instructions: [
        wire_instruction({op: :call_direct_i64, temp: "%owned2", name: "w_hash_new", args: []}),
        wire_instruction({op: :phi_i64, temp: "%merged", a_value: "%pa", a_label: "left", b_value: "%pb", b_label: "right"}),
        wire_instruction({op: :store_cvar, cvar_key: "@@cache", value: "%cv"}),
        wire_instruction({op: :view_store_field, temp: "%vs", ptr: "%self", value: "%vf"}),
        wire_instruction({op: :store_memo_ptr, value: "%memo", global: "g"}),
        wire_instruction({op: :class_store, value: "%cls", class_name: "C"}),
        wire_instruction({op: :small_array_set_inline, temp: "%s1", arr: "%arr", idx: "0", value: "%sav"}),
        wire_instruction({op: :typed_array_set_inline, temp: "%s2", arr: "%arr", idx: "0", value: "%tav"}),
        wire_instruction({op: :typed_array_compound_op_inline, temp: "%s3", arr: "%arr", idx: "0", value: "%tcv"}),
        wire_instruction({op: :bool_array_set_inline, temp: "%s4", arr: "%arr", idx: "0", val: "%bav"}),
        wire_instruction({op: :bool_array_set_byte_inline, temp: "%s5", arr: "%arr", idx: "0", val: "%bbv"}),
        wire_instruction({op: :cleanup_push_hash, value: "%cph"}),
        wire_instruction({op: :call_recycle_hash, value: "%crh"}),
        wire_instruction({op: :call_direct_ptr, temp: "%p1", name: "w_x", args: ["%parg"]}),
        wire_instruction({op: :ret_i64, value: w_nil.to_s()})
      ]
    }
  ]
}

ownership_analyze(func2, {})
escaped2 = func2[:ownership][:escaped]

check_escaped(escaped2, "%merged")
check_escaped(escaped2, "%pa")
check_escaped(escaped2, "%pb")
check_escaped(escaped2, "%cv")
check_escaped(escaped2, "%vf")
check_escaped(escaped2, "%memo")
check_escaped(escaped2, "%cls")
check_escaped(escaped2, "%sav")
check_escaped(escaped2, "%tav")
check_escaped(escaped2, "%tcv")
check_escaped(escaped2, "%bav")
check_escaped(escaped2, "%bbv")
check_escaped(escaped2, "%cph")
check_escaped(escaped2, "%crh")
check_escaped(escaped2, "%parg")

if escaped2["%owned2"] == true
  << "FAIL ownership retention shapes: unrelated producer escaped"
  exit(1)

<< "PASS ownership retention shapes"

# A guarded source constructor gets a matching pool release only after the
# same ownership proof has established that its result does not escape. Other
# heap producers retain the generic release operation.
construct_inst = wire_instruction({
  op: :call_method_i64,
  temp: "%object",
  receiver: "%klass",
  method_name_val: "0",
  args: [],
  construct_class: "OwnedPoint",
  construct_fn: "__w_OwnedPoint_new__a3"
})
object_release = release_dead_producer("%object", {
  class: "OwnedPoint",
  instruction: construct_inst
})
if wire_kind(object_release) != :recycle_object || wire_get(object_release, :value) != "%object"
  << "FAIL ownership object release: missing recycle operation"
  exit(1)
if wire_get(construct_inst, :construct_recycle) != true
  << "FAIL ownership object release: allocation arm was not marked"
  exit(1)

ordinary_inst = wire_instruction({op: :call_direct_i64, temp: "%hash", name: "w_hash_new", args: []})
ordinary_release = release_dead_producer("%hash", {class: nil, instruction: ordinary_inst})
if wire_kind(ordinary_release) != :free_value || wire_get(ordinary_release, :value) != "%hash"
  << "FAIL ownership object release: generic producer changed release kind"
  exit(1)

<< "PASS ownership object recycler selection"

# A promoted borrow may cross a jump, but a release cannot follow it
# across a path that might skip or repeat the last read.
branch_ctx = {cfg: {preds: [[], [0], [0], [1, 2]]}}
read_at_join = (3 << 20) + 1
if !owned_slot_protect_read?(branch_ctx, [[0, 0]], 1, read_at_join, {}, false)
  raise "an earlier store cannot invalidate a borrowed load"
if owned_slot_protect_read?(branch_ctx, [[1, 0]], 1, read_at_join, {}, false)
  raise "a store on one arm may invalidate a borrowed load"
loop_ctx = {cfg: {preds: [[], [0, 1]]}}
if owned_slot_protect_read?(loop_ctx, [[1, 2]], 1, (1 << 20) + 1, {}, false)
  raise "a store after the read can precede it on the next iteration"
delays = {}
if !owned_slot_protect_read?({}, [[0, 2], [0, 5]], 1, 7, delays, false) || !owned_slot_protect_read?({}, [[0, 2]], 1, 4, delays, false)
  raise "a local release can follow the last read"
if delays[2] != 7 || delays[5] != nil
  raise "only the first overwrite should wait for the last read"
if owned_slot_protect_read?({}, [[0, 2]], 1, 4, {}, true)
  raise "a return cannot transfer the value of an overwritten slot"
<< "PASS ownership borrow lifetimes"

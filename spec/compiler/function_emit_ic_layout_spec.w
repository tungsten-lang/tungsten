# spec: compiled -- packed WIRE inspection uses native intrinsics
use ../../compiler/lib/emitter

-> dispatch_fixture(first, middle, last, target = nil)
  calls = []
  slots = [first, middle, last]
  i = 0
  while i < slots.size
    calls.push(wire_make_call_method_i64([], nil, nil, target != nil ? "Widget" : nil,
      target, slots[i], "0", "%.value", nil, nil, nil, nil, "%r" + i.to_s, "%args" + i.to_s))
    i += 1
  calls.push(wire_make_ret_i64(nil, "%r2"))
  {name: "cached_dispatch_fixture", params: ["value"], return_type: "i64",
   source_path: "fixture.w", blocks: [{label: "entry", instructions: calls}]}

-> render_dispatch_fixture(bucket, f)
  emit_function_with_cache(f, nil, {}, {}, false, "", nil, true, false, false, bucket, false)

bucket = {scope: :library, library_paths: {"fixture.w": true}, functions: {}}
original = render_dispatch_fixture(bucket, dispatch_fixture(1, 2, 4))
shifted = render_dispatch_fixture(bucket, dispatch_fixture(1, 3, 4))
raise "missing explicit thread-local address" unless original.include?("%r1.tls = call ptr @llvm.threadlocal.address.p0(ptr @.ic)")
raise "stale dispatch slot reused" unless original.include?("ptr %r1.tls, i64 2\n") && shifted.include?("ptr %r1.tls, i64 3\n")
raise "old slot remained in the rendered body" if shifted.include?("ptr %r1.tls, i64 2\n")
hits = function_emit_cache_state[:hits]
again = render_dispatch_fixture(bucket, dispatch_fixture(1, 3, 4))
raise "unchanged layout missed the cache" unless again == shifted && function_emit_cache_state[:hits] == hits + 1
<< "PASS cached LLVM follows the current dispatch layout"

# In a recursive group the caller may retain its own symbol even
# when another member gets a new compact name.
-> direct_fixture(target)
  calls = [
    wire_make_call_direct_i64(nil, [], nil, nil, target, nil, nil, "%r"),
    wire_make_ret_i64(nil, "%r")
  ]
  {name: "recursive_caller", params: [], return_type: "i64",
   source_path: "fixture.w", blocks: [{label: "entry", instructions: calls}]}

first = render_dispatch_fixture(bucket, direct_fixture("__wy_12345678"))
second = render_dispatch_fixture(bucket, direct_fixture("__wy_87654321"))
raise "stale compact callee reused" unless first.include?("@__wy_12345678(") && second.include?("@__wy_87654321(")
hits = function_emit_cache_state[:hits]
again = render_dispatch_fixture(bucket, direct_fixture("__wy_87654321"))
raise "unchanged callee missed the cache" unless again == second && function_emit_cache_state[:hits] == hits + 1
<< "PASS cached LLVM follows the current direct callee"

changed = render_dispatch_fixture(bucket, dispatch_fixture(1, 3, 4, "widget_method"))
raise "stale devirtualized target" unless changed.include?("@widget_method(")
<< "PASS cached LLVM follows the current guarded callee"

# spec: compiled -- inspect the ARM64 native runtime archive and its LTO imports
use ../lib/cinder

# Model a generated wrapper, private inline helper, named TLS descriptor
# and out-of-line fallback. None of the helper names are stable ABI.
IMPORT_RUNTIME = <<~LLVM
@__w_rt_bigint_cache = internal thread_local global [9 x i64] zeroinitializer, align 8
declare ptr @llvm.threadlocal.address.p0(ptr)
declare ptr @malloc(i64)
define internal i64 @slow(i64 %x) noinline {
  %v = add i64 %x, 7
  ret i64 %v
}
define internal i64 @helper(i64 %x) #2 {
  %p = call ptr @llvm.threadlocal.address.p0(ptr @__w_rt_bigint_cache)
  %v = load i64, ptr %p
  %r = add i64 %v, %x
  store i64 %r, ptr %p
  %mem = call ptr @malloc(i64 32)
  %bits = ptrtoint ptr %mem to i64
  %arg = xor i64 %r, %bits
  %y = call i64 @slow(i64 %arg)
  ret i64 %y
}
define internal i64 @generated(i64 %x) {
  %v = call i64 @helper(i64 %x)
  ret i64 %v
}
define i64 @w_rt_bigint_from_u64(i64 %x) {
  %v = call i64 @generated(i64 %x)
  ret i64 %v
}
define void @w_bigint_release_extern(i64 %x) {
  ret void
}
define void @w_value_free(i64 %x) {
  ret void
}
define i64 @w_bigint_tdiv(i64 %x, i64 %y) {
  %v = call i64 @generated(i64 %x)
  ret i64 %v
}
define i64 @w_bigint_divexact(i64 %x, i64 %y) {
  ret i64 %x
}
define i64 @w_bigint_sub_equal_top_finish_raw(i64 %v, i64 %len, i64 %neg, i64 %top) {
  ret i64 %v
}
define i64 @w_decimal_width_i64(i64 %n) {
  ret i64 1
}
define i64 @w_decimal_byte_i64(i64 %n, i64 %width, i64 %index) {
  ret i64 48
}
attributes #2 = { alwaysinline }
LLVM

IMPORT_CALLER = <<~LLVM
declare i64 @w_rt_bigint_from_u64(i64)
define i64 @main(i64 %n) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %v = call i64 @w_rt_bigint_from_u64(i64 %i)
  %next = add i64 %i, 1
  %more = icmp ult i64 %next, %n
  br i1 %more, label %loop, label %done
done:
  ret i64 %v
}
LLVM

-> check_runtime_imports
  cfg = CinderOptConfig.new(3)
  cfg.apply_arg("--full-lto")
  rt = cinder_compile_ll_a64(IMPORT_RUNTIME, true, cfg, false, true)
  if rt.tbss_size != 72
    raise "wrong size for the inline BigInt cache"
  bb = rt.build_bytes()
  ir = cinder_extract_lto_from_slice(bb, 0, bb.len)
  if ir == nil || !ir.starts_with?(CINDER_RT_IMPORTS) || ir.index("@helper(") == nil || ir.index("define internal i64 @slow(") != nil
    raise "wrong runtime import closure"
  ["slow", "__w_rt_bigint_cache"].each ->(name)
    local = rt.sym_map[macho_mangle(name)]
    alias_id = rt.sym_map[macho_mangle(CINDER_RT_ALIAS + name)]
    if alias_id == nil || rt.sym_bind[alias_id] != MSYM_HIDDEN || rt.sym_off[local] != rt.sym_off[alias_id] || rt.sym_sec[local] != rt.sym_sec[alias_id]
      raise "import does not share its runtime definition"
  if !cinder_needs_runtime_imports?(IMPORT_CALLER) || cinder_needs_runtime_imports?("; call i64 @w_bigint_divexact(i64 0, i64 0)\n")
    raise "wrong runtime import trigger"
  ["w_goroutine_spawn", "w_scheduler_start"].each ->(entry)
    spawn = "call i64 @" + entry + "("
    if cinder_needs_runtime_imports?(IMPORT_CALLER + "  " + spawn + "i64 4)\n")
      raise "recycler TLS may outlive its worker"
    quoted_spawn = "@probe = private constant \[32 x i8\] c\"" + spawn + "\"\n"
    if !cinder_needs_runtime_imports?(quoted_spawn + "; " + spawn + "\n" + IMPORT_CALLER)
      raise "text mentioning workers disabled ordinary runtime imports"
  call = "  call i64 @w_bigint_divexact(i64 6, i64 3)\n"
  eight = ""
  i = 0
  while i < 8
    eight += call
    i += 1
  if !cinder_needs_runtime_imports?(eight) || cinder_needs_runtime_imports?(eight + call)
    raise "wrong division import budget"
  trunc = call.gsub("divexact", "tdiv")
  if !cinder_needs_runtime_imports?(trunc) || cinder_needs_runtime_imports?(eight + trunc) || cinder_needs_runtime_imports?("; " + trunc)
    raise "expected a shared limit across both dividers"
  quoted = "@probe = private constant \[24 x i8\] c\"call i64 @w_bigint_tdiv(\"\n"
  if !cinder_needs_runtime_imports?(eight + "; " + call) || !cinder_needs_runtime_imports?(quoted + eight.gsub("divexact", "tdiv"))
    raise "count only real calls toward the import budget"
  div_decl = IMPORT_CALLER.gsub("w_rt_bigint_from_u64(i64)", "w_bigint_tdiv(i64, i64)")
  div_caller = div_decl.gsub("w_rt_bigint_from_u64(i64 %i)", "w_bigint_tdiv(i64 %i, i64 2)")
  many = div_caller.gsub("  br label %loop", "  call i64 @cold()\n  br label %loop") + "\ndefine i64 @cold() noinline {\n" + eight.gsub("divexact", "tdiv") + "  ret i64 0\n}\n"
  selected = []
  if !cinder_needs_runtime_imports?(many, selected) || selected.size() != 1
    raise "missed loop site in an over-budget module"
  split = cinder_split_divisions(many, ir, selected)
  if split == nil || cinder_ll_count_code(split[0], "call i64 @w_bigint_tdiv(", 9) != 8
    raise "changed cold references"
  partial = cinder_compile_ll_a64(cinder_lto_merge_modules(split, true, cfg), true, cfg)
  if partial.sym_map["_w_bigint_tdiv"] == nil || partial.sym_map[macho_mangle(CINDER_RT_ALIAS + "slow")] == nil || partial.sym_map["___cinder_div.w_bigint_tdiv"] != nil
    raise "expected both an external divider and an inlined helper"
  full = div_caller.gsub("  %next =", eight + "  %next =")
  sites = []
  if !cinder_needs_runtime_imports?(full, sites) || sites.size() != 8 || cinder_needs_runtime_imports?("@llvm.used = external global ptr\n" + full, [])
    raise "failed to bound expansion"
  div_obj = cinder_compile_ll_a64(cinder_lto_merge_modules([div_caller, ir], true, cfg), true, cfg)
  if div_obj.sym_map["_w_bigint_tdiv"] != nil || div_obj.sym_map[macho_mangle(CINDER_RT_ALIAS + "slow")] == nil
    raise "expected an inlined truncating divider calling the native slow path"
  keep = "@llvm.used = appending global \[1 x ptr] \[ptr @w_rt_bigint_from_u64]\n"
  retained = cinder_lto_merge_modules([keep + IMPORT_CALLER, ir], true, cfg)
  if retained.index("declare i64 @w_rt_bigint_from_u64(") == nil
    raise "replaced an externally retained runtime function"
  merged = cinder_lto_merge_modules([IMPORT_CALLER, ir], true, cfg)
  if merged.index("external thread_local global \[9 x i64\]") == nil || merged.index("internal thread_local global") != nil
    raise "wrong imported runtime TLS declaration"
  # A caller may import from an archive with a different pool layout.
  other = IMPORT_RUNTIME.gsub("\[9 x i64\]", "\[16 x i64\]")
  old = cinder_compile_ll_a64(other, true, cfg, false, true).build_bytes()
  wider = cinder_extract_lto_from_slice(old, 0, old.len)
  if wider == nil || wider.index("external thread_local global \[16 x i64\]") == nil
    raise "lost archive TLS size during import"
  obj = cinder_compile_ll_a64(merged, true, cfg)
  if obj.sym_map["_w_rt_bigint_from_u64"] != nil || obj.sym_map[macho_mangle(CINDER_RT_ALIAS + "slow")] == nil
    raise "expected an inlined constructor calling the native slow path"
  alloc = obj.sym_map[macho_mangle("malloc")]
  if alloc == nil || obj.sym_bind[alloc] != MSYM_UNDEF || obj.sym_map[macho_mangle(CINDER_RT_ALIAS + "malloc")] != nil
    raise "expected an external allocation in the imported helper"
  # x28 may cache the address across loop iterations, never across an
  # unrelated call that could switch the executing thread.
  opaque = IMPORT_CALLER.gsub("  %next = add", "  call void @unknown()\n  %next = add")
  no_pin = cinder_compile_ll_a64(cinder_lto_merge_modules([opaque, ir], true, cfg), true, cfg)
  override = "define ptr @malloc(i64 %size) noinline {\n  call void @unknown()\n  ret ptr null\n}\n"
  local_alloc = cinder_compile_ll_a64(cinder_lto_merge_modules([IMPORT_CALLER + override, ir], true, cfg), true, cfg)
  # The real runtime loads its allocator through the heap guard's
  # replaceable word. Only the imported word has a known contract.
  word = IMPORT_RUNTIME.gsub("declare ptr @malloc(i64)", "declare ptr @malloc(i64)\n@cvar.WRuntimeWord.malloc = internal global ptr @malloc")
  word = word.gsub("%mem = call ptr @malloc", "%f = load ptr, ptr @cvar.WRuntimeWord.malloc, align 8\n  %mem = call noalias ptr %f")
  word_rt = cinder_compile_ll_a64(word, true, cfg, false, true)
  bytes = word_rt.build_bytes()
  word_ir = cinder_extract_lto_from_slice(bytes, 0, bytes.len)
  if word_ir == nil || word_ir.index("cvar.WRuntimeWord.malloc") == nil
    raise "missing imported allocator word"
  with_word = cinder_lto_merge_modules([IMPORT_CALLER, word_ir], true, cfg)
  slot = CINDER_RT_ALIAS + CINDER_RT_MALLOC
  indirect = cinder_compile_ll_a64(with_word, true, cfg)
  if indirect.sym_map[macho_mangle(slot)] == nil
    raise "lost the heap guard's allocation hook"
  foreign = cinder_compile_ll_a64(with_word.gsub(slot, "other_allocator"), true, cfg)
  local = with_word.gsub("@" + slot + " = external global ptr", "@" + slot + " = global ptr null")
  if local == with_word
    raise "missing external allocator declaration"
  defined = cinder_compile_ll_a64(local, true, cfg)
  [obj, no_pin, local_alloc, indirect, foreign, defined].each ->(example)
    code = example.text
    i = 0
    cached = false
    direct = false
    stored = false
    while i + 8 <= code.len
      if code.read_u32_le(i) == 0xD63F0200 && code.read_u32_le(i + 4) == 0xAA0003FC
        cached = true
      # LDR Xt, [x28] reads through the pinned address.
      direct = true if (code.read_u32_le(i) & 0xFFFF_FFE0) == 0xF940_0380
      # Multiple uses must share the pinned base, even when the
      # single-use TLS load peephole cannot fire.
      stored = true if (code.read_u32_le(i) & 0xFFFF_FFE0) == 0xF900_0380
      i += 4
    if stored != cached
      raise "expected a direct store through the cached TLS base"
    if direct != cached
      raise "expected a direct load through the cached TLS base"
    if cached != (example == obj || example == indirect)
      raise "unexpected loop TLS address caching"
  # The division guard in decimal formatting can call a public
  # out-of-line failure path. Keep both the export and its hidden alias.
  public_src = IMPORT_RUNTIME.gsub("define internal i64 @slow", "define i64 @slow")
  public_src += "\ndefine i64 @w_bit_shl(i64 %x, i64 %n) {\n  %r = call i64 @generated(i64 %x)\n  ret i64 %r\n}\n"
  exported = cinder_compile_ll_a64(public_src, true, cfg, false, true)
  bytes = exported.build_bytes()
  payload = cinder_extract_lto_from_slice(bytes, 0, bytes.len)
  if payload == nil || payload.index("call i64 @" + CINDER_RT_ALIAS + "slow(") == nil || payload.index("@w_bit_shl(") == nil
    raise "public slow path disabled runtime imports"
  target = exported.sym_map[macho_mangle("slow")]
  hidden = exported.sym_map[macho_mangle(CINDER_RT_ALIAS + "slow")]
  if target == nil || hidden == nil || exported.sym_bind[target] != MSYM_GLOBAL || exported.sym_bind[hidden] != MSYM_HIDDEN
    raise "changed public slow-path visibility"
  if exported.sym_off[target] != exported.sym_off[hidden] || exported.sym_sec[hidden] != MSEC_TEXT
    raise "public slow path has duplicate code"
  linked = cinder_compile_ll_a64(cinder_lto_merge_modules([IMPORT_CALLER, payload], true, cfg), true, cfg)
  if linked.sym_map[macho_mangle(CINDER_RT_ALIAS + "slow")] == nil || linked.sym_map["_w_rt_bigint_from_u64"] != nil
    raise "missing inlined constructor with public slow path"
  missing = IMPORT_RUNTIME.gsub("define internal i64 @slow(", "define internal i64 @unrelated(")
  bad = cinder_compile_ll_a64(missing, true, cfg, false, true)
  if bad.lto_payload.len != 0
    raise "unresolved helper should disable runtime imports"

# A second public name and address-taken private functions must keep
# distinct entries. An external tail target still needs a relocation.
EXPORT_RUNTIME = <<~LLVM
@slot = global ptr @stored
declare i64 @foreign(i64)
define internal i64 @body(i64 %x) noinline {
  %v = add i64 %x, 1
  ret i64 %v
}
define internal i64 @stored(i64 %x) noinline {
  %v = add i64 %x, 2
  ret i64 %v
}
define internal i64 @observed(i64 %x) noinline {
  %v = add i64 %x, 3
  ret i64 %v
}
define i64 @address() {
  %v = ptrtoint ptr @observed to i64
  ret i64 %v
}
define i64 @first(i64 %x) {
  %v = call i64 @body(i64 %x)
  ret i64 %v
}
define void @second(i64 %x) {
  call i64 @body(i64 %x)
  ret void
}
define i64 @via_slot(i64 %x) {
  %v = call i64 @stored(i64 %x)
  ret i64 %v
}
define i64 @via_address(i64 %x) {
  %v = call i64 @observed(i64 %x)
  ret i64 %v
}
define i64 @external_call(i64 %x) {
  %v = call i64 @foreign(i64 %x)
  ret i64 %v
}
LLVM

-> check_runtime_exports
  [true, false].each ->(runtime)
    obj = cinder_compile_ll_a64(EXPORT_RUNTIME, true, CinderOptConfig.new(3), false, runtime)
    body = obj.sym_off[obj.sym_map["_body"]]
    first = obj.sym_off[obj.sym_map["_first"]]
    if (first == body) != runtime
      raise "unexpected sharing of private runtime entry"
    pairs = [["_second", "_body"], ["_via_slot", "_stored"], ["_via_address", "_observed"], ["_external_call", "_foreign"]]
    pairs.each ->(pair)
      off = obj.sym_off[obj.sym_map[pair[0]]]
      rel = obj.text_rel_off.index(off)
      if rel == nil || obj.text_rel_sym[rel] != pair[1] || obj.text_rel_kind[rel] != CREL_A64_BRANCH26 || obj.text.read_u32_le(off) != 0x14000000
        raise "lost forwarding branch for [pair[0]]"

# Both address instructions name the same TLS object. The fixed
# register should not consume another register in the normal pool.
-> check_pool_layout()
  ir = <<~LLVM
    @__cinder_rt.__w_rt_bigint_cache = external thread_local global [9 x i64]
    declare ptr @llvm.threadlocal.address.p0(ptr)
    define void @copy(ptr %out, i64 %n) {
    entry:
      br label %loop
    loop:
      %i = phi i64 [ 0, %entry ], [ %next, %body ]
      %p = call ptr @llvm.threadlocal.address.p0(ptr @__cinder_rt.__w_rt_bigint_cache)
      br label %body
    body:
      %addr = getelementptr i64, ptr %out, i64 %i
      %q = call ptr @llvm.threadlocal.address.p0(ptr @__cinder_rt.__w_rt_bigint_cache)
      %v = load i64, ptr %p
      store i64 %v, ptr %q
      store i64 %v, ptr %addr
      %next = add i64 %i, 1
      %more = icmp ult i64 %next, %n
      br i1 %more, label %loop, label %done
    done:
      ret void
    }
  LLVM
  info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
  src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
  func = ll_parse_function(ir, src, info, info.fn_spans[0], true)
  # Without hoisting, the resolver between the GEP and its store
  # can overwrite caller-saved registers.
  ll_assign_stack_slots(func, true)
  addr = func.val_map["addr"]
  if func.fast_slots != nil && func.fast_slots[func.val_slot[addr]] != nil
    raise "a real TLS resolver left the output address in a scratch register"
  fc = LLA64FuncCompiler.new(func, info, true, CinderOptConfig.new(3))
  fc.compute_layout()
  slot = func.val_slot[func.val_map["p"]]
  if slot != func.val_slot[func.val_map["q"]] || fc.slot_reg_g[slot] != R_X28 || func.slot_uses[slot] != 0
    raise "cached TLS address competes with ordinary loop values"
  if func.fast_slots == nil || func.fast_slots[func.val_slot[addr]] == nil
    raise "a hoisted TLS lookup spilled the live output address"

# After inlining a runtime predicate the comparison can still have a
# dead zext. Check both forms and guards that must stay in place.
-> check_loop_guards()
  ir = <<~LLVM
    define void @guards(ptr %src, ptr %dst, i64 %n) {
    entry:
      br label %loop
    loop:
      %i = phi i64 [0, %entry], [%next, %step]
      %p = getelementptr i64, ptr %src, i64 %i
      %low = load i64, ptr %p
      %a = getelementptr i64, ptr %p, i64 1
      %x = load i64, ptr %a, align 8
      %b = getelementptr i64, ptr %p, i64 2
      %y = load i64, ptr %b
      %fits = icmp ult i64 %x, %y
      %wide = zext i1 %fits to i64
      br i1 %fits, label %guard, label %skip
    guard:
      %valid = icmp ne i64 %low, 0
      br i1 %valid, label %save, label %skip
    save:
      store i64 %low, ptr %dst
      br label %step
    skip:
      br label %step
    step:
      %next = add i64 %i, 1
      %more = icmp ult i64 %next, %n
      br i1 %more, label %loop, label %done
    done:
      ret void
    }
  LLVM
  simple = ir.gsub("%wide = zext i1 %fits to i64", "")
  volatile = ir.gsub("%y = load", "%y = load volatile")
  atomic = ir.gsub("load i64, ptr %a, align 8", "load atomic i64, ptr %a acquire, align 8")
  shared = ir.gsub("store i64 %low", "store i64 %x")
  live = ir.gsub("store i64 %low", "store i64 %wide")
  split = ir.gsub("label %save, label %skip", "label %save, label %step")
  phi = ir.gsub("skip:\n", "skip:\n  %reason = phi i64 \[0, %loop\], \[1, %guard\]\n")
  [ir, simple, volatile, atomic, shared, live, split, phi].each ->(input)
    info = ll_scan_module_and_emit_globals(input, MachO64Writer.new(), true)
    src = cinder_heap_str_ptr(wvalue_bits(input) ## i64)
    func = ll_parse_function(input, src, info, info.fn_spans[0], false)
    ll_pass_licm(func, info)
    moved = input == ir || input == simple
    first = func.blocks[func.blk_map["loop"]].insts
    second = func.blocks[func.blk_map["guard"]].insts
    if first[first.size() - 1].v0 != func.val_map[moved ? "valid" : "fits"]
      raise "wrong first loop guard"
    if second[second.size() - 1].v0 != func.val_map[moved ? "fits" : "valid"]
      raise "wrong second loop guard"
    if second.size() != (moved ? (input == ir ? 7 : 6) : 2)
      raise "wrong field loads in loop guard"

check_loop_guards()
check_pool_layout()
check_runtime_exports()
check_runtime_imports()
<< "Cinder runtime import checks passed"

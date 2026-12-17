# spec: compiled -- inspect the ARM64 native runtime archive and its LTO imports
use ../lib/cinder

# Model a generated wrapper, private inline helper, named TLS descriptor
# and out-of-line fallback. None of the helper names are stable ABI.
IMPORT_RUNTIME = <<~LLVM
@__w_rt_bigint_tls = internal thread_local global i64 0, align 8
declare ptr @llvm.threadlocal.address.p0(ptr)
define internal i64 @slow(i64 %x) noinline {
  %v = add i64 %x, 7
  ret i64 %v
}
define internal i64 @helper(i64 %x) #2 {
  %p = call ptr @llvm.threadlocal.address.p0(ptr @__w_rt_bigint_tls)
  %v = load i64, ptr %p
  %r = add i64 %v, %x
  %y = call i64 @slow(i64 %r)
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
define i64 @w_bigint_divexact(i64 %x, i64 %y) {
  ret i64 %x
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
  bb = rt.build_bytes()
  ir = cinder_extract_lto_from_slice(bb, 0, bb.len)
  if ir == nil || !ir.starts_with?(CINDER_RT_IMPORTS) || ir.index("@helper(") == nil || ir.index("define internal i64 @slow(") != nil
    raise "wrong runtime import closure"
  ["slow", "__w_rt_bigint_tls"].each ->(name)
    local = rt.sym_map[macho_mangle(name)]
    alias_id = rt.sym_map[macho_mangle(CINDER_RT_ALIAS + name)]
    if alias_id == nil || rt.sym_bind[alias_id] != MSYM_HIDDEN || rt.sym_off[local] != rt.sym_off[alias_id] || rt.sym_sec[local] != rt.sym_sec[alias_id]
      raise "import does not share its runtime definition"
  if !cinder_needs_runtime_imports?(IMPORT_CALLER) || cinder_needs_runtime_imports?("; call i64 @w_bigint_divexact(i64 0, i64 0)\n")
    raise "wrong runtime import trigger"
  call = "  call i64 @w_bigint_divexact(i64 6, i64 3)\n"
  eight = ""
  i = 0
  while i < 8
    eight += call
    i += 1
  if !cinder_needs_runtime_imports?(eight) || cinder_needs_runtime_imports?(eight + call)
    raise "wrong division import budget"
  keep = "@llvm.used = appending global \[1 x ptr] \[ptr @w_rt_bigint_from_u64]\n"
  retained = cinder_lto_merge_modules([keep + IMPORT_CALLER, ir], true, cfg)
  if retained.index("declare i64 @w_rt_bigint_from_u64(") == nil
    raise "replaced an externally retained runtime function"
  merged = cinder_lto_merge_modules([IMPORT_CALLER, ir], true, cfg)
  if merged.index("external thread_local global") == nil || merged.index("internal thread_local global") != nil
    raise "duplicated runtime TLS"
  obj = cinder_compile_ll_a64(merged, true, cfg)
  if obj.sym_map["_w_rt_bigint_from_u64"] != nil || obj.sym_map[macho_mangle(CINDER_RT_ALIAS + "slow")] == nil
    raise "expected an inlined constructor calling the native slow path"
  # x28 may cache the address across loop iterations, never across an
  # unrelated call that could switch the executing thread.
  opaque = IMPORT_CALLER.gsub("  %next = add", "  call void @unknown()\n  %next = add")
  no_pin = cinder_compile_ll_a64(cinder_lto_merge_modules([opaque, ir], true, cfg), true, cfg)
  [obj, no_pin].each ->(example)
    code = example.text
    i = 0
    cached = false
    direct = false
    while i + 8 <= code.len
      if code.read_u32_le(i) == 0xD63F0200 && code.read_u32_le(i + 4) == 0xAA0003FC
        cached = true
      # LDR Xt, [x28] reads through the pinned address.
      direct = true if (code.read_u32_le(i) & 0xFFFF_FFE0) == 0xF940_0380
      i += 4
    if direct != cached
      raise "expected a direct load through the cached TLS base"
    if cached != (example == obj)
      raise "unexpected loop TLS address caching"
  missing = IMPORT_RUNTIME.gsub("define internal i64 @slow(", "define internal i64 @unrelated(")
  bad = cinder_compile_ll_a64(missing, true, cfg, false, true)
  if bad.lto_payload.len != 0
    raise "unresolved helper should disable runtime imports"

check_runtime_imports()
<< "Cinder runtime import checks passed"

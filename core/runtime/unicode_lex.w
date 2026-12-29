# Native Tungsten Unicode, Lexer Table, & SIMD Array Scan Runtime
# Replaces runtime/runtime_unicode.c (2,415 lines of C) with zero-overhead
# native Tungsten + portable LLVM 128-bit vector IR.

fn __uni_state_slot_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__w_rt_unicode_state to i64
      ret i64 %r
  IR

fn __uni_tls_slot_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = call align 8 ptr @llvm.threadlocal.address.p0(ptr align 8 @__w_rt_unicode_tls)
      %r = ptrtoint ptr %p to i64
      ret i64 %r
  IR

# Portable 128-bit SIMD Lex16 / Lex32 / Lex64 scanners (8x i16 / 4x i32 / 2x i64)
fn __uni_lex16_scan_flag(data_ptr, length, pos, flag_mask_i64) (i64 i64 i64 i64) i64
  Tungsten.export!("w_lex16_scan_flag")
  ll <<~IR
    entry:
      %lc = inttoptr i64 %data_ptr to ptr
      %m16 = trunc i64 %flag_mask_i64 to i16
      %ins = insertelement <8 x i16> poison, i16 %m16, i32 0
      %vmask = shufflevector <8 x i16> %ins, <8 x i16> poison, <8 x i32> zeroinitializer
      br label %loop
    loop:
      %p = phi i64 [ %pos, %entry ], [ %pn, %cont ]
      %gep = getelementptr i16, ptr %lc, i64 %p
      %v = load <8 x i16>, ptr %gep, align 2
      %a = and <8 x i16> %v, %vmask
      %cmp = icmp eq <8 x i16> %a, zeroinitializer
      %bits = bitcast <8 x i1> %cmp to i8
      %hit = icmp ne i8 %bits, 0
      br i1 %hit, label %found, label %cont
    cont:
      %pn = add i64 %p, 8
      br label %loop
    found:
      %b64 = zext i8 %bits to i64
      %tz = call i64 @llvm.cttz.i64(i64 %b64, i1 true)
      %res = add i64 %p, %tz
      ret i64 %res
  IR

fn __uni_lex32_scan_flag(data_ptr, length, pos, flag_mask_i64) (i64 i64 i64 i64) i64
  Tungsten.export!("w_lex32_scan_flag")
  ll <<~IR
    entry:
      %lc = inttoptr i64 %data_ptr to ptr
      %m32 = trunc i64 %flag_mask_i64 to i32
      %ins = insertelement <4 x i32> poison, i32 %m32, i32 0
      %vmask = shufflevector <4 x i32> %ins, <4 x i32> poison, <4 x i32> zeroinitializer
      br label %loop
    loop:
      %p = phi i64 [ %pos, %entry ], [ %pn, %cont ]
      %gep = getelementptr i32, ptr %lc, i64 %p
      %v = load <4 x i32>, ptr %gep, align 4
      %a = and <4 x i32> %v, %vmask
      %cmp = icmp eq <4 x i32> %a, zeroinitializer
      %bits = bitcast <4 x i1> %cmp to i4
      %hit = icmp ne i4 %bits, 0
      br i1 %hit, label %found, label %cont
    cont:
      %pn = add i64 %p, 4
      br label %loop
    found:
      %b64 = zext i4 %bits to i64
      %tz = call i64 @llvm.cttz.i64(i64 %b64, i1 true)
      %res = add i64 %p, %tz
      ret i64 %res
  IR

-> __uni_lex32_scan_flag_pure(data_ptr, length, pos, flag_mask_i64) (i64 i64 i64 i64) i64
  Tungsten.export!("w_lex32_scan_flag_pure")
  __uni_lex32_scan_flag(data_ptr, length, pos, flag_mask_i64)

fn __uni_lex16_scan_until_flag(data_ptr, length, pos, flag_mask_i64) (i64 i64 i64 i64) i64
  Tungsten.export!("w_lex16_scan_until_flag")
  ll <<~IR
    entry:
      %lc = inttoptr i64 %data_ptr to ptr
      %m16 = trunc i64 %flag_mask_i64 to i16
      %ins = insertelement <8 x i16> poison, i16 %m16, i32 0
      %vmask = shufflevector <8 x i16> %ins, <8 x i16> poison, <8 x i32> zeroinitializer
      br label %loop
    loop:
      %p = phi i64 [ %pos, %entry ], [ %pn, %cont ]
      %gep = getelementptr i16, ptr %lc, i64 %p
      %v = load <8 x i16>, ptr %gep, align 2
      %a = and <8 x i16> %v, %vmask
      %fset = icmp ne <8 x i16> %a, zeroinitializer
      %isz = icmp eq <8 x i16> %v, zeroinitializer
      %stop = or <8 x i1> %fset, %isz
      %bits = bitcast <8 x i1> %stop to i8
      %hit = icmp ne i8 %bits, 0
      br i1 %hit, label %found, label %cont
    cont:
      %pn = add i64 %p, 8
      br label %loop
    found:
      %b64 = zext i8 %bits to i64
      %tz = call i64 @llvm.cttz.i64(i64 %b64, i1 true)
      %res = add i64 %p, %tz
      ret i64 %res
  IR

fn __uni_lex32_scan_until_flag(data_ptr, length, pos, flag_mask_i64) (i64 i64 i64 i64) i64
  Tungsten.export!("w_lex32_scan_until_flag")
  ll <<~IR
    entry:
      %lc = inttoptr i64 %data_ptr to ptr
      %m32 = trunc i64 %flag_mask_i64 to i32
      %ins = insertelement <4 x i32> poison, i32 %m32, i32 0
      %vmask = shufflevector <4 x i32> %ins, <4 x i32> poison, <4 x i32> zeroinitializer
      br label %loop
    loop:
      %p = phi i64 [ %pos, %entry ], [ %pn, %cont ]
      %gep = getelementptr i32, ptr %lc, i64 %p
      %v = load <4 x i32>, ptr %gep, align 4
      %a = and <4 x i32> %v, %vmask
      %fset = icmp ne <4 x i32> %a, zeroinitializer
      %isz = icmp eq <4 x i32> %v, zeroinitializer
      %stop = or <4 x i1> %fset, %isz
      %bits = bitcast <4 x i1> %stop to i4
      %hit = icmp ne i4 %bits, 0
      br i1 %hit, label %found, label %cont
    cont:
      %pn = add i64 %p, 4
      br label %loop
    found:
      %b64 = zext i4 %bits to i64
      %tz = call i64 @llvm.cttz.i64(i64 %b64, i1 true)
      %res = add i64 %p, %tz
      ret i64 %res
  IR

fn __uni_lex16_scan_to_cp(data_ptr, length, pos, cp_i64) (i64 i64 i64 i64) i64
  Tungsten.export!("w_lex16_scan_to_cp")
  ll <<~IR
    entry:
      %lc = inttoptr i64 %data_ptr to ptr
      %c8 = and i64 %cp_i64, 255
      %sh = shl i64 %c8, 8
      %t16 = trunc i64 %sh to i16
      %it = insertelement <8 x i16> poison, i16 %t16, i32 0
      %vt = shufflevector <8 x i16> %it, <8 x i16> poison, <8 x i32> zeroinitializer
      %im = insertelement <8 x i16> poison, i16 -256, i32 0
      %vm = shufflevector <8 x i16> %im, <8 x i16> poison, <8 x i32> zeroinitializer
      br label %loop
    loop:
      %p = phi i64 [ %pos, %entry ], [ %pn, %cont ]
      %gep = getelementptr i16, ptr %lc, i64 %p
      %v = load <8 x i16>, ptr %gep, align 2
      %cpp = and <8 x i16> %v, %vm
      %mc = icmp eq <8 x i16> %cpp, %vt
      %isz = icmp eq <8 x i16> %v, zeroinitializer
      %stop = or <8 x i1> %mc, %isz
      %bits = bitcast <8 x i1> %stop to i8
      %hit = icmp ne i8 %bits, 0
      br i1 %hit, label %found, label %cont
    cont:
      %pn = add i64 %p, 8
      br label %loop
    found:
      %b64 = zext i8 %bits to i64
      %tz = call i64 @llvm.cttz.i64(i64 %b64, i1 true)
      %res = add i64 %p, %tz
      ret i64 %res
  IR

fn __uni_lex32_scan_to_cp(data_ptr, length, pos, cp_i64) (i64 i64 i64 i64) i64
  Tungsten.export!("w_lex32_scan_to_cp")
  ll <<~IR
    entry:
      %lc = inttoptr i64 %data_ptr to ptr
      %sh = shl i64 %cp_i64, 11
      %t32 = trunc i64 %sh to i32
      %it = insertelement <4 x i32> poison, i32 %t32, i32 0
      %vt = shufflevector <4 x i32> %it, <4 x i32> poison, <4 x i32> zeroinitializer
      %im = insertelement <4 x i32> poison, i32 -2048, i32 0
      %vm = shufflevector <4 x i32> %im, <4 x i32> poison, <4 x i32> zeroinitializer
      br label %loop
    loop:
      %p = phi i64 [ %pos, %entry ], [ %pn, %cont ]
      %gep = getelementptr i32, ptr %lc, i64 %p
      %v = load <4 x i32>, ptr %gep, align 4
      %cpp = and <4 x i32> %v, %vm
      %mc = icmp eq <4 x i32> %cpp, %vt
      %isz = icmp eq <4 x i32> %v, zeroinitializer
      %stop = or <4 x i1> %mc, %isz
      %bits = bitcast <4 x i1> %stop to i4
      %hit = icmp ne i4 %bits, 0
      br i1 %hit, label %found, label %cont
    cont:
      %pn = add i64 %p, 4
      br label %loop
    found:
      %b64 = zext i4 %bits to i64
      %tz = call i64 @llvm.cttz.i64(i64 %b64, i1 true)
      %res = add i64 %p, %tz
      ret i64 %res
  IR

-> __uni_lex64_scan_to_cp(data_ptr, length, pos, cp_i64) (i64 i64 i64 i64) i64
  Tungsten.export!("w_lex64_scan_to_cp")
  cp_mask = 549755551744
  target = (cp_i64 << 18) & cp_mask
  p = pos
  while p + 4 <= length
    if (raw_load_u64(data_ptr, p * 8) & cp_mask) == target
      return p
    if (raw_load_u64(data_ptr, (p + 1) * 8) & cp_mask) == target
      return p + 1
    if (raw_load_u64(data_ptr, (p + 2) * 8) & cp_mask) == target
      return p + 2
    if (raw_load_u64(data_ptr, (p + 3) * 8) & cp_mask) == target
      return p + 3
    p += 4
  while p < length
    if (raw_load_u64(data_ptr, p * 8) & cp_mask) == target
      return p
    p += 1
  length

fn __uni_lex16_scan_to_cp_or(data_ptr, length, pos, cp_a, cp_b) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_lex16_scan_to_cp_or")
  ll <<~IR
    entry:
      %lc = inttoptr i64 %data_ptr to ptr
      %ca = shl i64 %cp_a, 8
      %ta = trunc i64 %ca to i16
      %cb = shl i64 %cp_b, 8
      %tb = trunc i64 %cb to i16
      %ia = insertelement <8 x i16> poison, i16 %ta, i32 0
      %va = shufflevector <8 x i16> %ia, <8 x i16> poison, <8 x i32> zeroinitializer
      %ib = insertelement <8 x i16> poison, i16 %tb, i32 0
      %vb = shufflevector <8 x i16> %ib, <8 x i16> poison, <8 x i32> zeroinitializer
      %im = insertelement <8 x i16> poison, i16 -256, i32 0
      %vm = shufflevector <8 x i16> %im, <8 x i16> poison, <8 x i32> zeroinitializer
      br label %loop
    loop:
      %p = phi i64 [ %pos, %entry ], [ %pn, %cont ]
      %gep = getelementptr i16, ptr %lc, i64 %p
      %v = load <8 x i16>, ptr %gep, align 2
      %cpp = and <8 x i16> %v, %vm
      %ma = icmp eq <8 x i16> %cpp, %va
      %mb = icmp eq <8 x i16> %cpp, %vb
      %isz = icmp eq <8 x i16> %v, zeroinitializer
      %mab = or <8 x i1> %ma, %mb
      %stop = or <8 x i1> %mab, %isz
      %bits = bitcast <8 x i1> %stop to i8
      %hit = icmp ne i8 %bits, 0
      br i1 %hit, label %found, label %cont
    cont:
      %pn = add i64 %p, 8
      br label %loop
    found:
      %b64 = zext i8 %bits to i64
      %tz = call i64 @llvm.cttz.i64(i64 %b64, i1 true)
      %res = add i64 %p, %tz
      ret i64 %res
  IR

fn __uni_lex32_scan_to_cp_or(data_ptr, length, pos, cp_a, cp_b) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_lex32_scan_to_cp_or")
  ll <<~IR
    entry:
      %lc = inttoptr i64 %data_ptr to ptr
      %ca = shl i64 %cp_a, 11
      %ta = trunc i64 %ca to i32
      %cb = shl i64 %cp_b, 11
      %tb = trunc i64 %cb to i32
      %ia = insertelement <4 x i32> poison, i32 %ta, i32 0
      %va = shufflevector <4 x i32> %ia, <4 x i32> poison, <4 x i32> zeroinitializer
      %ib = insertelement <4 x i32> poison, i32 %tb, i32 0
      %vb = shufflevector <4 x i32> %ib, <4 x i32> poison, <4 x i32> zeroinitializer
      %im = insertelement <4 x i32> poison, i32 -2048, i32 0
      %vm = shufflevector <4 x i32> %im, <4 x i32> poison, <4 x i32> zeroinitializer
      br label %loop
    loop:
      %p = phi i64 [ %pos, %entry ], [ %pn, %cont ]
      %gep = getelementptr i32, ptr %lc, i64 %p
      %v = load <4 x i32>, ptr %gep, align 4
      %cpp = and <4 x i32> %v, %vm
      %ma = icmp eq <4 x i32> %cpp, %va
      %mb = icmp eq <4 x i32> %cpp, %vb
      %isz = icmp eq <4 x i32> %v, zeroinitializer
      %mab = or <4 x i1> %ma, %mb
      %stop = or <4 x i1> %mab, %isz
      %bits = bitcast <4 x i1> %stop to i4
      %hit = icmp ne i4 %bits, 0
      br i1 %hit, label %found, label %cont
    cont:
      %pn = add i64 %p, 4
      br label %loop
    found:
      %b64 = zext i4 %bits to i64
      %tz = call i64 @llvm.cttz.i64(i64 %b64, i1 true)
      %res = add i64 %p, %tz
      ret i64 %res
  IR

fn __uni_lex16_scan_to_cp2(data_ptr, length, pos, cp_a, cp_b) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_lex16_scan_to_cp2")
  ll <<~IR
    entry:
      %lc = inttoptr i64 %data_ptr to ptr
      %ca = shl i64 %cp_a, 8
      %ta = trunc i64 %ca to i16
      %cb = shl i64 %cp_b, 8
      %tb = trunc i64 %cb to i16
      %ia = insertelement <8 x i16> poison, i16 %ta, i32 0
      %va = shufflevector <8 x i16> %ia, <8 x i16> poison, <8 x i32> zeroinitializer
      %ib = insertelement <8 x i16> poison, i16 %tb, i32 0
      %vb = shufflevector <8 x i16> %ib, <8 x i16> poison, <8 x i32> zeroinitializer
      %im = insertelement <8 x i16> poison, i16 -256, i32 0
      %vm = shufflevector <8 x i16> %im, <8 x i16> poison, <8 x i32> zeroinitializer
      br label %loop
    loop:
      %p = phi i64 [ %pos, %entry ], [ %pn, %cont ]
      %gep0 = getelementptr i16, ptr %lc, i64 %p
      %p1 = add i64 %p, 1
      %gep1 = getelementptr i16, ptr %lc, i64 %p1
      %v0 = load <8 x i16>, ptr %gep0, align 2
      %v1 = load <8 x i16>, ptr %gep1, align 2
      %c0 = and <8 x i16> %v0, %vm
      %c1 = and <8 x i16> %v1, %vm
      %ma = icmp eq <8 x i16> %c0, %va
      %mb = icmp eq <8 x i16> %c1, %vb
      %pair = and <8 x i1> %ma, %mb
      %isz = icmp eq <8 x i16> %v0, zeroinitializer
      %stop = or <8 x i1> %pair, %isz
      %bits = bitcast <8 x i1> %stop to i8
      %hit = icmp ne i8 %bits, 0
      br i1 %hit, label %found, label %cont
    cont:
      %pn = add i64 %p, 8
      br label %loop
    found:
      %b64 = zext i8 %bits to i64
      %tz = call i64 @llvm.cttz.i64(i64 %b64, i1 true)
      %res = add i64 %p, %tz
      ret i64 %res
  IR

fn __uni_lex32_scan_to_cp2(data_ptr, length, pos, cp_a, cp_b) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_lex32_scan_to_cp2")
  ll <<~IR
    entry:
      %lc = inttoptr i64 %data_ptr to ptr
      %ca = shl i64 %cp_a, 11
      %ta = trunc i64 %ca to i32
      %cb = shl i64 %cp_b, 11
      %tb = trunc i64 %cb to i32
      %ia = insertelement <4 x i32> poison, i32 %ta, i32 0
      %va = shufflevector <4 x i32> %ia, <4 x i32> poison, <4 x i32> zeroinitializer
      %ib = insertelement <4 x i32> poison, i32 %tb, i32 0
      %vb = shufflevector <4 x i32> %ib, <4 x i32> poison, <4 x i32> zeroinitializer
      %im = insertelement <4 x i32> poison, i32 -2048, i32 0
      %vm = shufflevector <4 x i32> %im, <4 x i32> poison, <4 x i32> zeroinitializer
      br label %loop
    loop:
      %p = phi i64 [ %pos, %entry ], [ %pn, %cont ]
      %gep0 = getelementptr i32, ptr %lc, i64 %p
      %p1 = add i64 %p, 1
      %gep1 = getelementptr i32, ptr %lc, i64 %p1
      %v0 = load <4 x i32>, ptr %gep0, align 4
      %v1 = load <4 x i32>, ptr %gep1, align 4
      %c0 = and <4 x i32> %v0, %vm
      %c1 = and <4 x i32> %v1, %vm
      %ma = icmp eq <4 x i32> %c0, %va
      %mb = icmp eq <4 x i32> %c1, %vb
      %pair = and <4 x i1> %ma, %mb
      %isz = icmp eq <4 x i32> %v0, zeroinitializer
      %stop = or <4 x i1> %pair, %isz
      %bits = bitcast <4 x i1> %stop to i4
      %hit = icmp ne i4 %bits, 0
      br i1 %hit, label %found, label %cont
    cont:
      %pn = add i64 %p, 4
      br label %loop
    found:
      %b64 = zext i4 %bits to i64
      %tz = call i64 @llvm.cttz.i64(i64 %b64, i1 true)
      %res = add i64 %p, %tz
      ret i64 %res
  IR

# ---- Raw pointer & typed array data helpers ----

-> __uni_array_data_ptr(arr_wval) (i64) i64
  raw_load_u64(__rt_as_array(arr_wval), 16)

-> __uni_typed_array_data_ptr(arr_wval) (i64) i64
  raw_load_u64(__rt_as_array(arr_wval), 16)

-> __uni_u8_live_data_ptr(arr_wval) (i64) i64
  if __rt_is_bytes?(arr_wval) == 0
    __rt_raise(wvalue_bits("u8 data pointer: expected u8[]"))
  a = __rt_as_array(arr_wval)
  sz = raw_load_i32(a, 8)
  slots = raw_load_u64(a, 16)
  if sz == 0
    return slots
  slots + raw_load_i32(a, 4)

-> __uni_raw_load_u8(ptr, index) (i64 i64) i64
  Tungsten.export!("w_raw_load_u8")
  raw_load_u8(ptr, index)

-> __uni_raw_store_u8(ptr, index, value) (i64 i64 i64) i64
  Tungsten.export!("w_raw_store_u8")
  b = value & 255
  raw_store_u8(ptr, index, b)
  b

# ---- Portable SIMD / memchr / SWAR Array Scan Kernels ----

-> __uni_byte_scan_eq(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_byte_scan_eq")
  if size <= 0
    return -1
  b = needle & 255
  hit = ccall_nobox("memchr", data ## i64, b ## i64, size ## i64) ## i64
  if hit == 0
    return -1
  hit - data

-> __uni_byte_scan_count(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_byte_scan_count")
  if size <= 0
    return 0
  b = needle & 255
  # SWAR 8-byte broadcast + memchr for sparse inputs
  b64 = b * 72340172838076673
  hi_mask = -9187201950435737472
  lo_mask = 72340172838076673
  i = 0
  total = 0
  while i + 8 <= size
    w = raw_load_u64(data, i) ^ b64
    has_zero = (w - lo_mask) & (w ^ -1) & hi_mask
    if has_zero != 0
      # Count exact byte hits in this 8-byte word
      if raw_load_u8(data, i) == b
        total += 1
      if raw_load_u8(data, i + 1) == b
        total += 1
      if raw_load_u8(data, i + 2) == b
        total += 1
      if raw_load_u8(data, i + 3) == b
        total += 1
      if raw_load_u8(data, i + 4) == b
        total += 1
      if raw_load_u8(data, i + 5) == b
        total += 1
      if raw_load_u8(data, i + 6) == b
        total += 1
      if raw_load_u8(data, i + 7) == b
        total += 1
    i += 8
  while i < size
    if raw_load_u8(data, i) == b
      total += 1
    i += 1
  total

-> __uni_byte_scan_any4(data, size, a, b, c, d) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_byte_scan_any4")
  a8 = a & 255
  b8 = b & 255
  c8 = c & 255
  d8 = d & 255
  i = 0
  while i < size
    x = raw_load_u8(data, i)
    if x == a8 || x == b8 || x == c8 || x == d8
      return i
    i += 1
  -1

-> __uni_byte_scan_any8(data, size, a, b, c, d, e, f, g, h) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_byte_scan_any8")
  a8 = a & 255
  b8 = b & 255
  c8 = c & 255
  d8 = d & 255
  e8 = e & 255
  f8 = f & 255
  g8 = g & 255
  h8 = h & 255
  i = 0
  while i < size
    x = raw_load_u8(data, i)
    if x == a8 || x == b8 || x == c8 || x == d8 || x == e8 || x == f8 || x == g8 || x == h8
      return i
    i += 1
  -1

-> __uni_byte_scan_count_any4(data, size, a, b, c, d) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_byte_scan_count_any4")
  a8 = a & 255
  b8 = b & 255
  c8 = c & 255
  d8 = d & 255
  i = 0
  total = 0
  while i < size
    x = raw_load_u8(data, i)
    if x == a8 || x == b8 || x == c8 || x == d8
      total += 1
    i += 1
  total

-> __uni_byte_scan_count_any8(data, size, a, b, c, d, e, f, g, h) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_byte_scan_count_any8")
  a8 = a & 255
  b8 = b & 255
  c8 = c & 255
  d8 = d & 255
  e8 = e & 255
  f8 = f & 255
  g8 = g & 255
  h8 = h & 255
  i = 0
  total = 0
  while i < size
    x = raw_load_u8(data, i)
    if x == a8 || x == b8 || x == c8 || x == d8 || x == e8 || x == f8 || x == g8 || x == h8
      total += 1
    i += 1
  total

-> __uni_byte_scan_eq_rev(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_byte_scan_eq_rev")
  b = needle & 255
  b64 = b * 72340172838076673
  hi_mask = -9187201950435737472
  lo_mask = 72340172838076673
  i = size
  while i >= 8
    base = i - 8
    w = raw_load_u64(data, base) ^ b64
    has_zero = (w - lo_mask) & (w ^ -1) & hi_mask
    if has_zero != 0
      k = 7
      while k >= 0
        if raw_load_u8(data, base + k) == b
          return base + k
        k -= 1
    i = base
  while i > 0
    i -= 1
    if raw_load_u8(data, i) == b
      return i
  -1

-> __uni_byte_replace(data, size, old_b, new_b) (i64 i64 i64 i64) i64
  Tungsten.export!("w_byte_replace")
  ob = old_b & 255
  nb = new_b & 255
  i = 0
  total = 0
  while i < size
    if raw_load_u8(data, i) == ob
      raw_store_u8(data, i, nb)
      total += 1
    i += 1
  total

-> __uni_u16_scan_eq(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_u16_scan_eq")
  nd = needle & 65535
  i = 0
  while i < size
    if raw_load_u16(data, i * 2) == nd
      return i
    i += 1
  -1

-> __uni_u16_scan_count(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_u16_scan_count")
  nd = needle & 65535
  i = 0
  total = 0
  while i < size
    if raw_load_u16(data, i * 2) == nd
      total += 1
    i += 1
  total

-> __uni_u16_scan_eq_rev(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_u16_scan_eq_rev")
  nd = needle & 65535
  i = size
  while i > 0
    i -= 1
    if raw_load_u16(data, i * 2) == nd
      return i
  -1

-> __uni_u32_scan_eq(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_u32_scan_eq")
  nd = needle & 4294967295
  i = 0
  while i < size
    if raw_load_u32(data, i * 4) == nd
      return i
    i += 1
  -1

-> __uni_u32_scan_count(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_u32_scan_count")
  nd = needle & 4294967295
  i = 0
  total = 0
  while i < size
    if raw_load_u32(data, i * 4) == nd
      total += 1
    i += 1
  total

-> __uni_u32_scan_eq_rev(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_u32_scan_eq_rev")
  nd = needle & 4294967295
  i = size
  while i > 0
    i -= 1
    if raw_load_u32(data, i * 4) == nd
      return i
  -1

-> __uni_u1_count_set(data, bit_size) (i64 i64) i64
  Tungsten.export!("w_u1_count_set")
  if bit_size <= 0
    return 0
  whole_bytes = bit_size >> 3
  total = 0
  i = 0
  while i + 8 <= whole_bytes
    total += popcount(raw_load_u64(data, i) ## u64) ## i64
    i += 8
  while i < whole_bytes
    total += popcount(raw_load_u8(data, i) ## u64) ## i64
    i += 1
  tail_bits = bit_size & 7
  if tail_bits > 0
    mask = (1 << tail_bits) - 1
    total += popcount((raw_load_u8(data, whole_bytes) & mask) ## u64) ## i64
  total

-> __uni_u1_index_set(data, bit_size) (i64 i64) i64
  Tungsten.export!("w_u1_index_set")
  if bit_size <= 0
    return -1
  whole_bytes = bit_size >> 3
  i = 0
  while i + 8 <= whole_bytes
    w = raw_load_u64(data, i)
    if w != 0
      return i * 8 + (cttz(w ## u64) ## i64)
    i += 8
  while i < whole_bytes
    b = raw_load_u8(data, i)
    if b != 0
      return i * 8 + (cttz(b ## u64) ## i64)
    i += 1
  tail_bits = bit_size & 7
  if tail_bits > 0
    mask = (1 << tail_bits) - 1
    tb = raw_load_u8(data, whole_bytes) & mask
    if tb != 0
      return whole_bytes * 8 + (cttz(tb ## u64) ## i64)
  -1

-> __uni_u1_index_unset(data, bit_size) (i64 i64) i64
  Tungsten.export!("w_u1_index_unset")
  if bit_size <= 0
    return -1
  whole_bytes = bit_size >> 3
  i = 0
  while i + 8 <= whole_bytes
    inv = raw_load_u64(data, i) ^ -1
    if inv != 0
      return i * 8 + (cttz(inv ## u64) ## i64)
    i += 8
  while i < whole_bytes
    b = raw_load_u8(data, i)
    if b != 255
      return i * 8 + (cttz((b ^ 255) ## u64) ## i64)
    i += 1
  tail_bits = bit_size & 7
  if tail_bits > 0
    mask = (1 << tail_bits) - 1
    ub = (raw_load_u8(data, whole_bytes) ^ -1) & mask
    if ub != 0
      return whole_bytes * 8 + (cttz(ub ## u64) ## i64)
  -1

-> __uni_u64_scan_eq(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_u64_scan_eq")
  i = 0
  while i < size
    if raw_load_u64(data, i * 8) == needle
      return i
    i += 1
  -1

-> __uni_u64_scan_count(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_u64_scan_count")
  i = 0
  total = 0
  while i < size
    if raw_load_u64(data, i * 8) == needle
      total += 1
    i += 1
  total

-> __uni_u64_scan_eq_rev(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_u64_scan_eq_rev")
  i = size
  while i > 0
    i -= 1
    if raw_load_u64(data, i * 8) == needle
      return i
  -1

# Threaded scan wrappers (parallelize across 8 pthreads above 1MB)
# Worker arg layout (96 bytes per worker):
#   +0:  data_ptr (i64)
#   +8:  size     (i64)
#   +16: op_kind  (i64: 1=u8_cnt, 2=u8_eq, 3=any4, 4=any8, 5=cnt4, 6=cnt8, 7=u16_cnt, 8=u16_eq, 9=u32_cnt, 10=u32_eq)
#   +24: result   (i64)
#   +32..+95: needles[0..7] (8 * i64)

-> __uni_scan_worker_entry(arg) (i64) i64
  dp = raw_load_u64(arg, 0)
  sz = raw_load_u64(arg, 8)
  op = raw_load_u64(arg, 16)
  n0 = raw_load_u64(arg, 32)
  res = 0
  if op == 1
    res = __uni_byte_scan_count(dp, sz, n0)
  elsif op == 2
    res = __uni_byte_scan_eq(dp, sz, n0)
  elsif op == 3
    res = __uni_byte_scan_any4(dp, sz, n0, raw_load_u64(arg, 40), raw_load_u64(arg, 48), raw_load_u64(arg, 56))
  elsif op == 4
    res = __uni_byte_scan_any8(dp, sz, n0, raw_load_u64(arg, 40), raw_load_u64(arg, 48), raw_load_u64(arg, 56), raw_load_u64(arg, 64), raw_load_u64(arg, 72), raw_load_u64(arg, 80), raw_load_u64(arg, 88))
  elsif op == 5
    res = __uni_byte_scan_count_any4(dp, sz, n0, raw_load_u64(arg, 40), raw_load_u64(arg, 48), raw_load_u64(arg, 56))
  elsif op == 6
    res = __uni_byte_scan_count_any8(dp, sz, n0, raw_load_u64(arg, 40), raw_load_u64(arg, 48), raw_load_u64(arg, 56), raw_load_u64(arg, 64), raw_load_u64(arg, 72), raw_load_u64(arg, 80), raw_load_u64(arg, 88))
  elsif op == 7
    res = __uni_u16_scan_count(dp, sz, n0)
  elsif op == 8
    res = __uni_u16_scan_eq(dp, sz, n0)
  elsif op == 9
    res = __uni_u32_scan_count(dp, sz, n0)
  elsif op == 10
    res = __uni_u32_scan_eq(dp, sz, n0)
  raw_store_u64(arg, 24, res)
  0

fn __uni_scan_worker_fn_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__uni_scan_worker_c_entry to i64
      ret i64 %r
  IR

-> __uni_scan_worker_c(arg) (i64) i64
  Tungsten.export!("__uni_scan_worker_c_entry")
  __uni_scan_worker_entry(arg)

-> __uni_run_threaded_scan(data, size, elem_bytes, op_kind, is_find, n0, n1, n2, n3, n4, n5, n6, n7) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  # Allocate 8 * 96 = 768 bytes for args + 8 * 8 = 64 bytes for tids = 832 bytes
  mem = raw_calloc(1, 832)
  chunk = size >> 3
  fn_ptr = __uni_scan_worker_fn_addr(0)
  tids = mem + 768
  i = 0
  while i < 8
    wa = mem + i * 96
    csz = i == 7 ? (size - i * chunk) : chunk
    raw_store_u64(wa, 0, data + i * chunk * elem_bytes)
    raw_store_u64(wa, 8, csz)
    raw_store_u64(wa, 16, op_kind)
    raw_store_u64(wa, 24, is_find != 0 ? -1 : 0)
    raw_store_u64(wa, 32, n0)
    raw_store_u64(wa, 40, n1)
    raw_store_u64(wa, 48, n2)
    raw_store_u64(wa, 56, n3)
    raw_store_u64(wa, 64, n4)
    raw_store_u64(wa, 72, n5)
    raw_store_u64(wa, 80, n6)
    raw_store_u64(wa, 88, n7)
    if i > 0
      tslot = tids + i * 8
      if __rt_sext32(ccall_nobox("pthread_create", tslot ## i64, 0 ## i64, fn_ptr ## i64, wa ## i64) ## i64) != 0
        __uni_scan_worker_entry(wa)
        raw_store_u64(tslot, 0, 0)
    i += 1
  __uni_scan_worker_entry(mem)
  i = 1
  while i < 8
    tid = raw_load_u64(tids, i * 8)
    if tid != 0
      ccall_nobox("pthread_join", tid ## i64, 0 ## i64)
    i += 1
  ans = is_find != 0 ? -1 : 0
  i = 0
  while i < 8
    r = raw_load_u64(mem + i * 96, 24)
    if is_find != 0
      if ans < 0 && r >= 0
        ans = i * chunk + r
    else
      ans += r
    i += 1
  raw_free(mem)
  ans

-> __uni_byte_scan_count_threaded(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_byte_scan_count_threaded")
  if size < 1048576
    return __uni_byte_scan_count(data, size, needle)
  __uni_run_threaded_scan(data, size, 1, 1, 0, needle, 0, 0, 0, 0, 0, 0, 0)

-> __uni_byte_scan_eq_threaded(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_byte_scan_eq_threaded")
  if size < 1048576
    return __uni_byte_scan_eq(data, size, needle)
  __uni_run_threaded_scan(data, size, 1, 2, 1, needle, 0, 0, 0, 0, 0, 0, 0)

-> __uni_byte_scan_any4_threaded(data, size, a, b, c, d) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_byte_scan_any4_threaded")
  if size < 1048576
    return __uni_byte_scan_any4(data, size, a, b, c, d)
  __uni_run_threaded_scan(data, size, 1, 3, 1, a, b, c, d, 0, 0, 0, 0)

-> __uni_byte_scan_any8_threaded(data, size, a, b, c, d, e, f, g, h) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_byte_scan_any8_threaded")
  if size < 1048576
    return __uni_byte_scan_any8(data, size, a, b, c, d, e, f, g, h)
  __uni_run_threaded_scan(data, size, 1, 4, 1, a, b, c, d, e, f, g, h)

-> __uni_byte_scan_count_any4_threaded(data, size, a, b, c, d) (i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_byte_scan_count_any4_threaded")
  if size < 1048576
    return __uni_byte_scan_count_any4(data, size, a, b, c, d)
  __uni_run_threaded_scan(data, size, 1, 5, 0, a, b, c, d, 0, 0, 0, 0)

-> __uni_byte_scan_count_any8_threaded(data, size, a, b, c, d, e, f, g, h) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_byte_scan_count_any8_threaded")
  if size < 1048576
    return __uni_byte_scan_count_any8(data, size, a, b, c, d, e, f, g, h)
  __uni_run_threaded_scan(data, size, 1, 6, 0, a, b, c, d, e, f, g, h)

-> __uni_u16_scan_count_threaded(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_u16_scan_count_threaded")
  if size < 524288
    return __uni_u16_scan_count(data, size, needle)
  __uni_run_threaded_scan(data, size, 2, 7, 0, needle, 0, 0, 0, 0, 0, 0, 0)

-> __uni_u16_scan_eq_threaded(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_u16_scan_eq_threaded")
  if size < 524288
    return __uni_u16_scan_eq(data, size, needle)
  __uni_run_threaded_scan(data, size, 2, 8, 1, needle, 0, 0, 0, 0, 0, 0, 0)

-> __uni_u32_scan_count_threaded(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_u32_scan_count_threaded")
  if size < 262144
    return __uni_u32_scan_count(data, size, needle)
  __uni_run_threaded_scan(data, size, 4, 9, 0, needle, 0, 0, 0, 0, 0, 0, 0)

-> __uni_u32_scan_eq_threaded(data, size, needle) (i64 i64 i64) i64
  Tungsten.export!("w_u32_scan_eq_threaded")
  if size < 262144
    return __uni_u32_scan_eq(data, size, needle)
  __uni_run_threaded_scan(data, size, 4, 10, 1, needle, 0, 0, 0, 0, 0, 0, 0)

# ---- String Byte Pointer, Length, First Byte, & UTF-8 Walkers ----

-> __uni_string_byte_ptr(str_wval) (i64) i64
  Tungsten.export!("w_string_byte_ptr")
  v = str_wval
  if __rt_is_rope?(v) != 0
    v = ccall_nobox("w_rope_flatten", v ## i64) ## i64
  tls_slot = __uni_tls_slot_addr(0)
  sc = raw_calloc(1, 32)
  __rt_str_data_into(v, sc, sc + 8, sc + 16)
  s_ptr = raw_load_u64(sc, 8)
  s_len = raw_load_u64(sc, 16)
  if s_ptr == sc
    raw_memcpy(tls_slot, sc, s_len + 1)
    s_ptr = tls_slot
  raw_free(sc)
  s_ptr

-> __uni_string_byte_length(str_wval) (i64) i64
  if __rt_is_rope?(str_wval) != 0
    return raw_load_u32(__rt_unbox_ptr(str_wval), 24)
  if __rt_is_stringy?(str_wval) == 0
    return 0
  mode = (str_wval >> 1) & 7
  if mode <= 5
    return mode
  if mode == 6
    cached = (str_wval >> 28) & 63
    if cached != 0
      return cached
    base = __rt_slab_base(0)
    if base != 0
      idx = (str_wval >> 4) & 16777215
      return raw_load_u8(base, idx * 32 + 1)
    return 0
  ws = __rt_as_heap_str(str_wval)
  if ws == 0
    return 0
  raw_load_u32(ws, 8) & 2147483647

-> __uni_string_first_byte(value) (i64) i64
  Tungsten.export!("w_string_first_byte")
  v = value
  if __rt_is_string?(v) != 0
    mode = (v >> 1) & 7
    if mode <= 5
      return mode == 0 ? -1 : ((v >> 4) & 255)
    if mode == 6
      base = __rt_slab_base(0)
      if base != 0
        idx = (v >> 4) & 16777215
        return raw_load_u8(base, idx * 32 + 2)
    else
      ws = __rt_as_heap_str(v)
      slen = raw_load_u32(ws, 8) & 2147483647
      return slen == 0 ? -1 : raw_load_u8(ws, 16)
  if __rt_is_rope?(v) != 0
    v = ccall_nobox("w_rope_flatten", v ## i64) ## i64
  if __rt_is_string?(v) == 0
    return -2
  sc = raw_calloc(1, 32)
  __rt_str_data_into(v, sc, sc + 8, sc + 16)
  len = raw_load_u64(sc, 16)
  res = len == 0 ? -1 : raw_load_u8(raw_load_u64(sc, 8), 0)
  raw_free(sc)
  res

-> __uni_utf8_index_width(s, remaining) (i64 i64) i64
  Tungsten.export!("w_rt_utf8_index_width")
  if remaining <= 0
    return 0
  c0 = raw_load_u8(s, 0)
  if c0 < 128
    return 1
  if c0 >= 194 && c0 <= 223 && remaining >= 2
    if (raw_load_u8(s, 1) & 192) == 128
      return 2
    return 1
  if c0 >= 224 && c0 <= 239 && remaining >= 3
    b1 = raw_load_u8(s, 1)
    b2 = raw_load_u8(s, 2)
    if (b1 & 192) == 128 && (b2 & 192) == 128
      if !(c0 == 224 && b1 < 160) && !(c0 == 237 && b1 > 159)
        return 3
    return 1
  if c0 >= 240 && c0 <= 244 && remaining >= 4
    b1 = raw_load_u8(s, 1)
    b2 = raw_load_u8(s, 2)
    b3 = raw_load_u8(s, 3)
    if (b1 & 192) == 128 && (b2 & 192) == 128 && (b3 & 192) == 128
      if !(c0 == 240 && b1 < 144) && !(c0 == 244 && b1 > 143)
        return 4
  1

-> __uni_bytes_valid_utf8_p(data, len) (i64 i64) i64
  Tungsten.export!("w_rt_bytes_valid_utf8_p", "i32")
  hi8 = -9187201950435737472
  i = 0
  while i < len
    while i + 8 <= len
      w = raw_load_u64(data, i)
      m = w & hi8
      if m != 0
        i += (cttz(m ## u64) ## i64) >> 3
        break
      i += 8
    while i < len && raw_load_u8(data, i) < 128
      i += 1
    if i >= len
      return 1
    c = raw_load_u8(data, i)
    if c >= 194 && c <= 223
      if i + 1 >= len || (raw_load_u8(data, i + 1) & 192) != 128
        return 0
      i += 2
    elsif (c & 240) == 224
      if i + 2 >= len
        return 0
      b1 = raw_load_u8(data, i + 1)
      b2 = raw_load_u8(data, i + 2)
      if (b1 & 192) != 128 || (b2 & 192) != 128
        return 0
      if (c == 224 && b1 < 160) || (c == 237 && b1 > 159)
        return 0
      i += 3
    else
      if i + 3 >= len
        return 0
      b1 = raw_load_u8(data, i + 1)
      b2 = raw_load_u8(data, i + 2)
      b3 = raw_load_u8(data, i + 3)
      if (b1 & 192) != 128 || (b2 & 192) != 128 || (b3 & 192) != 128
        return 0
      pair = (c << 8) | b1
      if pair < 61584 || pair > 62607
        return 0
      i += 4
  1

-> __uni_un_decode_at(s, len, i, width_ptr) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_un_decode_at", "i32")
  w = __uni_utf8_index_width(s + i, len - i)
  raw_store_u64(width_ptr, 0, w)
  c0 = raw_load_u8(s, i)
  if w == 1
    return c0
  cp = c0 & (127 >> w)
  k = 1
  while k < w
    cp = (cp << 6) | (raw_load_u8(s, i + k) & 63)
    k += 1
  cp

-> __uni_un_encode(cp, out) (i64 i64) i64
  if cp < 128
    raw_store_u8(out, 0, cp)
    return 1
  if cp < 2048
    raw_store_u8(out, 0, 192 | (cp >> 6))
    raw_store_u8(out, 1, 128 | (cp & 63))
    return 2
  if cp < 65536
    raw_store_u8(out, 0, 224 | (cp >> 12))
    raw_store_u8(out, 1, 128 | ((cp >> 6) & 63))
    raw_store_u8(out, 2, 128 | (cp & 63))
    return 3
  raw_store_u8(out, 0, 240 | (cp >> 18))
  raw_store_u8(out, 1, 128 | ((cp >> 12) & 63))
  raw_store_u8(out, 2, 128 | ((cp >> 6) & 63))
  raw_store_u8(out, 3, 128 | (cp & 63))
  4

# ---- UAX #15 Unicode Normalization (NFC / NFD / NFKC / NFKD) ----

-> __uni_string_normalize(recv, form) (i64 i64) i64
  Tungsten.export!("w_string_normalize")
  sc = raw_calloc(1, 48)
  __rt_str_data_into(recv, sc, sc + 8, sc + 16)
  s = raw_load_u64(sc, 8)
  len = raw_load_u64(sc, 16)
  if len == 0 || __rt_sext32(ccall_nobox("w_rt_string_ascii_p", recv ## i64) ## i64) != 0
    raw_free(sc)
    return recv & -2
  if __uni_tables_present(0) == 0
    raw_free(sc)
    __rt_raise(wvalue_bits("normalize: Unicode tables not linked (program does not reference String normalization)"))
  if __uni_bytes_valid_utf8_p(s, len) == 0
    raw_free(sc)
    return recv & -2

  compat = (form == 2 || form == 3) ? 1 : 0
  compose = (form == 0 || form == 2) ? 1 : 0
  dcap = len + 16
  d = raw_malloc(dcap * 4)
  dn = 0
  w_slot = sc + 24
  exp_slot = sc + 32

  i = 0
  while i < len
    cp = __uni_un_decode_at(s, len, i, w_slot)
    i += raw_load_u64(w_slot, 0)
    if cp >= 44032 && cp < 55204
      si = cp - 44032
      if dn + 3 > dcap
        dcap = dcap * 2 + 8
        d = raw_realloc(d, dcap * 4)
      raw_store_u32(d, dn * 4, 4352 + si / 588)
      dn += 1
      raw_store_u32(d, dn * 4, 4449 + (si % 588) / 28)
      dn += 1
      t = si % 28
      if t != 0
        raw_store_u32(d, dn * 4, 4519 + t)
        dn += 1
    else
      k = __uni_decomp(cp, compat, exp_slot)
      if k > 0
        exp = raw_load_u64(exp_slot, 0)
        if dn + k > dcap
          while dn + k > dcap
            dcap = dcap * 2 + 8
          d = raw_realloc(d, dcap * 4)
        j = 0
        while j < k
          raw_store_u32(d, dn * 4, raw_load_u32(exp, j * 4))
          dn += 1
          j += 1
      else
        if dn >= dcap
          dcap = dcap * 2 + 8
          d = raw_realloc(d, dcap * 4)
        raw_store_u32(d, dn * 4, cp)
        dn += 1

  # Canonical ordering: stable exchange walk over nonzero-ccc runs
  i = 1
  while i < dn
    cur_cp = raw_load_u32(d, i * 4)
    cc = __rt_sext32(ccall_nobox("un_ccc", cur_cp ## i64) ## i64)
    prev_cp = raw_load_u32(d, (i - 1) * 4)
    if cc != 0 && __rt_sext32(ccall_nobox("un_ccc", prev_cp ## i64) ## i64) > cc
      raw_store_u32(d, (i - 1) * 4, cur_cp)
      raw_store_u32(d, i * 4, prev_cp)
      i = i > 1 ? (i - 1) : (i + 1)
    else
      i += 1

  if compose != 0 && dn > 0
    on_cnt = 1
    c0_cc = __uni_ccc(raw_load_u32(d, 0))
    starter = c0_cc == 0 ? 0 : -1
    last_cc = c0_cc
    i = 1
    while i < dn
      cp2 = raw_load_u32(d, i * 4)
      cc2 = __rt_sext32(ccall_nobox("un_ccc", cp2 ## i64) ## i64)
      composed = 0
      if starter >= 0 && (last_cc == 0 || last_cc < cc2)
        st_cp = raw_load_u32(d, starter * 4)
        c_new = __rt_zext32(ccall_nobox("un_compose", st_cp ## i64, cp2 ## i64) ## i64)
        if c_new != 0
          raw_store_u32(d, starter * 4, c_new)
          composed = 1
      if composed == 0
        raw_store_u32(d, on_cnt * 4, cp2)
        if cc2 == 0
          starter = on_cnt
        last_cc = cc2
        on_cnt += 1
      i += 1
    dn = on_cnt

  out = raw_malloc(dn * 4 + 1)
  olen = 0
  i = 0
  while i < dn
    olen += __uni_un_encode(raw_load_u32(d, i * 4), out + olen)
    i += 1
  raw_free(d)
  is_asc = __rt_sext32(ccall_nobox("w_rt_bytes_ascii_p", out ## i64, olen ## i64) ## i64)
  result = ccall_nobox("w_rt_string_n_known_ascii", out ## i64, olen ## i64, is_asc ## i64) ## i64
  raw_free(out)
  raw_free(sc)
  result

# ---- UAX #29 Extended Grapheme Cluster Segmentation ----

-> __uni_string_grapheme_next(str_wval, byte_pos) (i64 i64) i64
  Tungsten.export!("w_string_grapheme_next")
  sc = raw_calloc(1, 32)
  __rt_str_data_into(str_wval, sc, sc + 8, sc + 16)
  s = raw_load_u64(sc, 8)
  len = raw_load_u64(sc, 16)
  bp = byte_pos < 0 ? 0 : byte_pos
  if bp >= len
    raw_free(sc)
    return len
  if __uni_tables_present(0) == 0
    raw_free(sc)
    __rt_raise(wvalue_bits("graphemes: Unicode tables not linked (program does not reference String segmentation)"))

  w_slot = sc + 24
  prev = __uni_un_decode_at(s, len, bp, w_slot)
  ca = __uni_gcb_class(prev)
  next_i = bp + raw_load_u64(w_slot, 0)
  ri_run = ca == 6 ? 1 : 0
  epz = __uni_ext_pic(prev) != 0 ? 1 : 0
  iv = __uni_incb(prev)
  incb_st = iv == 1 ? 1 : 0

  while next_i < len
    cur = __uni_un_decode_at(s, len, next_i, w_slot)
    w = raw_load_u64(w_slot, 0)
    cb = __uni_gcb_class(cur)
    cur_incb = __uni_incb(cur)
    cur_ep = __uni_ext_pic(cur)
    brk = 1
    if ca == 1 && cb == 2
      brk = 0
    elsif ca == 3 || ca == 1 || ca == 2
      brk = 1
    elsif cb == 3 || cb == 1 || cb == 2
      brk = 1
    elsif ca == 9 && (cb == 9 || cb == 10 || cb == 12 || cb == 13)
      brk = 0
    elsif (ca == 12 || ca == 10) && (cb == 10 || cb == 11)
      brk = 0
    elsif (ca == 13 || ca == 11) && cb == 11
      brk = 0
    elsif cb == 4 || cb == 5
      brk = 0
    elsif cb == 8
      brk = 0
    elsif ca == 7
      brk = 0
    elsif cur_incb == 1 && incb_st == 2
      brk = 0
    elsif ca == 5 && epz == 2 && cur_ep != 0
      brk = 0
    elsif ca == 6 && cb == 6
      brk = (ri_run & 1) == 0 ? 1 : 0
    else
      brk = 1
    if brk != 0
      raw_free(sc)
      return next_i

    if cb == 6
      ri_run += 1
    else
      ri_run = 0
    if cur_ep != 0
      epz = 1
    elsif epz == 1 && cb == 4
      epz = 1
    elsif epz == 1 && cb == 5
      epz = 2
    else
      epz = 0
    if cur_incb == 1
      incb_st = 1
    elsif incb_st >= 1 && cur_incb == 3
      incb_st = 2
    elsif incb_st >= 1 && cur_incb == 2
      incb_st = incb_st
    else
      incb_st = 0
    prev = cur
    ca = cb
    next_i += w

  raw_free(sc)
  len

# ---- Language Flag Cache & LexChar / Lex32 / Lex16 Packers ----
# State block at @__w_rt_unicode_state (320 bytes):
#   +0: used_slots (i64)
#   +8..+263: 8 cache slots * 32 bytes:
#     slot+0..+15: lang[16]
#     slot+16:     bits (i64)
#     slot+24:     flags_ptr (i64)

-> __uni_state_get(dummy) (i64) i64
  slot = __uni_state_slot_addr(dummy)
  st = raw_load_u64(slot, 0)
  if st != 0
    return st
  mem = raw_calloc(1, 2048)
  if raw_atomic_cas_u64(slot, 0, mem) == 0
    raw_free(mem)
    return raw_load_u64(slot, 0)
  mem

-> __uni_apply_runs_chunk(flags, expected_size, runs_wv) (i64 i64 i64) i64
  p = __alg_non_sso_data_ptr(runs_wv)
  rlen = __uni_string_byte_length(runs_wv)
  i = 0
  while i < rlen
    start = 0
    while i < rlen && raw_load_u8(p, i) != 58
      start = start * 10 + (raw_load_u8(p, i) - 48)
      i += 1
    i += 1
    run_len = 0
    while i < rlen && raw_load_u8(p, i) != 58
      run_len = run_len * 10 + (raw_load_u8(p, i) - 48)
      i += 1
    i += 1
    fl = 0
    while i < rlen && raw_load_u8(p, i) != 59
      fl = fl * 10 + (raw_load_u8(p, i) - 48)
      i += 1
    i += 1
    if start + run_len <= expected_size
      raw_memset(flags + start, fl, run_len)
  0

-> __uni_embedded_lang_flags(st, lang, bits, expected_size) (i64 i64 i64 i64) i64
  if !(bits == 64 || bits == 32)
    return 0
  if __rt_cstr_len(lang) != 8 || raw_memcmp(lang, __alg_non_sso_data_ptr(wvalue_bits("tungsten")), 8) != 0
    return 0
  flags = raw_calloc(1, expected_size)
  if flags == 0
    return 0
  # Compact decimal encoding of tungsten_lexflags.inc runs ("start:len:flag;..."), split under 2.5KB per line
  __uni_apply_runs_chunk(flags, expected_size, wvalue_bits("9:1:16;10:1:128;13:1:128;32:1:16;33:1:4;34:1:2;35:1:4;37:2:4;39:1:2;40:8:4;48:10:41;58:6:4;65:6:8;91:1:4;93:2:4;95:1:96;97:6:104;103:20:96;123:4:4;170:1:96;181:1:96;186:1:96;192:23:96;216:31:96;248:458:96;710:12:96;736:5:96;748:1:96;750:1:96;880:5:96;886:2:96;890:4:96;895:1:96;902:1:96;904:3:96;908:1:96;910:20:96;931:83:96;1015:139:96;1162:166:96;1329:38:96;1369:1:96;1376:41:96;1488:27:96;1519:4:96;1568:43:96;1646:2:96;1649:99:96;1749:1:96;1765:2:96;1774:2:96;1786:3:96;1791:1:96;1808:1:96;1810:30:96;1869:89:96;1969:1:96;1994:33:96;2036:2:96;2042:1:96;2048:22:96;2074:1:96;2084:1:96;2088:1:96;2112:25:96;2144:11:96;2160:24:96;2185:6:96;2208:42:96;2308:54:96;2365:1:96;2384:1:96;2392:10:96;2417:16:96;2437:8:96;2447:2:96;2451:22:96;2474:7:96;2482:1:96;2486:4:96;2493:1:96;2510:1:96;2524:2:96;2527:3:96;2544:2:96;2556:1:96;2565:6:96;2575:2:96;2579:22:96;2602:7:96;2610:2:96;2613:2:96;2616:2:96;2649:4:96;2654:1:96;2674:3:96;2693:9:96;2703:3:96;2707:22:96;2730:7:96;2738:2:96;2741:5:96;2749:1:96;2768:1:96;2784:2:96;2809:1:96;2821:8:96;2831:2:96;2835:22:96;2858:7:96;2866:2:96;2869:5:96;2877:1:96;2908:2:96;2911:3:96;2929:1:96;2947:1:96;2949:6:96;2958:3:96;2962:4:96;2969:2:96;2972:1:96;2974:2:96;2979:2:96;2984:3:96;2990:12:96;3024:1:96;3077:8:96;3086:3:96;3090:23:96;3114:16:96;3133:1:96;3160:3:96;3165:1:96;3168:2:96;3200:1:96;3205:8:96;3214:3:96;3218:23:96;3242:10:96;3253:5:96;3261:1:96;3293:2:96;3296:2:96;3313:2:96;3332:9:96;3342:3:96;3346:41:96;3389:1:96;3406:1:96;3412:3:96;3423:3:96;3450:6:96;3461:18:96;3482:24:96;3507:9:96;3517:1:96;3520:7:96;3585:48:96;3634:2:96;3648:7:96;3713:2:96;3716:1:96;3718:5:96;3724:24:96;3749:1:96;3751:10:96;3762:2:96;3773:1:96;3776:5:96;3782:1:96;3804:4:96;3840:1:96;3904:8:96;3913:36:96;3976:5:96;4096:43:96;4159:1:96;4176:6:96;4186:4:96;4193:1:96;4197:2:96;4206:3:96;4213:13:96;4238:1:96;4256:38:96;4295:1:96;4301:1:96;4304:43:96;4348:333:96;4682:4:96;4688:7:96;4696:1:96;4698:4:96;4704:41:96;4746:4:96;4752:33:96;4786:4:96;4792:7:96;4800:1:96;4802:4:96;4808:15:96;4824:57:96;4882:4:96;4888:67:96;4992:16:96;5024:86:96;5112:6:96;5121:620:96;"))
  __uni_apply_runs_chunk(flags, expected_size, wvalue_bits("5743:17:96;5761:26:96;5792:75:96;5873:8:96;5888:18:96;5919:19:96;5952:18:96;5984:13:96;5998:3:96;6016:52:96;6103:1:96;6108:1:96;6176:89:96;6272:5:96;6279:34:96;6314:1:96;6320:70:96;6400:31:96;6480:30:96;6512:5:96;6528:44:96;6576:26:96;6656:23:96;6688:53:96;6823:1:96;6917:47:96;6981:8:96;7043:30:96;7086:2:96;7098:44:96;7168:36:96;7245:3:96;7258:36:96;7296:11:96;7312:43:96;7357:3:96;7401:4:96;7406:6:96;7413:2:96;7418:1:96;7424:192:96;7680:278:96;7960:6:96;7968:38:96;8008:6:96;8016:8:96;8025:1:96;8027:1:96;8029:1:96;8031:31:96;8064:53:96;8118:7:96;8126:1:96;8130:3:96;8134:7:96;8144:4:96;8150:6:96;8160:13:96;8178:3:96;8182:7:96;8305:1:96;8319:1:96;8336:13:96;8450:1:96;8455:1:96;8458:10:96;8469:1:96;8473:5:96;8484:1:96;8486:1:96;8488:1:96;8490:4:96;8495:11:96;8508:4:96;8517:5:96;8526:1:96;8579:2:96;11264:229:96;11499:4:96;11506:2:96;11520:38:96;11559:1:96;11565:1:96;11568:56:96;11631:1:96;11648:23:96;11680:7:96;11688:7:96;11696:7:96;11704:7:96;11712:7:96;11720:7:96;11728:7:96;11736:7:96;11823:1:96;12293:2:96;12337:5:96;12347:2:96;12353:86:96;12445:3:96;12449:90:96;12540:4:96;12549:43:96;12593:94:96;12704:32:96;12784:16:96;13312:1:96;19903:1:96;19968:1:96;40959:1166:96;42192:46:96;42240:269:96;42512:16:96;42538:2:96;42560:47:96;42623:31:96;42656:70:96;42775:9:96;42786:103:96;42891:67:96;42960:2:96;42963:1:96;42965:8:96;42994:16:96;43011:3:96;43015:4:96;43020:23:96;43072:52:96;43138:50:96;43250:6:96;43259:1:96;43261:2:96;43274:28:96;43312:23:96;43360:29:96;43396:47:96;43471:1:96;43488:5:96;43494:10:96;43514:5:96;43520:41:96;43584:3:96;43588:8:96;43616:23:96;43642:1:96;43646:50:96;43697:1:96;43697:1:96;43701:2:96;43705:5:96;43712:1:96;43714:1:96;43739:3:96;43744:11:96;43762:3:96;43777:6:96;43785:6:96;43793:6:96;43808:7:96;43816:7:96;43824:43:96;43868:14:96;43888:115:96;44032:1:96;55203:1:96;55216:23:96;55243:49:96;63744:366:96;64112:106:96;64256:7:96;64275:5:96;64285:1:96;64287:10:96;64298:13:96;64312:5:96;64318:1:96;64320:2:96;64323:2:96;64326:108:96;64467:363:96;64848:64:96;64914:54:96;65008:12:96;65136:5:96;65142:135:96;65313:26:96;65345:26:96;65382:89:96;65474:6:96;65482:6:96;65490:6:96;65498:3:96;"))
  __uni_apply_runs_chunk(flags, expected_size, wvalue_bits("65536:12:96;65549:26:96;65576:19:96;65596:2:96;65599:15:96;65616:14:96;65664:123:96;66176:29:96;66208:49:96;66304:32:96;66349:20:96;66370:8:96;66384:38:96;66432:30:96;66464:36:96;66504:8:96;66560:158:96;66736:36:96;66776:36:96;66816:40:96;66864:52:96;66928:11:96;66940:15:96;66956:7:96;66964:2:96;66967:11:96;66979:15:96;66995:7:96;67003:2:96;67008:52:96;67072:311:96;67392:22:96;67424:8:96;67456:6:96;67463:42:96;67506:9:96;67584:6:96;67592:1:96;67594:44:96;67639:2:96;67644:1:96;67647:23:96;67680:23:96;67712:31:96;67808:19:96;67828:2:96;67840:22:96;67872:26:96;67968:56:96;68030:2:96;68096:1:96;68112:4:96;68117:3:96;68121:29:96;68192:29:96;68224:29:96;68288:8:96;68297:28:96;68352:54:96;68416:22:96;68448:19:96;68480:18:96;68608:73:96;68736:51:96;68800:51:96;68864:36:96;68938:28:96;68975:23:96;69248:42:96;69296:2:96;69314:3:96;69376:29:96;69415:1:96;69424:22:96;69488:18:96;69552:21:96;69600:23:96;69635:53:96;69745:2:96;69749:1:96;69763:45:96;69840:25:96;69891:36:96;69956:1:96;69959:1:96;69968:35:96;70006:1:96;70019:48:96;70081:4:96;70106:1:96;70108:1:96;70144:18:96;70163:25:96;70207:2:96;70272:7:96;70280:1:96;70282:4:96;70287:15:96;70303:10:96;70320:47:96;70405:8:96;70415:2:96;70419:22:96;70442:7:96;70450:2:96;70453:5:96;70461:1:96;70480:1:96;70493:5:96;70528:10:96;70539:1:96;70542:1:96;70544:38:96;70583:1:96;70609:1:96;70611:1:96;70656:53:96;70727:4:96;70751:3:96;70784:48:96;70852:2:96;70855:1:96;71040:47:96;71128:4:96;71168:48:96;71236:1:96;71296:43:96;71352:1:96;71424:27:96;71488:7:96;71680:44:96;71840:64:96;71935:8:96;71945:1:96;71948:8:96;71957:2:96;71960:24:96;71999:1:96;72001:1:96;72096:8:96;72106:39:96;"))
  __uni_apply_runs_chunk(flags, expected_size, wvalue_bits("72161:1:96;72163:1:96;72192:1:96;72203:40:96;72250:1:96;72272:1:96;72284:46:96;72349:1:96;72368:73:96;72640:33:96;72704:9:96;72714:37:96;72768:1:96;72818:30:96;72960:7:96;72968:2:96;72971:38:96;73030:1:96;73056:6:96;73063:2:96;73066:32:96;73112:1:96;73440:19:96;73474:1:96;73476:13:96;73490:34:96;73648:1:96;73728:922:96;74880:196:96;77712:97:96;77824:1072:96;78913:6:96;78944:3995:96;82944:583:96;90368:30:96;92160:569:96;92736:31:96;92784:79:96;92880:30:96;92928:48:96;92992:4:96;93027:21:96;93053:19:96;93504:45:96;93760:64:96;93952:75:96;94032:1:96;94099:13:96;94176:2:96;94179:1:96;94208:1:96;100343:1:96;100352:1238:96;101631:2:96;101640:1:96;110576:4:96;110581:7:96;110589:2:96;110592:291:96;110898:1:96;110928:3:96;110933:1:96;110948:4:96;110960:396:96;113664:107:96;113776:13:96;113792:9:96;113808:10:96;119808:85:96;119894:71:96;119966:2:96;119970:1:96;119973:2:96;119977:4:96;119982:12:96;119995:1:96;119997:7:96;120005:65:96;120071:4:96;120077:8:96;120086:7:96;120094:28:96;120123:4:96;120128:5:96;120134:1:96;120138:7:96;120146:340:96;120488:25:96;120514:25:96;120540:31:96;120572:25:96;120598:31:96;120630:25:96;120656:31:96;120688:25:96;120714:31:96;120746:25:96;120772:8:96;122624:31:96;122661:6:96;122928:62:96;123136:45:96;123191:7:96;123214:1:96;123536:30:96;123584:44:96;124112:28:96;124368:30:96;124400:1:96;124896:7:96;124904:4:96;124909:2:96;124912:15:96;124928:197:96;125184:68:96;125259:1:96;126464:4:96;126469:27:96;126497:2:96;126500:1:96;126503:1:96;126505:10:96;126516:4:96;126521:1:96;126523:1:96;126530:1:96;126535:1:96;126537:1:96;126539:1:96;126541:3:96;126545:2:96;126548:1:96;126551:1:96;126553:1:96;126555:1:96;126557:1:96;126559:1:96;126561:2:96;126564:1:96;126567:4:96;126572:7:96;126580:4:96;126585:4:96;126590:1:96;126592:10:96;126603:17:96;126625:3:96;126629:5:96;126635:17:96;131072:1:96;173791:1:96;173824:1:96;177977:1:96;177984:1:96;178205:1:96;178208:1:96;183969:1:96;183984:1:96;191456:1:96;191472:1:96;192093:1:96;194560:542:96;196608:1:96;201546:1:96;201552:1:96;205743:1:96;"))
  if bits == 64 && 8748 <= expected_size
    raw_store_u8(flags, 8747, 96)
  used = raw_load_u64(st, 0)
  slot_p = st + 8 + used * 32
  raw_store_u64(st, 0, used + 1)
  raw_memcpy(slot_p, lang, 8)
  raw_store_u8(slot_p, 8, 0)
  raw_store_u64(slot_p, 16, bits)
  raw_store_u64(slot_p, 24, flags)
  flags

-> __uni_try_open_table(buf, prefix_ptr, prefix_len, lang, lang_len, suffix_ptr, suffix_len) (i64 i64 i64 i64 i64 i64 i64) i64
  # Build "<prefix>languages/<lang>/<lang>.<suffix>\0" in buf
  total = prefix_len + 10 + lang_len + 1 + lang_len + 1 + suffix_len
  if total >= 4090
    return -1
  pos = 0
  if prefix_len > 0
    raw_memcpy(buf, prefix_ptr, prefix_len)
    pos += prefix_len
  raw_memcpy(buf + pos, __alg_non_sso_data_ptr(wvalue_bits("languages/")), 10)
  pos += 10
  raw_memcpy(buf + pos, lang, lang_len)
  pos += lang_len
  raw_store_u8(buf, pos, 47)
  pos += 1
  raw_memcpy(buf + pos, lang, lang_len)
  pos += lang_len
  raw_store_u8(buf, pos, 46)
  pos += 1
  raw_memcpy(buf + pos, suffix_ptr, suffix_len)
  pos += suffix_len
  raw_store_u8(buf, pos, 0)
  __rt_open3(buf, 0, 0)

-> __uni_load_lang_flags(lang, bits) (i64 i64) i64
  Tungsten.export!("w_rt_load_lang_flags")
  st = __uni_state_get(0)
  used = raw_load_u64(st, 0)
  lang_len = __rt_cstr_len(lang)
  i = 0
  while i < used
    sp = st + 8 + i * 32
    if raw_load_u64(sp, 16) == bits && __rt_cstr_len(sp) == lang_len && raw_memcmp(sp, lang, lang_len) == 0
      return raw_load_u64(sp, 24)
    i += 1
  if used >= 8
    ccall_nobox("w_rt_die", __alg_non_sso_data_ptr(wvalue_bits("lang flag cache full")) ## i64)
  if lang_len >= 16
    ccall_nobox("w_rt_die", __alg_non_sso_data_ptr(wvalue_bits("lang name too long")) ## i64)

  expected_size = bits == 16 ? 256 : 1114112
  suf_wv = wvalue_bits("lex64_pad") ## i64
  if bits == 16
    suf_wv = wvalue_bits("lex16_pad") ## i64
  elsif bits == 32
    suf_wv = wvalue_bits("lex32_pad") ## i64
  suf_ptr = __alg_non_sso_data_ptr(suf_wv)
  suf_len = 5
  buf = raw_calloc(1, 4160)
  fd = __uni_try_open_table(buf, 0, 0, lang, lang_len, suf_ptr, suf_len)
  if fd < 0
    root_p = getenv(__alg_non_sso_data_ptr(wvalue_bits("TUNGSTEN_ROOT")))
    if root_p != 0 && raw_load_u8(root_p, 0) != 0
      rlen = __rt_cstr_len(root_p)
      raw_memcpy(buf + 2048, root_p, rlen)
      raw_store_u8(buf + 2048, rlen, 47)
      fd = __uni_try_open_table(buf, buf + 2048, rlen + 1, lang, lang_len, suf_ptr, suf_len)
  if fd < 0
    rtdir_wv = ccall_nobox("w_runtime_dir") ## i64
    rtdir_p = ccall_nobox("w_rt_as_str", rtdir_wv ## i64) ## i64
    rtlen = __rt_cstr_len(rtdir_p)
    if rtlen > 0 && rtlen < 1900
      raw_memcpy(buf + 2048, rtdir_p, rtlen)
      raw_memcpy(buf + 2048 + rtlen, __alg_non_sso_data_ptr(wvalue_bits("/../__pad")), 4)
      fd = __uni_try_open_table(buf, buf + 2048, rtlen + 4, lang, lang_len, suf_ptr, suf_len)
  if fd < 0 && bits == 64
    cp_suf = __alg_non_sso_data_ptr(wvalue_bits("codepoints"))
    fd = __uni_try_open_table(buf, 0, 0, lang, lang_len, cp_suf, 10)
    if fd < 0
      root_p2 = getenv(__alg_non_sso_data_ptr(wvalue_bits("TUNGSTEN_ROOT")))
      if root_p2 != 0 && raw_load_u8(root_p2, 0) != 0
        rlen2 = __rt_cstr_len(root_p2)
        raw_memcpy(buf + 2048, root_p2, rlen2)
        raw_store_u8(buf + 2048, rlen2, 47)
        fd = __uni_try_open_table(buf, buf + 2048, rlen2 + 1, lang, lang_len, cp_suf, 10)
    if fd < 0
      rtdir_wv2 = ccall_nobox("w_runtime_dir") ## i64
      rtdir_p2 = ccall_nobox("w_rt_as_str", rtdir_wv2 ## i64) ## i64
      rtlen2 = __rt_cstr_len(rtdir_p2)
      if rtlen2 > 0 && rtlen2 < 1900
        raw_memcpy(buf + 2048, rtdir_p2, rtlen2)
        raw_memcpy(buf + 2048 + rtlen2, __alg_non_sso_data_ptr(wvalue_bits("/../__pad")), 4)
        fd = __uni_try_open_table(buf, buf + 2048, rtlen2 + 4, lang, lang_len, cp_suf, 10)
  if fd < 0
    raw_free(buf)
    return __uni_embedded_lang_flags(st, lang, bits, expected_size)

  actual_size = lseek(fd, 0, 2)
  lseek(fd, 0, 0)
  if actual_size != expected_size
    close(fd)
    raw_free(buf)
    return 0
  flags = raw_malloc(expected_size)
  if flags == 0
    close(fd)
    raw_free(buf)
    return 0
  got = 0
  while got < expected_size
    n = read(fd, flags + got, expected_size - got)
    if n <= 0
      break
    got += n
  close(fd)
  raw_free(buf)
  if got != expected_size
    raw_free(flags)
    return 0

  slot_p = st + 8 + used * 32
  raw_store_u64(st, 0, used + 1)
  raw_memcpy(slot_p, lang, lang_len)
  raw_store_u8(slot_p, lang_len, 0)
  raw_store_u64(slot_p, 16, bits)
  raw_store_u64(slot_p, 24, flags)
  flags

-> __uni_lexchar_lang(cp, lang_flags, lc_blocks, lc_index) (i64 i64 i64 i64) i64
  cached = 0
  if cp >= 1114112
    cached = -1055531162603648
  else
    blk_idx = raw_load_u16(lc_index, (cp >> 8) * 2)
    cached = raw_load_u64(lc_blocks, (blk_idx * 256 + (cp & 255)) * 8)
  with_cp = cached | (cp << 18)
  (with_cp & -2048) | raw_load_u8(lang_flags, cp)

-> __uni_string_to_lexchars_lang(str, str_len, lang_flags) (i64 i64 i64) i64
  Tungsten.export!("w_rt_string_to_lexchars_lang")
  sc = raw_calloc(1, 16)
  if __uni_lexchar_tables(sc, sc + 8) == 0
    raw_free(sc)
    __rt_raise(wvalue_bits("lex-char tables not linked"))
  lc_blocks = raw_load_u64(sc, 0)
  lc_index = raw_load_u64(sc, 8)
  raw_free(sc)

  result = ccall_nobox("w_array_new", 65 ## i64, (str_len + 16) ## i64) ## i64
  ta = __rt_as_array(result)
  data = raw_load_u64(ta, 16)
  p = 0
  idx = 0
  while p < str_len
    b0 = raw_load_u8(str, p)
    if b0 < 128
      while p < str_len
        b = raw_load_u8(str, p)
        if b >= 128
          break
        raw_store_u64(data, idx * 8, __uni_lexchar_lang(b, lang_flags, lc_blocks, lc_index))
        idx += 1
        p += 1
    else
      cp = 0
      clen = 1
      if b0 < 224
        cp = (b0 & 31) << 6
        clen = 2
      elsif b0 < 240
        cp = (b0 & 15) << 12
        clen = 3
      else
        cp = (b0 & 7) << 18
        clen = 4
      k = 1
      while k < clen && p + k < str_len
        cp = cp | ((raw_load_u8(str, p + k) & 63) << (6 * (clen - 1 - k)))
        k += 1
      raw_store_u64(data, idx * 8, __uni_lexchar_lang(cp, lang_flags, lc_blocks, lc_index))
      idx += 1
      p += (p + clen <= str_len) ? clen : (str_len - p)

  sentinel = -1055531162664960
  s = 0
  while s < 16
    raw_store_u64(data, (idx + s) * 8, sentinel)
    s += 1
  raw_store_u32(ta, 8, idx)
  result

-> __uni_string_to_lex32_lang(str, str_len, lex32_flags) (i64 i64 i64) i64
  Tungsten.export!("w_rt_string_to_lex32_lang")
  result = ccall_nobox("w_array_new", 32 ## i64, (str_len + 16) ## i64) ## i64
  ta = __rt_as_array(result)
  data = raw_load_u64(ta, 16)
  p = 0
  idx = 0
  while p < str_len
    b0 = raw_load_u8(str, p)
    if b0 < 128
      while p < str_len
        b = raw_load_u8(str, p)
        if b >= 128
          break
        raw_store_u32(data, idx * 4, (b << 11) | raw_load_u8(lex32_flags, b))
        idx += 1
        p += 1
    else
      cp = 0
      clen = 1
      if b0 < 224
        cp = (b0 & 31) << 6
        clen = 2
      elsif b0 < 240
        cp = (b0 & 15) << 12
        clen = 3
      else
        cp = (b0 & 7) << 18
        clen = 4
      k = 1
      while k < clen && p + k < str_len
        cp = cp | ((raw_load_u8(str, p + k) & 63) << (6 * (clen - 1 - k)))
        k += 1
      fl = cp < 1114112 ? raw_load_u8(lex32_flags, cp) : 0
      raw_store_u32(data, idx * 4, (cp << 11) | fl)
      idx += 1
      p += (p + clen <= str_len) ? clen : (str_len - p)

  s = 0
  while s < 16
    raw_store_u32(data, (idx + s) * 4, 0)
    s += 1
  raw_store_u32(ta, 8, idx)
  result

-> __uni_string_to_lex16_lang(str, str_len, lex16_flags, lex64_flags) (i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_string_to_lex16_lang")
  result = ccall_nobox("w_array_new", 16 ## i64, (str_len + 16) ## i64) ## i64
  ta = __rt_as_array(result)
  data = raw_load_u64(ta, 16)
  p = 0
  idx = 0
  while p < str_len
    b0 = raw_load_u8(str, p)
    cp = 0
    clen = 1
    if b0 < 128
      cp = b0
      clen = 1
    elsif b0 < 224
      cp = (b0 & 31) << 6
      clen = 2
    elsif b0 < 240
      cp = (b0 & 15) << 12
      clen = 3
    else
      cp = (b0 & 7) << 18
      clen = 4
    k = 1
    while k < clen && p + k < str_len
      cp = cp | ((raw_load_u8(str, p + k) & 63) << (6 * (clen - 1 - k)))
      k += 1
    packed = 0
    if cp < 128
      packed = (cp << 8) | raw_load_u8(lex16_flags, cp)
    else
      fl = (lex64_flags != 0 && cp < 1114112) ? raw_load_u8(lex64_flags, cp) : 0
      packed = (128 << 8) | fl
    raw_store_u16(data, idx * 2, packed)
    idx += 1
    p += (p + clen <= str_len) ? clen : (str_len - p)

  s = 0
  while s < 16
    raw_store_u16(data, (idx + s) * 2, 0)
    s += 1
  raw_store_u32(ta, 8, idx)
  result


# ==============================================================================
# Zero-Copy Binary Table Loaders (data/unicode_tables.bin & data/lexchar_tables.bin)
# + Char Boxing (w_box_char, w_char_new) & LexChar Helpers
# ==============================================================================

fn __uni_mmap_readonly_fd(fd, size) (i64 i64) i64
  p = mmap(0, size, 1, 2, fd, 0)
  if p == -1
    return 0
  p

fn __uni_try_open_data_file(rel_wv) (i64) i64
  rel_p = __alg_non_sso_data_ptr(rel_wv)
  rel_n = __rt_cstr_len(rel_p)
  fd = __rt_open3(rel_p, 0, 0)
  if fd >= 0
    return fd
  buf = stack_alloc(2048)
  root_p = getenv(__alg_non_sso_data_ptr(wvalue_bits("TUNGSTEN_ROOT")))
  if root_p != 0 && raw_load_u8(root_p, 0) != 0
    rn = __rt_cstr_len(root_p)
    if rn + 1 + rel_n < 2000
      raw_memcpy(buf, root_p, rn)
      raw_store_u8(buf, rn, 47)
      raw_memcpy(buf + rn + 1, rel_p, rel_n + 1)
      fd = __rt_open3(buf, 0, 0)
      if fd >= 0
        return fd
  rtdir_wv = ccall_nobox("w_runtime_dir") ## i64
  rtdir_p = ccall_nobox("w_rt_as_str", rtdir_wv) ## i64
  rtn = __rt_cstr_len(rtdir_p)
  if rtn > 0 && rtn + 4 + rel_n < 2000
    raw_memcpy(buf, rtdir_p, rtn)
    raw_memcpy(buf + rtn, __alg_non_sso_data_ptr(wvalue_bits("/../__pad")), 4)
    raw_memcpy(buf + rtn + 4, rel_p, rel_n + 1)
    fd = __rt_open3(buf, 0, 0)
    if fd >= 0
      return fd
  hkey = stack_alloc(8)
  raw_store_u64(hkey, 0, 0x0000_0000_454D_4F48)
  home_p = getenv(hkey)
  if home_p != 0 && raw_load_u8(home_p, 0) != 0
    hn = __rt_cstr_len(home_p)
    if hn + 11 + rel_n < 2000
      raw_memcpy(buf, home_p, hn)
      raw_memcpy(buf + hn, __alg_non_sso_data_ptr(wvalue_bits("/.tungsten/")), 11)
      raw_memcpy(buf + hn + 11, rel_p, rel_n + 1)
      fd = __rt_open3(buf, 0, 0)
      if fd >= 0
        return fd
  -1

fn __uni_load_mmap_once(slot_addr, rel_wv, expected_bytes) (i64 i64 i64) i64
  cur = raw_load_i64(slot_addr, 0)
  if cur != 0
    return cur > 0 ? cur : 0
  fd = __uni_try_open_data_file(rel_wv)
  if fd < 0
    raw_atomic_cas_u64(slot_addr, 0, -1)
    return 0
  sz = lseek(fd, 0, 2)
  lseek(fd, 0, 0)
  if sz != expected_bytes
    close(fd)
    raw_atomic_cas_u64(slot_addr, 0, -1)
    return 0
  mapped = __uni_mmap_readonly_fd(fd, expected_bytes)
  close(fd)
  if mapped == 0
    raw_atomic_cas_u64(slot_addr, 0, -1)
    return 0
  if raw_atomic_cas_u64(slot_addr, 0, mapped) == 0
    munmap(mapped, expected_bytes)
    v2 = raw_load_i64(slot_addr, 0)
    return v2 > 0 ? v2 : 0
  mapped

fn __uni_lexchar_tables(blocks_out, index_out) (i64 i64) i64
  Tungsten.export!("w_lexchar_tables", "i32(ptr,ptr)")
  st = __uni_state_get(0)
  base = __uni_load_mmap_once(st + 264, wvalue_bits("data/lexchar_tables.bin"), 365056)
  if base == 0
    return 0
  raw_store_u64(blocks_out, 0, base)
  raw_store_u64(index_out, 0, base + 356352)
  1

fn __uni_utab_base() i64
  Tungsten.inline!
  st = __uni_state_get(0)
  __uni_load_mmap_once(st + 272, wvalue_bits("data/unicode_tables.bin"), 337680)

fn __uni_tables_present(dummy) (i64) i64
  Tungsten.export!("un_tables_present", "i32()")
  __uni_utab_base() != 0 ? 1 : 0

fn __uni_bsearch_u32(keys_ptr, n, k) (i64 i64 i64) i64
  Tungsten.inline!
  uk = k & 0xFFFF_FFFF
  lo = 0
  hi = n
  while lo < hi
    mid = (lo + hi) >> 1
    mv = raw_load_u32(keys_ptr, mid * 4)
    if mv < uk
      lo = mid + 1
    elsif mv > uk
      hi = mid
    else
      return mid
  -1

fn __uni_ccc(cp) (i64) i64
  Tungsten.export!("un_ccc", "i32(i32)")
  base = __uni_utab_base()
  if base == 0
    return 0
  i = __uni_bsearch_u32(base + 312120, 934, cp)
  i < 0 ? 0 : raw_load_u8(base + 315856, i)

fn __uni_decomp(cp, compat, out_ptr_slot) (i64 i64 i64) i64
  Tungsten.export!("un_decomp", "i32(i32,i32,ptr)")
  base = __uni_utab_base()
  if base == 0
    return 0
  keys = compat != 0 ? (base + 228040) : (base + 197584)
  idx_p = compat != 0 ? (base + 251696) : (base + 205912)
  pool = compat != 0 ? (base + 275352) : (base + 214240)
  n = compat != 0 ? 5913 : 2081
  i = __uni_bsearch_u32(keys, n, cp)
  if i < 0
    return 0
  iv = raw_load_u32(idx_p, i * 4)
  raw_store_u64(out_ptr_slot, 0, pool + ((iv >> 8) * 4))
  iv & 255

fn __uni_compose(a_in, b_in) (i64 i64) i64
  Tungsten.export!("un_compose", "i32(i32,i32)")
  a = a_in & 0xFFFF_FFFF
  b = b_in & 0xFFFF_FFFF
  if a >= 0x1100 && a < 0x1113 && b >= 0x1161 && b < 0x1176
    return 0xAC00 + (((a - 0x1100) * 21) + (b - 0x1161)) * 28
  if a >= 0xAC00 && a < 0xD7A4 && ((a - 0xAC00) % 28) == 0 && b > 0x11A7 && b < 0x11C3
    return a + (b - 0x11A7)
  base = __uni_utab_base()
  if base == 0
    return 0
  key = ((a << 32) | b) ## u64
  keys_p = base + 186048
  vals_p = base + 193736
  lo = 0
  hi = 961
  while lo < hi
    mid = (lo + hi) >> 1
    mk = raw_load_u64(keys_p, mid * 8) ## u64
    if mk < key
      lo = mid + 1
    elsif mk > key
      hi = mid
    else
      return raw_load_u32(vals_p, mid * 4)
  0

fn __uni_gcb_class(cp_in) (i64) i64
  Tungsten.export!("un_gcb_class", "i32(i32)")
  base = __uni_utab_base()
  if base == 0
    return 0
  cp = cp_in & 0xFFFF_FFFF
  lo_p = base + 316792
  hi_p = base + 322472
  cls_p = base + 328152
  lo = 0
  hi = 1419
  while lo < hi
    mid = (lo + hi) >> 1
    if raw_load_u32(hi_p, mid * 4) < cp
      lo = mid + 1
    elsif raw_load_u32(lo_p, mid * 4) > cp
      hi = mid
    else
      return raw_load_u8(cls_p, mid)
  0

fn __uni_incb(cp_in) (i64) i64
  Tungsten.export!("un_incb", "i32(i32)")
  base = __uni_utab_base()
  if base == 0
    return 0
  cp = cp_in & 0xFFFF_FFFF
  lo_p = base + 333720
  hi_p = base + 335480
  val_p = base + 337240
  lo = 0
  hi = 439
  while lo < hi
    mid = (lo + hi) >> 1
    if raw_load_u32(hi_p, mid * 4) < cp
      lo = mid + 1
    elsif raw_load_u32(lo_p, mid * 4) > cp
      hi = mid
    else
      return raw_load_u8(val_p, mid)
  0

fn __uni_ext_pic(cp_in) (i64) i64
  Tungsten.export!("un_extended_pictographic", "i32(i32)")
  base = __uni_utab_base()
  if base == 0
    return 0
  cp = cp_in & 0xFFFF_FFFF
  lo_p = base + 329576
  hi_p = base + 331648
  lo = 0
  hi = 517
  while lo < hi
    mid = (lo + hi) >> 1
    if raw_load_u32(hi_p, mid * 4) < cp
      lo = mid + 1
    elsif raw_load_u32(lo_p, mid * 4) > cp
      hi = mid
    else
      return 1
  0

fn __uni_pack_char_from_meta(cp, meta) (i64 i64) i64
  Tungsten.alwaysinline!
  cat = (meta >> 19) & 31
  wid = (meta >> 17) & 3
  cd = (meta >> 8) & 511
  dv = (meta >> 4) & 15
  em = (meta >> 3) & 1
  pr = meta & 1
  rd = cat == 5 ? 1 : 0
  rw = (cat <= 4 || rd != 0 || cp == 95) ? 1 : 0
  # \s: separators, tab to carriage return, and NEL (Unicode White_Space).
  rs = ((cat >= 8 && cat <= 10) || (cp >= 9 && cp <= 13) || cp == 0x85) ? 1 : 0
  (0xFFFC_C000_0000_0000 ## i64) | (cp << 25) | (em << 24) | (pr << 23) | (dv << 19) | (cd << 10) | (wid << 8) | (cat << 3) | (rs << 2) | (rw << 1) | rd

fn __uni_ensure_ascii_tables(st) (i64) i64
  if raw_load_u64(st, 280) != 0
    return 0
  __cry_decode_hex_u8_table(st + 288, wvalue_bits("00000000000000000080000000000000000000000000000000000000000000008000000000000000000000000000000069696969696969696969000000000000004c4c4c4c4c4c44444444444444444444444444444444444444440000000070007a7a7a7a7a7a72727272727272727272727272727272727272720000000000"), 128)
  tmp = stack_alloc(512)
  __cry_decode_hex_u32_table(tmp, wvalue_bits("00c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f200c800f2004200f300a200f300a200f300a200fb00b200f300a200f300a200f300a200f3008200f3008a00f300a200fb00aa00f300a200f3007a00f300a200f300a200f3002a000b002a001b002a002b002a003b002a004b002a005b002a006b002a007b002a008b002a009b00a200f300a200f300aa00f300aa00f300aa00f300a200f300a200f3000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7000220f7008200f300a200f3008a00f300ba00f3007200f300ba00f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3000be0f3008200f300aa00f3008a00f300aa00f300c800f2"), 128)
  i = 0
  while i < 128
    m = raw_load_u32(tmp, i * 4)
    raw_store_u64(st + 512, i * 8, __uni_pack_char_from_meta(i, m))
    i += 1
  raw_store_u64(st, 280, 1)
  0

fn w_char_lookup(cp_in) (i64) i64
  Tungsten.export!("w_char_lookup", "i32(i32)")
  cp = cp_in & 0xFFFF_FFFF
  if cp >= 0x110000
    return 0x03EA00F0
  base = __uni_utab_base()
  if base == 0
    return 0x03EA00F0
  blk = raw_load_u16(base + 177344, (cp >> 8) * 2)
  raw_load_u32(base + 192, (blk * 256 + (cp & 255)) * 4)

fn w_box_char(cp_in) (i64) i64
  Tungsten.export!("w_box_char", "i64(i32)")
  cp = cp_in & 0xFFFF_FFFF
  if cp < 128
    st = __uni_state_get(0)
    if raw_load_u64(st, 280) == 0
      __uni_ensure_ascii_tables(st)
    return raw_load_u64(st + 512, cp * 8)
  if cp >= 0x110000
    cp = 0xFFFD
  meta = w_char_lookup(cp)
  __uni_pack_char_from_meta(cp, meta)

fn w_char_new(v) (i64) i64
  Tungsten.export!("w_char_new")
  if ((v ## u64) & 0xFFFF_C000_0000_0000) == 0xFFFC_C000_0000_0000
    return v
  cp = __rt_unbox_int(v)
  if cp < 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)
    __rt_raise(wvalue_bits("invalid Unicode scalar value"))
  w_box_char(cp)

fn w_lexchar(codepoint) (i64) i64
  Tungsten.export!("w_lexchar")
  if codepoint >= 0 && codepoint < 128
    st = __uni_state_get(0)
    if raw_load_u64(st, 280) == 0
      __uni_ensure_ascii_tables(st)
    return __rt_box_int(raw_load_u8(st + 288, codepoint))
  __rt_box_int(0)

fn w_rt_string_to_lexchars(str, str_len) (i64 i64) i64
  Tungsten.export!("w_rt_string_to_lexchars")
  sc = stack_alloc(16)
  if __uni_lexchar_tables(sc, sc + 8) == 0
    __rt_raise(wvalue_bits("lexchars: lexer tables not linked (program does not reference .lexchars)"))
  lc_blocks = raw_load_u64(sc, 0)
  lc_index = raw_load_u64(sc, 8)
  result = ccall_nobox("w_array_new", 65 ## i64, (str_len + 1) ## i64) ## i64
  ta = __rt_as_array(result)
  data = raw_load_u64(ta, 16)
  p = 0
  idx = 0
  while p < str_len
    b0 = raw_load_u8(str, p)
    if b0 < 128
      while p < str_len
        b = raw_load_u8(str, p)
        if b >= 128
          break
        blk = raw_load_u16(lc_index, (b >> 8) * 2)
        cached = raw_load_u64(lc_blocks, (blk * 256 + (b & 255)) * 8)
        raw_store_u64(data, idx * 8, cached | (b << 18))
        idx += 1
        p += 1
    else
      cp = 0
      clen = 1
      if b0 < 224
        cp = (b0 & 31) << 6
        clen = 2
      elsif b0 < 240
        cp = (b0 & 15) << 12
        clen = 3
      else
        cp = (b0 & 7) << 18
        clen = 4
      k = 1
      while k < clen && p + k < str_len
        cp = cp | ((raw_load_u8(str, p + k) & 63) << (6 * (clen - 1 - k)))
        k += 1
      cached2 = (0xFFFC_4000_0000_EF80 ## i64)
      if cp < 0x110000
        blk2 = raw_load_u16(lc_index, (cp >> 8) * 2)
        cached2 = raw_load_u64(lc_blocks, (blk2 * 256 + (cp & 255)) * 8)
      raw_store_u64(data, idx * 8, cached2 | (cp << 18))
      idx += 1
      p += (p + clen <= str_len) ? clen : (str_len - p)
  raw_store_u64(data, idx * 8, (0xFFFC_4000_0000_0000 ## i64))
  raw_store_u32(ta, 8, idx)
  result

fn w_lexchar_scan_bench(lc_arr, count) (i64 i64) i64
  Tungsten.export!("w_lexchar_scan_bench")
  arr = __rt_as_array(lc_arr)
  data = raw_load_u64(arr, 16) + raw_load_i32(arr, 4) * 8
  pos = 0
  token_count = 0
  while pos < count
    v = raw_load_u64(data, pos * 8)
    flags = v & 127
    cp = (v >> 18) & 0x1F_FFFF
    if (flags & 16) != 0
      pos += 1
      while pos < count && (raw_load_u64(data, pos * 8) & 16) != 0
        pos += 1
    elsif cp == 10
      pos += 1
    elsif (flags & 64) != 0
      pos += 1
      while pos < count && (raw_load_u64(data, pos * 8) & 32) != 0
        pos += 1
      token_count += 1
    elsif ((v >> 7) & 15) != 15
      pos += 1
      while pos < count && ((raw_load_u64(data, pos * 8) >> 7) & 15) != 15
        pos += 1
      token_count += 1
    else
      pos += 1
      token_count += 1
  __rt_box_int(token_count)

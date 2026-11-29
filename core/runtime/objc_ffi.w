# core/runtime/objc_ffi.w — Pure-Tungsten C, CoreFoundation & Objective-C FFI.
#
# Zero-C dynamic FFI layer for macOS and Linux platform bridges:
#   - `- data (raw)` views over runtime headers (`RawWArray`, `RawWBigArray`,
#     `RawWMmap`) and C/Objective-C ABI structs (`ObjCStackBlock`,
#     `ObjCBlockDescriptor`, `RawCGPoint`, `RawCGRect`, `RawCGAffineTransform`).
#   - Cross-architecture (`arm64` + `x86_64`) indirect call trampolines via
#     embedded `ll <<~IR` so LLVM lowers every parameter/return type to the
#     exact target C / Objective-C calling convention.
#   - Cached `dlopen`/`dlsym`, `sel_registerName`, `objc_getClass`, dynamic
#     class registration (`objc_allocateClassPair`, `class_addMethod`,
#     `objc_registerClassPair`), associated-object storage, `ObjCStackBlock`
#     callback blocks, and Foundation / CoreFoundation value converters.

use ./ffi_primitives

# ---- Low-level WValue <-> Raw AddressSeams ----

fn __ffi_box_generic_impl(wv) (i64) i64
  Tungsten.export!("w_objc_ffi_box_generic", "i64", keep: true)
  Tungsten.alwaysinline!
  wv & 0x0000_7FFF_FFFF_FFF0

fn __ffi_unbox_generic_impl(wv) (i64) i64
  Tungsten.export!("w_objc_ffi_unbox_generic", "i64", keep: true)
  Tungsten.alwaysinline!
  if (wv >> 48) == 0 && wv >= 16 && (wv & 15) == 0
    return 0xFFFA_0000_0000_0000 | wv
  0xFFFA_0000_0000_0000

fn __ffi_warray_addr_impl(wv) (i64) i64
  Tungsten.export!("w_objc_ffi_warray_addr", "i64", keep: true)
  Tungsten.alwaysinline!
  if (wv & 0xFFFF_0000_0000_0000) == 0xFFF4_0000_0000_0000
    return 0xFFFA_0000_0000_0000 | (wv & 0x0000_7FFF_FFFF_FFF0)
  0xFFFA_0000_0000_0000

fn __ffi_box_warray_impl(wv) (i64) i64
  Tungsten.export!("w_objc_ffi_box_warray", "i64", keep: true)
  Tungsten.alwaysinline!
  p = wv & 0x0000_7FFF_FFFF_FFF0
  if p == 0
    return 0
  0xFFF4_0000_0000_0000 | p

fn __ffi_raw_wv_bits_impl(wv) (i64) i64
  Tungsten.export!("w_objc_ffi_raw_wv_bits", "i64", keep: true)
  Tungsten.alwaysinline!
  # Return low 47 bits as a boxed integer for packed-type inspection
  0xFFFA_0000_0000_0000 | (wv & 0x0000_7FFF_FFFF_FFFF)

fn __ffi_raw_wv_tag_impl(wv) (i64) i64
  Tungsten.export!("w_objc_ffi_raw_wv_tag", "i64", keep: true)
  Tungsten.alwaysinline!
  0xFFFA_0000_0000_0000 | ((wv >> 48) & 0xFFFF)

-> ffi_box_generic(addr)
  Tungsten.inline!
  return nil if addr == nil || addr == 0
  ccall("w_objc_ffi_box_generic", addr)

-> ffi_unbox_generic(val)
  Tungsten.inline!
  return 0 if val == nil
  ccall("w_objc_ffi_unbox_generic", val)

-> ffi_unbox_typed(val, expected_type)
  Tungsten.inline!
  p = ffi_unbox_generic(val)
  return 0 if p == 0
  return 0 if raw_load_u8(p) != expected_type
  p

-> ffi_warray_addr(val)
  Tungsten.inline!
  return 0 if val == nil
  ccall("w_objc_ffi_warray_addr", val)

-> ffi_box_warray(addr)
  Tungsten.inline!
  return nil if addr == nil || addr == 0
  ccall("w_objc_ffi_box_warray", addr)

-> ffi_alloc_obj(byte_size, type_tag)
  sz = byte_size < 16 ? 16 : ((byte_size + 15) & -16)
  p = raw_calloc(1, sz)
  if (p & 15) != 0
    # Guarantee 16-byte alignment for NaN-boxed W_SUBTAG_GENERIC pointers
    raw_free(p)
    raw = raw_calloc(1, sz + 16)
    p = (raw + 15) & -16
  raw_store_u8(p, type_tag)
  p

fn ffi_ebits_byte_size(eb) (i64) i64
  Tungsten.alwaysinline!
  return 8 if eb == -64 || eb == 64 || eb == 66 || eb == 65
  return 4 if eb == -32 || eb == 32 || eb == 33
  return 2 if eb == -16 || eb == -116 || eb == 16 || eb == 116
  return 1 if eb == 8 || eb == 108 || eb == -108 || eb == -109 || eb == 1
  0

-> ffi_array_data_ptr(val)
  wa = ffi_warray_addr(val)
  if wa != 0
    hdr = RawWArray.at(wa)
    bsz = ffi_ebits_byte_size(hdr.ebits)
    return 0 if bsz == 0
    return hdr.slots + hdr.start * bsz
  gp = ffi_unbox_generic(val)
  if gp != 0
    ty = raw_load_u8(gp)
    if ty == 18
      bh = RawWBigArray.at(gp)
      bsz = ffi_ebits_byte_size(bh.ebits)
      return 0 if bsz == 0
      return bh.slots + bh.start * bsz
    if ty == 17
      mh = RawWMmap.at(gp)
      return 0 if mh.closed != 0
      return mh.data
  0

-> ffi_array_elem_len(val)
  wa = ffi_warray_addr(val)
  if wa != 0
    return RawWArray.at(wa).size
  gp = ffi_unbox_generic(val)
  if gp != 0 && raw_load_u8(gp) == 18
    return RawWBigArray.at(gp).size
  0

-> ffi_array_byte_len(val)
  wa = ffi_warray_addr(val)
  if wa != 0
    hdr = RawWArray.at(wa)
    bsz = ffi_ebits_byte_size(hdr.ebits)
    return hdr.size * bsz
  gp = ffi_unbox_generic(val)
  if gp != 0
    ty = raw_load_u8(gp)
    if ty == 18
      bh = RawWBigArray.at(gp)
      return bh.size * ffi_ebits_byte_size(bh.ebits)
    if ty == 17
      mh = RawWMmap.at(gp)
      return 0 if mh.closed != 0
      return mh.size
  0

-> ffi_array_view_raw(data_ptr, ebits, length)
  hdr_ptr = ffi_alloc_obj(32, 0)
  hdr = RawWArray.at(hdr_ptr)
  hdr$flags = 4
  hdr$ebits = ebits
  hdr$encoding_id = 0
  hdr$gc_flags = 0
  hdr$start = 0
  hdr$size = length
  hdr$cap = length
  hdr$slots = data_ptr
  ffi_box_warray(hdr_ptr)

-> ffi_cstr_alloc(s)
  return 0 if s == nil
  str = s.to_s()
  ba = str.bytes()
  n = ba.size()
  buf = raw_malloc(n + 1)
  if n > 0
    src = ffi_array_data_ptr(ba)
    if src != 0
      raw_memcpy(buf, src, n)
    else
      i = 0
      while i < n
        raw_store_u8(buf, i, ba[i])
        i += 1
  raw_store_u8(buf, n, 0)
  buf

fn ffi_cstrlen(ptr) (i64) i64
  return 0 if ptr == 0
  n = 0
  while raw_load_u8(ptr, n) != 0
    n += 1
  n

-> ffi_bytes_from_ptr(ptr, len)
  return ByteArray.new(0) if ptr == 0 || len <= 0
  out = ByteArray.from_array(Array.new(0))
  arr = ccall("w_array_new_aligned", 8, len)
  dst = ffi_array_data_ptr(arr)
  raw_memcpy(dst, ptr, len)
  # Convert u8[] to ByteArray cleanly
  wa = ffi_warray_addr(arr)
  RawWArray.at(wa)$encoding_id = 1
  arr

-> ffi_u8_from_ptr(ptr, len)
  arr = u8[len > 0 ? len : 0]
  if ptr != 0 && len > 0
    raw_memcpy(ffi_array_data_ptr(arr), ptr, len)
  arr

-> ffi_str_from_ptr_len(ptr, len)
  return "" if ptr == 0 || len <= 0
  ba = ByteArray.new(len)
  i = 0
  dst = ffi_array_data_ptr(ba)
  if dst != 0
    raw_memcpy(dst, ptr, len)
  else
    while i < len
      ba[i] = raw_load_u8(ptr, i)
      i += 1
  ba.decode("utf-8")

-> ffi_str_from_cstr(ptr)
  return nil if ptr == 0
  n = ffi_cstrlen(ptr)
  ffi_str_from_ptr_len(ptr, n)

# ---- Objective-C Block Callback Trampolines ----

__objc_block_callbacks = {}
__objc_block_next_id = [1]

fn __objc_blk_inv_0(blk) (i64) i64
  Tungsten.export!("w_objc_block_invoke_0", "void(ptr)", keep: true)
  sb = ObjCStackBlock.at(blk)
  cb_id = sb.ctx0
  cb = __objc_block_callbacks[cb_id]
  if cb != nil
    cb.call()
  0

fn __objc_blk_inv_1(blk, a0) (i64 i64) i64
  Tungsten.export!("w_objc_block_invoke_1", "void(ptr,i64)", keep: true)
  sb = ObjCStackBlock.at(blk)
  cb_id = sb.ctx0
  cb = __objc_block_callbacks[cb_id]
  if cb != nil
    cb.call(a0)
  0

fn __objc_blk_inv_2(blk, a0, a1) (i64 i64 i64) i64
  Tungsten.export!("w_objc_block_invoke_2", "void(ptr,i64,i64)", keep: true)
  sb = ObjCStackBlock.at(blk)
  cb_id = sb.ctx0
  cb = __objc_block_callbacks[cb_id]
  if cb != nil
    cb.call(a0, a1)
  0

fn __objc_blk_inv_3(blk, a0, a1, a2) (i64 i64 i64 i64) i64
  Tungsten.export!("w_objc_block_invoke_3", "void(ptr,i64,i64,i64)", keep: true)
  sb = ObjCStackBlock.at(blk)
  cb_id = sb.ctx0
  cb = __objc_block_callbacks[cb_id]
  if cb != nil
    cb.call(a0, a1, a2)
  0

fn __ffi_addr_block_invoke_0() () i64
  ll <<~IR
    ret i64 ptrtoint (ptr @w_objc_block_invoke_0 to i64)
  IR

fn __ffi_addr_block_invoke_1() () i64
  ll <<~IR
    ret i64 ptrtoint (ptr @w_objc_block_invoke_1 to i64)
  IR

fn __ffi_addr_block_invoke_2() () i64
  ll <<~IR
    ret i64 ptrtoint (ptr @w_objc_block_invoke_2 to i64)
  IR

fn __ffi_addr_block_invoke_3() () i64
  ll <<~IR
    ret i64 ptrtoint (ptr @w_objc_block_invoke_3 to i64)
  IR

# ---- Reusable Objective-C & CoreFoundation Runtime Layer ----

__objc_state = {}

+ ObjC
  -> .state
    if !__objc_state.has_key?(:initialized)
      __objc_state[:initialized] = true
      __objc_state[:libs] = {}
      __objc_state[:syms] = {}
      __objc_state[:sels] = {}
      __objc_state[:classes] = {}
      libobjc = ccall("w_dlopen", "/usr/lib/libobjc.A.dylib")
      __objc_state[:libobjc] = libobjc
      if libobjc != nil
        __objc_state[:libs]["objc"] = libobjc
        __objc_state[:msg_send] = ccall("w_dlsym", libobjc, "objc_msgSend")
        __objc_state[:msg_send_stret] = ccall("w_dlsym", libobjc, "objc_msgSend_stret")
        __objc_state[:sel_reg] = ccall("w_dlsym", libobjc, "sel_registerName")
        __objc_state[:get_cls] = ccall("w_dlsym", libobjc, "objc_getClass")
        __objc_state[:alloc_cls] = ccall("w_dlsym", libobjc, "objc_allocateClassPair")
        __objc_state[:reg_cls] = ccall("w_dlsym", libobjc, "objc_registerClassPair")
        __objc_state[:add_meth] = ccall("w_dlsym", libobjc, "class_addMethod")
        __objc_state[:get_proto] = ccall("w_dlsym", libobjc, "objc_getProtocol")
        __objc_state[:add_proto] = ccall("w_dlsym", libobjc, "class_addProtocol")
        __objc_state[:set_assoc] = ccall("w_dlsym", libobjc, "objc_setAssociatedObject")
        __objc_state[:get_assoc] = ccall("w_dlsym", libobjc, "objc_getAssociatedObject")
        __objc_state[:pool_push] = ccall("w_dlsym", libobjc, "objc_autoreleasePoolPush")
        __objc_state[:pool_pop] = ccall("w_dlsym", libobjc, "objc_autoreleasePoolPop")
        libsys = ccall("w_dlopen", "/usr/lib/libSystem.B.dylib")
        __objc_state[:libs]["system"] = libsys
        if libsys != nil
          __objc_state[:stack_block_isa] = ccall("w_dlsym", libsys, "_NSConcreteStackBlock")
          __objc_state[:global_block_isa] = ccall("w_dlsym", libsys, "_NSConcreteGlobalBlock")
        cf = ccall("w_dlopen", "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
        __objc_state[:libs]["cf"] = cf
        fnd = ccall("w_dlopen", "/System/Library/Frameworks/Foundation.framework/Foundation")
        __objc_state[:libs]["foundation"] = fnd
        desc_ptr = raw_calloc(1, 16)
        desc = ObjCBlockDescriptor.at(desc_ptr)
        desc$reserved = 0
        desc$size = 48
        __objc_state[:block_desc] = desc_ptr
    __objc_state

  -> .available?
    st = ObjC.state()
    st[:libobjc] != nil && st[:msg_send] != nil

  -> .dlopen(key, path)
    st = ObjC.state()
    libs = st[:libs]
    if libs.has_key?(key)
      return libs[key]
    h = ccall("w_dlopen", path)
    libs[key] = h
    h

  -> .dlopen_any(key, paths)
    st = ObjC.state()
    libs = st[:libs]
    if libs.has_key?(key)
      return libs[key]
    i = 0
    while i < paths.size()
      h = ccall("w_dlopen", paths[i])
      if h != nil
        libs[key] = h
        return h
      i += 1
    libs[key] = nil
    nil

  -> .dlsym(handle, sym_name)
    return 0 if handle == nil || handle == 0
    st = ObjC.state()
    cache_key = handle.to_s() + ":" + sym_name
    syms = st[:syms]
    if syms.has_key?(cache_key)
      return syms[cache_key]
    fp = ccall("w_dlsym", handle, sym_name)
    addr = fp == nil ? 0 : fp
    syms[cache_key] = addr
    addr

  -> .global_ptr(handle, sym_name)
    addr = ObjC.dlsym(handle, sym_name)
    return 0 if addr == 0
    raw_load_u64(addr)

  -> .sel(name)
    st = ObjC.state()
    sels = st[:sels]
    if sels.has_key?(name)
      return sels[name]
    fp = st[:sel_reg]
    return 0 if fp == nil || fp == 0
    cs = ffi_cstr_alloc(name)
    s = ffi_call_1(fp, cs)
    raw_free(cs)
    sels[name] = s
    s

  -> .cls(name)
    st = ObjC.state()
    classes = st[:classes]
    if classes.has_key?(name)
      return classes[name]
    fp = st[:get_cls]
    return 0 if fp == nil || fp == 0
    cs = ffi_cstr_alloc(name)
    c = ffi_call_1(fp, cs)
    raw_free(cs)
    if c != 0
      classes[name] = c
    c

  -> .msg_send_fp
    ObjC.state()[:msg_send]

  -> .msg0(recv, sel_name)
    return 0 if recv == 0
    ffi_call_2(ObjC.state()[:msg_send], recv, ObjC.sel(sel_name))

  -> .msg1(recv, sel_name, a0)
    return 0 if recv == 0
    ffi_call_3(ObjC.state()[:msg_send], recv, ObjC.sel(sel_name), a0)

  -> .msg2(recv, sel_name, a0, a1)
    return 0 if recv == 0
    ffi_call_4(ObjC.state()[:msg_send], recv, ObjC.sel(sel_name), a0, a1)

  -> .msg3(recv, sel_name, a0, a1, a2)
    return 0 if recv == 0
    ffi_call_5(ObjC.state()[:msg_send], recv, ObjC.sel(sel_name), a0, a1, a2)

  -> .msg4(recv, sel_name, a0, a1, a2, a3)
    return 0 if recv == 0
    ffi_call_6(ObjC.state()[:msg_send], recv, ObjC.sel(sel_name), a0, a1, a2, a3)

  -> .msg5(recv, sel_name, a0, a1, a2, a3, a4)
    return 0 if recv == 0
    ffi_call_7(ObjC.state()[:msg_send], recv, ObjC.sel(sel_name), a0, a1, a2, a3, a4)

  -> .msg6(recv, sel_name, a0, a1, a2, a3, a4, a5)
    return 0 if recv == 0
    ffi_call_8(ObjC.state()[:msg_send], recv, ObjC.sel(sel_name), a0, a1, a2, a3, a4, a5)

  -> .msg_f64_0(recv, sel_name)
    return ~0.0 if recv == 0
    bits = ffi_call_2i_ret_f64_bits(ObjC.state()[:msg_send], recv, ObjC.sel(sel_name))
    raw_bits_to_f64(bits)

  -> .msg_set_f64(recv, sel_name, val)
    return 0 if recv == 0
    ffi_call_2i_1d(ObjC.state()[:msg_send], recv, ObjC.sel(sel_name), raw_f64_to_bits(val.to_f()))

  -> .msg_size(recv, sel_name)
    return [~0.0, ~0.0] if recv == 0
    tmp = raw_calloc(2, 8)
    ffi_call_2i_ret_2d(ObjC.state()[:msg_send], recv, ObjC.sel(sel_name), tmp)
    pt = RawCGPoint.at(tmp)
    w = pt.x
    h = pt.y
    raw_free(tmp)
    [w, h]

  -> .msg_rect(recv, sel_name)
    return [~0.0, ~0.0, ~0.0, ~0.0] if recv == 0
    st = ObjC.state()
    tmp = raw_calloc(4, 8)
    stret = st[:msg_send_stret]
    if stret != nil && stret != 0
      ffi_call_2i_stret_4d(stret, tmp, recv, ObjC.sel(sel_name))
    else
      ffi_call_2i_ret_4d_arm64(st[:msg_send], recv, ObjC.sel(sel_name), tmp)
    rc = RawCGRect.at(tmp)
    res = [rc.x, rc.y, rc.w, rc.h]
    raw_free(tmp)
    res

  -> .alloc(cls_name)
    c = ObjC.cls(cls_name)
    return 0 if c == 0
    ObjC.msg0(c, "alloc")

  -> .new_obj(cls_name)
    a = ObjC.alloc(cls_name)
    return 0 if a == 0
    ObjC.msg0(a, "init")

  -> .retain(obj)
    return 0 if obj == 0
    ObjC.msg0(obj, "retain")

  -> .release(obj)
    return 0 if obj == 0
    ObjC.msg0(obj, "release")

  -> .autorelease(obj)
    return 0 if obj == 0
    ObjC.msg0(obj, "autorelease")

  -> .pool_push
    fp = ObjC.state()[:pool_push]
    return 0 if fp == nil || fp == 0
    ffi_call_0(fp)

  -> .pool_pop(pool)
    return 0 if pool == 0
    fp = ObjC.state()[:pool_pop]
    return 0 if fp == nil || fp == 0
    ffi_call_1(fp, pool)

  # Dynamic subclass & delegate creation
  -> .allocate_class_pair(super_name, cls_name)
    st = ObjC.state()
    existing = ObjC.cls(cls_name)
    return existing if existing != 0
    sup = ObjC.cls(super_name)
    return 0 if sup == 0
    cs = ffi_cstr_alloc(cls_name)
    cls = ffi_call_3(st[:alloc_cls], sup, cs, 0)
    raw_free(cs)
    cls

  -> .add_method(cls, sel_name, imp_fptr, types_str)
    return false if cls == 0 || imp_fptr == 0
    st = ObjC.state()
    ts = ffi_cstr_alloc(types_str)
    ok = ffi_call_i32_4(st[:add_meth], cls, ObjC.sel(sel_name), imp_fptr, ts)
    raw_free(ts)
    ok != 0

  -> .add_protocol(cls, proto_name)
    return false if cls == 0
    st = ObjC.state()
    ps = ffi_cstr_alloc(proto_name)
    proto = ffi_call_1(st[:get_proto], ps)
    raw_free(ps)
    return false if proto == 0
    ffi_call_i32_2(st[:add_proto], cls, proto) != 0

  -> .register_class_pair(cls)
    return 0 if cls == 0
    st = ObjC.state()
    ffi_call_1(st[:reg_cls], cls)
    cls

  -> .set_associated_i64(obj, key_addr, val_i64)
    return 0 if obj == 0
    # OBJC_ASSOCIATION_ASSIGN = 0 stores raw word directly without retain/release
    ffi_call_4(ObjC.state()[:set_assoc], obj, key_addr, val_i64, 0)

  -> .get_associated_i64(obj, key_addr)
    return 0 if obj == 0
    ffi_call_2(ObjC.state()[:get_assoc], obj, key_addr)

  # Foundation value converters
  -> .nsstring(s)
    return 0 if s == nil
    ba = s.to_s().bytes()
    n = ba.size()
    ns_cls = ObjC.cls("NSString")
    return 0 if ns_cls == 0
    if n == 0
      return ObjC.msg0(ns_cls, "string")
    ptr = ffi_array_data_ptr(ba)
    # NSUTF8StringEncoding = 4
    inst = ObjC.msg0(ns_cls, "alloc")
    ObjC.autorelease(ObjC.msg3(inst, "initWithBytes:length:encoding:", ptr, n, 4))

  -> .from_nsstring(ns_str)
    return nil if ns_str == 0
    cstr = ObjC.msg0(ns_str, "UTF8String")
    ffi_str_from_cstr(cstr)

  -> .nsurl_file(path)
    ObjC.msg1(ObjC.cls("NSURL"), "fileURLWithPath:", ObjC.nsstring(path))

  -> .nsdata(bytes_val)
    ptr = ffi_array_data_ptr(bytes_val)
    len = ffi_array_byte_len(bytes_val)
    ObjC.msg2(ObjC.cls("NSData"), "dataWithBytes:length:", ptr, len)

  -> .nsdata_from_ptr(ptr, len)
    ObjC.msg2(ObjC.cls("NSData"), "dataWithBytes:length:", ptr, len)

  -> .from_nsdata(ns_data)
    return nil if ns_data == 0
    len = ObjC.msg0(ns_data, "length")
    ptr = ObjC.msg0(ns_data, "bytes")
    ffi_u8_from_ptr(ptr, len)

  -> .nsnumber_i64(n)
    ObjC.msg1(ObjC.cls("NSNumber"), "numberWithLongLong:", n)

  -> .nsnumber_bool(b)
    ObjC.msg1(ObjC.cls("NSNumber"), "numberWithBool:", b ? 1 : 0)

  -> .nsnumber_f64(d)
    ffi_call_2i_1d(ObjC.state()[:msg_send], ObjC.cls("NSNumber"), ObjC.sel("numberWithDouble:"), raw_f64_to_bits(d.to_f()))

  -> .nsarray(items)
    n = items.size()
    if n == 0
      return ObjC.msg0(ObjC.cls("NSArray"), "array")
    buf = raw_calloc(n, 8)
    i = 0
    while i < n
      raw_store_u64(buf + i * 8, items[i])
      i += 1
    arr = ObjC.msg2(ObjC.cls("NSArray"), "arrayWithObjects:count:", buf, n)
    raw_free(buf)
    arr

  -> .nsarray_count(ns_arr)
    return 0 if ns_arr == 0
    ObjC.msg0(ns_arr, "count")

  -> .nsarray_at(ns_arr, idx)
    return 0 if ns_arr == 0
    ObjC.msg1(ns_arr, "objectAtIndex:", idx)

  -> .nsmutable_dict
    ObjC.msg0(ObjC.cls("NSMutableDictionary"), "dictionary")

  -> .error_message(err_obj)
    return "unknown error" if err_obj == 0
    desc = ObjC.msg0(err_obj, "localizedDescription")
    s = ObjC.from_nsstring(desc)
    s == nil ? "unknown error" : s

  # Stack / Heap Block construction (`ObjCStackBlock`)
  -> .init_raw_block(buf_ptr, invoke_fptr, ctx0, ctx1)
    st = ObjC.state()
    sb = ObjCStackBlock.at(buf_ptr)
    sb$isa = st[:stack_block_isa] != nil ? st[:stack_block_isa] : 0
    sb$flags = 0
    sb$reserved = 0
    sb$invoke = invoke_fptr
    sb$descriptor = st[:block_desc]
    sb$ctx0 = ctx0
    sb$ctx1 = ctx1
    buf_ptr

  -> .alloc_block_0(callback)
    id = __objc_block_next_id[0]
    __objc_block_next_id[0] = id + 1
    __objc_block_callbacks[id] = callback
    buf = raw_calloc(1, 48)
    ObjC.init_raw_block(buf, __ffi_addr_block_invoke_0(), id, 0)

  -> .alloc_block_1(callback)
    id = __objc_block_next_id[0]
    __objc_block_next_id[0] = id + 1
    __objc_block_callbacks[id] = callback
    buf = raw_calloc(1, 48)
    ObjC.init_raw_block(buf, __ffi_addr_block_invoke_1(), id, 0)

  -> .alloc_block_2(callback)
    id = __objc_block_next_id[0]
    __objc_block_next_id[0] = id + 1
    __objc_block_callbacks[id] = callback
    buf = raw_calloc(1, 48)
    ObjC.init_raw_block(buf, __ffi_addr_block_invoke_2(), id, 0)

  -> .alloc_block_3(callback)
    id = __objc_block_next_id[0]
    __objc_block_next_id[0] = id + 1
    __objc_block_callbacks[id] = callback
    buf = raw_calloc(1, 48)
    ObjC.init_raw_block(buf, __ffi_addr_block_invoke_3(), id, 0)

  -> .free_block(buf)
    return nil if buf == 0 || buf == nil
    sb = ObjCStackBlock.at(buf)
    __objc_block_callbacks.delete(sb.ctx0)
    raw_free(buf)
    nil

# ---- CoreFoundation Helpers (`CF`) ----

+ CF
  -> .handle
    ObjC.state()[:libs]["cf"]

  -> .sym(name)
    ObjC.dlsym(CF.handle(), name)

  -> .global(name)
    ObjC.global_ptr(CF.handle(), name)

  -> .retain(ref)
    return 0 if ref == 0
    ffi_call_1(CF.sym("CFRetain"), ref)

  -> .release(ref)
    return 0 if ref == 0
    ffi_call_1(CF.sym("CFRelease"), ref)
    0

  -> .equal?(a, b)
    return true if a == b
    return false if a == 0 || b == 0
    ffi_call_i32_2(CF.sym("CFEqual"), a, b) != 0

  -> .bool_true
    CF.global("kCFBooleanTrue")

  -> .bool_false
    CF.global("kCFBooleanFalse")

  -> .string(s)
    return 0 if s == nil
    ba = s.to_s().bytes()
    ptr = ffi_array_data_ptr(ba)
    n = ba.size()
    # kCFStringEncodingUTF8 = 0x08000100
    ffi_call_5(CF.sym("CFStringCreateWithBytes"), 0, ptr, n, 0x08000100, 0)

  -> .from_string(cf_str)
    return nil if cf_str == 0
    # CFString shares toll-free bridging with NSString on macOS!
    ObjC.from_nsstring(cf_str)

  -> .data_create(ptr, len)
    ffi_call_3(CF.sym("CFDataCreate"), 0, ptr, len)

  -> .data(bytes_val)
    CF.data_create(ffi_array_data_ptr(bytes_val), ffi_array_byte_len(bytes_val))

  -> .from_data(cf_data)
    return nil if cf_data == 0
    len = ffi_call_1(CF.sym("CFDataGetLength"), cf_data)
    ptr = ffi_call_1(CF.sym("CFDataGetBytePtr"), cf_data)
    ffi_u8_from_ptr(ptr, len)

  -> .number_i64(val)
    tmp = raw_calloc(1, 8)
    raw_store_u64(tmp, val)
    # kCFNumberSInt64Type = 4
    num = ffi_call_3(CF.sym("CFNumberCreate"), 0, 4, tmp)
    raw_free(tmp)
    num

  -> .number_i32(val)
    tmp = raw_calloc(1, 8)
    raw_store_u32(tmp, val)
    # kCFNumberSInt32Type = 3
    num = ffi_call_3(CF.sym("CFNumberCreate"), 0, 3, tmp)
    raw_free(tmp)
    num

  -> .number_f64(val)
    tmp = raw_calloc(1, 8)
    raw_store_f64(tmp, 0, val.to_f())
    # kCFNumberFloat64Type = 6
    num = ffi_call_3(CF.sym("CFNumberCreate"), 0, 6, tmp)
    raw_free(tmp)
    num

  -> .mutable_dict
    kcb = CF.sym("kCFTypeDictionaryKeyCallBacks")
    vcb = CF.sym("kCFTypeDictionaryValueCallBacks")
    ffi_call_4(CF.sym("CFDictionaryCreateMutable"), 0, 0, kcb, vcb)

  -> .dict_set(dict, key, val)
    return 0 if dict == 0 || key == 0 || val == 0
    ffi_call_3(CF.sym("CFDictionarySetValue"), dict, key, val)

  -> .dict_get(dict, key)
    return 0 if dict == 0 || key == 0
    ffi_call_2(CF.sym("CFDictionaryGetValue"), dict, key)

  -> .array_count(cf_arr)
    return 0 if cf_arr == 0
    ffi_call_1(CF.sym("CFArrayGetCount"), cf_arr)

  -> .array_at(cf_arr, idx)
    return 0 if cf_arr == 0
    ffi_call_2(CF.sym("CFArrayGetValueAtIndex"), cf_arr, idx)

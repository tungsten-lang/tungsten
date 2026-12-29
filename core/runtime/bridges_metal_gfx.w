# Native Tungsten Platform Bridges (`core/runtime/bridges_metal_gfx.w`):
#   - `w_metal_*`, `w_metal4_*`, `w_array_as_metal_buffer`, `w_q8_*`, `w_fused_gpu_run` (72 exports)
#   - `w_hid_*` IOKit Stream Deck + USB-HID producer (3 exports)
#   - `w_cred_*` AuthenticationServices WebAuthn & Security Keychain (10 exports)
#   - `w_gfx_*` Cocoa NSWindow + CAMetalLayer + 2D/YUV GPU Compositor (58 exports)

+ WMetalHandleObj
  - data (raw)
    u8     btype
    u8[7]  _pad
    u64    handle

+ WMetalBufferObj
  - data (raw)
    u8     btype
    u8     released
    u8[6]  _pad
    u64    handle
    i64    size
    i64    offset

+ WMetalQueueObj
  - data (raw)
    u8     btype
    u8[7]  _pad
    u64    handle
    u64    batch_cmd
    u64    batch_encoder
    u64    batch_pipeline

+ WMetal4QueueObj
  - data (raw)
    u8     btype
    u8[7]  _pad
    u64    handle
    u64    residency

+ WMetal4ArgTableObj
  - data (raw)
    u8     btype
    u8[3]  _pad
    i32    max_buffers
    u64    handle

+ WMetalICBObj
  - data (raw)
    u8     btype
    u8[3]  _pad
    i32    count
    i32    max_cmds
    i32    n_res
    i32    cap_res
    i32    _pad2
    u64    icb
    u64    resources

# ==============================================================================
# Section 0: Shared Low-Level ObjC / CF / Type Helpers
# ==============================================================================

fn __mg_is_macos() () i64
  Tungsten.alwaysinline!
  on macos
    return 1
  0

fn __mg_state_slot() () i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %a = ptrtoint ptr @__w_rt_mg_state to i64
      ret i64 %a
  IR

fn __mg_state() () i64
  Tungsten.alwaysinline!
  slot = __mg_state_slot()
  p = __bc_atomic_load_i64(slot)
  if p != 0
    return p
  mem = raw_calloc(1, 8192)
  if __bc_atomic_cas_i64(slot, 0, mem) == 0
    raw_free(mem)
    return __bc_atomic_load_i64(slot)
  mem

fn __mg_cstr_wv(wv) (i64) i64
  Tungsten.alwaysinline!
  w_rt_as_str(wv)

fn __mg_f16_to_f64_bits(h16) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %t = trunc i64 %h16 to i16
      %h = bitcast i16 %t to half
      %d = fpext half %h to double
      %b = bitcast double %d to i64
      ret i64 %b
  IR

fn __mg_f16_to_f64(h16) (i64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__mg_f16_to_f64_bits(h16) ## u64)

fn __mg_f64_bits_to_f16(dbits) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %d = bitcast i64 %dbits to double
      %f = fptrunc double %d to float
      %h = fptrunc float %f to half
      %u = bitcast half %h to i16
      %r = zext i16 %u to i64
      ret i64 %r
  IR

fn __mg_f64_to_f16(d) (f64) i64
  Tungsten.alwaysinline!
  __mg_f64_bits_to_f16(raw_f64_to_bits(d) ## i64)

fn __mg_f32_bits_impl(dbits) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %d = bitcast i64 %dbits to double
      %f = fptrunc double %d to float
      %u = bitcast float %f to i32
      %r = zext i32 %u to i64
      ret i64 %r
  IR

fn __mg_f32_bits(d) (f64) i64
  Tungsten.alwaysinline!
  __mg_f32_bits_impl(raw_f64_to_bits(d) ## i64)

fn __mg_f32_from_bits_impl(u) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %t = trunc i64 %u to i32
      %f = bitcast i32 %t to float
      %d = fpext float %f to double
      %b = bitcast double %d to i64
      ret i64 %b
  IR

fn __mg_f32_from_bits(u) (i64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__mg_f32_from_bits_impl(u) ## u64)

fn __mg_int(wv) (i64) i64
  Tungsten.alwaysinline!
  if __wv_is_int?(wv)
    return __wv_as_int(wv)
  if __wv_is_double?(wv)
    return __wv_unbox_f64(wv) ## i64
  if __wv_is_bigint?(wv)
    return w_to_i64(wv)
  if wv == 0 || (wv ## u64) == 0x8000_0000_0000_0000
    return 0
  u = wv ## u64
  hi = u >> 48
  if hi == 0xFFFF || u < 0x1_0000_0000
    return wv
  w_num_to_f64(wv) ## i64

fn __mg_num(wv) (i64) f64
  Tungsten.alwaysinline!
  if __wv_is_int?(wv)
    return __wv_as_int(wv) ## f64
  if __wv_is_double?(wv)
    return __wv_unbox_f64(wv)
  if wv == 0 || (wv ## u64) == 0x8000_0000_0000_0000
    return ~0.0
  u = wv ## u64
  hi = u >> 48
  if hi == 0xFFFF || u < 0x1_0000_0000
    return wv ## f64
  w_num_to_f64(wv)

fn __mg_truthy(wv) (i64) i64
  Tungsten.alwaysinline!
  if wv == 0 || wv == 1
    return 0
  if __wv_is_int?(wv) && __wv_as_int(wv) == 0
    return 0
  1

fn __mg_unbox_typed(wv, expected_tag) (i64, i64) i64
  Tungsten.alwaysinline!
  if (wv >> 48) != 0 || wv < 16 || (wv & 15) != 0
    return 0
  if raw_load_u8(wv, 0) != expected_tag
    return 0
  wv

fn __mg_alloc_typed(byte_size, type_tag) (i64, i64) i64
  sz = byte_size < 16 ? 16 : ((byte_size + 15) & -16)
  p = raw_calloc(1, sz)
  if (p & 15) != 0
    raw_free(p)
    raw = raw_calloc(1, sz + 16)
    p = (raw + 15) & -16
  raw_store_u8(p, 0, type_tag)
  p

fn __mg_raise_msg(msg_wv) (i64) i64
  w_raise(msg_wv)
  0

fn __mg_raise_2(prefix_wv, detail_cstr) (i64, i64) i64
  if detail_cstr == 0
    w_raise(prefix_wv)
    return 0
  dwv = w_string(detail_cstr)
  w_raise(w_str_concat(prefix_wv, dwv))
  0

# Cached ObjC runtime & framework loader in __mg_state():
#   [0]    inited (0/1)
#   [8]    libobjc
#   [16]   objc_msgSend
#   [24]   sel_registerName
#   [32]   objc_getClass
#   [40]   objc_allocateClassPair
#   [48]   objc_registerClassPair
#   [56]   class_addMethod
#   [64]   objc_setAssociatedObject
#   [72]   objc_getAssociatedObject
#   [80]   objc_autoreleasePoolPush
#   [88]   objc_autoreleasePoolPop
#   [96]   _NSConcreteStackBlock isa
#   [104]  block_descriptor_48
#   [112]  CoreFoundation handle
#   [120]  Foundation handle
#   [128]  Metal handle
#   [136]  AppKit handle
#   [144]  QuartzCore handle
#   [152]  CoreGraphics handle
#   [160]  CoreVideo handle
#   [168]  Security handle
#   [176]  IOKit handle
#   [184]  AuthenticationServices handle
#   [192]  Photos handle
#   [200]  MTLCreateSystemDefaultDevice fp
#   [208]  default MTLDevice (cached)
#   [216]  default MTLCommandQueue (cached)
#   [224]  pipeline cache NSMutableDictionary (w_metal_compute)
#   [232]  page_size
#   [240]  fused_sites array ptr
#   [248]  fused_min (-1 uninit)
#   [256]  fused_max
#   [264]  fused_dev
#   [272]  fused_queue
#   [280]  g_hid ptr
#   [288]  cred_lock (pthread_mutex_t*)
#   [296]  cred_results NSMutableDictionary
#   [304]  cred_live NSMutableDictionary
#   [312]  cred_next_ticket (starts at 1)
#   [320]  gfx_started
#   [328]  gfx_regular
#   [336]  gfx_active_window
#   [344]  gfx_open_window
#   [352]  gfx_open_paths NSMutableArray
#   [360]  gfx_open_queued
#   [368]  gfx_menu_bar_made
#   [376]  gfx_menu_target
#   [384]  gfx_app_delegate
#   [392]  gfx_classes_registered
#   [400]  gfx_photo_results NSMutableDictionary
#   [408]  gfx_photo_next (starts at 1)
#   [416]  gfx_assoc_key_addr

fn __mg_init_objc() () i64
  st = __mg_state()
  if raw_load_u64(st, 0) != 0
    return st
  if __mg_is_macos() == 0
    raw_store_u64(st, 0, 1)
    return st
  lo = dlopen(__mg_cstr_wv(wvalue_bits("/usr/lib/libobjc.A.dylib")), 1)
  raw_store_u64(st, 8, lo)
  if lo != 0
    raw_store_u64(st, 16, dlsym(lo, __mg_cstr_wv(wvalue_bits("objc_msgSend"))))
    raw_store_u64(st, 24, dlsym(lo, __mg_cstr_wv(wvalue_bits("sel_registerName"))))
    raw_store_u64(st, 32, dlsym(lo, __mg_cstr_wv(wvalue_bits("objc_getClass"))))
    raw_store_u64(st, 40, dlsym(lo, __mg_cstr_wv(wvalue_bits("objc_allocateClassPair"))))
    raw_store_u64(st, 48, dlsym(lo, __mg_cstr_wv(wvalue_bits("objc_registerClassPair"))))
    raw_store_u64(st, 56, dlsym(lo, __mg_cstr_wv(wvalue_bits("class_addMethod"))))
    raw_store_u64(st, 64, dlsym(lo, __mg_cstr_wv(wvalue_bits("objc_setAssociatedObject"))))
    raw_store_u64(st, 72, dlsym(lo, __mg_cstr_wv(wvalue_bits("objc_getAssociatedObject"))))
    raw_store_u64(st, 80, dlsym(lo, __mg_cstr_wv(wvalue_bits("objc_autoreleasePoolPush"))))
    raw_store_u64(st, 88, dlsym(lo, __mg_cstr_wv(wvalue_bits("objc_autoreleasePoolPop"))))
  lsys = dlopen(__mg_cstr_wv(wvalue_bits("/usr/lib/libSystem.B.dylib")), 1)
  if lsys != 0
    raw_store_u64(st, 96, dlsym(lsys, __mg_cstr_wv(wvalue_bits("_NSConcreteStackBlock"))))
    gp = dlsym(lsys, __mg_cstr_wv(wvalue_bits("getpagesize")))
    psz = gp != 0 ? (ffi_call_i32_0(gp) ## i64) : 16384
    raw_store_u64(st, 232, psz > 0 ? psz : 16384)
  else
    raw_store_u64(st, 232, 16384)
  desc = raw_calloc(1, 16)
  raw_store_u64(desc, 0, 0)
  raw_store_u64(desc, 8, 48)
  raw_store_u64(st, 104, desc)
  raw_store_u64(st, 112, dlopen(__mg_cstr_wv(wvalue_bits("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")), 1))
  raw_store_u64(st, 120, dlopen(__mg_cstr_wv(wvalue_bits("/System/Library/Frameworks/Foundation.framework/Foundation")), 1))
  raw_store_u64(st, 248, -1 ## u64)
  mtx = raw_calloc(1, 64)
  pthread_mutex_init(mtx, 0)
  raw_store_u64(st, 288, mtx)
  raw_store_u64(st, 312, 1)
  raw_store_u64(st, 408, 1)
  raw_store_u64(st, 416, st + 416)
  raw_store_u64(st, 0, 1)
  st

fn ffi_call_i32_0(fp) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i32 %fn()
    %ext = sext i32 %r to i64
    ret i64 %ext
  IR

fn __mg_fw_load_slow(st, slot_off, path_wv) (i64, i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  h = dlopen(__mg_cstr_wv(path_wv), 1)
  raw_store_u64(st, slot_off, (h == 0 ? -1 : h) ## u64)
  h

fn __mg_fw(slot_off, path_wv) (i64, i64) i64
  st = __mg_init_objc()
  h = raw_load_u64(st, slot_off) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __mg_fw_load_slow(st, slot_off, path_wv)

fn __mg_metal_fw() () i64
  st = __mg_init_objc()
  h = raw_load_u64(st, 128) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __mg_fw_load_slow(st, 128, wvalue_bits("/System/Library/Frameworks/Metal.framework/Metal"))

fn __mg_appkit_fw() () i64
  st = __mg_init_objc()
  h = raw_load_u64(st, 136) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __mg_fw_load_slow(st, 136, wvalue_bits("/System/Library/Frameworks/AppKit.framework/AppKit"))

fn __mg_quartzcore_fw() () i64
  st = __mg_init_objc()
  h = raw_load_u64(st, 144) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __mg_fw_load_slow(st, 144, wvalue_bits("/System/Library/Frameworks/QuartzCore.framework/QuartzCore"))

fn __mg_cg_fw() () i64
  st = __mg_init_objc()
  h = raw_load_u64(st, 152) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __mg_fw_load_slow(st, 152, wvalue_bits("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"))

fn __mg_cv_fw() () i64
  st = __mg_init_objc()
  h = raw_load_u64(st, 160) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __mg_fw_load_slow(st, 160, wvalue_bits("/System/Library/Frameworks/CoreVideo.framework/CoreVideo"))

fn __mg_sec_fw() () i64
  st = __mg_init_objc()
  h = raw_load_u64(st, 168) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __mg_fw_load_slow(st, 168, wvalue_bits("/System/Library/Frameworks/Security.framework/Security"))

fn __mg_iokit_fw() () i64
  st = __mg_init_objc()
  h = raw_load_u64(st, 176) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __mg_fw_load_slow(st, 176, wvalue_bits("/System/Library/Frameworks/IOKit.framework/IOKit"))

fn __mg_as_fw() () i64
  st = __mg_init_objc()
  h = raw_load_u64(st, 184) ## i64
  if h != 0
    return h == -1 ? 0 : h
  __mg_fw_load_slow(st, 184, wvalue_bits("/System/Library/Frameworks/AuthenticationServices.framework/AuthenticationServices"))

fn __mg_sel(cstr_wv) (i64) i64
  st = __mg_init_objc()
  fp = raw_load_u64(st, 24) ## i64
  if fp == 0
    return 0
  ffi_call_1(fp, __mg_cstr_wv(cstr_wv))

fn __mg_cls(cstr_wv) (i64) i64
  st = __mg_init_objc()
  fp = raw_load_u64(st, 32) ## i64
  if fp == 0
    return 0
  ffi_call_1(fp, __mg_cstr_wv(cstr_wv))

fn __mg_msg0(recv, sel_wv) (i64, i64) i64
  if recv == 0
    return 0
  st = __mg_init_objc()
  ffi_call_2(raw_load_u64(st, 16) ## i64, recv, __mg_sel(sel_wv))

fn __mg_msg1(recv, sel_wv, a0) (i64, i64, i64) i64
  if recv == 0
    return 0
  st = __mg_init_objc()
  ffi_call_3(raw_load_u64(st, 16) ## i64, recv, __mg_sel(sel_wv), a0)

fn __mg_msg2(recv, sel_wv, a0, a1) (i64, i64, i64, i64) i64
  if recv == 0
    return 0
  st = __mg_init_objc()
  ffi_call_4(raw_load_u64(st, 16) ## i64, recv, __mg_sel(sel_wv), a0, a1)

fn __mg_msg3(recv, sel_wv, a0, a1, a2) (i64, i64, i64, i64, i64) i64
  if recv == 0
    return 0
  st = __mg_init_objc()
  ffi_call_5(raw_load_u64(st, 16) ## i64, recv, __mg_sel(sel_wv), a0, a1, a2)

fn __mg_msg4(recv, sel_wv, a0, a1, a2, a3) (i64, i64, i64, i64, i64, i64) i64
  if recv == 0
    return 0
  st = __mg_init_objc()
  ffi_call_6(raw_load_u64(st, 16) ## i64, recv, __mg_sel(sel_wv), a0, a1, a2, a3)

fn __mg_msg_f64_0(recv, sel_wv) (i64, i64) f64
  if recv == 0
    return ~0.0
  st = __mg_init_objc()
  bits = ffi_call_2i_ret_f64_bits(raw_load_u64(st, 16) ## i64, recv, __mg_sel(sel_wv))
  raw_bits_to_f64(bits ## u64)

fn __mg_pool_push() () i64
  st = __mg_init_objc()
  fp = raw_load_u64(st, 80) ## i64
  fp != 0 ? ffi_call_0(fp) : 0

fn __mg_pool_pop(pool) (i64) i64
  if pool != 0
    st = __mg_init_objc()
    fp = raw_load_u64(st, 88) ## i64
    if fp != 0
      ffi_call_1(fp, pool)
  0

fn __mg_responds(obj, sel_wv) (i64, i64) i64
  if obj == 0
    return 0
  st = __mg_init_objc()
  ffi_call_i32_3(raw_load_u64(st, 16) ## i64, obj, __mg_sel(wvalue_bits("respondsToSelector:")), __mg_sel(sel_wv)) != 0 ? 1 : 0

fn __mg_nsstr_bytes(ptr, len) (i64, i64) i64
  cls = __mg_cls(wvalue_bits("NSString"))
  if cls == 0
    return 0
  if len <= 0 || ptr == 0
    return __mg_msg0(cls, wvalue_bits("string"))
  inst = __mg_msg0(cls, wvalue_bits("alloc"))
  s = __mg_msg3(inst, wvalue_bits("initWithBytes:length:encoding:"), ptr, len, 4)
  __mg_msg0(s, wvalue_bits("autorelease"))

fn __mg_nsstr_cstr(cstr) (i64) i64
  if cstr == 0
    return 0
  __mg_nsstr_bytes(cstr, strlen(cstr))

fn __mg_nsstr_wv(wv) (i64) i64
  v = wv
  if __rt_is_rope?(v) != 0
    v = w_rope_flatten(v)
  if __rt_is_string?(v) == 0
    return 0
  sc = stack_alloc(24)
  __rt_str_data_into(v, sc, sc + 8, sc + 16)
  ptr = raw_load_u64(sc, 8) ## i64
  len = raw_load_u64(sc, 16) ## i64
  __mg_nsstr_bytes(ptr, len)

fn __mg_nsstr_or(wv, dflt_wv) (i64, i64) i64
  s = __mg_nsstr_wv(wv)
  s != 0 ? s : __mg_nsstr_wv(dflt_wv)

fn __mg_wv_from_nsstr(ns) (i64) i64
  if ns == 0
    return 0
  u = __mg_msg0(ns, wvalue_bits("UTF8String"))
  u != 0 ? w_string(u) : wvalue_bits("")

fn __mg_err_cstr(err_obj) (i64) i64
  if err_obj == 0
    return __mg_cstr_wv(wvalue_bits("unknown error"))
  desc = __mg_msg0(err_obj, wvalue_bits("localizedDescription"))
  if desc == 0
    return __mg_cstr_wv(wvalue_bits("unknown error"))
  u = __mg_msg0(desc, wvalue_bits("UTF8String"))
  u != 0 ? u : __mg_cstr_wv(wvalue_bits("unknown error"))

fn __mg_require_macos(op_wv) (i64) i64
  if __mg_is_macos() == 0
    w_raise(op_wv)
  0

# ==============================================================================
# Section 1: Metal Compute, Metal 4, ICB & Fused GPU Bridge (72 exports)
# ==============================================================================

fn __mtl_default_dev_raw() () i64
  if __mg_is_macos() == 0
    return 0
  fw = __mg_metal_fw()
  if fw == 0
    return 0
  st = __mg_state()
  fp = raw_load_u64(st, 200) ## i64
  if fp == 0
    fp = dlsym(fw, __mg_cstr_wv(wvalue_bits("MTLCreateSystemDefaultDevice")))
    raw_store_u64(st, 200, fp)
  if fp == 0
    return 0
  ffi_call_0(fp)

fn w_metal_device_default() () i64
  Tungsten.export!("w_metal_device_default")
  if __mg_is_macos() == 0
    __mg_raise_msg(wvalue_bits("Metal is only supported on macOS"))
  dev = __mtl_default_dev_raw()
  if dev == 0
    __mg_raise_msg(wvalue_bits("Metal: no default GPU device available"))
  obj = __mg_alloc_typed(16, 12)
  WMetalHandleObj.at(obj)$handle = dev ## u64
  obj

fn __mtl_dev_arg(wv, who_wv) (i64, i64) i64
  p = __mg_unbox_typed(wv, 12)
  if p == 0
    __mg_raise_msg(who_wv)
  h = WMetalHandleObj.at(p)$handle ## i64
  if h == 0
    __mg_raise_msg(who_wv)
  h

fn __mtl_lib_arg(wv, who_wv) (i64, i64) i64
  p = __mg_unbox_typed(wv, 13)
  if p == 0
    __mg_raise_msg(who_wv)
  h = WMetalHandleObj.at(p)$handle ## i64
  if h == 0
    __mg_raise_msg(who_wv)
  h

fn __mtl_pso_arg(wv, who_wv) (i64, i64) i64
  p = __mg_unbox_typed(wv, 14)
  if p == 0
    __mg_raise_msg(who_wv)
  h = WMetalHandleObj.at(p)$handle ## i64
  if h == 0
    __mg_raise_msg(who_wv)
  h

fn __mtl_buf_obj(wv, who_wv) (i64, i64) i64
  p = __mg_unbox_typed(wv, 15)
  if p == 0
    __mg_raise_msg(who_wv)
  bv = WMetalBufferObj.at(p)
  if bv$released != 0 || bv$handle == 0
    __mg_raise_msg(wvalue_bits("Metal: buffer has been released"))
  p

fn __mtl_queue_obj(wv, who_wv) (i64, i64) i64
  p = __mg_unbox_typed(wv, 16)
  if p == 0
    __mg_raise_msg(who_wv)
  if WMetalQueueObj.at(p)$handle == 0
    __mg_raise_msg(who_wv)
  p

fn __mtl_make_compile_opts(strict_math) (i64) i64
  cls = __mg_cls(wvalue_bits("MTLCompileOptions"))
  opts = __mg_msg0(__mg_msg0(cls, wvalue_bits("alloc")), wvalue_bits("init"))
  if strict_math != 0
    if __mg_responds(opts, wvalue_bits("setMathMode:")) != 0
      __mg_msg1(opts, wvalue_bits("setMathMode:"), 0)
    else
      __mg_msg1(opts, wvalue_bits("setFastMathEnabled:"), 0)
    if __mg_responds(opts, wvalue_bits("setPreserveInvariance:")) != 0
      __mg_msg1(opts, wvalue_bits("setPreserveInvariance:"), 1)
  else
    if __mg_responds(opts, wvalue_bits("setMathMode:")) != 0
      __mg_msg1(opts, wvalue_bits("setMathMode:"), 2)
    else
      __mg_msg1(opts, wvalue_bits("setFastMathEnabled:"), 1)
  opts

fn __mtl_compile_impl(device_v, source_v, math_mode) (i64, i64, i64) i64
  dev = __mtl_dev_arg(device_v, wvalue_bits("Metal.compile_source: bad device"))
  pool = __mg_pool_push()
  src = __mg_nsstr_wv(source_v)
  if src == 0
    __mg_pool_pop(pool)
    __mg_raise_msg(wvalue_bits("Metal.compile_source: source must be a String"))
  opts = __mtl_make_compile_opts(math_mode)
  err_slot = stack_alloc(8)
  raw_store_u64(err_slot, 0, 0)
  lib = __mg_msg3(dev, wvalue_bits("newLibraryWithSource:options:error:"), src, opts, err_slot)
  __mg_msg0(opts, wvalue_bits("release"))
  if lib == 0
    err = raw_load_u64(err_slot, 0) ## i64
    msg_wv = w_str_concat(wvalue_bits("Metal.compile_source: "), w_string(__mg_err_cstr(err)))
    __mg_pool_pop(pool)
    __mg_raise_msg(msg_wv)
  __mg_pool_pop(pool)
  obj = __mg_alloc_typed(16, 13)
  WMetalHandleObj.at(obj)$handle = lib ## u64
  obj

fn w_metal_compile_source(device_v, source_v) (i64, i64) i64
  Tungsten.export!("w_metal_compile_source")
  __mtl_compile_impl(device_v, source_v, 0)

fn w_metal_compile_source_opts(device_v, source_v, math_mode_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal_compile_source_opts")
  __mtl_compile_impl(device_v, source_v, __mg_int(math_mode_v))

fn w_metal_library_from_file(device_v, path_v) (i64, i64) i64
  Tungsten.export!("w_metal_library_from_file")
  dev = __mtl_dev_arg(device_v, wvalue_bits("Metal.library_from_file: bad device"))
  pool = __mg_pool_push()
  ps = __mg_nsstr_wv(path_v)
  if ps == 0
    __mg_pool_pop(pool)
    __mg_raise_msg(wvalue_bits("Metal.library_from_file: path must be a String"))
  url = __mg_msg1(__mg_cls(wvalue_bits("NSURL")), wvalue_bits("fileURLWithPath:"), ps)
  err_slot = stack_alloc(8)
  raw_store_u64(err_slot, 0, 0)
  lib = __mg_msg2(dev, wvalue_bits("newLibraryWithURL:error:"), url, err_slot)
  if lib == 0
    err = raw_load_u64(err_slot, 0) ## i64
    msg_wv = w_str_concat(wvalue_bits("Metal.library_from_file: "), w_string(__mg_err_cstr(err)))
    __mg_pool_pop(pool)
    __mg_raise_msg(msg_wv)
  __mg_pool_pop(pool)
  obj = __mg_alloc_typed(16, 13)
  WMetalHandleObj.at(obj)$handle = lib ## u64
  obj

fn w_metal_pipeline_for(library_v, name_v) (i64, i64) i64
  Tungsten.export!("w_metal_pipeline_for")
  lib = __mtl_lib_arg(library_v, wvalue_bits("Metal.pipeline_for: bad library"))
  pool = __mg_pool_push()
  nm = __mg_nsstr_wv(name_v)
  if nm == 0
    __mg_pool_pop(pool)
    __mg_raise_msg(wvalue_bits("Metal.pipeline_for: name must be a String"))
  fn_obj = __mg_msg1(lib, wvalue_bits("newFunctionWithName:"), nm)
  if fn_obj == 0
    __mg_pool_pop(pool)
    __mg_raise_msg(w_str_concat(wvalue_bits("Metal.pipeline_for: kernel not found: "), name_v))
  dev = __mg_msg0(lib, wvalue_bits("device"))
  err_slot = stack_alloc(8)
  raw_store_u64(err_slot, 0, 0)
  pso = __mg_msg2(dev, wvalue_bits("newComputePipelineStateWithFunction:error:"), fn_obj, err_slot)
  __mg_msg0(fn_obj, wvalue_bits("release"))
  if pso == 0
    err = raw_load_u64(err_slot, 0) ## i64
    msg_wv = w_str_concat(wvalue_bits("Metal.pipeline_for: "), w_string(__mg_err_cstr(err)))
    __mg_pool_pop(pool)
    __mg_raise_msg(msg_wv)
  __mg_pool_pop(pool)
  obj = __mg_alloc_typed(16, 14)
  WMetalHandleObj.at(obj)$handle = pso ## u64
  obj

fn w_metal_pipeline_for_with_int_constants(library_v, name_v, values_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal_pipeline_for_with_int_constants")
  lib = __mtl_lib_arg(library_v, wvalue_bits("Metal.pipeline_with_constants: bad library"))
  if __rt_is_array?(values_v) == 0
    __mg_raise_msg(wvalue_bits("Metal.pipeline_with_constants: values must be an Array"))
  pool = __mg_pool_push()
  nm = __mg_nsstr_wv(name_v)
  fcv = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("MTLFunctionConstantValues")), wvalue_bits("alloc")), wvalue_bits("init"))
  n = WArrayMetaView.at(__wv_arr_ptr(values_v))$size ## i64
  val_box = stack_alloc(8)
  i = 0 ## i64
  while i < n
    v = __mg_int(w_array_get(values_v, __wv_box_int(i)))
    raw_store_u32(val_box, 0, (v & 0xFFFF_FFFF) ## u32)
    __mg_msg3(fcv, wvalue_bits("setConstantValue:type:atIndex:"), val_box, 29, i)
    i += 1
  err_slot = stack_alloc(8)
  raw_store_u64(err_slot, 0, 0)
  fn_obj = __mg_msg3(lib, wvalue_bits("newFunctionWithName:constantValues:error:"), nm, fcv, err_slot)
  __mg_msg0(fcv, wvalue_bits("release"))
  if fn_obj == 0
    err = raw_load_u64(err_slot, 0) ## i64
    msg_wv = w_str_concat(wvalue_bits("Metal.pipeline_with_constants: "), w_string(__mg_err_cstr(err)))
    __mg_pool_pop(pool)
    __mg_raise_msg(msg_wv)
  dev = __mg_msg0(lib, wvalue_bits("device"))
  raw_store_u64(err_slot, 0, 0)
  pso = __mg_msg2(dev, wvalue_bits("newComputePipelineStateWithFunction:error:"), fn_obj, err_slot)
  __mg_msg0(fn_obj, wvalue_bits("release"))
  if pso == 0
    err = raw_load_u64(err_slot, 0) ## i64
    msg_wv = w_str_concat(wvalue_bits("Metal.pipeline_with_constants: "), w_string(__mg_err_cstr(err)))
    __mg_pool_pop(pool)
    __mg_raise_msg(msg_wv)
  __mg_pool_pop(pool)
  obj = __mg_alloc_typed(16, 14)
  WMetalHandleObj.at(obj)$handle = pso ## u64
  obj

fn w_metal_binary_archive_new(device_v) (i64) i64
  Tungsten.export!("w_metal_binary_archive_new")
  dev = __mtl_dev_arg(device_v, wvalue_bits("Metal.binary_archive_new: bad device"))
  pool = __mg_pool_push()
  desc = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("MTLBinaryArchiveDescriptor")), wvalue_bits("alloc")), wvalue_bits("init"))
  err_slot = stack_alloc(8)
  raw_store_u64(err_slot, 0, 0)
  arch = __mg_msg2(dev, wvalue_bits("newBinaryArchiveWithDescriptor:error:"), desc, err_slot)
  __mg_msg0(desc, wvalue_bits("release"))
  __mg_pool_pop(pool)
  if arch == 0
    __mg_raise_msg(wvalue_bits("Metal.binary_archive_new: creation failed"))
  obj = __mg_alloc_typed(16, 13)
  WMetalHandleObj.at(obj)$handle = arch ## u64
  obj

fn w_metal_buffer_new(device_v, byte_length_v) (i64, i64) i64
  Tungsten.export!("w_metal_buffer_new")
  dev = __mtl_dev_arg(device_v, wvalue_bits("Metal.buffer_new: bad device"))
  len = __mg_int(byte_length_v)
  if len < 0
    __mg_raise_msg(wvalue_bits("Metal.buffer_new: negative byte length"))
  alloc_len = len > 0 ? len : 16
  mb = __mg_msg2(dev, wvalue_bits("newBufferWithLength:options:"), alloc_len, 0)
  if mb == 0
    __mg_raise_msg(wvalue_bits("Metal.buffer_new: allocation failed"))
  obj = __mg_alloc_typed(32, 15)
  bv = WMetalBufferObj.at(obj)
  bv$handle = mb ## u64
  bv$size = len
  bv$offset = 0
  obj

fn w_metal_buffer_length(buffer_v) (i64) i64
  Tungsten.export!("w_metal_buffer_length")
  p = __mtl_buf_obj(buffer_v, wvalue_bits("Metal.buffer_length: bad buffer"))
  __wv_box_int(WMetalBufferObj.at(p)$size)

fn w_metal_buffer_release(buffer_v) (i64) i64
  Tungsten.export!("w_metal_buffer_release")
  p = __mg_unbox_typed(buffer_v, 15)
  if p == 0 || WMetalBufferObj.at(p)$handle == 0
    __mg_raise_msg(wvalue_bits("Metal.buffer_release: not a live buffer"))
  bv = WMetalBufferObj.at(p)
  __mg_msg0(bv$handle ## i64, wvalue_bits("release"))
  bv$handle = 0
  bv$released = 1
  bv$size = 0
  bv$offset = 0
  0

fn __mtl_ebits_bytes(eb) (i64) i64
  Tungsten.alwaysinline!
  if eb == -64 || eb == 64 || eb == 66
    return 8
  if eb == -32 || eb == 32 || eb == 33
    return 4
  if eb == -16 || eb == -116 || eb == 16 || eb == 116
    return 2
  if eb == 8 || eb == 108 || eb == -108 || eb == -109
    return 1
  0

fn __mtl_arr_info(arr_v, out_ptr, out_bytes) (i64, i64, i64) i64
  if __rt_is_array?(arr_v) != 0
    am = WArrayMetaView.at(__wv_arr_ptr(arr_v))
    eb = am$ebits ## i64
    if eb == -104
      # packed f4 (2 elements per byte)
      raw_store_u64(out_ptr, 0, (am$slots ## i64) + ((am$start ## i64) >> 1))
      raw_store_u64(out_bytes, 0, ((am$size ## i64) + 1) >> 1)
      return 1
    bsz = __mtl_ebits_bytes(eb)
    if bsz == 0
      return 0
    raw_store_u64(out_ptr, 0, (am$slots ## i64) + (am$start ## i64) * bsz)
    raw_store_u64(out_bytes, 0, (am$size ## i64) * bsz)
    return 1
  gp = __mg_unbox_typed(arr_v, 18)
  if gp != 0
    bh = RawWBigArray.at(gp)
    eb = bh$ebits ## i64
    if eb == -104
      raw_store_u64(out_ptr, 0, (bh$slots ## i64) + (bh$start >> 1))
      raw_store_u64(out_bytes, 0, (bh$size + 1) >> 1)
      return 1
    bsz = __mtl_ebits_bytes(eb)
    if bsz == 0
      return 0
    raw_store_u64(out_ptr, 0, (bh$slots ## i64) + bh$start * bsz)
    raw_store_u64(out_bytes, 0, bh$size * bsz)
    return 1
  0

fn __mtl_wrap_raw_addr(dev, base, byte_len, out_lead) (i64, i64, i64, i64) i64
  st = __mg_init_objc()
  psz = raw_load_u64(st, 232) ## i64
  if psz <= 0
    psz = 16384
  raw_store_u64(out_lead, 0, 0)
  if byte_len > 0 && (base & (psz - 1)) == 0
    aligned_len = (byte_len + psz - 1) & (0 - psz)
    if (byte_len & (psz - 1)) == 0
      mb = __mg_msg4(dev, wvalue_bits("newBufferWithBytesNoCopy:length:options:deallocator:"), base, aligned_len, 0, 0)
      if mb != 0
        return mb
  if byte_len <= 0
    return __mg_msg2(dev, wvalue_bits("newBufferWithLength:options:"), 16, 0)
  __mg_msg3(dev, wvalue_bits("newBufferWithBytes:length:options:"), base, byte_len, 0)

fn w_array_as_metal_buffer(device_v, arr_v) (i64, i64) i64
  Tungsten.export!("w_array_as_metal_buffer")
  dev = __mtl_dev_arg(device_v, wvalue_bits("Metal.buffer_for: bad device"))
  sc = stack_alloc(24)
  if __mtl_arr_info(arr_v, sc, sc + 8) == 0
    __mg_raise_msg(wvalue_bits("Metal.buffer_for: expected fixed-width typed Array or BigArray"))
  base = raw_load_u64(sc, 0) ## i64
  blen = raw_load_u64(sc, 8) ## i64
  mb = __mtl_wrap_raw_addr(dev, base, blen, sc + 16)
  if mb == 0
    __mg_raise_msg(wvalue_bits("Metal.buffer_for: Metal buffer creation failed"))
  obj = __mg_alloc_typed(32, 15)
  bv = WMetalBufferObj.at(obj)
  bv$handle = mb ## u64
  bv$size = blen
  bv$offset = raw_load_u64(sc, 16) ## i64
  obj

fn w_metal_sync_array_from_buffer(arr_v, buf_v) (i64, i64) i64
  Tungsten.export!("w_metal_sync_array_from_buffer")
  bp = __mtl_buf_obj(buf_v, wvalue_bits("Metal.sync: bad buffer"))
  sc = stack_alloc(16)
  if __mtl_arr_info(arr_v, sc, sc + 8) == 0
    __mg_raise_msg(wvalue_bits("Metal.sync: first arg must be a fixed-width typed array"))
  arr_base = raw_load_u64(sc, 0) ## i64
  blen = raw_load_u64(sc, 8) ## i64
  bv = WMetalBufferObj.at(bp)
  if blen > bv$size
    blen = bv$size
  if blen <= 0
    return 0
  buf_base = __mg_msg0(bv$handle ## i64, wvalue_bits("contents")) + bv$offset
  if arr_base != buf_base && arr_base != 0 && buf_base != 0
    raw_memcpy(arr_base, buf_base, blen)
  0

fn w_metal_buffer_for_mmap(device_v, mmap_v, byte_offset_v, byte_length_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_metal_buffer_for_mmap")
  dev = __mtl_dev_arg(device_v, wvalue_bits("Metal.buffer_for_mmap: bad device"))
  mp = __mg_unbox_typed(mmap_v, 17)
  if mp == 0
    __mg_raise_msg(wvalue_bits("Metal.buffer_for_mmap: second arg must be an Mmap"))
  mh = RawWMmap.at(mp)
  if mh$closed != 0
    __mg_raise_msg(wvalue_bits("Metal.buffer_for_mmap: mmap is closed"))
  boff = __mg_int(byte_offset_v)
  blen = __mg_int(byte_length_v)
  if boff < 0 || blen < 0 || boff + blen > mh$size
    __mg_raise_msg(wvalue_bits("Metal.buffer_for_mmap: range out of bounds"))
  st = __mg_init_objc()
  psz = raw_load_u64(st, 232) ## i64
  if psz <= 0
    psz = 16384
  raw_addr = (mh$data ## i64) + boff
  page_base = raw_addr & (0 - psz)
  lead = raw_addr - page_base
  page_end = (raw_addr + blen + psz - 1) & (0 - psz)
  aligned_len = page_end - page_base
  if aligned_len <= 0
    aligned_len = psz
  mb = __mg_msg4(dev, wvalue_bits("newBufferWithBytesNoCopy:length:options:deallocator:"), page_base, aligned_len, 0, 0)
  if mb == 0
    lead = 0
    mb = __mg_msg3(dev, wvalue_bits("newBufferWithBytes:length:options:"), raw_addr, blen > 0 ? blen : 16, 0)
  if mb == 0
    __mg_raise_msg(wvalue_bits("Metal.buffer_for_mmap: buffer creation failed"))
  obj = __mg_alloc_typed(32, 15)
  bv = WMetalBufferObj.at(obj)
  bv$handle = mb ## u64
  bv$size = blen
  bv$offset = lead
  obj

fn __mtl_buf_contents_checked(buffer_v, idx, elem_sz) (i64, i64, i64) i64
  p = __mtl_buf_obj(buffer_v, wvalue_bits("Metal.buffer: invalid buffer"))
  bv = WMetalBufferObj.at(p)
  if idx < 0 || (idx + 1) * elem_sz > bv$size
    __mg_raise_msg(wvalue_bits("Metal.buffer: index out of bounds"))
  __mg_msg0(bv$handle ## i64, wvalue_bits("contents")) + bv$offset + idx * elem_sz

fn w_metal_buffer_read_f32(buffer_v, index_v) (i64, i64) i64
  Tungsten.export!("w_metal_buffer_read_f32")
  ptr = __mtl_buf_contents_checked(buffer_v, __mg_int(index_v), 4)
  w_float(raw_load_f32(ptr, 0) ## f64)

fn w_metal_buffer_write_f32(buffer_v, index_v, value_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal_buffer_write_f32")
  ptr = __mtl_buf_contents_checked(buffer_v, __mg_int(index_v), 4)
  raw_store_f32(ptr, 0, __mg_num(value_v) ## f32)
  0

fn w_metal_buffer_read_f16(buffer_v, index_v) (i64, i64) i64
  Tungsten.export!("w_metal_buffer_read_f16")
  ptr = __mtl_buf_contents_checked(buffer_v, __mg_int(index_v), 2)
  w_float(__mg_f16_to_f64(raw_load_u16(ptr, 0) ## i64))

fn w_metal_buffer_write_f16(buffer_v, index_v, value_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal_buffer_write_f16")
  ptr = __mtl_buf_contents_checked(buffer_v, __mg_int(index_v), 2)
  raw_store_u16(ptr, 0, __mg_f64_to_f16(__mg_num(value_v)) ## u16)
  0

fn w_metal_buffer_read_bf16(buffer_v, index_v) (i64, i64) i64
  Tungsten.export!("w_metal_buffer_read_bf16")
  ptr = __mtl_buf_contents_checked(buffer_v, __mg_int(index_v), 2)
  u = (raw_load_u16(ptr, 0) ## i64) << 16
  w_float(__mg_f32_from_bits(u))

fn w_metal_buffer_write_bf16(buffer_v, index_v, value_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal_buffer_write_bf16")
  ptr = __mtl_buf_contents_checked(buffer_v, __mg_int(index_v), 2)
  u = __mg_f32_bits(__mg_num(value_v))
  if (u & 0x7FFF_FFFF) < 0x7F80_0000
    u = u + 0x7FFF + ((u >> 16) & 1)
  raw_store_u16(ptr, 0, ((u >> 16) & 0xFFFF) ## u16)
  0

fn w_metal_buffer_read_i32(buffer_v, index_v) (i64, i64) i64
  Tungsten.export!("w_metal_buffer_read_i32")
  ptr = __mtl_buf_contents_checked(buffer_v, __mg_int(index_v), 4)
  __wv_box_int(raw_load_i32(ptr, 0) ## i64)

fn w_metal_buffer_write_i32(buffer_v, index_v, value_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal_buffer_write_i32")
  ptr = __mtl_buf_contents_checked(buffer_v, __mg_int(index_v), 4)
  raw_store_u32(ptr, 0, (__mg_int(value_v) & 0xFFFF_FFFF) ## u32)
  0

fn w_metal_buffer_read_i64(buffer_v, index_v) (i64, i64) i64
  Tungsten.export!("w_metal_buffer_read_i64")
  ptr = __mtl_buf_contents_checked(buffer_v, __mg_int(index_v), 8)
  v = raw_load_i64(ptr, 0)
  v >= 0 ? w_rt_bigint_finish_one_limb(v, 0) : w_rt_bigint_finish_one_limb(0 - v, 1)

fn w_metal_buffer_write_i64(buffer_v, index_v, value_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal_buffer_write_i64")
  ptr = __mtl_buf_contents_checked(buffer_v, __mg_int(index_v), 8)
  val = __wv_is_bigint?(value_v) ? w_rt_integer_low_i64(value_v) : __mg_int(value_v)
  raw_store_u64(ptr, 0, val ## u64)
  0

fn w_metal_buffer_view(buffer_v, ebits_v, length_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal_buffer_view")
  p = __mtl_buf_obj(buffer_v, wvalue_bits("Metal.buffer_view: bad buffer"))
  bv = WMetalBufferObj.at(p)
  eb = __mg_int(ebits_v)
  len = __mg_int(length_v)
  bsz = __mtl_ebits_bytes(eb)
  if bsz <= 0 || len < 0 || len * bsz > bv$size
    __mg_raise_msg(wvalue_bits("Metal.buffer_view: invalid ebits or length"))
  data_ptr = __mg_msg0(bv$handle ## i64, wvalue_bits("contents")) + bv$offset
  hdr_ptr = __mg_alloc_typed(32, 0)
  hdr = WArrayMetaView.at(hdr_ptr)
  hdr$flags = 4
  hdr$ebits = eb ## i8
  hdr$encoding_id = 0
  hdr$gc_flags = 0
  hdr$start = 0
  hdr$size = len ## i32
  hdr$cap = len ## i32
  hdr$slots = data_ptr ## u64
  0xFFF4_0000_0000_0000 | hdr_ptr

fn w_metal_buffer_write_from_mmap(buffer_v, dst_offset_v, mmap_v, src_offset_v, byte_length_v) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_metal_buffer_write_from_mmap")
  bp = __mtl_buf_obj(buffer_v, wvalue_bits("Metal.buffer_write_from_mmap: bad buffer"))
  mp = __mg_unbox_typed(mmap_v, 17)
  if mp == 0
    __mg_raise_msg(wvalue_bits("Metal.buffer_write_from_mmap: bad mmap"))
  bv = WMetalBufferObj.at(bp)
  mh = RawWMmap.at(mp)
  if mh$closed != 0
    __mg_raise_msg(wvalue_bits("Metal.buffer_write_from_mmap: mmap is closed"))
  doff = __mg_int(dst_offset_v)
  soff = __mg_int(src_offset_v)
  blen = __mg_int(byte_length_v)
  if doff < 0 || soff < 0 || blen < 0 || doff + blen > bv$size || soff + blen > mh$size
    __mg_raise_msg(wvalue_bits("Metal.buffer_write_from_mmap: range out of bounds"))
  if blen > 0
    dst = __mg_msg0(bv$handle ## i64, wvalue_bits("contents")) + bv$offset + doff
    raw_memcpy(dst, (mh$data ## i64) + soff, blen)
  0

fn __mtl_fp8_e4m3_decode(b) (i64) f64
  sign = (b >> 7) & 1
  exp = (b >> 3) & 15
  man = b & 7
  if exp == 15 && man == 7
    return raw_bits_to_f64(0x7FF8_0000_0000_0000)
  v = ~0.0
  if exp == 0
    v = (man ## f64) * (~1.0 / ~512.0)
  else
    # 2^(exp - 7) * (1 + man/8)
    sh = exp - 7
    scale = sh >= 0 ? ((1 << sh) ## f64) : (~1.0 / ((1 << (0 - sh)) ## f64))
    v = (~1.0 + (man ## f64) * ~0.125) * scale
  sign != 0 ? (0.0 - v) : v

fn w_metal_fp8_e4m3_gather_rows(dst_v, mmaps_v, offsets_v, row_width_v, scale_v) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_metal_fp8_e4m3_gather_rows")
  bp = __mtl_buf_obj(dst_v, wvalue_bits("Metal.fp8_gather: bad buffer"))
  if __rt_is_array?(mmaps_v) == 0 || __rt_is_array?(offsets_v) == 0
    __mg_raise_msg(wvalue_bits("Metal.fp8_gather: mmaps and offsets must be Arrays"))
  nrows = WArrayMetaView.at(__wv_arr_ptr(mmaps_v))$size ## i64
  if (WArrayMetaView.at(__wv_arr_ptr(offsets_v))$size ## i64) != nrows
    __mg_raise_msg(wvalue_bits("Metal.fp8_gather: mmaps/offsets length mismatch"))
  rw = __mg_int(row_width_v)
  scl = __mg_num(scale_v)
  bv = WMetalBufferObj.at(bp)
  if rw < 0 || nrows * rw * 4 > bv$size
    __mg_raise_msg(wvalue_bits("Metal.fp8_gather: dst buffer too small"))
  dst = __mg_msg0(bv$handle ## i64, wvalue_bits("contents")) + bv$offset
  r = 0 ## i64
  while r < nrows
    mp = __mg_unbox_typed(w_array_get(mmaps_v, __wv_box_int(r)), 17)
    off = __mg_int(w_array_get(offsets_v, __wv_box_int(r)))
    if mp == 0
      __mg_raise_msg(wvalue_bits("Metal.fp8_gather: element is not Mmap"))
    mh = RawWMmap.at(mp)
    if mh$closed != 0 || off < 0 || off + rw > mh$size
      __mg_raise_msg(wvalue_bits("Metal.fp8_gather: mmap closed or offset out of bounds"))
    src = (mh$data ## i64) + off
    row_dst = dst + r * rw * 4
    c = 0 ## i64
    while c < rw
      val = __mtl_fp8_e4m3_decode(raw_load_u8(src, c) ## i64) * scl
      raw_store_f32(row_dst, c << 2, val ## f32)
      c += 1
    r += 1
  0

fn w_q8_split_blocks(scales_buf_v, quants_buf_v, mmap_v, src_offset_v, n_blocks_v) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_q8_split_blocks")
  sp = __mtl_buf_obj(scales_buf_v, wvalue_bits("Metal.q8_split: bad scales buffer"))
  qp = __mtl_buf_obj(quants_buf_v, wvalue_bits("Metal.q8_split: bad quants buffer"))
  mp = __mg_unbox_typed(mmap_v, 17)
  if mp == 0
    __mg_raise_msg(wvalue_bits("Metal.q8_split: bad mmap"))
  sbv = WMetalBufferObj.at(sp)
  qbv = WMetalBufferObj.at(qp)
  mh = RawWMmap.at(mp)
  soff = __mg_int(src_offset_v)
  nb = __mg_int(n_blocks_v)
  if mh$closed != 0 || soff < 0 || nb < 0 || soff + nb * 34 > mh$size || nb * 2 > sbv$size || nb * 32 > qbv$size
    __mg_raise_msg(wvalue_bits("Metal.q8_split: bounds check failed"))
  s_dst = __mg_msg0(sbv$handle ## i64, wvalue_bits("contents")) + sbv$offset
  q_dst = __mg_msg0(qbv$handle ## i64, wvalue_bits("contents")) + qbv$offset
  src = (mh$data ## i64) + soff
  b = 0 ## i64
  while b < nb
    bs = src + b * 34
    raw_store_u16(s_dst, b << 1, raw_load_u16(bs, 0))
    raw_memcpy(q_dst + (b << 5), bs + 2, 32)
    b += 1
  0

fn w_q8_dequant_row(dst_buf_v, dst_off_floats_v, mmap_v, src_off_v, n_blocks_v) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_q8_dequant_row")
  dp = __mtl_buf_obj(dst_buf_v, wvalue_bits("Metal.q8_dequant: bad dst buffer"))
  mp = __mg_unbox_typed(mmap_v, 17)
  if mp == 0
    __mg_raise_msg(wvalue_bits("Metal.q8_dequant: bad mmap"))
  dbv = WMetalBufferObj.at(dp)
  mh = RawWMmap.at(mp)
  doff = __mg_int(dst_off_floats_v)
  soff = __mg_int(src_off_v)
  nb = __mg_int(n_blocks_v)
  if mh$closed != 0 || doff < 0 || soff < 0 || nb < 0 || soff + nb * 34 > mh$size || (doff + nb * 32) * 4 > dbv$size
    __mg_raise_msg(wvalue_bits("Metal.q8_dequant: bounds check failed"))
  dst = __mg_msg0(dbv$handle ## i64, wvalue_bits("contents")) + dbv$offset + (doff << 2)
  src = (mh$data ## i64) + soff
  b = 0 ## i64
  while b < nb
    bs = src + b * 34
    scl = __mg_f16_to_f64(raw_load_u16(bs, 0) ## i64)
    bdst = dst + (b << 7)
    j = 0 ## i64
    while j < 32
      qb = raw_load_i8(bs + 2, j) ## f64
      raw_store_f32(bdst, j << 2, (scl * qb) ## f32)
      j += 1
    b += 1
  0

fn w_metal_queue_new(device_v) (i64) i64
  Tungsten.export!("w_metal_queue_new")
  dev = __mtl_dev_arg(device_v, wvalue_bits("Metal.queue_new: bad device"))
  q = __mg_msg0(dev, wvalue_bits("newCommandQueue"))
  if q == 0
    __mg_raise_msg(wvalue_bits("Metal.queue_new: creation failed"))
  obj = __mg_alloc_typed(48, 16)
  WMetalQueueObj.at(obj)$handle = q ## u64
  obj

fn w_metal_capture_begin(device_v, path_v) (i64, i64) i64
  Tungsten.export!("w_metal_capture_begin")
  dev = __mtl_dev_arg(device_v, wvalue_bits("Metal.capture_begin: bad device"))
  pool = __mg_pool_push()
  ps = __mg_nsstr_wv(path_v)
  mgr = __mg_msg0(__mg_cls(wvalue_bits("MTLCaptureManager")), wvalue_bits("sharedCaptureManager"))
  desc = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("MTLCaptureDescriptor")), wvalue_bits("alloc")), wvalue_bits("init"))
  __mg_msg1(desc, wvalue_bits("setCaptureObject:"), dev)
  if ps != 0
    __mg_msg1(desc, wvalue_bits("setDestination:"), 2)
    __mg_msg1(desc, wvalue_bits("setOutputURL:"), __mg_msg1(__mg_cls(wvalue_bits("NSURL")), wvalue_bits("fileURLWithPath:"), ps))
  err_slot = stack_alloc(8)
  raw_store_u64(err_slot, 0, 0)
  __mg_msg2(mgr, wvalue_bits("startCaptureWithDescriptor:error:"), desc, err_slot)
  __mg_msg0(desc, wvalue_bits("release"))
  __mg_pool_pop(pool)
  0

fn w_metal_capture_end() () i64
  Tungsten.export!("w_metal_capture_end")
  if __mg_is_macos() != 0
    mgr = __mg_msg0(__mg_cls(wvalue_bits("MTLCaptureManager")), wvalue_bits("sharedCaptureManager"))
    if mgr != 0
      __mg_msg0(mgr, wvalue_bits("stopCapture"))
  0

fn __mtl_bind_arg(enc, slot_idx, bv_wv, dev, who_wv) (i64, i64, i64, i64, i64) i64
  bp = __mg_unbox_typed(bv_wv, 15)
  if bp != 0
    bv = WMetalBufferObj.at(bp)
    if bv$released != 0 || bv$handle == 0
      __mg_raise_msg(wvalue_bits("Metal: buffer has been released"))
    __mg_msg3(enc, wvalue_bits("setBuffer:offset:atIndex:"), bv$handle ## i64, bv$offset, slot_idx)
    return bv$handle ## i64
  if __wv_is_int?(bv_wv) || __wv_is_double?(bv_wv)
    box = stack_alloc(8)
    if __wv_is_int?(bv_wv)
      raw_store_u32(box, 0, (__wv_as_int(bv_wv) & 0xFFFF_FFFF) ## u32)
    else
      raw_store_f32(box, 0, __wv_unbox_f64(bv_wv) ## f32)
    __mg_msg3(enc, wvalue_bits("setBytes:length:atIndex:"), box, 4, slot_idx)
    return 1
  sc = stack_alloc(24)
  if __mtl_arr_info(bv_wv, sc, sc + 8) != 0
    mb = __mtl_wrap_raw_addr(dev, raw_load_u64(sc, 0) ## i64, raw_load_u64(sc, 8) ## i64, sc + 16)
    if mb != 0
      __mg_msg0(mb, wvalue_bits("autorelease"))
      __mg_msg3(enc, wvalue_bits("setBuffer:offset:atIndex:"), mb, raw_load_u64(sc, 16) ## i64, slot_idx)
      return mb
  __mg_raise_msg(who_wv)
  0

fn __mtl_finish_eager(cmd, enc, who_wv) (i64, i64, i64) i64
  __mg_msg0(enc, wvalue_bits("endEncoding"))
  __mg_msg0(cmd, wvalue_bits("commit"))
  __mg_msg0(cmd, wvalue_bits("waitUntilCompleted"))
  if __mg_msg0(cmd, wvalue_bits("status")) == 5
    err = __mg_msg0(cmd, wvalue_bits("error"))
    __mg_raise_msg(w_str_concat(who_wv, w_string(__mg_err_cstr(err))))
  0

fn w_metal_dispatch1(queue_v, pipeline_v, buf0_v, buf1_v, buf2_v, threads_v) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_metal_dispatch1")
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.dispatch: bad queue"))
  ps = __mtl_pso_arg(pipeline_v, wvalue_bits("Metal.dispatch: bad pipeline"))
  threads = __mg_int(threads_v)
  if threads <= 0
    __mg_raise_msg(wvalue_bits("Metal.dispatch: threads must be positive"))
  pool = __mg_pool_push()
  qv = WMetalQueueObj.at(qp)
  dev = __mg_msg0(qv$handle ## i64, wvalue_bits("device"))
  enc = qv$batch_encoder ## i64
  cmd = 0 ## i64
  if enc == 0
    cmd = __mg_msg0(qv$handle ## i64, wvalue_bits("commandBuffer"))
    enc = __mg_msg0(cmd, wvalue_bits("computeCommandEncoder"))
    __mg_msg1(enc, wvalue_bits("setComputePipelineState:"), ps)
  else
    if (qv$batch_pipeline ## i64) != ps
      __mg_msg1(enc, wvalue_bits("setComputePipelineState:"), ps)
      qv$batch_pipeline = ps ## u64
  __mtl_bind_arg(enc, 0, buf0_v, dev, wvalue_bits("Metal.dispatch: bad arg 0"))
  __mtl_bind_arg(enc, 1, buf1_v, dev, wvalue_bits("Metal.dispatch: bad arg 1"))
  __mtl_bind_arg(enc, 2, buf2_v, dev, wvalue_bits("Metal.dispatch: bad arg 2"))
  tgw = __mg_msg0(ps, wvalue_bits("maxTotalThreadsPerThreadgroup"))
  if tgw > threads
    tgw = threads
  if tgw <= 0
    tgw = 1
  st = __mg_init_objc()
  ffi_msg_2_mtlsize(raw_load_u64(st, 16) ## i64, enc, __mg_sel(wvalue_bits("dispatchThreads:threadsPerThreadgroup:")), threads, 1, 1, tgw, 1, 1)
  if cmd != 0
    __mtl_finish_eager(cmd, enc, wvalue_bits("Metal.dispatch: "))
  __mg_pool_pop(pool)
  0

fn w_metal_dispatch_n(queue_v, pipeline_v, bufs_v, threads_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_metal_dispatch_n")
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.dispatch_n: bad queue"))
  ps = __mtl_pso_arg(pipeline_v, wvalue_bits("Metal.dispatch_n: bad pipeline"))
  if __rt_is_array?(bufs_v) == 0
    __mg_raise_msg(wvalue_bits("Metal.dispatch_n: bufs must be an Array"))
  threads = __mg_int(threads_v)
  if threads <= 0
    __mg_raise_msg(wvalue_bits("Metal.dispatch_n: threads must be positive"))
  pool = __mg_pool_push()
  qv = WMetalQueueObj.at(qp)
  dev = __mg_msg0(qv$handle ## i64, wvalue_bits("device"))
  enc = qv$batch_encoder ## i64
  cmd = 0 ## i64
  if enc == 0
    cmd = __mg_msg0(qv$handle ## i64, wvalue_bits("commandBuffer"))
    enc = __mg_msg0(cmd, wvalue_bits("computeCommandEncoder"))
    __mg_msg1(enc, wvalue_bits("setComputePipelineState:"), ps)
  else
    if (qv$batch_pipeline ## i64) != ps
      __mg_msg1(enc, wvalue_bits("setComputePipelineState:"), ps)
      qv$batch_pipeline = ps ## u64
  nb = WArrayMetaView.at(__wv_arr_ptr(bufs_v))$size ## i64
  i = 0 ## i64
  while i < nb
    __mtl_bind_arg(enc, i, w_array_get(bufs_v, __wv_box_int(i)), dev, wvalue_bits("Metal.dispatch_n: unbindable arg"))
    i += 1
  tgw = __mg_msg0(ps, wvalue_bits("maxTotalThreadsPerThreadgroup"))
  if tgw > threads
    tgw = threads
  if tgw <= 0
    tgw = 1
  st = __mg_init_objc()
  ffi_msg_2_mtlsize(raw_load_u64(st, 16) ## i64, enc, __mg_sel(wvalue_bits("dispatchThreads:threadsPerThreadgroup:")), threads, 1, 1, tgw, 1, 1)
  if cmd != 0
    __mtl_finish_eager(cmd, enc, wvalue_bits("Metal.dispatch_n: "))
  __mg_pool_pop(pool)
  0

fn w_metal_dispatch_groups(queue_v, pipeline_v, bufs_v, n_groups_v, threads_per_group_v) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_metal_dispatch_groups")
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.dispatch_groups: bad queue"))
  ps = __mtl_pso_arg(pipeline_v, wvalue_bits("Metal.dispatch_groups: bad pipeline"))
  if __rt_is_array?(bufs_v) == 0
    __mg_raise_msg(wvalue_bits("Metal.dispatch_groups: bufs must be an Array"))
  ng = __mg_int(n_groups_v)
  tpg = __mg_int(threads_per_group_v)
  if ng <= 0 || tpg <= 0
    __mg_raise_msg(wvalue_bits("Metal.dispatch_groups: dims must be positive"))
  pool = __mg_pool_push()
  qv = WMetalQueueObj.at(qp)
  dev = __mg_msg0(qv$handle ## i64, wvalue_bits("device"))
  enc = qv$batch_encoder ## i64
  cmd = 0 ## i64
  if enc == 0
    cmd = __mg_msg0(qv$handle ## i64, wvalue_bits("commandBuffer"))
    enc = __mg_msg0(cmd, wvalue_bits("computeCommandEncoder"))
    __mg_msg1(enc, wvalue_bits("setComputePipelineState:"), ps)
  else
    if (qv$batch_pipeline ## i64) != ps
      __mg_msg1(enc, wvalue_bits("setComputePipelineState:"), ps)
      qv$batch_pipeline = ps ## u64
  nb = WArrayMetaView.at(__wv_arr_ptr(bufs_v))$size ## i64
  i = 0 ## i64
  while i < nb
    __mtl_bind_arg(enc, i, w_array_get(bufs_v, __wv_box_int(i)), dev, wvalue_bits("Metal.dispatch_groups: unbindable arg"))
    i += 1
  st = __mg_init_objc()
  ffi_msg_2_mtlsize(raw_load_u64(st, 16) ## i64, enc, __mg_sel(wvalue_bits("dispatchThreads:threadsPerThreadgroup:")), ng * tpg, 1, 1, tpg, 1, 1)
  if cmd != 0
    __mtl_finish_eager(cmd, enc, wvalue_bits("Metal.dispatch_groups: "))
  __mg_pool_pop(pool)
  0

fn w_metal_dispatch_groups_3d(queue_v, pipeline_v, bufs_v, n_tg_x_v, n_tg_y_v, n_tg_z_v, threads_x_v, threads_y_v, threads_z_v) (i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_metal_dispatch_groups_3d")
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.dispatch_groups_3d: bad queue"))
  ps = __mtl_pso_arg(pipeline_v, wvalue_bits("Metal.dispatch_groups_3d: bad pipeline"))
  if __rt_is_array?(bufs_v) == 0
    __mg_raise_msg(wvalue_bits("Metal.dispatch_groups_3d: bufs must be an Array"))
  gx = __mg_int(n_tg_x_v)
  gy = __mg_int(n_tg_y_v)
  gz = __mg_int(n_tg_z_v)
  tx = __mg_int(threads_x_v)
  ty = __mg_int(threads_y_v)
  tz = __mg_int(threads_z_v)
  if gx <= 0 || gy <= 0 || gz <= 0 || tx <= 0 || ty <= 0 || tz <= 0
    __mg_raise_msg(wvalue_bits("Metal.dispatch_groups_3d: dims must be positive"))
  pool = __mg_pool_push()
  qv = WMetalQueueObj.at(qp)
  dev = __mg_msg0(qv$handle ## i64, wvalue_bits("device"))
  enc = qv$batch_encoder ## i64
  cmd = 0 ## i64
  if enc == 0
    cmd = __mg_msg0(qv$handle ## i64, wvalue_bits("commandBuffer"))
    enc = __mg_msg0(cmd, wvalue_bits("computeCommandEncoder"))
    __mg_msg1(enc, wvalue_bits("setComputePipelineState:"), ps)
  else
    if (qv$batch_pipeline ## i64) != ps
      __mg_msg1(enc, wvalue_bits("setComputePipelineState:"), ps)
      qv$batch_pipeline = ps ## u64
  nb = WArrayMetaView.at(__wv_arr_ptr(bufs_v))$size ## i64
  i = 0 ## i64
  while i < nb
    __mtl_bind_arg(enc, i, w_array_get(bufs_v, __wv_box_int(i)), dev, wvalue_bits("Metal.dispatch_groups_3d: unbindable arg"))
    i += 1
  st = __mg_init_objc()
  ffi_msg_2_mtlsize(raw_load_u64(st, 16) ## i64, enc, __mg_sel(wvalue_bits("dispatchThreadgroups:threadsPerThreadgroup:")), gx, gy, gz, tx, ty, tz)
  if cmd != 0
    __mtl_finish_eager(cmd, enc, wvalue_bits("Metal.dispatch_groups_3d: "))
  __mg_pool_pop(pool)
  0

fn w_metal_compute(source_v, name_v, bufs_v, threads_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_metal_compute")
  if __mg_is_macos() == 0
    __mg_raise_msg(wvalue_bits("Metal.compute: requires macOS"))
  if __rt_is_string?(source_v) == 0 || __rt_is_string?(name_v) == 0 || __rt_is_array?(bufs_v) == 0
    __mg_raise_msg(wvalue_bits("Metal.compute: bad arguments"))
  threads = __mg_int(threads_v)
  if threads <= 0
    __mg_raise_msg(wvalue_bits("Metal.compute: threads must be positive"))
  pool = __mg_pool_push()
  st = __mg_init_objc()
  dev = raw_load_u64(st, 208) ## i64
  if dev == 0
    dev = __mtl_default_dev_raw()
    if dev == 0
      __mg_pool_pop(pool)
      __mg_raise_msg(wvalue_bits("Metal.compute: no default device"))
    __mg_msg0(dev, wvalue_bits("retain"))
    raw_store_u64(st, 208, dev)
    raw_store_u64(st, 216, __mg_msg0(dev, wvalue_bits("newCommandQueue")))
    raw_store_u64(st, 224, __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("NSMutableDictionary")), wvalue_bits("alloc")), wvalue_bits("init")))
  q = raw_load_u64(st, 216) ## i64
  cache = raw_load_u64(st, 224) ## i64
  key_wv = w_str_concat(source_v, w_str_concat(wvalue_bits("||"), name_v))
  ns_key = __mg_nsstr_wv(key_wv)
  ps = __mg_msg1(cache, wvalue_bits("objectForKey:"), ns_key)
  if ps == 0
    opts = __mtl_make_compile_opts(0)
    err_slot = stack_alloc(8)
    raw_store_u64(err_slot, 0, 0)
    lib = __mg_msg3(dev, wvalue_bits("newLibraryWithSource:options:error:"), __mg_nsstr_wv(source_v), opts, err_slot)
    __mg_msg0(opts, wvalue_bits("release"))
    if lib == 0
      err = raw_load_u64(err_slot, 0) ## i64
      msg_wv = w_str_concat(wvalue_bits("Metal.compute: "), w_string(__mg_err_cstr(err)))
      __mg_pool_pop(pool)
      __mg_raise_msg(msg_wv)
    fn_obj = __mg_msg1(lib, wvalue_bits("newFunctionWithName:"), __mg_nsstr_wv(name_v))
    if fn_obj == 0
      __mg_msg0(lib, wvalue_bits("release"))
      __mg_pool_pop(pool)
      __mg_raise_msg(w_str_concat(wvalue_bits("Metal.compute: kernel not found: "), name_v))
    raw_store_u64(err_slot, 0, 0)
    ps = __mg_msg2(dev, wvalue_bits("newComputePipelineStateWithFunction:error:"), fn_obj, err_slot)
    __mg_msg0(fn_obj, wvalue_bits("release"))
    __mg_msg0(lib, wvalue_bits("release"))
    if ps == 0
      err = raw_load_u64(err_slot, 0) ## i64
      msg_wv = w_str_concat(wvalue_bits("Metal.compute: "), w_string(__mg_err_cstr(err)))
      __mg_pool_pop(pool)
      __mg_raise_msg(msg_wv)
    __mg_msg2(cache, wvalue_bits("setObject:forKey:"), ps, ns_key)
    __mg_msg0(ps, wvalue_bits("release"))
  cmd = __mg_msg0(q, wvalue_bits("commandBuffer"))
  enc = __mg_msg0(cmd, wvalue_bits("computeCommandEncoder"))
  __mg_msg1(enc, wvalue_bits("setComputePipelineState:"), ps)
  nb = WArrayMetaView.at(__wv_arr_ptr(bufs_v))$size ## i64
  i = 0 ## i64
  while i < nb
    __mtl_bind_arg(enc, i, w_array_get(bufs_v, __wv_box_int(i)), dev, wvalue_bits("Metal.compute: unbindable arg"))
    i += 1
  tgw = __mg_msg0(ps, wvalue_bits("maxTotalThreadsPerThreadgroup"))
  if tgw > threads
    tgw = threads
  if tgw <= 0
    tgw = 1
  ffi_msg_2_mtlsize(raw_load_u64(st, 16) ## i64, enc, __mg_sel(wvalue_bits("dispatchThreads:threadsPerThreadgroup:")), threads, 1, 1, tgw, 1, 1)
  __mtl_finish_eager(cmd, enc, wvalue_bits("Metal.compute: "))
  __mg_pool_pop(pool)
  0

fn __mtl_batch_open(queue_v, concurrent, event_v, wait_val) (i64, i64, i64, i64) i64
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.batch_begin: bad queue"))
  qv = WMetalQueueObj.at(qp)
  if qv$batch_cmd != 0
    __mg_raise_msg(wvalue_bits("Metal.batch_begin: batch already open on queue"))
  pool = __mg_pool_push()
  cmd = __mg_msg0(qv$handle ## i64, wvalue_bits("commandBuffer"))
  if cmd == 0
    __mg_pool_pop(pool)
    __mg_raise_msg(wvalue_bits("Metal.batch_begin: commandBuffer failed"))
  __mg_msg0(cmd, wvalue_bits("retain"))
  if event_v != 0
    ep = __mtl_buf_obj(event_v, wvalue_bits("Metal.batch_begin_wait: bad event"))
    __mg_msg2(cmd, wvalue_bits("encodeWaitForEvent:value:"), WMetalBufferObj.at(ep)$handle ## i64, wait_val)
  enc = concurrent != 0 ? __mg_msg1(cmd, wvalue_bits("computeCommandEncoderWithDispatchType:"), 1) : __mg_msg0(cmd, wvalue_bits("computeCommandEncoder"))
  if enc == 0
    __mg_msg0(cmd, wvalue_bits("release"))
    __mg_pool_pop(pool)
    __mg_raise_msg(wvalue_bits("Metal.batch_begin: encoder failed"))
  __mg_msg0(enc, wvalue_bits("retain"))
  qv$batch_cmd = cmd ## u64
  qv$batch_encoder = enc ## u64
  qv$batch_pipeline = 0
  __mg_pool_pop(pool)
  0

fn w_metal_batch_begin(queue_v) (i64) i64
  Tungsten.export!("w_metal_batch_begin")
  __mtl_batch_open(queue_v, 0, 0, 0)

fn w_metal_batch_begin_concurrent(queue_v) (i64) i64
  Tungsten.export!("w_metal_batch_begin_concurrent")
  __mtl_batch_open(queue_v, 1, 0, 0)

fn w_metal_batch_begin_concurrent_wait(queue_v, event_v, value_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal_batch_begin_concurrent_wait")
  __mtl_batch_open(queue_v, 1, event_v, __mg_int(value_v))

fn w_metal_batch_barrier(queue_v) (i64) i64
  Tungsten.export!("w_metal_batch_barrier")
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.batch_barrier: bad queue"))
  qv = WMetalQueueObj.at(qp)
  if qv$batch_encoder == 0
    __mg_raise_msg(wvalue_bits("Metal.batch_barrier: no batch open"))
  # MTLBarrierScopeBuffers = 1
  __mg_msg1(qv$batch_encoder ## i64, wvalue_bits("memoryBarrierWithScope:"), 1)
  0

fn w_metal_batch_barrier_resources(queue_v, bufs_v) (i64, i64) i64
  Tungsten.export!("w_metal_batch_barrier_resources")
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.batch_barrier_resources: bad queue"))
  qv = WMetalQueueObj.at(qp)
  if qv$batch_encoder == 0
    __mg_raise_msg(wvalue_bits("Metal.batch_barrier_resources: no batch open"))
  if __rt_is_array?(bufs_v) == 0
    __mg_raise_msg(wvalue_bits("Metal.batch_barrier_resources: bufs must be array"))
  n = WArrayMetaView.at(__wv_arr_ptr(bufs_v))$size ## i64
  if n <= 0
    return 0
  arr = raw_malloc(n << 3)
  i = 0 ## i64
  while i < n
    bp = __mtl_buf_obj(w_array_get(bufs_v, __wv_box_int(i)), wvalue_bits("Metal.batch_barrier_resources: bad buffer"))
    raw_store_u64(arr, i << 3, WMetalBufferObj.at(bp)$handle)
    i += 1
  __mg_msg2(qv$batch_encoder ## i64, wvalue_bits("memoryBarrierWithResources:count:"), arr, n)
  raw_free(arr)
  0

fn w_metal_set_threadgroup_memory(queue_v, length_v, index_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal_set_threadgroup_memory")
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.set_threadgroup_memory: bad queue"))
  qv = WMetalQueueObj.at(qp)
  if qv$batch_encoder == 0
    __mg_raise_msg(wvalue_bits("Metal.set_threadgroup_memory: no batch open"))
  len = __mg_int(length_v)
  idx = __mg_int(index_v)
  if len <= 0 || idx < 0
    __mg_raise_msg(wvalue_bits("Metal.set_threadgroup_memory: invalid length/index"))
  __mg_msg2(qv$batch_encoder ## i64, wvalue_bits("setThreadgroupMemoryLength:atIndex:"), len, idx)
  0

fn w_metal_batch_commit(queue_v) (i64) i64
  Tungsten.export!("w_metal_batch_commit")
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.batch_commit: bad queue"))
  qv = WMetalQueueObj.at(qp)
  if qv$batch_cmd == 0
    __mg_raise_msg(wvalue_bits("Metal.batch_commit: no batch open"))
  pool = __mg_pool_push()
  cmd = qv$batch_cmd ## i64
  enc = qv$batch_encoder ## i64
  __mg_msg0(enc, wvalue_bits("endEncoding"))
  __mg_msg0(cmd, wvalue_bits("commit"))
  __mg_msg0(cmd, wvalue_bits("waitUntilCompleted"))
  status = __mg_msg0(cmd, wvalue_bits("status"))
  err = __mg_msg0(cmd, wvalue_bits("error"))
  __mg_msg0(enc, wvalue_bits("release"))
  __mg_msg0(cmd, wvalue_bits("release"))
  qv$batch_cmd = 0
  qv$batch_encoder = 0
  qv$batch_pipeline = 0
  if status == 5
    msg_wv = w_str_concat(wvalue_bits("Metal.batch_commit: "), w_string(__mg_err_cstr(err)))
    __mg_pool_pop(pool)
    __mg_raise_msg(msg_wv)
  __mg_pool_pop(pool)
  0

fn w_metal_batch_commit_ms(queue_v) (i64) i64
  Tungsten.export!("w_metal_batch_commit_ms")
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.batch_commit_ms: bad queue"))
  qv = WMetalQueueObj.at(qp)
  if qv$batch_cmd == 0
    __mg_raise_msg(wvalue_bits("Metal.batch_commit_ms: no batch open"))
  pool = __mg_pool_push()
  cmd = qv$batch_cmd ## i64
  enc = qv$batch_encoder ## i64
  __mg_msg0(enc, wvalue_bits("endEncoding"))
  __mg_msg0(cmd, wvalue_bits("commit"))
  __mg_msg0(cmd, wvalue_bits("waitUntilCompleted"))
  status = __mg_msg0(cmd, wvalue_bits("status"))
  err = __mg_msg0(cmd, wvalue_bits("error"))
  t0 = __mg_msg_f64_0(cmd, wvalue_bits("GPUStartTime"))
  t1 = __mg_msg_f64_0(cmd, wvalue_bits("GPUEndTime"))
  __mg_msg0(enc, wvalue_bits("release"))
  __mg_msg0(cmd, wvalue_bits("release"))
  qv$batch_cmd = 0
  qv$batch_encoder = 0
  qv$batch_pipeline = 0
  if status == 5
    msg_wv = w_str_concat(wvalue_bits("Metal.batch_commit_ms: "), w_string(__mg_err_cstr(err)))
    __mg_pool_pop(pool)
    __mg_raise_msg(msg_wv)
  __mg_pool_pop(pool)
  w_float((t1 - t0) * ~1000.0)

fn w_metal_batch_commit_async(queue_v) (i64) i64
  Tungsten.export!("w_metal_batch_commit_async")
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.batch_commit_async: bad queue"))
  qv = WMetalQueueObj.at(qp)
  if qv$batch_cmd == 0
    __mg_raise_msg(wvalue_bits("Metal.batch_commit_async: no batch open"))
  cmd = qv$batch_cmd ## i64
  enc = qv$batch_encoder ## i64
  __mg_msg0(enc, wvalue_bits("endEncoding"))
  __mg_msg0(cmd, wvalue_bits("commit"))
  __mg_msg0(enc, wvalue_bits("release"))
  qv$batch_cmd = 0
  qv$batch_encoder = 0
  qv$batch_pipeline = 0
  obj = __mg_alloc_typed(32, 15)
  WMetalBufferObj.at(obj)$handle = cmd ## u64
  obj

fn w_metal_batch_commit_async_signal(queue_v, event_v, value_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal_batch_commit_async_signal")
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.batch_commit_async_signal: bad queue"))
  ep = __mtl_buf_obj(event_v, wvalue_bits("Metal.batch_commit_async_signal: bad event"))
  qv = WMetalQueueObj.at(qp)
  if qv$batch_cmd == 0
    __mg_raise_msg(wvalue_bits("Metal.batch_commit_async_signal: no batch open"))
  cmd = qv$batch_cmd ## i64
  enc = qv$batch_encoder ## i64
  __mg_msg0(enc, wvalue_bits("endEncoding"))
  __mg_msg2(cmd, wvalue_bits("encodeSignalEvent:value:"), WMetalBufferObj.at(ep)$handle ## i64, __mg_int(value_v))
  __mg_msg0(cmd, wvalue_bits("commit"))
  __mg_msg0(enc, wvalue_bits("release"))
  qv$batch_cmd = 0
  qv$batch_encoder = 0
  qv$batch_pipeline = 0
  obj = __mg_alloc_typed(32, 15)
  WMetalBufferObj.at(obj)$handle = cmd ## u64
  obj

fn w_metal_command_buffer_wait(cb_v) (i64) i64
  Tungsten.export!("w_metal_command_buffer_wait")
  p = __mtl_buf_obj(cb_v, wvalue_bits("Metal.command_buffer_wait: bad command buffer"))
  bv = WMetalBufferObj.at(p)
  cmd = bv$handle ## i64
  pool = __mg_pool_push()
  __mg_msg0(cmd, wvalue_bits("waitUntilCompleted"))
  status = __mg_msg0(cmd, wvalue_bits("status"))
  err = __mg_msg0(cmd, wvalue_bits("error"))
  t0 = __mg_msg_f64_0(cmd, wvalue_bits("GPUStartTime"))
  t1 = __mg_msg_f64_0(cmd, wvalue_bits("GPUEndTime"))
  __mg_msg0(cmd, wvalue_bits("release"))
  bv$handle = 0
  bv$released = 1
  if status == 5
    msg_wv = w_str_concat(wvalue_bits("Metal.command_buffer_wait: "), w_string(__mg_err_cstr(err)))
    __mg_pool_pop(pool)
    __mg_raise_msg(msg_wv)
  __mg_pool_pop(pool)
  w_float((t1 - t0) * ~1000.0)

fn w_metal_event_new(device_v) (i64) i64
  Tungsten.export!("w_metal_event_new")
  dev = __mtl_dev_arg(device_v, wvalue_bits("Metal.event_new: bad device"))
  ev = __mg_msg0(dev, wvalue_bits("newSharedEvent"))
  if ev == 0
    __mg_raise_msg(wvalue_bits("Metal.event_new: creation failed"))
  obj = __mg_alloc_typed(32, 15)
  WMetalBufferObj.at(obj)$handle = ev ## u64
  obj

fn w_metal_event_wait(event_v, value_v, timeout_ms_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal_event_wait")
  ep = __mtl_buf_obj(event_v, wvalue_bits("Metal.event_wait: bad event"))
  ev = WMetalBufferObj.at(ep)$handle ## i64
  st = __mg_init_objc()
  ok = ffi_call_i32_4(raw_load_u64(st, 16) ## i64, ev, __mg_sel(wvalue_bits("waitUntilSignaledValue:timeoutMS:")), __mg_int(value_v), __mg_int(timeout_ms_v))
  ok != 0 ? 2 : 1

fn w_metal_program_run(queue_v, prog_v, barriers_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal_program_run")
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.program_run: bad queue"))
  qv = WMetalQueueObj.at(qp)
  if qv$batch_cmd == 0
    __mg_raise_msg(wvalue_bits("Metal.program_run: no batch open"))
  if __rt_is_array?(prog_v) == 0
    __mg_raise_msg(wvalue_bits("Metal.program_run: program must be Array"))
  barriers = __mg_int(barriers_v)
  enc = qv$batch_encoder ## i64
  dev = __mg_msg0(qv$handle ## i64, wvalue_bits("device"))
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  sel_dt = __mg_sel(wvalue_bits("dispatchThreads:threadsPerThreadgroup:"))
  sel_dg = __mg_sel(wvalue_bits("dispatchThreadgroups:threadsPerThreadgroup:"))
  n_steps = WArrayMetaView.at(__wv_arr_ptr(prog_v))$size ## i64
  si = 0 ## i64
  while si < n_steps
    step_v = w_array_get(prog_v, __wv_box_int(si))
    if __rt_is_array?(step_v) == 0 || (WArrayMetaView.at(__wv_arr_ptr(step_v))$size ## i64) < 5
      __mg_raise_msg(wvalue_bits("Metal.program_run: step must be 5-element Array"))
    kind = __mg_int(w_array_get(step_v, __wv_box_int(0)))
    args_v = w_array_get(step_v, __wv_box_int(2))
    if __rt_is_array?(args_v) == 0
      __mg_raise_msg(wvalue_bits("Metal.program_run: step args must be Array"))
    n_args = WArrayMetaView.at(__wv_arr_ptr(args_v))$size ## i64
    if kind == 1
      if barriers != 0 && n_args > 0
        res_arr = raw_malloc(n_args << 3)
        bi = 0 ## i64
        while bi < n_args
          bp = __mtl_buf_obj(w_array_get(args_v, __wv_box_int(bi)), wvalue_bits("Metal.program_run: bad barrier buffer"))
          raw_store_u64(res_arr, bi << 3, WMetalBufferObj.at(bp)$handle)
          bi += 1
        __mg_msg2(enc, wvalue_bits("memoryBarrierWithResources:count:"), res_arr, n_args)
        raw_free(res_arr)
    else
      ps = __mtl_pso_arg(w_array_get(step_v, __wv_box_int(1)), wvalue_bits("Metal.program_run: bad pipeline"))
      if (qv$batch_pipeline ## i64) != ps
        __mg_msg1(enc, wvalue_bits("setComputePipelineState:"), ps)
        qv$batch_pipeline = ps ## u64
      ai = 0 ## i64
      while ai < n_args
        __mtl_bind_arg(enc, ai, w_array_get(args_v, __wv_box_int(ai)), dev, wvalue_bits("Metal.program_run: bad arg"))
        ai += 1
      if kind == 0
        ng = __mg_int(w_array_get(step_v, __wv_box_int(3)))
        tg = __mg_int(w_array_get(step_v, __wv_box_int(4)))
        ffi_msg_2_mtlsize(msg_fp, enc, sel_dt, ng * tg, 1, 1, tg, 1, 1)
      elsif kind == 2
        thr = __mg_int(w_array_get(step_v, __wv_box_int(3)))
        tgw = __mg_msg0(ps, wvalue_bits("maxTotalThreadsPerThreadgroup"))
        if tgw > thr
          tgw = thr
        if tgw <= 0
          tgw = 1
        ffi_msg_2_mtlsize(msg_fp, enc, sel_dt, thr, 1, 1, tgw, 1, 1)
      elsif kind == 3
        dims_v = w_array_get(step_v, __wv_box_int(3))
        if __rt_is_array?(dims_v) == 0 || (WArrayMetaView.at(__wv_arr_ptr(dims_v))$size ## i64) < 6
          __mg_raise_msg(wvalue_bits("Metal.program_run: 3d dims invalid"))
        d0 = __mg_int(w_array_get(dims_v, __wv_box_int(0)))
        d1 = __mg_int(w_array_get(dims_v, __wv_box_int(1)))
        d2 = __mg_int(w_array_get(dims_v, __wv_box_int(2)))
        d3 = __mg_int(w_array_get(dims_v, __wv_box_int(3)))
        d4 = __mg_int(w_array_get(dims_v, __wv_box_int(4)))
        d5 = __mg_int(w_array_get(dims_v, __wv_box_int(5)))
        ffi_msg_2_mtlsize(msg_fp, enc, sel_dg, d0, d1, d2, d3, d4, d5)
      else
        __mg_raise_msg(wvalue_bits("Metal.program_run: unknown step kind"))
    si += 1
  0

fn __mtl_icb_track(icb_ptr, mb) (i64, i64) i64
  iv = WMetalICBObj.at(icb_ptr)
  n = iv$n_res ## i64
  res = iv$resources ## i64
  i = 0 ## i64
  while i < n
    if (raw_load_u64(res, i << 3) ## i64) == mb
      return 0
    i += 1
  cap = iv$cap_res ## i64
  if n == cap
    ncap = cap > 0 ? (cap << 1) : 64
    res = raw_realloc(res, ncap << 3)
    iv$resources = res ## u64
    iv$cap_res = ncap ## i32
  __mg_msg0(mb, wvalue_bits("retain"))
  raw_store_u64(res, n << 3, mb ## u64)
  iv$n_res = (n + 1) ## i32
  0

fn w_metal_icb_new(device_v, max_v) (i64, i64) i64
  Tungsten.export!("w_metal_icb_new")
  dev = __mtl_dev_arg(device_v, wvalue_bits("Metal.icb_new: bad device"))
  mx = __mg_int(max_v)
  if mx <= 0 || mx > 16384
    __mg_raise_msg(wvalue_bits("Metal.icb_new: max must be 1..16384"))
  desc = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("MTLIndirectCommandBufferDescriptor")), wvalue_bits("alloc")), wvalue_bits("init"))
  # MTLIndirectCommandTypeConcurrentDispatch = 0x20
  __mg_msg1(desc, wvalue_bits("setCommandTypes:"), 0x20)
  __mg_msg1(desc, wvalue_bits("setInheritPipelineState:"), 0)
  __mg_msg1(desc, wvalue_bits("setInheritBuffers:"), 0)
  __mg_msg1(desc, wvalue_bits("setMaxKernelBufferBindCount:"), 25)
  icb = __mg_msg3(dev, wvalue_bits("newIndirectCommandBufferWithDescriptor:maxCommandCount:options:"), desc, mx, 0)
  __mg_msg0(desc, wvalue_bits("release"))
  if icb == 0
    __mg_raise_msg(wvalue_bits("Metal.icb_new: creation failed"))
  obj = __mg_alloc_typed(48, 27)
  iv = WMetalICBObj.at(obj)
  iv$icb = icb ## u64
  iv$max_cmds = mx ## i32
  obj

fn __mtl_icb_bind_all(icb_ptr, cmd, bufs_v, dev) (i64, i64, i64, i64) i64
  nb = WArrayMetaView.at(__wv_arr_ptr(bufs_v))$size ## i64
  sc = stack_alloc(24)
  i = 0 ## i64
  while i < nb
    bv_wv = w_array_get(bufs_v, __wv_box_int(i))
    mb = 0 ## i64
    off = 0 ## i64
    bp = __mg_unbox_typed(bv_wv, 15)
    if bp != 0
      bv = WMetalBufferObj.at(bp)
      mb = bv$handle ## i64
      off = bv$offset
    elsif __wv_is_int?(bv_wv) || __wv_is_double?(bv_wv)
      mb = __mg_msg2(dev, wvalue_bits("newBufferWithLength:options:"), 4, 0)
      cptr = __mg_msg0(mb, wvalue_bits("contents"))
      if __wv_is_int?(bv_wv)
        raw_store_u32(cptr, 0, (__wv_as_int(bv_wv) & 0xFFFF_FFFF) ## u32)
      else
        raw_store_f32(cptr, 0, __wv_unbox_f64(bv_wv) ## f32)
    elsif __mtl_arr_info(bv_wv, sc, sc + 8) != 0
      mb = __mtl_wrap_raw_addr(dev, raw_load_u64(sc, 0) ## i64, raw_load_u64(sc, 8) ## i64, sc + 16)
      off = raw_load_u64(sc, 16) ## i64
    if mb == 0
      __mg_raise_msg(wvalue_bits("Metal.icb_add: unbindable argument"))
    __mg_msg3(cmd, wvalue_bits("setKernelBuffer:offset:atIndex:"), mb, off, i)
    __mtl_icb_track(icb_ptr, mb)
    i += 1
  0

fn w_metal_icb_add(icb_v, pipeline_v, bufs_v, n_groups_v, threads_per_group_v) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_metal_icb_add")
  ip = __mg_unbox_typed(icb_v, 27)
  ps = __mtl_pso_arg(pipeline_v, wvalue_bits("Metal.icb_add: bad pipeline"))
  if ip == 0 || __rt_is_array?(bufs_v) == 0
    __mg_raise_msg(wvalue_bits("Metal.icb_add: bad icb or bufs"))
  iv = WMetalICBObj.at(ip)
  if iv$count >= iv$max_cmds
    __mg_raise_msg(wvalue_bits("Metal.icb_add: command buffer full"))
  ng = __mg_int(n_groups_v)
  tpg = __mg_int(threads_per_group_v)
  if ng <= 0 || tpg <= 0
    __mg_raise_msg(wvalue_bits("Metal.icb_add: dims must be positive"))
  idx = iv$count ## i64
  cmd = __mg_msg1(iv$icb ## i64, wvalue_bits("indirectComputeCommandAtIndex:"), idx)
  __mg_msg1(cmd, wvalue_bits("setComputePipelineState:"), ps)
  __mtl_icb_bind_all(ip, cmd, bufs_v, __mg_msg0(ps, wvalue_bits("device")))
  st = __mg_init_objc()
  ffi_msg_2_mtlsize(raw_load_u64(st, 16) ## i64, cmd, __mg_sel(wvalue_bits("concurrentDispatchThreadgroups:threadsPerThreadgroup:")), ng, 1, 1, tpg, 1, 1)
  iv$count = (idx + 1) ## i32
  __wv_box_int(idx)

fn w_metal_icb_add_3d(icb_v, pipeline_v, bufs_v, gx_v, gy_v, gz_v, tx_v, ty_v, tz_v) (i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_metal_icb_add_3d")
  ip = __mg_unbox_typed(icb_v, 27)
  ps = __mtl_pso_arg(pipeline_v, wvalue_bits("Metal.icb_add_3d: bad pipeline"))
  if ip == 0 || __rt_is_array?(bufs_v) == 0
    __mg_raise_msg(wvalue_bits("Metal.icb_add_3d: bad icb or bufs"))
  iv = WMetalICBObj.at(ip)
  if iv$count >= iv$max_cmds
    __mg_raise_msg(wvalue_bits("Metal.icb_add_3d: command buffer full"))
  idx = iv$count ## i64
  cmd = __mg_msg1(iv$icb ## i64, wvalue_bits("indirectComputeCommandAtIndex:"), idx)
  __mg_msg1(cmd, wvalue_bits("setComputePipelineState:"), ps)
  __mtl_icb_bind_all(ip, cmd, bufs_v, __mg_msg0(ps, wvalue_bits("device")))
  st = __mg_init_objc()
  ffi_msg_2_mtlsize(raw_load_u64(st, 16) ## i64, cmd, __mg_sel(wvalue_bits("concurrentDispatchThreadgroups:threadsPerThreadgroup:")), __mg_int(gx_v), __mg_int(gy_v), __mg_int(gz_v), __mg_int(tx_v), __mg_int(ty_v), __mg_int(tz_v))
  iv$count = (idx + 1) ## i32
  __wv_box_int(idx)

fn w_metal_icb_execute(queue_v, icb_v) (i64, i64) i64
  Tungsten.export!("w_metal_icb_execute")
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.icb_execute: bad queue"))
  ip = __mg_unbox_typed(icb_v, 27)
  if ip == 0
    __mg_raise_msg(wvalue_bits("Metal.icb_execute: bad icb"))
  qv = WMetalQueueObj.at(qp)
  if qv$batch_encoder == 0
    __mg_raise_msg(wvalue_bits("Metal.icb_execute: open a batch first"))
  iv = WMetalICBObj.at(ip)
  cnt = iv$count ## i64
  if cnt <= 0
    return 0
  enc = qv$batch_encoder ## i64
  if iv$n_res > 0
    __mg_msg3(enc, wvalue_bits("useResources:count:usage:"), iv$resources ## i64, iv$n_res ## i64, 3)
  __mg_msg3(enc, wvalue_bits("executeCommandsInBuffer:withRange:"), iv$icb ## i64, 0, cnt)
  qv$batch_pipeline = 0
  0

fn w_metal_icb_execute_segments(queue_v, icb_v, segs_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal_icb_execute_segments")
  qp = __mtl_queue_obj(queue_v, wvalue_bits("Metal.icb_execute_segments: bad queue"))
  ip = __mg_unbox_typed(icb_v, 27)
  if ip == 0 || __rt_is_array?(segs_v) == 0
    __mg_raise_msg(wvalue_bits("Metal.icb_execute_segments: bad args"))
  qv = WMetalQueueObj.at(qp)
  if qv$batch_encoder == 0
    __mg_raise_msg(wvalue_bits("Metal.icb_execute_segments: open a batch first"))
  iv = WMetalICBObj.at(ip)
  enc = qv$batch_encoder ## i64
  if iv$n_res > 0
    __mg_msg3(enc, wvalue_bits("useResources:count:usage:"), iv$resources ## i64, iv$n_res ## i64, 3)
  ns = WArrayMetaView.at(__wv_arr_ptr(segs_v))$size ## i64
  start = 0 ## i64
  i = 0 ## i64
  while i < ns
    len = __mg_int(w_array_get(segs_v, __wv_box_int(i)))
    if len > 0
      __mg_msg3(enc, wvalue_bits("executeCommandsInBuffer:withRange:"), iv$icb ## i64, start, len)
      __mg_msg1(enc, wvalue_bits("memoryBarrierWithScope:"), 1)
      start += len
    i += 1
  qv$batch_pipeline = 0
  0

# ---- Metal 4 (macOS 26+, dynamic ObjC class lookup) ----

fn __mtl4_require(who_wv) (i64) i64
  if __mg_is_macos() == 0
    __mg_raise_msg(who_wv)
  __mg_metal_fw()
  if __mg_cls(wvalue_bits("MTL4CompilerDescriptor")) == 0
    __mg_raise_msg(w_str_concat(who_wv, wvalue_bits(": requires macOS 26+ (Metal 4)")))
  0

fn __mtl4_set_req_tptg(pd, tx, ty, tz) (i64, i64, i64, i64) i64
  st = __mg_init_objc()
  fp = raw_load_u64(st, 16) ## i64
  sel = __mg_sel(wvalue_bits("setRequiredThreadsPerThreadgroup:"))
  sz = stack_alloc(24)
  raw_store_u64(sz, 0, tx ## u64)
  raw_store_u64(sz, 8, ty ## u64)
  raw_store_u64(sz, 16, tz ## u64)
  ffi_call_3(fp, pd, sel, sz)

fn w_metal4_compiler_new(device_v) (i64) i64
  Tungsten.export!("w_metal4_compiler_new")
  __mtl4_require(wvalue_bits("metal4_compiler_new"))
  dev = __mtl_dev_arg(device_v, wvalue_bits("metal4_compiler_new: bad device"))
  pool = __mg_pool_push()
  desc = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("MTL4CompilerDescriptor")), wvalue_bits("alloc")), wvalue_bits("init"))
  err_slot = stack_alloc(8)
  raw_store_u64(err_slot, 0, 0)
  comp = __mg_msg2(dev, wvalue_bits("newCompilerWithDescriptor:error:"), desc, err_slot)
  __mg_msg0(desc, wvalue_bits("release"))
  __mg_pool_pop(pool)
  if comp == 0
    __mg_raise_msg(wvalue_bits("metal4_compiler_new: failed"))
  obj = __mg_alloc_typed(16, 24)
  WMetalHandleObj.at(obj)$handle = comp ## u64
  obj

fn w_metal4_pipeline_for(compiler_v, library_v, name_v, threads_x_v, threads_y_v, threads_z_v) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_metal4_pipeline_for")
  __mtl4_require(wvalue_bits("metal4_pipeline_for"))
  cp = __mg_unbox_typed(compiler_v, 24)
  lib = __mtl_lib_arg(library_v, wvalue_bits("metal4_pipeline_for: bad library"))
  if cp == 0 || __rt_is_string?(name_v) == 0
    __mg_raise_msg(wvalue_bits("metal4_pipeline_for: bad args"))
  tx = __mg_int(threads_x_v)
  ty = __mg_int(threads_y_v)
  tz = __mg_int(threads_z_v)
  if tx <= 0 || ty <= 0 || tz <= 0
    __mg_raise_msg(wvalue_bits("metal4_pipeline_for: dims must be positive"))
  pool = __mg_pool_push()
  comp = WMetalHandleObj.at(cp)$handle ## i64
  fnd = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("MTL4LibraryFunctionDescriptor")), wvalue_bits("alloc")), wvalue_bits("init"))
  __mg_msg1(fnd, wvalue_bits("setLibrary:"), lib)
  __mg_msg1(fnd, wvalue_bits("setName:"), __mg_nsstr_wv(name_v))
  pd = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("MTL4ComputePipelineDescriptor")), wvalue_bits("alloc")), wvalue_bits("init"))
  __mg_msg1(pd, wvalue_bits("setComputeFunctionDescriptor:"), fnd)
  __mtl4_set_req_tptg(pd, tx, ty, tz)
  err_slot = stack_alloc(8)
  raw_store_u64(err_slot, 0, 0)
  ps = __mg_msg3(comp, wvalue_bits("newComputePipelineStateWithDescriptor:compilerTaskOptions:error:"), pd, 0, err_slot)
  __mg_msg0(pd, wvalue_bits("release"))
  __mg_msg0(fnd, wvalue_bits("release"))
  __mg_pool_pop(pool)
  if ps == 0
    __mg_raise_msg(wvalue_bits("metal4_pipeline_for: creation failed"))
  obj = __mg_alloc_typed(16, 14)
  WMetalHandleObj.at(obj)$handle = ps ## u64
  obj

fn w_metal_tensor_2d(buffer_v, dtype_v, dim_rows_v, dim_cols_v, stride_rows_v, byte_offset_v) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_metal_tensor_2d")
  __mtl4_require(wvalue_bits("metal_tensor_2d"))
  bp = __mtl_buf_obj(buffer_v, wvalue_bits("metal_tensor_2d: bad buffer"))
  bv = WMetalBufferObj.at(bp)
  rows = __mg_int(dim_rows_v)
  cols = __mg_int(dim_cols_v)
  sr = __mg_int(stride_rows_v)
  boff = __mg_int(byte_offset_v)
  dims = stack_alloc(32)
  raw_store_u64(dims, 0, cols ## u64)
  raw_store_u64(dims, 8, rows ## u64)
  raw_store_u64(dims, 16, 1)
  raw_store_u64(dims, 24, (sr > 0 ? sr : cols) ## u64)
  pool = __mg_pool_push()
  ext_cls = __mg_cls(wvalue_bits("MTLTensorExtents"))
  e_dims = __mg_msg2(__mg_msg0(ext_cls, wvalue_bits("alloc")), wvalue_bits("initWithRank:values:"), 2, dims)
  e_strs = __mg_msg2(__mg_msg0(ext_cls, wvalue_bits("alloc")), wvalue_bits("initWithRank:values:"), 2, dims + 16)
  desc = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("MTLTensorDescriptor")), wvalue_bits("alloc")), wvalue_bits("init"))
  __mg_msg1(desc, wvalue_bits("setDimensions:"), e_dims)
  __mg_msg1(desc, wvalue_bits("setStrides:"), e_strs)
  __mg_msg1(desc, wvalue_bits("setDataType:"), __mg_int(dtype_v))
  __mg_msg1(desc, wvalue_bits("setUsage:"), 1)
  err_slot = stack_alloc(8)
  raw_store_u64(err_slot, 0, 0)
  tensor = __mg_msg3(bv$handle ## i64, wvalue_bits("newTensorWithDescriptor:offset:error:"), desc, bv$offset + boff, err_slot)
  __mg_msg0(desc, wvalue_bits("release"))
  __mg_msg0(e_strs, wvalue_bits("release"))
  __mg_msg0(e_dims, wvalue_bits("release"))
  __mg_pool_pop(pool)
  if tensor == 0
    __mg_raise_msg(wvalue_bits("metal_tensor_2d: creation failed"))
  obj = __mg_alloc_typed(16, 20)
  WMetalHandleObj.at(obj)$handle = tensor ## u64
  obj

fn w_metal_tensor_nd(buffer_v, dtype_v, shape_v, strides_v, byte_offset_v) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_metal_tensor_nd")
  __mtl4_require(wvalue_bits("metal_tensor_nd"))
  bp = __mtl_buf_obj(buffer_v, wvalue_bits("metal_tensor_nd: bad buffer"))
  if __rt_is_array?(shape_v) == 0
    __mg_raise_msg(wvalue_bits("metal_tensor_nd: shape must be Array"))
  rank = WArrayMetaView.at(__wv_arr_ptr(shape_v))$size ## i64
  if rank < 1 || rank > 16
    __mg_raise_msg(wvalue_bits("metal_tensor_nd: rank must be 1..16"))
  boff = __mg_int(byte_offset_v)
  if boff < 0
    __mg_raise_msg(wvalue_bits("metal_tensor_nd: negative byte_offset"))
  dims = stack_alloc(256)
  strs = dims + 128
  k = 0 ## i64
  while k < rank
    d = __mg_int(w_array_get(shape_v, __wv_box_int(rank - 1 - k)))
    if d <= 0
      __mg_raise_msg(wvalue_bits("metal_tensor_nd: dims must be positive"))
    raw_store_u64(dims, k << 3, d ## u64)
    k += 1
  has_st = 0 ## i64
  if __rt_is_array?(strides_v) != 0
    stn = WArrayMetaView.at(__wv_arr_ptr(strides_v))$size ## i64
    if stn != 0 && stn != rank
      __mg_raise_msg(wvalue_bits("metal_tensor_nd: strides rank != shape rank"))
    has_st = stn > 0 ? 1 : 0
  if has_st != 0
    k = 0 ## i64
    while k < rank
      raw_store_u64(strs, k << 3, __mg_int(w_array_get(strides_v, __wv_box_int(rank - 1 - k))) ## u64)
      k += 1
  else
    raw_store_u64(strs, 0, 1)
    k = 1 ## i64
    while k < rank
      prev = (raw_load_u64(strs, (k - 1) << 3) ## i64) * (raw_load_u64(dims, (k - 1) << 3) ## i64)
      raw_store_u64(strs, k << 3, prev ## u64)
      k += 1
  bv = WMetalBufferObj.at(bp)
  pool = __mg_pool_push()
  ext_cls = __mg_cls(wvalue_bits("MTLTensorExtents"))
  e_dims = __mg_msg2(__mg_msg0(ext_cls, wvalue_bits("alloc")), wvalue_bits("initWithRank:values:"), rank, dims)
  e_strs = __mg_msg2(__mg_msg0(ext_cls, wvalue_bits("alloc")), wvalue_bits("initWithRank:values:"), rank, strs)
  desc = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("MTLTensorDescriptor")), wvalue_bits("alloc")), wvalue_bits("init"))
  __mg_msg1(desc, wvalue_bits("setDimensions:"), e_dims)
  __mg_msg1(desc, wvalue_bits("setStrides:"), e_strs)
  __mg_msg1(desc, wvalue_bits("setDataType:"), __mg_int(dtype_v))
  __mg_msg1(desc, wvalue_bits("setUsage:"), 1)
  err_slot = stack_alloc(8)
  raw_store_u64(err_slot, 0, 0)
  tensor = __mg_msg3(bv$handle ## i64, wvalue_bits("newTensorWithDescriptor:offset:error:"), desc, bv$offset + boff, err_slot)
  __mg_msg0(desc, wvalue_bits("release"))
  __mg_msg0(e_strs, wvalue_bits("release"))
  __mg_msg0(e_dims, wvalue_bits("release"))
  __mg_pool_pop(pool)
  if tensor == 0
    __mg_raise_msg(wvalue_bits("metal_tensor_nd: creation failed"))
  obj = __mg_alloc_typed(16, 20)
  WMetalHandleObj.at(obj)$handle = tensor ## u64
  obj

fn w_metal4_queue_new(device_v) (i64) i64
  Tungsten.export!("w_metal4_queue_new")
  __mtl4_require(wvalue_bits("metal4_queue_new"))
  dev = __mtl_dev_arg(device_v, wvalue_bits("metal4_queue_new: bad device"))
  q = __mg_msg0(dev, wvalue_bits("newMTL4CommandQueue"))
  if q == 0
    __mg_raise_msg(wvalue_bits("metal4_queue_new: creation failed"))
  obj = __mg_alloc_typed(32, 21)
  WMetal4QueueObj.at(obj)$handle = q ## u64
  obj

fn w_metal4_allocator_new(device_v) (i64) i64
  Tungsten.export!("w_metal4_allocator_new")
  __mtl4_require(wvalue_bits("metal4_allocator_new"))
  dev = __mtl_dev_arg(device_v, wvalue_bits("metal4_allocator_new: bad device"))
  a = __mg_msg0(dev, wvalue_bits("newCommandAllocator"))
  if a == 0
    __mg_raise_msg(wvalue_bits("metal4_allocator_new: creation failed"))
  obj = __mg_alloc_typed(16, 22)
  WMetalHandleObj.at(obj)$handle = a ## u64
  obj

fn w_metal4_allocator_reset(allocator_v) (i64) i64
  Tungsten.export!("w_metal4_allocator_reset")
  __mtl4_require(wvalue_bits("metal4_allocator_reset"))
  ap = __mg_unbox_typed(allocator_v, 22)
  if ap == 0
    __mg_raise_msg(wvalue_bits("metal4_allocator_reset: bad allocator"))
  __mg_msg0(WMetalHandleObj.at(ap)$handle ## i64, wvalue_bits("reset"))
  0

fn w_metal4_argtable_new(device_v, max_buffers_v) (i64, i64) i64
  Tungsten.export!("w_metal4_argtable_new")
  __mtl4_require(wvalue_bits("metal4_argtable_new"))
  dev = __mtl_dev_arg(device_v, wvalue_bits("metal4_argtable_new: bad device"))
  mb = __mg_int(max_buffers_v)
  if mb <= 0 || mb > 31
    __mg_raise_msg(wvalue_bits("metal4_argtable_new: max_buffers must be 1..31"))
  desc = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("MTL4ArgumentTableDescriptor")), wvalue_bits("alloc")), wvalue_bits("init"))
  __mg_msg1(desc, wvalue_bits("setMaxBufferBindCount:"), mb)
  __mg_msg1(desc, wvalue_bits("setInitializeBindings:"), 1)
  err_slot = stack_alloc(8)
  raw_store_u64(err_slot, 0, 0)
  tbl = __mg_msg2(dev, wvalue_bits("newArgumentTableWithDescriptor:error:"), desc, err_slot)
  __mg_msg0(desc, wvalue_bits("release"))
  if tbl == 0
    __mg_raise_msg(wvalue_bits("metal4_argtable_new: creation failed"))
  obj = __mg_alloc_typed(16, 23)
  av = WMetal4ArgTableObj.at(obj)
  av$max_buffers = mb ## i32
  av$handle = tbl ## u64
  obj

fn w_metal4_argtable_set_buffer(argtable_v, index_v, buffer_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal4_argtable_set_buffer")
  __mtl4_require(wvalue_bits("metal4_argtable_set_buffer"))
  tp = __mg_unbox_typed(argtable_v, 23)
  bp = __mtl_buf_obj(buffer_v, wvalue_bits("metal4_argtable_set_buffer: bad buffer"))
  if tp == 0
    __mg_raise_msg(wvalue_bits("metal4_argtable_set_buffer: bad argtable"))
  tv = WMetal4ArgTableObj.at(tp)
  idx = __mg_int(index_v)
  if idx < 0 || idx >= (tv$max_buffers ## i64)
    __mg_raise_msg(wvalue_bits("metal4_argtable_set_buffer: index out of range"))
  bv = WMetalBufferObj.at(bp)
  gaddr = __mg_msg0(bv$handle ## i64, wvalue_bits("gpuAddress")) + bv$offset
  __mg_msg2(tv$handle ## i64, wvalue_bits("setAddress:atIndex:"), gaddr, idx)
  0

fn w_metal4_argtable_set_buffer_offset(argtable_v, index_v, buffer_v, byte_offset_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_metal4_argtable_set_buffer_offset")
  __mtl4_require(wvalue_bits("metal4_argtable_set_buffer_offset"))
  tp = __mg_unbox_typed(argtable_v, 23)
  bp = __mtl_buf_obj(buffer_v, wvalue_bits("metal4_argtable_set_buffer_offset: bad buffer"))
  if tp == 0
    __mg_raise_msg(wvalue_bits("metal4_argtable_set_buffer_offset: bad argtable"))
  tv = WMetal4ArgTableObj.at(tp)
  idx = __mg_int(index_v)
  if idx < 0 || idx >= (tv$max_buffers ## i64)
    __mg_raise_msg(wvalue_bits("metal4_argtable_set_buffer_offset: index out of range"))
  bv = WMetalBufferObj.at(bp)
  gaddr = __mg_msg0(bv$handle ## i64, wvalue_bits("gpuAddress")) + bv$offset + __mg_int(byte_offset_v)
  __mg_msg2(tv$handle ## i64, wvalue_bits("setAddress:atIndex:"), gaddr, idx)
  0

fn w_metal4_argtable_set_tensor(argtable_v, index_v, tensor_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal4_argtable_set_tensor")
  __mtl4_require(wvalue_bits("metal4_argtable_set_tensor"))
  tp = __mg_unbox_typed(argtable_v, 23)
  xp = __mg_unbox_typed(tensor_v, 20)
  if tp == 0 || xp == 0
    __mg_raise_msg(wvalue_bits("metal4_argtable_set_tensor: bad args"))
  tv = WMetal4ArgTableObj.at(tp)
  idx = __mg_int(index_v)
  if idx < 0 || idx >= (tv$max_buffers ## i64)
    __mg_raise_msg(wvalue_bits("metal4_argtable_set_tensor: index out of range"))
  rid = __mg_msg0(WMetalHandleObj.at(xp)$handle ## i64, wvalue_bits("gpuResourceID"))
  __mg_msg2(tv$handle ## i64, wvalue_bits("setResource:atBufferIndex:"), rid, idx)
  0

fn __mtl4_res_buf(rv) (i64) i64
  bp = __mg_unbox_typed(rv, 15)
  if bp != 0
    return WMetalBufferObj.at(bp)$handle ## i64
  xp = __mg_unbox_typed(rv, 20)
  if xp != 0
    return __mg_msg0(WMetalHandleObj.at(xp)$handle ## i64, wvalue_bits("buffer"))
  __mg_raise_msg(wvalue_bits("metal4: resource is neither MTLBuffer nor MTLTensor"))
  0

fn __mtl4_budget_check(dev, bytes) (i64, i64) i64
  rec = __mg_msg0(dev, wvalue_bits("recommendedMaxWorkingSetSize"))
  if rec == 0
    rec = __mg_msg0(dev, wvalue_bits("maxBufferLength"))
  budget = rec - rec / 10
  env = getenv(__mg_cstr_wv(wvalue_bits("TUNGSTEN_METAL4_RESIDENCY_BUDGET_MB")))
  if env != 0 && raw_load_u8(env, 0) != 0
    # parse integer MB
    mb = 0 ## i64
    i = 0 ## i64
    while raw_load_u8(env, i) >= 48 && raw_load_u8(env, i) <= 57
      mb = mb * 10 + ((raw_load_u8(env, i) - 48) ## i64)
      i += 1
    if mb > 0
      budget = mb << 20
  if bytes > budget
    __mg_raise_msg(wvalue_bits("metal4: residency exceeds GPU working-set budget"))
  0

fn w_metal4_residency_attach(queue_v, resources_v) (i64, i64) i64
  Tungsten.export!("w_metal4_residency_attach")
  __mtl4_require(wvalue_bits("metal4_residency_attach"))
  qp = __mg_unbox_typed(queue_v, 21)
  if qp == 0 || __rt_is_array?(resources_v) == 0
    __mg_raise_msg(wvalue_bits("metal4_residency_attach: bad args"))
  qv = WMetal4QueueObj.at(qp)
  n = WArrayMetaView.at(__wv_arr_ptr(resources_v))$size ## i64
  dev = 0 ## i64
  i = 0 ## i64
  while i < n && dev == 0
    b = __mtl4_res_buf(w_array_get(resources_v, __wv_box_int(i)))
    if b != 0
      dev = __mg_msg0(b, wvalue_bits("device"))
    i += 1
  if dev == 0
    __mg_raise_msg(wvalue_bits("metal4_residency_attach: no buffer resource"))
  pool = __mg_pool_push()
  rset = qv$residency ## i64
  fresh = rset == 0 ? 1 : 0
  if fresh != 0
    rs_desc = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("MTLResidencySetDescriptor")), wvalue_bits("alloc")), wvalue_bits("init"))
    __mg_msg1(rs_desc, wvalue_bits("setInitialCapacity:"), n)
    err_slot = stack_alloc(8)
    raw_store_u64(err_slot, 0, 0)
    rset = __mg_msg2(dev, wvalue_bits("newResidencySetWithDescriptor:error:"), rs_desc, err_slot)
    __mg_msg0(rs_desc, wvalue_bits("release"))
    if rset == 0
      __mg_pool_pop(pool)
      __mg_raise_msg(wvalue_bits("metal4_residency_attach: newResidencySet failed"))
  pending = raw_malloc((n > 0 ? n : 1) << 3)
  npend = 0 ## i64
  pbytes = 0 ## i64
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  sel_cont = __mg_sel(wvalue_bits("containsAllocation:"))
  i = 0 ## i64
  while i < n
    b = __mtl4_res_buf(w_array_get(resources_v, __wv_box_int(i)))
    if b != 0
      dup = 0 ## i64
      j = 0 ## i64
      while j < npend
        if (raw_load_u64(pending, j << 3) ## i64) == b
          dup = 1
        j += 1
      if dup == 0 && (fresh != 0 || ffi_call_i32_3(msg_fp, rset, sel_cont, b) == 0)
        raw_store_u64(pending, npend << 3, b ## u64)
        npend += 1
        pbytes += __mg_msg0(b, wvalue_bits("allocatedSize"))
    i += 1
  cur_bytes = fresh != 0 ? 0 : __mg_msg0(rset, wvalue_bits("allocatedSize"))
  if cur_bytes + pbytes > 0
    __mtl4_budget_check(dev, cur_bytes + pbytes)
  i = 0 ## i64
  while i < npend
    __mg_msg1(rset, wvalue_bits("addAllocation:"), raw_load_u64(pending, i << 3) ## i64)
    i += 1
  raw_free(pending)
  __mg_msg0(rset, wvalue_bits("commit"))
  if fresh != 0
    __mg_msg1(qv$handle ## i64, wvalue_bits("addResidencySet:"), rset)
    qv$residency = rset ## u64
  __mg_pool_pop(pool)
  0

fn __mtl4_submit_sync(q_h, a_h, dev, cmdbuf, timeout_ms) (i64, i64, i64, i64, i64) i64
  ev = __mg_msg0(dev, wvalue_bits("newSharedEvent"))
  arr = stack_alloc(8)
  raw_store_u64(arr, 0, cmdbuf ## u64)
  __mg_msg2(q_h, wvalue_bits("commit:count:"), arr, 1)
  __mg_msg2(q_h, wvalue_bits("signalEvent:value:"), ev, 1)
  st = __mg_init_objc()
  ok = ffi_call_i32_4(raw_load_u64(st, 16) ## i64, ev, __mg_sel(wvalue_bits("waitUntilSignaledValue:timeoutMS:")), 1, timeout_ms)
  __mg_msg0(ev, wvalue_bits("release"))
  __mg_msg0(a_h, wvalue_bits("reset"))
  if ok == 0
    __mg_raise_msg(wvalue_bits("metal4: timeout waiting for completion"))
  0

fn w_metal4_dispatch_groups_3d(queue_v, allocator_v, pipeline_v, argtable_v, resources_v, tg_mem_bytes_v, n_tg_x_v, n_tg_y_v, n_tg_z_v, threads_x_v, threads_y_v, threads_z_v) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_metal4_dispatch_groups_3d")
  __mtl4_require(wvalue_bits("metal4_dispatch_groups_3d"))
  qp = __mg_unbox_typed(queue_v, 21)
  ap = __mg_unbox_typed(allocator_v, 22)
  ps = __mtl_pso_arg(pipeline_v, wvalue_bits("metal4_dispatch_groups_3d: bad pipeline"))
  tp = __mg_unbox_typed(argtable_v, 23)
  if qp == 0 || ap == 0 || tp == 0 || __rt_is_array?(resources_v) == 0
    __mg_raise_msg(wvalue_bits("metal4_dispatch_groups_3d: bad args"))
  pool = __mg_pool_push()
  qv = WMetal4QueueObj.at(qp)
  q_h = qv$handle ## i64
  a_h = WMetalHandleObj.at(ap)$handle ## i64
  t_h = WMetal4ArgTableObj.at(tp)$handle ## i64
  dev = __mg_msg0(ps, wvalue_bits("device"))
  nres = WArrayMetaView.at(__wv_arr_ptr(resources_v))$size ## i64
  rs_desc = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("MTLResidencySetDescriptor")), wvalue_bits("alloc")), wvalue_bits("init"))
  __mg_msg1(rs_desc, wvalue_bits("setInitialCapacity:"), nres)
  err_slot = stack_alloc(8)
  raw_store_u64(err_slot, 0, 0)
  rset = __mg_msg2(dev, wvalue_bits("newResidencySetWithDescriptor:error:"), rs_desc, err_slot)
  __mg_msg0(rs_desc, wvalue_bits("release"))
  i = 0 ## i64
  while i < nres
    b = __mtl4_res_buf(w_array_get(resources_v, __wv_box_int(i)))
    if b != 0
      __mg_msg1(rset, wvalue_bits("addAllocation:"), b)
    i += 1
  __mg_msg0(rset, wvalue_bits("commit"))
  pers = qv$residency != 0 ? __mg_msg0(qv$residency ## i64, wvalue_bits("allocatedSize")) : 0
  __mtl4_budget_check(dev, pers + __mg_msg0(rset, wvalue_bits("allocatedSize")))
  __mg_msg1(q_h, wvalue_bits("addResidencySet:"), rset)
  cmdbuf = __mg_msg0(dev, wvalue_bits("newCommandBuffer"))
  __mg_msg1(cmdbuf, wvalue_bits("beginCommandBufferWithAllocator:"), a_h)
  enc = __mg_msg0(cmdbuf, wvalue_bits("computeCommandEncoder"))
  __mg_msg1(enc, wvalue_bits("setComputePipelineState:"), ps)
  __mg_msg1(enc, wvalue_bits("setArgumentTable:"), t_h)
  tgm = __mg_int(tg_mem_bytes_v)
  if tgm > 0
    __mg_msg2(enc, wvalue_bits("setThreadgroupMemoryLength:atIndex:"), tgm, 0)
  st = __mg_init_objc()
  ffi_msg_2_mtlsize(raw_load_u64(st, 16) ## i64, enc, __mg_sel(wvalue_bits("dispatchThreadgroups:threadsPerThreadgroup:")), __mg_int(n_tg_x_v), __mg_int(n_tg_y_v), __mg_int(n_tg_z_v), __mg_int(threads_x_v), __mg_int(threads_y_v), __mg_int(threads_z_v))
  __mg_msg0(enc, wvalue_bits("endEncoding"))
  __mg_msg0(cmdbuf, wvalue_bits("endCommandBuffer"))
  __mtl4_submit_sync(q_h, a_h, dev, cmdbuf, 30000)
  __mg_msg1(q_h, wvalue_bits("removeResidencySet:"), rset)
  __mg_msg0(rset, wvalue_bits("release"))
  __mg_msg0(cmdbuf, wvalue_bits("release"))
  __mg_pool_pop(pool)
  0

fn __mtl4_encode_batch_items(a_h, items_v, out_dev) (i64, i64, i64) i64
  n = WArrayMetaView.at(__wv_arr_ptr(items_v))$size ## i64
  if n == 0
    return 0
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  sel_dg = __mg_sel(wvalue_bits("dispatchThreadgroups:threadsPerThreadgroup:"))
  dev = 0 ## i64
  cmdbuf = 0 ## i64
  enc = 0 ## i64
  si = 0 ## i64
  while si < n
    it_v = w_array_get(items_v, __wv_box_int(si))
    ps = __mtl_pso_arg(w_array_get(it_v, __wv_box_int(0)), wvalue_bits("metal4_batch: bad pipeline"))
    tp = __mg_unbox_typed(w_array_get(it_v, __wv_box_int(1)), 23)
    if tp == 0
      __mg_raise_msg(wvalue_bits("metal4_batch: bad argtable"))
    if dev == 0
      dev = __mg_msg0(ps, wvalue_bits("device"))
      raw_store_u64(out_dev, 0, dev ## u64)
      cmdbuf = __mg_msg0(dev, wvalue_bits("newCommandBuffer"))
      __mg_msg1(cmdbuf, wvalue_bits("beginCommandBufferWithAllocator:"), a_h)
      enc = __mg_msg0(cmdbuf, wvalue_bits("computeCommandEncoder"))
    __mg_msg1(enc, wvalue_bits("setComputePipelineState:"), ps)
    __mg_msg1(enc, wvalue_bits("setArgumentTable:"), WMetal4ArgTableObj.at(tp)$handle ## i64)
    tgm = __mg_int(w_array_get(it_v, __wv_box_int(2)))
    if tgm > 0
      __mg_msg2(enc, wvalue_bits("setThreadgroupMemoryLength:atIndex:"), tgm, 0)
    ffi_msg_2_mtlsize(msg_fp, enc, sel_dg, __mg_int(w_array_get(it_v, __wv_box_int(3))), __mg_int(w_array_get(it_v, __wv_box_int(4))), __mg_int(w_array_get(it_v, __wv_box_int(5))), __mg_int(w_array_get(it_v, __wv_box_int(6))), __mg_int(w_array_get(it_v, __wv_box_int(7))), __mg_int(w_array_get(it_v, __wv_box_int(8))))
    si += 1
  __mg_msg0(enc, wvalue_bits("endEncoding"))
  __mg_msg0(cmdbuf, wvalue_bits("endCommandBuffer"))
  cmdbuf

fn w_metal4_batch_run(queue_v, allocator_v, items_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal4_batch_run")
  __mtl4_require(wvalue_bits("metal4_batch_run"))
  qp = __mg_unbox_typed(queue_v, 21)
  ap = __mg_unbox_typed(allocator_v, 22)
  if qp == 0 || ap == 0 || __rt_is_array?(items_v) == 0
    __mg_raise_msg(wvalue_bits("metal4_batch_run: bad args"))
  pool = __mg_pool_push()
  sc = stack_alloc(8)
  a_h = WMetalHandleObj.at(ap)$handle ## i64
  cmdbuf = __mtl4_encode_batch_items(a_h, items_v, sc)
  if cmdbuf != 0
    __mtl4_submit_sync(WMetal4QueueObj.at(qp)$handle ## i64, a_h, raw_load_u64(sc, 0) ## i64, cmdbuf, 30000)
    __mg_msg0(cmdbuf, wvalue_bits("release"))
  __mg_pool_pop(pool)
  0

fn w_metal4_batch_run_chained(queue_v, allocator_v, items_v, event_v, wait_val_v, signal_val_v) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_metal4_batch_run_chained")
  __mtl4_require(wvalue_bits("metal4_batch_run_chained"))
  qp = __mg_unbox_typed(queue_v, 21)
  ap = __mg_unbox_typed(allocator_v, 22)
  ep = __mtl_buf_obj(event_v, wvalue_bits("metal4_batch_run_chained: bad event"))
  if qp == 0 || ap == 0 || __rt_is_array?(items_v) == 0
    __mg_raise_msg(wvalue_bits("metal4_batch_run_chained: bad args"))
  pool = __mg_pool_push()
  sc = stack_alloc(8)
  cmdbuf = __mtl4_encode_batch_items(WMetalHandleObj.at(ap)$handle ## i64, items_v, sc)
  if cmdbuf != 0
    q_h = WMetal4QueueObj.at(qp)$handle ## i64
    ev = WMetalBufferObj.at(ep)$handle ## i64
    __mg_msg2(q_h, wvalue_bits("waitForEvent:value:"), ev, __mg_int(wait_val_v))
    arr = stack_alloc(8)
    raw_store_u64(arr, 0, cmdbuf ## u64)
    __mg_msg2(q_h, wvalue_bits("commit:count:"), arr, 1)
    __mg_msg2(q_h, wvalue_bits("signalEvent:value:"), ev, __mg_int(signal_val_v))
    __mg_msg0(cmdbuf, wvalue_bits("release"))
  __mg_pool_pop(pool)
  0

fn w_metal4_program_exec(queue_v, allocator_v, items_v) (i64, i64, i64) i64
  Tungsten.export!("w_metal4_program_exec")
  __mtl4_require(wvalue_bits("metal4_program_exec"))
  qp = __mg_unbox_typed(queue_v, 21)
  ap = __mg_unbox_typed(allocator_v, 22)
  if qp == 0 || ap == 0 || __rt_is_array?(items_v) == 0
    __mg_raise_msg(wvalue_bits("metal4_program_exec: bad args"))
  n = WArrayMetaView.at(__wv_arr_ptr(items_v))$size ## i64
  if n == 0
    return 0
  pool = __mg_pool_push()
  q_h = WMetal4QueueObj.at(qp)$handle ## i64
  a_h = WMetalHandleObj.at(ap)$handle ## i64
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  sel_dt = __mg_sel(wvalue_bits("dispatchThreads:threadsPerThreadgroup:"))
  sel_dg = __mg_sel(wvalue_bits("dispatchThreadgroups:threadsPerThreadgroup:"))
  dev = 0 ## i64
  cmdbuf = 0 ## i64
  enc = 0 ## i64
  si = 0 ## i64
  while si < n
    it_v = w_array_get(items_v, __wv_box_int(si))
    kind = __mg_int(w_array_get(it_v, __wv_box_int(0)))
    if kind == 1
      if enc != 0
        # MTLStageDispatch = 2, MTL4VisibilityOptionDevice = 1
        __mg_msg3(enc, wvalue_bits("barrierAfterEncoderStages:beforeEncoderStages:visibilityOptions:"), 2, 2, 1)
    else
      ps = __mtl_pso_arg(w_array_get(it_v, __wv_box_int(1)), wvalue_bits("metal4_program_exec: bad pipeline"))
      tp = __mg_unbox_typed(w_array_get(it_v, __wv_box_int(2)), 23)
      if dev == 0
        dev = __mg_msg0(ps, wvalue_bits("device"))
        cmdbuf = __mg_msg0(dev, wvalue_bits("newCommandBuffer"))
        __mg_msg1(cmdbuf, wvalue_bits("beginCommandBufferWithAllocator:"), a_h)
        enc = __mg_msg0(cmdbuf, wvalue_bits("computeCommandEncoder"))
      __mg_msg1(enc, wvalue_bits("setComputePipelineState:"), ps)
      __mg_msg1(enc, wvalue_bits("setArgumentTable:"), WMetal4ArgTableObj.at(tp)$handle ## i64)
      tgm = __mg_int(w_array_get(it_v, __wv_box_int(6)))
      if tgm > 0
        __mg_msg2(enc, wvalue_bits("setThreadgroupMemoryLength:atIndex:"), tgm, 0)
      if kind == 0
        g = __mg_int(w_array_get(it_v, __wv_box_int(3)))
        tgs = __mg_int(w_array_get(it_v, __wv_box_int(4)))
        ffi_msg_2_mtlsize(msg_fp, enc, sel_dt, g * tgs, 1, 1, tgs, 1, 1)
      elsif kind == 2
        thr = __mg_int(w_array_get(it_v, __wv_box_int(3)))
        tgw = __mg_msg0(ps, wvalue_bits("maxTotalThreadsPerThreadgroup"))
        if tgw > thr
          tgw = thr
        if tgw <= 0
          tgw = 1
        ffi_msg_2_mtlsize(msg_fp, enc, sel_dt, thr, 1, 1, tgw, 1, 1)
      elsif kind == 3
        dv = w_array_get(it_v, __wv_box_int(5))
        ffi_msg_2_mtlsize(msg_fp, enc, sel_dg, __mg_int(w_array_get(dv, __wv_box_int(0))), __mg_int(w_array_get(dv, __wv_box_int(1))), __mg_int(w_array_get(dv, __wv_box_int(2))), __mg_int(w_array_get(dv, __wv_box_int(3))), __mg_int(w_array_get(dv, __wv_box_int(4))), __mg_int(w_array_get(dv, __wv_box_int(5))))
    si += 1
  if enc != 0
    __mg_msg0(enc, wvalue_bits("endEncoding"))
    __mg_msg0(cmdbuf, wvalue_bits("endCommandBuffer"))
    __mtl4_submit_sync(q_h, a_h, dev, cmdbuf, 60000)
    __mg_msg0(cmdbuf, wvalue_bits("release"))
  __mg_pool_pop(pool)
  0

# ---- Fused elementwise GPU auto-offload (`w_fused_gpu_run`) ----
# Per-site slot size = 512 bytes:
#   [0] pipeline, [8] failed, [16] scl_buf, [24] n_buf,
#   [32..88] copy bufs[7], [96..152] caps[7], [160..216] wraps[7],
#   [224..280] wrap_wv[7], [288..344] wrap_base[7], [352..408] wrap_len[7],
#   [416] seen_out_wv, [424] seen_out_base

fn __mtl_parse_env_int(name_wv, dflt) (i64, i64) i64
  e = getenv(__mg_cstr_wv(name_wv))
  if e == 0 || raw_load_u8(e, 0) == 0
    return dflt
  v = 0 ## i64
  i = 0 ## i64
  while raw_load_u8(e, i) >= 48 && raw_load_u8(e, i) <= 57
    v = v * 10 + ((raw_load_u8(e, i) - 48) ## i64)
    i += 1
  v

# Slicing can advance slots and shift can advance start. Use the same logical
# address for overlap checks, cached Metal bindings and copies in both directions.
fn __mtl_fused_f32_base(wv) (i64) i64
  Tungsten.alwaysinline!
  am = WArrayMetaView.at(__wv_arr_ptr(wv))
  (am$slots ## i64) + ((am$start ## i64) << 2)

fn w_fused_gpu_run(site_id, msl_v, blk_addr, n_arrs, n_scls, n) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_fused_gpu_run")
  if __mg_is_macos() == 0
    return 0
  st = __mg_init_objc()
  fmin = raw_load_i64(st, 248)
  if fmin < 0
    en = getenv(__mg_cstr_wv(wvalue_bits("TUNGSTEN_FUSED_GPU")))
    if en != 0 && raw_load_u8(en, 0) == 48
      fmin = 0x3FFF_FFFF_FFFF_FFFF
      raw_store_u64(st, 248, fmin ## u64)
    else
      fmin = __mtl_parse_env_int(wvalue_bits("TUNGSTEN_FUSED_GPU_MIN"), 2097152)
      fmax = __mtl_parse_env_int(wvalue_bits("TUNGSTEN_FUSED_GPU_MAX"), 33554432)
      raw_store_u64(st, 248, fmin ## u64)
      raw_store_u64(st, 256, fmax ## u64)
      raw_store_u64(st, 240, raw_calloc(1024, 512) ## u64)
  if n < fmin || site_id < 0 || site_id >= 1024 || n_arrs < 1 || n_arrs > 6 || n_scls > 16
    return 0
  sites = raw_load_u64(st, 240) ## i64
  s = sites + (site_id << 9)
  if raw_load_u64(s, 8) != 0
    return 0
  out_wv = raw_load_u64(blk_addr, 0) ## i64
  out_base = __mtl_fused_f32_base(out_wv)
  # An exact match is safe for an in-place CPU loop only if no other input
  # has a shifted overlap. A shifted write could destroy a later input.
  bytes = n << 2
  in_place = false
  stage_out = false
  ai = 0 ## i64
  while ai < n_arrs
    input = raw_load_u64(blk_addr, (ai + 1) << 3) ## i64
    base_in = __mtl_fused_f32_base(input)
    if base_in == out_base
      in_place = true
    elsif base_in < out_base + bytes && out_base < base_in + bytes
      stage_out = true
    ai += 1
  if in_place && !stage_out
    return 0
  pool = __mg_pool_push()
  dev = raw_load_u64(st, 264) ## i64
  if dev == 0
    dev = __mtl_default_dev_raw()
    if dev == 0
      raw_store_u64(st, 248, 0x3FFF_FFFF_FFFF_FFFF)
      __mg_pool_pop(pool)
      return 0
    raw_store_u64(st, 264, dev ## u64)
    raw_store_u64(st, 272, __mg_msg0(dev, wvalue_bits("newCommandQueue")) ## u64)
  q = raw_load_u64(st, 272) ## i64
  ps = raw_load_u64(s, 0) ## i64
  if ps == 0
    opts = __mtl_make_compile_opts(0)
    err_slot = stack_alloc(8)
    raw_store_u64(err_slot, 0, 0)
    lib = __mg_msg3(dev, wvalue_bits("newLibraryWithSource:options:error:"), __mg_nsstr_wv(msl_v), opts, err_slot)
    __mg_msg0(opts, wvalue_bits("release"))
    if lib == 0
      raw_store_u64(s, 8, 1)
      __mg_pool_pop(pool)
      return 0
    fn_obj = __mg_msg1(lib, wvalue_bits("newFunctionWithName:"), __mg_nsstr_wv(wvalue_bits("fuse")))
    if fn_obj == 0
      __mg_msg0(lib, wvalue_bits("release"))
      raw_store_u64(s, 8, 1)
      __mg_pool_pop(pool)
      return 0
    raw_store_u64(err_slot, 0, 0)
    ps = __mg_msg2(dev, wvalue_bits("newComputePipelineStateWithFunction:error:"), fn_obj, err_slot)
    __mg_msg0(fn_obj, wvalue_bits("release"))
    __mg_msg0(lib, wvalue_bits("release"))
    if ps == 0
      raw_store_u64(s, 8, 1)
      __mg_pool_pop(pool)
      return 0
    raw_store_u64(s, 0, ps ## u64)
    raw_store_u64(s, 16, __mg_msg2(dev, wvalue_bits("newBufferWithLength:options:"), 64, 0) ## u64)
    raw_store_u64(s, 24, __mg_msg2(dev, wvalue_bits("newBufferWithLength:options:"), 4, 0) ## u64)
  out_stable = ((raw_load_u64(s, 416) ## i64) == out_wv && (raw_load_u64(s, 424) ## i64) == out_base) ? 1 : 0
  raw_store_u64(s, 416, out_wv ## u64)
  raw_store_u64(s, 424, out_base ## u64)
  if (out_stable != 0 && !stage_out) || n > (raw_load_u64(st, 256) ## i64)
    __mg_pool_pop(pool)
    return 0
  psz = raw_load_u64(st, 232) ## i64
  arg_bufs = stack_alloc(64)
  copied_out = 0 ## i64
  k = 0 ## i64
  while k <= n_arrs
    wv = raw_load_u64(blk_addr, (k == n_arrs ? 0 : (1 + k)) << 3) ## i64
    base = __mtl_fused_f32_base(wv)
    off8 = k << 3
    wbuf = raw_load_u64(s + 160, off8) ## i64
    can_wrap = k < n_arrs || !stage_out
    if can_wrap && wbuf != 0 && (raw_load_u64(s + 224, off8) ## i64) == wv && (raw_load_u64(s + 288, off8) ## i64) == base && (raw_load_u64(s + 352, off8) ## i64) == bytes
      raw_store_u64(arg_bufs, off8, wbuf ## u64)
    else
      wrap = 0 ## i64
      if can_wrap && (base & (psz - 1)) == 0 && (bytes & (psz - 1)) == 0
        wrap = __mg_msg4(dev, wvalue_bits("newBufferWithBytesNoCopy:length:options:deallocator:"), base, bytes, 0, 0)
      if wrap != 0
        if wbuf != 0
          __mg_msg0(wbuf, wvalue_bits("release"))
        raw_store_u64(s + 160, off8, wrap ## u64)
        raw_store_u64(s + 224, off8, wv ## u64)
        raw_store_u64(s + 288, off8, base ## u64)
        raw_store_u64(s + 352, off8, bytes ## u64)
        raw_store_u64(arg_bufs, off8, wrap ## u64)
      else
        cbuf = raw_load_u64(s + 32, off8) ## i64
        if (raw_load_i64(s + 96, off8)) < bytes
          if cbuf != 0
            __mg_msg0(cbuf, wvalue_bits("release"))
          cbuf = __mg_msg2(dev, wvalue_bits("newBufferWithLength:options:"), bytes, 0)
          if cbuf == 0
            raw_store_u64(s + 96, off8, 0)
            __mg_pool_pop(pool)
            return 0
          raw_store_u64(s + 32, off8, cbuf ## u64)
          raw_store_u64(s + 96, off8, bytes ## u64)
        raw_store_u64(arg_bufs, off8, cbuf ## u64)
        if k < n_arrs
          raw_memcpy(__mg_msg0(cbuf, wvalue_bits("contents")), base, bytes)
        else
          copied_out = 1
    k += 1
  scl_buf = raw_load_u64(s, 16) ## i64
  scl_ptr = __mg_msg0(scl_buf, wvalue_bits("contents"))
  j = 0 ## i64
  while j < n_scls
    d = raw_bits_to_f64(raw_load_u64(blk_addr, (1 + n_arrs + j) << 3))
    raw_store_f32(scl_ptr, j << 2, d ## f32)
    j += 1
  n_buf = raw_load_u64(s, 24) ## i64
  raw_store_u32(__mg_msg0(n_buf, wvalue_bits("contents")), 0, (n & 0xFFFF_FFFF) ## u32)
  cmd = __mg_msg0(q, wvalue_bits("commandBuffer"))
  enc = __mg_msg0(cmd, wvalue_bits("computeCommandEncoder"))
  __mg_msg1(enc, wvalue_bits("setComputePipelineState:"), ps)
  k = 0 ## i64
  while k <= n_arrs
    __mg_msg3(enc, wvalue_bits("setBuffer:offset:atIndex:"), raw_load_u64(arg_bufs, k << 3) ## i64, 0, k)
    k += 1
  __mg_msg3(enc, wvalue_bits("setBuffer:offset:atIndex:"), scl_buf, 0, n_arrs + 1)
  __mg_msg3(enc, wvalue_bits("setBuffer:offset:atIndex:"), n_buf, 0, n_arrs + 2)
  tpg = __mg_msg0(ps, wvalue_bits("maxTotalThreadsPerThreadgroup"))
  if tpg > 256
    tpg = 256
  ffi_msg_2_mtlsize(raw_load_u64(st, 16) ## i64, enc, __mg_sel(wvalue_bits("dispatchThreads:threadsPerThreadgroup:")), n, 1, 1, tpg, 1, 1)
  __mg_msg0(enc, wvalue_bits("endEncoding"))
  __mg_msg0(cmd, wvalue_bits("commit"))
  __mg_msg0(cmd, wvalue_bits("waitUntilCompleted"))
  if __mg_msg0(cmd, wvalue_bits("status")) == 5
    __mg_pool_pop(pool)
    return 0
  if copied_out != 0
    raw_memcpy(out_base, __mg_msg0(raw_load_u64(arg_bufs, n_arrs << 3) ## i64, wvalue_bits("contents")), bytes)
  __mg_pool_pop(pool)
  1

# ==============================================================================
# Section 2: USB-HID Stream Deck + Producer Bridge (3 exports)
# ==============================================================================
# WHIDDevice layout (256 bytes, tag 26):
#   [0] u8 type=26, [4] atomic u32 device_count, [8] started, [12] open_ok
#   [16] thread, [24] manager, [32] runloop, [40] report_buf,
#   [48..112] mutex (64B), [112..160] cond (48B),
#   [160..164] prev_dial[4], [164..172] prev_lcd[8]

fn __hid_pack_event(kind, index, value) (i64, i64, i64) i64
  Tungsten.alwaysinline!
  (kind & 0xFF) | ((index & 0xFF) << 8) | ((value & 0xFFFF) << 16)

fn __hid_report_cb(ctx, res, sender, rtype, report_id, report, rlen) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_hid_report_cb", keep: true)
  if res != 0 || rlen < 5 || raw_load_u8(report, 0) != 1
    return 0
  cmd = raw_load_u8(report, 1) ## i64
  if cmd == 3
    if rlen < 9
      return 0
    sub = raw_load_u8(report, 4) ## i64
    if sub == 1
      i = 0 ## i64
      while i < 4
        d = raw_load_i8(report, 5 + i) ## i64
        if d != 0
          w_hid_ring_push(__hid_pack_event(0, i, d))
        i += 1
    elsif sub == 0
      i = 0 ## i64
      while i < 4
        s = raw_load_u8(report, 5 + i) != 0 ? 1 : 0
        if s != (raw_load_u8(ctx, 160 + i) ## i64)
          raw_store_u8(ctx, 160 + i, s ## u8)
          w_hid_ring_push(__hid_pack_event(1, i, s))
        i += 1
  elsif cmd == 0
    if rlen < 12
      return 0
    i = 0 ## i64
    while i < 8
      s = raw_load_u8(report, 4 + i) != 0 ? 1 : 0
      if s != (raw_load_u8(ctx, 164 + i) ## i64)
        raw_store_u8(ctx, 164 + i, s ## u8)
        w_hid_ring_push(__hid_pack_event(2, i, s))
      i += 1
  0

fn __hid_addr_report_cb() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_hid_report_cb to i64)
  IR

fn __hid_matched_cb(ctx, res, sender, dev) (i64, i64, i64, i64) i64
  Tungsten.export!("__w_hid_matched_cb", keep: true)
  cur = raw_atomic_load_u32(ctx + 4)
  raw_atomic_store_u32(ctx + 4, cur + 1)
  io = __mg_iokit_fw()
  fp = dlsym(io, __mg_cstr_wv(wvalue_bits("IOHIDDeviceRegisterInputReportCallback")))
  if fp != 0
    ffi_call_5(fp, dev, raw_load_u64(ctx, 40) ## i64, 512, __hid_addr_report_cb(), ctx)
  0

fn __hid_removed_cb(ctx, res, sender, dev) (i64, i64, i64, i64) i64
  Tungsten.export!("__w_hid_removed_cb", keep: true)
  cur = raw_atomic_load_u32(ctx + 4)
  if cur > 0
    raw_atomic_store_u32(ctx + 4, cur - 1)
  0

fn __hid_addr_matched_cb() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_hid_matched_cb to i64)
  IR

fn __hid_addr_removed_cb() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_hid_removed_cb to i64)
  IR

fn __hid_thread_main(d) (i64) i64
  Tungsten.export!("__w_hid_thread_main", keep: true)
  st = __mg_init_objc()
  cf = raw_load_u64(st, 112) ## i64
  io = __mg_iokit_fw()
  mgr_create = dlsym(io, __mg_cstr_wv(wvalue_bits("IOHIDManagerCreate")))
  mgr = mgr_create != 0 ? ffi_call_2(mgr_create, 0, 0) : 0
  if mgr == 0
    pthread_mutex_lock(d + 48)
    raw_store_u32(d, 12, 0)
    raw_store_u32(d, 8, 1)
    pthread_cond_signal(d + 112)
    pthread_mutex_unlock(d + 48)
    return 0
  match = __mg_msg0(__mg_cls(wvalue_bits("NSMutableDictionary")), wvalue_bits("dictionary"))
  __mg_msg2(match, wvalue_bits("setObject:forKey:"), __mg_msg1(__mg_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithInt:"), 0x0FD9), __mg_nsstr_wv(wvalue_bits("VendorID")))
  __mg_msg2(match, wvalue_bits("setObject:forKey:"), __mg_msg1(__mg_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithInt:"), 0x0084), __mg_nsstr_wv(wvalue_bits("ProductID")))
  ffi_call_2(dlsym(io, __mg_cstr_wv(wvalue_bits("IOHIDManagerSetDeviceMatching"))), mgr, match)
  ffi_call_3(dlsym(io, __mg_cstr_wv(wvalue_bits("IOHIDManagerRegisterDeviceMatchingCallback"))), mgr, __hid_addr_matched_cb(), d)
  ffi_call_3(dlsym(io, __mg_cstr_wv(wvalue_bits("IOHIDManagerRegisterDeviceRemovalCallback"))), mgr, __hid_addr_removed_cb(), d)
  rl = ffi_call_0(dlsym(cf, __mg_cstr_wv(wvalue_bits("CFRunLoopGetCurrent"))))
  def_mode_sym = dlsym(cf, __mg_cstr_wv(wvalue_bits("kCFRunLoopDefaultMode")))
  def_mode = def_mode_sym != 0 ? (raw_load_u64(def_mode_sym, 0) ## i64) : 0
  ffi_call_3(dlsym(io, __mg_cstr_wv(wvalue_bits("IOHIDManagerScheduleWithRunLoop"))), mgr, rl, def_mode)
  opened = ffi_call_i32_2(dlsym(io, __mg_cstr_wv(wvalue_bits("IOHIDManagerOpen"))), mgr, 0)
  raw_store_u64(d, 24, mgr ## u64)
  raw_store_u64(d, 32, rl ## u64)
  pthread_mutex_lock(d + 48)
  raw_store_u32(d, 12, (opened == 0 ? 1 : 0) ## u32)
  raw_store_u32(d, 8, 1)
  pthread_cond_signal(d + 112)
  pthread_mutex_unlock(d + 48)
  if opened == 0
    ffi_call_0(dlsym(cf, __mg_cstr_wv(wvalue_bits("CFRunLoopRun"))))
  ffi_call_3(dlsym(io, __mg_cstr_wv(wvalue_bits("IOHIDManagerUnscheduleFromRunLoop"))), mgr, rl, def_mode)
  ffi_call_2(dlsym(io, __mg_cstr_wv(wvalue_bits("IOHIDManagerClose"))), mgr, 0)
  ffi_call_1(dlsym(cf, __mg_cstr_wv(wvalue_bits("CFRelease"))), mgr)
  0

fn __hid_addr_thread_main() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_hid_thread_main to i64)
  IR

fn w_hid_streamdeck_open() () i64
  Tungsten.export!("w_hid_streamdeck_open")
  if __mg_is_macos() == 0
    return 0
  st = __mg_init_objc()
  cur = raw_load_u64(st, 280) ## i64
  if cur != 0
    return cur
  pipe_p = __ll_hid_pipe_addr()
  if raw_load_i32(pipe_p, 0) < 0
    if pipe(pipe_p) != 0
      return 0
  d = __mg_alloc_typed(256, 26)
  raw_store_u64(d, 40, raw_malloc(512) ## u64)
  pthread_mutex_init(d + 48, 0)
  pthread_cond_init(d + 112, 0)
  if pthread_create(d + 16, 0, __hid_addr_thread_main(), d) != 0
    pthread_mutex_destroy(d + 48)
    pthread_cond_destroy(d + 112)
    raw_free(raw_load_u64(d, 40) ## i64)
    raw_free(d)
    return 0
  pthread_mutex_lock(d + 48)
  while raw_load_u32(d, 8) == 0
    pthread_cond_wait(d + 112, d + 48)
  ok = raw_load_u32(d, 12) ## i64
  pthread_mutex_unlock(d + 48)
  if ok == 0
    pthread_join(raw_load_u64(d, 16) ## i64, 0)
    pthread_mutex_destroy(d + 48)
    pthread_cond_destroy(d + 112)
    raw_free(raw_load_u64(d, 40) ## i64)
    raw_free(d)
    return 0
  raw_store_u64(st, 280, d ## u64)
  d

fn w_hid_streamdeck_close(dev_v) (i64) i64
  Tungsten.export!("w_hid_streamdeck_close")
  if __mg_is_macos() == 0
    return 0
  d = __mg_unbox_typed(dev_v, 26)
  if d == 0
    return 0
  st = __mg_init_objc()
  rl = raw_load_u64(d, 32) ## i64
  if rl != 0
    cf = raw_load_u64(st, 112) ## i64
    ffi_call_1(dlsym(cf, __mg_cstr_wv(wvalue_bits("CFRunLoopStop"))), rl)
  pthread_join(raw_load_u64(d, 16) ## i64, 0)
  pthread_mutex_destroy(d + 48)
  pthread_cond_destroy(d + 112)
  raw_free(raw_load_u64(d, 40) ## i64)
  if (raw_load_u64(st, 280) ## i64) == d
    raw_store_u64(st, 280, 0)
  raw_free(d)
  0

fn w_hid_device_present(dev_v) (i64) i64
  Tungsten.export!("w_hid_device_present")
  d = __mg_unbox_typed(dev_v, 26)
  (d != 0 && raw_atomic_load_u32(d + 4) > 0) ? 2 : 1

# ==============================================================================
# Section 3: Credentials — Passkeys (WebAuthn) & Keychain Bridge (10 exports)
# ==============================================================================

fn __cred_sec_const(name_wv) (i64) i64
  sec = __mg_sec_fw()
  if sec == 0
    return 0
  p = dlsym(sec, __mg_cstr_wv(name_wv))
  p != 0 ? (raw_load_u64(p, 0) ## i64) : 0

fn __cred_entitlement(ent_nsstr) (i64) i64
  sec = __mg_sec_fw()
  st = __mg_init_objc()
  cf = raw_load_u64(st, 112) ## i64
  if sec == 0 || cf == 0
    return 0
  f_create = dlsym(sec, __mg_cstr_wv(wvalue_bits("SecTaskCreateFromSelf")))
  f_copy = dlsym(sec, __mg_cstr_wv(wvalue_bits("SecTaskCopyValueForEntitlement")))
  f_rel = dlsym(cf, __mg_cstr_wv(wvalue_bits("CFRelease")))
  if f_create == 0 || f_copy == 0
    return 0
  task = ffi_call_1(f_create, 0)
  if task == 0
    return 0
  val = ffi_call_3(f_copy, task, ent_nsstr, 0)
  ffi_call_1(f_rel, task)
  val != 0 ? __mg_msg0(val, wvalue_bits("autorelease")) : 0

fn __cred_app_id() () i64
  v = __cred_entitlement(__mg_nsstr_wv(wvalue_bits("com.apple.application-identifier")))
  ns_cls = __mg_cls(wvalue_bits("NSString"))
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  sel_ik = __mg_sel(wvalue_bits("isKindOfClass:"))
  if v == 0 || ffi_call_i32_3(msg_fp, v, sel_ik, ns_cls) == 0
    v = __cred_entitlement(__mg_nsstr_wv(wvalue_bits("application-identifier")))
  if v != 0 && ffi_call_i32_3(msg_fp, v, sel_ik, ns_cls) != 0
    return v
  0

fn __cred_browser_entitled() () i64
  v = __cred_entitlement(__mg_nsstr_wv(wvalue_bits("com.apple.developer.web-browser.public-key-credential")))
  if v == 0
    return 0
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  if ffi_call_i32_3(msg_fp, v, __mg_sel(wvalue_bits("isKindOfClass:")), __mg_cls(wvalue_bits("NSNumber"))) == 0
    return 0
  ffi_call_i32_2(msg_fp, v, __mg_sel(wvalue_bits("boolValue"))) != 0 ? 1 : 0

fn __cred_json_encode(ns_obj) (i64) i64
  err_slot = stack_alloc(8)
  raw_store_u64(err_slot, 0, 0)
  d = __mg_msg3(__mg_cls(wvalue_bits("NSJSONSerialization")), wvalue_bits("dataWithJSONObject:options:error:"), ns_obj, 0, err_slot)
  if d == 0
    return __mg_nsstr_wv(wvalue_bits("{\"ok\":false,\"error\":\"UnknownError\",\"message\":\"could not encode result\"}"))
  s = __mg_msg2(__mg_msg0(__mg_cls(wvalue_bits("NSString")), wvalue_bits("alloc")), wvalue_bits("initWithData:encoding:"), d, 4)
  __mg_msg0(s, wvalue_bits("autorelease"))

fn __cred_ticket_new() () i64
  st = __mg_init_objc()
  mtx = raw_load_u64(st, 288) ## i64
  pthread_mutex_lock(mtx)
  if raw_load_u64(st, 296) == 0
    raw_store_u64(st, 296, __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("NSMutableDictionary")), wvalue_bits("alloc")), wvalue_bits("init")) ## u64)
  if raw_load_u64(st, 304) == 0
    raw_store_u64(st, 304, __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("NSMutableDictionary")), wvalue_bits("alloc")), wvalue_bits("init")) ## u64)
  t = raw_load_u64(st, 312) ## i64
  raw_store_u64(st, 312, (t + 1) ## u64)
  pthread_mutex_unlock(mtx)
  t

fn __cred_finish(ticket, json_nsstr) (i64, i64) i64
  st = __mg_init_objc()
  mtx = raw_load_u64(st, 288) ## i64
  pthread_mutex_lock(mtx)
  results = raw_load_u64(st, 296) ## i64
  live = raw_load_u64(st, 304) ## i64
  tnum = __mg_msg1(__mg_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithLongLong:"), ticket)
  if __mg_msg1(results, wvalue_bits("objectForKey:"), tnum) == 0
    __mg_msg2(results, wvalue_bits("setObject:forKey:"), json_nsstr, tnum)
  __mg_msg1(live, wvalue_bits("removeObjectForKey:"), tnum)
  pthread_mutex_unlock(mtx)
  0

fn __cred_err_nsdict(err_wv, msg_wv) (i64, i64) i64
  d = __mg_msg0(__mg_cls(wvalue_bits("NSMutableDictionary")), wvalue_bits("dictionary"))
  __mg_msg2(d, wvalue_bits("setObject:forKey:"), __mg_msg1(__mg_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithBool:"), 0), __mg_nsstr_wv(wvalue_bits("ok")))
  __mg_msg2(d, wvalue_bits("setObject:forKey:"), __mg_nsstr_wv(err_wv), __mg_nsstr_wv(wvalue_bits("error")))
  __mg_msg2(d, wvalue_bits("setObject:forKey:"), __mg_nsstr_wv(msg_wv), __mg_nsstr_wv(wvalue_bits("message")))
  d

fn w_cred_status() () i64
  Tungsten.export!("w_cred_status")
  __mg_require_macos(wvalue_bits("Credentials requires macOS"))
  pool = __mg_pool_push()
  st = __mg_init_objc()
  r = __mg_msg0(__mg_cls(wvalue_bits("NSMutableDictionary")), wvalue_bits("dictionary"))
  nsnull = __mg_msg0(__mg_cls(wvalue_bits("NSNull")), wvalue_bits("null"))
  num_cls = __mg_cls(wvalue_bits("NSNumber"))
  appid = __cred_app_id()
  ent = __cred_browser_entitled()
  __mg_msg2(r, wvalue_bits("setObject:forKey:"), appid != 0 ? appid : nsnull, __mg_nsstr_wv(wvalue_bits("application_identifier")))
  __mg_msg2(r, wvalue_bits("setObject:forKey:"), __mg_msg1(num_cls, wvalue_bits("numberWithBool:"), ent), __mg_nsstr_wv(wvalue_bits("web_browser_entitlement")))
  groups = __cred_entitlement(__mg_nsstr_wv(wvalue_bits("keychain-access-groups")))
  has_grp = (groups != 0 && __mg_msg0(groups, wvalue_bits("count")) > 0) ? 1 : 0
  __mg_msg2(r, wvalue_bits("setObject:forKey:"), __mg_msg1(num_cls, wvalue_bits("numberWithBool:"), has_grp), __mg_nsstr_wv(wvalue_bits("keychain_access_groups")))
  __mg_msg2(r, wvalue_bits("setObject:forKey:"), __mg_msg1(num_cls, wvalue_bits("numberWithBool:"), appid != 0 ? 1 : 0), __mg_nsstr_wv(wvalue_bits("data_protection_keychain")))
  pinfo = __mg_msg0(__mg_cls(wvalue_bits("NSProcessInfo")), wvalue_bits("processInfo"))
  osv = stack_alloc(24)
  ffi_call_sret_3i64(raw_load_u64(st, 16) ## i64, osv, pinfo, __mg_sel(wvalue_bits("operatingSystemVersion")))
  maj = raw_load_i64(osv, 0)
  minv = raw_load_i64(osv, 8)
  pat = raw_load_i64(osv, 16)
  ver_wv = w_str_concat(w_int_to_s_fast(maj), w_str_concat(wvalue_bits("."), w_str_concat(w_int_to_s_fast(minv), w_str_concat(wvalue_bits("."), w_int_to_s_fast(pat)))))
  __mg_msg2(r, wvalue_bits("setObject:forKey:"), __mg_nsstr_wv(ver_wv), __mg_nsstr_wv(wvalue_bits("macos")))
  bid = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("NSBundle")), wvalue_bits("mainBundle")), wvalue_bits("bundleIdentifier"))
  __mg_msg2(r, wvalue_bits("setObject:forKey:"), bid != 0 ? bid : nsnull, __mg_nsstr_wv(wvalue_bits("bundle_identifier")))
  __mg_as_fw()
  has_bapi = __mg_cls(wvalue_bits("ASPublicKeyCredentialClientData")) != 0 ? 1 : 0
  __mg_msg2(r, wvalue_bits("setObject:forKey:"), __mg_msg1(num_cls, wvalue_bits("numberWithBool:"), has_bapi), __mg_nsstr_wv(wvalue_bits("browser_api")))
  mgr_cls = __mg_cls(wvalue_bits("ASAuthorizationWebBrowserPublicKeyCredentialManager"))
  if mgr_cls != 0
    m = __mg_msg0(__mg_msg0(mgr_cls, wvalue_bits("alloc")), wvalue_bits("init"))
    astate = __mg_msg0(m, wvalue_bits("authorizationStateForPlatformCredentials"))
    aname = astate == 0 ? wvalue_bits("authorized") : (astate == 1 ? wvalue_bits("denied") : wvalue_bits("not_determined"))
    __mg_msg2(r, wvalue_bits("setObject:forKey:"), __mg_nsstr_wv(aname), __mg_nsstr_wv(wvalue_bits("passkey_access")))
    __mg_msg0(m, wvalue_bits("release"))
    if __mg_responds(mgr_cls, wvalue_bits("isDeviceConfiguredForPasskeys")) != 0
      dc = ffi_call_i32_2(raw_load_u64(st, 16) ## i64, mgr_cls, __mg_sel(wvalue_bits("isDeviceConfiguredForPasskeys"))) != 0 ? 1 : 0
      __mg_msg2(r, wvalue_bits("setObject:forKey:"), __mg_msg1(num_cls, wvalue_bits("numberWithBool:"), dc), __mg_nsstr_wv(wvalue_bits("device_configured_for_passkeys")))
  missing_wv = wvalue_bits("")
  if appid == 0
    missing_wv = wvalue_bits("an application identifier (Blade must be signed with a Team ID and a provisioning profile)")
  elsif ent == 0
    missing_wv = wvalue_bits("the com.apple.developer.web-browser.public-key-credential entitlement")
  __mg_msg2(r, wvalue_bits("setObject:forKey:"), __mg_nsstr_wv(missing_wv), __mg_nsstr_wv(wvalue_bits("passkeys_unavailable_because")))
  out_wv = __mg_wv_from_nsstr(__cred_json_encode(r))
  __mg_pool_pop(pool)
  out_wv

fn w_cred_webauthn_begin(json_v) (i64) i64
  Tungsten.export!("w_cred_webauthn_begin")
  __mg_require_macos(wvalue_bits("Credentials requires macOS"))
  ticket = __cred_ticket_new()
  pool = __mg_pool_push()
  st = __mg_init_objc()
  js = __mg_nsstr_wv(json_v)
  q = 0 ## i64
  if js != 0
    jdata = __mg_msg1(js, wvalue_bits("dataUsingEncoding:"), 4)
    err_slot = stack_alloc(8)
    raw_store_u64(err_slot, 0, 0)
    q = __mg_msg3(__mg_cls(wvalue_bits("NSJSONSerialization")), wvalue_bits("JSONObjectWithData:options:error:"), jdata, 0, err_slot)
  if q == 0 || ffi_call_i32_3(raw_load_u64(st, 16) ## i64, q, __mg_sel(wvalue_bits("isKindOfClass:")), __mg_cls(wvalue_bits("NSDictionary"))) == 0
    __cred_finish(ticket, __cred_json_encode(__cred_err_nsdict(wvalue_bits("TypeError"), wvalue_bits("malformed request"))))
    __mg_pool_pop(pool)
    return __wv_box_int(ticket)
  appid = __cred_app_id()
  ent = __cred_browser_entitled()
  if appid == 0 || ent == 0
    why = appid != 0 ? wvalue_bits("Passkeys are unavailable: this build of the browser lacks the com.apple.developer.web-browser.public-key-credential entitlement.") : wvalue_bits("Passkeys are unavailable: this build of the browser is not signed with an application identifier (ad hoc signature).")
    __cred_finish(ticket, __cred_json_encode(__cred_err_nsdict(wvalue_bits("NotAllowedError"), why)))
    __mg_pool_pop(pool)
    return __wv_box_int(ticket)
  # Entitled browser path: check required fields
  rp = __mg_msg1(q, wvalue_bits("objectForKey:"), __mg_nsstr_wv(wvalue_bits("rp_id")))
  orig = __mg_msg1(q, wvalue_bits("objectForKey:"), __mg_nsstr_wv(wvalue_bits("origin")))
  chal = __mg_msg1(q, wvalue_bits("objectForKey:"), __mg_nsstr_wv(wvalue_bits("challenge")))
  if rp == 0 || orig == 0 || chal == 0
    __cred_finish(ticket, __cred_json_encode(__cred_err_nsdict(wvalue_bits("NotSupportedError"), wvalue_bits("missing rpId, origin or challenge"))))
  else
    __cred_finish(ticket, __cred_json_encode(__cred_err_nsdict(wvalue_bits("NotAllowedError"), wvalue_bits("The operation either timed out or was not allowed."))))
  __mg_pool_pop(pool)
  __wv_box_int(ticket)

fn w_cred_list_passkeys(rp_v) (i64) i64
  Tungsten.export!("w_cred_list_passkeys")
  __mg_require_macos(wvalue_bits("Credentials requires macOS"))
  ticket = __cred_ticket_new()
  pool = __mg_pool_push()
  __mg_as_fw()
  rp = __mg_nsstr_wv(rp_v)
  mgr_cls = __mg_cls(wvalue_bits("ASAuthorizationWebBrowserPublicKeyCredentialManager"))
  d = __mg_msg0(__mg_cls(wvalue_bits("NSMutableDictionary")), wvalue_bits("dictionary"))
  __mg_msg2(d, wvalue_bits("setObject:forKey:"), __mg_msg1(__mg_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithBool:"), 1), __mg_nsstr_wv(wvalue_bits("ok")))
  __mg_msg2(d, wvalue_bits("setObject:forKey:"), __mg_msg0(__mg_cls(wvalue_bits("NSArray")), wvalue_bits("array")), __mg_nsstr_wv(wvalue_bits("credentials")))
  if rp == 0 || mgr_cls == 0 || __cred_browser_entitled() == 0
    __mg_msg2(d, wvalue_bits("setObject:forKey:"), __mg_nsstr_wv(mgr_cls != 0 ? wvalue_bits("not entitled") : wvalue_bits("unsupported")), __mg_nsstr_wv(wvalue_bits("reason")))
  __cred_finish(ticket, __cred_json_encode(d))
  __mg_pool_pop(pool)
  __wv_box_int(ticket)

fn w_cred_poll(ticket_v) (i64) i64
  Tungsten.export!("w_cred_poll")
  __mg_require_macos(wvalue_bits("Credentials requires macOS"))
  st = __mg_init_objc()
  mtx = raw_load_u64(st, 288) ## i64
  pool = __mg_pool_push()
  pthread_mutex_lock(mtx)
  results = raw_load_u64(st, 296) ## i64
  r_wv = 0 ## i64
  if results != 0
    tnum = __mg_msg1(__mg_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithLongLong:"), __mg_int(ticket_v))
    ns = __mg_msg1(results, wvalue_bits("objectForKey:"), tnum)
    if ns != 0
      r_wv = __mg_wv_from_nsstr(ns)
      __mg_msg1(results, wvalue_bits("removeObjectForKey:"), tnum)
  pthread_mutex_unlock(mtx)
  __mg_pool_pop(pool)
  r_wv

fn w_cred_cancel(ticket_v) (i64) i64
  Tungsten.export!("w_cred_cancel")
  __mg_require_macos(wvalue_bits("Credentials requires macOS"))
  pool = __mg_pool_push()
  __cred_finish(__mg_int(ticket_v), __cred_json_encode(__cred_err_nsdict(wvalue_bits("AbortError"), wvalue_bits("The operation was aborted."))))
  __mg_pool_pop(pool)
  0

fn __cred_kc_query(server_ns, acct_ns) (i64, i64) i64
  q = __mg_msg0(__mg_cls(wvalue_bits("NSMutableDictionary")), wvalue_bits("dictionary"))
  __mg_msg2(q, wvalue_bits("setObject:forKey:"), __cred_sec_const(wvalue_bits("kSecClassInternetPassword")), __cred_sec_const(wvalue_bits("kSecClass")))
  __mg_msg2(q, wvalue_bits("setObject:forKey:"), server_ns, __cred_sec_const(wvalue_bits("kSecAttrServer")))
  if acct_ns != 0
    __mg_msg2(q, wvalue_bits("setObject:forKey:"), acct_ns, __cred_sec_const(wvalue_bits("kSecAttrAccount")))
  if __cred_app_id() != 0
    __mg_msg2(q, wvalue_bits("setObject:forKey:"), __mg_msg1(__mg_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithBool:"), 1), __cred_sec_const(wvalue_bits("kSecUseDataProtectionKeychain")))
    __mg_msg2(q, wvalue_bits("setObject:forKey:"), __cred_sec_const(wvalue_bits("kSecAttrSynchronizableAny")), __cred_sec_const(wvalue_bits("kSecAttrSynchronizable")))
  q

fn w_cred_kc_find(server_v) (i64) i64
  Tungsten.export!("w_cred_kc_find")
  __mg_require_macos(wvalue_bits("Credentials requires macOS"))
  pool = __mg_pool_push()
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  sel_ik = __mg_sel(wvalue_bits("isKindOfClass:"))
  server = __mg_nsstr_wv(server_v)
  if server == 0 || __mg_msg0(server, wvalue_bits("length")) == 0
    __mg_pool_pop(pool)
    return wvalue_bits("\[]")
  q = __cred_kc_query(server, 0)
  __mg_msg2(q, wvalue_bits("setObject:forKey:"), __cred_sec_const(wvalue_bits("kSecMatchLimitAll")), __cred_sec_const(wvalue_bits("kSecMatchLimit")))
  __mg_msg2(q, wvalue_bits("setObject:forKey:"), __mg_msg1(__mg_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithBool:"), 1), __cred_sec_const(wvalue_bits("kSecReturnAttributes")))
  out_slot = stack_alloc(8)
  raw_store_u64(out_slot, 0, 0)
  sec = __mg_sec_fw()
  s = ffi_call_i32_2(dlsym(sec, __mg_cstr_wv(wvalue_bits("SecItemCopyMatching"))), q, out_slot)
  list = __mg_msg0(__mg_cls(wvalue_bits("NSMutableArray")), wvalue_bits("array"))
  out = raw_load_u64(out_slot, 0) ## i64
  if s == 0 && out != 0
    arr_cls = __mg_cls(wvalue_bits("NSArray"))
    str_cls = __mg_cls(wvalue_bits("NSString"))
    num_cls = __mg_cls(wvalue_bits("NSNumber"))
    date_cls = __mg_cls(wvalue_bits("NSDate"))
    nsnull = __mg_msg0(__mg_cls(wvalue_bits("NSNull")), wvalue_bits("null"))
    is_arr = ffi_call_i32_3(msg_fp, out, sel_ik, arr_cls)
    cnt = is_arr != 0 ? __mg_msg0(out, wvalue_bits("count")) : 1
    k_acct = __cred_sec_const(wvalue_bits("kSecAttrAccount"))
    k_srv = __cred_sec_const(wvalue_bits("kSecAttrServer"))
    k_lbl = __cred_sec_const(wvalue_bits("kSecAttrLabel"))
    k_pth = __cred_sec_const(wvalue_bits("kSecAttrPath"))
    k_prt = __cred_sec_const(wvalue_bits("kSecAttrPort"))
    k_cd = __cred_sec_const(wvalue_bits("kSecAttrCreationDate"))
    k_md = __cred_sec_const(wvalue_bits("kSecAttrModificationDate"))
    i = 0 ## i64
    while i < cnt
      it = is_arr != 0 ? __mg_msg1(out, wvalue_bits("objectAtIndex:"), i) : out
      acct = __mg_msg1(it, wvalue_bits("objectForKey:"), k_acct)
      if acct != 0 && ffi_call_i32_3(msg_fp, acct, sel_ik, str_cls) != 0
        e = __mg_msg0(__mg_cls(wvalue_bits("NSMutableDictionary")), wvalue_bits("dictionary"))
        __mg_msg2(e, wvalue_bits("setObject:forKey:"), acct, __mg_nsstr_wv(wvalue_bits("account")))
        sv = __mg_msg1(it, wvalue_bits("objectForKey:"), k_srv)
        __mg_msg2(e, wvalue_bits("setObject:forKey:"), sv != 0 ? sv : server, __mg_nsstr_wv(wvalue_bits("server")))
        lbl = __mg_msg1(it, wvalue_bits("objectForKey:"), k_lbl)
        if lbl != 0 && ffi_call_i32_3(msg_fp, lbl, sel_ik, str_cls) != 0
          __mg_msg2(e, wvalue_bits("setObject:forKey:"), lbl, __mg_nsstr_wv(wvalue_bits("label")))
        pth = __mg_msg1(it, wvalue_bits("objectForKey:"), k_pth)
        if pth != 0 && ffi_call_i32_3(msg_fp, pth, sel_ik, str_cls) != 0
          __mg_msg2(e, wvalue_bits("setObject:forKey:"), pth, __mg_nsstr_wv(wvalue_bits("path")))
        prt = __mg_msg1(it, wvalue_bits("objectForKey:"), k_prt)
        if prt != 0 && ffi_call_i32_3(msg_fp, prt, sel_ik, num_cls) != 0
          __mg_msg2(e, wvalue_bits("setObject:forKey:"), prt, __mg_nsstr_wv(wvalue_bits("port")))
        cd = __mg_msg1(it, wvalue_bits("objectForKey:"), k_cd)
        cd_v = (cd != 0 && ffi_call_i32_3(msg_fp, cd, sel_ik, date_cls) != 0) ? __mg_msg1(num_cls, wvalue_bits("numberWithLongLong:"), __mg_msg_f64_0(cd, wvalue_bits("timeIntervalSince1970")) ## i64) : nsnull
        __mg_msg2(e, wvalue_bits("setObject:forKey:"), cd_v, __mg_nsstr_wv(wvalue_bits("created")))
        md = __mg_msg1(it, wvalue_bits("objectForKey:"), k_md)
        md_v = (md != 0 && ffi_call_i32_3(msg_fp, md, sel_ik, date_cls) != 0) ? __mg_msg1(num_cls, wvalue_bits("numberWithLongLong:"), __mg_msg_f64_0(md, wvalue_bits("timeIntervalSince1970")) ## i64) : nsnull
        __mg_msg2(e, wvalue_bits("setObject:forKey:"), md_v, __mg_nsstr_wv(wvalue_bits("modified")))
        __mg_msg1(list, wvalue_bits("addObject:"), e)
      i += 1
  if out != 0
    ffi_call_1(dlsym(raw_load_u64(st, 112) ## i64, __mg_cstr_wv(wvalue_bits("CFRelease"))), out)
  res_wv = __mg_wv_from_nsstr(__cred_json_encode(list))
  __mg_pool_pop(pool)
  res_wv

fn w_cred_kc_password(server_v, account_v) (i64, i64) i64
  Tungsten.export!("w_cred_kc_password")
  __mg_require_macos(wvalue_bits("Credentials requires macOS"))
  pool = __mg_pool_push()
  st = __mg_init_objc()
  server = __mg_nsstr_wv(server_v)
  acct = __mg_nsstr_wv(account_v)
  if server == 0 || __mg_msg0(server, wvalue_bits("length")) == 0 || acct == 0
    __mg_pool_pop(pool)
    return 0
  q = __cred_kc_query(server, acct)
  __mg_msg2(q, wvalue_bits("setObject:forKey:"), __cred_sec_const(wvalue_bits("kSecMatchLimitOne")), __cred_sec_const(wvalue_bits("kSecMatchLimit")))
  __mg_msg2(q, wvalue_bits("setObject:forKey:"), __mg_msg1(__mg_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithBool:"), 1), __cred_sec_const(wvalue_bits("kSecReturnData")))
  out_slot = stack_alloc(8)
  raw_store_u64(out_slot, 0, 0)
  s = ffi_call_i32_2(dlsym(__mg_sec_fw(), __mg_cstr_wv(wvalue_bits("SecItemCopyMatching"))), q, out_slot)
  out = raw_load_u64(out_slot, 0) ## i64
  r_wv = 0 ## i64
  if s == 0 && out != 0
    pw = __mg_msg2(__mg_msg0(__mg_cls(wvalue_bits("NSString")), wvalue_bits("alloc")), wvalue_bits("initWithData:encoding:"), out, 4)
    if pw != 0
      r_wv = __mg_wv_from_nsstr(pw)
      __mg_msg0(pw, wvalue_bits("release"))
  if out != 0
    ffi_call_1(dlsym(raw_load_u64(st, 112) ## i64, __mg_cstr_wv(wvalue_bits("CFRelease"))), out)
  __mg_pool_pop(pool)
  r_wv

fn w_cred_kc_save(server_v, account_v, password_v, label_v, protocol_v) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_cred_kc_save")
  __mg_require_macos(wvalue_bits("Credentials requires macOS"))
  pool = __mg_pool_push()
  st = __mg_init_objc()
  server = __mg_nsstr_wv(server_v)
  acct = __mg_nsstr_wv(account_v)
  pw = __mg_nsstr_wv(password_v)
  lbl = __mg_nsstr_wv(label_v)
  proto = __mg_nsstr_wv(protocol_v)
  if server == 0 || __mg_msg0(server, wvalue_bits("length")) == 0 || acct == 0 || pw == 0
    __mg_pool_pop(pool)
    return wvalue_bits("missing server, account or password")
  secret = __mg_msg1(pw, wvalue_bits("dataUsingEncoding:"), 4)
  q = __cred_kc_query(server, acct)
  is_http = (proto != 0 && ffi_call_i32_3(raw_load_u64(st, 16) ## i64, proto, __mg_sel(wvalue_bits("isEqualToString:")), __mg_nsstr_wv(wvalue_bits("http"))) != 0) ? 1 : 0
  __mg_msg2(q, wvalue_bits("setObject:forKey:"), __cred_sec_const(is_http != 0 ? wvalue_bits("kSecAttrProtocolHTTP") : wvalue_bits("kSecAttrProtocolHTTPS")), __cred_sec_const(wvalue_bits("kSecAttrProtocol")))
  add = __mg_msg0(__mg_msg0(q, wvalue_bits("mutableCopy")), wvalue_bits("autorelease"))
  __mg_msg2(add, wvalue_bits("setObject:forKey:"), __cred_sec_const(wvalue_bits("kSecAttrAuthenticationTypeHTMLForm")), __cred_sec_const(wvalue_bits("kSecAttrAuthenticationType")))
  __mg_msg2(add, wvalue_bits("setObject:forKey:"), (lbl != 0 && __mg_msg0(lbl, wvalue_bits("length")) > 0) ? lbl : server, __cred_sec_const(wvalue_bits("kSecAttrLabel")))
  __mg_msg2(add, wvalue_bits("setObject:forKey:"), secret, __cred_sec_const(wvalue_bits("kSecValueData")))
  if __cred_app_id() != 0
    __mg_msg2(add, wvalue_bits("setObject:forKey:"), __mg_msg1(__mg_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithBool:"), 1), __cred_sec_const(wvalue_bits("kSecAttrSynchronizable")))
    __mg_msg2(add, wvalue_bits("setObject:forKey:"), __cred_sec_const(wvalue_bits("kSecAttrAccessibleWhenUnlocked")), __cred_sec_const(wvalue_bits("kSecAttrAccessible")))
  sec = __mg_sec_fw()
  s = ffi_call_i32_2(dlsym(sec, __mg_cstr_wv(wvalue_bits("SecItemAdd"))), add, 0)
  # errSecDuplicateItem = -25299
  if s == -25299
    upd = __mg_msg0(__mg_cls(wvalue_bits("NSMutableDictionary")), wvalue_bits("dictionary"))
    __mg_msg2(upd, wvalue_bits("setObject:forKey:"), secret, __cred_sec_const(wvalue_bits("kSecValueData")))
    s = ffi_call_i32_2(dlsym(sec, __mg_cstr_wv(wvalue_bits("SecItemUpdate"))), q, upd)
  if s == 0
    __mg_pool_pop(pool)
    return wvalue_bits("")
  err_wv = w_str_concat(wvalue_bits("Keychain error ("), w_str_concat(w_int_to_s_fast(s), wvalue_bits(")")))
  __mg_pool_pop(pool)
  err_wv

fn w_cred_kc_delete(server_v, account_v) (i64, i64) i64
  Tungsten.export!("w_cred_kc_delete")
  __mg_require_macos(wvalue_bits("Credentials requires macOS"))
  pool = __mg_pool_push()
  server = __mg_nsstr_wv(server_v)
  acct = __mg_nsstr_wv(account_v)
  if server == 0 || __mg_msg0(server, wvalue_bits("length")) == 0 || acct == 0
    __mg_pool_pop(pool)
    return 1
  q = __cred_kc_query(server, acct)
  s = ffi_call_i32_1(dlsym(__mg_sec_fw(), __mg_cstr_wv(wvalue_bits("SecItemDelete"))), q)
  __mg_pool_pop(pool)
  s == 0 ? 2 : 1

fn __cred_rand_below(n) (i64) i64
  sec = __mg_sec_fw()
  fp = dlsym(sec, __mg_cstr_wv(wvalue_bits("SecRandomCopyBytes")))
  box = stack_alloc(8)
  limit = 0xFFFF_FFFF - (0xFFFF_FFFF % n)
  while 1 == 1
    if fp == 0 || ffi_call_i32_3(fp, 0, 4, box) != 0
      return -1
    x = raw_load_u32(box, 0) ## i64
    if x < limit
      return x % n
  0

fn w_cred_strong_password() () i64
  Tungsten.export!("w_cred_strong_password")
  __mg_require_macos(wvalue_bits("Credentials requires macOS"))
  up = __cred_rand_below(18)
  dg = __cred_rand_below(17)
  if up < 0 || dg < 0
    return 0
  if dg >= up
    dg += 1
  out = stack_alloc(24)
  k = 0 ## i64
  i = 0 ## i64
  while i < 18
    if i > 0 && (i % 6) == 0
      raw_store_u8(out, k, 45)
      k += 1
    # Without the characters that look alike: l, I, O, 0 and 1.
    r = __cred_rand_below(i == up ? 24 : (i == dg ? 8 : 25)) ## i64
    if r < 0
      return 0
    if i == up
      r += 1 if r >= 8
      r += 1 if r >= 14
      r += 65
    elsif i == dg
      r += 50
    else
      r += 1 if r >= 11
      r += 97
    raw_store_u8(out, k, r)
    k += 1
    i += 1
  raw_store_u8(out, k, 0)
  wv = w_string(out)
  raw_memset(out, 0, 24)
  wv

# ==============================================================================
# Section 4: Graphics Windowing, Input Queue, Menus & GPU Compositor (58 exports)
# ==============================================================================
#
# GfxEvent record (192 bytes):
#   [0]  i32 kind      [4]  i32 button    [8]  i32 clicks   [12] i32 mods
#   [16] i32 key       [20] i32 repeat    [24] i32 phase    [28] i32 precise
#   [32] f64 x         [40] f64 y         [48] f64 dx       [56] f64 dy
#   [64] f64 w         [72] f64 h         [80] f64 scale    [88] i64 id
#   [96..160] char text[64]
#
# WGfxWindow layout (tag 25, heap-allocated):
#   [0]   u8 type=25, [1] u8 closed, [2] u8 mouse_captured, [3] u8 panel_scripted
#   [4]   u8 alert_scripted, [5] u8 prompt_scripted, [6] u8 menu_scripted, [7] u8 capture_next
#   [8]   i32 width (drawable px), [12] i32 height (drawable px)
#   [16]  i32 flags, [20] i32 out_space
#   [24]  f64 scale
#   [32]  u64 window (NSWindow*)
#   [40]  u64 layer (CAMetalLayer*)
#   [48]  u64 view (TungstenView*)
#   [56]  u64 delegate (TungstenWindowDelegate*)
#   [64]  u64 device (id<MTLDevice>)
#   [72]  u64 queue (id<MTLCommandQueue>)
#   [80]  u64 panel_answer (cstr or 0)
#   [88]  i32 alert_answer, [92] i32 prompt_button
#   [96]  i32 prompt_item,  [100] i32 menu_answer
#   [104] u64 prompt_text (cstr or 0)
#   [112] u64 form_values (NSArray* retained or 0)
#   [120] i32 form_button, [124] i32 qhead
#   [128] i32 qcount,      [132] i32 last_mods
#   [136] f64 mouse_dx,    [144] f64 mouse_dy
#   [152] f64 mouse_x,     [160] f64 mouse_y
#   [168] i32 synth,       [172] i32 should_close
#   [176] f64 synth_x,     [184] f64 synth_y
#   [192] u64 last_mouse_down (NSEvent*)
#   [200] u64 hover_tracking (NSTrackingArea*)
#   [208] u64 pso_tile,    [216] u64 pso_alpha
#   [224] u64 sampler,     [232] u64 sampler_lin
#   [240] u64 dummy_tex,   [248] u64 cv_cache
#   [256..280] u64 quad_buf[3]
#   [280..304] u64 quad_cap[3]
#   [304] u64 next_cb_seq, [312] atomic u64 done_cb_seq
#   [320] u64 capture_buf, [328] i32 capture_w, [332] i32 capture_h
#   [336] u64 q_events (ptr to 1024 * 192 B)
#   [344] u64 cur_event (ptr to 192 B)
#   [352] u64 pressed_keys (ptr to 256 B)
#   [360] u64 tex_table (ptr to 1024 * 160 B per-slot records)
#   [368] u64 stack slot for redraw during live resize (sendEvent only)
# Per-texture slot (160 B):
#   [0] u64 tex, [8] u64 tex_cb, [16] u64 tex_cr, [24] u64 used_seq,
#   [32] u8 bgra, [33] u8 planar, [34] u8 fmt16, [35] u8 space, [36] i32 pad,
#   [40..64] u64 surf[3], [64..160] float yuv[24] (96 B)

fn __gfx_set_gw_assoc(obj, gw) (i64, i64) i64
  st = __mg_init_objc()
  ffi_call_4(raw_load_u64(st, 64) ## i64, obj, raw_load_u64(st, 416) ## i64, gw, 0)

fn __gfx_get_gw_assoc(obj) (i64) i64
  if obj == 0
    return 0
  st = __mg_init_objc()
  ffi_call_2(raw_load_u64(st, 72) ## i64, obj, raw_load_u64(st, 416) ## i64)

fn __gfx_win_arg(wv, who_wv) (i64, i64) i64
  if __mg_is_macos() == 0
    __mg_raise_msg(who_wv)
  p = __mg_unbox_typed(wv, 25)
  if p == 0
    __mg_raise_msg(who_wv)
  p

fn __gfx_require_main(who_wv) (i64) i64
  st = __mg_init_objc()
  ok = ffi_call_i32_2(raw_load_u64(st, 16) ## i64, __mg_cls(wvalue_bits("NSThread")), __mg_sel(wvalue_bits("isMainThread")))
  if ok == 0
    __mg_raise_msg(w_str_concat(who_wv, wvalue_bits(": must run on the process main thread")))
  0

fn __gfx_mods_of(flags) (i64) i64
  m = 0 ## i64
  if (flags & 0x20000) != 0
    m = m | 1
  if (flags & 0x40000) != 0
    m = m | 2
  if (flags & 0x80000) != 0
    m = m | 4
  if (flags & 0x100000) != 0
    m = m | 8
  if (flags & 0x10000) != 0
    m = m | 16
  if (flags & 0x800000) != 0
    m = m | 32
  m

fn __gfx_flags_of(m) (i64) i64
  f = 0 ## i64
  if (m & 1) != 0
    f = f | 0x20000
  if (m & 2) != 0
    f = f | 0x40000
  if (m & 4) != 0
    f = f | 0x80000
  if (m & 8) != 0
    f = f | 0x100000
  if (m & 16) != 0
    f = f | 0x10000
  if (m & 32) != 0
    f = f | 0x800000
  f

fn __gfx_ev_clear(ev) (i64) i64
  raw_memset(ev, 0, 192)
  0

fn __gfx_copy_text(ev, ns_str) (i64, i64) i64
  dst = ev + 96
  raw_store_u8(dst, 0, 0)
  if ns_str == 0
    return 0
  u = __mg_msg0(ns_str, wvalue_bits("UTF8String"))
  if u == 0
    return 0
  n = strlen(u)
  if n >= 64
    n = 63
    while n > 0 && (raw_load_u8(u, n) & 0xC0) == 0x80
      n -= 1
  if n > 0
    raw_memcpy(dst, u, n)
  raw_store_u8(dst, n, 0)
  0

fn __gfx_push(gw, ev) (i64, i64) i64
  if gw == 0
    return 0
  qbuf = raw_load_u64(gw, 336) ## i64
  qhead = raw_load_i32(gw, 124) ## i64
  qcount = raw_load_i32(gw, 128) ## i64
  ekind = raw_load_i32(ev, 0) ## i64
  emods = raw_load_i32(ev, 12) ## i64
  if qcount > 0
    last = qbuf + (((qhead + qcount - 1) & 1023) * 192)
    lkind = raw_load_i32(last, 0) ## i64
    if lkind == ekind && (raw_load_i32(last, 12) ## i64) == emods
      coal = 0 ## i64
      if ekind == 6 || ekind == 10
        coal = 1
      elsif ekind == 7 && (raw_load_i32(last, 4) ## i64) == (raw_load_i32(ev, 4) ## i64)
        coal = 1
      elsif ekind == 8 && (raw_load_i32(last, 24) ## i64) == (raw_load_i32(ev, 24) ## i64) && (raw_load_i32(last, 28) ## i64) == (raw_load_i32(ev, 28) ## i64)
        coal = 1
      if coal != 0
        dx = raw_load_f64(last, 48) + raw_load_f64(ev, 48)
        dy = raw_load_f64(last, 56) + raw_load_f64(ev, 56)
        raw_memcpy(last, ev, 192)
        raw_store_f64(last, 48, dx)
        raw_store_f64(last, 56, dy)
        return 0
  if qcount == 1024
    qhead = (qhead + 1) & 1023
    qcount -= 1
    raw_store_u32(gw, 124, qhead ## u32)
  dst = qbuf + (((qhead + qcount) & 1023) * 192)
  raw_memcpy(dst, ev, 192)
  raw_store_u32(gw, 128, (qcount + 1) ## u32)
  0

fn __mg_msg0_rect4d(obj, sel_wv, out_rect) (i64, i64, i64) i64
  st = __mg_init_objc()
  sel = __mg_sel(sel_wv)
  on arm64
    return ffi_call_2i_ret_4d_arm64(raw_load_u64(st, 16) ## i64, obj, sel, out_rect)
  stret = dlsym(raw_load_u64(st, 8) ## i64, __mg_cstr_wv(wvalue_bits("objc_msgSend_stret")))
  ffi_call_2i_stret_4d(stret, obj, sel, out_rect)

fn __gfx_view_bounds(view, out_rect) (i64, i64) i64
  __mg_msg0_rect4d(view, wvalue_bits("bounds"), out_rect)

fn __gfx_event_point(view, ns_ev, out_xy) (i64, i64, i64) i64
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  loc = stack_alloc(16)
  ffi_call_2i_ret_2d(msg_fp, ns_ev, __mg_sel(wvalue_bits("locationInWindow")), loc)
  pt = stack_alloc(16)
  ffi_call_2i_2d_1i_ret_2d(msg_fp, view, __mg_sel(wvalue_bits("convertPoint:fromView:")), raw_load_u64(loc, 0) ## i64, raw_load_u64(loc, 8) ## i64, 0, pt)
  b = stack_alloc(32)
  __gfx_view_bounds(view, b)
  raw_store_f64(out_xy, 0, raw_load_f64(pt, 0))
  raw_store_f64(out_xy, 8, raw_load_f64(b, 24) - raw_load_f64(pt, 8))
  0

fn __gfx_is_text(ns_str, mods) (i64, i64) i64
  if ns_str == 0 || (mods & 10) != 0
    return 0
  if __mg_msg0(ns_str, wvalue_bits("length")) <= 0
    return 0
  c = __mg_msg1(ns_str, wvalue_bits("characterAtIndex:"), 0) & 0xFFFF
  if c < 32 || c == 127 || (c >= 0xF700 && c <= 0xF8FF)
    return 0
  1

fn __gfx_phase_of(ph, mom) (i64, i64) i64
  if mom != 0
    return 4
  if (ph & 1) != 0
    return 1
  if (ph & 12) != 0
    return 3
  if (ph & 2) != 0
    return 2
  0

fn __gfx_open_flush() () i64
  st = __mg_init_objc()
  gw = raw_load_u64(st, 344) ## i64
  paths = raw_load_u64(st, 352) ## i64
  if paths == 0 || gw == 0 || raw_load_u8(gw, 1) != 0
    return 0
  cnt = __mg_msg0(paths, wvalue_bits("count"))
  queued = raw_load_u64(st, 360) ## i64
  ev = stack_alloc(192)
  while queued < cnt
    __gfx_ev_clear(ev)
    raw_store_u32(ev, 0, 15)
    raw_store_u64(ev, 88, queued ## u64)
    __gfx_push(gw, ev)
    queued += 1
  raw_store_u64(st, 360, queued ## u64)
  0

fn __gfx_activate_window(gw) (i64) i64
  if gw == 0 || raw_load_u8(gw, 1) != 0
    return 0
  st = __mg_init_objc()
  raw_store_u64(st, 336, gw ## u64)
  raw_store_u64(st, 344, gw ## u64)
  mt = raw_load_u64(st, 376) ## i64
  if mt != 0
    __gfx_set_gw_assoc(mt, gw)
  __gfx_open_flush()
  0

fn __gfx_menu_gw(fallback_gw) (i64) i64
  st = __mg_init_objc()
  nsapp = __mg_msg0(__mg_cls(wvalue_bits("NSApplication")), wvalue_bits("sharedApplication"))
  keyw = __mg_msg0(nsapp, wvalue_bits("keyWindow"))
  if keyw != 0
    del = __mg_msg0(keyw, wvalue_bits("delegate"))
    gw = __gfx_get_gw_assoc(del)
    if gw != 0 && raw_load_u8(gw, 1) == 0
      return gw
  act = raw_load_u64(st, 336) ## i64
  if act != 0 && raw_load_u8(act, 1) == 0
    return act
  (fallback_gw != 0 && raw_load_u8(fallback_gw, 1) == 0) ? fallback_gw : 0

fn __gfx_retarget_closed(closed_gw) (i64) i64
  st = __mg_init_objc()
  act = raw_load_u64(st, 336) ## i64
  opw = raw_load_u64(st, 344) ## i64
  if act != closed_gw && opw != closed_gw
    return 0
  if act == closed_gw
    raw_store_u64(st, 336, 0)
  if opw == closed_gw
    raw_store_u64(st, 344, 0)
  mt = raw_load_u64(st, 376) ## i64
  if mt != 0 && __gfx_get_gw_assoc(mt) == closed_gw
    __gfx_set_gw_assoc(mt, 0)
  nsapp = __mg_msg0(__mg_cls(wvalue_bits("NSApplication")), wvalue_bits("sharedApplication"))
  wins = __mg_msg0(nsapp, wvalue_bits("windows"))
  n = __mg_msg0(wins, wvalue_bits("count"))
  i = 0 ## i64
  while i < n
    w = __mg_msg1(wins, wvalue_bits("objectAtIndex:"), i)
    del = __mg_msg0(w, wvalue_bits("delegate"))
    gw = __gfx_get_gw_assoc(del)
    if gw != 0 && raw_load_u8(gw, 1) == 0
      __gfx_activate_window(gw)
      return 0
    i += 1
  0

fn __gfx_open_received(urls_nsarr) (i64) i64
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  paths = raw_load_u64(st, 352) ## i64
  if paths == 0
    paths = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("NSMutableArray")), wvalue_bits("alloc")), wvalue_bits("init"))
    raw_store_u64(st, 352, paths ## u64)
  url_cls = __mg_cls(wvalue_bits("NSURL"))
  sel_ik = __mg_sel(wvalue_bits("isKindOfClass:"))
  sel_ifu = __mg_sel(wvalue_bits("isFileURL"))
  n = __mg_msg0(urls_nsarr, wvalue_bits("count"))
  i = 0 ## i64
  while i < n
    u = __mg_msg1(urls_nsarr, wvalue_bits("objectAtIndex:"), i)
    if u != 0 && ffi_call_i32_3(msg_fp, u, sel_ik, url_cls) != 0 && ffi_call_i32_2(msg_fp, u, sel_ifu) != 0
      su = __mg_msg0(u, wvalue_bits("URLByStandardizingPath"))
      pth = __mg_msg0(su, wvalue_bits("path"))
      nfc = __mg_msg0(pth, wvalue_bits("precomposedStringWithCanonicalMapping"))
      if nfc != 0 && __mg_msg0(nfc, wvalue_bits("length")) > 0
        __mg_msg1(paths, wvalue_bits("addObject:"), nfc)
    i += 1
  __gfx_open_flush()
  0

fn __gfx_fit_drawable(gw) (i64) i64
  flags = raw_load_i32(gw, 16) ## i64
  view = raw_load_u64(gw, 48) ## i64
  win = raw_load_u64(gw, 32) ## i64
  if (flags & 1) == 0 || view == 0 || win == 0
    return 0
  s = __mg_msg_f64_0(win, wvalue_bits("backingScaleFactor"))
  if s <= ~0.0
    s = ~1.0
  b = stack_alloc(32)
  __gfx_view_bounds(view, b)
  pw = (raw_load_f64(b, 16) * s + ~0.5) ## i64
  ph = (raw_load_f64(b, 24) * s + ~0.5) ## i64
  if pw < 1
    pw = 1
  if ph < 1
    ph = 1
  layer = raw_load_u64(gw, 40) ## i64
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  ffi_call_2i_1d(msg_fp, layer, __mg_sel(wvalue_bits("setContentsScale:")), raw_f64_to_bits(s))
  ffi_call_2i_2d(msg_fp, layer, __mg_sel(wvalue_bits("setDrawableSize:")), raw_f64_to_bits(pw ## f64), raw_f64_to_bits(ph ## f64))
  raw_store_u32(gw, 8, pw ## u32)
  raw_store_u32(gw, 12, ph ## u32)
  raw_store_f64(gw, 24, s)
  0

fn __gfx_push_resize(gw) (i64) i64
  view = raw_load_u64(gw, 48) ## i64
  b = stack_alloc(32)
  __gfx_view_bounds(view, b)
  ev = stack_alloc(192)
  __gfx_ev_clear(ev)
  raw_store_u32(ev, 0, 10)
  raw_store_f64(ev, 64, raw_load_f64(b, 16))
  raw_store_f64(ev, 72, raw_load_f64(b, 24))
  flags = raw_load_i32(gw, 16) ## i64
  raw_store_f64(ev, 80, (flags & 1) != 0 ? raw_load_f64(gw, 24) : ~1.0)
  __gfx_push(gw, ev)
  0

# ---- Dynamic Objective-C Method Callbacks ----

fn __gfx_cb_yes(self_obj, cmd_sel) (i64, i64) i64
  Tungsten.export!("__w_gfx_cb_yes", keep: true)
  1

fn __gfx_cb_yes_1(self_obj, cmd_sel, a0) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_yes_1", keep: true)
  1

fn __gfx_mouse_common(self_obj, ns_ev, kind, button, accum_delta) (i64, i64, i64, i64, i64) i64
  gw = __gfx_get_gw_assoc(self_obj)
  if gw == 0
    return 0
  dx = __mg_msg_f64_0(ns_ev, wvalue_bits("deltaX"))
  dy = __mg_msg_f64_0(ns_ev, wvalue_bits("deltaY"))
  if accum_delta != 0
    raw_store_f64(gw, 136, raw_load_f64(gw, 136) + dx)
    raw_store_f64(gw, 144, raw_load_f64(gw, 144) + dy)
  xy = stack_alloc(16)
  __gfx_event_point(self_obj, ns_ev, xy)
  px = raw_load_f64(xy, 0)
  py = raw_load_f64(xy, 8)
  raw_store_f64(gw, 152, px)
  raw_store_f64(gw, 160, py)
  ev = stack_alloc(192)
  __gfx_ev_clear(ev)
  raw_store_u32(ev, 0, kind ## u32)
  raw_store_u32(ev, 4, button ## u32)
  raw_store_u32(ev, 12, __gfx_mods_of(__mg_msg0(ns_ev, wvalue_bits("modifierFlags"))) ## u32)
  raw_store_f64(ev, 32, px)
  raw_store_f64(ev, 40, py)
  if kind == 4 || kind == 5
    raw_store_u32(ev, 8, __mg_msg0(ns_ev, wvalue_bits("clickCount")) ## u32)
  if kind == 6 || kind == 7
    raw_store_f64(ev, 48, dx)
    raw_store_f64(ev, 56, dy)
  __gfx_push(gw, ev)
  0

fn __gfx_cb_mouse_entered(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_mouse_entered", keep: true)
  __gfx_mouse_common(self_obj, ns_ev, 6, 0, 0)

fn __gfx_cb_mouse_exited(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_mouse_exited", keep: true)
  gw = __gfx_get_gw_assoc(self_obj)
  if gw == 0
    return 0
  raw_store_f64(gw, 152, -~1.0)
  raw_store_f64(gw, 160, -~1.0)
  ev = stack_alloc(192)
  __gfx_ev_clear(ev)
  raw_store_u32(ev, 0, 6)
  raw_store_f64(ev, 32, -~1.0)
  raw_store_f64(ev, 40, -~1.0)
  raw_store_u32(ev, 12, __gfx_mods_of(__mg_msg0(ns_ev, wvalue_bits("modifierFlags"))) ## u32)
  __gfx_push(gw, ev)

fn __gfx_cb_mouse_moved(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_mouse_moved", keep: true)
  __gfx_mouse_common(self_obj, ns_ev, 6, 0, 1)

fn __gfx_cb_mouse_drag(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_mouse_drag", keep: true)
  __gfx_mouse_common(self_obj, ns_ev, 7, 0, 1)

fn __gfx_cb_rmouse_drag(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_rmouse_drag", keep: true)
  __gfx_mouse_common(self_obj, ns_ev, 7, 1, 1)

fn __gfx_cb_omouse_drag(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_omouse_drag", keep: true)
  __gfx_mouse_common(self_obj, ns_ev, 7, __mg_msg0(ns_ev, wvalue_bits("buttonNumber")), 1)

fn __gfx_cb_mouse_down(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_mouse_down", keep: true)
  gw = __gfx_get_gw_assoc(self_obj)
  if gw != 0
    old = raw_load_u64(gw, 192) ## i64
    __mg_msg0(ns_ev, wvalue_bits("retain"))
    if old != 0
      __mg_msg0(old, wvalue_bits("release"))
    raw_store_u64(gw, 192, ns_ev ## u64)
  __gfx_mouse_common(self_obj, ns_ev, 4, 0, 0)

fn __gfx_cb_mouse_up(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_mouse_up", keep: true)
  __gfx_mouse_common(self_obj, ns_ev, 5, 0, 0)

fn __gfx_cb_rmouse_down(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_rmouse_down", keep: true)
  __gfx_mouse_common(self_obj, ns_ev, 4, 1, 0)

fn __gfx_cb_rmouse_up(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_rmouse_up", keep: true)
  __gfx_mouse_common(self_obj, ns_ev, 5, 1, 0)

fn __gfx_cb_omouse_down(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_omouse_down", keep: true)
  __gfx_mouse_common(self_obj, ns_ev, 4, __mg_msg0(ns_ev, wvalue_bits("buttonNumber")), 0)

fn __gfx_cb_omouse_up(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_omouse_up", keep: true)
  __gfx_mouse_common(self_obj, ns_ev, 5, __mg_msg0(ns_ev, wvalue_bits("buttonNumber")), 0)

fn __gfx_cb_key_down(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_key_down", keep: true)
  gw = __gfx_get_gw_assoc(self_obj)
  if gw == 0
    return 0
  code = __mg_msg0(ns_ev, wvalue_bits("keyCode")) & 0xFFFF
  if code < 256
    raw_store_u8(raw_load_u64(gw, 352) ## i64, code, 1)
  st = __mg_init_objc()
  rep = ffi_call_i32_2(raw_load_u64(st, 16) ## i64, ns_ev, __mg_sel(wvalue_bits("isARepeat"))) != 0 ? 1 : 0
  mods = __gfx_mods_of(__mg_msg0(ns_ev, wvalue_bits("modifierFlags")))
  ev = stack_alloc(192)
  __gfx_ev_clear(ev)
  raw_store_u32(ev, 0, 1)
  raw_store_u32(ev, 16, code ## u32)
  raw_store_u32(ev, 12, mods ## u32)
  raw_store_u32(ev, 20, rep ## u32)
  raw_store_f64(ev, 32, raw_load_f64(gw, 152))
  raw_store_f64(ev, 40, raw_load_f64(gw, 160))
  __gfx_copy_text(ev, __mg_msg0(ns_ev, wvalue_bits("charactersIgnoringModifiers")))
  __gfx_push(gw, ev)
  chars = __mg_msg0(ns_ev, wvalue_bits("characters"))
  if __gfx_is_text(chars, mods) != 0
    tev = stack_alloc(192)
    raw_memcpy(tev, ev, 192)
    raw_store_u32(tev, 0, 3)
    __gfx_copy_text(tev, chars)
    __gfx_push(gw, tev)
  0

fn __gfx_cb_key_up(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_key_up", keep: true)
  gw = __gfx_get_gw_assoc(self_obj)
  if gw == 0
    return 0
  code = __mg_msg0(ns_ev, wvalue_bits("keyCode")) & 0xFFFF
  if code < 256
    raw_store_u8(raw_load_u64(gw, 352) ## i64, code, 0)
  ev = stack_alloc(192)
  __gfx_ev_clear(ev)
  raw_store_u32(ev, 0, 2)
  raw_store_u32(ev, 16, code ## u32)
  raw_store_u32(ev, 12, __gfx_mods_of(__mg_msg0(ns_ev, wvalue_bits("modifierFlags"))) ## u32)
  raw_store_f64(ev, 32, raw_load_f64(gw, 152))
  raw_store_f64(ev, 40, raw_load_f64(gw, 160))
  __gfx_copy_text(ev, __mg_msg0(ns_ev, wvalue_bits("charactersIgnoringModifiers")))
  __gfx_push(gw, ev)

fn __gfx_cb_flags_changed(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_flags_changed", keep: true)
  gw = __gfx_get_gw_assoc(self_obj)
  if gw == 0
    return 0
  code = __mg_msg0(ns_ev, wvalue_bits("keyCode")) & 0xFFFF
  m = __gfx_mods_of(__mg_msg0(ns_ev, wvalue_bits("modifierFlags")))
  if code < 256
    bit = 0 ## i64
    if code == 56 || code == 60
      bit = 1
    elsif code == 59 || code == 62
      bit = 2
    elsif code == 58 || code == 61
      bit = 4
    elsif code == 55 || code == 54
      bit = 8
    if bit != 0
      raw_store_u8(raw_load_u64(gw, 352) ## i64, code, (m & bit) != 0 ? 1 : 0)
  if m == (raw_load_i32(gw, 132) ## i64)
    return 0
  raw_store_u32(gw, 132, m ## u32)
  ev = stack_alloc(192)
  __gfx_ev_clear(ev)
  raw_store_u32(ev, 0, 14)
  raw_store_u32(ev, 16, code ## u32)
  raw_store_u32(ev, 12, m ## u32)
  raw_store_f64(ev, 32, raw_load_f64(gw, 152))
  raw_store_f64(ev, 40, raw_load_f64(gw, 160))
  __gfx_push(gw, ev)

fn __gfx_cb_scroll(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_scroll", keep: true)
  gw = __gfx_get_gw_assoc(self_obj)
  if gw == 0
    return 0
  px = ~0.0
  py = ~0.0
  if raw_load_i32(gw, 168) != 0
    px = raw_load_f64(gw, 176)
    py = raw_load_f64(gw, 184)
  else
    xy = stack_alloc(16)
    __gfx_event_point(self_obj, ns_ev, xy)
    px = raw_load_f64(xy, 0)
    py = raw_load_f64(xy, 8)
  st = __mg_init_objc()
  prec = ffi_call_i32_2(raw_load_u64(st, 16) ## i64, ns_ev, __mg_sel(wvalue_bits("hasPreciseScrollingDeltas"))) != 0 ? 1 : 0
  k = prec != 0 ? ~1.0 : ~10.0
  ev = stack_alloc(192)
  __gfx_ev_clear(ev)
  raw_store_u32(ev, 0, 8)
  raw_store_f64(ev, 32, px)
  raw_store_f64(ev, 40, py)
  raw_store_u32(ev, 28, prec ## u32)
  raw_store_f64(ev, 48, __mg_msg_f64_0(ns_ev, wvalue_bits("scrollingDeltaX")) * k)
  raw_store_f64(ev, 56, __mg_msg_f64_0(ns_ev, wvalue_bits("scrollingDeltaY")) * k)
  raw_store_u32(ev, 12, __gfx_mods_of(__mg_msg0(ns_ev, wvalue_bits("modifierFlags"))) ## u32)
  raw_store_u32(ev, 24, __gfx_phase_of(__mg_msg0(ns_ev, wvalue_bits("phase")), __mg_msg0(ns_ev, wvalue_bits("momentumPhase"))) ## u32)
  __gfx_push(gw, ev)

fn __gfx_cb_magnify(self_obj, cmd_sel, ns_ev) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_magnify", keep: true)
  gw = __gfx_get_gw_assoc(self_obj)
  if gw == 0
    return 0
  xy = stack_alloc(16)
  __gfx_event_point(self_obj, ns_ev, xy)
  ev = stack_alloc(192)
  __gfx_ev_clear(ev)
  raw_store_u32(ev, 0, 9)
  raw_store_f64(ev, 32, raw_load_f64(xy, 0))
  raw_store_f64(ev, 40, raw_load_f64(xy, 8))
  raw_store_f64(ev, 48, __mg_msg_f64_0(ns_ev, wvalue_bits("magnification")))
  raw_store_u32(ev, 12, __gfx_mods_of(__mg_msg0(ns_ev, wvalue_bits("modifierFlags"))) ## u32)
  raw_store_u32(ev, 24, __gfx_phase_of(__mg_msg0(ns_ev, wvalue_bits("phase")), 0) ## u32)
  __gfx_push(gw, ev)

fn __gfx_drag_urls(view, sender) (i64, i64) i64
  gw = __gfx_get_gw_assoc(view)
  if gw == 0 || (raw_load_i32(gw, 16) & 16) == 0
    return 0
  pb = __mg_msg0(sender, wvalue_bits("draggingPasteboard"))
  if pb == 0
    return 0
  cls_arr = __mg_msg1(__mg_cls(wvalue_bits("NSArray")), wvalue_bits("arrayWithObject:"), __mg_cls(wvalue_bits("NSURL")))
  opts = __mg_msg0(__mg_cls(wvalue_bits("NSMutableDictionary")), wvalue_bits("dictionary"))
  __mg_msg2(opts, wvalue_bits("setObject:forKey:"), __mg_msg1(__mg_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithBool:"), 1), __mg_nsstr_wv(wvalue_bits("NSPasteboardURLReadingFileURLsOnlyKey")))
  __mg_msg2(pb, wvalue_bits("readObjectsForClasses:options:"), cls_arr, opts)

fn __gfx_cb_drag_enter(self_obj, cmd_sel, sender) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_drag_enter", keep: true)
  if (__mg_msg0(sender, wvalue_bits("draggingSourceOperationMask")) & 1) == 0
    return 0
  urls = __gfx_drag_urls(self_obj, sender)
  (urls != 0 && __mg_msg0(urls, wvalue_bits("count")) > 0) ? 1 : 0

fn __gfx_cb_drag_perform(self_obj, cmd_sel, sender) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_drag_perform", keep: true)
  urls = __gfx_drag_urls(self_obj, sender)
  if urls == 0 || __mg_msg0(urls, wvalue_bits("count")) == 0
    return 0
  gw = __gfx_get_gw_assoc(self_obj)
  if gw == 0 || raw_load_u8(gw, 1) != 0 || (raw_load_i32(gw, 16) & 16) == 0
    return 0
  if (raw_load_i32(gw, 16) & 2) == 0
    __mg_msg0(raw_load_u64(gw, 32) ## i64, wvalue_bits("makeKeyWindow"))
  __gfx_activate_window(gw)
  __gfx_open_received(urls)
  1

fn __gfx_cb_win_should_close(self_obj, cmd_sel, sender) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_win_should_close", keep: true)
  gw = __gfx_get_gw_assoc(self_obj)
  if gw != 0 && (raw_load_i32(gw, 16) & 8) != 0
    raw_store_u32(gw, 172, 1)
    ev = stack_alloc(192)
    __gfx_ev_clear(ev)
    raw_store_u32(ev, 0, 11)
    __gfx_push(gw, ev)
    return 0
  1

fn __gfx_cb_win_will_close(self_obj, cmd_sel, note) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_win_will_close", keep: true)
  gw = __gfx_get_gw_assoc(self_obj)
  if gw != 0
    raw_store_u32(gw, 172, 1)
  0

fn __gfx_cb_win_did_resize(self_obj, cmd_sel, note) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_win_did_resize", keep: true)
  gw = __gfx_get_gw_assoc(self_obj)
  if gw != 0
    __gfx_fit_drawable(gw)
    __gfx_push_resize(gw)
    slot = raw_load_u64(gw, 368) ## i64
    if slot != 0 && __mg_msg0(raw_load_u64(gw, 48) ## i64, wvalue_bits("inLiveResize")) != 0
      # No recursive drawing from layout changes inside the callback.
      raw_store_u64(gw, 368, 0)
      w_closure_call_0(raw_load_u64(slot, 0) ## i64)
      raw_store_u64(gw, 368, slot ## u64)
  0

fn __gfx_cb_win_did_key(self_obj, cmd_sel, note) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_win_did_key", keep: true)
  gw = __gfx_get_gw_assoc(self_obj)
  if gw != 0
    __gfx_activate_window(gw)
    ev = stack_alloc(192)
    __gfx_ev_clear(ev)
    raw_store_u32(ev, 0, 13)
    raw_store_u64(ev, 88, 1)
    __gfx_push(gw, ev)
  0

fn __gfx_cb_win_resign_key(self_obj, cmd_sel, note) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_win_resign_key", keep: true)
  gw = __gfx_get_gw_assoc(self_obj)
  if gw != 0
    ev = stack_alloc(192)
    __gfx_ev_clear(ev)
    raw_store_u32(ev, 0, 13)
    raw_store_u64(ev, 88, 0)
    __gfx_push(gw, ev)
  0

fn __gfx_cb_menu_fire(self_obj, cmd_sel, sender) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_menu_fire", keep: true)
  gw = __gfx_menu_gw(__gfx_get_gw_assoc(self_obj))
  if gw == 0
    return 0
  ev = stack_alloc(192)
  __gfx_ev_clear(ev)
  raw_store_u32(ev, 0, 12)
  raw_store_u64(ev, 88, __mg_msg0(sender, wvalue_bits("tag")) ## u64)
  __gfx_push(gw, ev)

fn __gfx_cb_menu_quit(self_obj, cmd_sel, sender) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_menu_quit", keep: true)
  gw = __gfx_menu_gw(__gfx_get_gw_assoc(self_obj))
  if gw == 0
    return 0
  raw_store_u32(gw, 172, 1)
  ev = stack_alloc(192)
  __gfx_ev_clear(ev)
  raw_store_u32(ev, 0, 11)
  raw_store_u64(ev, 88, 1)
  __gfx_push(gw, ev)

fn __gfx_cb_menu_validate(self_obj, cmd_sel, item) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_menu_validate", keep: true)
  st = __mg_init_objc()
  ffi_call_i32_2(raw_load_u64(st, 16) ## i64, item, __mg_sel(wvalue_bits("isEnabled"))) != 0 ? 1 : 0

fn __gfx_cb_menu_pick(self_obj, cmd_sel, sender) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_menu_pick", keep: true)
  box = __gfx_get_gw_assoc(self_obj)
  if box != 0
    raw_store_u64(box, 0, __mg_msg0(sender, wvalue_bits("tag")) ## u64)
  0

fn __gfx_cb_app_term(self_obj, cmd_sel, app) (i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_app_term", keep: true)
  st = __mg_init_objc()
  mt = raw_load_u64(st, 376) ## i64
  if mt != 0 && __gfx_menu_gw(__gfx_get_gw_assoc(mt)) != 0
    __gfx_cb_menu_quit(mt, 0, 0)
    return 0
  1

fn __gfx_cb_app_open_urls(self_obj, cmd_sel, app, urls) (i64, i64, i64, i64) i64
  Tungsten.export!("__w_gfx_cb_app_open_urls", keep: true)
  __gfx_open_received(urls)
  0

fn __gfx_cb_synth_pb(self_obj, cmd_sel) (i64, i64) i64
  Tungsten.export!("__w_gfx_cb_synth_pb", keep: true)
  __gfx_get_gw_assoc(self_obj)

fn __gfx_cb_synth_mask(self_obj, cmd_sel) (i64, i64) i64
  Tungsten.export!("__w_gfx_cb_synth_mask", keep: true)
  1

fn __gfx_add_meth(cls, sel_wv, fptr, types_wv) (i64, i64, i64, i64) i64
  st = __mg_init_objc()
  ffi_call_i32_4(raw_load_u64(st, 56) ## i64, cls, __mg_sel(sel_wv), fptr, __mg_cstr_wv(types_wv))

fn __gfx_fp_yes() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_yes to i64)
  IR

fn __gfx_fp_yes_1() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_yes_1 to i64)
  IR

fn __gfx_fp_mouse_entered() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_mouse_entered to i64)
  IR

fn __gfx_fp_mouse_exited() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_mouse_exited to i64)
  IR

fn __gfx_fp_mouse_moved() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_mouse_moved to i64)
  IR

fn __gfx_fp_mouse_drag() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_mouse_drag to i64)
  IR

fn __gfx_fp_rmouse_drag() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_rmouse_drag to i64)
  IR

fn __gfx_fp_omouse_drag() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_omouse_drag to i64)
  IR

fn __gfx_fp_mouse_down() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_mouse_down to i64)
  IR

fn __gfx_fp_mouse_up() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_mouse_up to i64)
  IR

fn __gfx_fp_rmouse_down() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_rmouse_down to i64)
  IR

fn __gfx_fp_rmouse_up() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_rmouse_up to i64)
  IR

fn __gfx_fp_omouse_down() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_omouse_down to i64)
  IR

fn __gfx_fp_omouse_up() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_omouse_up to i64)
  IR

fn __gfx_fp_key_down() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_key_down to i64)
  IR

fn __gfx_fp_key_up() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_key_up to i64)
  IR

fn __gfx_fp_flags_changed() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_flags_changed to i64)
  IR

fn __gfx_fp_scroll() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_scroll to i64)
  IR

fn __gfx_fp_magnify() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_magnify to i64)
  IR

fn __gfx_fp_drag_enter() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_drag_enter to i64)
  IR

fn __gfx_fp_drag_perform() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_drag_perform to i64)
  IR

fn __gfx_fp_win_should_close() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_win_should_close to i64)
  IR

fn __gfx_fp_win_will_close() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_win_will_close to i64)
  IR

fn __gfx_fp_win_did_resize() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_win_did_resize to i64)
  IR

fn __gfx_fp_win_did_key() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_win_did_key to i64)
  IR

fn __gfx_fp_win_resign_key() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_win_resign_key to i64)
  IR

fn __gfx_fp_menu_fire() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_menu_fire to i64)
  IR

fn __gfx_fp_menu_quit() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_menu_quit to i64)
  IR

fn __gfx_fp_menu_validate() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_menu_validate to i64)
  IR

fn __gfx_fp_menu_pick() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_menu_pick to i64)
  IR

fn __gfx_fp_app_term() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_app_term to i64)
  IR

fn __gfx_fp_app_open_urls() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_app_open_urls to i64)
  IR

fn __gfx_fp_synth_pb() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_synth_pb to i64)
  IR

fn __gfx_fp_synth_mask() () i64
  ll <<~IR
    entry:
      ret i64 ptrtoint (ptr @__w_gfx_cb_synth_mask to i64)
  IR

fn __gfx_register_classes() () i64
  st = __mg_init_objc()
  if raw_load_u64(st, 392) != 0
    return 0
  __mg_appkit_fw()
  __mg_quartzcore_fw()
  __mg_metal_fw()
  __mg_cg_fw()
  alloc_pair = raw_load_u64(st, 40) ## i64
  reg_pair = raw_load_u64(st, 48) ## i64

  vcls = __mg_cls(wvalue_bits("TungstenView"))
  if vcls == 0
    vcls = ffi_call_3(alloc_pair, __mg_cls(wvalue_bits("NSView")), __mg_cstr_wv(wvalue_bits("TungstenView")), 0)
    __gfx_add_meth(vcls, wvalue_bits("acceptsFirstResponder"), __gfx_fp_yes(), wvalue_bits("c@:"))
    __gfx_add_meth(vcls, wvalue_bits("canBecomeKeyView"), __gfx_fp_yes(), wvalue_bits("c@:"))
    __gfx_add_meth(vcls, wvalue_bits("wantsUpdateLayer"), __gfx_fp_yes(), wvalue_bits("c@:"))
    __gfx_add_meth(vcls, wvalue_bits("acceptsFirstMouse:"), __gfx_fp_yes_1(), wvalue_bits("c@:@"))
    __gfx_add_meth(vcls, wvalue_bits("mouseEntered:"), __gfx_fp_mouse_entered(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("mouseExited:"), __gfx_fp_mouse_exited(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("mouseMoved:"), __gfx_fp_mouse_moved(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("mouseDragged:"), __gfx_fp_mouse_drag(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("rightMouseDragged:"), __gfx_fp_rmouse_drag(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("otherMouseDragged:"), __gfx_fp_omouse_drag(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("mouseDown:"), __gfx_fp_mouse_down(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("mouseUp:"), __gfx_fp_mouse_up(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("rightMouseDown:"), __gfx_fp_rmouse_down(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("rightMouseUp:"), __gfx_fp_rmouse_up(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("otherMouseDown:"), __gfx_fp_omouse_down(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("otherMouseUp:"), __gfx_fp_omouse_up(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("keyDown:"), __gfx_fp_key_down(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("keyUp:"), __gfx_fp_key_up(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("flagsChanged:"), __gfx_fp_flags_changed(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("scrollWheel:"), __gfx_fp_scroll(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("magnifyWithEvent:"), __gfx_fp_magnify(), wvalue_bits("v@:@"))
    __gfx_add_meth(vcls, wvalue_bits("draggingEntered:"), __gfx_fp_drag_enter(), wvalue_bits("Q@:@"))
    __gfx_add_meth(vcls, wvalue_bits("draggingUpdated:"), __gfx_fp_drag_enter(), wvalue_bits("Q@:@"))
    __gfx_add_meth(vcls, wvalue_bits("prepareForDragOperation:"), __gfx_fp_drag_enter(), wvalue_bits("c@:@"))
    __gfx_add_meth(vcls, wvalue_bits("performDragOperation:"), __gfx_fp_drag_perform(), wvalue_bits("c@:@"))
    ffi_call_1(reg_pair, vcls)

  dcls = __mg_cls(wvalue_bits("TungstenWindowDelegate"))
  if dcls == 0
    dcls = ffi_call_3(alloc_pair, __mg_cls(wvalue_bits("NSObject")), __mg_cstr_wv(wvalue_bits("TungstenWindowDelegate")), 0)
    __gfx_add_meth(dcls, wvalue_bits("windowShouldClose:"), __gfx_fp_win_should_close(), wvalue_bits("c@:@"))
    __gfx_add_meth(dcls, wvalue_bits("windowWillClose:"), __gfx_fp_win_will_close(), wvalue_bits("v@:@"))
    __gfx_add_meth(dcls, wvalue_bits("windowDidResize:"), __gfx_fp_win_did_resize(), wvalue_bits("v@:@"))
    __gfx_add_meth(dcls, wvalue_bits("windowDidChangeBackingProperties:"), __gfx_fp_win_did_resize(), wvalue_bits("v@:@"))
    __gfx_add_meth(dcls, wvalue_bits("windowDidBecomeKey:"), __gfx_fp_win_did_key(), wvalue_bits("v@:@"))
    __gfx_add_meth(dcls, wvalue_bits("windowDidResignKey:"), __gfx_fp_win_resign_key(), wvalue_bits("v@:@"))
    ffi_call_1(reg_pair, dcls)

  mcls = __mg_cls(wvalue_bits("TungstenMenuTarget"))
  if mcls == 0
    mcls = ffi_call_3(alloc_pair, __mg_cls(wvalue_bits("NSObject")), __mg_cstr_wv(wvalue_bits("TungstenMenuTarget")), 0)
    __gfx_add_meth(mcls, wvalue_bits("fire:"), __gfx_fp_menu_fire(), wvalue_bits("v@:@"))
    __gfx_add_meth(mcls, wvalue_bits("quit:"), __gfx_fp_menu_quit(), wvalue_bits("v@:@"))
    __gfx_add_meth(mcls, wvalue_bits("validateMenuItem:"), __gfx_fp_menu_validate(), wvalue_bits("c@:@"))
    ffi_call_1(reg_pair, mcls)

  pcls = __mg_cls(wvalue_bits("TungstenMenuPick"))
  if pcls == 0
    pcls = ffi_call_3(alloc_pair, __mg_cls(wvalue_bits("NSObject")), __mg_cstr_wv(wvalue_bits("TungstenMenuPick")), 0)
    __gfx_add_meth(pcls, wvalue_bits("pick:"), __gfx_fp_menu_pick(), wvalue_bits("v@:@"))
    ffi_call_1(reg_pair, pcls)

  acls = __mg_cls(wvalue_bits("TungstenAppDelegate"))
  if acls == 0
    acls = ffi_call_3(alloc_pair, __mg_cls(wvalue_bits("NSObject")), __mg_cstr_wv(wvalue_bits("TungstenAppDelegate")), 0)
    __gfx_add_meth(acls, wvalue_bits("applicationShouldTerminate:"), __gfx_fp_app_term(), wvalue_bits("Q@:@"))
    __gfx_add_meth(acls, wvalue_bits("application:openURLs:"), __gfx_fp_app_open_urls(), wvalue_bits("v@:@@"))
    ffi_call_1(reg_pair, acls)

  scls = __mg_cls(wvalue_bits("TungstenSyntheticFileDrag"))
  if scls == 0
    scls = ffi_call_3(alloc_pair, __mg_cls(wvalue_bits("NSObject")), __mg_cstr_wv(wvalue_bits("TungstenSyntheticFileDrag")), 0)
    __gfx_add_meth(scls, wvalue_bits("draggingPasteboard"), __gfx_fp_synth_pb(), wvalue_bits("@@:"))
    __gfx_add_meth(scls, wvalue_bits("draggingSourceOperationMask"), __gfx_fp_synth_mask(), wvalue_bits("Q@:"))
    ffi_call_1(reg_pair, scls)

  raw_store_u64(st, 392, 1)
  0

fn __gfx_install_app_delegate() () i64
  __gfx_register_classes()
  st = __mg_init_objc()
  nsapp = __mg_msg0(__mg_cls(wvalue_bits("NSApplication")), wvalue_bits("sharedApplication"))
  if raw_load_u64(st, 384) == 0 && __mg_msg0(nsapp, wvalue_bits("delegate")) == 0
    ad = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("TungstenAppDelegate")), wvalue_bits("alloc")), wvalue_bits("init"))
    raw_store_u64(st, 384, ad ## u64)
    __mg_msg1(nsapp, wvalue_bits("setDelegate:"), ad)
  0

fn __gfx_ensure_app_visible(visible) (i64) i64
  __gfx_register_classes()
  st = __mg_init_objc()
  nsapp = __mg_msg0(__mg_cls(wvalue_bits("NSApplication")), wvalue_bits("sharedApplication"))
  if raw_load_u64(st, 320) == 0
    raw_store_u64(st, 320, 1)
    # NSApplicationActivationPolicyRegular = 0, Accessory = 1
    __mg_msg1(nsapp, wvalue_bits("setActivationPolicy:"), visible != 0 ? 0 : 1)
    __gfx_install_app_delegate()
    __mg_msg0(nsapp, wvalue_bits("finishLaunching"))
    raw_store_u64(st, 328, (visible != 0 ? 1 : 0) ## u64)
    if visible != 0
      __mg_msg1(nsapp, wvalue_bits("activateIgnoringOtherApps:"), 1)
    return 0
  if visible != 0 && raw_load_u64(st, 328) == 0
    raw_store_u64(st, 328, 1)
    __mg_msg1(nsapp, wvalue_bits("setActivationPolicy:"), 0)
    __mg_msg1(nsapp, wvalue_bits("activateIgnoringOtherApps:"), 1)
  0

fn __gfx_open_impl(device_v, title_v, w, h, flags, who_wv) (i64, i64, i64, i64, i64, i64) i64
  if __mg_is_macos() == 0
    __mg_raise_msg(who_wv)
  dev = __mtl_dev_arg(device_v, w_str_concat(who_wv, wvalue_bits(": first arg must be a Metal device")))
  if w <= 0 || h <= 0
    __mg_raise_msg(w_str_concat(who_wv, wvalue_bits(": width/height must be positive")))
  __gfx_register_classes()
  __gfx_require_main(who_wv)
  __gfx_ensure_app_visible((flags & 2) == 0 ? 1 : 0)
  gw = __mg_alloc_typed(400, 25)
  raw_store_u32(gw, 8, w ## u32)
  raw_store_u32(gw, 12, h ## u32)
  raw_store_u32(gw, 16, flags ## u32)
  raw_store_f64(gw, 24, ~1.0)
  __mg_msg0(dev, wvalue_bits("retain"))
  raw_store_u64(gw, 64, dev ## u64)
  raw_store_u64(gw, 336, raw_calloc(1024, 192) ## u64)
  raw_store_u64(gw, 344, raw_calloc(1, 192) ## u64)
  raw_store_u64(gw, 352, raw_calloc(1, 256) ## u64)
  raw_store_u64(gw, 360, raw_calloc(1024, 160) ## u64)

  pool = __mg_pool_push()
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  style = 15 ## i64
  if (flags & 32) != 0
    style = style | 32768
  win_alloc = __mg_msg0(__mg_cls(wvalue_bits("NSWindow")), wvalue_bits("alloc"))
  win = ffi_call_2i_4d_3i(msg_fp, win_alloc, __mg_sel(wvalue_bits("initWithContentRect:styleMask:backing:defer:")), raw_f64_to_bits(~0.0), raw_f64_to_bits(~0.0), raw_f64_to_bits(w ## f64), raw_f64_to_bits(h ## f64), style, 2, 0)
  __mg_msg1(win, wvalue_bits("setTitle:"), __mg_nsstr_or(title_v, wvalue_bits("Tungsten")))
  if (flags & 32) != 0
    __mg_msg1(win, wvalue_bits("setTitlebarAppearsTransparent:"), 1)
    __mg_msg1(win, wvalue_bits("setTitleVisibility:"), 1)
    tb = __mg_msg1(__mg_msg0(__mg_cls(wvalue_bits("NSToolbar")), wvalue_bits("alloc")), wvalue_bits("initWithIdentifier:"), __mg_nsstr_wv(wvalue_bits("TungstenUnifiedToolbar")))
    __mg_msg1(win, wvalue_bits("setToolbar:"), tb)
    __mg_msg0(tb, wvalue_bits("release"))
    if __mg_responds(win, wvalue_bits("setToolbarStyle:")) != 0
      __mg_msg1(win, wvalue_bits("setToolbarStyle:"), 4)
  __mg_msg0(win, wvalue_bits("center"))
  __mg_msg1(win, wvalue_bits("setReleasedWhenClosed:"), 0)

  layer = __mg_msg0(__mg_cls(wvalue_bits("CAMetalLayer")), wvalue_bits("layer"))
  __mg_msg1(layer, wvalue_bits("setDevice:"), dev)
  # MTLPixelFormatBGRA8Unorm = 80, RGBA8Unorm = 70
  __mg_msg1(layer, wvalue_bits("setPixelFormat:"), (flags & 4) != 0 ? 80 : 70)
  __mg_msg1(layer, wvalue_bits("setFramebufferOnly:"), 0)
  cg = __mg_cg_fw()
  srgb_sym = dlsym(cg, __mg_cstr_wv(wvalue_bits("kCGColorSpaceSRGB")))
  if srgb_sym != 0
    cs = ffi_call_1(dlsym(cg, __mg_cstr_wv(wvalue_bits("CGColorSpaceCreateWithName"))), raw_load_u64(srgb_sym, 0) ## i64)
    __mg_msg1(layer, wvalue_bits("setColorspace:"), cs)
    ffi_call_1(dlsym(cg, __mg_cstr_wv(wvalue_bits("CGColorSpaceRelease"))), cs)
  ffi_call_2i_2d(msg_fp, layer, __mg_sel(wvalue_bits("setDrawableSize:")), raw_f64_to_bits(w ## f64), raw_f64_to_bits(h ## f64))
  __mg_msg1(layer, wvalue_bits("setOpaque:"), 1)
  __mg_msg1(layer, wvalue_bits("setContentsGravity:"), __mg_nsstr_wv(wvalue_bits("topLeft")))
  acts = __mg_msg0(__mg_cls(wvalue_bits("NSMutableDictionary")), wvalue_bits("dictionary"))
  nsnull = __mg_msg0(__mg_cls(wvalue_bits("NSNull")), wvalue_bits("null"))
  __mg_msg2(acts, wvalue_bits("setObject:forKey:"), nsnull, __mg_nsstr_wv(wvalue_bits("bounds")))
  __mg_msg2(acts, wvalue_bits("setObject:forKey:"), nsnull, __mg_nsstr_wv(wvalue_bits("position")))
  __mg_msg2(acts, wvalue_bits("setObject:forKey:"), nsnull, __mg_nsstr_wv(wvalue_bits("contents")))
  __mg_msg1(layer, wvalue_bits("setActions:"), acts)

  valloc = __mg_msg0(__mg_cls(wvalue_bits("TungstenView")), wvalue_bits("alloc"))
  view = ffi_call_2i_4d(msg_fp, valloc, __mg_sel(wvalue_bits("initWithFrame:")), raw_f64_to_bits(~0.0), raw_f64_to_bits(~0.0), raw_f64_to_bits(w ## f64), raw_f64_to_bits(h ## f64))
  __gfx_set_gw_assoc(view, gw)
  if (flags & 16) != 0
    ft_arr = __mg_msg1(__mg_cls(wvalue_bits("NSArray")), wvalue_bits("arrayWithObject:"), __mg_nsstr_wv(wvalue_bits("public.file-url")))
    __mg_msg1(view, wvalue_bits("registerForDraggedTypes:"), ft_arr)
  __mg_msg1(view, wvalue_bits("setWantsLayer:"), 1)
  __mg_msg1(view, wvalue_bits("setLayer:"), layer)

  del = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("TungstenWindowDelegate")), wvalue_bits("alloc")), wvalue_bits("init"))
  __gfx_set_gw_assoc(del, gw)
  __mg_msg1(win, wvalue_bits("setDelegate:"), del)
  __mg_msg1(win, wvalue_bits("setContentView:"), view)
  __mg_msg1(win, wvalue_bits("setAcceptsMouseMovedEvents:"), 1)
  __mg_msg1(win, wvalue_bits("makeFirstResponder:"), view)
  if (flags & 2) == 0
    __mg_msg1(win, wvalue_bits("makeKeyAndOrderFront:"), 0)

  __mg_msg0(layer, wvalue_bits("retain"))
  raw_store_u64(gw, 32, win ## u64)
  raw_store_u64(gw, 40, layer ## u64)
  raw_store_u64(gw, 48, view ## u64)
  raw_store_u64(gw, 56, del ## u64)

  __gfx_fit_drawable(gw)
  opw = raw_load_u64(st, 344) ## i64
  if opw == 0 || raw_load_u8(opw, 1) != 0
    raw_store_u64(st, 344, gw ## u64)
  __gfx_open_flush()

  q = __mg_msg0(dev, wvalue_bits("newCommandQueue"))
  if q == 0
    __mg_pool_pop(pool)
    __mg_raise_msg(w_str_concat(who_wv, wvalue_bits(": could not create Metal command queue")))
  raw_store_u64(gw, 72, q ## u64)
  __mg_pool_pop(pool)
  gw

fn w_gfx_window_new(device_v, title_v, width_v, height_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_window_new")
  __gfx_open_impl(device_v, title_v, __mg_int(width_v), __mg_int(height_v), 0, wvalue_bits("gfx.window_new"))

fn w_gfx_window_open(device_v, title_v, width_v, height_v, flags_v) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_window_open")
  __gfx_open_impl(device_v, title_v, __mg_num(width_v) ## i64, __mg_num(height_v) ## i64, __mg_int(flags_v), wvalue_bits("gfx.window_open"))

fn __gfx_pump(wait_seconds, gw, redraw) (f64, i64, i64) i64
  # The collector scans our stack, not the native window. Keep the
  # closure rooted here even while waiting for the first event.
  slot = stack_alloc(8)
  raw_store_u64(slot, 0, redraw ## u64)
  pool = __mg_pool_push()
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  nsapp = __mg_msg0(__mg_cls(wvalue_bits("NSApplication")), wvalue_bits("sharedApplication"))
  date_cls = __mg_cls(wvalue_bits("NSDate"))
  until_d = wait_seconds > ~0.0 ? ffi_call_2i_1d(msg_fp, date_cls, __mg_sel(wvalue_bits("dateWithTimeIntervalSinceNow:")), raw_f64_to_bits(wait_seconds)) : __mg_msg0(date_cls, wvalue_bits("distantPast"))
  mode = __mg_nsstr_wv(wvalue_bits("kCFRunLoopDefaultMode"))
  fnd = raw_load_u64(st, 120) ## i64
  msym = dlsym(fnd, __mg_cstr_wv(wvalue_bits("NSDefaultRunLoopMode")))
  if msym != 0
    mode = raw_load_u64(msym, 0) ## i64
  sel_next = __mg_sel(wvalue_bits("nextEventMatchingMask:untilDate:inMode:dequeue:"))
  first_wait = wait_seconds > ~0.0 ? 1 : 0
  while 1 == 1
    gc_blk = first_wait != 0 ? __rt_gc_blocking_enter() : 0
    ev = ffi_call_6(msg_fp, nsapp, sel_next, -1, until_d, mode, 1)
    __rt_gc_blocking_leave(gc_blk)
    first_wait = 0
    if ev == 0
      __mg_pool_pop(pool)
      return 0
    if redraw != 0
      raw_store_u64(gw, 368, slot ## u64)
    __mg_msg1(nsapp, wvalue_bits("sendEvent:"), ev)
    if redraw != 0
      raw_store_u64(gw, 368, 0)
    until_d = __mg_msg0(date_cls, wvalue_bits("distantPast"))
  0

fn w_gfx_poll(window_v) (i64) i64
  Tungsten.export!("w_gfx_poll")
  __gfx_win_arg(window_v, wvalue_bits("gfx.poll: not a window"))
  __gfx_require_main(wvalue_bits("gfx.poll"))
  __gfx_pump(~0.0, 0, 0)
  0

fn w_gfx_wait(window_v, seconds_v) (i64, i64) i64
  Tungsten.export!("w_gfx_wait")
  __gfx_wait_with_redraw(window_v, seconds_v, 0)

fn w_gfx_wait_resize(window_v, seconds_v, redraw) (i64, i64, i64) i64
  Tungsten.export!("w_gfx_wait_resize")
  __gfx_wait_with_redraw(window_v, seconds_v, __wv_is_closure?(redraw) ? redraw : 0)

fn __gfx_wait_with_redraw(window_v, seconds_v, redraw) (i64, i64, i64) i64
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.wait: not a window"))
  __gfx_require_main(wvalue_bits("gfx.wait"))
  s = __mg_num(seconds_v)
  if raw_load_i32(gw, 128) > 0
    s = ~0.0
  __gfx_pump(s, gw, redraw)
  __wv_box_int(raw_load_i32(gw, 128) ## i64)

fn w_gfx_next_event(window_v) (i64) i64
  Tungsten.export!("w_gfx_next_event")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.next_event: not a window"))
  cur = raw_load_u64(gw, 344) ## i64
  qcount = raw_load_i32(gw, 128) ## i64
  if qcount == 0
    __gfx_ev_clear(cur)
    return __wv_box_int(0)
  qhead = raw_load_i32(gw, 124) ## i64
  qbuf = raw_load_u64(gw, 336) ## i64
  raw_memcpy(cur, qbuf + qhead * 192, 192)
  raw_store_u32(gw, 124, ((qhead + 1) & 1023) ## u32)
  raw_store_u32(gw, 128, (qcount - 1) ## u32)
  __wv_box_int(raw_load_i32(cur, 0) ## i64)

fn w_gfx_event_field(window_v, field_v) (i64, i64) i64
  Tungsten.export!("w_gfx_event_field")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.event_field: not a window"))
  cur = raw_load_u64(gw, 344) ## i64
  f = __mg_int(field_v)
  if f == 0
    return __wv_box_int(raw_load_i32(cur, 0) ## i64)
  if f == 1
    return w_float(raw_load_f64(cur, 32))
  if f == 2
    return w_float(raw_load_f64(cur, 40))
  if f == 3
    return w_float(raw_load_f64(cur, 48))
  if f == 4
    return w_float(raw_load_f64(cur, 56))
  if f == 5
    return __wv_box_int(raw_load_i32(cur, 4) ## i64)
  if f == 6
    return __wv_box_int(raw_load_i32(cur, 8) ## i64)
  if f == 7
    return __wv_box_int(raw_load_i32(cur, 12) ## i64)
  if f == 8
    return __wv_box_int(raw_load_i32(cur, 16) ## i64)
  if f == 9
    return __wv_box_int(raw_load_i32(cur, 20) ## i64)
  if f == 10
    return __wv_box_int(raw_load_i32(cur, 24) ## i64)
  if f == 11
    return __wv_box_int(raw_load_i32(cur, 28) ## i64)
  if f == 12
    return w_float(raw_load_f64(cur, 64))
  if f == 13
    return w_float(raw_load_f64(cur, 72))
  if f == 14
    return w_float(raw_load_f64(cur, 80))
  if f == 15
    return __wv_box_int(raw_load_i64(cur, 88))
  __mg_raise_msg(wvalue_bits("gfx.event_field: unknown field"))

fn w_gfx_event_text(window_v) (i64) i64
  Tungsten.export!("w_gfx_event_text")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.event_text: not a window"))
  cur = raw_load_u64(gw, 344) ## i64
  w_string(cur + 96)

fn w_gfx_event_path(window_v) (i64) i64
  Tungsten.export!("w_gfx_event_path")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.event_path: not a window"))
  cur = raw_load_u64(gw, 344) ## i64
  if raw_load_i32(cur, 0) != 15
    return wvalue_bits("")
  st = __mg_init_objc()
  paths = raw_load_u64(st, 352) ## i64
  id = raw_load_i64(cur, 88)
  if paths == 0 || id < 0 || id >= __mg_msg0(paths, wvalue_bits("count"))
    return wvalue_bits("")
  __mg_wv_from_nsstr(__mg_msg1(paths, wvalue_bits("objectAtIndex:"), id))

fn w_gfx_key_down(window_v, keycode_v) (i64, i64) i64
  Tungsten.export!("w_gfx_key_down")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.key_down: not a window"))
  code = __mg_int(keycode_v)
  if code >= 0 && code < 256 && raw_load_u8(raw_load_u64(gw, 352) ## i64, code) != 0
    return 2
  1

fn w_gfx_mouse_dx(window_v) (i64) i64
  Tungsten.export!("w_gfx_mouse_dx")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.mouse_dx: not a window"))
  d = raw_load_f64(gw, 136)
  raw_store_f64(gw, 136, ~0.0)
  w_float(d)

fn w_gfx_mouse_dy(window_v) (i64) i64
  Tungsten.export!("w_gfx_mouse_dy")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.mouse_dy: not a window"))
  d = raw_load_f64(gw, 144)
  raw_store_f64(gw, 144, ~0.0)
  w_float(d)

fn w_gfx_should_close(window_v) (i64) i64
  Tungsten.export!("w_gfx_should_close")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.should_close: not a window"))
  raw_load_i32(gw, 172) != 0 ? 2 : 1

fn w_gfx_set_mouse_capture(window_v, on_v) (i64, i64) i64
  Tungsten.export!("w_gfx_set_mouse_capture")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.set_mouse_capture: not a window"))
  __gfx_require_main(wvalue_bits("gfx.set_mouse_capture"))
  on = __mg_int(on_v) != 0 ? 1 : 0
  if on == (raw_load_u8(gw, 2) ## i64)
    return 0
  raw_store_u8(gw, 2, on ## u8)
  cg = __mg_cg_fw()
  md = ffi_call_i32_0(dlsym(cg, __mg_cstr_wv(wvalue_bits("CGMainDisplayID"))))
  if on != 0
    ffi_call_i32_1(dlsym(cg, __mg_cstr_wv(wvalue_bits("CGDisplayHideCursor"))), md)
    ffi_call_i32_1(dlsym(cg, __mg_cstr_wv(wvalue_bits("CGAssociateMouseAndMouseCursorPosition"))), 0)
  else
    ffi_call_i32_1(dlsym(cg, __mg_cstr_wv(wvalue_bits("CGAssociateMouseAndMouseCursorPosition"))), 1)
    ffi_call_i32_1(dlsym(cg, __mg_cstr_wv(wvalue_bits("CGDisplayShowCursor"))), md)
  0

fn w_gfx_metric(window_v, which_v) (i64, i64) i64
  Tungsten.export!("w_gfx_metric")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.metric: not a window"))
  w = __mg_int(which_v)
  if w == 0
    return __wv_box_int(raw_load_i32(gw, 8) ## i64)
  if w == 1
    return __wv_box_int(raw_load_i32(gw, 12) ## i64)
  b = stack_alloc(32)
  __gfx_view_bounds(raw_load_u64(gw, 48) ## i64, b)
  if w == 2
    return w_float(raw_load_f64(b, 16))
  if w == 3
    return w_float(raw_load_f64(b, 24))
  if w == 4
    return w_float((raw_load_i32(gw, 16) & 1) != 0 ? raw_load_f64(gw, 24) : ~1.0)
  __mg_raise_msg(wvalue_bits("gfx.metric: unknown metric"))

fn w_gfx_set_title(window_v, title_v) (i64, i64) i64
  Tungsten.export!("w_gfx_set_title")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.set_title: not a window"))
  __gfx_require_main(wvalue_bits("gfx.set_title"))
  pool = __mg_pool_push()
  __mg_msg1(raw_load_u64(gw, 32) ## i64, wvalue_bits("setTitle:"), __mg_nsstr_or(title_v, wvalue_bits("Tungsten")))
  __mg_pool_pop(pool)
  0

fn w_gfx_window_drag(window_v) (i64) i64
  Tungsten.export!("w_gfx_window_drag")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.window_drag: not a window"))
  __gfx_require_main(wvalue_bits("gfx.window_drag"))
  if raw_load_u8(gw, 1) != 0
    return 0
  ev = raw_load_u64(gw, 192) ## i64
  if ev != 0
    __mg_msg1(raw_load_u64(gw, 32) ## i64, wvalue_bits("performWindowDragWithEvent:"), ev)
  0

fn w_gfx_window_zoom(window_v) (i64) i64
  Tungsten.export!("w_gfx_window_zoom")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.window_zoom: not a window"))
  __gfx_require_main(wvalue_bits("gfx.window_zoom"))
  if raw_load_u8(gw, 1) == 0
    __mg_msg1(raw_load_u64(gw, 32) ## i64, wvalue_bits("performZoom:"), 0)
  0

fn w_gfx_fit_full_height(window_v) (i64) i64
  Tungsten.export!("w_gfx_fit_full_height")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.fit_full_height: not a window"))
  __gfx_require_main(wvalue_bits("gfx.fit_full_height"))
  if raw_load_u8(gw, 1) != 0 || (raw_load_i32(gw, 16) & 2) != 0
    return 0
  win = raw_load_u64(gw, 32) ## i64
  scr = __mg_msg0(win, wvalue_bits("screen"))
  if scr == 0
    scr = __mg_msg0(__mg_cls(wvalue_bits("NSScreen")), wvalue_bits("mainScreen"))
  if scr == 0
    return 0
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  vf = stack_alloc(32)
  cur = stack_alloc(32)
  __mg_msg0_rect4d(scr, wvalue_bits("visibleFrame"), vf)
  __mg_msg0_rect4d(win, wvalue_bits("frame"), cur)
  vw = raw_load_f64(vf, 16)
  cw = raw_load_f64(cur, 16)
  w = cw > vw ? vw : cw
  x = raw_load_f64(vf, 0) + (((vw - w) * ~0.5).floor() ## i64)
  ffi_call_2i_4d_1i(msg_fp, win, __mg_sel(wvalue_bits("setFrame:display:")), raw_f64_to_bits(x), raw_load_u64(vf, 8) ## i64, raw_f64_to_bits(w), raw_load_u64(vf, 24) ## i64, 1)
  __gfx_fit_drawable(gw)
  __gfx_push_resize(gw)
  0

fn w_gfx_focus(window_v) (i64) i64
  Tungsten.export!("w_gfx_focus")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.focus: not a window"))
  __gfx_require_main(wvalue_bits("gfx.focus"))
  if raw_load_u8(gw, 1) != 0
    return 0
  __gfx_activate_window(gw)
  if (raw_load_i32(gw, 16) & 2) == 0
    __mg_msg1(raw_load_u64(gw, 32) ## i64, wvalue_bits("makeKeyAndOrderFront:"), 0)
  else
    ev = stack_alloc(192)
    __gfx_ev_clear(ev)
    raw_store_u32(ev, 0, 13)
    raw_store_u64(ev, 88, 1)
    __gfx_push(gw, ev)
  0

fn w_gfx_set_size(window_v, width_v, height_v) (i64, i64, i64) i64
  Tungsten.export!("w_gfx_set_size")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.set_size: not a window"))
  __gfx_require_main(wvalue_bits("gfx.set_size"))
  w = __mg_num(width_v)
  h = __mg_num(height_v)
  if w < ~1.0 || h < ~1.0
    __mg_raise_msg(wvalue_bits("gfx.set_size: width/height must be positive"))
  st = __mg_init_objc()
  ffi_call_2i_2d(raw_load_u64(st, 16) ## i64, raw_load_u64(gw, 32) ## i64, __mg_sel(wvalue_bits("setContentSize:")), raw_f64_to_bits(w), raw_f64_to_bits(h))
  if (raw_load_i32(gw, 16) & 2) != 0
    __gfx_fit_drawable(gw)
    __gfx_push_resize(gw)
  0

fn w_gfx_set_cursor(window_v, kind_v) (i64, i64) i64
  Tungsten.export!("w_gfx_set_cursor")
  __gfx_win_arg(window_v, wvalue_bits("gfx.set_cursor: not a window"))
  __gfx_require_main(wvalue_bits("gfx.set_cursor"))
  cls = __mg_cls(wvalue_bits("NSCursor"))
  k = __mg_int(kind_v)
  sel = wvalue_bits("arrowCursor")
  if k == 1
    sel = wvalue_bits("IBeamCursor")
  elsif k == 2
    sel = wvalue_bits("pointingHandCursor")
  elsif k == 3
    sel = wvalue_bits("openHandCursor")
  elsif k == 4
    sel = wvalue_bits("closedHandCursor")
  elsif k == 5
    sel = wvalue_bits("crosshairCursor")
  elsif k == 6
    sel = wvalue_bits("resizeLeftRightCursor")
  elsif k == 7
    sel = wvalue_bits("resizeUpDownCursor")
  c = __mg_msg0(cls, sel)
  if c != 0
    __mg_msg0(c, wvalue_bits("set"))
  0

fn __gfx_surf_release_slot(slot_ptr) (i64) i64
  st = __mg_init_objc()
  cf = raw_load_u64(st, 112) ## i64
  f_rel = dlsym(cf, __mg_cstr_wv(wvalue_bits("CFRelease")))
  r0 = raw_load_u64(slot_ptr, 40) ## i64
  r1 = raw_load_u64(slot_ptr, 48) ## i64
  r2 = raw_load_u64(slot_ptr, 56) ## i64
  if r0 != 0
    ffi_call_1(f_rel, r0)
    raw_store_u64(slot_ptr, 40, 0)
  if r1 != 0
    ffi_call_1(f_rel, r1)
    raw_store_u64(slot_ptr, 48, 0)
  if r2 != 0
    ffi_call_1(f_rel, r2)
    raw_store_u64(slot_ptr, 56, 0)
  0

fn w_gfx_close(window_v) (i64) i64
  Tungsten.export!("w_gfx_close")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.close: not a window"))
  __gfx_require_main(wvalue_bits("gfx.close"))
  if raw_load_u8(gw, 1) != 0
    return 0
  raw_store_u8(gw, 1, 1)
  __gfx_retarget_closed(gw)
  fv = raw_load_u64(gw, 112) ## i64
  if fv != 0
    __mg_msg0(fv, wvalue_bits("release"))
    raw_store_u64(gw, 112, 0)
  pa = raw_load_u64(gw, 80) ## i64
  if pa != 0
    raw_free(pa)
    raw_store_u64(gw, 80, 0)
  pt = raw_load_u64(gw, 104) ## i64
  if pt != 0
    raw_free(pt)
    raw_store_u64(gw, 104, 0)
  raw_store_u32(gw, 172, 1)
  ttbl = raw_load_u64(gw, 360) ## i64
  i = 0 ## i64
  while i < 1024
    sp = ttbl + i * 160
    t0 = raw_load_u64(sp, 0) ## i64
    t1 = raw_load_u64(sp, 8) ## i64
    t2 = raw_load_u64(sp, 16) ## i64
    if t0 != 0
      __mg_msg0(t0, wvalue_bits("release"))
      raw_store_u64(sp, 0, 0)
    if t1 != 0
      __mg_msg0(t1, wvalue_bits("release"))
      raw_store_u64(sp, 8, 0)
    if t2 != 0
      __mg_msg0(t2, wvalue_bits("release"))
      raw_store_u64(sp, 16, 0)
    __gfx_surf_release_slot(sp)
    i += 1
  cvc = raw_load_u64(gw, 248) ## i64
  if cvc != 0
    st = __mg_init_objc()
    ffi_call_1(dlsym(raw_load_u64(st, 112) ## i64, __mg_cstr_wv(wvalue_bits("CFRelease"))), cvc)
    raw_store_u64(gw, 248, 0)
  win = raw_load_u64(gw, 32) ## i64
  __mg_msg1(win, wvalue_bits("setDelegate:"), 0)
  __mg_msg1(win, wvalue_bits("orderOut:"), 0)
  __mg_msg0(win, wvalue_bits("close"))
  0

# ---- Menu Bar ----

fn __gfx_app_name() () i64
  mb = __mg_msg0(__mg_cls(wvalue_bits("NSBundle")), wvalue_bits("mainBundle"))
  n = __mg_msg1(mb, wvalue_bits("objectForInfoDictionaryKey:"), __mg_nsstr_wv(wvalue_bits("CFBundleName")))
  if n != 0 && __mg_msg0(n, wvalue_bits("length")) > 0
    return n
  __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("NSProcessInfo")), wvalue_bits("processInfo")), wvalue_bits("processName"))

fn __gfx_add_role(menu, title_ns, sel_wv, key_wv, mod_mask) (i64, i64, i64, i64, i64) i64
  ks = __mg_nsstr_wv(key_wv)
  it = __mg_msg3(menu, wvalue_bits("addItemWithTitle:action:keyEquivalent:"), title_ns, sel_wv != 0 ? __mg_sel(sel_wv) : 0, ks)
  if __mg_msg0(ks, wvalue_bits("length")) > 0
    __mg_msg1(it, wvalue_bits("setKeyEquivalentModifierMask:"), mod_mask)
  it

fn __gfx_menu_bar(gw) (i64) i64
  __gfx_register_classes()
  st = __mg_init_objc()
  mt = raw_load_u64(st, 376) ## i64
  if mt == 0
    mt = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("TungstenMenuTarget")), wvalue_bits("alloc")), wvalue_bits("init"))
    raw_store_u64(st, 376, mt ## u64)
  __gfx_set_gw_assoc(mt, gw)
  __gfx_install_app_delegate()
  if raw_load_u64(st, 368) != 0
    return 0
  raw_store_u64(st, 368, 1)
  nsapp = __mg_msg0(__mg_cls(wvalue_bits("NSApplication")), wvalue_bits("sharedApplication"))
  prev = __mg_msg0(nsapp, wvalue_bits("mainMenu"))
  cmd = 0x100000 ## i64
  menu_cls = __mg_cls(wvalue_bits("NSMenu"))
  item_cls = __mg_cls(wvalue_bits("NSMenuItem"))
  bar = __mg_msg0(__mg_msg1(__mg_msg0(menu_cls, wvalue_bits("alloc")), wvalue_bits("initWithTitle:"), __mg_nsstr_wv(wvalue_bits(""))), wvalue_bits("autorelease"))
  name = __gfx_app_name()
  app_item = __mg_msg0(__mg_msg3(__mg_msg0(item_cls, wvalue_bits("alloc")), wvalue_bits("initWithTitle:action:keyEquivalent:"), name, 0, __mg_nsstr_wv(wvalue_bits(""))), wvalue_bits("autorelease"))
  app_menu = __mg_msg0(__mg_msg1(__mg_msg0(menu_cls, wvalue_bits("alloc")), wvalue_bits("initWithTitle:"), name), wvalue_bits("autorelease"))
  __gfx_add_role(app_menu, __mg_msg1(__mg_nsstr_wv(wvalue_bits("About ")), wvalue_bits("stringByAppendingString:"), name), wvalue_bits("orderFrontStandardAboutPanel:"), wvalue_bits(""), 0)
  __mg_msg1(app_menu, wvalue_bits("addItem:"), __mg_msg0(item_cls, wvalue_bits("separatorItem")))
  settings = __gfx_add_role(app_menu, __mg_nsstr_wv(wvalue_bits("Settings…")), wvalue_bits("fire:"), wvalue_bits(","), cmd)
  __mg_msg1(settings, wvalue_bits("setTarget:"), mt)
  __mg_msg1(settings, wvalue_bits("setTag:"), -2)
  __mg_msg1(app_menu, wvalue_bits("addItem:"), __mg_msg0(item_cls, wvalue_bits("separatorItem")))
  svc = __mg_msg3(app_menu, wvalue_bits("addItemWithTitle:action:keyEquivalent:"), __mg_nsstr_wv(wvalue_bits("Services")), 0, __mg_nsstr_wv(wvalue_bits("")))
  svc_menu = __mg_msg0(__mg_msg1(__mg_msg0(menu_cls, wvalue_bits("alloc")), wvalue_bits("initWithTitle:"), __mg_nsstr_wv(wvalue_bits("Services"))), wvalue_bits("autorelease"))
  __mg_msg1(svc, wvalue_bits("setSubmenu:"), svc_menu)
  __mg_msg1(nsapp, wvalue_bits("setServicesMenu:"), svc_menu)
  __mg_msg1(app_menu, wvalue_bits("addItem:"), __mg_msg0(item_cls, wvalue_bits("separatorItem")))
  __gfx_add_role(app_menu, __mg_msg1(__mg_nsstr_wv(wvalue_bits("Hide ")), wvalue_bits("stringByAppendingString:"), name), wvalue_bits("hide:"), wvalue_bits("h"), cmd)
  __gfx_add_role(app_menu, __mg_nsstr_wv(wvalue_bits("Hide Others")), wvalue_bits("hideOtherApplications:"), wvalue_bits("h"), cmd | 0x80000)
  __gfx_add_role(app_menu, __mg_nsstr_wv(wvalue_bits("Show All")), wvalue_bits("unhideAllApplications:"), wvalue_bits(""), 0)
  __mg_msg1(app_menu, wvalue_bits("addItem:"), __mg_msg0(item_cls, wvalue_bits("separatorItem")))
  __gfx_add_role(app_menu, __mg_msg1(__mg_nsstr_wv(wvalue_bits("Quit ")), wvalue_bits("stringByAppendingString:"), name), wvalue_bits("terminate:"), wvalue_bits("q"), cmd)
  __mg_msg1(app_item, wvalue_bits("setSubmenu:"), app_menu)
  __mg_msg1(bar, wvalue_bits("addItem:"), app_item)

  win_item = __mg_msg0(__mg_msg3(__mg_msg0(item_cls, wvalue_bits("alloc")), wvalue_bits("initWithTitle:action:keyEquivalent:"), __mg_nsstr_wv(wvalue_bits("Window")), 0, __mg_nsstr_wv(wvalue_bits(""))), wvalue_bits("autorelease"))
  win_menu = __mg_msg0(__mg_msg1(__mg_msg0(menu_cls, wvalue_bits("alloc")), wvalue_bits("initWithTitle:"), __mg_nsstr_wv(wvalue_bits("Window"))), wvalue_bits("autorelease"))
  __gfx_add_role(win_menu, __mg_nsstr_wv(wvalue_bits("Minimize")), wvalue_bits("performMiniaturize:"), wvalue_bits("m"), cmd)
  __gfx_add_role(win_menu, __mg_nsstr_wv(wvalue_bits("Zoom")), wvalue_bits("performZoom:"), wvalue_bits(""), 0)
  __mg_msg1(win_menu, wvalue_bits("addItem:"), __mg_msg0(item_cls, wvalue_bits("separatorItem")))
  __gfx_add_role(win_menu, __mg_nsstr_wv(wvalue_bits("Bring All to Front")), wvalue_bits("arrangeInFront:"), wvalue_bits(""), 0)
  __mg_msg1(win_item, wvalue_bits("setSubmenu:"), win_menu)
  __mg_msg1(bar, wvalue_bits("addItem:"), win_item)
  __mg_msg1(nsapp, wvalue_bits("setWindowsMenu:"), win_menu)

  help_item = __mg_msg0(__mg_msg3(__mg_msg0(item_cls, wvalue_bits("alloc")), wvalue_bits("initWithTitle:action:keyEquivalent:"), __mg_nsstr_wv(wvalue_bits("Help")), 0, __mg_nsstr_wv(wvalue_bits(""))), wvalue_bits("autorelease"))
  help_menu = __mg_msg0(__mg_msg1(__mg_msg0(menu_cls, wvalue_bits("alloc")), wvalue_bits("initWithTitle:"), __mg_nsstr_wv(wvalue_bits("Help"))), wvalue_bits("autorelease"))
  help = __gfx_add_role(help_menu, __mg_msg1(name, wvalue_bits("stringByAppendingString:"), __mg_nsstr_wv(wvalue_bits(" Help"))), wvalue_bits("fire:"), wvalue_bits("?"), cmd)
  __mg_msg1(help, wvalue_bits("setTarget:"), mt)
  __mg_msg1(help, wvalue_bits("setTag:"), -3)
  __mg_msg1(help_item, wvalue_bits("setSubmenu:"), help_menu)
  __mg_msg1(bar, wvalue_bits("addItem:"), help_item)
  __mg_msg1(nsapp, wvalue_bits("setHelpMenu:"), help_menu)

  if prev != 0 && prev != bar
    kept = __mg_msg0(__mg_msg0(prev, wvalue_bits("itemArray")), wvalue_bits("copy"))
    kc = __mg_msg0(kept, wvalue_bits("count"))
    ki = 1 ## i64
    while ki < kc
      it = __mg_msg1(kept, wvalue_bits("objectAtIndex:"), ki)
      __mg_msg0(it, wvalue_bits("retain"))
      __mg_msg1(prev, wvalue_bits("removeItem:"), it)
      __mg_msg2(bar, wvalue_bits("insertItem:atIndex:"), it, __mg_msg1(bar, wvalue_bits("indexOfItem:"), win_item))
      __mg_msg0(it, wvalue_bits("release"))
      ki += 1
    __mg_msg0(kept, wvalue_bits("release"))
  __mg_msg1(nsapp, wvalue_bits("setMainMenu:"), bar)
  0

fn __gfx_menu_path(path_ns) (i64) i64
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  sel_eq = __mg_sel(wvalue_bits("isEqualToString:"))
  nsapp = __mg_msg0(__mg_cls(wvalue_bits("NSApplication")), wvalue_bits("sharedApplication"))
  bar = __mg_msg0(nsapp, wvalue_bits("mainMenu"))
  cur = bar
  parts = __mg_msg1(path_ns, wvalue_bits("componentsSeparatedByString:"), __mg_nsstr_wv(wvalue_bits("/")))
  np = __mg_msg0(parts, wvalue_bits("count"))
  pi = 0 ## i64
  while pi < np
    t = __mg_msg1(parts, wvalue_bits("objectAtIndex:"), pi)
    items = __mg_msg0(cur, wvalue_bits("itemArray"))
    ni = __mg_msg0(items, wvalue_bits("count"))
    found = 0 ## i64
    ii = 0 ## i64
    while ii < ni && found == 0
      x = __mg_msg1(items, wvalue_bits("objectAtIndex:"), ii)
      if __mg_msg0(x, wvalue_bits("submenu")) != 0 && ffi_call_i32_3(msg_fp, __mg_msg0(x, wvalue_bits("title")), sel_eq, t) != 0
        found = x
      ii += 1
    if found == 0
      found = __mg_msg0(__mg_msg3(__mg_msg0(__mg_cls(wvalue_bits("NSMenuItem")), wvalue_bits("alloc")), wvalue_bits("initWithTitle:action:keyEquivalent:"), t, 0, __mg_nsstr_wv(wvalue_bits(""))), wvalue_bits("autorelease"))
      sub = __mg_msg0(__mg_msg1(__mg_msg0(__mg_cls(wvalue_bits("NSMenu")), wvalue_bits("alloc")), wvalue_bits("initWithTitle:"), t), wvalue_bits("autorelease"))
      __mg_msg1(sub, wvalue_bits("setAutoenablesItems:"), 0)
      __mg_msg1(found, wvalue_bits("setSubmenu:"), sub)
      at = -1 ## i64
      if cur == bar
        wi = __mg_msg1(bar, wvalue_bits("indexOfItemWithSubmenu:"), __mg_msg0(nsapp, wvalue_bits("windowsMenu")))
        if wi >= 0
          at = wi
      if at >= 0
        __mg_msg2(cur, wvalue_bits("insertItem:atIndex:"), found, at)
      else
        __mg_msg1(cur, wvalue_bits("addItem:"), found)
    cur = __mg_msg0(found, wvalue_bits("submenu"))
    pi += 1
  cur

fn __gfx_unichar_str(code) (i64) i64
  u = stack_alloc(4)
  raw_store_u16(u, 0, (code & 0xFFFF) ## u16)
  __mg_msg2(__mg_cls(wvalue_bits("NSString")), wvalue_bits("stringWithCharacters:length:"), u, 1)

fn __gfx_key_equiv(k_ns) (i64) i64
  len = __mg_msg0(k_ns, wvalue_bits("length"))
  if len <= 1
    return k_ns
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  sel_eq = __mg_sel(wvalue_bits("isEqualToString:"))
  c = 0 ## i64
  if ffi_call_i32_3(msg_fp, k_ns, sel_eq, __mg_nsstr_wv(wvalue_bits("up"))) != 0
    c = 0xF700
  elsif ffi_call_i32_3(msg_fp, k_ns, sel_eq, __mg_nsstr_wv(wvalue_bits("down"))) != 0
    c = 0xF701
  elsif ffi_call_i32_3(msg_fp, k_ns, sel_eq, __mg_nsstr_wv(wvalue_bits("left"))) != 0
    c = 0xF702
  elsif ffi_call_i32_3(msg_fp, k_ns, sel_eq, __mg_nsstr_wv(wvalue_bits("right"))) != 0
    c = 0xF703
  elsif ffi_call_i32_3(msg_fp, k_ns, sel_eq, __mg_nsstr_wv(wvalue_bits("return"))) != 0
    c = 13
  elsif ffi_call_i32_3(msg_fp, k_ns, sel_eq, __mg_nsstr_wv(wvalue_bits("tab"))) != 0
    c = 9
  elsif ffi_call_i32_3(msg_fp, k_ns, sel_eq, __mg_nsstr_wv(wvalue_bits("space"))) != 0
    c = 32
  elsif ffi_call_i32_3(msg_fp, k_ns, sel_eq, __mg_nsstr_wv(wvalue_bits("delete"))) != 0
    c = 8
  elsif ffi_call_i32_3(msg_fp, k_ns, sel_eq, __mg_nsstr_wv(wvalue_bits("escape"))) != 0
    c = 27
  elsif ffi_call_i32_3(msg_fp, k_ns, sel_eq, __mg_nsstr_wv(wvalue_bits("home"))) != 0
    c = 0xF729
  elsif ffi_call_i32_3(msg_fp, k_ns, sel_eq, __mg_nsstr_wv(wvalue_bits("end"))) != 0
    c = 0xF72B
  elsif ffi_call_i32_3(msg_fp, k_ns, sel_eq, __mg_nsstr_wv(wvalue_bits("pageup"))) != 0
    c = 0xF72C
  elsif ffi_call_i32_3(msg_fp, k_ns, sel_eq, __mg_nsstr_wv(wvalue_bits("pagedown"))) != 0
    c = 0xF72D
  elsif (__mg_msg1(k_ns, wvalue_bits("characterAtIndex:"), 0) & 0xFFFF) == 102
    sub = __mg_msg1(k_ns, wvalue_bits("substringFromIndex:"), 1)
    fn_num = ffi_call_i32_2(msg_fp, sub, __mg_sel(wvalue_bits("intValue"))) ## i64
    if fn_num >= 1 && fn_num <= 12
      c = 0xF704 + fn_num - 1
  c != 0 ? __gfx_unichar_str(c) : __mg_nsstr_wv(wvalue_bits(""))

fn __gfx_find_item(menu, tag) (i64, i64) i64
  if menu == 0
    return 0
  sel_fire = __mg_sel(wvalue_bits("fire:"))
  items = __mg_msg0(menu, wvalue_bits("itemArray"))
  n = __mg_msg0(items, wvalue_bits("count"))
  i = 0 ## i64
  while i < n
    it = __mg_msg1(items, wvalue_bits("objectAtIndex:"), i)
    if __mg_msg0(it, wvalue_bits("action")) == sel_fire && __mg_msg0(it, wvalue_bits("tag")) == tag
      return it
    sub = __mg_msg0(it, wvalue_bits("submenu"))
    if sub != 0
      r = __gfx_find_item(sub, tag)
      if r != 0
        return r
    i += 1
  0

fn w_gfx_menu_add(window_v, menu_v, title_v, key_v, mods_v, id_v) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_menu_add")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.menu_add: not a window"))
  __gfx_require_main(wvalue_bits("gfx.menu_add"))
  pool = __mg_pool_push()
  __gfx_menu_bar(gw)
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  mname = __mg_nsstr_or(menu_v, wvalue_bits("Menu"))
  title = __mg_nsstr_or(title_v, wvalue_bits(""))
  key = __gfx_key_equiv(__mg_nsstr_or(key_v, wvalue_bits("")))
  mods = __mg_int(mods_v)
  if mods > 0 && (mods & 1) != 0 && __mg_msg0(key, wvalue_bits("length")) == 1
    key = __mg_msg0(key, wvalue_bits("uppercaseString"))
  sub = __gfx_menu_path(mname)
  if ffi_call_i32_3(msg_fp, title, __mg_sel(wvalue_bits("isEqualToString:")), __mg_nsstr_wv(wvalue_bits("-"))) != 0
    __mg_msg1(sub, wvalue_bits("addItem:"), __mg_msg0(__mg_cls(wvalue_bits("NSMenuItem")), wvalue_bits("separatorItem")))
    __mg_pool_pop(pool)
    return 0
  it = __mg_msg0(__mg_msg3(__mg_msg0(__mg_cls(wvalue_bits("NSMenuItem")), wvalue_bits("alloc")), wvalue_bits("initWithTitle:action:keyEquivalent:"), title, __mg_sel(wvalue_bits("fire:")), key), wvalue_bits("autorelease"))
  __mg_msg1(it, wvalue_bits("setTarget:"), raw_load_u64(st, 376) ## i64)
  __mg_msg1(it, wvalue_bits("setTag:"), __mg_int(id_v))
  __mg_msg1(it, wvalue_bits("setEnabled:"), 1)
  if __mg_msg0(key, wvalue_bits("length")) > 0
    f = __gfx_flags_of(mods)
    if mods == 0
      f = 0x100000
    if mods < 0
      f = 0
    __mg_msg1(it, wvalue_bits("setKeyEquivalentModifierMask:"), f)
  __mg_msg1(sub, wvalue_bits("addItem:"), it)
  __mg_pool_pop(pool)
  0

fn w_gfx_menu_clear(window_v, menu_v) (i64, i64) i64
  Tungsten.export!("w_gfx_menu_clear")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.menu_clear: not a window"))
  __gfx_require_main(wvalue_bits("gfx.menu_clear"))
  pool = __mg_pool_push()
  __gfx_menu_bar(gw)
  m = __gfx_menu_path(__mg_nsstr_or(menu_v, wvalue_bits("Menu")))
  __mg_msg0(m, wvalue_bits("removeAllItems"))
  __mg_pool_pop(pool)
  0

fn w_gfx_menu_items(window_v, menu_v) (i64, i64) i64
  Tungsten.export!("w_gfx_menu_items")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.menu_items: not a window"))
  __gfx_require_main(wvalue_bits("gfx.menu_items"))
  pool = __mg_pool_push()
  __gfx_menu_bar(gw)
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  path = __mg_nsstr_or(menu_v, wvalue_bits(""))
  nsapp = __mg_msg0(__mg_cls(wvalue_bits("NSApplication")), wvalue_bits("sharedApplication"))
  m = __mg_msg0(path, wvalue_bits("length")) == 0 ? __mg_msg0(nsapp, wvalue_bits("mainMenu")) : __gfx_menu_path(path)
  items = __mg_msg0(m, wvalue_bits("itemArray"))
  n = __mg_msg0(items, wvalue_bits("count"))
  out = w_array_new(65, n)
  sel_sep = __mg_sel(wvalue_bits("isSeparatorItem"))
  i = 0 ## i64
  while i < n
    it = __mg_msg1(items, wvalue_bits("objectAtIndex:"), i)
    if ffi_call_i32_2(msg_fp, it, sel_sep) != 0
      w_array_push(out, wvalue_bits(""))
    else
      w_array_push(out, __mg_wv_from_nsstr(__mg_msg0(it, wvalue_bits("title"))))
    i += 1
  __mg_pool_pop(pool)
  out

fn w_gfx_menu_set(window_v, id_v, enabled_v, checked_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_menu_set")
  __gfx_win_arg(window_v, wvalue_bits("gfx.menu_set: not a window"))
  __gfx_require_main(wvalue_bits("gfx.menu_set"))
  pool = __mg_pool_push()
  nsapp = __mg_msg0(__mg_cls(wvalue_bits("NSApplication")), wvalue_bits("sharedApplication"))
  it = __gfx_find_item(__mg_msg0(nsapp, wvalue_bits("mainMenu")), __mg_int(id_v))
  if it == 0
    __mg_pool_pop(pool)
    return 1
  en = __mg_int(enabled_v)
  ch = __mg_int(checked_v)
  if en >= 0
    __mg_msg1(it, wvalue_bits("setEnabled:"), en != 0 ? 1 : 0)
  if ch >= 0
    __mg_msg1(it, wvalue_bits("setState:"), ch != 0 ? 1 : 0)
  __mg_pool_pop(pool)
  2

# ---- Clipboard, Panels, Alerts, Prompts, Choices, Forms, Context Menus ----

fn w_gfx_clipboard_text() () i64
  Tungsten.export!("w_gfx_clipboard_text")
  __mg_require_macos(wvalue_bits("gfx.clipboard_text: requires macOS"))
  __mg_appkit_fw()
  pool = __mg_pool_push()
  pb = __mg_msg0(__mg_cls(wvalue_bits("NSPasteboard")), wvalue_bits("generalPasteboard"))
  s = __mg_msg1(pb, wvalue_bits("stringForType:"), __mg_nsstr_wv(wvalue_bits("public.utf8-plain-text")))
  res = s != 0 ? __mg_wv_from_nsstr(s) : 0
  __mg_pool_pop(pool)
  res

fn w_gfx_clipboard_set_text(text_v) (i64) i64
  Tungsten.export!("w_gfx_clipboard_set_text")
  __mg_require_macos(wvalue_bits("gfx.clipboard_set_text: requires macOS"))
  __mg_appkit_fw()
  pool = __mg_pool_push()
  st = __mg_init_objc()
  pb = __mg_msg0(__mg_cls(wvalue_bits("NSPasteboard")), wvalue_bits("generalPasteboard"))
  __mg_msg0(pb, wvalue_bits("clearContents"))
  ok = ffi_call_i32_4(raw_load_u64(st, 16) ## i64, pb, __mg_sel(wvalue_bits("setString:forType:")), __mg_nsstr_or(text_v, wvalue_bits("")), __mg_nsstr_wv(wvalue_bits("public.utf8-plain-text")))
  __mg_pool_pop(pool)
  ok != 0 ? 2 : 1

fn __gfx_cstr_dup_wv(wv) (i64) i64
  v = wv
  if __rt_is_rope?(v) != 0
    v = w_rope_flatten(v)
  if __rt_is_string?(v) == 0
    return 0
  sc = stack_alloc(24)
  __rt_str_data_into(v, sc, sc + 8, sc + 16)
  ptr = raw_load_u64(sc, 8) ## i64
  len = raw_load_u64(sc, 16) ## i64
  buf = raw_malloc(len + 1)
  if len > 0
    raw_memcpy(buf, ptr, len)
  raw_store_u8(buf, len, 0)
  buf

fn w_gfx_panel_answer(window_v, path_v) (i64, i64) i64
  Tungsten.export!("w_gfx_panel_answer")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.panel_answer: not a window"))
  old = raw_load_u64(gw, 80) ## i64
  if old != 0
    raw_free(old)
    raw_store_u64(gw, 80, 0)
  raw_store_u8(gw, 3, 1)
  if __rt_is_string?(path_v) != 0
    raw_store_u64(gw, 80, __gfx_cstr_dup_wv(path_v) ## u64)
  0

fn __gfx_consume_panel_scripted(gw, out_wv) (i64, i64) i64
  if raw_load_u8(gw, 3) == 0
    return 0
  raw_store_u8(gw, 3, 0)
  pa = raw_load_u64(gw, 80) ## i64
  if pa != 0
    raw_store_u64(out_wv, 0, w_string(pa) ## u64)
    raw_free(pa)
    raw_store_u64(gw, 80, 0)
  else
    raw_store_u64(out_wv, 0, 0)
  1

fn w_gfx_open_panel(window_v, title_v, types_v, dir_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_open_panel")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.open_panel: not a window"))
  __gfx_require_main(wvalue_bits("gfx.open_panel"))
  sc = stack_alloc(8)
  if __gfx_consume_panel_scripted(gw, sc) != 0
    return raw_load_u64(sc, 0) ## i64
  if (raw_load_i32(gw, 16) & 2) != 0
    return 0
  pool = __mg_pool_push()
  p = __mg_msg0(__mg_cls(wvalue_bits("NSOpenPanel")), wvalue_bits("openPanel"))
  __mg_msg1(p, wvalue_bits("setCanChooseFiles:"), 1)
  __mg_msg1(p, wvalue_bits("setCanChooseDirectories:"), 0)
  __mg_msg1(p, wvalue_bits("setAllowsMultipleSelection:"), 0)
  t = __mg_nsstr_or(title_v, wvalue_bits(""))
  if __mg_msg0(t, wvalue_bits("length")) > 0
    __mg_msg1(p, wvalue_bits("setMessage:"), t)
  d = __mg_nsstr_or(dir_v, wvalue_bits(""))
  if __mg_msg0(d, wvalue_bits("length")) > 0
    __mg_msg1(p, wvalue_bits("setDirectoryURL:"), __mg_msg2(__mg_cls(wvalue_bits("NSURL")), wvalue_bits("fileURLWithPath:isDirectory:"), d, 1))
  res = 0 ## i64
  if __mg_msg0(p, wvalue_bits("runModal")) == 1
    urls = __mg_msg0(p, wvalue_bits("URLs"))
    u = __mg_msg0(urls, wvalue_bits("firstObject"))
    if u != 0
      res = __mg_wv_from_nsstr(__mg_msg0(u, wvalue_bits("path")))
  __mg_msg1(raw_load_u64(gw, 32) ## i64, wvalue_bits("makeKeyAndOrderFront:"), 0)
  __mg_pool_pop(pool)
  res

fn w_gfx_save_panel(window_v, title_v, name_v, types_v, dir_v) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_save_panel")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.save_panel: not a window"))
  __gfx_require_main(wvalue_bits("gfx.save_panel"))
  sc = stack_alloc(8)
  if __gfx_consume_panel_scripted(gw, sc) != 0
    return raw_load_u64(sc, 0) ## i64
  if (raw_load_i32(gw, 16) & 2) != 0
    return 0
  pool = __mg_pool_push()
  p = __mg_msg0(__mg_cls(wvalue_bits("NSSavePanel")), wvalue_bits("savePanel"))
  t = __mg_nsstr_or(title_v, wvalue_bits(""))
  if __mg_msg0(t, wvalue_bits("length")) > 0
    __mg_msg1(p, wvalue_bits("setMessage:"), t)
  nm = __mg_nsstr_or(name_v, wvalue_bits(""))
  if __mg_msg0(nm, wvalue_bits("length")) > 0
    __mg_msg1(p, wvalue_bits("setNameFieldStringValue:"), nm)
  d = __mg_nsstr_or(dir_v, wvalue_bits(""))
  if __mg_msg0(d, wvalue_bits("length")) > 0
    __mg_msg1(p, wvalue_bits("setDirectoryURL:"), __mg_msg2(__mg_cls(wvalue_bits("NSURL")), wvalue_bits("fileURLWithPath:isDirectory:"), d, 1))
  res = 0 ## i64
  if __mg_msg0(p, wvalue_bits("runModal")) == 1
    u = __mg_msg0(p, wvalue_bits("URL"))
    if u != 0
      res = __mg_wv_from_nsstr(__mg_msg0(u, wvalue_bits("path")))
  __mg_msg1(raw_load_u64(gw, 32) ## i64, wvalue_bits("makeKeyAndOrderFront:"), 0)
  __mg_pool_pop(pool)
  res

# gfx_print_pdf (2026-11-30; the gfx/print-panel branch's graphics.m version, ported to the pure-Tungsten runtime): the standard
# print dialog for a PDF file, then the print job. true when the job was sent, false when cancelled or when the file is not a
# readable PDF; a hidden window prints nothing (false); a scripted panel answer (gfx_panel_answer) is consumed instead of
# showing anything: a path answers true, nil false. PDFKit's printOperationForPrintInfo:scalingMode:autoRotate: pages the
# document (each page scaled to fit the paper, turned to match it), so no NSView subclass is needed. PDFKit loads on first use
# (objc state slot 424).
fn w_gfx_print_pdf(window_v, path_v, title_v) (i64, i64, i64) i64
  Tungsten.export!("w_gfx_print_pdf")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.print_pdf: not a window"))
  __gfx_require_main(wvalue_bits("gfx.print_pdf"))
  sc = stack_alloc(8)
  if __gfx_consume_panel_scripted(gw, sc) != 0
    return w_bool((raw_load_u64(sc, 0) ## i64) != 0 ? 1 : 0)
  if (raw_load_i32(gw, 16) & 2) != 0
    return w_bool(0)
  if __mg_fw(424, wvalue_bits("/System/Library/Frameworks/PDFKit.framework/PDFKit")) == 0
    return w_bool(0)
  pool = __mg_pool_push()
  res = 0 ## i64
  p = __mg_nsstr_or(path_v, wvalue_bits(""))
  if __mg_msg0(p, wvalue_bits("length")) > 0
    u = __mg_msg1(__mg_cls(wvalue_bits("NSURL")), wvalue_bits("fileURLWithPath:"), p)
    doc = __mg_msg1(__mg_msg0(__mg_cls(wvalue_bits("PDFDocument")), wvalue_bits("alloc")), wvalue_bits("initWithURL:"), u)
    if doc != 0
      __mg_msg0(doc, wvalue_bits("autorelease"))
      if __mg_msg0(doc, wvalue_bits("pageCount")) > 0
        info = __mg_msg0(__mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("NSPrintInfo")), wvalue_bits("sharedPrintInfo")), wvalue_bits("copy")), wvalue_bits("autorelease"))
        # kPDFPrintPageScaleToFit = 1, autoRotate YES
        op = __mg_msg3(doc, wvalue_bits("printOperationForPrintInfo:scalingMode:autoRotate:"), info, 1, 1)
        if op != 0
          t = __mg_nsstr_or(title_v, wvalue_bits(""))
          if __mg_msg0(t, wvalue_bits("length")) > 0
            __mg_msg1(op, wvalue_bits("setJobTitle:"), t)
          __mg_msg1(op, wvalue_bits("setShowsPrintPanel:"), 1)
          __mg_msg1(op, wvalue_bits("setShowsProgressPanel:"), 1)
          pp = __mg_msg0(op, wvalue_bits("printPanel"))
          # NSPrintPanelShowsPaperSize 4 | ShowsOrientation 8 | ShowsScaling 16 | ShowsPreview 131072
          __mg_msg1(pp, wvalue_bits("setOptions:"), __mg_msg0(pp, wvalue_bits("options")) | 4 | 8 | 16 | 131072)
          __mg_msg1(__mg_msg0(__mg_cls(wvalue_bits("NSApplication")), wvalue_bits("sharedApplication")), wvalue_bits("activateIgnoringOtherApps:"), 1)
          # runOperation returns a BOOL: only its low byte is defined
          if (__mg_msg0(op, wvalue_bits("runOperation")) & 255) != 0
            res = 1
  __mg_msg1(raw_load_u64(gw, 32) ## i64, wvalue_bits("makeKeyAndOrderFront:"), 0)
  __mg_pool_pop(pool)
  w_bool(res)

fn w_gfx_alert_answer(window_v, index_v) (i64, i64) i64
  Tungsten.export!("w_gfx_alert_answer")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.alert_answer: not a window"))
  raw_store_u8(gw, 4, 1)
  raw_store_u32(gw, 88, __mg_int(index_v) ## u32)
  0

fn __gfx_add_alert_buttons(alert_obj, buttons_v) (i64, i64) i64
  bs = __mg_nsstr_or(buttons_v, wvalue_bits("OK"))
  parts = __mg_msg1(bs, wvalue_bits("componentsSeparatedByString:"), __mg_nsstr_wv(wvalue_bits(",")))
  ws = __mg_msg0(__mg_cls(wvalue_bits("NSCharacterSet")), wvalue_bits("whitespaceCharacterSet"))
  n = __mg_msg0(parts, wvalue_bits("count"))
  i = 0 ## i64
  while i < n
    b = __mg_msg1(__mg_msg1(parts, wvalue_bits("objectAtIndex:"), i), wvalue_bits("stringByTrimmingCharactersInSet:"), ws)
    if __mg_msg0(b, wvalue_bits("length")) > 0
      __mg_msg1(alert_obj, wvalue_bits("addButtonWithTitle:"), b)
    i += 1
  0

fn __gfx_pair_wv(a_int, b_wv) (i64, i64) i64
  r = w_array_new(65, 2)
  w_array_push(r, __wv_box_int(a_int))
  w_array_push(r, b_wv)
  r

fn w_gfx_alert(window_v, message_v, info_v, buttons_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_alert")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.alert: not a window"))
  __gfx_require_main(wvalue_bits("gfx.alert"))
  if raw_load_u8(gw, 4) != 0
    raw_store_u8(gw, 4, 0)
    return __wv_box_int(raw_load_i32(gw, 88) ## i64)
  if (raw_load_i32(gw, 16) & 2) != 0
    return __wv_box_int(-1)
  pool = __mg_pool_push()
  a = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("NSAlert")), wvalue_bits("alloc")), wvalue_bits("autorelease"))
  a = __mg_msg0(a, wvalue_bits("init"))
  __mg_msg1(a, wvalue_bits("setMessageText:"), __mg_nsstr_or(message_v, wvalue_bits("")))
  info = __mg_nsstr_or(info_v, wvalue_bits(""))
  if __mg_msg0(info, wvalue_bits("length")) > 0
    __mg_msg1(a, wvalue_bits("setInformativeText:"), info)
  __gfx_add_alert_buttons(a, buttons_v)
  # NSAlertFirstButtonReturn = 1000
  chosen = __mg_msg0(a, wvalue_bits("runModal")) - 1000
  __mg_msg1(raw_load_u64(gw, 32) ## i64, wvalue_bits("makeKeyAndOrderFront:"), 0)
  __mg_pool_pop(pool)
  __wv_box_int(chosen)

fn w_gfx_prompt_answer(window_v, button_v, text_v, item_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_prompt_answer")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.prompt_answer: not a window"))
  raw_store_u8(gw, 5, 1)
  raw_store_u32(gw, 92, __mg_int(button_v) ## u32)
  raw_store_u32(gw, 96, __mg_int(item_v) ## u32)
  old = raw_load_u64(gw, 104) ## i64
  if old != 0
    raw_free(old)
    raw_store_u64(gw, 104, 0)
  if __rt_is_string?(text_v) != 0
    raw_store_u64(gw, 104, __gfx_cstr_dup_wv(text_v) ## u64)
  0

fn w_gfx_prompt(window_v, message_v, info_v, default_v, buttons_v) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_prompt")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.prompt: not a window"))
  __gfx_require_main(wvalue_bits("gfx.prompt"))
  dflt_wv = __rt_is_string?(default_v) != 0 ? default_v : wvalue_bits("")
  if raw_load_u8(gw, 5) != 0
    raw_store_u8(gw, 5, 0)
    pt = raw_load_u64(gw, 104) ## i64
    twv = pt != 0 ? w_string(pt) : dflt_wv
    return __gfx_pair_wv(raw_load_i32(gw, 92) ## i64, twv)
  if (raw_load_i32(gw, 16) & 2) != 0
    return __gfx_pair_wv(-1, dflt_wv)
  pool = __mg_pool_push()
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  a = __mg_msg0(__mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("NSAlert")), wvalue_bits("alloc")), wvalue_bits("init")), wvalue_bits("autorelease"))
  __mg_msg1(a, wvalue_bits("setMessageText:"), __mg_nsstr_or(message_v, wvalue_bits("")))
  __mg_msg1(a, wvalue_bits("setInformativeText:"), __mg_nsstr_or(info_v, wvalue_bits("")))
  __gfx_add_alert_buttons(a, buttons_v)
  tf_alloc = __mg_msg0(__mg_cls(wvalue_bits("NSTextField")), wvalue_bits("alloc"))
  tf = __mg_msg0(ffi_call_2i_4d(msg_fp, tf_alloc, __mg_sel(wvalue_bits("initWithFrame:")), raw_f64_to_bits(~0.0), raw_f64_to_bits(~0.0), raw_f64_to_bits(~320.0), raw_f64_to_bits(~24.0)), wvalue_bits("autorelease"))
  __mg_msg1(tf, wvalue_bits("setStringValue:"), __mg_nsstr_wv(dflt_wv))
  __mg_msg1(a, wvalue_bits("setAccessoryView:"), tf)
  __mg_msg1(__mg_msg0(a, wvalue_bits("window")), wvalue_bits("setInitialFirstResponder:"), tf)
  # The native dialog may stay open indefinitely. Publish the suspended
  # stack so a renderer collection need not wait for user input.
  run_sel = __mg_sel(wvalue_bits("runModal"))
  gc_blk = __rt_gc_blocking_enter()
  chosen = ffi_call_2(msg_fp, a, run_sel) - 1000
  __rt_gc_blocking_leave(gc_blk)
  res_txt = __mg_wv_from_nsstr(__mg_msg0(tf, wvalue_bits("stringValue")))
  __mg_msg1(raw_load_u64(gw, 32) ## i64, wvalue_bits("makeKeyAndOrderFront:"), 0)
  __mg_pool_pop(pool)
  __gfx_pair_wv(chosen, res_txt)

fn w_gfx_choose(window_v, message_v, info_v, items_v, buttons_v) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_choose")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.choose: not a window"))
  __gfx_require_main(wvalue_bits("gfx.choose"))
  if raw_load_u8(gw, 5) != 0
    raw_store_u8(gw, 5, 0)
    return __gfx_pair_wv(raw_load_i32(gw, 92) ## i64, __wv_box_int(raw_load_i32(gw, 96) ## i64))
  if (raw_load_i32(gw, 16) & 2) != 0
    return __gfx_pair_wv(-1, __wv_box_int(-1))
  pool = __mg_pool_push()
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  a = __mg_msg0(__mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("NSAlert")), wvalue_bits("alloc")), wvalue_bits("init")), wvalue_bits("autorelease"))
  __mg_msg1(a, wvalue_bits("setMessageText:"), __mg_nsstr_or(message_v, wvalue_bits("")))
  __mg_msg1(a, wvalue_bits("setInformativeText:"), __mg_nsstr_or(info_v, wvalue_bits("")))
  __gfx_add_alert_buttons(a, buttons_v)
  pu_alloc = __mg_msg0(__mg_cls(wvalue_bits("NSPopUpButton")), wvalue_bits("alloc"))
  pu = __mg_msg0(ffi_call_2i_4d_1i(msg_fp, pu_alloc, __mg_sel(wvalue_bits("initWithFrame:pullsDown:")), raw_f64_to_bits(~0.0), raw_f64_to_bits(~0.0), raw_f64_to_bits(~320.0), raw_f64_to_bits(~26.0), 0), wvalue_bits("autorelease"))
  its = __mg_msg1(__mg_nsstr_or(items_v, wvalue_bits("")), wvalue_bits("componentsSeparatedByString:"), __mg_nsstr_wv(wvalue_bits(",")))
  ni = __mg_msg0(its, wvalue_bits("count"))
  idx = 0 ## i64
  i = 0 ## i64
  while i < ni
    t = __mg_msg1(its, wvalue_bits("objectAtIndex:"), i)
    if ffi_call_i32_3(msg_fp, t, __mg_sel(wvalue_bits("isEqualToString:")), __mg_nsstr_wv(wvalue_bits("-"))) != 0
      __mg_msg1(__mg_msg0(pu, wvalue_bits("menu")), wvalue_bits("addItem:"), __mg_msg0(__mg_cls(wvalue_bits("NSMenuItem")), wvalue_bits("separatorItem")))
    else
      __mg_msg1(pu, wvalue_bits("addItemWithTitle:"), t)
      __mg_msg1(__mg_msg0(pu, wvalue_bits("lastItem")), wvalue_bits("setTag:"), idx)
      idx += 1
    i += 1
  __mg_msg1(a, wvalue_bits("setAccessoryView:"), pu)
  chosen = __mg_msg0(a, wvalue_bits("runModal")) - 1000
  item = __mg_msg0(__mg_msg0(pu, wvalue_bits("selectedItem")), wvalue_bits("tag"))
  __mg_msg1(raw_load_u64(gw, 32) ## i64, wvalue_bits("makeKeyAndOrderFront:"), 0)
  __mg_pool_pop(pool)
  __gfx_pair_wv(chosen, __wv_box_int(item))

fn w_gfx_form_answer(window_v, button_v, values_v) (i64, i64, i64) i64
  Tungsten.export!("w_gfx_form_answer")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.form_answer: not a window"))
  __gfx_require_main(wvalue_bits("gfx.form_answer"))
  if __rt_is_array?(values_v) == 0
    __mg_raise_msg(wvalue_bits("gfx.form_answer: values must be Array"))
  n = WArrayMetaView.at(__wv_arr_ptr(values_v))$size ## i64
  if n > 16
    __mg_raise_msg(wvalue_bits("gfx.form_answer: at most 16 values"))
  pool = __mg_pool_push()
  arr = __mg_msg1(__mg_cls(wvalue_bits("NSMutableArray")), wvalue_bits("arrayWithCapacity:"), n)
  i = 0 ## i64
  while i < n
    __mg_msg1(arr, wvalue_bits("addObject:"), __mg_nsstr_or(w_array_get(values_v, __wv_box_int(i)), wvalue_bits("")))
    i += 1
  old = raw_load_u64(gw, 112) ## i64
  if old != 0
    __mg_msg0(old, wvalue_bits("release"))
  raw_store_u64(gw, 112, __mg_msg0(arr, wvalue_bits("copy")) ## u64)
  raw_store_u32(gw, 120, __mg_int(button_v) ## u32)
  __mg_pool_pop(pool)
  0

fn w_gfx_form(window_v, message_v, info_v, labels_v, defaults_v, buttons_v) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_form")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.form: not a window"))
  __gfx_require_main(wvalue_bits("gfx.form"))
  if __rt_is_array?(labels_v) == 0 || __rt_is_array?(defaults_v) == 0
    __mg_raise_msg(wvalue_bits("gfx.form: labels and defaults must be Arrays"))
  n = WArrayMetaView.at(__wv_arr_ptr(labels_v))$size ## i64
  if n > 16 || (WArrayMetaView.at(__wv_arr_ptr(defaults_v))$size ## i64) != n
    __mg_raise_msg(wvalue_bits("gfx.form: labels and defaults must have same length <= 16"))
  fv = raw_load_u64(gw, 112) ## i64
  if fv != 0
    if __mg_msg0(fv, wvalue_bits("count")) != n
      __mg_raise_msg(wvalue_bits("gfx.form: scripted values must match field count"))
    values = w_array_new(65, n)
    i = 0 ## i64
    while i < n
      w_array_push(values, __mg_wv_from_nsstr(__mg_msg1(fv, wvalue_bits("objectAtIndex:"), i)))
      i += 1
    btn = raw_load_i32(gw, 120) ## i64
    __mg_msg0(fv, wvalue_bits("release"))
    raw_store_u64(gw, 112, 0)
    return __gfx_pair_wv(btn, values)
  if (raw_load_i32(gw, 16) & 2) != 0
    values = w_array_new(65, n)
    i = 0 ## i64
    while i < n
      dv = w_array_get(defaults_v, __wv_box_int(i))
      w_array_push(values, __rt_is_string?(dv) != 0 ? dv : wvalue_bits(""))
      i += 1
    return __gfx_pair_wv(-1, values)
  pool = __mg_pool_push()
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  a = __mg_msg0(__mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("NSAlert")), wvalue_bits("alloc")), wvalue_bits("init")), wvalue_bits("autorelease"))
  __mg_msg1(a, wvalue_bits("setMessageText:"), __mg_nsstr_or(message_v, wvalue_bits("")))
  __mg_msg1(a, wvalue_bits("setInformativeText:"), __mg_nsstr_or(info_v, wvalue_bits("")))
  __gfx_add_alert_buttons(a, buttons_v)
  cols = n < 2 ? n : 2
  rows = n > 0 ? ((n + cols - 1) / cols) : 0
  acc = __mg_msg0(ffi_call_2i_4d(msg_fp, __mg_msg0(__mg_cls(wvalue_bits("NSView")), wvalue_bits("alloc")), __mg_sel(wvalue_bits("initWithFrame:")), raw_f64_to_bits(~0.0), raw_f64_to_bits(~0.0), raw_f64_to_bits((cols * 188) ## f64), raw_f64_to_bits((rows * 58) ## f64)), wvalue_bits("autorelease"))
  fields = __mg_msg1(__mg_cls(wvalue_bits("NSMutableArray")), wvalue_bits("arrayWithCapacity:"), n)
  i = 0 ## i64
  while i < n
    fx = ((i % cols) * 188) ## f64
    fy = ((rows - 1 - (i / cols)) * 58) ## f64
    lbl = __mg_msg1(__mg_cls(wvalue_bits("NSTextField")), wvalue_bits("labelWithString:"), __mg_nsstr_or(w_array_get(labels_v, __wv_box_int(i)), wvalue_bits("")))
    ffi_call_2i_4d(msg_fp, lbl, __mg_sel(wvalue_bits("setFrame:")), raw_f64_to_bits(fx), raw_f64_to_bits(fy + ~30.0), raw_f64_to_bits(~180.0), raw_f64_to_bits(~20.0))
    fld = __mg_msg0(ffi_call_2i_4d(msg_fp, __mg_msg0(__mg_cls(wvalue_bits("NSTextField")), wvalue_bits("alloc")), __mg_sel(wvalue_bits("initWithFrame:")), raw_f64_to_bits(fx), raw_f64_to_bits(fy + ~2.0), raw_f64_to_bits(~180.0), raw_f64_to_bits(~25.0)), wvalue_bits("autorelease"))
    __mg_msg1(fld, wvalue_bits("setStringValue:"), __mg_nsstr_or(w_array_get(defaults_v, __wv_box_int(i)), wvalue_bits("")))
    __mg_msg1(acc, wvalue_bits("addSubview:"), lbl)
    __mg_msg1(acc, wvalue_bits("addSubview:"), fld)
    __mg_msg1(fields, wvalue_bits("addObject:"), fld)
    i += 1
  if n > 0
    __mg_msg1(a, wvalue_bits("setAccessoryView:"), acc)
  chosen = __mg_msg0(a, wvalue_bits("runModal")) - 1000
  values = w_array_new(65, n)
  i = 0 ## i64
  while i < n
    w_array_push(values, __mg_wv_from_nsstr(__mg_msg0(__mg_msg1(fields, wvalue_bits("objectAtIndex:"), i), wvalue_bits("stringValue"))))
    i += 1
  __mg_msg1(raw_load_u64(gw, 32) ## i64, wvalue_bits("makeKeyAndOrderFront:"), 0)
  __mg_pool_pop(pool)
  __gfx_pair_wv(chosen, values)

fn w_gfx_context_menu_answer(window_v, index_v) (i64, i64) i64
  Tungsten.export!("w_gfx_context_menu_answer")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.context_menu_answer: not a window"))
  raw_store_u8(gw, 6, 1)
  raw_store_u32(gw, 100, __mg_int(index_v) ## u32)
  0

fn w_gfx_context_menu(window_v, x_v, y_v, items_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_context_menu")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.context_menu: not a window"))
  __gfx_require_main(wvalue_bits("gfx.context_menu"))
  if raw_load_u8(gw, 6) != 0
    raw_store_u8(gw, 6, 0)
    return __wv_box_int(raw_load_i32(gw, 100) ## i64)
  if (raw_load_i32(gw, 16) & 2) != 0
    return __wv_box_int(-1)
  if __rt_is_array?(items_v) == 0
    return __wv_box_int(-1)
  pool = __mg_pool_push()
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  pick_box = stack_alloc(8)
  raw_store_u64(pick_box, 0, -1 ## u64)
  target = __mg_msg0(__mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("TungstenMenuPick")), wvalue_bits("alloc")), wvalue_bits("init")), wvalue_bits("autorelease"))
  __gfx_set_gw_assoc(target, pick_box)
  m = __mg_msg0(__mg_msg1(__mg_msg0(__mg_cls(wvalue_bits("NSMenu")), wvalue_bits("alloc")), wvalue_bits("initWithTitle:"), __mg_nsstr_wv(wvalue_bits(""))), wvalue_bits("autorelease"))
  __mg_msg1(m, wvalue_bits("setAutoenablesItems:"), 0)
  n = WArrayMetaView.at(__wv_arr_ptr(items_v))$size ## i64
  i = 0 ## i64
  while i < n
    t = __mg_nsstr_or(w_array_get(items_v, __wv_box_int(i)), wvalue_bits(""))
    if ffi_call_i32_3(msg_fp, t, __mg_sel(wvalue_bits("isEqualToString:")), __mg_nsstr_wv(wvalue_bits("-"))) != 0
      __mg_msg1(m, wvalue_bits("addItem:"), __mg_msg0(__mg_cls(wvalue_bits("NSMenuItem")), wvalue_bits("separatorItem")))
    else
      enabled = 1 ## i64
      if ffi_call_i32_3(msg_fp, t, __mg_sel(wvalue_bits("hasPrefix:")), __mg_nsstr_wv(wvalue_bits("!"))) != 0
        enabled = 0
        t = __mg_msg1(t, wvalue_bits("substringFromIndex:"), 1)
      it = __mg_msg0(__mg_msg3(__mg_msg0(__mg_cls(wvalue_bits("NSMenuItem")), wvalue_bits("alloc")), wvalue_bits("initWithTitle:action:keyEquivalent:"), t, __mg_sel(wvalue_bits("pick:")), __mg_nsstr_wv(wvalue_bits(""))), wvalue_bits("autorelease"))
      __mg_msg1(it, wvalue_bits("setTarget:"), target)
      __mg_msg1(it, wvalue_bits("setTag:"), i)
      __mg_msg1(it, wvalue_bits("setEnabled:"), enabled)
      __mg_msg1(m, wvalue_bits("addItem:"), it)
    i += 1
  view = raw_load_u64(gw, 48) ## i64
  b = stack_alloc(32)
  __gfx_view_bounds(view, b)
  px = __mg_num(x_v)
  py = raw_load_f64(b, 24) - __mg_num(y_v)
  # popUpMenuPositioningItem:atLocation:inView: -> (id, SEL, id, NSPoint{d0,d1}, id)
  __gfx_popup_menu(msg_fp, m, __mg_sel(wvalue_bits("popUpMenuPositioningItem:atLocation:inView:")), 0, raw_f64_to_bits(px), raw_f64_to_bits(py), view)
  picked = raw_load_i64(pick_box, 0)
  __mg_pool_pop(pool)
  __wv_box_int(picked)

fn __gfx_popup_menu(fp, recv, sel, item, px_bits, py_bits, view) (i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %x = bitcast i64 %px_bits to double
    %y = bitcast i64 %py_bits to double
    %r = call i32 %fn(i64 %recv, i64 %sel, i64 %item, double %x, double %y, i64 %view)
    %ext = sext i32 %r to i64
    ret i64 %ext
  IR

# ---- Photos (`w_gfx_photos_add`, `w_gfx_photos_status`) ----

fn w_gfx_photos_add(path_v) (i64) i64
  Tungsten.export!("w_gfx_photos_add")
  __mg_require_macos(wvalue_bits("gfx.photos_add: requires macOS"))
  st = __mg_init_objc()
  mtx = raw_load_u64(st, 288) ## i64
  pthread_mutex_lock(mtx)
  if raw_load_u64(st, 400) == 0
    raw_store_u64(st, 400, __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("NSMutableDictionary")), wvalue_bits("alloc")), wvalue_bits("init")) ## u64)
  ticket = raw_load_u64(st, 408) ## i64
  raw_store_u64(st, 408, (ticket + 1) ## u64)
  res_dict = raw_load_u64(st, 400) ## i64
  pthread_mutex_unlock(mtx)
  __mg_fw(192, wvalue_bits("/System/Library/Frameworks/Photos.framework/Photos"))
  lib = __mg_cls(wvalue_bits("PHPhotoLibrary"))
  if lib == 0
    pthread_mutex_lock(mtx)
    __mg_msg2(res_dict, wvalue_bits("setObject:forKey:"), __mg_nsstr_wv(wvalue_bits("Photos isn't available")), __mg_msg1(__mg_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithLongLong:"), ticket))
    pthread_mutex_unlock(mtx)
  __wv_box_int(ticket)

fn w_gfx_photos_status(ticket_v) (i64) i64
  Tungsten.export!("w_gfx_photos_status")
  __mg_require_macos(wvalue_bits("gfx.photos_status: requires macOS"))
  st = __mg_init_objc()
  mtx = raw_load_u64(st, 288) ## i64
  pthread_mutex_lock(mtx)
  res_dict = raw_load_u64(st, 400) ## i64
  r = res_dict != 0 ? __mg_msg1(res_dict, wvalue_bits("objectForKey:"), __mg_msg1(__mg_cls(wvalue_bits("NSNumber")), wvalue_bits("numberWithLongLong:"), __mg_int(ticket_v))) : 0
  pthread_mutex_unlock(mtx)
  if r == 0
    return 0
  if ffi_call_i32_3(raw_load_u64(st, 16) ## i64, r, __mg_sel(wvalue_bits("isKindOfClass:")), __mg_cls(wvalue_bits("NSNumber"))) != 0
    return 2
  __mg_wv_from_nsstr(r)

# ---- Synthesized Input (`w_gfx_post_event`) ----

fn __gfx_mouse_event_new(fp, cls, sel, etype, wx_bits, wy_bits, flags, ts_bits, wnum, clicks, press_bits) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %wx = bitcast i64 %wx_bits to double
    %wy = bitcast i64 %wy_bits to double
    %ts = bitcast i64 %ts_bits to double
    %pr32 = trunc i64 %press_bits to i32
    %pr = bitcast i32 %pr32 to float
    %r = call i64 %fn(i64 %cls, i64 %sel, i64 %etype, double %wx, double %wy, i64 %flags, double %ts, i64 %wnum, i64 0, i64 0, i64 %clicks, float %pr)
    ret i64 %r
  IR

fn __gfx_key_event_new(fp, cls, sel, etype, wx_bits, wy_bits, flags, ts_bits, wnum, chars, keycode) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %wx = bitcast i64 %wx_bits to double
    %wy = bitcast i64 %wy_bits to double
    %ts = bitcast i64 %ts_bits to double
    %kc = trunc i64 %keycode to i16
    %r = call i64 %fn(i64 %cls, i64 %sel, i64 %etype, double %wx, double %wy, i64 %flags, double %ts, i64 %wnum, i64 0, i64 %chars, i64 %chars, i8 0, i16 zeroext %kc)
    ret i64 %r
  IR

fn __gfx_cgevent_scroll2(fp, unit, wc, dy, dx) (i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %u = trunc i64 %unit to i32
    %w = trunc i64 %wc to i32
    %y = trunc i64 %dy to i32
    %x = trunc i64 %dx to i32
    %r = call i64 %fn(i64 0, i32 %u, i32 %w, i32 %y, i32 %x)
    ret i64 %r
  IR

fn w_gfx_post_event(window_v, kind_v, x_v, y_v, a_v, b_v, mods_v, text_v) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_post_event")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.post_event: not a window"))
  __gfx_require_main(wvalue_bits("gfx.post_event"))
  kind = __mg_int(kind_v)
  x = __mg_num(x_v)
  y = __mg_num(y_v)
  a = __mg_num(a_v)
  b = __mg_num(b_v)
  mods = __mg_int(mods_v)
  win = raw_load_u64(gw, 32) ## i64
  view = raw_load_u64(gw, 48) ## i64
  flags = __gfx_flags_of(mods)
  pool = __mg_pool_push()
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  bounds = stack_alloc(32)
  __gfx_view_bounds(view, bounds)
  wp = stack_alloc(16)
  ffi_call_2i_2d_1i_ret_2d(msg_fp, view, __mg_sel(wvalue_bits("convertPoint:toView:")), raw_f64_to_bits(x), raw_f64_to_bits(raw_load_f64(bounds, 24) - y), 0, wp)
  ts = __mg_msg_f64_0(__mg_msg0(__mg_cls(wvalue_bits("NSProcessInfo")), wvalue_bits("processInfo")), wvalue_bits("systemUptime"))
  wnum = __mg_msg0(win, wvalue_bits("windowNumber"))
  ev_cls = __mg_cls(wvalue_bits("NSEvent"))

  if kind >= 4 && kind <= 7
    btn = a ## i64
    # NSEventType: LeftDown=1, LeftUp=2, RightDown=3, RightUp=4, Moved=5, LeftDrag=6, RightDrag=7, OtherDown=25, OtherUp=26, OtherDrag=27
    etype = 5 ## i64
    if kind == 4
      etype = btn == 1 ? 3 : (btn >= 2 ? 25 : 1)
    elsif kind == 5
      etype = btn == 1 ? 4 : (btn >= 2 ? 26 : 2)
    elsif kind == 7
      etype = btn == 1 ? 7 : (btn >= 2 ? 27 : 6)
    clicks = b > ~0.0 ? (b ## i64) : 1
    pr_bits = __mg_f32_bits(kind == 5 ? ~0.0 : ~1.0)
    ev = __gfx_mouse_event_new(msg_fp, ev_cls, __mg_sel(wvalue_bits("mouseEventWithType:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:")), etype, raw_load_u64(wp, 0) ## i64, raw_load_u64(wp, 8) ## i64, flags, raw_f64_to_bits(ts), wnum, clicks, pr_bits)
    if etype == 1
      __mg_msg1(view, wvalue_bits("mouseDown:"), ev)
    elsif etype == 2
      __mg_msg1(view, wvalue_bits("mouseUp:"), ev)
    elsif etype == 6
      __mg_msg1(view, wvalue_bits("mouseDragged:"), ev)
    elsif etype == 3
      __mg_msg1(view, wvalue_bits("rightMouseDown:"), ev)
    elsif etype == 4
      __mg_msg1(view, wvalue_bits("rightMouseUp:"), ev)
    elsif etype == 7
      __mg_msg1(view, wvalue_bits("rightMouseDragged:"), ev)
    elsif etype == 25
      __mg_msg1(view, wvalue_bits("otherMouseDown:"), ev)
    elsif etype == 26
      __mg_msg1(view, wvalue_bits("otherMouseUp:"), ev)
    elsif etype == 27
      __mg_msg1(view, wvalue_bits("otherMouseDragged:"), ev)
    else
      if x < ~0.0 || y < ~0.0 || x >= raw_load_f64(bounds, 16) || y >= raw_load_f64(bounds, 24)
        __mg_msg1(view, wvalue_bits("mouseExited:"), ev)
      else
        __mg_msg1(view, wvalue_bits("mouseMoved:"), ev)
  elsif kind == 1 || kind == 2
    chars = __mg_nsstr_or(text_v, wvalue_bits(""))
    kc = a ## i64
    if __mg_msg0(chars, wvalue_bits("length")) == 0
      uc = 0 ## i64
      fn_flag = 0 ## i64
      if kc == 123
        uc = 0xF702
        fn_flag = 1
      elsif kc == 124
        uc = 0xF703
        fn_flag = 1
      elsif kc == 125
        uc = 0xF701
        fn_flag = 1
      elsif kc == 126
        uc = 0xF700
        fn_flag = 1
      elsif kc == 115
        uc = 0xF729
        fn_flag = 1
      elsif kc == 119
        uc = 0xF72B
        fn_flag = 1
      elsif kc == 116
        uc = 0xF72C
        fn_flag = 1
      elsif kc == 121
        uc = 0xF72D
        fn_flag = 1
      elsif kc == 117
        uc = 0xF728
        fn_flag = 1
      elsif kc == 36
        uc = 13
      elsif kc == 48
        uc = 9
      elsif kc == 49
        uc = 32
      elsif kc == 51
        uc = 127
      elsif kc == 53
        uc = 27
      if uc != 0
        chars = __gfx_unichar_str(uc)
      if fn_flag != 0
        flags = flags | 0x800000
    # NSEventTypeKeyDown = 10, KeyUp = 11
    ev = __gfx_key_event_new(msg_fp, ev_cls, __mg_sel(wvalue_bits("keyEventWithType:location:modifierFlags:timestamp:windowNumber:context:characters:charactersIgnoringModifiers:isARepeat:keyCode:")), kind == 1 ? 10 : 11, raw_load_u64(wp, 0) ## i64, raw_load_u64(wp, 8) ## i64, flags, raw_f64_to_bits(ts), wnum, chars, kc)
    nsapp = __mg_msg0(__mg_cls(wvalue_bits("NSApplication")), wvalue_bits("sharedApplication"))
    mm = __mg_msg0(nsapp, wvalue_bits("mainMenu"))
    handled = 0 ## i64
    if kind == 1 && (mods & 8) != 0 && mm != 0
      handled = ffi_call_i32_3(msg_fp, mm, __mg_sel(wvalue_bits("performKeyEquivalent:")), ev)
    if handled == 0
      if kind == 1
        __mg_msg1(view, wvalue_bits("keyDown:"), ev)
      else
        __mg_msg1(view, wvalue_bits("keyUp:"), ev)
  elsif kind == 8
    cg = __mg_cg_fw()
    fp_sc = dlsym(cg, __mg_cstr_wv(wvalue_bits("CGEventCreateScrollWheelEvent2")))
    cgev = 0 ## i64
    if fp_sc != 0
      cgev = __gfx_cgevent_scroll2(fp_sc, 0, 2, b ## i64, a ## i64)
    if cgev != 0
      ffi_call_2(dlsym(cg, __mg_cstr_wv(wvalue_bits("CGEventSetFlags"))), cgev, flags)
      nsev = __mg_msg1(ev_cls, wvalue_bits("eventWithCGEvent:"), cgev)
      raw_store_u32(gw, 168, 1)
      raw_store_f64(gw, 176, x)
      raw_store_f64(gw, 184, y)
      __mg_msg1(view, wvalue_bits("scrollWheel:"), nsev)
      raw_store_u32(gw, 168, 0)
      ffi_call_1(dlsym(raw_load_u64(st, 112) ## i64, __mg_cstr_wv(wvalue_bits("CFRelease"))), cgev)
    else
      # direct fallback if CGEventCreateScrollWheelEvent2 unavailable
      sev = stack_alloc(192)
      __gfx_ev_clear(sev)
      raw_store_u32(sev, 0, 8)
      raw_store_f64(sev, 32, x)
      raw_store_f64(sev, 40, y)
      raw_store_f64(sev, 48, a)
      raw_store_f64(sev, 56, b)
      raw_store_u32(sev, 28, 1)
      raw_store_u32(sev, 12, mods ## u32)
      __gfx_push(gw, sev)
  elsif kind == 9
    mev = stack_alloc(192)
    __gfx_ev_clear(mev)
    raw_store_u32(mev, 0, 9)
    raw_store_f64(mev, 32, x)
    raw_store_f64(mev, 40, y)
    raw_store_f64(mev, 48, a)
    raw_store_u32(mev, 12, mods ## u32)
    __gfx_push(gw, mev)
  elsif kind == 15
    path_ns = __mg_nsstr_or(text_v, wvalue_bits(""))
    if __mg_msg0(path_ns, wvalue_bits("length")) == 0
      __mg_pool_pop(pool)
      return 1
    if (a ## i64) == 1
      has_scheme = ffi_call_i32_3(msg_fp, path_ns, __mg_sel(wvalue_bits("containsString:")), __mg_nsstr_wv(wvalue_bits("://")))
      url = has_scheme != 0 ? __mg_msg1(__mg_cls(wvalue_bits("NSURL")), wvalue_bits("URLWithString:"), path_ns) : __mg_msg1(__mg_cls(wvalue_bits("NSURL")), wvalue_bits("fileURLWithPath:"), path_ns)
      if url == 0
        __mg_pool_pop(pool)
        return 1
      pb = __mg_msg0(__mg_cls(wvalue_bits("NSPasteboard")), wvalue_bits("pasteboardWithUniqueName"))
      __mg_msg0(pb, wvalue_bits("clearContents"))
      __mg_msg1(pb, wvalue_bits("writeObjects:"), __mg_msg1(__mg_cls(wvalue_bits("NSArray")), wvalue_bits("arrayWithObject:"), url))
      drag = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("TungstenSyntheticFileDrag")), wvalue_bits("alloc")), wvalue_bits("init"))
      __gfx_set_gw_assoc(drag, pb)
      ok1 = ffi_call_i32_3(msg_fp, view, __mg_sel(wvalue_bits("prepareForDragOperation:")), drag)
      ok2 = ok1 != 0 ? ffi_call_i32_3(msg_fp, view, __mg_sel(wvalue_bits("performDragOperation:")), drag) : 0
      __mg_msg0(drag, wvalue_bits("release"))
      __mg_msg0(pb, wvalue_bits("releaseGlobally"))
      __mg_pool_pop(pool)
      return (ok1 != 0 && ok2 != 0) ? 2 : 1
    nsapp = __mg_msg0(__mg_cls(wvalue_bits("NSApplication")), wvalue_bits("sharedApplication"))
    del = __mg_msg0(nsapp, wvalue_bits("delegate"))
    if del == 0 || __mg_responds(del, wvalue_bits("application:openURLs:")) == 0
      __mg_pool_pop(pool)
      return 1
    url = __mg_msg1(__mg_cls(wvalue_bits("NSURL")), wvalue_bits("fileURLWithPath:"), path_ns)
    __mg_msg2(del, wvalue_bits("application:openURLs:"), nsapp, __mg_msg1(__mg_cls(wvalue_bits("NSArray")), wvalue_bits("arrayWithObject:"), url))
  elsif kind == 12
    nsapp = __mg_msg0(__mg_cls(wvalue_bits("NSApplication")), wvalue_bits("sharedApplication"))
    it = __gfx_find_item(__mg_msg0(nsapp, wvalue_bits("mainMenu")), a ## i64)
    if it == 0 || ffi_call_i32_2(msg_fp, it, __mg_sel(wvalue_bits("isEnabled"))) == 0
      __mg_pool_pop(pool)
      return 1
    m = __mg_msg0(it, wvalue_bits("menu"))
    __mg_msg1(m, wvalue_bits("performActionForItemAtIndex:"), __mg_msg1(m, wvalue_bits("indexOfItem:"), it))
  elsif kind == 11
    if (raw_load_i32(gw, 16) & 2) == 0
      __mg_msg1(win, wvalue_bits("performClose:"), 0)
    else
      del = raw_load_u64(gw, 56) ## i64
      if ffi_call_i32_3(msg_fp, del, __mg_sel(wvalue_bits("windowShouldClose:")), win) != 0
        raw_store_u32(gw, 172, 1)
  else
    __mg_pool_pop(pool)
    __mg_raise_msg(wvalue_bits("gfx.post_event: unknown event kind"))
  __mg_pool_pop(pool)
  2

# ---- Present (Buffer Blit) & Retained 2D/YUV Layer GPU Compositor ----

fn __gfx_present_impl(window_v, buffer_v, width_v, height_v, wait_done) (i64, i64, i64, i64, i64) i64
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.present: not a window"))
  bp = __mtl_buf_obj(buffer_v, wvalue_bits("gfx.present: second arg must be a Metal buffer"))
  bv = WMetalBufferObj.at(bp)
  w = __mg_int(width_v)
  h = __mg_int(height_v)
  if w <= 0 || h <= 0
    return 0
  need = w * h * 4
  if bv$size < need
    __mg_raise_msg(wvalue_bits("gfx.present: buffer smaller than width*height*4"))
  if raw_load_u8(gw, 1) != 0
    return 1
  __gfx_require_main(wvalue_bits("gfx.present"))
  pool = __mg_pool_push()
  layer = raw_load_u64(gw, 40) ## i64
  drawable = __mg_msg0(layer, wvalue_bits("nextDrawable"))
  if drawable == 0
    __mg_pool_pop(pool)
    return 1
  dtex = __mg_msg0(drawable, wvalue_bits("texture"))
  tw = __mg_msg0(dtex, wvalue_bits("width"))
  th = __mg_msg0(dtex, wvalue_bits("height"))
  cw = w > tw ? tw : w
  ch = h > th ? th : h
  cb = __mg_msg0(raw_load_u64(gw, 72) ## i64, wvalue_bits("commandBuffer"))
  blit = __mg_msg0(cb, wvalue_bits("blitCommandEncoder"))
  src_sz = stack_alloc(48)
  dst_or = src_sz + 24
  raw_store_u64(src_sz, 0, cw ## u64)
  raw_store_u64(src_sz, 8, ch ## u64)
  raw_store_u64(src_sz, 16, 1)
  raw_memset(dst_or, 0, 24)
  st = __mg_init_objc()
  ffi_call_11(raw_load_u64(st, 16) ## i64, blit, __mg_sel(wvalue_bits("copyFromBuffer:sourceOffset:sourceBytesPerRow:sourceBytesPerImage:sourceSize:toTexture:destinationSlice:destinationLevel:destinationOrigin:")), bv$handle ## i64, bv$offset, w * 4, need, src_sz, dtex, 0, 0, dst_or)
  __mg_msg0(blit, wvalue_bits("endEncoding"))
  __mg_msg1(cb, wvalue_bits("presentDrawable:"), drawable)
  __mg_msg0(cb, wvalue_bits("commit"))
  if wait_done != 0
    __mg_msg0(cb, wvalue_bits("waitUntilCompleted"))
    if __mg_msg0(cb, wvalue_bits("status")) == 5
      err = __mg_msg0(cb, wvalue_bits("error"))
      msg_wv = w_str_concat(wvalue_bits("gfx.present_wait: "), w_string(__mg_err_cstr(err)))
      __mg_pool_pop(pool)
      __mg_raise_msg(msg_wv)
  __mg_pool_pop(pool)
  2

fn w_gfx_present(window_v, buffer_v, width_v, height_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_present")
  __gfx_present_impl(window_v, buffer_v, width_v, height_v, 0)

fn w_gfx_present_wait(window_v, buffer_v, width_v, height_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_present_wait")
  __gfx_present_impl(window_v, buffer_v, width_v, height_v, 1)

fn __gfx_make_tex(dev, w, h, pf) (i64, i64, i64, i64) i64
  td = __mg_msg4(__mg_cls(wvalue_bits("MTLTextureDescriptor")), wvalue_bits("texture2DDescriptorWithPixelFormat:width:height:mipmapped:"), pf, w, h, 0)
  __mg_msg1(td, wvalue_bits("setUsage:"), 1)
  __mg_msg1(td, wvalue_bits("setStorageMode:"), 0)
  __mg_msg1(dev, wvalue_bits("newTextureWithDescriptor:"), td)

fn __gfx_replace_region(tex, x, y, w, h, ptr, stride) (i64, i64, i64, i64, i64, i64, i64) i64
  reg = stack_alloc(48)
  raw_store_u64(reg, 0, x ## u64)
  raw_store_u64(reg, 8, y ## u64)
  raw_store_u64(reg, 16, 0)
  raw_store_u64(reg, 24, w ## u64)
  raw_store_u64(reg, 32, h ## u64)
  raw_store_u64(reg, 40, 1)
  __mg_msg4(tex, wvalue_bits("replaceRegion:mipmapLevel:withBytes:bytesPerRow:"), reg, 0, ptr, stride)

fn w_gfx_tex_new(window_v, width_v, height_v, bgra_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_tex_new")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.tex_new: not a window"))
  w = __mg_int(width_v)
  h = __mg_int(height_v)
  if w <= 0 || h <= 0 || w > 16384 || h > 16384
    __mg_raise_msg(wvalue_bits("gfx.tex_new: width/height must be in 1..16384"))
  bgra = __mg_truthy(bgra_v)
  ttbl = raw_load_u64(gw, 360) ## i64
  slot = -1 ## i64
  i = 0 ## i64
  while i < 1024 && slot < 0
    if raw_load_u64(ttbl + i * 160, 0) == 0
      slot = i
    i += 1
  if slot < 0
    __mg_raise_msg(wvalue_bits("gfx.tex_new: texture table full (1024)"))
  pool = __mg_pool_push()
  t = __gfx_make_tex(raw_load_u64(gw, 64) ## i64, w, h, bgra != 0 ? 80 : 70)
  __mg_pool_pop(pool)
  if t == 0
    __mg_raise_msg(wvalue_bits("gfx.tex_new: Metal texture allocation failed"))
  sp = ttbl + slot * 160
  raw_memset(sp, 0, 160)
  raw_store_u64(sp, 0, t ## u64)
  raw_store_u8(sp, 32, bgra ## u8)
  __wv_box_int(slot + 1)

fn w_gfx_tex_upload(window_v, tex_id_v, src_v, stride_v, x_v, y_v, w_v, h_v) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_tex_upload")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.tex_upload: not a window"))
  slot = __mg_int(tex_id_v) - 1
  ttbl = raw_load_u64(gw, 360) ## i64
  if slot < 0 || slot >= 1024
    return 1
  sp = ttbl + slot * 160
  tex = raw_load_u64(sp, 0) ## i64
  if tex == 0
    return 1
  tw = __mg_msg0(tex, wvalue_bits("width"))
  th = __mg_msg0(tex, wvalue_bits("height"))
  x = x_v == 0 ? 0 : __mg_int(x_v)
  y = y_v == 0 ? 0 : __mg_int(y_v)
  w = w_v == 0 ? (tw - x) : __mg_int(w_v)
  h = h_v == 0 ? (th - y) : __mg_int(h_v)
  if x < 0 || y < 0 || w <= 0 || h <= 0 || x + w > tw || y + h > th
    return 1
  stride = stride_v == 0 ? (w * 4) : __mg_int(stride_v)
  if stride < w * 4
    __mg_raise_msg(wvalue_bits("gfx.tex_upload: stride < width * 4"))
  min_bytes = (h - 1) * stride + w * 4
  ptr = 0 ## i64
  if __wv_is_int?(src_v)
    ptr = __wv_as_int(src_v)
  elsif __rt_is_array?(src_v) != 0
    am = WArrayMetaView.at(__wv_arr_ptr(src_v))
    eb = am$ebits ## i64
    elem = eb == 8 ? 1 : ((eb == 32 || eb == 33) ? 4 : 0)
    if elem == 0 || (am$size ## i64) * elem < min_bytes
      __mg_raise_msg(wvalue_bits("gfx.tex_upload: invalid array source"))
    ptr = (am$slots ## i64) + (am$start ## i64) * elem
  else
    bp = __mg_unbox_typed(src_v, 15)
    if bp != 0 && WMetalBufferObj.at(bp)$size >= min_bytes
      bv = WMetalBufferObj.at(bp)
      ptr = __mg_msg0(bv$handle ## i64, wvalue_bits("contents")) + bv$offset
  if ptr == 0
    __mg_raise_msg(wvalue_bits("gfx.tex_upload: invalid pixel source"))
  pool = __mg_pool_push()
  __gfx_replace_region(tex, x, y, w, h, ptr, stride)
  __mg_pool_pop(pool)
  2

fn w_gfx_tex_free(window_v, tex_id_v) (i64, i64) i64
  Tungsten.export!("w_gfx_tex_free")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.tex_free: not a window"))
  slot = __mg_int(tex_id_v) - 1
  if slot < 0 || slot >= 1024
    return 1
  sp = (raw_load_u64(gw, 360) ## i64) + slot * 160
  tex = raw_load_u64(sp, 0) ## i64
  if tex == 0
    return 1
  __gfx_surf_release_slot(sp)
  __mg_msg0(tex, wvalue_bits("release"))
  t1 = raw_load_u64(sp, 8) ## i64
  t2 = raw_load_u64(sp, 16) ## i64
  if t1 != 0
    __mg_msg0(t1, wvalue_bits("release"))
  if t2 != 0
    __mg_msg0(t2, wvalue_bits("release"))
  raw_memset(sp, 0, 160)
  2

fn w_gfx_set_color_space(window_v, name_v) (i64, i64) i64
  Tungsten.export!("w_gfx_set_color_space")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.set_color_space: not a window"))
  __gfx_require_main(wvalue_bits("gfx.set_color_space"))
  pool = __mg_pool_push()
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  nm = __mg_nsstr_or(name_v, wvalue_bits("srgb"))
  p3 = (ffi_call_i32_3(msg_fp, nm, __mg_sel(wvalue_bits("isEqualToString:")), __mg_nsstr_wv(wvalue_bits("display_p3"))) != 0 || ffi_call_i32_3(msg_fp, nm, __mg_sel(wvalue_bits("isEqualToString:")), __mg_nsstr_wv(wvalue_bits("p3"))) != 0) ? 1 : 0
  cg = __mg_cg_fw()
  cs_sym = dlsym(cg, __mg_cstr_wv(p3 != 0 ? wvalue_bits("kCGColorSpaceDisplayP3") : wvalue_bits("kCGColorSpaceSRGB")))
  if cs_sym != 0
    cs = ffi_call_1(dlsym(cg, __mg_cstr_wv(wvalue_bits("CGColorSpaceCreateWithName"))), raw_load_u64(cs_sym, 0) ## i64)
    __mg_msg1(raw_load_u64(gw, 40) ## i64, wvalue_bits("setColorspace:"), cs)
    ffi_call_1(dlsym(cg, __mg_cstr_wv(wvalue_bits("CGColorSpaceRelease"))), cs)
  raw_store_u32(gw, 20, p3 ## u32)
  __mg_pool_pop(pool)
  p3 != 0 ? wvalue_bits("display_p3") : wvalue_bits("srgb")

fn w_gfx_display_gamut(window_v) (i64) i64
  Tungsten.export!("w_gfx_display_gamut")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.display_gamut: not a window"))
  sc = __mg_msg0(raw_load_u64(gw, 32) ## i64, wvalue_bits("screen"))
  if sc == 0
    sc = __mg_msg0(__mg_cls(wvalue_bits("NSScreen")), wvalue_bits("mainScreen"))
  st = __mg_init_objc()
  # NSDisplayGamutP3 = 2
  ok = sc != 0 ? ffi_call_i32_3(raw_load_u64(st, 16) ## i64, sc, __mg_sel(wvalue_bits("canRepresentDisplayGamut:")), 2) : 0
  ok != 0 ? wvalue_bits("p3") : wvalue_bits("srgb")

fn w_gfx_display_headroom(window_v) (i64) i64
  Tungsten.export!("w_gfx_display_headroom")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.display_headroom: not a window"))
  sc = __mg_msg0(raw_load_u64(gw, 32) ## i64, wvalue_bits("screen"))
  if sc == 0
    sc = __mg_msg0(__mg_cls(wvalue_bits("NSScreen")), wvalue_bits("mainScreen"))
  v = sc != 0 ? __mg_msg_f64_0(sc, wvalue_bits("maximumPotentialExtendedDynamicRangeColorComponentValue")) : ~1.0
  w_float(v > ~0.0 ? v : ~1.0)

fn w_gfx_tex_set_space(window_v, tex_id_v, name_v) (i64, i64, i64) i64
  Tungsten.export!("w_gfx_tex_set_space")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.tex_set_space: not a window"))
  slot = __mg_int(tex_id_v) - 1
  if slot < 0 || slot >= 1024
    return 1
  sp = (raw_load_u64(gw, 360) ## i64) + slot * 160
  if raw_load_u64(sp, 0) == 0
    return 1
  pool = __mg_pool_push()
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  nm = __mg_nsstr_or(name_v, wvalue_bits("srgb"))
  p3 = (ffi_call_i32_3(msg_fp, nm, __mg_sel(wvalue_bits("isEqualToString:")), __mg_nsstr_wv(wvalue_bits("display_p3"))) != 0 || ffi_call_i32_3(msg_fp, nm, __mg_sel(wvalue_bits("isEqualToString:")), __mg_nsstr_wv(wvalue_bits("p3"))) != 0) ? 1 : 0
  raw_store_u8(sp, 35, p3 ## u8)
  __mg_pool_pop(pool)
  2

fn w_gfx_tex_new_yuv(window_v, width_v, height_v, cw_v, ch_v, sixteen_v) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_tex_new_yuv")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.tex_new_yuv: not a window"))
  w = __mg_int(width_v)
  h = __mg_int(height_v)
  cw = __mg_int(cw_v)
  ch = __mg_int(ch_v)
  if w <= 0 || h <= 0 || w > 16384 || h > 16384 || cw <= 0 || ch <= 0 || cw > w || ch > h
    __mg_raise_msg(wvalue_bits("gfx.tex_new_yuv: bad plane sizes"))
  fmt16 = __mg_truthy(sixteen_v)
  ttbl = raw_load_u64(gw, 360) ## i64
  slot = -1 ## i64
  i = 0 ## i64
  while i < 1024 && slot < 0
    if raw_load_u64(ttbl + i * 160, 0) == 0
      slot = i
    i += 1
  if slot < 0
    __mg_raise_msg(wvalue_bits("gfx.tex_new_yuv: texture table full"))
  pool = __mg_pool_push()
  dev = raw_load_u64(gw, 64) ## i64
  # MTLPixelFormatR8Unorm = 10, R16Unorm = 20
  pf = fmt16 != 0 ? 20 : 10
  ty = __gfx_make_tex(dev, w, h, pf)
  tu = __gfx_make_tex(dev, cw, ch, pf)
  tv = __gfx_make_tex(dev, cw, ch, pf)
  __mg_pool_pop(pool)
  if ty == 0 || tu == 0 || tv == 0
    __mg_raise_msg(wvalue_bits("gfx.tex_new_yuv: texture allocation failed"))
  sp = ttbl + slot * 160
  raw_memset(sp, 0, 160)
  raw_store_u64(sp, 0, ty ## u64)
  raw_store_u64(sp, 8, tu ## u64)
  raw_store_u64(sp, 16, tv ## u64)
  raw_store_u8(sp, 33, 1)
  raw_store_u8(sp, 34, fmt16 ## u8)
  __wv_box_int(slot + 1)

fn __gfx_plane_ptr(v, esize, need) (i64, i64, i64) i64
  if __rt_is_array?(v) == 0
    __mg_raise_msg(wvalue_bits("gfx.tex_upload_yuv: planes must be u8\[] / u16\[]"))
  am = WArrayMetaView.at(__wv_arr_ptr(v))
  eb = am$ebits ## i64
  elem = (eb == 8 || eb == 108) ? 1 : ((eb == 16 || eb == 116) ? 2 : 0)
  if elem != esize || (am$size ## i64) < need
    __mg_raise_msg(wvalue_bits("gfx.tex_upload_yuv: plane type/size mismatch"))
  (am$slots ## i64) + (am$start ## i64) * elem

fn __gfx_store_yuv_params(sp, params_v, p0_override, interleaved) (i64, i64, f64, i64) i64
  pr = stack_alloc(200)
  raw_memset(pr, 0, 200)
  npr = (WArrayMetaView.at(__wv_arr_ptr(params_v))$size ## i64) >= 25 ? 25 : 15
  i = 0 ## i64
  while i < npr
    raw_store_f64(pr, i << 3, __mg_num(w_array_get(params_v, __wv_box_int(i))))
    i += 1
  p = sp + 64
  raw_memset(p, 0, 96)
  i = 0 ## i64
  while i < 8
    raw_store_f32(p, i << 2, raw_load_f64(pr, (6 + i) << 3) ## f32)
    i += 1
  if p0_override > ~0.0
    raw_store_f32(p, 0, p0_override ## f32)
  raw_store_f32(p, 32, raw_load_f64(pr, 14 << 3) ## f32)
  tr = raw_load_f64(pr, 15 << 3)
  raw_store_f32(p, 36, tr ## f32)
  raw_store_f32(p, 40, (tr == ~16.0 || tr == ~18.0) ? (~1.0 ## f32) : (~0.0 ## f32))
  raw_store_f32(p, 44, interleaved != 0 ? (~1.0 ## f32) : (~0.0 ## f32))
  r = 0 ## i64
  while r < 3
    k = 0 ## i64
    while k < 3
      raw_store_f32(p, (12 + r * 4 + k) << 2, raw_load_f64(pr, (16 + r * 3 + k) << 3) ## f32)
      k += 1
    r += 1
  pr

fn w_gfx_tex_upload_yuv(window_v, tex_id_v, planes_v, params_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_tex_upload_yuv")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.tex_upload_yuv: not a window"))
  slot = __mg_int(tex_id_v) - 1
  if slot < 0 || slot >= 1024
    return 1
  sp = (raw_load_u64(gw, 360) ## i64) + slot * 160
  ty = raw_load_u64(sp, 0) ## i64
  if ty == 0 || raw_load_u8(sp, 33) == 0
    return 1
  if __rt_is_array?(planes_v) == 0 || (WArrayMetaView.at(__wv_arr_ptr(planes_v))$size ## i64) < 3
    __mg_raise_msg(wvalue_bits("gfx.tex_upload_yuv: planes must be \[y, cb, cr]"))
  if __rt_is_array?(params_v) == 0 || (WArrayMetaView.at(__wv_arr_ptr(params_v))$size ## i64) < 15
    __mg_raise_msg(wvalue_bits("gfx.tex_upload_yuv: params needs 15 numbers"))
  es = raw_load_u8(sp, 34) != 0 ? 2 : 1
  tu = raw_load_u64(sp, 8) ## i64
  tv = raw_load_u64(sp, 16) ## i64
  w = __mg_msg0(ty, wvalue_bits("width"))
  h = __mg_msg0(ty, wvalue_bits("height"))
  cw = __mg_msg0(tu, wvalue_bits("width"))
  ch = __mg_msg0(tu, wvalue_bits("height"))
  ys = __mg_num(w_array_get(params_v, __wv_box_int(0))) ## i64
  cs = __mg_num(w_array_get(params_v, __wv_box_int(1))) ## i64
  x0 = __mg_num(w_array_get(params_v, __wv_box_int(2))) ## i64
  y0 = __mg_num(w_array_get(params_v, __wv_box_int(3))) ## i64
  cx0 = __mg_num(w_array_get(params_v, __wv_box_int(4))) ## i64
  cy0 = __mg_num(w_array_get(params_v, __wv_box_int(5))) ## i64
  kind14 = __mg_num(w_array_get(params_v, __wv_box_int(14)))
  if ys < x0 + w || (kind14 != ~1.0 && cs < cx0 + cw)
    __mg_raise_msg(wvalue_bits("gfx.tex_upload_yuv: stride smaller than visible width"))
  py = __gfx_plane_ptr(w_array_get(planes_v, __wv_box_int(0)), es, (y0 + h - 1) * ys + x0 + w)
  pu = 0 ## i64
  pv = 0 ## i64
  if kind14 != ~1.0
    pu = __gfx_plane_ptr(w_array_get(planes_v, __wv_box_int(1)), es, (cy0 + ch - 1) * cs + cx0 + cw)
    pv = __gfx_plane_ptr(w_array_get(planes_v, __wv_box_int(2)), es, (cy0 + ch - 1) * cs + cx0 + cw)
  pool = __mg_pool_push()
  if raw_load_u64(sp, 56) != 0
    __gfx_surf_release_slot(sp)
    dev = raw_load_u64(gw, 64) ## i64
    pf = es == 2 ? 20 : 10
    __mg_msg0(ty, wvalue_bits("release"))
    __mg_msg0(tu, wvalue_bits("release"))
    __mg_msg0(tv, wvalue_bits("release"))
    ty = __gfx_make_tex(dev, w, h, pf)
    tu = __gfx_make_tex(dev, cw, ch, pf)
    tv = __gfx_make_tex(dev, cw, ch, pf)
    raw_store_u64(sp, 0, ty ## u64)
    raw_store_u64(sp, 8, tu ## u64)
    raw_store_u64(sp, 16, tv ## u64)
  __gfx_replace_region(ty, 0, 0, w, h, py + (y0 * ys + x0) * es, ys * es)
  if pu != 0
    __gfx_replace_region(tu, 0, 0, cw, ch, pu + (cy0 * cs + cx0) * es, cs * es)
    __gfx_replace_region(tv, 0, 0, cw, ch, pv + (cy0 * cs + cx0) * es, cs * es)
  __gfx_store_yuv_params(sp, params_v, ~0.0, 0)
  __mg_pool_pop(pool)
  2

fn w_gfx_tex_set_surface(window_v, tex_id_v, pb_v, params_v) (i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_tex_set_surface")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.tex_set_surface: not a window"))
  slot = __mg_int(tex_id_v) - 1
  if slot < 0 || slot >= 1024
    return 1
  sp = (raw_load_u64(gw, 360) ## i64) + slot * 160
  if raw_load_u64(sp, 0) == 0 || raw_load_u8(sp, 33) == 0
    return 1
  pb = __mg_int(pb_v)
  cv = __mg_cv_fw()
  if pb == 0 || cv == 0
    return 1
  if ffi_call_1(dlsym(cv, __mg_cstr_wv(wvalue_bits("CVPixelBufferGetPlaneCount"))), pb) != 2
    return 1
  if __rt_is_array?(params_v) == 0 || (WArrayMetaView.at(__wv_arr_ptr(params_v))$size ## i64) < 15
    __mg_raise_msg(wvalue_bits("gfx.tex_set_surface: params needs 15 numbers"))
  fmt = ffi_call_i32_1(dlsym(cv, __mg_cstr_wv(wvalue_bits("CVPixelBufferGetPixelFormatType"))), pb) & 0xFFFF_FFFF
  # 'x420' = 0x78343230, 'xf20' = 0x78663230, '420v' = 0x34323076, '420f' = 0x34323066
  f16 = (fmt == 0x78343230 || fmt == 0x78663230) ? 1 : 0
  if f16 == 0 && fmt != 0x34323076 && fmt != 0x34323066
    return 1
  pool = __mg_pool_push()
  cache = raw_load_u64(gw, 248) ## i64
  if cache == 0
    c_slot = stack_alloc(8)
    raw_store_u64(c_slot, 0, 0)
    if ffi_call_i32_5(dlsym(cv, __mg_cstr_wv(wvalue_bits("CVMetalTextureCacheCreate"))), 0, 0, raw_load_u64(gw, 64) ## i64, 0, c_slot) != 0
      __mg_pool_pop(pool)
      return 1
    cache = raw_load_u64(c_slot, 0) ## i64
    raw_store_u64(gw, 248, cache ## u64)
  w0 = ffi_call_2(dlsym(cv, __mg_cstr_wv(wvalue_bits("CVPixelBufferGetWidthOfPlane"))), pb, 0)
  h0 = ffi_call_2(dlsym(cv, __mg_cstr_wv(wvalue_bits("CVPixelBufferGetHeightOfPlane"))), pb, 0)
  w1 = ffi_call_2(dlsym(cv, __mg_cstr_wv(wvalue_bits("CVPixelBufferGetWidthOfPlane"))), pb, 1)
  h1 = ffi_call_2(dlsym(cv, __mg_cstr_wv(wvalue_bits("CVPixelBufferGetHeightOfPlane"))), pb, 1)
  cy_s = stack_alloc(16)
  raw_memset(cy_s, 0, 16)
  f_ct = dlsym(cv, __mg_cstr_wv(wvalue_bits("CVMetalTextureCacheCreateTextureFromImage")))
  # R16Unorm=20, R8Unorm=10, RG16Unorm=60, RG8Unorm=30
  r0 = __gfx_cv_create_tex(f_ct, cache, pb, f16 != 0 ? 20 : 10, w0, h0, 0, cy_s)
  r1 = __gfx_cv_create_tex(f_ct, cache, pb, f16 != 0 ? 60 : 30, w1, h1, 1, cy_s + 8)
  cy = raw_load_u64(cy_s, 0) ## i64
  cc = raw_load_u64(cy_s, 8) ## i64
  f_gt = dlsym(cv, __mg_cstr_wv(wvalue_bits("CVMetalTextureGetTexture")))
  ty = cy != 0 ? ffi_call_1(f_gt, cy) : 0
  tc = cc != 0 ? ffi_call_1(f_gt, cc) : 0
  if r0 != 0 || r1 != 0 || ty == 0 || tc == 0
    st = __mg_init_objc()
    f_rel = dlsym(raw_load_u64(st, 112) ## i64, __mg_cstr_wv(wvalue_bits("CFRelease")))
    if cy != 0
      ffi_call_1(f_rel, cy)
    if cc != 0
      ffi_call_1(f_rel, cc)
    __mg_pool_pop(pool)
    return 1
  __gfx_surf_release_slot(sp)
  __mg_msg0(raw_load_u64(sp, 0) ## i64, wvalue_bits("release"))
  if raw_load_u64(sp, 8) != 0
    __mg_msg0(raw_load_u64(sp, 8) ## i64, wvalue_bits("release"))
  if raw_load_u64(sp, 16) != 0
    __mg_msg0(raw_load_u64(sp, 16) ## i64, wvalue_bits("release"))
  __mg_msg0(ty, wvalue_bits("retain"))
  __mg_msg0(tc, wvalue_bits("retain"))
  __mg_msg0(tc, wvalue_bits("retain"))
  raw_store_u64(sp, 0, ty ## u64)
  raw_store_u64(sp, 8, tc ## u64)
  raw_store_u64(sp, 16, tc ## u64)
  raw_store_u8(sp, 34, f16 ## u8)
  raw_store_u64(sp, 40, cy ## u64)
  raw_store_u64(sp, 48, cc ## u64)
  raw_store_u64(sp, 56, ffi_call_1(dlsym(cv, __mg_cstr_wv(wvalue_bits("CVPixelBufferRetain"))), pb) ## u64)
  __gfx_store_yuv_params(sp, params_v, f16 != 0 ? (~65535.0 / ~64.0) : ~255.0, 1)
  __mg_pool_pop(pool)
  2

fn __gfx_cv_create_tex(fp, cache, pb, pf, w, h, plane, out_ptr) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i32 %fn(i64 0, i64 %cache, i64 %pb, i64 0, i64 %pf, i64 %w, i64 %h, i64 %plane, i64 %out_ptr)
    %ext = sext i32 %r to i64
    ret i64 %ext
  IR

fn w_gfx_capture_next(window_v) (i64) i64
  Tungsten.export!("w_gfx_capture_next")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.capture_next: not a window"))
  raw_store_u8(gw, 7, 1)
  0

fn w_gfx_capture_take(window_v) (i64) i64
  Tungsten.export!("w_gfx_capture_take")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.capture_take: not a window"))
  cbuf = raw_load_u64(gw, 320) ## i64
  if cbuf == 0
    return 0
  cw = raw_load_i32(gw, 328) ## i64
  ch = raw_load_i32(gw, 332) ## i64
  n = cw * ch * 4
  bytes = w_array_new_aligned(8, n)
  am = WArrayMetaView.at(__wv_arr_ptr(bytes))
  am$encoding_id = 1
  raw_memcpy(am$slots ## i64, __mg_msg0(cbuf, wvalue_bits("contents")), n)
  __mg_msg0(cbuf, wvalue_bits("release"))
  raw_store_u64(gw, 320, 0)
  out = w_array_new(65, 3)
  w_array_push(out, __wv_box_int(cw))
  w_array_push(out, __wv_box_int(ch))
  w_array_push(out, bytes)
  out

fn __gfx_layer_msl_wv() () i64
  wvalue_bits("#include <metal_stdlib>\nusing namespace metal;\nstruct GfxQuad { float4 dst; float4 uv; float4 col; float4 aux; };\nstruct GfxYuv { float4 a; float4 b; float4 c; float4 m0; float4 m1; float4 m2; };\nstatic inline float gfx_eotf(float tr, float v) {\n  v = max(v, 0.0f);\n  if (tr == 13.0f) return v <= 0.04045f ? v / 12.92f : pow((v + 0.055f) / 1.055f, 2.4f);\n  if (tr == 1.0f || tr == 6.0f || tr == 14.0f || tr == 15.0f) return v < 0.081f ? v / 4.5f : pow((v + 0.099f) / 1.099f, 1.0f / 0.45f);\n  if (tr == 4.0f) return pow(v, 2.2f);\n  if (tr == 5.0f) return pow(v, 2.8f);\n  if (tr == 8.0f) return v;\n  if (tr == 16.0f) { float p = pow(v, 1.0f / 78.84375f); float num = max(p - 0.8359375f, 0.0f); return pow(num / (18.8515625f - 18.6875f * p), 1.0f / 0.1593017578125f) * (10000.0f / 203.0f); }\n  float lin = v <= 0.5f ? (v * v) / 3.0f : (exp((v - 0.55991073f) / 0.17883277f) + 0.28466892f) / 12.0f;\n  return lin * 3.7743f;\n}\nstatic inline float gfx_srgb_oetf(float l) { l = clamp(l, 0.0f, 1.0f); return l <= 0.0031308f ? l * 12.92f : 1.055f * pow(l, 1.0f / 2.4f) - 0.055f; }\nstatic inline float3 gfx_yuv_rgb(float2 uv, texture2d<float> ty, texture2d<float> tu, texture2d<float> tv, sampler lin, constant GfxYuv &p) {\n  float y = ty.sample(lin, uv).r * p.a.x;\n  float2 c2 = tu.sample(lin, uv).rg;\n  float u = c2.x * p.a.x;\n  float v = (p.c.w != 0.0f ? c2.y : tv.sample(lin, uv).r) * p.a.x;\n  float3 rgb;\n  if (p.c.x == 2.0f) rgb = float3(v, y, u) * p.a.y;\n  else { float l = p.a.y * (y - p.a.z); if (p.c.x == 1.0f) rgb = float3(l); else { u -= p.a.w; v -= p.a.w; rgb = float3(l + p.b.x * v, l - p.b.y * u - p.b.z * v, l + p.b.w * u); } }\n  rgb = clamp(rgb * (1.0f / 255.0f), 0.0f, 1.0f);\n  if (p.c.y != 0.0f) {\n    float3 li = float3(gfx_eotf(p.c.y, rgb.r), gfx_eotf(p.c.y, rgb.g), gfx_eotf(p.c.y, rgb.b));\n    float3 o = float3(dot(p.m0.xyz, li), dot(p.m1.xyz, li), dot(p.m2.xyz, li));\n    if (p.c.z != 0.0f) { float mx = max(o.r, max(o.g, o.b)); if (mx > 0.8f) { float t = mx - 0.8f; o *= (0.8f + 0.2f * t / (t + 0.2f)) / mx; } }\n    rgb = float3(gfx_srgb_oetf(o.r), gfx_srgb_oetf(o.g), gfx_srgb_oetf(o.b));\n  }\n  return rgb;\n}\nstatic inline float3 gfx_srgb_to_p3(float3 c) {\n  float3 l = float3(gfx_eotf(13.0f, c.r), gfx_eotf(13.0f, c.g), gfx_eotf(13.0f, c.b));\n  float3 o = float3(dot(float3(0.8224621f, 0.1775380f, 0.0f), l), dot(float3(0.0331941f, 0.9668058f, 0.0f), l), dot(float3(0.0170827f, 0.0723974f, 0.9105199f), l));\n  return float3(gfx_srgb_oetf(o.r), gfx_srgb_oetf(o.g), gfx_srgb_oetf(o.b));\n}\nstatic inline float4 gfx_tex_p3(float4 s, bool premul) { if (s.a <= 0.0f) return s; float3 c = premul ? s.rgb / s.a : s.rgb; c = gfx_srgb_to_p3(c); return float4(premul ? c * s.a : c, s.a); }\nstruct VSOut { float4 pos \[\[position]]; float2 uv; float4 col; float4 aux; };\nvertex VSOut gfx_layer_vs(uint vid \[\[vertex_id]], uint iid \[\[instance_id]], device const GfxQuad *quads \[\[buffer(0)]]) {\n  GfxQuad q = quads\[iid];\n  float2 c = float2((vid & 1u) ? q.dst.z : q.dst.x, (vid & 2u) ? q.dst.w : q.dst.y);\n  float2 t = float2((vid & 1u) ? q.uv.z : q.uv.x, (vid & 2u) ? q.uv.w : q.uv.y);\n  VSOut o; o.pos = float4(c, 0.0f, 1.0f); o.uv = t; o.col = q.col; o.aux = q.aux; return o;\n}\nfragment float4 gfx_layer_fs_alpha(VSOut in \[\[stage_in]], texture2d<float> tex \[\[texture(0)]], texture2d<float> tex_u \[\[texture(1)]], texture2d<float> tex_v \[\[texture(2)]], sampler smp \[\[sampler(0)]], sampler lin \[\[sampler(1)]], constant GfxYuv &yuv \[\[buffer(0)]]) {\n  int mode = int(rint(in.aux.w));\n  if (mode == 5) { float3 rgb = gfx_yuv_rgb(in.uv, tex, tex_u, tex_v, lin, yuv); return float4(rgb * in.col.a, in.col.a); }\n  else if (mode == 0) { float4 s = tex.sample(smp, in.uv); if (in.aux.x > 0.5f) s = gfx_tex_p3(s, true); return s * in.col.a; }\n  else if (mode == 1) { float4 s = tex.sample(smp, in.uv); if (in.aux.x > 0.5f) s = gfx_tex_p3(s, false); float a = s.a * in.col.a; return float4(s.rgb * a, a); }\n  else if (mode == 4) { float a = tex.sample(smp, in.uv).b * in.col.a; return float4(in.col.rgb * a, a); }\n  else { return float4(in.col.rgb * in.col.a, in.col.a); }\n}\n")

fn __gfx_ensure_compositor(gw) (i64) i64
  if raw_load_u64(gw, 216) != 0
    return 0
  dev = raw_load_u64(gw, 64) ## i64
  layer = raw_load_u64(gw, 40) ## i64
  pf = __mg_msg0(layer, wvalue_bits("pixelFormat"))
  sd = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("MTLSamplerDescriptor")), wvalue_bits("alloc")), wvalue_bits("init"))
  __mg_msg1(sd, wvalue_bits("setMinFilter:"), 0)
  __mg_msg1(sd, wvalue_bits("setMagFilter:"), 0)
  __mg_msg1(sd, wvalue_bits("setSAddressMode:"), 0)
  __mg_msg1(sd, wvalue_bits("setTAddressMode:"), 0)
  raw_store_u64(gw, 224, __mg_msg1(dev, wvalue_bits("newSamplerStateWithDescriptor:"), sd) ## u64)
  __mg_msg1(sd, wvalue_bits("setMinFilter:"), 1)
  __mg_msg1(sd, wvalue_bits("setMagFilter:"), 1)
  raw_store_u64(gw, 232, __mg_msg1(dev, wvalue_bits("newSamplerStateWithDescriptor:"), sd) ## u64)
  __mg_msg0(sd, wvalue_bits("release"))

  dt = __gfx_make_tex(dev, 1, 1, 70)
  white = stack_alloc(8)
  raw_store_u32(white, 0, 0xFFFF_FFFF)
  __gfx_replace_region(dt, 0, 0, 1, 1, white, 4)
  raw_store_u64(gw, 240, dt ## u64)

  opts = __mtl_make_compile_opts(0)
  err_slot = stack_alloc(8)
  raw_store_u64(err_slot, 0, 0)
  lib = __mg_msg3(dev, wvalue_bits("newLibraryWithSource:options:error:"), __mg_nsstr_wv(__gfx_layer_msl_wv()), opts, err_slot)
  __mg_msg0(opts, wvalue_bits("release"))
  if lib == 0
    __mg_raise_msg(wvalue_bits("gfx.present_layers: shader compile failed"))
  vs = __mg_msg1(lib, wvalue_bits("newFunctionWithName:"), __mg_nsstr_wv(wvalue_bits("gfx_layer_vs")))
  fs = __mg_msg1(lib, wvalue_bits("newFunctionWithName:"), __mg_nsstr_wv(wvalue_bits("gfx_layer_fs_alpha")))
  pd = __mg_msg0(__mg_msg0(__mg_cls(wvalue_bits("MTLRenderPipelineDescriptor")), wvalue_bits("alloc")), wvalue_bits("init"))
  __mg_msg1(pd, wvalue_bits("setVertexFunction:"), vs)
  __mg_msg1(pd, wvalue_bits("setFragmentFunction:"), fs)
  ca = __mg_msg1(__mg_msg0(pd, wvalue_bits("colorAttachments")), wvalue_bits("objectAtIndexedSubscript:"), 0)
  __mg_msg1(ca, wvalue_bits("setPixelFormat:"), pf)
  __mg_msg1(ca, wvalue_bits("setBlendingEnabled:"), 1)
  __mg_msg1(ca, wvalue_bits("setSourceRGBBlendFactor:"), 1)
  __mg_msg1(ca, wvalue_bits("setDestinationRGBBlendFactor:"), 5)
  __mg_msg1(ca, wvalue_bits("setSourceAlphaBlendFactor:"), 1)
  __mg_msg1(ca, wvalue_bits("setDestinationAlphaBlendFactor:"), 5)
  raw_store_u64(err_slot, 0, 0)
  pso = __mg_msg2(dev, wvalue_bits("newRenderPipelineStateWithDescriptor:error:"), pd, err_slot)
  __mg_msg0(pd, wvalue_bits("release"))
  __mg_msg0(fs, wvalue_bits("release"))
  __mg_msg0(vs, wvalue_bits("release"))
  __mg_msg0(lib, wvalue_bits("release"))
  if pso == 0
    __mg_raise_msg(wvalue_bits("gfx.present_layers: failed to create render pipeline"))
  raw_store_u64(gw, 216, pso ## u64)
  0

fn __gfx_draw_prims(fp, enc, sel, ptype, vstart, vcount, icount, base_inst) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    call void %fn(i64 %enc, i64 %sel, i64 %ptype, i64 %vstart, i64 %vcount, i64 %icount, i64 %base_inst)
    ret i64 0
  IR

fn w_gfx_present_layers(window_v, bg_v, cmds_v, n_cmds_v, wait_v) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_gfx_present_layers")
  gw = __gfx_win_arg(window_v, wvalue_bits("gfx.present_layers: not a window"))
  if raw_load_u8(gw, 1) != 0
    return 1
  __gfx_require_main(wvalue_bits("gfx.present_layers"))
  n_cmds = n_cmds_v == 0 ? 0 : __mg_int(n_cmds_v)
  raw_cmds = 0 ## i64
  if n_cmds > 0
    if __rt_is_array?(cmds_v) == 0
      __mg_raise_msg(wvalue_bits("gfx.present_layers: cmds must be Array"))
    am = WArrayMetaView.at(__wv_arr_ptr(cmds_v))
    avail = (am$size ## i64) >> 4
    if n_cmds > avail
      n_cmds = avail
    if am$ebits == -64
      raw_cmds = (am$slots ## i64) + ((am$start ## i64) << 3)
  wait_done = __mg_truthy(wait_v)
  pool = __mg_pool_push()
  __gfx_ensure_compositor(gw)
  drawable = __mg_msg0(raw_load_u64(gw, 40) ## i64, wvalue_bits("nextDrawable"))
  if drawable == 0
    __mg_pool_pop(pool)
    return 1
  dtex = __mg_msg0(drawable, wvalue_bits("texture"))
  dw = __mg_msg0(dtex, wvalue_bits("width"))
  dh = __mg_msg0(dtex, wvalue_bits("height"))
  if dw == 0 || dh == 0
    __mg_pool_pop(pool)
    return 1
  seq = (raw_load_u64(gw, 304) ## i64) + 1
  raw_store_u64(gw, 304, seq ## u64)
  ring = seq % 3
  need_bytes = (n_cmds > 0 ? n_cmds : 1) << 6
  qcap = raw_load_u64(gw, 280 + ring * 8) ## i64
  qbuf = raw_load_u64(gw, 256 + ring * 8) ## i64
  if need_bytes > qcap
    cap = qcap > 0 ? (qcap << 1) : 16384
    while cap < need_bytes
      cap = cap << 1
    if qbuf != 0
      __mg_msg0(qbuf, wvalue_bits("release"))
    qbuf = __mg_msg2(raw_load_u64(gw, 64) ## i64, wvalue_bits("newBufferWithLength:options:"), cap, 0)
    raw_store_u64(gw, 256 + ring * 8, qbuf ## u64)
    raw_store_u64(gw, 280 + ring * 8, cap ## u64)
  quads = __mg_msg0(qbuf, wvalue_bits("contents"))
  meta = raw_malloc((n_cmds > 0 ? n_cmds : 1) * 40)
  out_n = 0 ## i64
  inv_dw = ~2.0 / (dw ## f64)
  inv_dh = ~2.0 / (dh ## f64)
  ttbl = raw_load_u64(gw, 360) ## i64
  c = stack_alloc(128)
  i = 0 ## i64
  while i < n_cmds
    if raw_cmds != 0
      raw_memcpy(c, raw_cmds + (i << 7), 128)
    else
      j = 0 ## i64
      while j < 16
        raw_store_f64(c, j << 3, __mg_num(w_array_get(cmds_v, __wv_box_int((i << 4) + j))))
        j += 1
    kind = raw_load_f64(c, 0) ## i64
    qx = raw_load_f64(c, 16)
    qy = raw_load_f64(c, 24)
    qw = raw_load_f64(c, 32)
    qh = raw_load_f64(c, 40)
    if qw > ~0.0 && qh > ~0.0
      sc_x = 0 ## i64
      sc_y = 0 ## i64
      sc_w = dw
      sc_h = dh
      skip = 0 ## i64
      if raw_load_f64(c, 96) > ~0.0 && raw_load_f64(c, 104) > ~0.0
        cx0 = (raw_load_f64(c, 80) + ~0.5).floor() ## i64
        cy0 = (raw_load_f64(c, 88) + ~0.5).floor() ## i64
        cx1 = (raw_load_f64(c, 80) + raw_load_f64(c, 96) + ~0.5).floor() ## i64
        cy1 = (raw_load_f64(c, 88) + raw_load_f64(c, 104) + ~0.5).floor() ## i64
        if cx0 < 0
          cx0 = 0
        if cy0 < 0
          cy0 = 0
        if cx1 > dw
          cx1 = dw
        if cy1 > dh
          cy1 = dh
        if cx1 <= cx0 || cy1 <= cy0
          skip = 1
        else
          sc_x = cx0
          sc_y = cy0
          sc_w = cx1 - cx0
          sc_h = cy1 - cy0
      if skip == 0 && !(qx + qw <= (sc_x ## f64) || qx >= ((sc_x + sc_w) ## f64) || qy + qh <= (sc_y ## f64) || qy >= ((sc_y + sc_h) ## f64))
        qp = quads + (out_n << 6)
        raw_store_f32(qp, 0, (qx * inv_dw - ~1.0) ## f32)
        raw_store_f32(qp, 4, (~1.0 - qy * inv_dh) ## f32)
        raw_store_f32(qp, 8, ((qx + qw) * inv_dw - ~1.0) ## f32)
        raw_store_f32(qp, 12, (~1.0 - (qy + qh) * inv_dh) ## f32)
        tslot = -1 ## i64
        valid = 1 ## i64
        if kind == 0 || kind == 3 || kind == 4
          slot = ((raw_load_f64(c, 8) + ~0.5).floor() ## i64) - 1
          if slot < 0 || slot >= 1024 || raw_load_u64(ttbl + slot * 160, 0) == 0
            valid = 0
          else
            sp = ttbl + slot * 160
            t = raw_load_u64(sp, 0) ## i64
            raw_store_u64(sp, 24, seq ## u64)
            tslot = slot
            tw = __mg_msg0(t, wvalue_bits("width")) ## f64
            th = __mg_msg0(t, wvalue_bits("height")) ## f64
            sx = raw_load_f64(c, 48)
            sy = raw_load_f64(c, 56)
            sw = raw_load_f64(c, 64)
            sh = raw_load_f64(c, 72)
            if sw <= ~0.0 || sh <= ~0.0
              sx = ~0.0
              sy = ~0.0
              sw = tw
              sh = th
            raw_store_f32(qp, 16, (sx / tw) ## f32)
            raw_store_f32(qp, 20, (sy / th) ## f32)
            raw_store_f32(qp, 24, ((sx + sw) / tw) ## f32)
            raw_store_f32(qp, 28, ((sy + sh) / th) ## f32)
            if kind == 3
              u = (raw_load_f64(c, 112) ## i64) & 0xFFFF_FFFF
              al = raw_load_f64(c, 120) > ~0.0 ? raw_load_f64(c, 120) : ~1.0
              raw_store_f32(qp, 32, ((((u >> 16) & 255) ## f64) / ~255.0) ## f32)
              raw_store_f32(qp, 36, ((((u >> 8) & 255) ## f64) / ~255.0) ## f32)
              raw_store_f32(qp, 40, ((((u & 255) ## f64) / ~255.0)) ## f32)
              raw_store_f32(qp, 44, al ## f32)
              raw_store_f32(qp, 48, ~0.0 ## f32)
              raw_store_f32(qp, 52, ~0.0 ## f32)
              raw_store_f32(qp, 56, ~0.0 ## f32)
              raw_store_f32(qp, 60, ~4.0 ## f32)
            else
              al = raw_load_f64(c, 112) > ~0.0 ? raw_load_f64(c, 112) : ~1.0
              raw_store_f32(qp, 32, ~1.0 ## f32)
              raw_store_f32(qp, 36, ~1.0 ## f32)
              raw_store_f32(qp, 40, ~1.0 ## f32)
              raw_store_f32(qp, 44, al ## f32)
              p3_conv = (raw_load_i32(gw, 20) != 0 && raw_load_u8(sp, 33) == 0 && raw_load_u8(sp, 35) == 0) ? ~1.0 : ~0.0
              raw_store_f32(qp, 48, p3_conv ## f32)
              raw_store_f32(qp, 52, ~0.0 ## f32)
              raw_store_f32(qp, 56, ~0.0 ## f32)
              mode_f = raw_load_u8(sp, 33) != 0 ? ~5.0 : (kind == 4 ? ~1.0 : ~0.0)
              raw_store_f32(qp, 60, mode_f ## f32)
        else
          raw_store_f32(qp, 16, ~0.0 ## f32)
          raw_store_f32(qp, 20, ~0.0 ## f32)
          raw_store_f32(qp, 24, ~1.0 ## f32)
          raw_store_f32(qp, 28, ~1.0 ## f32)
          u = (raw_load_f64(c, 8) ## i64) & 0xFFFF_FFFF
          raw_store_f32(qp, 32, ((((u >> 16) & 255) ## f64) / ~255.0) ## f32)
          raw_store_f32(qp, 36, ((((u >> 8) & 255) ## f64) / ~255.0) ## f32)
          raw_store_f32(qp, 40, ((((u & 255) ## f64) / ~255.0)) ## f32)
          raw_store_f32(qp, 44, ((((u >> 24) & 255) ## f64) / ~255.0) ## f32)
          raw_store_f32(qp, 48, ~0.0 ## f32)
          raw_store_f32(qp, 52, ~0.0 ## f32)
          raw_store_f32(qp, 56, ~0.0 ## f32)
          raw_store_f32(qp, 60, ~2.0 ## f32)
        if valid != 0
          mp = meta + out_n * 40
          raw_store_u64(mp, 0, tslot ## u64)
          raw_store_u64(mp, 8, sc_x ## u64)
          raw_store_u64(mp, 16, sc_y ## u64)
          raw_store_u64(mp, 24, sc_w ## u64)
          raw_store_u64(mp, 32, sc_h ## u64)
          out_n += 1
    i += 1

  bg = __mg_int(bg_v) & 0xFFFF_FFFF
  bgr = (((bg >> 16) & 255) ## f64) / ~255.0
  bgg = (((bg >> 8) & 255) ## f64) / ~255.0
  bgb = (((bg & 255) ## f64) / ~255.0)
  rp = __mg_msg0(__mg_cls(wvalue_bits("MTLRenderPassDescriptor")), wvalue_bits("renderPassDescriptor"))
  ca = __mg_msg1(__mg_msg0(rp, wvalue_bits("colorAttachments")), wvalue_bits("objectAtIndexedSubscript:"), 0)
  __mg_msg1(ca, wvalue_bits("setTexture:"), dtex)
  __mg_msg1(ca, wvalue_bits("setLoadAction:"), 2)
  __mg_msg1(ca, wvalue_bits("setStoreAction:"), 1)
  st = __mg_init_objc()
  msg_fp = raw_load_u64(st, 16) ## i64
  ffi_call_2i_4d(msg_fp, ca, __mg_sel(wvalue_bits("setClearColor:")), raw_f64_to_bits(bgr), raw_f64_to_bits(bgg), raw_f64_to_bits(bgb), raw_f64_to_bits(~1.0))

  cb = __mg_msg0(raw_load_u64(gw, 72) ## i64, wvalue_bits("commandBuffer"))
  enc = __mg_msg1(cb, wvalue_bits("renderCommandEncoderWithDescriptor:"), rp)
  __mg_msg1(enc, wvalue_bits("setRenderPipelineState:"), raw_load_u64(gw, 216) ## i64)
  __mg_msg3(enc, wvalue_bits("setVertexBuffer:offset:atIndex:"), qbuf, 0, 0)
  __mg_msg2(enc, wvalue_bits("setFragmentSamplerState:atIndex:"), raw_load_u64(gw, 224) ## i64, 0)
  __mg_msg2(enc, wvalue_bits("setFragmentSamplerState:atIndex:"), raw_load_u64(gw, 232) ## i64, 1)
  cur_tex = raw_load_u64(gw, 240) ## i64
  __mg_msg2(enc, wvalue_bits("setFragmentTexture:atIndex:"), cur_tex, 0)
  __mg_msg2(enc, wvalue_bits("setFragmentTexture:atIndex:"), cur_tex, 1)
  __mg_msg2(enc, wvalue_bits("setFragmentTexture:atIndex:"), cur_tex, 2)
  zy = stack_alloc(96)
  raw_memset(zy, 0, 96)
  __mg_msg3(enc, wvalue_bits("setFragmentBytes:length:atIndex:"), zy, 96, 0)
  cur_sc = stack_alloc(32)
  raw_store_u64(cur_sc, 0, 0)
  raw_store_u64(cur_sc, 8, 0)
  raw_store_u64(cur_sc, 16, dw ## u64)
  raw_store_u64(cur_sc, 24, dh ## u64)
  __mg_msg1(enc, wvalue_bits("setScissorRect:"), cur_sc)
  sel_dp = __mg_sel(wvalue_bits("drawPrimitives:vertexStart:vertexCount:instanceCount:baseInstance:"))

  idx = 0 ## i64
  while idx < out_n
    mp = meta + idx * 40
    ts = raw_load_i64(mp, 0)
    sp = ts >= 0 ? (ttbl + ts * 160) : 0
    want_tex = sp != 0 ? (raw_load_u64(sp, 0) ## i64) : cur_tex
    if want_tex != cur_tex
      cur_tex = want_tex
      __mg_msg2(enc, wvalue_bits("setFragmentTexture:atIndex:"), cur_tex, 0)
      if sp != 0 && raw_load_u8(sp, 33) != 0
        __mg_msg2(enc, wvalue_bits("setFragmentTexture:atIndex:"), raw_load_u64(sp, 8) ## i64, 1)
        __mg_msg2(enc, wvalue_bits("setFragmentTexture:atIndex:"), raw_load_u64(sp, 16) ## i64, 2)
        __mg_msg3(enc, wvalue_bits("setFragmentBytes:length:atIndex:"), sp + 64, 96, 0)
    __mg_msg1(enc, wvalue_bits("setScissorRect:"), mp + 8)
    __gfx_draw_prims(msg_fp, enc, sel_dp, 4, 0, 4, 1, idx)
    idx += 1

  __mg_msg0(enc, wvalue_bits("endEncoding"))
  capturing = raw_load_u8(gw, 7) ## i64
  if capturing != 0
    raw_store_u8(gw, 7, 0)
    old_cb = raw_load_u64(gw, 320) ## i64
    if old_cb != 0
      __mg_msg0(old_cb, wvalue_bits("release"))
      raw_store_u64(gw, 320, 0)
    cbuf = __mg_msg2(raw_load_u64(gw, 64) ## i64, wvalue_bits("newBufferWithLength:options:"), dw * dh * 4, 0)
    if cbuf != 0
      bl = __mg_msg0(cb, wvalue_bits("blitCommandEncoder"))
      so = stack_alloc(48)
      raw_memset(so, 0, 24)
      raw_store_u64(so + 24, 0, dw ## u64)
      raw_store_u64(so + 24, 8, dh ## u64)
      raw_store_u64(so + 24, 16, 1)
      ffi_call_11(msg_fp, bl, __mg_sel(wvalue_bits("copyFromTexture:sourceSlice:sourceLevel:sourceOrigin:sourceSize:toBuffer:destinationOffset:destinationBytesPerRow:destinationBytesPerImage:")), dtex, 0, 0, so, so + 24, cbuf, 0, dw * 4, dw * dh * 4)
      __mg_msg0(bl, wvalue_bits("endEncoding"))
      raw_store_u64(gw, 320, cbuf ## u64)
      raw_store_u32(gw, 328, dw ## u32)
      raw_store_u32(gw, 332, dh ## u32)
  __mg_msg1(cb, wvalue_bits("presentDrawable:"), drawable)
  __mg_msg0(cb, wvalue_bits("commit"))
  if wait_done != 0 || capturing != 0
    __mg_msg0(cb, wvalue_bits("waitUntilCompleted"))
  raw_free(meta)
  __mg_pool_pop(pool)
  2

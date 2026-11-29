# core/runtime/ffi_primitives.w — Pure-Tungsten FFI Struct Views & Indirect Call Trampolines.
#
# Zero-Core low-level ABI layer used by platform bridges (`bridges_metal_gfx.w`,
# `bridges_quartz_media.w`, `bridges_compute.w`) and `objc_ffi.w`.

# ---- Raw Runtime & Platform Struct Views (`- data (raw)`) ----

+ RawWArray
  - data (raw)
    u8 flags
    i8 ebits
    u8 encoding_id
    u8 gc_flags
    i32 start
    i32 size
    i32 cap
    u64 slots

+ RawWBigArray
  - data (raw)
    u8 type
    i8 ebits
    u8 flags
    u8 pad0
    i32 pad1
    i64 start
    i64 size
    i64 cap
    u64 slots

+ RawWMmap
  - data (raw)
    u8 type
    u8 closed
    u16 pad0
    i32 pad1
    u64 data
    i64 size

+ ObjCBlockDescriptor
  - data (raw)
    u64 reserved
    u64 size

+ ObjCStackBlock
  - data (raw)
    u64 isa
    i32 flags
    i32 reserved
    u64 invoke
    u64 descriptor
    u64 ctx0
    u64 ctx1

+ RawCGPoint
  - data (raw)
    f64 x
    f64 y

+ RawCGRect
  - data (raw)
    f64 x
    f64 y
    f64 w
    f64 h

+ RawCGAffineTransform
  - data (raw)
    f64 a
    f64 b
    f64 c
    f64 d
    f64 tx
    f64 ty

# ---- Cross-Arch Indirect Call Trampolines (`ll <<~IR`) ----

fn ffi_call_0(fp) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i64 %fn()
    ret i64 %r
  IR

fn ffi_call_1(fp, a0) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i64 %fn(i64 %a0)
    ret i64 %r
  IR

fn ffi_call_2(fp, a0, a1) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i64 %fn(i64 %a0, i64 %a1)
    ret i64 %r
  IR

fn ffi_call_3(fp, a0, a1, a2) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i64 %fn(i64 %a0, i64 %a1, i64 %a2)
    ret i64 %r
  IR

fn ffi_call_4(fp, a0, a1, a2, a3) (i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i64 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3)
    ret i64 %r
  IR

fn ffi_call_5(fp, a0, a1, a2, a3, a4) (i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i64 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4)
    ret i64 %r
  IR

fn ffi_call_6(fp, a0, a1, a2, a3, a4, a5) (i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i64 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5)
    ret i64 %r
  IR

fn ffi_call_7(fp, a0, a1, a2, a3, a4, a5, a6) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i64 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6)
    ret i64 %r
  IR

fn ffi_call_8(fp, a0, a1, a2, a3, a4, a5, a6, a7) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i64 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6, i64 %a7)
    ret i64 %r
  IR

fn ffi_call_9(fp, a0, a1, a2, a3, a4, a5, a6, a7, a8) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i64 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6, i64 %a7, i64 %a8)
    ret i64 %r
  IR

fn ffi_call_10(fp, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i64 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6, i64 %a7, i64 %a8, i64 %a9)
    ret i64 %r
  IR

# Signed 32-bit return (`int` / `OSStatus` / `Boolean` / `BOOL`)
fn ffi_call_i32_1(fp, a0) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i32 %fn(i64 %a0)
    %ext = sext i32 %r to i64
    ret i64 %ext
  IR

fn ffi_call_i32_2(fp, a0, a1) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i32 %fn(i64 %a0, i64 %a1)
    %ext = sext i32 %r to i64
    ret i64 %ext
  IR

fn ffi_call_i32_3(fp, a0, a1, a2) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i32 %fn(i64 %a0, i64 %a1, i64 %a2)
    %ext = sext i32 %r to i64
    ret i64 %ext
  IR

fn ffi_call_i32_4(fp, a0, a1, a2, a3) (i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i32 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3)
    %ext = sext i32 %r to i64
    ret i64 %ext
  IR

fn ffi_call_i32_5(fp, a0, a1, a2, a3, a4) (i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i32 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4)
    %ext = sext i32 %r to i64
    ret i64 %ext
  IR

fn ffi_call_i32_6(fp, a0, a1, a2, a3, a4, a5) (i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i32 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5)
    %ext = sext i32 %r to i64
    ret i64 %ext
  IR

fn ffi_call_i32_7(fp, a0, a1, a2, a3, a4, a5, a6) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i32 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6)
    %ext = sext i32 %r to i64
    ret i64 %ext
  IR

fn ffi_call_i32_8(fp, a0, a1, a2, a3, a4, a5, a6, a7) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i32 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6, i64 %a7)
    %ext = sext i32 %r to i64
    ret i64 %ext
  IR

fn ffi_call_i32_9(fp, a0, a1, a2, a3, a4, a5, a6, a7, a8) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i32 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6, i64 %a7, i64 %a8)
    %ext = sext i32 %r to i64
    ret i64 %ext
  IR

fn ffi_call_i32_10(fp, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i32 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6, i64 %a7, i64 %a8, i64 %a9)
    %ext = sext i32 %r to i64
    ret i64 %ext
  IR

# Floating-point / CGFloat trampolines (pass/return f64 as raw IEEE-754 bits)
fn ffi_call_2i_ret_f64_bits(fp, a0, a1) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %d = call double %fn(i64 %a0, i64 %a1)
    %b = bitcast double %d to i64
    ret i64 %b
  IR

fn ffi_call_3i_ret_f64_bits(fp, a0, a1, a2) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %d = call double %fn(i64 %a0, i64 %a1, i64 %a2)
    %b = bitcast double %d to i64
    ret i64 %b
  IR

fn ffi_call_4i_ret_f64_bits(fp, a0, a1, a2, a3) (i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %d = call double %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3)
    %b = bitcast double %d to i64
    ret i64 %b
  IR

fn ffi_call_1i_1d(fp, a0, d0_bits) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %d0 = bitcast i64 %d0_bits to double
    %r = call i64 %fn(i64 %a0, double %d0)
    ret i64 %r
  IR

fn ffi_call_1i_2d(fp, a0, d0_bits, d1_bits) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %d0 = bitcast i64 %d0_bits to double
    %d1 = bitcast i64 %d1_bits to double
    %r = call i64 %fn(i64 %a0, double %d0, double %d1)
    ret i64 %r
  IR

fn ffi_call_1i_4d(fp, a0, d0_bits, d1_bits, d2_bits, d3_bits) (i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %d0 = bitcast i64 %d0_bits to double
    %d1 = bitcast i64 %d1_bits to double
    %d2 = bitcast i64 %d2_bits to double
    %d3 = bitcast i64 %d3_bits to double
    %r = call i64 %fn(i64 %a0, double %d0, double %d1, double %d2, double %d3)
    ret i64 %r
  IR

fn ffi_call_1i_6d(fp, a0, d0_bits, d1_bits, d2_bits, d3_bits, d4_bits, d5_bits) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %d0 = bitcast i64 %d0_bits to double
    %d1 = bitcast i64 %d1_bits to double
    %d2 = bitcast i64 %d2_bits to double
    %d3 = bitcast i64 %d3_bits to double
    %d4 = bitcast i64 %d4_bits to double
    %d5 = bitcast i64 %d5_bits to double
    %r = call i64 %fn(i64 %a0, double %d0, double %d1, double %d2, double %d3, double %d4, double %d5)
    ret i64 %r
  IR

fn ffi_call_2i_1d(fp, a0, a1, d0_bits) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %d0 = bitcast i64 %d0_bits to double
    %r = call i64 %fn(i64 %a0, i64 %a1, double %d0)
    ret i64 %r
  IR

fn ffi_call_2i_2d(fp, a0, a1, d0_bits, d1_bits) (i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %d0 = bitcast i64 %d0_bits to double
    %d1 = bitcast i64 %d1_bits to double
    %r = call i64 %fn(i64 %a0, i64 %a1, double %d0, double %d1)
    ret i64 %r
  IR

fn ffi_call_2i_4d(fp, a0, a1, d0_bits, d1_bits, d2_bits, d3_bits) (i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %d0 = bitcast i64 %d0_bits to double
    %d1 = bitcast i64 %d1_bits to double
    %d2 = bitcast i64 %d2_bits to double
    %d3 = bitcast i64 %d3_bits to double
    %r = call i64 %fn(i64 %a0, i64 %a1, double %d0, double %d1, double %d2, double %d3)
    ret i64 %r
  IR

fn ffi_call_2i_4d_3i(fp, a0, a1, d0_bits, d1_bits, d2_bits, d3_bits, a2, a3, a4) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %d0 = bitcast i64 %d0_bits to double
    %d1 = bitcast i64 %d1_bits to double
    %d2 = bitcast i64 %d2_bits to double
    %d3 = bitcast i64 %d3_bits to double
    %r = call i64 %fn(i64 %a0, i64 %a1, double %d0, double %d1, double %d2, double %d3, i64 %a2, i64 %a3, i64 %a4)
    ret i64 %r
  IR

fn ffi_call_3i_1d(fp, a0, a1, a2, d0_bits) (i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %d0 = bitcast i64 %d0_bits to double
    %r = call i64 %fn(i64 %a0, i64 %a1, i64 %a2, double %d0)
    ret i64 %r
  IR

# Struct-return helpers (`CGPoint` / `CGSize` = `{double, double}`, `CGRect` / `NSRect` = `{double, double, double, double}`)
fn ffi_call_2i_ret_2d(fp, a0, a1, out_ptr) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %out = inttoptr i64 %out_ptr to ptr
    %st = call { double, double } %fn(i64 %a0, i64 %a1)
    %v0 = extractvalue { double, double } %st, 0
    %v1 = extractvalue { double, double } %st, 1
    store double %v0, ptr %out, align 8
    %out1 = getelementptr inbounds double, ptr %out, i64 1
    store double %v1, ptr %out1, align 8
    ret i64 0
  IR

fn ffi_call_2i_2d_1i_ret_2d(fp, a0, a1, d0_bits, d1_bits, a2, out_ptr) (i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %out = inttoptr i64 %out_ptr to ptr
    %d0 = bitcast i64 %d0_bits to double
    %d1 = bitcast i64 %d1_bits to double
    %st = call { double, double } %fn(i64 %a0, i64 %a1, double %d0, double %d1, i64 %a2)
    %v0 = extractvalue { double, double } %st, 0
    %v1 = extractvalue { double, double } %st, 1
    store double %v0, ptr %out, align 8
    %out1 = getelementptr inbounds double, ptr %out, i64 1
    store double %v1, ptr %out1, align 8
    ret i64 0
  IR

fn ffi_call_1i_ret_4d(fp, a0, out_ptr) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %out = inttoptr i64 %out_ptr to ptr
    %st = call { double, double, double, double } %fn(i64 %a0)
    %v0 = extractvalue { double, double, double, double } %st, 0
    %v1 = extractvalue { double, double, double, double } %st, 1
    %v2 = extractvalue { double, double, double, double } %st, 2
    %v3 = extractvalue { double, double, double, double } %st, 3
    store double %v0, ptr %out, align 8
    %p1 = getelementptr inbounds double, ptr %out, i64 1
    store double %v1, ptr %p1, align 8
    %p2 = getelementptr inbounds double, ptr %out, i64 2
    store double %v2, ptr %p2, align 8
    %p3 = getelementptr inbounds double, ptr %out, i64 3
    store double %v3, ptr %p3, align 8
    ret i64 0
  IR

fn ffi_call_2i_ret_4d_arm64(fp, a0, a1, out_ptr) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %out = inttoptr i64 %out_ptr to ptr
    %st = call { double, double, double, double } %fn(i64 %a0, i64 %a1)
    %v0 = extractvalue { double, double, double, double } %st, 0
    %v1 = extractvalue { double, double, double, double } %st, 1
    %v2 = extractvalue { double, double, double, double } %st, 2
    %v3 = extractvalue { double, double, double, double } %st, 3
    store double %v0, ptr %out, align 8
    %p1 = getelementptr inbounds double, ptr %out, i64 1
    store double %v1, ptr %p1, align 8
    %p2 = getelementptr inbounds double, ptr %out, i64 2
    store double %v2, ptr %p2, align 8
    %p3 = getelementptr inbounds double, ptr %out, i64 3
    store double %v3, ptr %p3, align 8
    ret i64 0
  IR

fn ffi_call_2i_stret_4d(fp, sret_ptr, a0, a1) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %out = inttoptr i64 %sret_ptr to ptr
    call void %fn(ptr sret({ double, double, double, double }) align 8 %out, i64 %a0, i64 %a1)
    ret i64 0
  IR

fn ffi_call_11(fp, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %r = call i64 %fn(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6, i64 %a7, i64 %a8, i64 %a9, i64 %a10)
    ret i64 %r
  IR

fn ffi_call_2i_4d_1i(fp, a0, a1, d0_bits, d1_bits, d2_bits, d3_bits, a2) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %d0 = bitcast i64 %d0_bits to double
    %d1 = bitcast i64 %d1_bits to double
    %d2 = bitcast i64 %d2_bits to double
    %d3 = bitcast i64 %d3_bits to double
    %r = call i64 %fn(i64 %a0, i64 %a1, double %d0, double %d1, double %d2, double %d3, i64 %a2)
    ret i64 %r
  IR

fn ffi_call_sret_3i64(fp, sret_ptr, a0, a1) (i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %out = inttoptr i64 %sret_ptr to ptr
    call void %fn(ptr sret([3 x i64]) align 8 %out, i64 %a0, i64 %a1)
    ret i64 0
  IR

# Metal `MTLSize` = `{ i64, i64, i64 }` (24 bytes > 16B non-HFA):
# On arm64 AAPCS64, composites > 16 bytes are passed by pointer in general
# registers (`ptr %grid, ptr %tg`); on x86_64 SysV ABI, > 16B integer structs
# are passed `byval([3 x i64])` on the stack.
fn __ffi_msg_2_mtlsize_arm64(fp, recv, sel, gx, gy, gz, tx, ty, tz) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %g = alloca [3 x i64], align 8
    %t = alloca [3 x i64], align 8
    %g0 = getelementptr inbounds i64, ptr %g, i64 0
    %g1 = getelementptr inbounds i64, ptr %g, i64 1
    %g2 = getelementptr inbounds i64, ptr %g, i64 2
    store i64 %gx, ptr %g0, align 8
    store i64 %gy, ptr %g1, align 8
    store i64 %gz, ptr %g2, align 8
    %t0 = getelementptr inbounds i64, ptr %t, i64 0
    %t1 = getelementptr inbounds i64, ptr %t, i64 1
    %t2 = getelementptr inbounds i64, ptr %t, i64 2
    store i64 %tx, ptr %t0, align 8
    store i64 %ty, ptr %t1, align 8
    store i64 %tz, ptr %t2, align 8
    call void %fn(i64 %recv, i64 %sel, ptr nonnull %g, ptr nonnull %t)
    ret i64 0
  IR

fn __ffi_msg_2_mtlsize_x64(fp, recv, sel, gx, gy, gz, tx, ty, tz) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %fn = inttoptr i64 %fp to ptr
    %g = alloca [3 x i64], align 8
    %t = alloca [3 x i64], align 8
    %g0 = getelementptr inbounds i64, ptr %g, i64 0
    %g1 = getelementptr inbounds i64, ptr %g, i64 1
    %g2 = getelementptr inbounds i64, ptr %g, i64 2
    store i64 %gx, ptr %g0, align 8
    store i64 %gy, ptr %g1, align 8
    store i64 %gz, ptr %g2, align 8
    %t0 = getelementptr inbounds i64, ptr %t, i64 0
    %t1 = getelementptr inbounds i64, ptr %t, i64 1
    %t2 = getelementptr inbounds i64, ptr %t, i64 2
    store i64 %tx, ptr %t0, align 8
    store i64 %ty, ptr %t1, align 8
    store i64 %tz, ptr %t2, align 8
    call void %fn(i64 %recv, i64 %sel, ptr byval([3 x i64]) align 8 %g, ptr byval([3 x i64]) align 8 %t)
    ret i64 0
  IR

fn ffi_msg_2_mtlsize(fp, recv, sel, gx, gy, gz, tx, ty, tz) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  on arm64
    return __ffi_msg_2_mtlsize_arm64(fp, recv, sel, gx, gy, gz, tx, ty, tz)
  __ffi_msg_2_mtlsize_x64(fp, recv, sel, gx, gy, gz, tx, ty, tz)

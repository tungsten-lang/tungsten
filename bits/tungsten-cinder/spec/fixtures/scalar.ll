; Scalar ARM64 selection. The C driver also checks the generic lowering at -O0.
declare i32 @llvm.fshl.i32(i32, i32, i32)
declare i32 @llvm.fshr.i32(i32, i32, i32)
declare i64 @llvm.fshr.i64(i64, i64, i64)

; Dead arguments consume ABI positions in both banks and on the stack.
define i64 @sparse_args(i128 %wide, i64 %x, i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, double %f0, double %f1, double %f2, double %f3, double %f4, double %f5, double %f6, double %f7, i64 %pad, i128 %gap, double %ignored, double %y, i64 %z) {
entry:
  %j = fptosi double %y to i64
  %k = add i64 %x, %j
  %sum = add i64 %k, %z
  ret i64 %sum
}

define i64 @repeat_mask(i64 %a, i64 %b) {
entry:
  %x = mul i64 %a, 71777214294589695
  %y = mul i64 %b, 6148914691236517205
  %z = xor i64 %x, %y
  ret i64 %z
}

define i64 @offset_flags(i64 %a, i64 %b) {
entry:
  %x = add i64 %a, -16773120
  %y = sub i64 %b, -4096
  %ok = icmp ult i64 %b, -8192
  %r = select i1 %ok, i64 %x, i64 %y
  ret i64 %r
}

define i32 @word_masks(i32 %a, i32 %b) {
entry:
  %x = and i32 %a, 16711935
  %y = xor i32 %b, -1431655766
  %z = or i32 %x, %y
  %r = ashr i32 %z, 7
  ret i32 %r
}

define i64 @mix_shifts(i64 %a, i64 %b) {
entry:
  %x = lshr i64 %b, 19
  %y = xor i64 %a, %x
  %z = shl i64 %y, 17
  %r = sub i64 %b, %z
  ret i64 %r
}

define i32 @word_accumulate(i32 %a, i32 %b) {
entry:
  %x = mul i32 %a, %b
  %y = add i32 %x, %a
  %z = mul i32 %y, %a
  %r = sub i32 %b, %z
  ret i32 %r
}

define i32 @signed_parts(i32 %a, i32 %b) {
entry:
  %x = sdiv i32 %a, 16
  %y = srem i32 %b, 128
  %z = urem i32 %a, 512
  %w = add i32 %x, %y
  %r = xor i32 %w, %z
  ret i32 %r
}

define i32 @funnel(i32 %a, i32 %b) {
entry:
  %x = call i32 @llvm.fshl.i32(i32 %a, i32 %b, i32 43)
  %y = call i32 @llvm.fshr.i32(i32 %a, i32 %b, i32 32)
  %r = call i32 @llvm.fshl.i32(i32 %x, i32 %x, i32 %y)
  ret i32 %r
}

define i64 @rotate64(i64 %a, i64 %b) {
entry:
  %x = call i64 @llvm.fshr.i64(i64 %a, i64 %a, i64 %b)
  ret i64 %x
}

define void @indexed_words(ptr %dst, i64 %idx, i32 %v) {
entry:
  %p = getelementptr i32, ptr %dst, i64 %idx
  store i32 %v, ptr %p, align 4
  ret void
}

define i32 @convert_word(i32 %a, i32 %b) {
entry:
  %x = sitofp i32 %a to double
  %y = uitofp i32 %b to double
  %z = fadd double %x, %y
  %w = fmul double %z, 2.500000e-01
  %r = fptosi double %w to i32
  ret i32 %r
}

define void @wide_shift(ptr %src, ptr %dst) {
entry:
  %v = load i128, ptr %src, align 16
  %x = shl i128 %v, 13
  %y = ashr i128 %v, 77
  %z = lshr i128 %v, 49
  %xy = xor i128 %x, %y
  %r = xor i128 %xy, %z
  store i128 %r, ptr %dst, align 16
  ret void
}

define i64 @signed_wide_parts(i64 %a, i64 %b) {
entry:
  %q = sdiv i64 %a, 256
  %r = srem i64 %b, 1024
  %out = sub i64 %q, %r
  ret i64 %out
}

define i64 @signed_reciprocals(i64 %a, i64 %b) {
entry:
  %q = sdiv i64 %a, 3
  %r = srem i64 %b, 1000000007
  %q2 = sdiv i64 %a, 9223372036854775807
  %r2 = srem i64 %b, 10
  %lo = xor i64 %q, %r
  %hi = xor i64 %q2, %r2
  %out = xor i64 %lo, %hi
  ret i64 %out
}

; Live input pairs must survive carries, product formation and a half-width shift.
define void @wide_arithmetic(ptr %src, ptr %other, ptr %dst) {
entry:
  %a = load i128, ptr %src, align 16
  %b = load i128, ptr %other, align 16
  %x = mul i128 %a, %b
  %y = lshr i128 %a, 64
  %z = add i128 %x, %y
  %r = sub i128 %z, %b
  store i128 %r, ptr %dst, align 16
  ret void
}

; Keep the first operand in X0 through both a value and a call result.
; Ten live-through inputs are hotter in a second loop. Borrow their
; register homes across a real call, then restore them before the exit.
define i64 @call_loop(i64 %n, i64 %seed, i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h, i64 %j, i64 %k, i64 %start) {
entry:
  br label %head
head:
  %i = phi i64 [ %n, %entry ], [ %prev, %body ]
  %x = phi i64 [ %seed, %entry ], [ %step, %body ]
  %done = icmp sle i64 %i, 0
  br i1 %done, label %post, label %body
body:
  %step = call i64 @combine_args(i64 %x, i64 %i, i32 3)
  %prev = sub i64 %i, 1
  br label %head
post:
  br label %second
second:
  %r = phi i64 [ %x, %post ], [ %t, %latch ]
  %iter = phi i64 [ %start, %post ], [ %next, %latch ]
  %more = icmp ult i64 %iter, 7
  br i1 %more, label %latch, label %end
latch:
  %m0 = mul i64 %r, %a
  %q0 = xor i64 %m0, %a
  %u0 = add i64 %q0, %a
  %s0 = mul i64 %u0, %a
  %m1 = mul i64 %s0, %b
  %q1 = xor i64 %m1, %b
  %u1 = add i64 %q1, %b
  %s1 = mul i64 %u1, %b
  %m2 = mul i64 %s1, %c
  %q2 = xor i64 %m2, %c
  %u2 = add i64 %q2, %c
  %s2 = mul i64 %u2, %c
  %m3 = mul i64 %s2, %d
  %q3 = xor i64 %m3, %d
  %u3 = add i64 %q3, %d
  %s3 = mul i64 %u3, %d
  %m4 = mul i64 %s3, %e
  %q4 = xor i64 %m4, %e
  %u4 = add i64 %q4, %e
  %s4 = mul i64 %u4, %e
  %m5 = mul i64 %s4, %f
  %q5 = xor i64 %m5, %f
  %u5 = add i64 %q5, %f
  %s5 = mul i64 %u5, %f
  %m6 = mul i64 %s5, %g
  %q6 = xor i64 %m6, %g
  %u6 = add i64 %q6, %g
  %s6 = mul i64 %u6, %g
  %m7 = mul i64 %s6, %h
  %q7 = xor i64 %m7, %h
  %u7 = add i64 %q7, %h
  %s7 = mul i64 %u7, %h
  %m8 = mul i64 %s7, %j
  %q8 = xor i64 %m8, %j
  %u8 = add i64 %q8, %j
  %s8 = mul i64 %u8, %j
  %m9 = mul i64 %s8, %k
  %q9 = xor i64 %m9, %k
  %u9 = add i64 %q9, %k
  %s9 = mul i64 %u9, %k
  %t = add i64 %s9, %iter
  %next = add i64 %iter, 1
  br label %second
end:
  ret i64 %r
}

declare i64 @combine_args(i64, i64, i32)
declare void @touch_frame(ptr)

define i64 @forward_args(i64 %a, i64 %b) {
entry:
  %x = xor i64 %a, %b
  %y = call i64 @combine_args(i64 %x, i64 %a, i32 13)
  %z = call i64 @combine_args(i64 %y, i64 %b, i32 27)
  ret i64 %z
}

; The saved registers sit outside the positive STP offset range.
define i64 @large_frame(i64 %a, i64 %b, double %c, double %d) {
entry:
  %buf = alloca [1024 x i8], align 16
  call void @touch_frame(ptr %buf)
  %byte = load i8, ptr %buf
  %u = zext i8 %byte to i64
  %x = mul i64 %a, %b
  %y = add i64 %a, %b
  %z = xor i64 %x, %y
  %f = fmul double %c, %d
  %g = fadd double %c, %d
  %h = fadd double %f, %g
  %i = fptoui double %h to i64
  %j = add i64 %z, %i
  %res = add i64 %j, %u
  ret i64 %res
}

define i64 @switch_join(i64 %a, i64 %b) {
entry:
  %k = trunc i64 %a to i8
  switch i8 %k, label %join [
    i8 -1, label %left
    i8 7, label %right
  ]
join:
  %r = phi i64 [ %b, %entry ], [ %x, %left ], [ %a, %right ]
  ret i64 %r
left:
  %x = xor i64 %a, %b
  br label %join
right:
  br label %join
}

define i64 @four_bins(ptr %bins, i64 %key) {
entry:
  br label %head
head:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %more = icmp ult i64 %i, 4
  br i1 %more, label %body, label %exit
body:
  %bits = shl i64 %i, 3
  %digit = lshr i64 %key, %bits
  %index = and i64 %digit, 255
  %bytes = shl i64 %index, 2
  %p = getelementptr i8, ptr %bins, i64 %bytes
  %old = load i32, ptr %p
  %wide = zext i32 %old to i64
  %sum = add i64 %wide, 1
  %narrow = trunc i64 %sum to i32
  %out = getelementptr i8, ptr %p, i64 0
  store i32 %narrow, ptr %out
  %next = add i64 %i, 1
  br label %head
exit:
  ret i64 %i
}

define i64 @slot_loop(i64 %x, i64 %n) {
entry:
  %a = alloca i64
  %b = alloca i64
  %c = alloca i64
  %d = alloca i64
  store i64 %x, ptr %a
  store i64 5, ptr %b
  store i64 7, ptr %c
  store i64 11, ptr %d
  br label %head
head:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %more = icmp ult i64 %i, %n
  br i1 %more, label %body, label %exit
body:
  %old = load i64, ptr %a
  %bit = and i64 %old, 1
  %test = icmp eq i64 %bit, 1
  br i1 %test, label %odd, label %even
odd:
  %sum = add i64 %old, %i
  store i64 %sum, ptr %a
  store i64 %old, ptr %b
  br label %join
even:
  %prev = load i64, ptr %b
  %diff = sub i64 %old, %prev
  store i64 %diff, ptr %a
  br label %join
dead:
  store i64 1234, ptr %c
  br label %join
join:
  %cv = load i64, ptr %c
  %u = load i64, ptr %a
  %v = add i64 %cv, %u
  store i64 %v, ptr %a
  br label %latch
latch:
  %next = add i64 %i, 1
  br label %head
exit:
  %r = load i64, ptr %a
  %s = load i64, ptr %b
  %t = load i64, ptr %d
  %rs = xor i64 %r, %s
  %result = add i64 %rs, %t
  ret i64 %result
}

; Equal pointers on the writing arm must invalidate the incoming load.
; The untouched arm still sees the original value.
define i64 @branch_load(ptr %p, ptr %q, i64 %x) {
entry:
  %a = load i64, ptr %p
  %cond = icmp ult i64 %x, %a
  br i1 %cond, label %write, label %read
write:
  store i64 %x, ptr %q
  %b = load i64, ptr %p
  br label %end
read:
  %c = load i64, ptr %p
  br label %end
end:
  %v = phi i64 [ %b, %write ], [ %c, %read ]
  %d = load i64, ptr %p
  %sum = add i64 %v, %d
  ret i64 %sum
}

define i64 @test_flags(i64 %x, i64 %y) {
entry:
  %cmp = icmp ult i64 %x, %y
  %signed = sext i1 %cmp to i32
  %neg = icmp slt i32 %signed, 0
  %truth = select i1 %neg, i1 true, i1 false
  %unsigned = zext i1 %truth to i64
  %zero = icmp eq i64 %unsigned, 0
  %tag = or i64 %x, 48
  %known = and i64 %tag, 16
  %both = and i64 %tag, 49
  %masked = and i64 %y, 12
  %clear = and i64 %masked, 3
  %left = add i64 %x, %known
  %right = add i64 %both, %clear
  %answer = select i1 %zero, i64 %left, i64 %right
  ret i64 %answer
}

; Same dynamic address, including commuted sums. A store through an
; unknown pointer can alias it. Different widths cannot be forwarded.
define i64 @indexed_alias(ptr %base, i64 %i, i64 %j, ptr %other) {
entry:
  %a = add i64 %i, %j
  %p = getelementptr i64, ptr %base, i64 %a
  store i64 291, ptr %p
  %b = add i64 %j, %i
  %q = getelementptr i64, ptr %base, i64 %b
  %x = load i64, ptr %q
  store i64 13, ptr %other
  %y = load i64, ptr %q
  %z = load i8, ptr %p
  %byte = zext i8 %z to i64
  %t = add i64 %x, %y
  %out = add i64 %t, %byte
  ret i64 %out
}

; A nullable descriptor, a negative start offset, nonzero starting
; index, multiple entries, overflowing state and all three PHIs live out.
define i64 @indexed_acc(ptr %header, i64 %seed, i64 %n) {
entry:
  %odd = trunc i64 %seed to i1
  br i1 %odd, label %hot, label %other
other:
  br label %hot
hot:
  %i = phi i64 [ 1, %entry ], [ 2, %other ], [ %next, %step ]
  %s = phi i64 [ %seed, %entry ], [ %seed, %other ], [ %state, %step ]
  %t = phi i64 [ 7, %entry ], [ 11, %other ], [ %sum, %step ]
  %test = icmp slt i64 %i, %n
  br i1 %test, label %step, label %exit
step:
  %m = mul i64 %s, 69069
  ; A small immediate still needs a register when fused into MADD.
  %b = add i64 %m, 237
  %state = and i64 %b, 65535
  %j = ashr i64 %state, 12
  %d = load ptr, ptr %header, align 8, !tbaa !31416
  %offset = getelementptr i8, ptr %header, i64 8
  %start = load i32, ptr %offset, align 4, !tbaa !31416
  %off = sext i32 %start to i64
  %idx = add i64 %off, %j
  %slot = getelementptr i64, ptr %d, i64 %idx
  %v = load i64, ptr %slot, align 8, !tbaa !31417
  %new = add i64 %v, %i
  store i64 %new, ptr %slot, align 8, !tbaa !31417
  %again = getelementptr i64, ptr %d, i64 %idx
  %check = load i64, ptr %again, align 8, !tbaa !31417
  %sum = xor i64 %t, %check
  %next = add i64 %i, 1
  br label %hot
exit:
  %r = add i64 %s, %i
  %out = add i64 %r, %t
  ret i64 %out
}

; Reversed condition, descending induction, a guarded store, an
; if-converted diamond and a latch that still needs the old a.
define i64 @guarded_update(ptr %data, i64 %n) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %n, %entry ], [ %prev, %join ]
  %a = phi i64 [ 3, %entry ], [ %aa, %join ]
  %b = phi i64 [ 7, %entry ], [ %bb, %join ]
  %c = phi i64 [ 11, %entry ], [ %cc, %join ]
  %dead = phi i64 [ 123, %entry ], [ %unused, %join ]
  %end = icmp sle i64 %i, 0
  br i1 %end, label %exit, label %body
body:
  %unused = mul i64 %dead, 20137
  %prev = sub i64 %i, 1
  %p = getelementptr i64, ptr %data, i64 %prev
  %v = load i64, ptr %p, align 8, !tbaa !31417
  %aa = add i64 %a, %v
  %change = icmp ult i64 %v, %b
  br i1 %change, label %write, label %latch
write:
  store i64 %aa, ptr %p, align 8, !tbaa !31417
  br label %latch
latch:
  %bb = xor i64 %b, %a
  %large = icmp ugt i64 %a, %v
  br i1 %large, label %left, label %right
left:
  %x = add i64 %a, %b
  br label %join
right:
  %y = sub i64 %b, %a
  br label %join
join:
  %delta = phi i64 [ %x, %left ], [ %y, %right ]
  %sum = add i64 %c, %delta
  %cc = xor i64 %sum, %aa
  br label %loop
exit:
  %e = xor i64 %a, %b
  %out = add i64 %e, %c
  ret i64 %out
}

; An unused recurrence with an externally observable volatile read.
define i64 @guarded_read(ptr %data, i64 %n) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %a = phi i64 [ 42, %entry ], [ %aa, %body ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %exit
body:
  %v = load volatile i64, ptr %data, align 8
  %aa = add i64 %a, %v
  %next = add i64 %i, 1
  br label %loop
exit:
  ret i64 %i
}

; A variable shift can make the signed truncation comparison false.
define i64 @fits_payload(i64 %x, i1 %wide) {
entry:
  br i1 %wide, label %l, label %r
l:
  br label %join
r:
  br label %join
join:
  %shift = phi i64 [ 40, %l ], [ 1, %r ]
  %n = and i64 %x, 8191
  %v = shl i64 %n, %shift
  %raw = add i64 17, %v
  %left = shl i64 %raw, 16
  %right = ashr i64 %left, 16
  %fits = icmp eq i64 %right, %raw
  br i1 %fits, label %yes, label %no
yes:
  ret i64 1
no:
  ret i64 0
}

define internal i64 @fold_tree(i64 %k) noinline {
entry:
  %base = icmp slt i64 %k, 3
  br i1 %base, label %exit, label %body
exit:
  ret i64 %k
body:
  %a = sub i64 %k, 2
  %x = call i64 @fold_tree(i64 %a)
  %b = sub i64 %k, 3
  %y = call i64 @fold_tree(i64 %b)
  %r = xor i64 %x, %y
  ret i64 %r
}

define i64 @tree_result(i64 %k) {
entry:
  %r = call i64 @fold_tree(i64 %k)
  ret i64 %r
}

!31414 = !{!"tungsten_tbaa_root"}
!31415 = !{!"warray_data", !31414}
!31418 = !{!"warray_header", !31414}
!31416 = !{!31418, !31418, i64 0}
!31417 = !{!31415, !31415, i64 0}

; Outer loop carries x and i through an inner call loop. A side exit
; feeds a different PHI value. Force pressure with the post-loop users.
define i64 @nested_calls(i64 %n, i64 %seed, i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h, i64 %j, i64 %k) {
entry:
  br label %head
head:
  %i = phi i64 [ %n, %entry ], [ %prev, %latch ]
  %x = phi i64 [ %seed, %entry ], [ %z, %latch ]
  %done = icmp sle i64 %i, 0
  br i1 %done, label %post, label %inner
inner:
  %m = phi i64 [ 3, %head ], [ %dec, %step ]
  %y = phi i64 [ %x, %head ], [ %next, %step ]
  %next = call i64 @combine_args(i64 %y, i64 %i, i32 3)
  %test = and i64 %next, 63
  %stop = icmp eq i64 %test, 17
  br i1 %stop, label %post, label %step
step:
  %dec = sub i64 %m, 1
  %more = icmp ne i64 %dec, 0
  br i1 %more, label %inner, label %latch
latch:
  %z = xor i64 %next, %i
  %prev = sub i64 %i, 1
  br label %head
post:
  %r = phi i64 [ %x, %head ], [ %next, %inner ]
  br label %route
; A second loop uses a computed switch, two latches and a side exit.
; Both exits must restore the ten inputs before entering pressure.
route:
  %left = phi i64 [ %n, %post ], [ %less, %odd ], [ %less, %even ]
  %acc = phi i64 [ %r, %post ], [ %oddval, %odd ], [ %evenval, %even ]
  %parity = and i64 %left, 1
  %empty = icmp sle i64 %left, 0
  %kind = select i1 %empty, i64 2, i64 %parity
  %less = sub i64 %left, 1
  switch i64 %kind, label %pressure [
    i64 0, label %even
    i64 1, label %odd
  ]
even:
  %evenval = xor i64 %acc, %left
  br label %route
odd:
  %oddval = call i64 @combine_args(i64 %acc, i64 %left, i32 1)
  %early = icmp eq i64 %left, 17
  br i1 %early, label %pressure, label %route
pressure:
  %v = phi i64 [ %acc, %route ], [ %oddval, %odd ], [ %v10, %outer ]
  %p = phi i64 [ 13, %route ], [ 13, %odd ], [ %q, %outer ]
  br label %hot
hot:
  %u = phi i64 [ %v, %pressure ], [ %v10, %hot ]
  %t = phi i64 [ 2, %pressure ], [ %tt, %hot ]
  %prod0 = mul i64 %u, %a
  %xor0 = xor i64 %prod0, %a
  %plus0 = add i64 %xor0, %a
  %v1 = mul i64 %plus0, %a
  %prod1 = mul i64 %v1, %b
  %xor1 = xor i64 %prod1, %b
  %plus1 = add i64 %xor1, %b
  %v2 = mul i64 %plus1, %b
  %prod2 = mul i64 %v2, %c
  %xor2 = xor i64 %prod2, %c
  %plus2 = add i64 %xor2, %c
  %v3 = mul i64 %plus2, %c
  %prod3 = mul i64 %v3, %d
  %xor3 = xor i64 %prod3, %d
  %plus3 = add i64 %xor3, %d
  %v4 = mul i64 %plus3, %d
  %prod4 = mul i64 %v4, %e
  %xor4 = xor i64 %prod4, %e
  %plus4 = add i64 %xor4, %e
  %v5 = mul i64 %plus4, %e
  %prod5 = mul i64 %v5, %f
  %xor5 = xor i64 %prod5, %f
  %plus5 = add i64 %xor5, %f
  %v6 = mul i64 %plus5, %f
  %prod6 = mul i64 %v6, %g
  %xor6 = xor i64 %prod6, %g
  %plus6 = add i64 %xor6, %g
  %v7 = mul i64 %plus6, %g
  %prod7 = mul i64 %v7, %h
  %xor7 = xor i64 %prod7, %h
  %plus7 = add i64 %xor7, %h
  %v8 = mul i64 %plus7, %h
  %prod8 = mul i64 %v8, %j
  %xor8 = xor i64 %prod8, %j
  %plus8 = add i64 %xor8, %j
  %v9 = mul i64 %plus8, %j
  %prod9 = mul i64 %v9, %k
  %xor9 = xor i64 %prod9, %k
  %plus9 = add i64 %xor9, %k
  %v10 = mul i64 %plus9, %k
  %tt = sub i64 %t, 1
  %rep = icmp ne i64 %tt, 0
  br i1 %rep, label %hot, label %outer
outer:
  %q = sub i64 %p, 1
  %again = icmp ne i64 %q, 0
  br i1 %again, label %pressure, label %end
end:
  ret i64 %v10
}

; x0 is the carried state. Keep a value live across the entire loop and
; use the pre-call seed on the zero-trip path.
define i64 @feedback_loop(i64 %n, i64 %seed, i64 %extra) {
entry:
  br label %head
head:
  %i = phi i64 [ 0, %entry ], [ %inc, %body ]
  %x = phi i64 [ %seed, %entry ], [ %step, %body ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %step = call i64 @feedback_step(i64 %x)
  %inc = add i64 %i, 1
  br label %head
done:
  %out = xor i64 %x, %extra
  ret i64 %out
}
define i64 @conditional_feedback(i64 %n, i64 %seed) {
entry:
  br label %head
head:
  %i = phi i64 [ 0, %entry ], [ %inc, %latch ]
  %x = phi i64 [ %seed, %entry ], [ %result, %latch ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %step = call i64 @feedback_step(i64 %x)
  %bits = and i64 %i, 3
  %zero = icmp eq i64 %bits, 0
  br i1 %zero, label %latch, label %toggle
toggle:
  %changed = xor i64 %step, 91
  br label %latch
latch:
  %result = phi i64 [ %step, %body ], [ %changed, %toggle ]
  %inc = add i64 %i, 1
  br label %head
done:
  ret i64 %x
}
declare i64 @feedback_step(i64)

define i64 @signed_extract(i64 %x) {
entry:
  %s = ashr i64 %x, 59
  %v = and i64 %s, 31
  ret i64 %v
}

define i64 @signed_extension(i64 %x) {
entry:
  %s = ashr i64 %x, 60
  %v = and i64 %s, 31
  ret i64 %v
}

; Promotion creates a loop header with two PHIs. The join has one
; constant per arm and can fall through from the common miss.
define i64 @sparse_latch(i64 %seed, i64 %count) {
entry:
  %counter = alloca i64, align 8
  %state = alloca i64, align 8
  store i64 0, ptr %counter, align 8
  store i64 %seed, ptr %state, align 8
  br label %head
head:
  %i = load i64, ptr %counter, align 8
  %x = load i64, ptr %state, align 8
  %more = icmp sge i64 %i, %count
  br i1 %more, label %exit, label %probe
probe:
  switch i64 %x, label %other [
    i64 0, label %zero
    i64 17, label %small
    i64 41, label %medium
    i64 63, label %last
  ]
other:
  br label %join
zero:
  br label %join
small:
  br label %join
medium:
  br label %join
last:
  br label %join
join:
  %delta = phi i64 [ 19, %other ], [ 17, %zero ], [ 24, %small ], [ 22, %medium ], [ 65535, %last ]
  %updated = add i64 %x, %delta
  %next = add i64 %i, 1
  store i64 %updated, ptr %state, align 8
  store i64 %next, ptr %counter, align 8
  br label %head
exit:
  ret i64 %x
}

; The empty default precedes all the arms in IR. It can fall through
; to the join after scheduling. Both PHIs must still use the right edge.
define i64 @sparse_join(i64 %key) {
entry:
  br label %probe
probe:
  switch i64 %key, label %other [
    i64 0, label %zero
    i64 17, label %small
    i64 41, label %medium
    i64 63, label %last
  ]
other:
  br label %join
zero:
  br label %join
small:
  br label %join
medium:
  br label %join
last:
  br label %join
join:
  %base = phi i64 [ %key, %other ], [ 11, %zero ], [ 12, %small ], [ 13, %medium ], [ 14, %last ]
  %delta = phi i64 [ 91, %other ], [ 10, %zero ], [ 20, %small ], [ 30, %medium ], [ 40, %last ]
  %result = add i64 %base, %delta
  ret i64 %result
}

define i64 @strided_bytes(ptr %base, i64 %first, i64 %limit, i64 %step, i8 %value) {
entry:
  br label %head
head:
  %i = phi i64 [ %first, %entry ], [ %next, %body ]
  %more = icmp slt i64 %i, %limit
  br i1 %more, label %body, label %exit
body:
  %p = getelementptr i8, ptr %base, i64 %i
  store i8 %value, ptr %p, align 1
  %next = add i64 %i, %step
  br label %head
exit:
  ret i64 %i
}

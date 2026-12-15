; Scalar ARM64 selection. The C driver also checks the generic lowering at -O0.
declare i32 @llvm.fshl.i32(i32, i32, i32)
declare i32 @llvm.fshr.i32(i32, i32, i32)
declare i64 @llvm.fshr.i64(i64, i64, i64)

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

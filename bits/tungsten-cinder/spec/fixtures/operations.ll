; Exercise the native ABI from operations.c. Keep this module self-contained
; so both targets can also be checked on the opposite host.
define i64 @fetch_inc(ptr %p) {
entry:
  %old = atomicrmw add ptr %p, i64 1 seq_cst, align 8
  ret i64 %old
}

define i32 @try_replace(ptr %p, i32 %expected, i32 %desired, ptr %seen) {
entry:
  %pair = cmpxchg ptr %p, i32 %expected, i32 %desired acq_rel acquire, align 4
  %old = extractvalue { i32, i1 } %pair, 0
  %ok = extractvalue { i32, i1 } %pair, 1
  store i32 %old, ptr %seen, align 4
  %flag = zext i1 %ok to i32
  ret i32 %flag
}

define i64 @replace64(ptr %p, i64 %expected, i64 %desired) {
entry:
  %pair = cmpxchg ptr %p, i64 %expected, i64 %desired seq_cst seq_cst, align 8
  %old = extractvalue { i64, i1 } %pair, 0
  ret i64 %old
}

define i16 @exchange16(ptr %p, i16 %v) {
entry:
  %old = atomicrmw xchg ptr %p, i16 %v seq_cst, align 2
  ret i16 %old
}

define i8 @subtract8(ptr %p, i8 %v) {
entry:
  %old = atomicrmw sub ptr %p, i8 %v seq_cst, align 1
  ret i8 %old
}

define i64 @toggle(ptr %p, i64 %mask) {
entry:
  %old = atomicrmw xor ptr %p, i64 %mask acq_rel, align 8
  ret i64 %old
}

define i32 @set_bits(ptr %p, i32 %mask) {
entry:
  %old = atomicrmw or ptr %p, i32 %mask monotonic, align 4
  ret i32 %old
}

define i32 @keep_bits(ptr %p, i32 %mask) {
entry:
  %old = atomicrmw and ptr %p, i32 %mask monotonic, align 4
  ret i32 %old
}

define void @publish(ptr %p, i32 %value) {
entry:
  store i32 %value, ptr %p, align 4
  %flag = getelementptr i32, ptr %p, i64 1
  store atomic i32 1, ptr %flag release, align 4
  ret void
}

define i32 @receive(ptr %p) {
entry:
  %flag = getelementptr i32, ptr %p, i64 1
  br label %wait
wait:
  %ready = load atomic i32, ptr %flag acquire, align 4
  %done = icmp ne i32 %ready, 0
  br i1 %done, label %read, label %wait
read:
  %value = load i32, ptr %p, align 4
  store atomic i32 0, ptr %flag seq_cst, align 4
  ret i32 %value
}

define i32 @ready(ptr %p) {
entry:
  %flag = getelementptr i32, ptr %p, i64 1
  %v = load atomic i32, ptr %flag acquire, align 4
  ret i32 %v
}

define void @put_float(ptr %p, double %v) {
entry:
  %n = fptrunc double %v to float
  store float %n, ptr %p, align 4
  ret void
}

define double @get_float(ptr %p) {
entry:
  %n = load float, ptr %p, align 4
  %v = fpext float %n to double
  ret double %v
}

define float @compute(float %a, float %b) {
entry:
  %sum = fadd float %a, %b
  %delta = fsub float %sum, 1.5
  %prod = fmul float %delta, %b
  %result = fdiv float %prod, 2.0
  ret float %result
}

define i32 @convert(i32 %n) {
entry:
  %v = sitofp i32 %n to float
  %bits = bitcast float %v to i32
  %f = bitcast i32 %bits to float
  %result = fptosi float %f to i32
  ret i32 %result
}

; Two promoted slots share a merge block but have distinct reaching stores.
define i32 @select_slots(i32 %choice) {
entry:
  %a = alloca i32, align 4
  %b = alloca i32, align 4
  store i32 11, ptr %a, align 4
  store i32 31, ptr %b, align 4
  %cond = icmp eq i32 %choice, 0
  br i1 %cond, label %left, label %right
left:
  store i32 2, ptr %b, align 4
  br label %merge
right:
  store i32 7, ptr %a, align 4
  br label %merge
merge:
  %x = load i32, ptr %a, align 4
  %y = load i32, ptr %b, align 4
  %result = add i32 %x, %y
  ret i32 %result
}

; Both results use signed arguments. The caller observes full-width results.
define i32 @narrow_quotient(i8 %a, i8 %b) {
entry:
  %q = sdiv i8 %a, %b
  %r = sext i8 %q to i32
  ret i32 %r
}

define i32 @narrow_remainder(i16 %a, i16 %b) {
entry:
  %rem = srem i16 %a, %b
  %r = sext i16 %rem to i32
  ret i32 %r
}

; Signed i1 true is -1. Select between values differing in both halves.
define void @choose_wide(ptr %out, i8 %x, i32 %flag) {
entry:
  %bit = trunc i32 %flag to i1
  %negative = icmp slt i1 %bit, false
  %signed = sext i8 %x to i128
  %unsigned = zext i16 -1 to i128
  %v = select i1 %negative, i128 %signed, i128 %unsigned
  store i128 %v, ptr %out, align 8
  ret void
}

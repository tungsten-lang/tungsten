; Exercise the native ABI from operations.c. Keep this module self-contained
; so both targets can also be checked on the opposite host.
define i64 @repeat_fill(ptr %dst, ptr %src, i64 %offset, i64 %start) {
entry:
  br label %rounds
rounds:
  %r = phi i64 [ 0, %entry ], [ %next, %finish ]
  %sum = phi i64 [ 7, %entry ], [ %total, %finish ]
  %again = icmp ult i64 %r, 12
  br i1 %again, label %fill, label %done
fill:
  %i = phi i64 [ 0, %rounds ], [ %inc, %body ]
  %go = icmp slt i64 %i, 24
  br i1 %go, label %body, label %finish
body:
  %scaled = mul i64 %i, 71
  %value = xor i64 %scaled, %r
  %pos = add i64 %offset, %i
  %slot = getelementptr i64, ptr %dst, i64 %pos
  store i64 %value, ptr %slot, align 8
  %inc = add i64 %i, 1
  br label %fill
finish:
  %at = add i64 %start, %r
  %q = getelementptr i64, ptr %src, i64 %at
  %part = load i64, ptr %q, align 8
  %total = add i64 %sum, %part
  %next = add i64 %r, 1
  br label %rounds
done:
  ret i64 %sum
}

define i64 @find_byte(ptr %p, i64 %n, i8 %target) {
entry:
  br label %header
header:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %end = icmp uge i64 %i, %n
  br i1 %end, label %done, label %body
body:
  %q = getelementptr i8, ptr %p, i64 %i
  %byte = load i8, ptr %q, align 1
  %hit = icmp eq i8 %byte, %target
  br i1 %hit, label %done, label %latch
latch:
  %next = add i64 %i, 1
  br label %header
done:
  ret i64 %i
}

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

; The two cycles are independent. The extra copy of a must see the
; original value even when the allocator assigns one of the values a spill.
define void @rotate_slots(ptr %out, i64 %count) {
entry:
  br label %loop
loop:
  %a = phi i64 [ 1, %entry ], [ %b, %step ]
  %b = phi i64 [ 2, %entry ], [ %c, %step ]
  %c = phi i64 [ 3, %entry ], [ %a, %step ]
  %x = phi double [ 4.0, %entry ], [ %y, %step ]
  %y = phi double [ 5.0, %entry ], [ %x, %step ]
  %last = phi i64 [ 0, %entry ], [ %a, %step ]
  %i = phi i64 [ 0, %entry ], [ %next, %step ]
  %done = icmp eq i64 %i, %count
  br i1 %done, label %exit, label %step
step:
  %next = add i64 %i, 1
  br label %loop
exit:
  %u = fptoui double %x to i64
  %v = fptoui double %y to i64
  store i64 %a, ptr %out, align 8
  %p1 = getelementptr i64, ptr %out, i64 1
  store i64 %b, ptr %p1, align 8
  %p2 = getelementptr i64, ptr %out, i64 2
  store i64 %c, ptr %p2, align 8
  %p3 = getelementptr i64, ptr %out, i64 3
  store i64 %u, ptr %p3, align 8
  %p4 = getelementptr i64, ptr %out, i64 4
  store i64 %v, ptr %p4, align 8
  %p5 = getelementptr i64, ptr %out, i64 5
  store i64 %last, ptr %p5, align 8
  ret void
}

define void @widen_element(ptr %out, ptr %base, i64 %i) {
entry:
  %p = getelementptr i16, ptr %base, i64 %i
  %v = load i16, ptr %p, align 2
  %wide = zext i16 %v to i128
  store i128 %wide, ptr %out, align 8
  ret void
}

define i64 @signed_test(ptr %base, i64 %i) {
entry:
  %p = getelementptr i16, ptr %base, i64 %i
  %v = load i16, ptr %p, align 2
  %ok = icmp slt i16 %v, -17
  %result = zext i1 %ok to i64
  ret i64 %result
}

; All four PHIs must observe the previous iteration, including a cyclic FP swap.
declare double @llvm.fmuladd.f64(double, double, double)
define double @rotate_sum(double %x, double %y, i64 %count) {
entry:
  br label %loop
loop:
  %a = phi double [ %x, %entry ], [ %b, %step ]
  %b = phi double [ %y, %entry ], [ %a, %step ]
  %n = phi i64 [ %count, %entry ], [ %dec, %step ]
  %total = phi double [ 0.0, %entry ], [ %sum, %step ]
  %done = icmp eq i64 %n, 0
  br i1 %done, label %exit, label %step
step:
  %sum = call double @llvm.fmuladd.f64(double %a, double 2.0, double %total)
  %dec = sub i64 %n, 1
  br label %loop
exit:
  %valid = fcmp ord double %total, %b
  br i1 %valid, label %finish, label %invalid
finish:
  %result = fsub double %total, %b
  ret double %result
invalid:
  ret double -1.0
}

; The true arm goes straight to the join. The PHIs list edges in opposite orders.
define i64 @weighted_distance(i64 %x, i64 %y) {
entry:
  %d = sub i64 %x, %y
  %ge = icmp uge i64 %x, %y
  br i1 %ge, label %join, label %reverse
reverse:
  %neg = sub i64 0, %d
  br label %join
join:
  %min = phi i64 [ %x, %reverse ], [ %y, %entry ]
  %abs = phi i64 [ %d, %entry ], [ %neg, %reverse ]
  %first = mul i64 3, %min
  %second = mul i64 %abs, 5
  %result = add i64 %first, %second
  ret i64 %result
}

; The load cannot be speculated when the pointer is null.
define i64 @load_or_zero(ptr %ptr) {
entry:
  %ok = icmp ne ptr %ptr, null
  br i1 %ok, label %read, label %join
read:
  %val = load i64, ptr %ptr
  br label %join
join:
  %result = phi i64 [ 0, %entry ], [ %val, %read ]
  ret i64 %result
}

; The switch has a second incoming edge into the candidate body.
define i64 @shared_arm(i64 %x) {
entry:
  switch i64 %x, label %test [
    i64 7, label %inc
  ]
test:
  %lt = icmp ult i64 %x, 4
  br i1 %lt, label %inc, label %join
inc:
  %next = add i64 %x, 1
  br label %join
join:
  %result = phi i64 [ %x, %test ], [ %next, %inc ]
  ret i64 %result
}

; Dynamic bounds and nonzero offsets exercise full groups and scalar tails.
define i64 @fill_range(ptr %base, i64 %offset, i64 %limit, i64 %start) {
entry:
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %more = icmp slt i64 %i, %limit
  br i1 %more, label %body, label %done
body:
  %delta = mul i64 %i, -17
  %item = add i64 %start, %delta
  %index = add i64 %i, %offset
  %ptr = getelementptr i64, ptr %base, i64 %index
  store i64 %item, ptr %ptr, align 8
  %next = add i64 %i, 1
  br label %test
done:
  ret i64 %i
}

define i64 @fold_range(ptr %base, i64 %limit, i64 %bias, i64 %seed) {
entry:
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %acc = phi i64 [ %combined, %body ], [ %seed, %entry ]
  %more = icmp slt i64 %i, %limit
  br i1 %more, label %body, label %done
body:
  %ptr = getelementptr i64, ptr %base, i64 %i
  %val = load i64, ptr %ptr, align 8
  %biased = add i64 %bias, %val
  %combined = xor i64 %biased, %acc
  %next = add i64 %i, 1
  br label %test
done:
  %answer = add i64 %acc, %i
  ret i64 %answer
}

; The exit PHI must be selected by the header even after loop rotation.
; Reading i after computing next prevents these two values sharing a slot.
define i64 @sum_before(i64 %n) {
entry:
  %neg = icmp slt i64 %n, 0
  br i1 %neg, label %done, label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %total = phi i64 [ 0, %entry ], [ %sum, %body ]
  %stop = icmp eq i64 %i, %n
  br i1 %stop, label %done, label %body
body:
  %next = add i64 %i, 1
  %sum = add i64 %total, %i
  br label %test
done:
  %answer = phi i64 [ -1, %entry ], [ %total, %test ]
  ret i64 %answer
}

define double @scaled_square(double %x) {
entry:
  %square = fmul double %x, %x
  %scaled = fmul double 2.0, %square
  %ret = fadd double %scaled, -3.75
  ret double %ret
}

; Folding the first branch removes a predecessor and changes the block
; numbers of the switch, its cases, and the PHI at the join.
define i64 @switch_join(i64 %x) {
entry:
  br i1 false, label %cold, label %dispatch
cold:
  br label %join
dispatch:
  switch i64 %x, label %other [
    i64 7, label %first
    i64 9, label %second
  ]
first:
  %a = mul i64 %x, 2
  br label %join
second:
  %b = add i64 %x, 10
  br label %join
other:
  %z = sub i64 %x, 1
  br label %join
join:
  %v = phi i64 [ 99, %cold ], [ %a, %first ], [ %b, %second ], [ %z, %other ]
  ret i64 %v
}

define i64 @replace_neighbor(ptr %a, i64 %i, i64 %start) {
entry:
  %idx = add i64 %start, %i
  %p = getelementptr i64, ptr %a, i64 %idx
  %x = load i64, ptr %p, align 8
  %j = add i64 %i, -1
  %idy = add i64 %j, %start
  %q = getelementptr i64, ptr %a, i64 %idy
  %y = load i64, ptr %q, align 8
  store i64 %x, ptr %q, align 8
  ret i64 %y
}

define double @replace_previous(ptr %base, double %f) {
entry:
  %p = getelementptr double, ptr %base, i64 -1
  %x = load double, ptr %p, align 8
  store double %f, ptr %p, align 8
  ret double %x
}

define double @copy_bits(ptr %out, ptr %src, i64 %i, i64 %j) {
entry:
  %p = getelementptr i64, ptr %src, i64 %i
  %bits = load i64, ptr %p, align 8
  %f = bitcast i64 %bits to double
  %copy = bitcast double %f to i64
  %dst = getelementptr i64, ptr %out, i64 %j
  store i64 %copy, ptr %dst, align 8
  ret double %f
}

define i64 @multiply_both(i64 %a, i64 %b, i64 %c) {
entry:
  %p = mul i64 %a, %b
  %sum = add i64 %c, %p
  %q = mul i64 %b, %c
  %diff = sub i64 %sum, %q
  ret i64 %diff
}

; Exit via the header on exhaustion or the body on a match. After ARM64
; latch rotation the exit PHI still has to select the logical predecessor.
define i64 @stop_at(i64 %n, i64 %target) {
entry:
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %exit
body:
  %found = icmp eq i64 %i, %target
  %hit = sub i64 -1, %i
  br i1 %found, label %exit, label %latch
exit:
  %which = phi i64 [ %i, %test ], [ %hit, %body ]
  ret i64 %which
latch:
  %next = add i64 %i, 1
  br label %test
}

; Floating maps and adjacent scalar updates. Both pointers may alias.
define i64 @affine(ptr %src, ptr %dst, i64 %n, double %k, double %b) {
entry:
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %p = getelementptr double, ptr %src, i64 %i
  %x = load double, ptr %p, align 1
  %prod = fmul double %x, %k
  %sum = fadd double %prod, %b
  %q = getelementptr double, ptr %dst, i64 %i
  store double %sum, ptr %q, align 1
  %next = add i64 %i, 1
  br label %test
done:
  ret i64 %i
}

declare double @convert_step(ptr)
define i64 @cast_loop(ptr %dst, ptr %count, i64 %tag, i64 %n, i1 %start) {
entry:
  %before = load i64, ptr %count
  %mark = add i64 %before, 7
  store i64 %mark, ptr %count
  br i1 %start, label %prepare, label %skip
skip:
  %smaller = sub i64 %n, 1
  br label %prepare
prepare:
  %bound = phi i64 [ %n, %entry ], [ %smaller, %skip ]
  br label %test
test:
  %i = phi i64 [ 0, %prepare ], [ %next, %join ]
  %more = icmp slt i64 %i, %bound
  br i1 %more, label %body, label %done
body:
  %p = getelementptr double, ptr %dst, i64 %i
  %x = load double, ptr %p
  %bits = sub i64 %tag, 1
  %valid = icmp uge i64 %bits, 32
  br i1 %valid, label %number, label %fallback
number:
  %factor = bitcast i64 %bits to double
  br label %join
fallback:
  %other = call double @convert_step(ptr %count)
  br label %join
join:
  %k = phi double [ %factor, %number ], [ %other, %fallback ]
  %r = fmul double %x, %k
  store double %r, ptr %p
  %next = add i64 %i, 1
  br label %test
done:
  ret i64 %i
}

define i64 @combine(ptr %a, ptr %b, ptr %dst, i64 %n, double %k) {
entry:
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %p = getelementptr double, ptr %a, i64 %i
  %x = load double, ptr %p, align 1
  %q = getelementptr double, ptr %b, i64 %i
  %s = getelementptr i8, ptr %q, i64 -13
  %y = load double, ptr %s, align 1
  %prod = fmul double %x, %k
  %diff = fsub double %y, %prod
  %r = getelementptr double, ptr %dst, i64 %i
  store double %diff, ptr %r, align 1
  %next = add i64 %i, 1
  br label %test
done:
  ret i64 %i
}

; The effective gap is 24 bytes larger than the distance between bases.
define i64 @displaced(ptr %src, ptr %dst, i64 %n, double %k, double %b) {
entry:
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %p = getelementptr double, ptr %src, i64 %i
  %s = getelementptr i8, ptr %p, i64 -13
  %x = load double, ptr %s, align 1
  %prod = fmul double %x, %k
  %sum = fadd double %prod, %b
  %q = getelementptr double, ptr %dst, i64 %i
  %d = getelementptr i8, ptr %q, i64 11
  store double %sum, ptr %d, align 1
  %next = add i64 %i, 1
  br label %test
done:
  ret i64 %i
}

; Every four iterations, the next vector reads the previous vector's result.
define i64 @shift_four(ptr %src, i64 %n, float %b) {
entry:
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %p = getelementptr float, ptr %src, i64 %i
  %x = load float, ptr %p, align 1
  %sum = fsub float %b, %x
  %q = getelementptr i8, ptr %p, i64 16
  store float %sum, ptr %q, align 1
  %next = add i64 %i, 1
  br label %test
done:
  ret i64 %i
}

; Two vectors feed the next FMA. Both displacements are relative to p.
define i64 @shift_fma(ptr %src, i64 %n, double %k, double %b) {
entry:
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %p = getelementptr double, ptr %src, i64 %i
  %s = getelementptr i8, ptr %p, i64 -8
  %x = load double, ptr %s, align 1
  %sum = call double @llvm.fma.f64(double %x, double %k, double %b)
  %q = getelementptr i8, ptr %p, i64 24
  store double %sum, ptr %q, align 1
  %next = add i64 %i, 1
  br label %test
done:
  ret i64 %i
}

define i64 @inplace(ptr %src, ptr %dst, i64 %n, float %k, float %b) {
entry:
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %p = getelementptr float, ptr %src, i64 %i
  %x = load float, ptr %p, align 1
  %sum = fsub float %b, %x
  store float %sum, ptr %p, align 1
  %next = add i64 %i, 1
  br label %test
done:
  ret i64 %i
}

define void @pair(ptr %p, double %a, double %b, double %k) {
entry:
  %q = getelementptr double, ptr %p, i64 1
  %v0 = load double, ptr %p, align 1
  %t0 = fmul double %v0, %k
  %z0 = fsub double %t0, %a
  store double %z0, ptr %p, align 1
  %v1 = load double, ptr %q, align 1
  %t1 = fmul double %v1, %k
  %z1 = fsub double %t1, %b
  store double %z1, ptr %q, align 1
  ret void
}

define i64 @case_series(i64 %x) {
entry:
  %a = icmp eq i64 %x, -9
  br i1 %a, label %hit0, label %next1
hit0:
  ret i64 17
next1:
  %b = icmp eq i64 %x, -1
  br i1 %b, label %hit1, label %next2
hit1:
  ret i64 14
next2:
  %c = icmp eq i64 %x, 7
  br i1 %c, label %hit2, label %next3
hit2:
  ret i64 11
next3:
  %d = icmp eq i64 %x, 15
  br i1 %d, label %hit3, label %miss
hit3:
  ret i64 8
miss:
  ret i64 42
}

; Two predictable exits precede an irregular tail. The duplicate must
; return the earlier value, even when the normalized offsets wrap.
define i64 @case_irregular(i64 %x) {
entry:
  %a = icmp eq i64 %x, 12
  br i1 %a, label %hit0, label %next1
hit0:
  ret i64 17
next1:
  %b = icmp eq i64 %x, 5
  br i1 %b, label %hit1, label %next2
hit1:
  ret i64 -42
next2:
  %c = icmp eq i64 %x, -7
  br i1 %c, label %hit2, label %next3
hit2:
  ret i64 11
next3:
  %d = icmp eq i64 %x, 9223372036854775807
  br i1 %d, label %hit3, label %next4
hit3:
  ret i64 8
next4:
  %e = icmp eq i64 %x, -7
  br i1 %e, label %hit4, label %next5
hit4:
  ret i64 19
next5:
  %f = icmp eq i64 %x, -9223372036854775808
  br i1 %f, label %hit5, label %miss
hit5:
  ret i64 3
miss:
  ret i64 99
}

declare i64 @llvm.fshl.i64(i64, i64, i64)
declare i64 @llvm.fshr.i64(i64, i64, i64)
define i64 @funnel_mix(i64 %x, i64 %y) {
entry:
  %a = call i64 @llvm.fshl.i64(i64 %x, i64 %y, i64 11)
  %b = call i64 @llvm.fshr.i64(i64 %x, i64 %y, i64 69)
  %c = xor i64 %a, %b
  ret i64 %c
}

define i64 @leaf_mix(i64 %a, double %x, i64 %b, double %y, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h, double %z, double %v, double %w) {
entry:
  %ab = add i64 %a, %b
  %cd = xor i64 %c, %d
  %ef = sub i64 %e, %f
  %gh = mul i64 %g, %h
  %left = xor i64 %ab, %cd
  %right = add i64 %ef, %gh
  %sum = sub i64 %left, %right
  %xy = fmul double %x, %y
  %xyz = fadd double %xy, %z
  %prod = fmul double %xyz, %v
  %final = fsub double %prod, %w
  %bits = bitcast double %final to i64
  %answer = xor i64 %sum, %bits
  ret i64 %answer
}

declare i64 @step_word(i64)
define i64 @step_xor(i64 %x, i64 %y) {
entry:
  %v = xor i64 %x, %y
  %r = call i64 @step_word(i64 %v)
  ret i64 %r
}

; Materializing the first operand needs scratch space while %x is live.
define double @leaf_constant(double %x, double %y) {
entry:
  %tmp = fsub double 3.000000e+00, %y
  %r = fmul double %tmp, %x
  ret double %r
}

declare i64 @combine_args(i64, double, double, double, double, double, double, double, double, double)
define i64 @call_chain(i64 %n, double %x) {
entry:
  %keep = call i64 @step_word(i64 %n)
  %across = fadd double %x, 1.0
  %tmp = call i64 @step_word(i64 %keep)
  %arg = fadd double %across, %x
  %out = call i64 @combine_args(i64 %tmp, double %arg, double %x, double %x, double %x, double %x, double %x, double %x, double %x, double %arg)
  %sum = add i64 %out, %keep
  ret i64 %sum
}

declare double @step_fp(double)
define double @fp_chain(i64 %n, double %seed) {
entry:
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %x = phi double [ %seed, %entry ], [ %s, %body ]
  %more = icmp ult i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %a = fadd double %x, 5.000000e-01
  %b = call double @step_fp(double %a)
  %s = call double @step_fp(double %b)
  %next = add i64 %i, 1
  br label %test
done:
  ret double %x
}

; The last update is visible after the loop. A zero-trip loop preserves
; the previous global, including when reached after a nonempty call.
@published = global i64 17
define i64 @publish_bits(i64 %n, double %initial, double %delta) {
entry:
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %state = phi double [ %initial, %entry ], [ %sum, %body ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %gap = fsub double 1.0, %state
  %product = fmul double %state, %delta
  %sum = fmul double %product, %gap
  %bits = bitcast double %sum to i64
  %word = add i64 %bits, 281474976710656
  store i64 %word, ptr @published, align 8
  %next = add i64 %i, 1
  br label %test
done:
  %out = load i64, ptr @published, align 8
  ret i64 %out
}

; After sinking the last write this becomes an affine recurrence.
define i64 @publish_mix(i64 %n, i64 %seed, i64 %m, i64 %b) {
entry:
  br label %test
test:
  %state = phi i64 [ %value, %body ], [ %seed, %entry ]
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %product = mul i64 %state, %m
  %value = add i64 %product, %b
  store i64 %value, ptr @published, align 8
  %next = add i64 %i, 1
  br label %test
done:
  ret i64 %state
}

; A repeated loop-invariant choice and two pairs of chained FP addresses.
define i64 @guarded_sum(ptr %src, i64 %n, i64 %mode) {
entry:
  %flag = icmp slt i64 %mode, 0
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %sum = phi i64 [ 17, %entry ], [ %out, %latch ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %p = getelementptr i64, ptr %src, i64 %i
  %v = load i64, ptr %p, align 8
  br i1 %flag, label %add, label %sub
add:
  %a = add i64 %sum, %v
  br label %join
sub:
  %s = sub i64 %sum, %v
  br label %join
join:
  %m = phi i64 [ %a, %add ], [ %s, %sub ]
  br i1 %flag, label %left, label %right
left:
  %l = xor i64 %m, 123
  br label %latch
right:
  %r = mul i64 %m, 3
  br label %latch
latch:
  %out = phi i64 [ %l, %left ], [ %r, %right ]
  %next = add i64 %i, 1
  br label %test
done:
  ret i64 %sum
}

define void @adjacent(ptr %base) {
entry:
  %a = getelementptr i8, ptr %base, i64 24
  %b = getelementptr i8, ptr %a, i64 -24
  %x = load double, ptr %b, align 1
  %y = load double, ptr %a, align 1
  %lo = fsub double %x, %y
  store double %lo, ptr %b, align 1
  %c = getelementptr i8, ptr %a, i64 8
  %d = getelementptr i8, ptr %c, i64 -24
  %z = load double, ptr %d, align 1
  %w = load double, ptr %c, align 1
  %hi = fsub double %z, %w
  store double %hi, ptr %d, align 1
  ret void
}

define double @paired_norm(ptr %a, ptr %b, ptr %out) {
entry:
  %x = load double, ptr %a, align 1
  %y = load double, ptr %b, align 1
  %dx = fsub double %x, %y
  %ap = getelementptr i8, ptr %a, i64 8
  %bp = getelementptr i8, ptr %b, i64 8
  %z = load double, ptr %ap, align 1
  %w = load double, ptr %bp, align 1
  %dy = fsub double %z, %w
  %xx = fmul double %dx, %dx
  %yy = fmul double %dy, %dy
  %norm = fadd double %xx, %yy
  store double %dx, ptr %out, align 1
  %op = getelementptr i8, ptr %out, i64 8
  store double %dy, ptr %op, align 1
  ret double %norm
}

define i64 @triangle(ptr %a, ptr %b, i1 %skip) {
entry:
  br i1 %skip, label %exit, label %outer
outer:
  %i = phi i64 [ 0, %entry ], [ %inc, %latch ]
  %more = icmp slt i64 %i, 5
  br i1 %more, label %setup, label %exit
setup:
  %start = add i64 %i, 1
  br label %inner
inner:
  %j = phi i64 [ %start, %setup ], [ %next, %body ]
  %again = icmp ult i64 %j, 5
  br i1 %again, label %body, label %latch
body:
  %p = getelementptr double, ptr %a, i64 %i
  %q = getelementptr double, ptr %b, i64 %j
  %x = load double, ptr %p, align 8
  %y = load double, ptr %q, align 8
  %diff = fsub double %x, %y
  store double %diff, ptr %p, align 8
  %sum = fadd double %diff, %y
  store double %sum, ptr %q, align 8
  %next = add i64 %j, 1
  br label %inner
latch:
  %inc = add i64 %i, 1
  br label %outer
exit:
  %done = phi i64 [ -1, %entry ], [ %i, %outer ]
  ret i64 %done
}

define i64 @signed_at(ptr %base, i64 %i) {
entry:
  %p = getelementptr i32, ptr %base, i64 %i
  %v = load i32, ptr %p, align 1
  %out = sext i32 %v to i64
  ret i64 %out
}

declare { i64, i1 } @llvm.smul.with.overflow.i64(i64, i64)

; Multiple returns create an inlined preheader numbered after the loop.
; An edge to a vectorized header must never jump straight to the old body.
define internal i64 @choose_seed(i64 %n) alwaysinline {
entry:
  %flag = icmp eq i64 %n, 0
  br i1 %flag, label %low, label %high
low:
  ret i64 7
high:
  %mul = mul i64 %n, 127
  %other = xor i64 %mul, 47
  ret i64 %other
}

; A split inside a nested single-block expansion must preserve both
; the rest of that expansion and the original caller's suffix.
define internal i64 @adjust_seed(i64 %n) alwaysinline {
entry:
  %seed = call i64 @choose_seed(i64 %n)
  %sum = add i64 %seed, %n
  %result = mul i64 %sum, 37
  ret i64 %result
}

define i64 @forward_value(i64 %x) {
entry:
  %small = icmp ult i64 %x, 19
  br i1 %small, label %left, label %other
left:
  %a = mul i64 %x, 13
  br label %join
other:
  %b = sub i64 53, %x
  br label %tail
join:
  %v = phi i64 [ %a, %left ], [ %c, %tail ]
  %result = add i64 %v, 11
  br label %exit
tail:
  %c = xor i64 %b, 57
  br label %join
exit:
  ret i64 %result
}

define i64 @nested_seed(i64 %n) {
entry:
  %x = sub i64 %n, 1
  %a = call i64 @adjust_seed(i64 %n)
  %b = call i64 @adjust_seed(i64 %x)
  %result = sub i64 %a, %b
  ret i64 %result
}

define i64 @series(ptr %base, i64 %seed, i64 %offset) {
entry:
  %initial = call i64 @choose_seed(i64 %seed)
  br label %head
head:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %state = phi i64 [ %initial, %entry ], [ %value, %loop ]
  %more = icmp ult i64 %i, 80
  br i1 %more, label %loop, label %exit
loop:
  %p = mul i64 %state, -34567
  %wide = and i64 %p, 4294967295
  %mixed = add i64 %wide, 983
  %value = and i64 %mixed, 131071
  %index = add i64 %offset, %i
  %dst = getelementptr i32, ptr %base, i64 %index
  %word = trunc i64 %value to i32
  store i32 %word, ptr %dst, align 1
  %next = add i64 %i, 1
  br label %head
exit:
  %out = xor i64 %state, %i
  ret i64 %out
}

define i64 @exact_step(i64 %x) {
entry:
  %rem = srem i64 %x, 8
  %ok = icmp eq i64 %rem, 0
  br i1 %ok, label %exact, label %other
exact:
  %q = sdiv i64 %x, 8
  br label %join
other:
  %m = mul i64 %x, 5
  %alt = add i64 %m, 1
  br label %join
join:
  %answer = phi i64 [ %alt, %other ], [ %q, %exact ]
  ret i64 %answer
}

@last_value = global i64 0

define i64 @recompute(i64 %seed) {
entry:
  br label %head
head:
  %round = phi i64 [ 0, %entry ], [ %next, %latch ]
  %result = phi i64 [ 0, %entry ], [ %state, %latch ]
  %more = icmp slt i64 %round, 73
  br i1 %more, label %inner, label %exit
inner:
  %i = phi i64 [ 0, %head ], [ %inc, %body ]
  %state = phi i64 [ %seed, %head ], [ %mix, %body ]
  %again = icmp ult i64 %i, 9
  br i1 %again, label %body, label %latch
body:
  %mix = add i64 %state, %i
  store i64 %mix, ptr @last_value
  %inc = add i64 %i, 1
  br label %inner
latch:
  %next = add i64 %round, 1
  br label %head
exit:
  %val = load i64, ptr @last_value
  %total = add i64 %result, %val
  %out = add i64 %total, %round
  ret i64 %out
}

define i64 @sum_countdowns(i64 %base) {
entry:
  br label %head
head:
  %i = phi i64 [ 1, %entry ], [ %next, %finish ]
  %sum = phi i64 [ %base, %entry ], [ %total, %finish ]
  %more = icmp sle i64 %i, 128
  br i1 %more, label %inner, label %exit
inner:
  %x = phi i64 [ %i, %head ], [ %dec, %step ]
  %y = phi i64 [ 0, %head ], [ %advance, %step ]
  %continue = icmp ugt i64 %x, 0
  br i1 %continue, label %step, label %finish
step:
  %dec = sub i64 %x, 1
  %mix = xor i64 %x, %y
  %advance = add i64 %mix, %i
  br label %inner
finish:
  %total = add i64 %sum, %y
  %next = add i64 %i, 1
  br label %head
exit:
  ret i64 %sum
}

define i64 @repeat_xor(ptr %p, i64 %n, i64 %seed, i64 %offset) {
entry:
  br label %outer
outer:
  %r = phi i64 [ 0, %entry ], [ %next, %latch ]
  %sum = phi i64 [ %seed, %entry ], [ %state, %latch ]
  %more = icmp slt i64 %r, %n
  br i1 %more, label %inner, label %exit
inner:
  %state = phi i64 [ %sum, %outer ], [ %updated, %body ]
  %i = phi i64 [ 0, %outer ], [ %inc, %body ]
  %go = icmp ult i64 %i, 19
  br i1 %go, label %body, label %latch
body:
  %index = add i64 %i, %offset
  %addr = getelementptr i64, ptr %p, i64 %index
  %v = load i64, ptr %addr, align 1
  %shifted = add i64 %v, %r
  %updated = xor i64 %state, %shifted
  %inc = add i64 %i, 1
  br label %inner
latch:
  %next = add i64 %r, 1
  br label %outer
exit:
  %result = xor i64 %sum, %r
  ret i64 %result
}

define i64 @repeat_header(ptr %p, i64 %n, i64 %seed, ptr %startp) {
entry:
  br label %outer
outer:
  %r = phi i64 [ 0, %entry ], [ %next, %latch ]
  %sum = phi i64 [ %seed, %entry ], [ %state, %latch ]
  %more = icmp slt i64 %r, %n
  br i1 %more, label %inner, label %exit
inner:
  %state = phi i64 [ %sum, %outer ], [ %updated, %body ]
  %i = phi i64 [ 0, %outer ], [ %inc, %body ]
  %go = icmp ult i64 %i, 19
  br i1 %go, label %body, label %latch
body:
  %slots = load ptr, ptr %p, align 8, !tbaa !31416
  %start = load i32, ptr %startp, align 4, !tbaa !31416
  %offset = sext i32 %start to i64
  %index = add i64 %i, %offset
  %addr = getelementptr i64, ptr %slots, i64 %index
  %v = load i64, ptr %addr, align 1
  %shifted = add i64 %v, %r
  %updated = xor i64 %state, %shifted
  %inc = add i64 %i, 1
  br label %inner
latch:
  %next = add i64 %r, 1
  br label %outer
exit:
  %result = xor i64 %sum, %r
  ret i64 %result
}

define i64 @repeat_sum(ptr %p, i64 %n, i64 %seed, i64 %offset) {
entry:
  br label %outer
outer:
  %r = phi i64 [ 0, %entry ], [ %next, %latch ]
  %sum = phi i64 [ %seed, %entry ], [ %state, %latch ]
  %more = icmp slt i64 %r, %n
  br i1 %more, label %inner, label %exit
inner:
  %state = phi i64 [ %sum, %outer ], [ %updated, %body ]
  %i = phi i64 [ 0, %outer ], [ %inc, %body ]
  %go = icmp ult i64 %i, 19
  br i1 %go, label %body, label %latch
body:
  %index = add i64 %i, %offset
  %addr = getelementptr i64, ptr %p, i64 %index
  %v = load i64, ptr %addr, align 1
  %shifted = add i64 %v, %r
  %updated = add i64 %state, %shifted
  %inc = add i64 %i, 1
  br label %inner
latch:
  %next = add i64 %r, 1
  br label %outer
exit:
  %result = xor i64 %sum, %r
  ret i64 %result
}

define i64 @pair_check(i64 %a, i64 %b, i64 %c) {
entry:
  %one = icmp slt i64 %a, %b
  %two = icmp ugt i64 %c, 13
  %both = or i1 %one, %two
  br i1 %both, label %yes, label %no
yes:
  ret i64 1
no:
  ret i64 0
}

define i64 @sum_steps(i64 %seed, i64 %limit, i64 %base) {
entry:
  br label %head
head:
  %i = phi i64 [ 1, %entry ], [ %next, %finish ]
  %sum = phi i64 [ %base, %entry ], [ %total, %finish ]
  %more = icmp sle i64 %i, 128
  br i1 %more, label %guard, label %exit
guard:
  %skip = icmp eq i64 %i, 0
  br i1 %skip, label %finish, label %setup
setup:
  %initial = xor i64 %i, %seed
  %start = and i64 %initial, 63
  br label %inner
inner:
  %x = phi i64 [ %start, %setup ], [ %dec, %step ]
  %y = phi i64 [ %seed, %setup ], [ %advance, %step ]
  %continue = icmp ugt i64 %x, %limit
  br i1 %continue, label %step, label %finish
step:
  %dec = sub i64 %x, 1
  %mix = xor i64 %x, %y
  %advance = add i64 %mix, %i
  br label %inner
finish:
  %out = phi i64 [ %y, %inner ], [ 3, %guard ]
  %total = add i64 %sum, %out
  %next = add i64 %i, 1
  br label %head
exit:
  %result = xor i64 %sum, %i
  ret i64 %result
}

define i64 @bounded_product(i64 %x) {
entry:
  %mask = and i64 %x, -9223372036854743041
  %set = or i64 %mask, -9223372036854775808
  %tag = lshr i64 %set, 48
  %hi = shl i64 %set, 16
  %v = ashr i64 %hi, 16
  %pair = call { i64, i1 } @llvm.smul.with.overflow.i64(i64 %v, i64 4294967295)
  %p = extractvalue { i64, i1 } %pair, 0
  %of = extractvalue { i64, i1 } %pair, 1
  %lo = shl i64 %p, 16
  %s = ashr i64 %lo, 16
  %combined = xor i64 %s, %tag
  %r = select i1 %of, i64 -1, i64 %combined
  ret i64 %r
}

define i64 @advance(i64 %n, i64 %seed, i64 %m, i64 %b) {
entry:
  br label %head
head:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %x = phi i64 [ %y, %body ], [ %seed, %entry ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %exit
body:
  %prod = mul i64 %m, %x
  %y = add i64 %b, %prod
  %next = add i64 %i, 1
  br label %head
exit:
  %result = xor i64 %i, %x
  ret i64 %result
}

define i64 @search_count(double %seed, double %limit, i64 %base) {
entry:
  %initial = call i64 @choose_seed(i64 %base)
  br label %outer
outer:
  %sum = phi i64 [ %initial, %entry ], [ %total, %finish ]
  %i = phi i64 [ 0, %entry ], [ %next, %finish ]
  %more = icmp ult i64 %i, 12
  br i1 %more, label %setup, label %exit
setup:
  %index = sitofp i64 %i to double
  %start = fadd double %seed, %index
  br label %inner
inner:
  %j = phi i64 [ 0, %setup ], [ %inc, %step ]
  %value = phi double [ %start, %setup ], [ %updated, %step ]
  %room = icmp slt i64 %j, 13
  br i1 %room, label %check, label %finish
check:
  %end = fcmp ogt double %value, %limit
  br i1 %end, label %finish, label %step
step:
  %updated = fadd double %value, 1.500000e+00
  %inc = add i64 %j, 1
  br label %inner
finish:
  %total = add i64 %sum, %j
  %next = add i64 %i, 1
  br label %outer
exit:
  %result = add i64 %sum, %i
  ret i64 %result
}

; The product alone rounds to one on the cancellation inputs in operations.c.
declare double @llvm.fma.f64(double, double, double)
define i64 @axpy_view(ptr %x, ptr %y, i64 %n, double %k) {
entry:
  br label %test
test:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %body, label %done
body:
  %xp = getelementptr i8, ptr %x, i64 8
  %xs = load ptr, ptr %xp, align 8, !tbaa !31416
  %xa = load i32, ptr %x, align 4, !tbaa !31416
  %xb = sext i32 %xa to i64
  %xi = add i64 %i, %xb
  %px = getelementptr double, ptr %xs, i64 %xi
  %a = load double, ptr %px, align 8, !tbaa !31417
  %yp = getelementptr i8, ptr %y, i64 8
  %ys = load ptr, ptr %yp, align 8, !tbaa !31416
  %ya = load i32, ptr %y, align 4, !tbaa !31416
  %yb = sext i32 %ya to i64
  %yi = add i64 %i, %yb
  %py = getelementptr double, ptr %ys, i64 %yi
  %b = load double, ptr %py, align 8, !tbaa !31417
  %sum = call double @llvm.fma.f64(double %a, double %k, double %b)
  store double %sum, ptr %py, align 8, !tbaa !31417
  %next = add i64 %i, 1
  br label %test
done:
  ret i64 %i
}

define double @fma_f64(double %x, double %y, double %z) {
entry:
  %r = call double @llvm.fma.f64(double %x, double %y, double %z)
  ret double %r
}

declare float @llvm.fma.f32(float, float, float)
define float @fma_f32(float %x, float %y, float %z) {
entry:
  %r = call float @llvm.fma.f32(float %x, float %y, float %z)
  ret float %r
}

define i16 @pack_double(double %d) {
entry:
  %h = fptrunc double %d to half
  %u = bitcast half %h to i16
  ret i16 %u
}

define i16 @pack_float(float %f) {
entry:
  %h = fptrunc float %f to half
  %u = bitcast half %h to i16
  ret i16 %u
}

define double @unpack_double(i16 %u) {
entry:
  %h = bitcast i16 %u to half
  %d = fpext half %h to double
  ret double %d
}

define float @unpack_float(i16 %u) {
entry:
  %h = bitcast i16 %u to half
  %f = fpext half %h to float
  ret float %f
}

define double @half_memory(ptr %out, double %d) {
entry:
  %h = fptrunc double %d to half
  store half %h, ptr %out, align 2
  %v = load half, ptr %out, align 2
  %r = fpext half %v to double
  ret double %r
}

declare i1 @llvm.abs.i1(i1, i1 immarg)
declare i8 @llvm.abs.i8(i8, i1 immarg)
declare i16 @llvm.abs.i16(i16, i1 immarg)
declare i32 @llvm.abs.i32(i32, i1 immarg)
declare i64 @llvm.abs.i64(i64, i1 immarg)

define i64 @magnitude1(i64 %x) {
entry:
  %a = trunc i64 %x to i1
  %m = call i1 @llvm.abs.i1(i1 %a, i1 false)
  %z = zext i1 %m to i64
  ret i64 %z
}

define i64 @magnitude8(i64 %x) {
entry:
  %a = trunc i64 %x to i8
  %m = call i8 @llvm.abs.i8(i8 %a, i1 false)
  %z = zext i8 %m to i64
  ret i64 %z
}

define i64 @magnitude16(i64 %x) {
entry:
  %a = trunc i64 %x to i16
  %m = call i16 @llvm.abs.i16(i16 %a, i1 false)
  %z = zext i16 %m to i64
  ret i64 %z
}

define i64 @magnitude32(i64 %x) {
entry:
  %a = trunc i64 %x to i32
  %m = call i32 @llvm.abs.i32(i32 %a, i1 false)
  %z = zext i32 %m to i64
  ret i64 %z
}

define double @iterate_product(double %seed, double %factor, i64 %n, ptr %count) {
entry:
  br label %head
head:
  %i = phi i64 [ 0, %entry ], [ %inc, %step ]
  %x = phi double [ %seed, %entry ], [ %next, %step ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %step, label %exit
step:
  %left = fmul double %factor, %x
  %right = fsub double 1.0, %x
  %next = fmul double %left, %right
  %inc = add i64 %i, 1
  br label %head
exit:
  store i64 %i, ptr %count
  ret double %x
}

define double @relax(double %seed, double %factor, double %target, i64 %n) {
entry:
  br label %head
head:
  %i = phi i64 [ 0, %entry ], [ %inc, %step ]
  %x = phi double [ %seed, %entry ], [ %next, %step ]
  %more = icmp slt i64 %i, %n
  br i1 %more, label %step, label %exit
step:
  %delta = fsub double %target, %x
  %next = call double @llvm.fma.f64(double %factor, double %delta, double %x)
  %inc = add i64 %i, 1
  br label %head
exit:
  ret double %x
}

define i64 @magnitude64(i64 %x) {
entry:
  %m = call i64 @llvm.abs.i64(i64 %x, i1 false)
  ret i64 %m
}

; A length may change via the header itself or a call with no array argument.
declare i64 @w_array_zeros(i64, i64)
declare void @change_header()
define i32 @update_size(i64 %n) {
entry:
  %arr = call i64 @w_array_zeros(i64 64, i64 10)
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %base = and i64 %arr, 281474976710640
  %p = inttoptr i64 %base to ptr
  %szp = getelementptr i8, ptr %p, i64 4
  %sz = load i32, ptr %szp, align 4
  %v = add i32 %sz, 1
  store i32 %v, ptr %szp, align 4
  %next = add i64 %i, 1
  %again = icmp ult i64 %next, %n
  br i1 %again, label %loop, label %end
end:
  ret i32 %sz
}

define i32 @observe_update(i64 %n) {
entry:
  %arr = call i64 @w_array_zeros(i64 64, i64 10)
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %base = and i64 %arr, 281474976710640
  %p = inttoptr i64 %base to ptr
  %szp = getelementptr i8, ptr %p, i64 4
  %sz = load i32, ptr %szp, align 4
  call void @change_header()
  %next = add i64 %i, 1
  %again = icmp ult i64 %next, %n
  br i1 %again, label %loop, label %end
end:
  ret i32 %sz
}

define i64 @read_if_entered(ptr %p, i64 %n) {
entry:
  br label %header
header:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %sum = phi i64 [ 0, %entry ], [ %more, %body ]
  %go = icmp ult i64 %i, %n
  br i1 %go, label %body, label %done
body:
  %value = load i64, ptr %p
  %more = add i64 %sum, %value
  %next = add i64 %i, 1
  br label %header
done:
  ret i64 %sum
}

!31414 = !{!"tungsten_tbaa_root"}
!31415 = !{!"warray_data", !31414}
!31418 = !{!"warray_header", !31414}
!31416 = !{!31418, !31418, i64 0}
!31417 = !{!31415, !31415, i64 0}

# Myers' bit-vector edit distance for the ASCII case of String#levenshtein.
# Only heap strings (tag 0xfff9, mode 7, symbol bit clear) have an inline
# WStringMetaView followed by data at offset 16. Bit 31 of len_flags marks
# ASCII. Other encodings and layouts use the original runtime operation.
#
# After stripping equal ends, build an equality mask per byte for up to
# 64 positions in the longer string. pv and mv track vertical +1 and -1
# differences between neighboring cells of the edit-distance matrix.
# Each byte of the shorter string updates one column in parallel. The
# carry through consecutive set bits of pv propagates a match.
#
# A block starts with distance 'end' to the empty string. Deltas carry
# the horizontal differences from the bottom of one block to the top
# of the next (bit 0 for +1, bit 1 for -1, both clear for 0). Use the
# last active bit of ph and mh even when the final block is partial.
# Keeping this out of line limits scratch space to 4 KiB per call.
-> cinder_ascii_distance_ir
  ir = <<~LLVM
    define internal i64 @__cinder_ascii_distance(i64 %a, i64 %b, i64 %op) noinline {
    entry:
      %masks = alloca [256 x i64], align 8
      %deltas = alloca [2048 x i8], align 8
      %at = and i64 %a, -281474976710641
      %bt = and i64 %b, -281474976710641
      %ah = icmp eq i64 %at, -1970324836974578
      %bh = icmp eq i64 %bt, -1970324836974578
      %heap = and i1 %ah, %bh
      %different = icmp ne i64 %a, %b
      %check = and i1 %heap, %different
      br i1 %check, label %header, label %fallback
    header:
      %ai = and i64 %a, 281474976710640
      %bi = and i64 %b, 281474976710640
      %ap = inttoptr i64 %ai to ptr
      %bp = inttoptr i64 %bi to ptr
      %alp = getelementptr i8, ptr %ap, i64 8
      %blp = getelementptr i8, ptr %bp, i64 8
      %al = load i32, ptr %alp, align 4
      %bl = load i32, ptr %blp, align 4
      %flags = and i32 %al, %bl
      %ascii = icmp slt i32 %flags, 0
      br i1 %ascii, label %lengths, label %fallback
    lengths:
      %an = and i32 %al, 2147483647
      %bn = and i32 %bl, 2147483647
      %la = zext i32 %an to i64
      %lb = zext i32 %bn to i64
      %swap = icmp ult i64 %la, %lb
      %long = select i1 %swap, i64 %lb, i64 %la
      %short = select i1 %swap, i64 %la, i64 %lb
      %small = icmp ult i64 %short, 32
      %large = icmp ugt i64 %short, 2048
      %skip = or i1 %small, %large
      br i1 %skip, label %fallback, label %order
    order:
      %pbase = select i1 %swap, ptr %bp, ptr %ap
      %tbase = select i1 %swap, ptr %ap, ptr %bp
      %p0 = getelementptr i8, ptr %pbase, i64 16
      %t0 = getelementptr i8, ptr %tbase, i64 16
      %gap = sub i64 %long, %short
      br label %prefix
    prefix:
      %lo = phi i64 [ 0, %order ], [ %lo1, %prefix.more ]
      %frontp = getelementptr i8, ptr %p0, i64 %lo
      %frontt = getelementptr i8, ptr %t0, i64 %lo
      %fronta = load i8, ptr %frontp, align 1
      %frontb = load i8, ptr %frontt, align 1
      %samefront = icmp eq i8 %fronta, %frontb
      br i1 %samefront, label %prefix.more, label %suffix
    prefix.more:
      %lo1 = add i64 %lo, 1
      %atend = icmp eq i64 %lo1, %short
      br i1 %atend, label %empty, label %prefix
    suffix:
      %hi = phi i64 [ %short, %prefix ], [ %hi1, %suffix.more ]
      %hi1 = sub i64 %hi, 1
      %hi2 = add i64 %hi1, %gap
      %backp = getelementptr i8, ptr %p0, i64 %hi2
      %backt = getelementptr i8, ptr %t0, i64 %hi1
      %backa = load i8, ptr %backp, align 1
      %backb = load i8, ptr %backt, align 1
      %sameback = icmp eq i8 %backa, %backb
      br i1 %sameback, label %suffix.more, label %prepare
    suffix.more:
      %atstart = icmp eq i64 %hi1, %lo
      br i1 %atstart, label %empty, label %suffix
    empty:
      %lengthdiff = or i64 %gap, -1688849860263936
      ret i64 %lengthdiff
    prepare:
      %n = sub i64 %hi, %lo
      %m = add i64 %n, %gap
      %pat = getelementptr i8, ptr %p0, i64 %lo
      %text = getelementptr i8, ptr %t0, i64 %lo
      call void @llvm.memset.p0.i64(ptr %deltas, i8 1, i64 %n, i1 false)
      br label %block
    block:
      %start = phi i64 [ 0, %prepare ], [ %end, %advance ]
      %remaining = sub i64 %m, %start
      %full = icmp uge i64 %remaining, 64
      %width = select i1 %full, i64 64, i64 %remaining
      %end = add i64 %start, %width
      %last = sub i64 %width, 1
      %chunk = getelementptr i8, ptr %pat, i64 %start
      call void @llvm.memset.p0.i64(ptr %masks, i8 0, i64 2048, i1 false)
      br label %build
    build:
      %i = phi i64 [ 0, %block ], [ %inc, %build ]
      %p = getelementptr i8, ptr %chunk, i64 %i
      %ch = load i8, ptr %p, align 1
      %idx = zext i8 %ch to i64
      %word = getelementptr i64, ptr %masks, i64 %idx
      %old = load i64, ptr %word, align 8
      %bit = shl i64 1, %i
      %mask = or i64 %old, %bit
      store i64 %mask, ptr %word, align 8
      %inc = add i64 %i, 1
      %more = icmp ult i64 %inc, %width
      br i1 %more, label %build, label %scan
    scan:
      %j = phi i64 [ 0, %build ], [ %next, %scan ]
      %pv = phi i64 [ -1, %build ], [ %pnext, %scan ]
      %mv = phi i64 [ 0, %build ], [ %mnext, %scan ]
      %score = phi i64 [ %end, %build ], [ %updated, %scan ]
      %t = getelementptr i8, ptr %text, i64 %j
      %byte = load i8, ptr %t, align 1
      %code = zext i8 %byte to i64
      %eqp = getelementptr i64, ptr %masks, i64 %code
      %eq = load i64, ptr %eqp, align 8
      %d = getelementptr i8, ptr %deltas, i64 %j
      %hin = load i8, ptr %d, align 1
      %delta = zext i8 %hin to i64
      %pos = and i64 %delta, 1
      %neg = lshr i64 %delta, 1
      %xv = or i64 %eq, %mv
      %e = or i64 %eq, %neg
      %match = and i64 %e, %pv
      %carry = add i64 %match, %pv
      %diff = xor i64 %carry, %pv
      %xh = or i64 %diff, %e
      %either = or i64 %xh, %pv
      %neither = xor i64 %either, -1
      %ph = or i64 %mv, %neither
      %mh = and i64 %pv, %xh
      %ps = lshr i64 %ph, %last
      %ms = lshr i64 %mh, %last
      %plus = and i64 %ps, 1
      %minus = and i64 %ms, 1
      %twice = shl i64 %minus, 1
      %hout = or i64 %plus, %twice
      %stored = trunc i64 %hout to i8
      store i8 %stored, ptr %d, align 1
      %change = sub i64 %plus, %minus
      %updated = add i64 %score, %change
      %p2 = shl i64 %ph, 1
      %m2 = shl i64 %mh, 1
      %pin = or i64 %p2, %pos
      %min = or i64 %m2, %neg
      %any = or i64 %xv, %pin
      %none = xor i64 %any, -1
      %pnext = or i64 %min, %none
      %mnext = and i64 %pin, %xv
      %next = add i64 %j, 1
      %again = icmp ult i64 %next, %n
      br i1 %again, label %scan, label %advance
    advance:
      %repeat = icmp ult i64 %end, %m
      br i1 %repeat, label %block, label %finish
    finish:
      %answer = or i64 %updated, -1688849860263936
      ret i64 %answer
    fallback:
      %slow = call i64 @w_string_from_codes(i64 %a, i64 %b, i64 %op)
      ret i64 %slow
    }
  LLVM
  ir

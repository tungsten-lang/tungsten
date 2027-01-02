# cinder/ll_parser — Streaming Zero-Split LLVM IR (.ll) Parser & Data Section Builder.
#
# Designed to parse 575,000+ line / 25 MB Tungsten `.ll` modules in < 0.5s:
#   - Uses raw C byte pointers (`ll <<~IR` loops) to scan lines, decode `c"...\00"`
#     static string slabs, and emit multi-thousand-row compact integer/pointer tables
#     without splitting strings or allocating per-token Arrays.
#   - Performs linear-scan intra-block stack slot reuse so even 15,000-line functions
#     keep compact L1-hot stack frames (~2-6 KB instead of 100+ KB).

use ./buf
use ./macho64
use ./elf64
use ./ll_vec128

# ---- Fast C-level byte scanning & parsing primitives ----

fn ll_find_nl(ptr, pos, limit) (i64 i64 i64) i64
  ll <<~IR
    %base = inttoptr i64 %ptr to ptr
    br label %loop
  loop:
    %i = phi i64 [ %pos, %0 ], [ %ni, %step ]
    %cmp = icmp slt i64 %i, %limit
    br i1 %cmp, label %body, label %done
  body:
    %p = getelementptr i8, ptr %base, i64 %i
    %b = load i8, ptr %p, align 1
    %is_nl = icmp eq i8 %b, 10
    br i1 %is_nl, label %done, label %step
  step:
    %ni = add i64 %i, 1
    br label %loop
  done:
    ret i64 %i
  IR

# End of the function body starting at `pos`: the position after the first `\n}` in `[pos, limit)`, or `limit`.
# `}` is rare inside a body, so the scan tests eight bytes at a time for one (the "has a zero byte" trick on
# the word xor 0x7d7d...) and looks at single bytes only around a hit and in the last few bytes.
fn ll_find_fn_end(ptr, pos, limit) (i64 i64 i64) i64
  ll <<~IR
    %base = inttoptr i64 %ptr to ptr
    %j0 = add i64 %pos, 1
    br label %wloop
  wloop:
    %j = phi i64 [ %j0, %0 ], [ %j8, %wmiss ], [ %bj1, %bmiss ]
    %j8 = add i64 %j, 8
    %fits = icmp sle i64 %j8, %limit
    br i1 %fits, label %wbody, label %tail
  wbody:
    %wp = getelementptr i8, ptr %base, i64 %j
    %w = load i64, ptr %wp, align 1
    %x = xor i64 %w, 9042521604759584125
    %s = sub i64 %x, 72340172838076673
    %nx = xor i64 %x, -1
    %a = and i64 %s, %nx
    %t = and i64 %a, -9187201950435737472
    %hit = icmp ne i64 %t, 0
    br i1 %hit, label %bscan, label %wmiss
  wmiss:
    br label %wloop
  bscan:
    %bj = phi i64 [ %j, %wbody ], [ %bj1, %bcont ]
    %bp = getelementptr i8, ptr %base, i64 %bj
    %bb = load i8, ptr %bp, align 1
    %b_is_br = icmp eq i8 %bb, 125
    br i1 %b_is_br, label %bchk, label %bstep
  bchk:
    %bpj = sub i64 %bj, 1
    %bpp = getelementptr i8, ptr %base, i64 %bpj
    %bpb = load i8, ptr %bpp, align 1
    %b_is_nl = icmp eq i8 %bpb, 10
    br i1 %b_is_nl, label %bfound, label %bstep
  bstep:
    %bj1 = add i64 %bj, 1
    %bmore = icmp slt i64 %bj1, %j8
    br i1 %bmore, label %bcont, label %bmiss
  bcont:
    br label %bscan
  bmiss:
    br label %wloop
  bfound:
    %br_end = add i64 %bj, 1
    ret i64 %br_end
  tail:
    %tj = phi i64 [ %j, %wloop ], [ %tj1, %tstep ]
    %tmore = icmp slt i64 %tj, %limit
    br i1 %tmore, label %tbody, label %done
  tbody:
    %tp = getelementptr i8, ptr %base, i64 %tj
    %tb = load i8, ptr %tp, align 1
    %t_is_br = icmp eq i8 %tb, 125
    br i1 %t_is_br, label %tchk, label %tstep
  tchk:
    %tpj = sub i64 %tj, 1
    %tpp = getelementptr i8, ptr %base, i64 %tpj
    %tpb = load i8, ptr %tpp, align 1
    %t_is_nl = icmp eq i8 %tpb, 10
    br i1 %t_is_nl, label %tfound, label %tstep
  tstep:
    %tj1 = add i64 %tj, 1
    br label %tail
  tfound:
    %tr_end = add i64 %tj, 1
    ret i64 %tr_end
  done:
    ret i64 %limit
  IR

# Position of the first byte in `[pos, limit)` equal to `b0`, `b1` or `b2` (pass one value twice to look for
# fewer), or `limit`. Eight bytes at a time, like `ll_find_fn_end`; the byte loop takes over at a word that
# holds one of them and for the last few bytes.
fn ll_find_any3(ptr, pos, limit, b0, b1, b2) (i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    %base = inttoptr i64 %ptr to ptr
    %m0 = mul i64 %b0, 72340172838076673
    %m1 = mul i64 %b1, 72340172838076673
    %m2 = mul i64 %b2, 72340172838076673
    br label %wloop
  wloop:
    %j = phi i64 [ %pos, %0 ], [ %j8, %wbody ]
    %j8 = add i64 %j, 8
    %fits = icmp sle i64 %j8, %limit
    br i1 %fits, label %wbody, label %tail
  wbody:
    %wp = getelementptr i8, ptr %base, i64 %j
    %w = load i64, ptr %wp, align 1
    %x0 = xor i64 %w, %m0
    %s0 = sub i64 %x0, 72340172838076673
    %n0 = xor i64 %x0, -1
    %a0 = and i64 %s0, %n0
    %x1 = xor i64 %w, %m1
    %s1 = sub i64 %x1, 72340172838076673
    %n1 = xor i64 %x1, -1
    %a1 = and i64 %s1, %n1
    %x2 = xor i64 %w, %m2
    %s2 = sub i64 %x2, 72340172838076673
    %n2 = xor i64 %x2, -1
    %a2 = and i64 %s2, %n2
    %o01 = or i64 %a0, %a1
    %o = or i64 %o01, %a2
    %t = and i64 %o, -9187201950435737472
    %hit = icmp ne i64 %t, 0
    br i1 %hit, label %tail, label %wloop
  tail:
    %tj = phi i64 [ %j, %wloop ], [ %j, %wbody ], [ %tj1, %tstep ]
    %tmore = icmp slt i64 %tj, %limit
    br i1 %tmore, label %tbody, label %done
  tbody:
    %tp = getelementptr i8, ptr %base, i64 %tj
    %tb = load i8, ptr %tp, align 1
    %tz = zext i8 %tb to i64
    %e0 = icmp eq i64 %tz, %b0
    %e1 = icmp eq i64 %tz, %b1
    %e2 = icmp eq i64 %tz, %b2
    %e01 = or i1 %e0, %e1
    %e = or i1 %e01, %e2
    br i1 %e, label %found, label %tstep
  tstep:
    %tj1 = add i64 %tj, 1
    br label %tail
  found:
    ret i64 %tj
  done:
    ret i64 %limit
  IR

# Decode LLVM `c"..."` escaped byte literal starting just after `c"` at `pos`, writing directly
# into `dst_ptr` (up to `max_out` bytes). Returns number of decoded bytes written!
fn ll_decode_cbytes(dst_ptr, src_ptr, pos, limit) (i64 i64 i64 i64) i64
  ll <<~IR
    %dst = inttoptr i64 %dst_ptr to ptr
    %src = inttoptr i64 %src_ptr to ptr
    br label %loop
  loop:
    %si = phi i64 [ %pos, %0 ], [ %nsi, %cont ]
    %di = phi i64 [ 0, %0 ], [ %ndi, %cont ]
    %ok = icmp slt i64 %si, %limit
    br i1 %ok, label %body, label %done
  body:
    %sp = getelementptr i8, ptr %src, i64 %si
    %ch = load i8, ptr %sp, align 1
    %is_q = icmp eq i8 %ch, 34
    br i1 %is_q, label %done, label %chk_esc
  chk_esc:
    %is_bs = icmp eq i8 %ch, 92
    br i1 %is_bs, label %esc, label %plain
  plain:
    %dp0 = getelementptr i8, ptr %dst, i64 %di
    store i8 %ch, ptr %dp0, align 1
    %si_p = add i64 %si, 1
    %di_p = add i64 %di, 1
    br label %cont
  esc:
    %si1 = add i64 %si, 1
    %sp1 = getelementptr i8, ptr %src, i64 %si1
    %c1 = load i8, ptr %sp1, align 1
    %is_bs2 = icmp eq i8 %c1, 92
    br i1 %is_bs2, label %esc_bs, label %esc_hex
  esc_bs:
    %dp1 = getelementptr i8, ptr %dst, i64 %di
    store i8 92, ptr %dp1, align 1
    %si_b = add i64 %si, 2
    %di_b = add i64 %di, 1
    br label %cont
  esc_hex:
    %si2 = add i64 %si, 2
    %sp2 = getelementptr i8, ptr %src, i64 %si2
    %c2 = load i8, ptr %sp2, align 1
    %z1 = zext i8 %c1 to i64
    %z2 = zext i8 %c2 to i64
    %d1a = sub i64 %z1, 48
    %is_af1 = icmp sge i64 %z1, 97
    %d1b = sub i64 %z1, 87
    %is_AF1 = icmp sge i64 %z1, 65
    %d1c = sub i64 %z1, 55
    %h1_u = select i1 %is_AF1, i64 %d1c, i64 %d1a
    %h1 = select i1 %is_af1, i64 %d1b, i64 %h1_u
    %d2a = sub i64 %z2, 48
    %is_af2 = icmp sge i64 %z2, 97
    %d2b = sub i64 %z2, 87
    %is_AF2 = icmp sge i64 %z2, 65
    %d2c = sub i64 %z2, 55
    %h2_u = select i1 %is_AF2, i64 %d2c, i64 %d2a
    %h2 = select i1 %is_af2, i64 %d2b, i64 %h2_u
    %sh = shl i64 %h1, 4
    %bv64 = or i64 %sh, %h2
    %bv8 = trunc i64 %bv64 to i8
    %dp2 = getelementptr i8, ptr %dst, i64 %di
    store i8 %bv8, ptr %dp2, align 1
    %si_h = add i64 %si, 3
    %di_h = add i64 %di, 1
    br label %cont
  cont:
    %nsi = phi i64 [ %si_p, %plain ], [ %si_b, %esc_bs ], [ %si_h, %esc_hex ]
    %ndi = phi i64 [ %di_p, %plain ], [ %di_b, %esc_bs ], [ %di_h, %esc_hex ]
    br label %loop
  done:
    ret i64 %di
  IR

# Parse a full-width 64-bit integer (`u0x...`, `0x...`, `-123`, `456`, `true`/`false`/`null`/`zeroinitializer`)
# directly at byte level without 48-bit Fixnum overflow!
fn ll_parse_i64_raw(src_ptr, pos, len) (i64 i64 i64) i64
  ll <<~IR
    %src = inttoptr i64 %src_ptr to ptr
    %end = add i64 %pos, %len
    %empty = icmp sle i64 %len, 0
    br i1 %empty, label %ret_zero, label %chk0
  chk0:
    %p0 = getelementptr i8, ptr %src, i64 %pos
    %b0 = load i8, ptr %p0, align 1
    ; 't' (true) -> 1
    %is_t = icmp eq i8 %b0, 116
    br i1 %is_t, label %ret_one, label %chk_fzn
  chk_fzn:
    ; 'f' (false), 'n' (null), 'z' (zeroinitializer), 'u' followed by 'n' (undef) -> 0
    %is_f = icmp eq i8 %b0, 102
    %is_n = icmp eq i8 %b0, 110
    %is_z = icmp eq i8 %b0, 122
    %fn1 = or i1 %is_f, %is_n
    %fnz = or i1 %fn1, %is_z
    br i1 %fnz, label %ret_zero, label %chk_u0x
  chk_u0x:
    ; Check u0x / s0x prefix (len >= 3, b0=='u'||'s', b1=='0', b2=='x')
    %ge3 = icmp sge i64 %len, 3
    br i1 %ge3, label %chk_u0x_2, label %chk_0x
  chk_u0x_2:
    %is_u = icmp eq i8 %b0, 117
    %is_s = icmp eq i8 %b0, 115
    %us = or i1 %is_u, %is_s
    %pos1 = add i64 %pos, 1
    %p1 = getelementptr i8, ptr %src, i64 %pos1
    %b1 = load i8, ptr %p1, align 1
    %is_0 = icmp eq i8 %b1, 48
    %us0 = and i1 %us, %is_0
    br i1 %us0, label %hex_from_3, label %chk_0x
  hex_from_3:
    %hstart3 = add i64 %pos, 3
    br label %hex_loop
  chk_0x:
    %ge2 = icmp sge i64 %len, 2
    br i1 %ge2, label %chk_0x_2, label %chk_sign
  chk_0x_2:
    %z0 = icmp eq i8 %b0, 48
    %pos1b = add i64 %pos, 1
    %p1b = getelementptr i8, ptr %src, i64 %pos1b
    %b1b = load i8, ptr %p1b, align 1
    %x1 = icmp eq i8 %b1b, 120
    %zx = and i1 %z0, %x1
    br i1 %zx, label %hex_from_2, label %chk_sign
  hex_from_2:
    %hstart2 = add i64 %pos, 2
    br label %hex_loop
  hex_loop:
    %hi = phi i64 [ %hstart3, %hex_from_3 ], [ %hstart2, %hex_from_2 ], [ %nhi, %hex_step ]
    %hacc = phi i64 [ 0, %hex_from_3 ], [ 0, %hex_from_2 ], [ %nhacc, %hex_step ]
    %hmore = icmp slt i64 %hi, %end
    br i1 %hmore, label %hex_body, label %hex_done
  hex_body:
    %hp = getelementptr i8, ptr %src, i64 %hi
    %hb = load i8, ptr %hp, align 1
    %hz = zext i8 %hb to i64
    %is_d = icmp sle i64 %hz, 57
    %dd = sub i64 %hz, 48
    %is_lo = icmp sge i64 %hz, 97
    %dlo = sub i64 %hz, 87
    %dup = sub i64 %hz, 55
    %d_af = select i1 %is_lo, i64 %dlo, i64 %dup
    %dig = select i1 %is_d, i64 %dd, i64 %d_af
    %valid = icmp sge i64 %hz, 48
    br i1 %valid, label %hex_step, label %hex_done
  hex_step:
    %sh4 = shl i64 %hacc, 4
    %nhacc = or i64 %sh4, %dig
    %nhi = add i64 %hi, 1
    br label %hex_loop
  hex_done:
    ret i64 %hacc
  chk_sign:
    %is_neg = icmp eq i8 %b0, 45
    %dstart = select i1 %is_neg, i64 1, i64 0
    %di0 = add i64 %pos, %dstart
    br label %dec_loop
  dec_loop:
    %di = phi i64 [ %di0, %chk_sign ], [ %ndi, %dec_step ]
    %dacc = phi i64 [ 0, %chk_sign ], [ %ndacc, %dec_step ]
    %dmore = icmp slt i64 %di, %end
    br i1 %dmore, label %dec_body, label %dec_done
  dec_body:
    %dp = getelementptr i8, ptr %src, i64 %di
    %db = load i8, ptr %dp, align 1
    %ge0 = icmp sge i8 %db, 48
    %le9 = icmp sle i8 %db, 57
    %is_dig = and i1 %ge0, %le9
    br i1 %is_dig, label %dec_step, label %dec_done
  dec_step:
    %dz = zext i8 %db to i64
    %dv = sub i64 %dz, 48
    %m10 = mul i64 %dacc, 10
    %ndacc = add i64 %m10, %dv
    %ndi = add i64 %di, 1
    br label %dec_loop
  dec_done:
    %neg_v = sub i64 0, %dacc
    %res = select i1 %is_neg, i64 %neg_v, i64 %dacc
    ret i64 %res
  ret_one:
    ret i64 1
  ret_zero:
    ret i64 0
  IR

# Scan all `i32 <signed_dec>` tokens in `[pos, end)` and append 4-byte LE words directly into `dst_buf`!
# Used for `@__w_fn_sym_compact` and `@__w_ic_site_sparse` (~25,000 rows in < 2 ms!).
fn ll_emit_i32_table_raw(dst_ptr, src_ptr, pos, limit) (i64 i64 i64 i64) i64
  ll <<~IR
    %dst = inttoptr i64 %dst_ptr to ptr
    %src = inttoptr i64 %src_ptr to ptr
    %lim4 = sub i64 %limit, 4
    br label %scan
  scan:
    %i = phi i64 [ %pos, %0 ], [ %ni_skip, %skip ], [ %di_end, %emit_word ]
    %out_n = phi i64 [ 0, %0 ], [ %out_n, %skip ], [ %nout_n, %emit_word ]
    %more = icmp slt i64 %i, %lim4
    br i1 %more, label %chk_i, label %done
  chk_i:
    %p0 = getelementptr i8, ptr %src, i64 %i
    %b0 = load i8, ptr %p0, align 1
    %is_i = icmp eq i8 %b0, 105
    br i1 %is_i, label %chk_32, label %skip
  chk_32:
    %i1 = add i64 %i, 1
    %p1 = getelementptr i8, ptr %src, i64 %i1
    %b1 = load i8, ptr %p1, align 1
    %is_3 = icmp eq i8 %b1, 51
    %i2 = add i64 %i, 2
    %p2 = getelementptr i8, ptr %src, i64 %i2
    %b2 = load i8, ptr %p2, align 1
    %is_2 = icmp eq i8 %b2, 50
    %i3 = add i64 %i, 3
    %p3 = getelementptr i8, ptr %src, i64 %i3
    %b3 = load i8, ptr %p3, align 1
    %is_sp = icmp eq i8 %b3, 32
    %m12 = and i1 %is_3, %is_2
    %m123 = and i1 %m12, %is_sp
    br i1 %m123, label %parse_num, label %skip
  parse_num:
    %ns0 = add i64 %i, 4
    %pn0 = getelementptr i8, ptr %src, i64 %ns0
    %bn0 = load i8, ptr %pn0, align 1
    %neg = icmp eq i8 %bn0, 45
    %off_s = select i1 %neg, i64 5, i64 4
    %ns1 = add i64 %i, %off_s
    %pn1 = getelementptr i8, ptr %src, i64 %ns1
    %bn1 = load i8, ptr %pn1, align 1
    %ge0_first = icmp sge i8 %bn1, 48
    %le9_first = icmp sle i8 %bn1, 57
    %ok_first = and i1 %ge0_first, %le9_first
    br i1 %ok_first, label %dloop, label %skip
  dloop:
    %di = phi i64 [ %ns1, %parse_num ], [ %ndi, %dstep ]
    %acc = phi i64 [ 0, %parse_num ], [ %nacc, %dstep ]
    %dmore = icmp slt i64 %di, %limit
    br i1 %dmore, label %dbody, label %emit_word
  dbody:
    %pd = getelementptr i8, ptr %src, i64 %di
    %bd = load i8, ptr %pd, align 1
    %g0 = icmp sge i8 %bd, 48
    %l9 = icmp sle i8 %bd, 57
    %dig_ok = and i1 %g0, %l9
    br i1 %dig_ok, label %dstep, label %emit_word
  dstep:
    %dz = zext i8 %bd to i64
    %dv = sub i64 %dz, 48
    %m10 = mul i64 %acc, 10
    %nacc = add i64 %m10, %dv
    %ndi = add i64 %di, 1
    br label %dloop
  emit_word:
    %di_end = phi i64 [ %di, %dloop ], [ %di, %dbody ]
    %neg_acc = sub i64 0, %acc
    %fval = select i1 %neg, i64 %neg_acc, i64 %acc
    %val32 = trunc i64 %fval to i32
    %byte_off = shl i64 %out_n, 2
    %out_p = getelementptr i8, ptr %dst, i64 %byte_off
    store i32 %val32, ptr %out_p, align 1
    %nout_n = add i64 %out_n, 1
    br label %scan
  skip:
    %ni_skip = add i64 %i, 1
    br label %scan
  done:
    ret i64 %out_n
  IR

LL_SHORT_STR_BUF = u8[64]

-> ll_parse_i64(s)
  t = s.strip()
  n = cinder_blen(t)
  return 0 if n == 0
  if n > 16
    p = cinder_heap_str_ptr(wvalue_bits(t) ## i64)
    return ll_parse_i64_raw(p, 0, n)
  i = 0
  while i < n
    LL_SHORT_STR_BUF[i] = (t.byte_at(i) & 0xFF) ## u8
    i += 1
  bp = cinder_raw_u8_ptr(wvalue_bits(LL_SHORT_STR_BUF) ## i64)
  ll_parse_i64_raw(bp, 0, n)

-> ll_parse_i128(s)
  t = s.strip()
  n = cinder_blen(t)
  return 0 if n == 0
  return 0 if t == "null" || t == "false" || t == "undef" || t == "poison" || t == "zeroinitializer"
  return 1 if t == "true"
  neg = false
  off = 0
  c0 = t.byte_at(0)
  if c0 == 45
    neg = true; off = 1
  elsif c0 == 43
    off = 1
  if !neg && off == 0 && (t.starts_with?("u0x") || t.starts_with?("0x") || t.starts_with?("0X"))
    hx_off = t.starts_with?("u0x") ? 3 : 2
    acc = 0 ## int
    hi = hx_off
    while hi < n
      b = t.byte_at(hi)
      d = b >= 48 && b <= 57 ? (b - 48) : (b >= 97 && b <= 102 ? (b - 87) : (b >= 65 && b <= 70 ? (b - 55) : -1))
      break if d < 0
      acc = (acc << 4) | d
      hi += 1
    return acc
  if !neg && off == 0 && t.starts_with?("s0x")
    acc = 0 ## int
    hi = 3
    while hi < n
      b = t.byte_at(hi)
      d = b >= 48 && b <= 57 ? (b - 48) : (b >= 97 && b <= 102 ? (b - 87) : (b >= 65 && b <= 70 ? (b - 55) : -1))
      break if d < 0
      acc = (acc << 4) | d
      hi += 1
    two127 = (1 ## int) << 127
    two128 = (1 ## int) << 128
    return acc >= two127 ? (acc - two128) : acc
  return ll_parse_i64(t) if (n - off) <= 18
  acc = 0 ## int
  di = off
  while di < n
    b = t.byte_at(di)
    break if b < 48 || b > 57
    acc = acc * 10 + (b - 48)
    di += 1
  neg ? (0 - acc) : acc

-> ll_parse_f64_bits(s)
  t = s.strip()
  if t.starts_with?("0x") || t.starts_with?("u0x")
    return ll_parse_i64(t)
  fv = t.to_f()
  (wvalue_bits(fv) ## i64) - 281474976710656

fn ll_load_u8_raw(base_ptr, off) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    %base = inttoptr i64 %base_ptr to ptr
    %p = getelementptr i8, ptr %base, i64 %off
    %b = load i8, ptr %p, align 1
    %z = zext i8 %b to i64
    ret i64 %z
  IR

fn ll_index_outside_quotes_raw(base_ptr, start_pos, n, target_byte) (i64 i64 i64 i64) i64
  ll <<~IR
    %base = inttoptr i64 %base_ptr to ptr
    %tb8 = trunc i64 %target_byte to i8
    br label %loop
  loop:
    %i = phi i64 [ 0, %0 ], [ %ni, %next ]
    %inq = phi i1 [ false, %0 ], [ %ninq, %next ]
    %more = icmp slt i64 %i, %n
    br i1 %more, label %body, label %not_found
  body:
    %p = getelementptr i8, ptr %base, i64 %i
    %b = load i8, ptr %p, align 1
    %is_q = icmp eq i8 %b, 34
    br i1 %is_q, label %toggle_q, label %chk_match
  toggle_q:
    %tq = xor i1 %inq, true
    br label %next
  chk_match:
    %out_q = xor i1 %inq, true
    %ge_s = icmp sge i64 %i, %start_pos
    %eq_t = icmp eq i8 %b, %tb8
    %ok1 = and i1 %out_q, %ge_s
    %ok2 = and i1 %ok1, %eq_t
    br i1 %ok2, label %found, label %next_keep
  next_keep:
    br label %next
  next:
    %ninq = phi i1 [ %tq, %toggle_q ], [ %inq, %next_keep ]
    %ni = add i64 %i, 1
    br label %loop
  found:
    ret i64 %i
  not_found:
    ret i64 -1
  IR

# Scan `s` from byte `start_pos` for `target_byte` outside `"..."` quotes (returns byte index or -1).
# Note: in LLVM IR, literal quotes inside strings/identifiers are always hex-escaped `\22` (never `\"`).
-> ll_index_outside_quotes(s, target_byte, start_pos = 0)
  n = cinder_blen(s)
  return -1 if start_pos >= n
  q_first = s.index("\"")
  if target_byte == 34 && start_pos == 0
    return q_first != nil ? q_first : -1
  if q_first == nil
    # A plain byte search, as `s.index(target_byte.chr(), start_pos)` was (String#index counts bytes and
    # takes a negative start from the end); that two-argument call went through generic method dispatch.
    off = start_pos
    off += n if off < 0
    return -1 if off < 0
    if n > 16
      res = ll_index_outside_quotes_raw(cinder_heap_str_ptr(wvalue_bits(s) ## i64) + off, 0, n - off, target_byte)
      return res >= 0 ? (off + res) : -1
    while off < n
      return off if s.byte_at(off) == target_byte
      off += 1
    return -1
  if n > 16
    sp = cinder_heap_str_ptr(wvalue_bits(s) ## i64)
    if q_first >= start_pos
      # Zero quotes in `[0, start_pos)`! Safe to start raw scan directly at `start_pos`!
      res = ll_index_outside_quotes_raw(sp + start_pos, 0, n - start_pos, target_byte)
      return res >= 0 ? (start_pos + res) : -1
    return ll_index_outside_quotes_raw(sp, start_pos, n, target_byte)
  in_q = false
  i = 0
  while i < n
    b = s.byte_at(i)
    if b == 34
      in_q = !in_q
    elsif !in_q && i >= start_pos && b == target_byte
      return i
    i += 1
  -1

# Strip trailing `, align N` in O(1) time by scanning backward over trailing digits!
-> ll_strip_trailing_align(spec)
  n = cinder_blen(spec)
  return spec if n < 10
  i = n - 1
  while i >= 0 && spec.byte_at(i) == 32
    i -= 1
  d_end = i
  while i >= 0 && spec.byte_at(i) >= 48 && spec.byte_at(i) <= 57
    i -= 1
  return spec if i == d_end || i < 7
  if spec.slice(i - 7, 8) == ", align "
    return spec.slice(0, i - 7).strip()
  spec

# Emit `[N x i64] [i64 <v0>, i64 <v1>, ...]` directly from raw `src_ptr` bytes in `[pos, limit)` with zero heap string allocations!
-> ll_emit_i64_elems_raw(arr_buf, src_ptr, pos, limit)
  i = pos
  while i + 4 <= limit
    b = ll_load_u8_raw(src_ptr, i)
    break if b == 93
    if b == 105 && ll_load_u8_raw(src_ptr, i + 1) == 54 && ll_load_u8_raw(src_ptr, i + 2) == 52 && ll_load_u8_raw(src_ptr, i + 3) == 32
      ts = i + 4
      while ts < limit && ll_load_u8_raw(src_ptr, ts) == 32
        ts += 1
      te = ts
      while te < limit
        tb = ll_load_u8_raw(src_ptr, te)
        break if tb == 44 || tb == 93 || tb == 32 || tb == 10 || tb == 13
        te += 1
      arr_buf.put_u64_le(ll_parse_i64_raw(src_ptr, ts, te - ts))
      i = te
    else
      i += 1
  nil

# Strip trailing `; comment` and trailing `, !metadata` attachments (`!range`, `!tbaa`, `!llvm.loop`, `!prof`, etc.)
# outside `"..."` quotes in a single pass!
-> ll_strip_line_tail(s)
  return s if s.index(";") == nil && s.index("!") == nil
  n = cinder_blen(s)
  in_q = false
  i = 0
  while i < n
    b = s.byte_at(i)
    if b == 34
      in_q = !in_q
    elsif !in_q
      if b == 59
        return s.slice(0, i).strip()
      if b == 44 && i + 2 < n && s.byte_at(i + 1) == 32 && s.byte_at(i + 2) == 33
        return s.slice(0, i).strip()
    i += 1
  s

# Find matching `)` for `(` at `lp_pos`, ignoring parentheses inside `"..."` quotes.
-> ll_matching_rparen(s, lp_pos)
  n = cinder_blen(s)
  if s.index("\"", lp_pos) == nil && s.index("(", lp_pos + 1) == nil
    rp = s.index(")", lp_pos + 1)
    return rp != nil ? rp : (n - 1)
  in_q = false
  depth = 0
  i = lp_pos
  while i < n
    b = s.byte_at(i)
    if b == 34
      in_q = !in_q
    elsif !in_q
      if b == 40
        depth += 1
      elsif b == 41
        depth -= 1
        return i if depth == 0
    i += 1
  n - 1

# Unquote `@"w:foo"` -> `w:foo`, or strip leading `@` / `%`
-> ll_clean_sym(tok)
  t = tok.strip()
  t = t.slice(1, cinder_blen(t) - 1) if t.starts_with?("@") || t.starts_with?("%")
  if t.starts_with?("\"") && t.ends_with?("\"") && cinder_blen(t) >= 2
    inner = t.slice(1, cinder_blen(t) - 2)
    if inner.index("\\") != nil
      in_arr = cinder_str_to_cstr_u8(inner)
      in_len = cinder_blen(inner)
      buf = ByteBuf.new(in_len + 4)
      buf.reserve(in_len + 4)
      sp = cinder_raw_u8_ptr(wvalue_bits(in_arr) ## i64)
      n = ll_decode_cbytes(buf.raw_ptr(), sp, 0, in_len)
      sb = StringBuffer(n)
      k = 0
      while k < n
        sb << (buf.data[k] ## i64).chr()
        k += 1
      return sb.to_s()
    return inner
  t

# ---- LLVM Type Size & GEP Byte-Offset Calculator ----

-> ll_split_top_commas(s)
  n = cinder_blen(s)
  return [] if n == 0
  if s.index("\"") == nil && s.index("\[") == nil && s.index("{") == nil && s.index("(") == nil && s.index("<") == nil
    raw_parts = s.split(",")
    out_fast = []
    ri = 0
    while ri < raw_parts.size()
      st = raw_parts[ri].strip()
      out_fast.push(st) if st != ""
      ri += 1
    return out_fast
  out = []
  d_br = 0; d_cu = 0; d_pa = 0; d_an = 0; in_q = false
  start = 0
  i = 0
  n = cinder_blen(s)
  while i < n
    b = s.byte_at(i)
    if b == 34
      in_q = !in_q
    elsif !in_q
      if b == 91
        d_br += 1
      elsif b == 93
        d_br -= 1
      elsif b == 123
        d_cu += 1
      elsif b == 125
        d_cu -= 1
      elsif b == 40
        d_pa += 1
      elsif b == 41
        d_pa -= 1
      elsif b == 60
        d_an += 1
      elsif b == 62
        d_an -= 1
      elsif b == 44 && d_br == 0 && d_cu == 0 && d_pa == 0 && d_an == 0
        out.push(s.slice(start, i - start).strip())
        start = i + 1
    i += 1
  tail = s.slice(start, n - start).strip()
  out.push(tail) if tail != ""
  out

# The width of an integer type narrower than a byte (`bitcast <4 x i1> %m to i4`), which has the type tag of i8,
# or 0 for any other type. Its values are kept zero-extended.
-> ll_narrow_bits(ty_s)
  return 4 if ty_s == "i4"
  ty_s == "i2" ? 2 : 0

# Returns [byte_size, byte_align] for any LLVM type in Tungsten's IR
-> ll_type_size_align(ty_str)
  t = ty_str.strip()
  return [1, 1]   if t == "i8" || t == "i4" || t == "i2" || t == "i1"
  return [2, 2]   if t == "i16" || t == "half"
  return [4, 4]   if t == "i32" || t == "float"
  return [8, 8]   if t == "i64" || t == "ptr" || t == "double"
  return [16, 16] if t == "i128" || t == "<2 x i64>"
  if t.starts_with?("<") && t.ends_with?(">")
    inner = t.slice(1, t.size() - 2).strip()
    xi = inner.index(" x ")
    if xi != nil
      cnt = inner.slice(0, xi).strip().to_i()
      ety = inner.slice(xi + 3, inner.size() - xi - 3).strip()
      # A vector is as aligned as its size rounded up to a power of two, and takes that much room:
      # `<3 x i32>` 16 bytes, `<8 x i1>` one.
      sub = ety == "i1" ? 1 : ll_narrow_bits(ety)
      sz = sub > 0 ? (cnt * sub + 7) / 8 : cnt * ll_type_size_align(ety)[0]
      al = 1
      while al < sz
        al *= 2
      return [al, al]
  if t.starts_with?("\[") && t.ends_with?("]")
    inner = t.slice(1, t.size() - 2).strip()
    xi = inner.index(" x ")
    cnt = inner.slice(0, xi).strip().to_i()
    ety = inner.slice(xi + 3, inner.size() - xi - 3).strip()
    sa = ll_type_size_align(ety)
    return [cnt * sa[0], sa[1]]
  if t.starts_with?("{") && t.ends_with?("}")
    inner = t.slice(1, t.size() - 2).strip()
    return [0, 1] if inner == ""
    fields = ll_split_top_commas(inner)
    off = 0
    max_al = 1
    fi = 0
    while fi < fields.size()
      sa = ll_type_size_align(fields[fi])
      al = sa[1]
      max_al = al if al > max_al
      rem = off & (al - 1)
      off += (al - rem) if rem != 0
      off += sa[0]
      fi += 1
    rem = off & (max_al - 1)
    off += (max_al - rem) if rem != 0
    return [off, max_al]
  [8, 8]

# Compute struct field `[field_byte_offset, field_type_str]` for `{ T0, T1, ... }` at field `idx`
-> ll_struct_field_offset(ty_str, idx)
  inner = ty_str.strip()
  inner = inner.slice(1, inner.size() - 2).strip()
  fields = ll_split_top_commas(inner)
  off = 0
  fi = 0
  while fi <= idx && fi < fields.size()
    ft = fields[fi]
    sa = ll_type_size_align(ft)
    al = sa[1]
    rem = off & (al - 1)
    off += (al - rem) if rem != 0
    return [off, ft] if fi == idx
    off += sa[0]
    fi += 1
  [off, "i8"]

# Type tag integer for fast instruction dispatch
LLTY_VOID = 0
LLTY_I1   = 1
LLTY_I8   = 8
LLTY_I16  = 16
LLTY_I32  = 32
LLTY_I64  = 64
LLTY_PTR  = 65
LLTY_I128 = 128
LLTY_V2I64 = 129
LLTY_F16  = -16
LLTY_F32  = -32
LLTY_F64  = -64
LLTY_OV64 = 66   # `{ i64, i1 }` overflow pair
LLTY_HFA2D = 67  # `{ double, double }` 2-double HFA return (d0, d1 on ARM64; xmm0, xmm1 on x64)
LLTY_HFA4D = 68  # `{ double, double, double, double }` 4-double HFA return (d0..d3 on ARM64)
LLTY_SRET  = 69  # `ptr sret(...)` indirect return pointer (x8 on ARM64; rdi on x64)

# A slot number from here on names a register: the backend has already given the value a home.
LL_REG_SLOT = 1 << 40

-> ll_type_tag(ty_str)
  t = ty_str.strip()
  return LLTY_I64   if t == "i64"
  return LLTY_PTR   if t == "ptr"
  return LLTY_I1    if t == "i1"
  return LLTY_I32   if t == "i32"
  return LLTY_I8    if t == "i8" || t == "i4" || t == "i2"
  return LLTY_I16   if t == "i16"
  return LLTY_VOID  if t == "void"
  return LLTY_F64   if t == "double"
  return LLTY_F32   if t == "float"
  return LLTY_F16   if t == "half"
  return LLTY_I128  if t == "i128"
  return LLTY_V2I64 if t == "<2 x i64>"
  # Everything else built from a vector has no tag. The default below would make it a 64-bit integer.
  raise "Cinder: unsupported vector type " + t if t.index("<") != nil && !t.starts_with?("%")
  return LLTY_OV64  if t.starts_with?("{") && t.index("i1") != nil
  if t.starts_with?("{") && t.index("double") != nil
    if t == "{ double, double }"
      return LLTY_HFA2D
    if t == "{ double, double, double, double }"
      return LLTY_HFA4D
  LLTY_I64

# Operand kinds
LLOP_NONE = 0
LLOP_VAL  = 1
LLOP_IMM  = 2
LLOP_SYM  = 3

# Symbol classification in module
LLSYM_EXT_FN   = 0
LLSYM_DEF_FN   = 1
LLSYM_DEF_DATA = 2
LLSYM_EXT_DATA = 3
LLSYM_TLS      = 4

# The fixed TBAA nodes from emitter/analysis.w describe disjoint header
# and element storage. A numeric metadata ID alone has no such meaning.
LL_WARRAY_TBAA = "\n!31414 = !{!\"tungsten_tbaa_root\"}\n" +
                 "!31415 = !{!\"warray_data\", !31414}\n" +
                 "!31418 = !{!\"warray_header\", !31414}\n" +
                 "!31416 = !{!31418, !31418, i64 0}\n" +
                 "!31417 = !{!31415, !31415, i64 0}\n"

# The source position of a call, from the metadata the emitter attaches to it (`!w.at !{i32 LINE, i32 COLUMN}`):
# `[function, line << 12 | column]`, or nil without it. The function is the one whose source holds the call, so a
# copy inlined elsewhere still names the right file. See `ll_sites.w`.
-> ll_call_site(fn_name, tail)
  k = tail.index("!w.at !{i32 ")
  return nil if k == nil
  c = tail.index(", i32 ", k)
  return nil if c == nil
  e = tail.index(", !\"", c)
  if e != nil
    q = tail.index("\"}", e + 4)
    return nil if q == nil
    fn_name = "=" + tail.slice(e + 4, q - e - 4).replace("\\22", "\"").replace("\\5C", "\\")
  else
    e = tail.index("}", c)
    return nil if e == nil
  line = tail.slice(k + 12, c - k - 12).to_i()
  col = tail.slice(c + 6, e - c - 6).to_i()
  col = 4095 if col > 4095
  [fn_name, (line << 12) | col]

# Accept the emitter's first metadata attachment only. The caller passes
# the end of the parsed instruction, outside quotes and before comments.
-> ll_array_tbaa(src, pos, limit)
  return nil if pos + 14 > limit || (pos + 14 < limit && src.byte_at(pos + 14) != 44)
  tag = src.slice(pos, 14)
  return :array_header if tag == ", !tbaa !31416"
  return :array_data if tag == ", !tbaa !31417"
  nil

+ LLModuleInfo
  rw :sym_list, :sym_to_id, :sym_kind, :aliases, :used_syms, :mod_asm_lines, :fn_spans
  rw :attr_groups, :fn_span_by_sym_id, :slab_ro_off, :slab_len, :slab_buf, :named_types, :vararg_fixed
  rw :parsed_stash, :callee_stash, :array_tbaa, :local_storage_bytes, :native_calls
  rw :whole_vectors   # the target can keep 128-bit vectors in registers (see `ll_vec128.w`)

  -> new
    @native_calls = nil
    @whole_vectors = false
    @sym_list = []
    @sym_to_id = {}
    @sym_kind = []
    @aliases = []        # [[alias_name, target_name], ...]
    @used_syms = []
    @mod_asm_lines = []
    @fn_spans = []       # [[hdr_line_str, body_start_byte, body_end_byte], ...]
    @attr_groups = {}    # "#0" => :always | :never
    @fn_span_by_sym_id = {}
    @local_storage_bytes = {}
    @slab_ro_off = -1
    @slab_len = 0
    @named_types = {}
    @vararg_fixed = {}   # ext_fn_name => number of fixed args before `...`
    # body_start_byte => the parse of that function kept for its own compile (see `ll_parse_callee`), or
    # `:compiled` once `ll_parse_function` has handed the function to a backend.
    @parsed_stash = {}
    # body_start_byte => a copy of the parse of a function that was compiled before the inliner asked for it
    # (`LLInlineContext#keep_parse_for_callee`), until `ll_parse_callee` takes it.
    @callee_stash = {}

  -> resolve_ty(ty_str)
    t = ty_str.strip()
    nt = @named_types[t]
    nt != nil ? nt : t

  -> intern_sym(name, kind = -1)
    id = @sym_to_id[name]
    if id == nil
      id = @sym_list.size()
      @sym_list.push(name)
      @sym_kind.push(kind >= 0 ? kind : LLSYM_EXT_FN)
      @sym_to_id[name] = id
    elsif kind >= 0
      @sym_kind[id] = kind
    id

+ LLInst
  rw :op, :dst, :ty, :ty2, :pred, :ordering
  rw :k0, :v0, :k1, :v1, :k2, :v2
  rw :at      # nil, or for a `:call` its source position (see `ll_sites.w`)
  rw :extra   # nil, or call args [[ty_tag, op_kind, op_val], ...], or GEP steps, or switch cases, or phi pairs, or inline_asm

  -> new(@op, @dst = -1, @ty = 64)
    @ty2 = 64
    @pred = nil
    @ordering = nil
    @k0 = 0; @v0 = 0
    @k1 = 0; @v1 = 0
    @k2 = 0; @v2 = 0
    @at = nil
    @extra = nil

  # A volatile or atomic load/store must survive forwarding and promotion.
  -> guarded_access?
    @ordering != nil || @pred == "volatile"

  # Set the fixed fields in one dispatch on the copy. The mutable
  # operand lists below must remain independent of the original.
  -> init_operands(ty2, pred, ordering, k0, v0, k1, v1, k2, v2)
    @ty2 = ty2
    @pred = pred
    @ordering = ordering
    @k0 = k0; @v0 = v0
    @k1 = k1; @v1 = v1
    @k2 = k2; @v2 = v2
    self

  -> clone
    cp = LLInst.new(@op, @dst, @ty)
    cp.init_operands(@ty2, @pred, @ordering, @k0, @v0, @k1, @v1, @k2, @v2)
    cp.at = @at if @at != nil
    if @extra != nil
      if @op == :call_asm
        na = []
        i = 0
        while i < @extra[1].size()
          e = @extra[1][i]
          na.push([e[0], e[1], e[2]])
          i += 1
        cp.extra = [@extra[0], na]
      elsif @op == :switch
        na = []
        i = 0
        while i < @extra.size()
          e = @extra[i]
          na.push([e[0], e[1]])
          i += 1
        cp.extra = na
      else
        # `:call`, `:intrinsic`, `:gep`, `:phi` all store 3-element arrays `[a, b, c]`
        na = []
        i = 0
        while i < @extra.size()
          e = @extra[i]
          na.push([e[0], e[1], e[2]])
          i += 1
        cp.extra = na
    cp

+ LLInst
  # The values this instruction (not a PHI) uses, in operand order, written to `buf` from index 0 (`buf` grows
  # as needed). Returns how many, or `-1 - count` when one of the operands is the symbol `sym_id`.
  -> collect_val_uses(buf, sym_id)
    n = 0
    hit = false
    if @k0 == LLOP_VAL
      buf[0] = @v0
      n = 1
    elsif @k0 == LLOP_SYM && @v0 == sym_id
      hit = true
    if @k1 == LLOP_VAL
      buf[n] = @v1
      n += 1
    elsif @k1 == LLOP_SYM && @v1 == sym_id
      hit = true
    if @k2 == LLOP_VAL
      buf[n] = @v2
      n += 1
    elsif @k2 == LLOP_SYM && @v2 == sym_id
      hit = true
    ex = @extra
    if ex != nil
      op = @op
      if op == :call || op == :intrinsic || op == :call_asm || op == :gep
        ko = op == :gep ? 0 : 1
        ops = op == :call_asm ? ex[1] : ex
        cnt = ops.size()
        ai = 0
        while ai < cnt
          ca = ops[ai]
          if ca[ko] == LLOP_VAL
            if n < buf.size()
              buf[n] = ca[ko + 1]
            else
              buf.push(ca[ko + 1])
            n += 1
          elsif ca[ko] == LLOP_SYM && ca[ko + 1] == sym_id
            hit = true
          ai += 1
    hit ? (-1 - n) : n

  # Successor `i` of the block this terminator ends, or -1 past the last one (always -1 for a non-terminator).
  -> succ_at(i)
    op = @op
    if op == :br
      return i == 0 ? @v0 : -1
    if op == :cond_br
      return @v1 if i == 0
      return i == 1 ? @v2 : -1
    if op == :switch
      return @v1 if i == 0
      return i <= @extra.size() ? @extra[i - 1][1] : -1
    -1

  # An instruction of `ll_vec128.w`, which works in vector registers only.
  -> whole_vector?
    op = @op
    return true if op == :vec
    @ty == LLTY_V2I64 && @ty2 == LLTY_V2I64 && (op == :load || op == :store || op == :copy || op == :phi)

  # Does this instruction clobber the caller-saved scratch registers a call-free temporary may live in?
  -> clobbers_scratch_regs?
    op = @op
    # AArch64 lowers scalar bit counts directly, without any helper call.
    if op == :intrinsic
      return !(@pred == "cttz.i64" || @pred == "ctlz.i64" || @pred == "cttz.i32" || @pred == "ctlz.i32" || @pred == "cttz.i8")
    return true if op == :call || op == :call_asm || op == :frem || op == :atomicrmw || op == :cmpxchg || op == :fence
    return false if whole_vector?()
    ty = @ty
    ty == LLTY_I128 || ty == LLTY_V2I64 || ty == LLTY_OV64 || ty == LLTY_HFA2D || ty == LLTY_HFA4D

  # These intrinsics lower to scalar instructions on ARM64. Their
  # arguments and results can stay in the caller-saved FP pool.
  -> clobbers_fp_scratch?
    return clobbers_scratch_regs?() if @op != :intrinsic
    p = @pred
    !(p == "fmuladd.f64" || p == "fmuladd.f32" || p == "fma.f64" || p == "fma.f32" || p == "sqrt.f64" || p == "sqrt.f32" || p == "fabs.f64" || p == "fabs.f32")

  # As the last use of a temporary: does this instruction clobber those registers before it reads its operands?
  -> clobbers_operand_regs?
    return true if @ty == LLTY_I128 || @op == :call_asm
    return false if @op != :call || @k0 == LLOP_SYM
    # Staging a fixed list of scalar register arguments only writes
    # x0..x7. Symbol operands can invoke a TLS resolver, and aggregate
    # returns, stack arguments and varargs use a different ABI sequence.
    return true if @k0 != LLOP_VAL || @ty2 >= 0 || @extra == nil || @extra.size() > 8
    @extra.each ->(arg)
      return true if arg[0] != LLTY_I64 && arg[0] != LLTY_PTR && arg[0] != LLTY_I32
      return true if arg[1] != LLOP_VAL && arg[1] != LLOP_IMM
    false

+ LLBlock
  rw :id, :name, :phis, :insts

  -> new(@id, @name)
    @phis = []    # Array of LLInst (:phi)
    @insts = []   # Array of LLInst

  -> has_call?
    i = 0
    while i < @insts.size()
      op = @insts[i].op
      return true if op == :call || op == :frem
      i += 1
    false

  # A copy of this block with every PHI and instruction copied (`LLInst#clone`).
  -> clone_deep
    cp = LLBlock.new(@id, @name)
    n = @phis.size()
    if n > 0
      np = Array.new(n, nil)
      i = 0
      while i < n
        np[i] = @phis[i].clone()
        i += 1
      cp.phis = np
    n = @insts.size()
    if n > 0
      ni = Array.new(n, nil)
      i = 0
      while i < n
        ni[i] = @insts[i].clone()
        i += 1
      cp.insts = ni
    cp

+ LLFunc
  rw :name, :is_internal, :is_preserve_most, :ret_ty, :inline_hint
  rw :param_tys, :n_params
  rw :val_map, :val_tys, :n_vals, :val_uses
  rw :blocks, :blk_map, :loop_headers, :has_loop_call
  rw :uses_ic, :ic_sym_id, :has_returns_twice
  rw :val_slot, :slot_is_fp, :slot_uses, :fast_slots, :fast_fp_slots, :n_scalar_slots, :block_weights
  rw :alloca_bytes, :frame_slots_bytes, :phi_stage_off, :vec_lanes, :vec_forward, :vec128
  rw :inline_inst_count, :inline_base_cost, :has_ret_memo   # inliner memos for a cached (never mutated) callee body
  rw :pristine   # true from `ll_parse_function` until the optimizer starts on the function

  -> new(@name, @is_internal, @is_preserve_most, @ret_ty, @param_tys)
    @inline_hint = :default
    @n_params = @param_tys.size()
    @val_map = {}
    @val_tys = []
    @n_vals = 0
    @val_uses = nil
    @blocks = []
    @blk_map = {}
    @uses_ic = false
    @ic_sym_id = -1
    @has_returns_twice = false
    @val_slot = nil
    @slot_is_fp = nil
    @slot_uses = nil
    @block_weights = nil
    @loop_headers = nil
    @has_loop_call = false
    @fast_slots = nil
    @fast_fp_slots = nil
    @n_scalar_slots = 0
    @alloca_bytes = 0
    @frame_slots_bytes = 0
    @phi_stage_off = 0
    @vec_lanes = nil
    @vec_forward = nil
    @vec128 = nil
    @inline_inst_count = nil
    @inline_base_cost = nil
    @has_ret_memo = nil
    @pristine = false

  -> alloc_anon_val(ty = 64)
    id = @n_vals
    @n_vals += 1
    @val_tys.push(ty)
    id

  # Take `size` bytes of the local area and return their offset. The area starts at a multiple of 16
  # from sp, so an offset is as aligned as its address, up to 16.
  -> reserve_alloca(size, align)
    raise "Cinder: unsupported alloca alignment " + align.to_s() + " in " + @name if align > 16
    al = align < 8 ? 8 : align
    off = ((@alloca_bytes + al - 1) / al) * al
    @alloca_bytes = off + size
    off

  # Block names and `@blk_map` are read only while the function is parsed (`get_block`); a block the
  # optimizer adds needs neither a unique name nor a map entry.
  -> alloc_anon_block
    id = @blocks.size()
    @blocks.push(LLBlock.new(id, "__inl"))
    id

  # A deep copy of a function as the parser left it (no pass has run, no slots assigned): what a second
  # parse of the same text would build, minus the name maps only the parser reads.
  -> clone_parsed
    cp = LLFunc.new(@name, @is_internal, @is_preserve_most, @ret_ty, @param_tys)
    cp.inline_hint = @inline_hint
    cp.val_tys = @val_tys.dup()
    cp.n_vals = @n_vals
    cp.uses_ic = @uses_ic
    cp.ic_sym_id = @ic_sym_id
    cp.has_returns_twice = @has_returns_twice
    cp.alloca_bytes = @alloca_bytes
    nb = @blocks.size()
    blks = Array.new(nb, nil)
    bi = 0
    while bi < nb
      blks[bi] = @blocks[bi].clone_deep()
      bi += 1
    cp.blocks = blks
    cp

  -> get_val(nm, ty = 64)
    id = @val_map[nm]
    if id == nil
      id = @n_vals
      @n_vals += 1
      @val_tys.push(ty)
      @val_map[nm] = id
    elsif ty != 64 && @val_tys[id] == 64
      @val_tys[id] = ty
    id

  -> get_block(nm)
    id = @blk_map[nm]
    if id == nil
      id = @blocks.size()
      @blocks.push(LLBlock.new(id, nm))
      @blk_map[nm] = id
    id

# `@sym` operand `t` (stripped) -> [LLOP_SYM, id]
-> ll_parse_sym_operand(fn_ir, mod_info, t)
  sn = ll_clean_sym(t)
  sid = mod_info.intern_sym(sn)
  if (sn == ".ic" || sn.starts_with?(".ic.m")) && !fn_ir.uses_ic
    fn_ir.uses_ic = true
    fn_ir.ic_sym_id = sid
  [LLOP_SYM, sid]

# Parse a single value token (`%x`, `@sym`, `42`, `u0x...`, `0.001`, `true`, `null`) -> [LLOP_*, val]
-> ll_parse_operand(fn_ir, mod_info, tok, ty_tag)
  t = tok.strip()
  # `%` and `@` operands first: none of the forms tested before them below starts with either byte.
  b0 = cinder_blen(t) > 0 ? t.byte_at(0) : 0
  return [LLOP_VAL, fn_ir.get_val(ll_clean_sym(t), ty_tag)] if b0 == 37
  return ll_parse_sym_operand(fn_ir, mod_info, t) if b0 == 64
  return [LLOP_IMM, 0] if t == "undef" || t == "poison" || t == "zeroinitializer"
  if t.starts_with?("ptrtoint") || t.starts_with?("bitcast") || t.starts_with?("inttoptr")
    lp = t.index("(")
    ti = lp != nil ? t.index(" to ", lp) : nil
    if lp != nil && ti != nil
      iop = ll_parse_typed_operand(fn_ir, mod_info, t.slice(lp + 1, ti - lp - 1))
      return [iop[1], iop[2]]
  return [LLOP_VAL, fn_ir.get_val(ll_clean_sym(t), ty_tag)] if t.starts_with?("%")
  return ll_parse_sym_operand(fn_ir, mod_info, t) if t.starts_with?("@")
  if ty_tag == LLTY_F64 || ty_tag == LLTY_F32 || ty_tag == LLTY_F16
    return [LLOP_IMM, ll_parse_f64_bits(t)]
  if ty_tag == LLTY_I128
    return [LLOP_IMM, ll_parse_i128(t)]
  [LLOP_IMM, ll_parse_i64(t)]

# Parse `ty val` pair like `i64 %a` or `ptr @"w:foo bar"` -> [ty_tag, op_kind, op_val]
-> ll_parse_typed_operand(fn_ir, mod_info, pair_str)
  s = pair_str.strip()
  # Handle `<2 x i64> %v`, `{ i64, i1 } %v`, or `[240 x i8] zeroinitializer` where type contains spaces!
  ty_s = ""
  val_s = ""
  if s.starts_with?("<")
    gt = s.index(">")
    ty_s = s.slice(0, gt + 1)
    val_s = s.slice(gt + 1, cinder_blen(s) - gt - 1).strip()
  elsif s.starts_with?("{")
    rc = s.index("}")
    ty_s = s.slice(0, rc + 1)
    val_s = s.slice(rc + 1, cinder_blen(s) - rc - 1).strip()
  elsif s.starts_with?("\[")
    rb = s.index("]")
    ty_s = s.slice(0, rb + 1)
    val_s = s.slice(rb + 1, cinder_blen(s) - rb - 1).strip()
  else
    sp0 = s.index(" ")
    if sp0 == nil
      ty_s = s
      val_s = "0"
    else
      ty_s = s.slice(0, sp0)
      at_p = ll_index_outside_quotes(s, 64, sp0)
      pc_p = ll_index_outside_quotes(s, 37, sp0)
      if at_p >= 0
        if at_p + 1 < cinder_blen(s) && s.byte_at(at_p + 1) == 34
          qe = at_p + 2
          while qe < cinder_blen(s) && s.byte_at(qe) != 34
            qe += (s.byte_at(qe) == 92 ? 2 : 1)
          val_s = s.slice(at_p, qe < cinder_blen(s) ? (qe - at_p + 1) : (cinder_blen(s) - at_p))
        else
          ve = at_p + 1
          while ve < cinder_blen(s) && s.byte_at(ve) != 32 && s.byte_at(ve) != 41
            ve += 1
          val_s = s.slice(at_p, ve - at_p)
      elsif pc_p >= 0
        val_s = s.slice(pc_p, cinder_blen(s) - pc_p).strip()
      else
        parts = s.split(" ")
        val_s = parts[parts.size() - 1]
  tt = ll_type_tag(ty_s)
  ll_vec_unsupported(fn_ir, "operand " + s) if tt == LLTY_V2I64 && fn_ir.vec_lanes != nil
  is_sret = (tt == LLTY_PTR && s.index("sret(") != nil)
  op = ll_parse_operand(fn_ir, mod_info, val_s, tt)
  bits = tt == LLTY_I8 ? ll_narrow_bits(ty_s) : 0
  op = [LLOP_IMM, op[1] & ((1 << bits) - 1)] if bits > 0 && op[0] == LLOP_IMM
  [is_sret ? LLTY_SRET : tt, op[0], op[1]]

# Append one element of a constant array, at the size of its type.
-> ll_put_const_element(buf, ety, v)
  if ety == "double"
    buf.put_u64_le(ll_parse_f64_bits(v))
  elsif ety == "i64"
    buf.put_u64_le(ll_parse_i64(v))
  elsif ety == "i32"
    buf.put_u32_le(ll_parse_i64(v))
  elsif ety == "i8" || ety == "i1"
    buf.put_u8(ll_parse_i64(v) & 255)
  else
    buf.put_u16_le(ll_parse_i64(v))
  nil

# Pass 1: Scan top-level `.ll` module, emit all globals/constants/slabs/tables into `writer`
# (`MachO64Writer` or `Elf64Writer`, selected by `is_macho`), and record function byte spans!
-> ll_scan_module_and_emit_globals(src, writer, is_macho, reuse = nil)
  mod = LLModuleInfo.new()
  mod.array_tbaa = src.index(LL_WARRAY_TBAA) != nil
  src = src + "                        " if cinder_blen(src) <= 16
  src_ptr = cinder_heap_str_ptr(wvalue_bits(src) ## i64)
  limit = cinder_blen(src)
  pos = 0

  while pos < limit
    nl = ll_find_nl(src_ptr, pos, limit)
    # Trim trailing \r if any
    line_len = nl - pos
    if line_len > 0 && src.byte_at(nl - 1) == 13
      line_len -= 1
    b0 = line_len > 0 ? src.byte_at(pos) : 0

    # Skip blank lines, comments (`;`), `target ...`, `source_filename ...`, `attributes #...`, `!0 = ...`
    if line_len == 0 || b0 == 59 || b0 == 33
      pos = nl + 1
      next

    # Zero-copy fast path for huge `@...` global lines (`@__static_slab` 2.75 MB, `@.arr_pool.*` 2.5 MB, etc.)
    # so we never materialize multi-megabyte temporary substring copies!
    if b0 == 64 && line_len > 1024
      peek = src.slice(pos, 320)
      eq_p = ll_index_outside_quotes(peek, 61, 0)
      if eq_p > 0
        sym_p = ll_clean_sym(peek.slice(0, eq_p).strip())
        rhs_p = peek.slice(eq_p + 1, cinder_blen(peek) - eq_p - 1).strip()
        is_loc_p = rhs_p.starts_with?("private ") || rhs_p.starts_with?("internal ")
        mb_p = is_loc_p ? MSYM_LOCAL : MSYM_GLOBAL
        eb_p = is_loc_p ? ESYM_LOCAL : ESYM_GLOBAL
        is_const_p = rhs_p.index("constant ") != nil
        rc_p = peek.index("] c\"", eq_p)
        if rc_p != nil && sym_p != "llvm.used" && sym_p != "llvm.compiler.used"
          mod.intern_sym(sym_p, LLSYM_DEF_DATA)
          lb_p = rhs_p.index("\[")
          xi_p = rhs_p.index(" x ")
          n_exp_p = rhs_p.slice(lb_p + 1, xi_p - lb_p - 1).strip().to_i()
          tbuf_p = is_const_p ? writer.rodata : writer.data
          is_slab_p = sym_p == "__static_slab" || sym_p == "__static_slab_zstd"
          tbuf_p.align_to(is_slab_p ? 32 : 8, 0)
          soff_p = tbuf_p.len
          tbuf_p.reserve(n_exp_p + 8)
          ndec_p = ll_decode_cbytes(tbuf_p.raw_ptr() + soff_p, src_ptr, pos + rc_p + 4, pos + line_len)
          tbuf_p.len = soff_p + ndec_p
          if ndec_p < n_exp_p
            tbuf_p.put_zeros(n_exp_p - ndec_p)
          if sym_p == "__static_slab" && is_const_p
            mod.slab_ro_off = soff_p
            mod.slab_len = n_exp_p
          if is_macho
            writer.define_sym(sym_p, is_const_p ? MSEC_CONST : MSEC_DATA, soff_p, mb_p)
          else
            writer.define_sym(sym_p, is_const_p ? ESEC_RODATA : ESEC_DATA, soff_p, n_exp_p, eb_p, ESTT_OBJECT)
          pos = nl + 1
          next
        i64_arr_p = peek.index(" x i64] \[i64 ", eq_p)
        if i64_arr_p != nil
          mod.intern_sym(sym_p, LLSYM_DEF_DATA)
          lb_p = rhs_p.index("\[")
          xi_p = rhs_p.index(" x i64]")
          n_el_p = rhs_p.slice(lb_p + 1, xi_p - lb_p - 1).strip().to_i()
          abuf_p = is_const_p ? writer.rodata : writer.data
          abuf_p.align_to(8, 0)
          soff_p = abuf_p.len
          abuf_p.reserve(n_el_p * 8 + 16)
          ll_emit_i64_elems_raw(abuf_p, src_ptr, pos + i64_arr_p + 9, pos + line_len)
          bsz_p = abuf_p.len - soff_p
          if is_macho
            writer.define_sym(sym_p, is_const_p ? MSEC_CONST : MSEC_DATA, soff_p, mb_p)
          else
            writer.define_sym(sym_p, is_const_p ? ESEC_RODATA : ESEC_DATA, soff_p, bsz_p, eb_p, ESTT_OBJECT)
          pos = nl + 1
          next

    line = src.slice(pos, line_len).strip()
    if line == "" || line.starts_with?("target ") || line.starts_with?("source_filename")
      pos = nl + 1
      next

    if line.starts_with?("%")
      eq_t = line.index(" = type ")
      if eq_t != nil
        tnm = line.slice(0, eq_t).strip()
        tbody = line.slice(eq_t + 8, cinder_blen(line) - eq_t - 8).strip()
        mod.named_types[tnm] = tbody
      pos = nl + 1
      next

    if line.starts_with?("attributes ")
      # Record `#N` inline hints (`alwaysinline` / `noinline`)
      eq_a = line.index("=")
      if eq_a != nil
        tag = line.slice(11, eq_a - 11).strip()
        if line.index("alwaysinline") != nil
          mod.attr_groups[tag] = :always
        elsif line.index("noinline") != nil
          mod.attr_groups[tag] = :never
      pos = nl + 1
      next

    if line.starts_with?("module asm ")
      q1 = line.index("\"")
      q2 = line.size() - 1
      if q1 != nil && q2 > q1
        mod.mod_asm_lines.push(line.slice(q1 + 1, q2 - q1 - 1))
      pos = nl + 1
      next

    if line.starts_with?("declare ")
      at = ll_index_outside_quotes(line, 64, 0)
      lp = at >= 0 ? ll_index_outside_quotes(line, 40, at) : -1
      if at >= 0 && lp > at
        fn_nm = ll_clean_sym(line.slice(at, lp - at))
        if !fn_nm.starts_with?("llvm.")
          mod.intern_sym(fn_nm, LLSYM_EXT_FN)
          rp = ll_matching_rparen(line, lp)
          if rp > lp
            dp_s = line.slice(lp + 1, rp - lp - 1).strip()
            if dp_s.index("...") != nil
              dp_items = ll_split_top_commas(dp_s)
              di = 0
              while di < dp_items.size()
                if dp_items[di].strip() == "..."
                  mod.vararg_fixed[fn_nm] = di
                  break
                di += 1
      pos = nl + 1
      next

    if line.starts_with?("define ")
      at = ll_index_outside_quotes(line, 64, 0)
      lp = at >= 0 ? ll_index_outside_quotes(line, 40, at) : -1
      fn_nm = ll_clean_sym(line.slice(at, lp - at))
      sid = mod.intern_sym(fn_nm, LLSYM_DEF_FN)
      body_start = nl + 1
      body_end = ll_find_fn_end(src_ptr, pos, limit)
      mod.fn_span_by_sym_id[sid] = mod.fn_spans.size()
      mod.fn_spans.push([line, body_start, body_end])
      reuse.definition(pos, body_end, sid, line, at, lp) if reuse != nil
      pos = body_end
      next

    if line.starts_with?("@")
      eq = ll_index_outside_quotes(line, 61, 0)
      if eq < 0
        pos = nl + 1
        next
      lhs = line.slice(0, eq).strip()
      sym_nm = ll_clean_sym(lhs)
      rhs = line.slice(eq + 1, cinder_blen(line) - eq - 1).strip()

      # Header prefix before any `[` or `"` so string literals like `c"...alias ..."` never match keywords!
      q0_idx = rhs.index("\"")
      br0_idx = rhs.index("\[")
      hdr_lim = cinder_blen(rhs)
      hdr_lim = q0_idx if q0_idx != nil && q0_idx < hdr_lim
      hdr_lim = br0_idx if br0_idx != nil && br0_idx < hdr_lim
      rhs_hdr = rhs.slice(0, hdr_lim)

      # 1. `@llvm.used = appending global [N x ptr] [...]`
      if sym_nm == "llvm.used" || sym_nm == "llvm.compiler.used"
        lb = ll_index_outside_quotes(rhs, 91, 0)
        lb2 = lb >= 0 ? ll_index_outside_quotes(rhs, 91, lb + 1) : -1
        rb2 = lb2 >= 0 ? ll_index_outside_quotes(rhs, 93, lb2 + 1) : -1
        if lb2 >= 0 && rb2 > lb2
          items = ll_split_top_commas(rhs.slice(lb2 + 1, rb2 - lb2 - 1))
          ii = 0
          while ii < items.size()
            at_i = ll_index_outside_quotes(items[ii], 64, 0)
            if at_i >= 0
              unm = ll_clean_sym(items[ii].slice(at_i, cinder_blen(items[ii]) - at_i))
              mod.used_syms.push(unm)
            ii += 1
        pos = nl + 1
        next

      # 2. Hidden alias: `@"w:..." = hidden alias i8, ptr @target`
      al_kw = rhs_hdr.index("alias ")
      if al_kw != nil
        at_t = ll_index_outside_quotes(rhs, 64, al_kw + 6)
        if at_t >= 0
          tgt_nm = ll_clean_sym(rhs.slice(at_t, cinder_blen(rhs) - at_t))
          mod.aliases.push([sym_nm, tgt_nm])
          reuse.alias_line(pos, nl, sym_nm, tgt_nm) if reuse != nil
          mod.intern_sym(sym_nm, LLSYM_DEF_FN)
        pos = nl + 1
        next

      # 3. External global: `@g_ast_store = external global ...`
      if rhs_hdr.starts_with?("external ")
        if rhs_hdr.index("thread_local") != nil
          mod.intern_sym(sym_nm, LLSYM_TLS)
        else
          mod.intern_sym(sym_nm, LLSYM_EXT_DATA)
        pos = nl + 1
        next

      is_local = rhs_hdr.starts_with?("private ") || rhs_hdr.starts_with?("internal ")
      # A definition in another object may replace a weak one. Written as a
      # strong one it is a duplicate symbol for any linker but Cinder's. Mach-O
      # objects keep the strong one: there dyld would look up each weak symbol
      # whenever a program starts.
      is_weak = rhs_hdr.starts_with?("weak ") || rhs_hdr.starts_with?("weak_odr ") || rhs_hdr.starts_with?("linkonce ") || rhs_hdr.starts_with?("linkonce_odr ")
      m_bind = is_local ? MSYM_LOCAL : MSYM_GLOBAL
      e_bind = is_local ? ESYM_LOCAL : (is_weak ? ESYM_WEAK : ESYM_GLOBAL)

      # 4. Thread-local global (`@.ic`, `@reuse.site.0`)
      if rhs_hdr.index("thread_local ") != nil
        tls_id = mod.intern_sym(sym_nm, LLSYM_TLS)
        gi = rhs_hdr.index("global ")
        rest_g = rhs.slice(gi + 7, cinder_blen(rhs) - gi - 7).strip()
        tls_size = 8
        tls_align = 8
        ty_end = rest_g.index(" zeroinitializer")
        if ty_end != nil
          sa = ll_type_size_align(rest_g.slice(0, ty_end).strip())
          tls_size = sa[0]
          tls_align = 16 if sa[1] > 8
          mod.local_storage_bytes[tls_id] = tls_size if is_local && tls_size > 0
        elsif rest_g.starts_with?("i128 ")
          tls_size = 16
          tls_align = 16
        if is_macho
          align_pos = rest_g.index(", align ")
          if align_pos != nil
            requested = rest_g.slice(align_pos + 8, cinder_blen(rest_g) - align_pos - 8).to_i()
            tls_align = requested if requested > tls_align && (requested & (requested - 1)) == 0
          writer.alloc_tls_bss(sym_nm, tls_size, tls_align, m_bind)
        else
          writer.alloc_tls_bss(sym_nm, tls_size, 8, e_bind)
        pos = nl + 1
        next

      data_id = mod.intern_sym(sym_nm, LLSYM_DEF_DATA)
      c_kw = rhs_hdr.index("constant ")
      g_kw = rhs_hdr.index("global ")
      is_const = c_kw != nil
      kw_pos = is_const ? (c_kw + 9) : (g_kw != nil ? (g_kw + 7) : 0)
      spec = rhs.slice(kw_pos, cinder_blen(rhs) - kw_pos).strip()
      target_buf = is_const ? writer.rodata : writer.data

      # Case A: `c"..."` byte array (`[N x i8] c"..."`) — check BEFORE align-stripping so `c"..."` contents are untouched!
      rb_c = spec.index("]")
      if spec.starts_with?("\[") && rb_c != nil && cinder_blen(spec) >= rb_c + 4 && spec.slice(rb_c, 4) == "] c\""
        raw_line_str = src.slice(pos, line_len)
        eq_raw = ll_index_outside_quotes(raw_line_str, 61, 0)
        rc_idx = raw_line_str.index("] c\"", eq_raw >= 0 ? eq_raw : 0)
        c_byte_start = pos + rc_idx + 4
        lb = spec.index("\[")
        xi = spec.index(" x ")
        n_expected = spec.slice(lb + 1, xi - lb - 1).strip().to_i()
        is_slab = sym_nm == "__static_slab" || sym_nm == "__static_slab_zstd"
        target_buf.align_to(is_slab ? 32 : 8, 0)
        sec_off = target_buf.len
        target_buf.reserve(n_expected + 8)
        n_dec = ll_decode_cbytes(target_buf.raw_ptr() + sec_off, src_ptr, c_byte_start, pos + line_len)
        target_buf.len = sec_off + n_dec
        if n_dec < n_expected
          target_buf.put_zeros(n_expected - n_dec)
        if sym_nm == "__static_slab" && is_const
          mod.slab_ro_off = sec_off
          mod.slab_len = n_expected
        if is_macho
          writer.define_sym(sym_nm, is_const ? MSEC_CONST : MSEC_DATA, sec_off, m_bind)
        else
          writer.define_sym(sym_nm, is_const ? ESEC_RODATA : ESEC_DATA, sec_off, n_expected, e_bind, ESTT_OBJECT)
        pos = nl + 1
        next

      # Strip trailing `, align N` if NOT multiline (`[` without `]`)
      if !spec.ends_with?("\[")
        spec = ll_strip_trailing_align(spec)

      # Case B: `zeroinitializer`
      zi_pos = spec.index(" zeroinitializer")
      if zi_pos != nil
        ty_s = spec.slice(0, zi_pos).strip()
        sa = ll_type_size_align(ty_s)
        sz = sa[0] > 0 ? sa[0] : 8
        mod.local_storage_bytes[data_id] = sa[0] if is_local && sa[0] > 0
        if !is_const
          is_macho ? writer.alloc_bss(sym_nm, sz, 8, m_bind) : writer.alloc_bss(sym_nm, sz, 8, e_bind)
        else
          target_buf.align_to(8, 0)
          sec_off = target_buf.len
          target_buf.put_zeros(sz)
          if is_macho
            writer.define_sym(sym_nm, MSEC_CONST, sec_off, m_bind)
          else
            writer.define_sym(sym_nm, ESEC_RODATA, sec_off, sz, e_bind, ESTT_OBJECT)
        pos = nl + 1
        next

      # Case C: Scalar `i64 <val>` or `i32 <val>`
      if spec.starts_with?("i64 ")
        val = ll_parse_i64(spec.slice(4, spec.size() - 4))
        if !is_const && val == 0
          is_macho ? writer.alloc_bss(sym_nm, 8, 8, m_bind) : writer.alloc_bss(sym_nm, 8, 8, e_bind)
        else
          target_buf.align_to(8, 0)
          sec_off = target_buf.len
          target_buf.put_u64_le(val)
          if is_macho
            writer.define_sym(sym_nm, is_const ? MSEC_CONST : MSEC_DATA, sec_off, m_bind)
          else
            writer.define_sym(sym_nm, is_const ? ESEC_RODATA : ESEC_DATA, sec_off, 8, e_bind, ESTT_OBJECT)
        pos = nl + 1
        next

      # `x = 5 ## i128` at the top level of a program.
      if spec.starts_with?("i128 ")
        wide = ll_parse_i128(spec.slice(5, spec.size() - 5).strip())
        if !is_const && wide == 0
          is_macho ? writer.alloc_bss(sym_nm, 16, 16, m_bind) : writer.alloc_bss(sym_nm, 16, 16, e_bind)
        else
          target_buf.align_to(16, 0)
          sec_off = target_buf.len
          target_buf.put_u64_le((wide & 0xFFFF_FFFF_FFFF_FFFF) ## i64)
          target_buf.put_u64_le(((wide >> 64) & 0xFFFF_FFFF_FFFF_FFFF) ## i64)
          if is_macho
            writer.define_sym(sym_nm, is_const ? MSEC_CONST : MSEC_DATA, sec_off, m_bind)
          else
            writer.define_sym(sym_nm, is_const ? ESEC_RODATA : ESEC_DATA, sec_off, 16, e_bind, ESTT_OBJECT)
        pos = nl + 1
        next

      if spec.starts_with?("i32 ")
        val = ll_parse_i64(spec.slice(4, spec.size() - 4))
        target_buf.align_to(4, 0)
        sec_off = target_buf.len
        target_buf.put_u32_le(val)
        if is_macho
          writer.define_sym(sym_nm, is_const ? MSEC_CONST : MSEC_DATA, sec_off, m_bind)
        else
          writer.define_sym(sym_nm, is_const ? ESEC_RODATA : ESEC_DATA, sec_off, 4, e_bind, ESTT_OBJECT)
        pos = nl + 1
        next

      if spec.starts_with?("ptr ")
        p_rhs = spec.slice(4, spec.size() - 4).strip()
        at_p = ll_index_outside_quotes(p_rhs, 64, 0)
        if at_p < 0 && !is_const && (p_rhs == "null" || p_rhs == "zeroinitializer")
          is_macho ? writer.alloc_bss(sym_nm, 8, 8, m_bind) : writer.alloc_bss(sym_nm, 8, 8, e_bind)
        else
          use_dc_p = is_macho && is_const && at_p >= 0
          p_buf = use_dc_p ? writer.const_data : (is_const && at_p < 0 ? writer.rodata : writer.data)
          p_buf.align_to(8, 0)
          sec_off = p_buf.len
          p_buf.put_u64_le(0)
          if at_p >= 0
            psym = ll_clean_sym(p_rhs.slice(at_p, cinder_blen(p_rhs) - at_p))
            mod.intern_sym(psym)
            if is_macho
              use_dc_p ? writer.add_const_ptr_reloc(sec_off, psym, 0) : writer.add_data_ptr_reloc(sec_off, psym, 0)
            else
              writer.add_data_ptr_reloc(sec_off, psym, 0)
          if is_macho
            m_sec_p = use_dc_p ? MSEC_DATA_CONST : (is_const ? MSEC_CONST : MSEC_DATA)
            writer.define_sym(sym_nm, m_sec_p, sec_off, m_bind)
          else
            writer.define_sym(sym_nm, (is_const && at_p < 0) ? ESEC_RODATA : ESEC_DATA, sec_off, 8, e_bind, ESTT_OBJECT)
        pos = nl + 1
        next

      # Case D: Multi-line `{ i32, ... }` compact struct array (`[N x { i32, ... }] [`)
      if spec.ends_with?("\[") && spec.index("{ i32") != nil
        # Find closing `\n]` line!
        end_br = pos + line_len
        found_end = false
        while end_br < limit && !found_end
          nl2 = ll_find_nl(src_ptr, end_br + 1, limit)
          if nl2 > end_br + 1 && src.byte_at(end_br + 1) == 93
            found_end = true
            nl = nl2
          else
            end_br = nl2
        sa = ll_type_size_align(spec.slice(0, spec.size() - 1).strip())
        total_bytes = sa[0]
        target_buf.align_to(8, 0)
        sec_off = target_buf.len
        target_buf.reserve(total_bytes + 16)
        # Skip the header `[N x { i32, ... }] [` line so we don't match `i32` in the type signature!
        rows_start = pos + line_len + 1
        n_words = ll_emit_i32_table_raw(target_buf.raw_ptr() + sec_off, src_ptr, rows_start, nl)
        target_buf.len = sec_off + n_words * 4
        if is_macho
          writer.define_sym(sym_nm, is_const ? MSEC_CONST : MSEC_DATA, sec_off, m_bind)
        else
          writer.define_sym(sym_nm, is_const ? ESEC_RODATA : ESEC_DATA, sec_off, n_words * 4, e_bind, ESTT_OBJECT)
        pos = nl + 1
        next

      # Case E: Single-line `[N x i64] [i64 ..., i64 ...]` OR `[N x ptr] [ptr @..., ...]`
      lb1 = ll_index_outside_quotes(spec, 91, 0)
      rb1 = lb1 >= 0 ? ll_index_outside_quotes(spec, 93, lb1 + 1) : -1
      lb2 = rb1 >= 0 ? ll_index_outside_quotes(spec, 91, rb1 + 1) : -1
      rb2 = lb2 >= 0 ? ll_index_outside_quotes(spec, 93, lb2 + 1) : -1
      if lb2 >= 0 && rb2 > lb2
        arr_ty = spec.slice(lb1, rb1 - lb1 + 1)
        ety_g = arr_ty.slice(arr_ty.index(" x ") + 3, arr_ty.size() - arr_ty.index(" x ") - 4).strip()
        if !(ety_g in ("i1" "i8" "i16" "i32" "i64" "ptr" "double"))
          raise "Cinder: unsupported array of " + ety_g + " constants in @" + sym_nm
        has_ptr_relocs = arr_ty.index(" x ptr]") != nil
        # Pure read-only constants (no relocations) go in `writer.rodata` (`__TEXT,__const` / `.rodata`).
        # Relocated constant pointer tables go in `writer.const_data` (`__DATA,__const`) on Mach-O
        # and `writer.data` on ELF64 PIE!
        use_dconst_macho = is_macho && is_const && has_ptr_relocs
        use_ro = is_const && !has_ptr_relocs
        arr_buf = use_dconst_macho ? writer.const_data : (use_ro ? writer.rodata : writer.data)
        elems = ll_split_top_commas(spec.slice(lb2 + 1, rb2 - lb2 - 1))
        arr_buf.align_to(8, 0)
        sec_off = arr_buf.len
        if has_ptr_relocs
          ei = 0
          while ei < elems.size()
            el = elems[ei]
            at_e = ll_index_outside_quotes(el, 64, 0)
            elem_off = arr_buf.len
            arr_buf.put_u64_le(0)
            if at_e >= 0
              psym = ll_clean_sym(el.slice(at_e, cinder_blen(el) - at_e))
              mod.intern_sym(psym)
              if is_macho
                use_dconst_macho ? writer.add_const_ptr_reloc(elem_off, psym, 0) : writer.add_data_ptr_reloc(elem_off, psym, 0)
              else
                writer.add_data_ptr_reloc(elem_off, psym, 0)
            ei += 1
        else
          ei = 0
          while ei < elems.size()
            el = elems[ei]
            sp_e = el.index(" ")
            v_str = sp_e != nil ? el.slice(sp_e + 1, el.size() - sp_e - 1) : el
            ll_put_const_element(arr_buf, ety_g, v_str.strip())
            ei += 1
        byte_sz = arr_buf.len - sec_off
        if is_macho
          m_sec = use_dconst_macho ? MSEC_DATA_CONST : (use_ro ? MSEC_CONST : MSEC_DATA)
          writer.define_sym(sym_nm, m_sec, sec_off, m_bind)
        else
          writer.define_sym(sym_nm, use_ro ? ESEC_RODATA : ESEC_DATA, sec_off, byte_sz, e_bind, ESTT_OBJECT)
        pos = nl + 1
        next

      # Skipping one would only show as an undefined symbol at the link.
      raise "Cinder: unsupported global @" + sym_nm + ": " + spec.slice(0, 60)

    pos = nl + 1

  # Mark `@llvm.used` symbols with N_NO_DEAD_STRIP on Mach-O
  if is_macho
    ui = 0
    while ui < mod.used_syms.size()
      writer.mark_no_dead_strip(mod.used_syms[ui])
      ui += 1

  # Require the Tungsten runtime initializer for this very slab before
  # interpreting integer arguments to string routines as literal WValues.
  if mod.slab_ro_off >= 0 && src.index("call void @w_slab_init_static(ptr @__static_slab, i32 ") != nil
    init_id = mod.sym_to_id["w_slab_init_static"]
    mod.slab_buf = writer.rodata if init_id != nil && mod.sym_kind[init_id] == LLSYM_EXT_FN
  mod

# Emit a packed 32-byte-slot `@__static_slab` directly into `writer.rodata`
# (`__TEXT,__const` on Mach-O, `.rodata` on ELF64 — OS mmap'd read-only from the executable!).
# Returns `[total_slots, slot_indices_array]`.
-> cinder_emit_static_slab(writer, is_macho, slab_strings)
  return [0, []] if slab_strings.size() == 0
  total_slots = 1
  si = 0
  while si < slab_strings.size()
    bl = cinder_blen(slab_strings[si])
    total_slots += (bl > 30 ? 2 : 1)
    si += 1
  total_bytes = total_slots * 32
  ro = writer.rodata
  ro.align_to(32, 0)
  slab_off = ro.len
  ro.reserve(total_bytes + 8)
  # Slot 0: 32 zero sentinel bytes
  ro.put_zeros(32)
  slot_indices = []
  cur_slot = 1
  si = 0
  while si < slab_strings.size()
    s = slab_strings[si]
    bl = cinder_blen(s)
    nslots = bl > 30 ? 2 : 1
    ascii = true
    bi = 0
    while bi < bl
      if s.byte_at(bi) >= 128
        ascii = false
        bi = bl
      bi += 1
    flags = (nslots == 2 ? 3 : 1) | (ascii ? 8 : 0)
    ro.put_u8(flags)
    ro.put_u8(bl)
    ro.put_ascii(s)
    pad = nslots * 32 - 2 - bl
    ro.put_zeros(pad) if pad > 0
    slot_indices.push(cur_slot)
    cur_slot += nslots
    si += 1
  if is_macho
    writer.define_sym("__static_slab", MSEC_CONST, slab_off, MSYM_LOCAL)
  else
    writer.define_sym("__static_slab", ESEC_RODATA, slab_off, total_bytes, ESYM_LOCAL, ESTT_OBJECT)
  [total_slots, slot_indices]

# If `imm_val` is a mode-6 static slab string WValue whose slot in `rodata_buf` is NUL-terminated
# and free of embedded NUL bytes, return its byte offset from `@__static_slab` (`idx * 32 + 2`); else `-1`.
-> ll_slab_puts_offset(mod_info, rodata_buf, imm_val)
  return -1 if mod_info == nil || rodata_buf == nil || mod_info.slab_ro_off < 0
  return -1 if ((imm_val >> 48) & 0xFFFF) != 0xFFF9
  return -1 if (imm_val & 0xF) != 0xC
  idx = (imm_val >> 4) & 0xFFFFFF
  return -1 if idx <= 0
  slot_off = idx * 32
  return -1 if slot_off + 32 > mod_info.slab_len
  base = mod_info.slab_ro_off + slot_off
  slen = rodata_buf.data[base + 1] ## i64
  return -1 if slot_off + 2 + slen >= mod_info.slab_len
  return -1 if (rodata_buf.data[base + 2 + slen] ## i64) != 0
  k = 0
  while k < slen
    return -1 if (rodata_buf.data[base + 2 + k] ## i64) == 0
    k += 1
  slot_off + 2

# Ordering is independent of volatility. Treat narrower synchronization
# scopes conservatively as system scope.
-> ll_access_ordering(s, is_load)
  t = s.strip()
  return :seq_cst if t.ends_with?(" seq_cst")
  return :acquire if is_load && t.ends_with?(" acquire")
  return :release if !is_load && t.ends_with?(" release")
  return :monotonic if t.ends_with?(" monotonic")
  return :unordered if t.ends_with?(" unordered")
  raise "Cinder: invalid atomic ordering in " + t

-> ll_atomic_bits(ty)
  return 64 if ty == LLTY_PTR || ty == LLTY_F64
  return 32 if ty == LLTY_F32
  return ty if ty == LLTY_I8 || ty == LLTY_I16 || ty == LLTY_I32 || ty == LLTY_I64
  raise "Cinder: unsupported atomic type " + ty.to_s()

# These are compiler hints. No runtime instructions or result are required.
-> ll_hint_intrinsic?(intr)
  intr.starts_with?("lifetime.start.") || intr.starts_with?("lifetime.end.") || intr.starts_with?("dbg.") || intr.starts_with?("prefetch.") || intr == "assume" || intr == "experimental.noalias.scope.decl"

-> ll_strip_mem_ordering(s)
  t = s.strip()
  ords = [" syncscope(", " seq_cst", " acq_rel", " acquire", " release", " monotonic", " unordered"]
  oi = 0
  while oi < ords.size()
    idx = t.index(ords[oi])
    t = t.slice(0, idx).strip() if idx != nil
    oi += 1
  t

# Vectors, where `ll_vec128.w` does not keep them whole. Machine code for a vector operation is one operation
# per lane, written out while the function is parsed: `vec_lanes` maps a vector's value id to one scalar operand
# per lane. A function in which `<2 x i64>` is only loaded, stored, combined with and/or/xor and read lane by lane
# keeps those values whole (LLTY_V2I64). Any form that has no translation here must raise. An operand taken for
# zero, or a type taken for i64, would compile to a wrong result without a word.
-> ll_vec_unsupported(fn_ir, what)
  raise "Cinder: unsupported vector " + what + " in " + fn_ir.name

# `<N x T>` as [N, type tag of T, bytes of T, T], or nil for a type that is not a vector.
-> ll_parse_vec_type(ty_str)
  t = ty_str.strip()
  return nil if !t.starts_with?("<") || !t.ends_with?(">") || t.starts_with?("<{")
  xi = t.index(" x ")
  return nil if xi == nil
  cnt = t.slice(1, xi - 1).strip().to_i()
  ety_s = t.slice(xi + 3, t.size() - xi - 4).strip()
  if cnt < 1 || !(ety_s in ("i1" "i8" "i16" "i32" "i64" "i128" "ptr" "half" "float" "double"))
    raise "Cinder: unsupported vector type " + t
  [cnt, ll_type_tag(ety_s), ll_type_size_align(ety_s)[0], ety_s]

# Is `line`, which names a vector type, one of the instructions that take `<2 x i64>` values whole?
-> ll_native_vec_line?(line)
  t = line.strip()
  return true if t.starts_with?(";")
  return false if t.index("<2 x i64>") == nil
  if t.starts_with?("store ")
    v = t.starts_with?("store volatile ") ? t.slice(15, t.size() - 15) : t.slice(6, t.size() - 6)
    return v.starts_with?("<2 x i64> %") || v.starts_with?("<2 x i64> zeroinitializer,")
  eq = t.index(" = ")
  return false if eq == nil || !t.starts_with?("%")
  rhs = t.slice(eq + 3, t.size() - eq - 3)
  return true if rhs.starts_with?("load <2 x i64>, ptr ") || rhs.starts_with?("load volatile <2 x i64>, ptr ")
  parts = ll_split_top_commas(rhs)
  return false if parts.size() < 2
  if rhs.starts_with?("and <2 x i64> %") || rhs.starts_with?("or <2 x i64> %") || rhs.starts_with?("xor <2 x i64> %")
    return parts[1].starts_with?("%")
  return false if !rhs.starts_with?("extractelement <2 x i64> %")
  idx = ll_strip_line_tail(parts[1])
  idx.ends_with?(" 0") || idx.ends_with?(" 1")

-> ll_needs_vec_scalarize?(body_str)
  lt = body_str.index("<")
  return false if lt == nil
  return false if body_str.index(" x ", lt) == nil
  return true if body_str.index("insertelement") != nil || body_str.index("shufflevector") != nil
  return true if body_str.index("@llvm.") != nil && (body_str.index(".v2") != nil || body_str.index(".v4") != nil || body_str.index(".v8") != nil || body_str.index(".v16") != nil || body_str.index(".v32") != nil)
  return true if body_str.index("add <2 x i64>") != nil || body_str.index("sub <2 x i64>") != nil || body_str.index("mul <2 x i64>") != nil || body_str.index("shl <2 x i64>") != nil || body_str.index("lshr <2 x i64>") != nil || body_str.index("ashr <2 x i64>") != nil || body_str.index("bitcast <2 x i64>") != nil
  return true if body_str.index("icmp ") != nil && body_str.index("<2 x i64>") != nil
  return true if body_str.index("extractelement <2 x i64>") != nil && body_str.index(", i64 %") != nil
  # What is left keeps `<2 x i64>` whole only if every instruction that names a vector type can take it so.
  cur = lt
  n = cinder_blen(body_str)
  while cur != nil
    b1 = cur + 1 < n ? body_str.byte_at(cur + 1) : 0
    if (b1 >= 48 && b1 <= 57) || b1 == 118
      ls = cur
      while ls > 0 && body_str.byte_at(ls - 1) != 10
        ls -= 1
      le = body_str.index("\n", cur)
      le = n if le == nil
      return true if !ll_native_vec_line?(body_str.slice(ls, le - ls))
      cur = le
    cur = body_str.index("<", cur + 1)
  false

# `<N x T> VALUE` as [vector type, value text], or nil when the operand is not a vector.
-> ll_split_vec_typed_arg(arg_str)
  s = arg_str.strip()
  return nil if !s.starts_with?("<")
  gt = s.index(">")
  return nil if gt == nil
  vty_s = s.slice(0, gt + 1)
  vinfo = ll_parse_vec_type(vty_s)
  return nil if vinfo == nil
  val_s = s.slice(gt + 1, cinder_blen(s) - gt - 1).strip()
  val_s = val_s.slice(8, cinder_blen(val_s) - 8).strip() if val_s.starts_with?("noundef ")
  [vinfo, val_s]

# The scalar operands of a vector value's lanes. A name whose definition comes later in the text (a PHI input
# from the end of a loop) gets a scalar value per lane now; `ll_define_forward_lanes` fills them in.
-> ll_resolve_vec_val(fn_ir, mod_info, vinfo, val_s)
  cnt = vinfo[0]
  vs = val_s.strip()
  if vs.starts_with?("%")
    vid = fn_ir.get_val(ll_clean_sym(vs), LLTY_I64)
    lanes = fn_ir.vec_lanes[vid]
    lanes = fn_ir.vec_forward[vid] if lanes == nil
    if lanes == nil
      lanes = []
      k = 0
      while k < cnt
        lanes.push([LLOP_VAL, fn_ir.alloc_anon_val(vinfo[1])])
        k += 1
      fn_ir.vec_forward[vid] = lanes
    ll_vec_unsupported(fn_ir, "operand " + vs) if lanes.size() != cnt
    return lanes
  return Array.new(cnt, [LLOP_IMM, 0]) if vs == "zeroinitializer" || vs == "undef" || vs == "poison"
  if vs.starts_with?("splat (") && vs.ends_with?(")")
    op = ll_parse_typed_operand(fn_ir, mod_info, vs.slice(7, cinder_blen(vs) - 8))
    return Array.new(cnt, [op[1], op[2]])
  items = vs.starts_with?("<") && vs.ends_with?(">") ? ll_split_top_commas(vs.slice(1, cinder_blen(vs) - 2)) : []
  ll_vec_unsupported(fn_ir, "operand " + vs) if items.size() != cnt
  out = []
  k = 0
  while k < cnt
    op = ll_parse_typed_operand(fn_ir, mod_info, items[k])
    out.push([op[1], op[2]])
    k += 1
  out

# Called after the instruction that defines vector `id`: hand its lanes to the uses that came before it.
-> ll_define_forward_lanes(fn_ir, blk, id)
  fwd = fn_ir.vec_forward[id]
  return nil if fwd == nil
  lanes = fn_ir.vec_lanes[id]
  return nil if lanes == nil || lanes == fwd
  ll_vec_unsupported(fn_ir, "operand") if lanes.size() != fwd.size()
  k = 0
  while k < fwd.size()
    fid = fwd[k][1]
    ins = LLInst.new(:copy, fid, fn_ir.val_tys[fid])
    ins.k0 = lanes[k][0]; ins.v0 = lanes[k][1]
    blk.insts.push(ins)
    k += 1
  fn_ir.vec_forward[id] = nil
  nil

# The operand of a vector intrinsic that must itself be a vector, as [vector type, lanes].
-> ll_vec_intrinsic_arg(fn_ir, mod_info, intr, aitems, i)
  va = i < aitems.size() ? ll_split_vec_typed_arg(aitems[i]) : nil
  ll_vec_unsupported(fn_ir, "intrinsic llvm." + intr) if va == nil
  [va[0], ll_resolve_vec_val(fn_ir, mod_info, va[0], va[1])]

# Reinterpret the lanes of one vector as `d_cnt` lanes of type `d_ety`, through a stack buffer.
-> ll_emit_bitcast_lanes(fn_ir, blk, s_lanes, s_ety, s_esz, d_cnt, d_ety, d_esz)
  if s_ety == LLTY_I1 || d_ety == LLTY_I1 || s_lanes.size() * s_esz != d_cnt * d_esz
    ll_vec_unsupported(fn_ir, "bitcast")
  base_id = fn_ir.alloc_anon_val(LLTY_PTR)
  ai = LLInst.new(:alloca, base_id, LLTY_PTR)
  ai.v0 = fn_ir.reserve_alloca(((d_cnt * d_esz + 7) / 8) * 8, 8)
  blk.insts.push(ai)
  k = 0
  while k < s_lanes.size()
    si = LLInst.new(:store, -1, s_ety)
    si.k0 = s_lanes[k][0]; si.v0 = s_lanes[k][1]
    si.k1 = LLOP_VAL; si.v1 = ll_emit_lane_ptr(fn_ir, blk, LLOP_VAL, base_id, k * s_esz)
    blk.insts.push(si)
    k += 1
  out = []
  k = 0
  while k < d_cnt
    ptr = ll_emit_lane_ptr(fn_ir, blk, LLOP_VAL, base_id, k * d_esz)
    ld_id = fn_ir.alloc_anon_val(d_ety)
    li = LLInst.new(:load, ld_id, d_ety)
    li.k0 = LLOP_VAL; li.v0 = ptr
    blk.insts.push(li)
    out.push([LLOP_VAL, ld_id])
    k += 1
  out

-> ll_emit_lane_ptr(fn_ir, blk, kind, base, off)
  return base if off == 0
  id = fn_ir.alloc_anon_val(LLTY_PTR)
  gi = LLInst.new(:gep, id, LLTY_PTR)
  gi.k0 = kind; gi.v0 = base; gi.v1 = off
  blk.insts.push(gi)
  id

# The second operand of a scalar comparison or arithmetic instruction `op`. An i2 or i4 (a bit per lane, from
# `bitcast <4 x i1>`) sits zero-extended in a byte, so only what gives the same answer there is allowed.
-> ll_parse_narrow_rhs(fn_ir, mod_info, op, parts, ty)
  t = parts[0].strip()
  bits = ty == LLTY_I8 && t.size() > 3 ? ll_narrow_bits(t.slice(0, 2)) : 0
  return ll_parse_operand(fn_ir, mod_info, parts[1], ty) if bits == 0
  if !(op in ("icmp eq" "icmp ne" "icmp ult" "icmp ule" "icmp ugt" "icmp uge" "and" "or" "xor" "lshr" "udiv" "urem"))
    raise "Cinder: unsupported " + op + " on i" + bits.to_s() + " in " + fn_ir.name
  rhs = ll_parse_operand(fn_ir, mod_info, parts[1], ty)
  rhs[0] == LLOP_IMM ? [LLOP_IMM, rhs[1] & ((1 << bits) - 1)] : rhs

-> ll_emit_copy(fn_ir, blk, dst_id, ty, op)
  fn_ir.val_tys[dst_id] = ty
  ins = LLInst.new(:copy, dst_id, ty)
  ins.k0 = op[0]; ins.v0 = op[1]
  blk.insts.push(ins)
  nil

# Drop the fast-math flags in front of an instruction's type or predicate.
-> ll_strip_fast_math(rest)
  t = rest
  while true
    sp = t.index(" ")
    return t if sp == nil || !(t.slice(0, sp) in ("fast" "nnan" "ninf" "nsz" "arcp" "contract" "afn" "reassoc"))
    t = t.slice(sp + 1, t.size() - sp - 1).strip()

-> ll_emit_bin_val(fn_ir, blk, op_sym, ty, a_op, b_op)
  did = fn_ir.alloc_anon_val(ty)
  ins = LLInst.new(op_sym, did, ty)
  ins.k0 = a_op[0]; ins.v0 = a_op[1]
  ins.k1 = b_op[0]; ins.v1 = b_op[1]
  blk.insts.push(ins)
  [LLOP_VAL, did]

-> ll_emit_cast_val(fn_ir, blk, op_sym, dst_ty, src_ty, a_op)
  did = fn_ir.alloc_anon_val(dst_ty)
  ins = LLInst.new(op_sym, did, dst_ty)
  ins.ty2 = src_ty
  ins.k0 = a_op[0]; ins.v0 = a_op[1]
  blk.insts.push(ins)
  [LLOP_VAL, did]

# `llvm.fptosi.sat.i64.*` and `llvm.fptoui.sat.i64.*` are the plain casts here:
# those already stop at the limits of the type and give 0 for NaN, by the
# instruction itself on ARM64 and by ll_x64.w on x86-64.
-> ll_sat_cast_op(intr)
  if intr == "fptosi.sat.i64.f64" || intr == "fptosi.sat.i64.f32"
    return :fptosi
  if intr == "fptoui.sat.i64.f64" || intr == "fptoui.sat.i64.f32"
    return :fptoui
  nil

-> ll_intrinsic_inst(dst_id, ret_ty, intr, c_args)
  cast_op = ll_sat_cast_op(intr)
  if cast_op != nil
    ins = LLInst.new(cast_op, dst_id, ret_ty)
    ins.ty2 = c_args[0][0]
    ins.k0 = c_args[0][1]; ins.v0 = c_args[0][2]
    return ins
  ins = LLInst.new(:intrinsic, dst_id, ret_ty)
  ins.pred = intr
  ins.extra = c_args
  ins

-> ll_emit_icmp_val(fn_ir, blk, pred_sym, ty, a_op, b_op)
  did = fn_ir.alloc_anon_val(LLTY_I1)
  ins = LLInst.new(:icmp, did, ty)
  ins.pred = pred_sym
  ins.k0 = a_op[0]; ins.v0 = a_op[1]
  ins.k1 = b_op[0]; ins.v1 = b_op[1]
  blk.insts.push(ins)
  [LLOP_VAL, did]

-> ll_emit_select_val(fn_ir, blk, ty, c_op, t_op, f_op)
  did = fn_ir.alloc_anon_val(ty)
  ins = LLInst.new(:select, did, ty)
  ins.k0 = c_op[0]; ins.v0 = c_op[1]
  ins.k1 = t_op[0]; ins.v1 = t_op[1]
  ins.k2 = f_op[0]; ins.v2 = f_op[1]
  blk.insts.push(ins)
  [LLOP_VAL, did]

-> ll_lower_vec_intrinsic(fn_ir, mod_info, cur_blk, dst_id, c_ret_s, intr, aitems)
  if intr.starts_with?("vector.reduce.")
    dot_v = intr.index(".v", 14)
    rop = dot_v != nil ? intr.slice(14, dot_v - 14) : ""
    va = ll_vec_intrinsic_arg(fn_ir, mod_info, intr, aitems, 0)
    ety = va[0][1]
    lanes = va[1]
    bitwise = rop in ("and" "or" "xor")
    min_max = rop in ("umin" "umax" "smin" "smax")
    if !(ety == LLTY_I1 && bitwise) && !(ety >= LLTY_I8 && ety <= LLTY_I64 && (bitwise || min_max || rop == "add" || rop == "mul"))
      ll_vec_unsupported(fn_ir, "intrinsic llvm." + intr)
    p_sym = rop == "umin" ? :ult : (rop == "umax" ? :ugt : (rop == "smin" ? :slt : :sgt))
    acc = lanes[0]
    k = 1
    while k < lanes.size()
      if min_max
        ck = ll_emit_icmp_val(fn_ir, cur_blk, p_sym, ety, acc, lanes[k])
        acc = ll_emit_select_val(fn_ir, cur_blk, ety, ck, acc, lanes[k])
      else
        acc = ll_emit_bin_val(fn_ir, cur_blk, rop.to_sym(), ety, acc, lanes[k])
      k += 1
    ll_emit_copy(fn_ir, cur_blk, dst_id, ety, acc)
    return nil
  if intr == "aarch64.neon.tbl1.v16i8" || intr == "aarch64.neon.tbl2.v16i8"
    is_tbl2 = intr == "aarch64.neon.tbl2.v16i8"
    tbl_len = is_tbl2 ? 32 : 16
    t0 = ll_vec_intrinsic_arg(fn_ir, mod_info, intr, aitems, 0)[1]
    t1 = is_tbl2 ? ll_vec_intrinsic_arg(fn_ir, mod_info, intr, aitems, 1)[1] : nil
    idx_lanes = ll_vec_intrinsic_arg(fn_ir, mod_info, intr, aitems, is_tbl2 ? 2 : 1)[1]
    off = fn_ir.reserve_alloca(tbl_len, 8)
    base_id = fn_ir.alloc_anon_val(LLTY_PTR)
    ai_ins = LLInst.new(:alloca, base_id, LLTY_PTR)
    ai_ins.v0 = off
    cur_blk.insts.push(ai_ins)
    k = 0
    while k < 16
      pk = base_id
      if k > 0
        pk = fn_ir.alloc_anon_val(LLTY_PTR)
        gi = LLInst.new(:gep, pk, LLTY_PTR); gi.k0 = LLOP_VAL; gi.v0 = base_id; gi.v1 = k
        cur_blk.insts.push(gi)
      si = LLInst.new(:store, -1, LLTY_I8); si.k0 = t0[k][0]; si.v0 = t0[k][1]; si.k1 = LLOP_VAL; si.v1 = pk
      cur_blk.insts.push(si)
      if is_tbl2
        pk2 = fn_ir.alloc_anon_val(LLTY_PTR)
        gi2 = LLInst.new(:gep, pk2, LLTY_PTR); gi2.k0 = LLOP_VAL; gi2.v0 = base_id; gi2.v1 = 16 + k
        cur_blk.insts.push(gi2)
        si2 = LLInst.new(:store, -1, LLTY_I8); si2.k0 = t1[k][0]; si2.v0 = t1[k][1]; si2.k1 = LLOP_VAL; si2.v1 = pk2
        cur_blk.insts.push(si2)
      k += 1
    out_lanes = []
    k = 0
    while k < 16
      u = ll_emit_cast_val(fn_ir, cur_blk, :zext, LLTY_I64, LLTY_I8, idx_lanes[k])
      in_b = ll_emit_icmp_val(fn_ir, cur_blk, :ult, LLTY_I64, u, [LLOP_IMM, tbl_len])
      su = ll_emit_select_val(fn_ir, cur_blk, LLTY_I64, in_b, u, [LLOP_IMM, 0])
      ep_id = fn_ir.alloc_anon_val(LLTY_PTR)
      ge = LLInst.new(:gep, ep_id, LLTY_PTR); ge.k0 = LLOP_VAL; ge.v0 = base_id; ge.v1 = 0; ge.extra = [[su[0], su[1], 1]]
      cur_blk.insts.push(ge)
      ld_id = fn_ir.alloc_anon_val(LLTY_I8)
      ld = LLInst.new(:load, ld_id, LLTY_I8); ld.k0 = LLOP_VAL; ld.v0 = ep_id
      cur_blk.insts.push(ld)
      out_lanes.push(ll_emit_select_val(fn_ir, cur_blk, LLTY_I8, in_b, [LLOP_VAL, ld_id], [LLOP_IMM, 0]))
      k += 1
    fn_ir.vec_lanes[dst_id] = out_lanes
    return nil
  if intr.starts_with?("ctpop.v")
    va0 = ll_vec_intrinsic_arg(fn_ir, mod_info, intr, aitems, 0)
    lanes0 = va0[1]
    cnt = va0[0][0]; ety = va0[0][1]
    ll_vec_unsupported(fn_ir, "intrinsic llvm." + intr) if ety < LLTY_I8 || ety > LLTY_I64
    out_lanes = []
    k = 0
    while k < cnt
      zu = ety == LLTY_I64 ? lanes0[k] : ll_emit_cast_val(fn_ir, cur_blk, :zext, LLTY_I64, ety, lanes0[k])
      pid = fn_ir.alloc_anon_val(LLTY_I64)
      pi = LLInst.new(:intrinsic, pid, LLTY_I64); pi.pred = "ctpop.i64"; pi.extra = [[LLTY_I64, zu[0], zu[1]]]
      cur_blk.insts.push(pi)
      rk = ety == LLTY_I64 ? [LLOP_VAL, pid] : ll_emit_cast_val(fn_ir, cur_blk, :trunc, ety, LLTY_I64, [LLOP_VAL, pid])
      out_lanes.push(rk)
      k += 1
    fn_ir.vec_lanes[dst_id] = out_lanes
    return nil
  if intr.starts_with?("abs.v")
    va0 = ll_vec_intrinsic_arg(fn_ir, mod_info, intr, aitems, 0)
    lanes0 = va0[1]
    cnt = va0[0][0]; ety = va0[0][1]
    ll_vec_unsupported(fn_ir, "intrinsic llvm." + intr) if ety < LLTY_I8 || ety > LLTY_I64
    out_lanes = []
    k = 0
    while k < cnt
      neg = ll_emit_bin_val(fn_ir, cur_blk, :sub, ety, [LLOP_IMM, 0], lanes0[k])
      lt0 = ll_emit_icmp_val(fn_ir, cur_blk, :slt, ety, lanes0[k], [LLOP_IMM, 0])
      out_lanes.push(ll_emit_select_val(fn_ir, cur_blk, ety, lt0, neg, lanes0[k]))
      k += 1
    fn_ir.vec_lanes[dst_id] = out_lanes
    return nil
  if intr.starts_with?("smin.v") || intr.starts_with?("smax.v") || intr.starts_with?("umin.v") || intr.starts_with?("umax.v")
    va0 = ll_vec_intrinsic_arg(fn_ir, mod_info, intr, aitems, 0)
    lanes0 = va0[1]
    lanes1 = ll_vec_intrinsic_arg(fn_ir, mod_info, intr, aitems, 1)[1]
    cnt = va0[0][0]; ety = va0[0][1]
    ll_vec_unsupported(fn_ir, "intrinsic llvm." + intr) if ety < LLTY_I8 || ety > LLTY_I64
    p_sym = intr.starts_with?("smin.") ? :slt : (intr.starts_with?("smax.") ? :sgt : (intr.starts_with?("umin.") ? :ult : :ugt))
    out_lanes = []
    k = 0
    while k < cnt
      ck = ll_emit_icmp_val(fn_ir, cur_blk, p_sym, ety, lanes0[k], lanes1[k])
      out_lanes.push(ll_emit_select_val(fn_ir, cur_blk, ety, ck, lanes0[k], lanes1[k]))
      k += 1
    fn_ir.vec_lanes[dst_id] = out_lanes
    return nil
  if intr.starts_with?("sadd.sat.v") || intr.starts_with?("ssub.sat.v") || intr.starts_with?("uadd.sat.v") || intr.starts_with?("usub.sat.v")
    va0 = ll_vec_intrinsic_arg(fn_ir, mod_info, intr, aitems, 0)
    lanes0 = va0[1]
    lanes1 = ll_vec_intrinsic_arg(fn_ir, mod_info, intr, aitems, 1)[1]
    cnt = va0[0][0]; ety = va0[0][1]
    ll_vec_unsupported(fn_ir, "intrinsic llvm." + intr) if ety < LLTY_I8 || ety > LLTY_I64
    # The 64-bit intermediate below holds every narrower sum, and an unsigned difference of any width.
    ll_vec_unsupported(fn_ir, "intrinsic llvm." + intr) if ety == LLTY_I64 && !intr.starts_with?("usub.")
    out_lanes = []
    if intr.starts_with?("s")
      lo = ety == LLTY_I8 ? -128 : (ety == LLTY_I16 ? -32768 : -2147483648)
      hi = ety == LLTY_I8 ? 127 : (ety == LLTY_I16 ? 32767 : 2147483647)
      bop = intr.starts_with?("sadd.") ? :add : :sub
      k = 0
      while k < cnt
        sa = ll_emit_cast_val(fn_ir, cur_blk, :sext, LLTY_I64, ety, lanes0[k])
        sb = ll_emit_cast_val(fn_ir, cur_blk, :sext, LLTY_I64, ety, lanes1[k])
        sm = ll_emit_bin_val(fn_ir, cur_blk, bop, LLTY_I64, sa, sb)
        c1 = ll_emit_icmp_val(fn_ir, cur_blk, :slt, LLTY_I64, sm, [LLOP_IMM, lo])
        t1 = ll_emit_select_val(fn_ir, cur_blk, LLTY_I64, c1, [LLOP_IMM, lo], sm)
        c2 = ll_emit_icmp_val(fn_ir, cur_blk, :sgt, LLTY_I64, t1, [LLOP_IMM, hi])
        t2 = ll_emit_select_val(fn_ir, cur_blk, LLTY_I64, c2, [LLOP_IMM, hi], t1)
        out_lanes.push(ll_emit_cast_val(fn_ir, cur_blk, :trunc, ety, LLTY_I64, t2))
        k += 1
    else
      hi = ety == LLTY_I8 ? 255 : (ety == LLTY_I16 ? 65535 : 4294967295)
      is_uadd = intr.starts_with?("uadd.")
      k = 0
      while k < cnt
        ua = ll_emit_cast_val(fn_ir, cur_blk, :zext, LLTY_I64, ety, lanes0[k])
        ub = ll_emit_cast_val(fn_ir, cur_blk, :zext, LLTY_I64, ety, lanes1[k])
        t1 = nil
        if is_uadd
          sm = ll_emit_bin_val(fn_ir, cur_blk, :add, LLTY_I64, ua, ub)
          c1 = ll_emit_icmp_val(fn_ir, cur_blk, :ugt, LLTY_I64, sm, [LLOP_IMM, hi])
          t1 = ll_emit_select_val(fn_ir, cur_blk, LLTY_I64, c1, [LLOP_IMM, hi], sm)
        else
          df = ll_emit_bin_val(fn_ir, cur_blk, :sub, LLTY_I64, ua, ub)
          c1 = ll_emit_icmp_val(fn_ir, cur_blk, :ult, LLTY_I64, ua, ub)
          t1 = ll_emit_select_val(fn_ir, cur_blk, LLTY_I64, c1, [LLOP_IMM, 0], df)
        out_lanes.push(ll_emit_cast_val(fn_ir, cur_blk, :trunc, ety, LLTY_I64, t1))
        k += 1
    fn_ir.vec_lanes[dst_id] = out_lanes
    return nil
  if intr.starts_with?("fptosi.sat.v") || intr.starts_with?("fptoui.sat.v")
    r_vinfo = ll_parse_vec_type(c_ret_s)
    va0 = ll_vec_intrinsic_arg(fn_ir, mod_info, intr, aitems, 0)
    lanes0 = va0[1]
    cnt = r_vinfo[0]; d_ety = r_vinfo[1]; s_ety = va0[0][1]
    if (d_ety != LLTY_I32 && d_ety != LLTY_I64) || (s_ety != LLTY_F32 && s_ety != LLTY_F64)
      ll_vec_unsupported(fn_ir, "intrinsic llvm." + intr)
    p_pre = intr.starts_with?("fptosi.") ? "fptosi.sat." : "fptoui.sat."
    i_suf = d_ety == LLTY_I32 ? "i32." : "i64."
    f_suf = s_ety == LLTY_F32 ? "f32" : "f64"
    sc_intr = p_pre + i_suf + f_suf
    out_lanes = []
    k = 0
    while k < cnt
      did = fn_ir.alloc_anon_val(d_ety)
      ins = LLInst.new(:intrinsic, did, d_ety)
      ins.pred = sc_intr
      ins.extra = [[s_ety, lanes0[k][0], lanes0[k][1]]]
      cur_blk.insts.push(ins)
      out_lanes.push([LLOP_VAL, did])
      k += 1
    fn_ir.vec_lanes[dst_id] = out_lanes
    return nil
  # Every other vector intrinsic is a floating-point function applied to each lane.
  r_vinfo = ll_parse_vec_type(c_ret_s)
  dot_v = intr.index(".v")
  base_nm = dot_v != nil ? intr.slice(0, dot_v) : intr
  if r_vinfo == nil || (r_vinfo[1] != LLTY_F32 && r_vinfo[1] != LLTY_F64) || !(base_nm in ("sqrt" "fabs" "floor" "ceil" "trunc" "rint" "nearbyint" "round" "roundeven" "sin" "cos" "tan" "exp" "exp2" "log" "log2" "log10" "pow" "minnum" "maxnum" "minimum" "maximum" "copysign" "fma" "fmuladd"))
    ll_vec_unsupported(fn_ir, "intrinsic llvm." + intr)
  cnt = r_vinfo[0]; ety = r_vinfo[1]
  sc_intr = base_nm + (ety == LLTY_F32 ? ".f32" : ".f64")
  arg_lanes = []
  ai = 0
  while ai < aitems.size()
    va = ll_vec_intrinsic_arg(fn_ir, mod_info, intr, aitems, ai)
    ll_vec_unsupported(fn_ir, "intrinsic llvm." + intr) if va[0][0] != cnt || va[0][1] != ety
    arg_lanes.push(va[1])
    ai += 1
  out_lanes = []
  k = 0
  while k < cnt
    did = fn_ir.alloc_anon_val(ety)
    ins = LLInst.new(:intrinsic, did, ety)
    ins.pred = sc_intr
    ex = []
    ai = 0
    while ai < arg_lanes.size()
      ex.push([ety, arg_lanes[ai][k][0], arg_lanes[ai][k][1]])
      ai += 1
    ins.extra = ex
    cur_blk.insts.push(ins)
    out_lanes.push([LLOP_VAL, did])
    k += 1
  fn_ir.vec_lanes[dst_id] = out_lanes
  nil

# A `switch` instruction's cases, read from one stretch of its case list ("i64 1, label %a  i64 2, label %b": any number,
# or none) as [value, block id] pairs.
-> ll_parse_switch_cases(text, fn_ir, mod_info)
  cases = []
  t = text.strip()
  while t != ""
    ci = t.index(", label ")
    break if ci == nil
    cv_op = ll_parse_typed_operand(fn_ir, mod_info, t.slice(0, ci).strip())
    r = t.slice(ci + 8, cinder_blen(t) - ci - 8).strip()
    sp = ll_index_outside_quotes(r, 32, 0)
    nm = sp < 0 ? r : r.slice(0, sp)
    cases.push([cv_op[2], fn_ir.get_block(ll_clean_sym(nm))])
    t = sp < 0 ? "" : r.slice(sp + 1, cinder_blen(r) - sp - 1).strip()
  cases

# ---- Byte-level scanner for the common instruction forms ----
#
# Most lines of a function body are one of a dozen plain shapes (`%x = load i64, ptr %p, align 8`,
# `call void @f(i64 %a, ptr @g)`, `br i1 %c, label %t, label %f`, ...). `ll_scan_line` recognises those
# straight from the module's bytes, without building a substring per token, and records where the names and
# literals are; `ll_parse_function_text` then builds the instruction with the same `get_val` / `get_block` /
# `intern_sym` calls, in the same order, as the general string-based code below it would make for that line.
# Anything else (quoted names, attributes, aggregate or vector types, constant expressions, PHIs, switches,
# floating-point operators, ...) is reported as class 0 and takes the general code, so a line parses to the
# same instruction on either path. `CINDER_FAST_PARSE=0` sends every line through the general code.
#
# `LL_SC` slots written by the scanner:
#   0, 1   content start / end of the line (leading and trailing whitespace, `; comment` and `, !metadata` cut)
#   3, 4   start / length of the `%dst` name (length 0: none), or of a label's name
#   5      class of the line (LLSC_*), 0 when the general code must parse it
#   6, 7   class-specific numbers (type tag, stride, operator index, argument count, ...)
#   8..12, 16..20, 24..28   operands A, B, C: type tag, kind (LLOP_VAL / LLOP_IMM / LLOP_SYM), start and length
#          of the name or literal, and 1 for a symbol named `.ic` / `.ic.m...`
#   32..35 start / length of the one or two block names of a `br`
#   36, 37 call: 1 for an `@llvm.` callee; 1 for a callee whose name ends in `setjmp`
# `LL_CA` holds a call's arguments, 8 slots each, laid out like an operand.

LL_SC = i64[48]
LL_CA = i64[768]
LL_FAST_PARSE = env("CINDER_FAST_PARSE") != "0"

LLSC_LABEL = 1
LLSC_CALL = 2
LLSC_LOAD = 3
LLSC_STORE = 4
LLSC_GEP = 5
LLSC_BR = 6
LLSC_COND_BR = 7
LLSC_ICMP = 8
LLSC_BINOP = 9
LLSC_CAST = 10
LLSC_ALLOCA = 11
LLSC_RET_VOID = 12
LLSC_RET = 13
LLSC_SELECT = 14
LLSC_UNREACHABLE = 15

# Operators by the index `ll_op_code` gives them (20 + index for the binary ones, 40 + index for the casts).
LL_BINOP_SYMS = [:add, :sub, :mul, :and, :or, :xor, :shl, :lshr, :ashr, :sdiv, :udiv, :srem, :urem]
LL_CAST_SYMS = [:sext, :zext, :trunc, :inttoptr, :ptrtoint, :bitcast, :sitofp, :uitofp, :fptosi, :fptoui, :fptrunc, :fpext]
LL_ICMP_PRED_SYMS = [:eq, :ne, :ugt, :uge, :ult, :ule, :sgt, :sge, :slt, :sle]

# Up to five bytes at `i` (of the `n` there) as one little-endian number: how the scanner compares keywords.
-> ll_pack5(p, i, n) (i64 i64 i64) i64
  v = ll_load_u8_raw(p, i)
  return v if n < 2
  v = v | (ll_load_u8_raw(p, i + 1) << 8)
  return v if n < 3
  v = v | (ll_load_u8_raw(p, i + 2) << 16)
  return v if n < 4
  v = v | (ll_load_u8_raw(p, i + 3) << 24)
  return v if n < 5
  v | (ll_load_u8_raw(p, i + 4) << 32)

# End of the run of unquoted-identifier bytes (`A-Z a-z 0-9 . _ $ -`) starting at `i`.
-> ll_ident_end(p, i, e) (i64 i64 i64) i64
  while i < e
    b = ll_load_u8_raw(p, i)
    break if !((b >= 97 && b <= 122) || (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || b == 46 || b == 95 || b == 36 || b == 45)
    i += 1
  i

# End of the run of `a-z` bytes starting at `i`.
-> ll_lower_end(p, i, e) (i64 i64 i64) i64
  while i < e
    b = ll_load_u8_raw(p, i)
    break if b < 97 || b > 122
    i += 1
  i

# End of the run of `a-z 0-9` bytes starting at `i` (a scalar type's spelling).
-> ll_ty_run_end(p, i, e) (i64 i64 i64) i64
  while i < e
    b = ll_load_u8_raw(p, i)
    break if !((b >= 97 && b <= 122) || (b >= 48 && b <= 57))
    i += 1
  i

-> ll_skip_spaces(p, i, e) (i64 i64 i64) i64
  while i < e && ll_load_u8_raw(p, i) == 32
    i += 1
  i

# Type tag (as `ll_type_tag`) of the scalar type spelled by the `n` bytes at `i`, or -1000 for any other spelling.
-> ll_simple_ty_tag(p, i, n) (i64 i64 i64) i64
  return -1000 if n < 2 || n > 6
  c = ll_pack5(p, i, n)
  if n == 3
    return 64 if c == 3421801       # i64
    return 65 if c == 7500912       # ptr
    return 32 if c == 3289961       # i32
    return 16 if c == 3551593       # i16
    return -1000
  if n == 2
    return 1 if c == 12649          # i1
    return 8 if c == 14441          # i8
    return -1000                    # also i4 and i2, which need the general parser's checks
  if n == 6
    return -64 if c == 465508331364 && ll_load_u8_raw(p, i + 5) == 101    # double
    return -1000
  if n == 5
    return -32 if c == 499850898534     # float
    return -1000
  return 0 if c == 1684631414       # void
  return 128 if c == 942813545      # i128
  return -16 if c == 1718378856     # half
  -1000

# Byte size (as `ll_type_size_align`) of a scalar type by its tag.
-> ll_simple_ty_size(tag) (i64) i64
  return 8 if tag == 64 || tag == 65 || tag == -64 || tag == 0
  return 1 if tag == 8 || tag == 1
  return 4 if tag == 32 || tag == -32
  return 2 if tag == 16 || tag == -16
  16

# Instruction keyword spelled by the `n` lowercase bytes at `i`: 1 call, 2 load, 3 store, 4 getelementptr,
# 5 br, 6 icmp, 7 alloca, 8 ret, 9 select, 10 unreachable, 11 tail / notail / musttail, 20 + k for
# LL_BINOP_SYMS[k], 40 + k for LL_CAST_SYMS[k], 0 for anything else.
-> ll_op_code(p, i, n) (i64 i64 i64) i64
  return 0 if n < 2 || n > 13
  c = ll_pack5(p, i, n)
  if n == 4
    return 1 if c == 1819042147     # call
    return 2 if c == 1684107116     # load
    return 6 if c == 1886217065     # icmp
    return 27 if c == 1919447916    # lshr
    return 28 if c == 1919447905    # ashr
    return 29 if c == 1986618483    # sdiv
    return 30 if c == 1986618485    # udiv
    return 31 if c == 1835364979    # srem
    return 32 if c == 1835364981    # urem
    return 40 if c == 1954047347    # sext
    return 41 if c == 1954047354    # zext
    return 11 if c == 1818845556    # tail
    return 0
  if n == 3
    return 20 if c == 6579297       # add
    return 21 if c == 6452595       # sub
    return 22 if c == 7107949       # mul
    return 23 if c == 6581857       # and
    return 25 if c == 7499640       # xor
    return 26 if c == 7104627       # shl
    return 8 if c == 7628146        # ret
    return 0
  if n == 2
    return 24 if c == 29295         # or
    return 5 if c == 29282          # br
    return 0
  if n == 5
    return 3 if c == 435711603827   # store
    return 42 if c == 427054953076  # trunc
    return 51 if c == 500236120166  # fpext
    return 0
  d = ll_pack5(p, i + 5, n - 5)
  if n == 13
    return 4 if c == 465558594919 && d == 500068347237 && ll_pack5(p, i + 10, 3) == 7500912    # getelementptr
    return 0
  if n == 6
    return 7 if c == 427071138913 && d == 97      # alloca
    return 9 if c == 426903364979 && d == 116     # select
    return 46 if c == 439956564339 && d == 112    # sitofp
    return 47 if c == 439956564341 && d == 112    # uitofp
    return 48 if c == 495791140966 && d == 105    # fptosi
    return 49 if c == 504381075558 && d == 105    # fptoui
    return 11 if c == 452606586734 && d == 108    # notail
    return 0
  if n == 8
    return 43 if c == 478695157353 && d == 7500912    # inttoptr
    return 44 if c == 474215314544 && d == 7630441    # ptrtoint
    return 11 if c == 500169930093 && d == 7104865    # musttail
    return 0
  if n == 7
    return 45 if c == 418280401250 && d == 29811      # bitcast
    return 50 if c == 504431407206 && d == 25454      # fptrunc
    return 0
  if n == 11
    return 10 if c == 418313825909 && d == 465507018851 && ll_load_u8_raw(p, i + 10) == 101    # unreachable
  0

# Index in LL_ICMP_PRED_SYMS of the predicate spelled by the `n` bytes at `i`, or -1.
-> ll_icmp_pred_code(p, i, n) (i64 i64 i64) i64
  return -1 if n < 2 || n > 3
  c = ll_pack5(p, i, n)
  if n == 2
    return 0 if c == 29029          # eq
    return 1 if c == 25966          # ne
    return -1
  return 2 if c == 7628661          # ugt
  return 3 if c == 6645621          # uge
  return 4 if c == 7629941          # ult
  return 5 if c == 6646901          # ule
  return 6 if c == 7628659          # sgt
  return 7 if c == 6645619          # sge
  return 8 if c == 7629939          # slt
  return 9 if c == 6646899          # sle
  -1

# The value at `i`: `%name` or `@name` (unquoted), or a literal running to the next space or comma. Fills
# out[o + 1 .. o + 4] and returns the position after it, or -1 for anything else.
-> ll_scan_value(out, o, p, i, e) (i64[] i64 i64 i64 i64) i64
  return -1 if i >= e
  b = ll_load_u8_raw(p, i)
  if b == 37 || b == 64
    j = ll_ident_end(p, i + 1, e)
    n = j - i - 1
    return -1 if n == 0
    icf = 0
    if b == 64 && n >= 3 && ll_pack5(p, i + 1, 3) == 6514990      # .ic
      if n == 3
        icf = 1
      elsif n >= 5 && ll_load_u8_raw(p, i + 4) == 46 && ll_load_u8_raw(p, i + 5) == 109    # .ic.m
        icf = 1
    out[o + 1] = b == 37 ? 1 : 3
    out[o + 2] = i + 1
    out[o + 3] = n
    out[o + 4] = icf
    return j
  j = i
  while j < e
    c = ll_load_u8_raw(p, j)
    break if c == 32 || c == 44
    return -1 if !((c >= 48 && c <= 57) || (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 45 || c == 46 || c == 43)
    j += 1
  return -1 if j == i
  out[o + 1] = 2
  out[o + 2] = i
  out[o + 3] = j - i
  out[o + 4] = 0
  j

# `<scalar type> <value>` at `i`: the type's tag in out[o], the value as `ll_scan_value`; the position after
# it, or -1.
-> ll_scan_typed(out, o, p, i, e) (i64[] i64 i64 i64 i64) i64
  j = ll_ty_run_end(p, i, e)
  return -1 if j >= e || ll_load_u8_raw(p, j) != 32
  tag = ll_simple_ty_tag(p, i, j - i)
  return -1 if tag == -1000
  out[o] = tag
  ll_scan_value(out, o, p, j + 1, e)

# `, label %name` at `i` (the comma first): the name's start and length in out[o], out[o + 1]; the position
# after it, or -1.
-> ll_scan_label_ref(out, o, p, i, e) (i64[] i64 i64 i64 i64) i64
  return -1 if i >= e || ll_load_u8_raw(p, i) != 44
  i = ll_skip_spaces(p, i + 1, e)
  return -1 if i + 7 >= e || ll_pack5(p, i, 5) != 465557414252 || ll_load_u8_raw(p, i + 5) != 32 || ll_load_u8_raw(p, i + 6) != 37    # `label %`
  j = ll_ident_end(p, i + 7, e)
  return -1 if j == i + 7
  out[o] = i + 7
  out[o + 1] = j - i - 7
  j

# After a value at `k`: a comma, then spaces. The position of what follows, or -1 without the comma.
-> ll_after_comma(p, k, e) (i64 i64 i64) i64
  return -1 if k < 0 || k >= e || ll_load_u8_raw(p, k) != 44
  ll_skip_spaces(p, k + 1, e)

# Class of the instruction or label in `[s, e)` (a line's content, without quotes), filling `out` / `ca` as
# described above; 0 when the general parser must take the line.
-> ll_scan_inst(out, ca, p, s, e) (i64[] i64[] i64 i64 i64) i64
  out[4] = 0
  i = s
  b0 = ll_load_u8_raw(p, i)
  if ll_load_u8_raw(p, e - 1) == 58
    # `name:`
    j = ll_ident_end(p, s, e - 1)
    return 0 if j != e - 1 || j == s
    out[3] = s
    out[4] = j - s
    return 1
  has_dst = 0
  if b0 == 37
    j = ll_ident_end(p, i + 1, e)
    return 0 if j == i + 1 || j + 3 >= e
    return 0 if ll_load_u8_raw(p, j) != 32 || ll_load_u8_raw(p, j + 1) != 61 || ll_load_u8_raw(p, j + 2) != 32
    out[3] = i + 1
    out[4] = j - i - 1
    has_dst = 1
    i = ll_skip_spaces(p, j + 3, e)
  j = ll_lower_end(p, i, e)
  return 0 if j == i || (j < e && ll_load_u8_raw(p, j) != 32)
  opc = ll_op_code(p, i, j - i)
  if opc == 11
    i = ll_skip_spaces(p, j, e)
    j = ll_lower_end(p, i, e)
    return 0 if j == i || (j < e && ll_load_u8_raw(p, j) != 32)
    opc = ll_op_code(p, i, j - i)
    return 0 if opc == 11
  return 0 if opc == 0
  r = ll_skip_spaces(p, j, e)

  if opc == 1
    # call [preserve_mostcc] <ty> @callee|%callee(<ty> <value>, ...) [attributes]
    if r + 16 < e && ll_pack5(p, r, 5) == 435727725168 && ll_pack5(p, r + 5, 5) == 469751920242 && ll_pack5(p, r + 10, 5) == 426870338415 && ll_load_u8_raw(p, r + 15) == 32
      r = ll_skip_spaces(p, r + 16, e)
    t = ll_ty_run_end(p, r, e)
    return 0 if t >= e || ll_load_u8_raw(p, t) != 32
    tag = ll_simple_ty_tag(p, r, t - r)
    return 0 if tag == -1000
    out[6] = tag
    k = ll_scan_value(out, 8, p, t + 1, e)
    return 0 if k < 0 || k >= e || ll_load_u8_raw(p, k) != 40 || out[9] == 2
    nm = out[10]
    nn = out[11]
    out[36] = 0
    out[37] = 0
    if out[9] == 3
      out[36] = 1 if nn >= 5 && ll_pack5(p, nm, 5) == 199404973164                                              # llvm.
      out[37] = 1 if nn >= 6 && ll_pack5(p, nm + nn - 6, 5) == 469937448307 && ll_load_u8_raw(p, nm + nn - 1) == 112    # ...setjmp
    # The argument list ends at the first `)`; a nested bracket of any kind is not a plain argument.
    a = k + 1
    rp = a
    while rp < e
      c = ll_load_u8_raw(p, rp)
      break if c == 41
      return 0 if c == 40 || c == 91 || c == 123 || c == 60
      rp += 1
    return 0 if rp >= e
    na = 0
    k = ll_skip_spaces(p, a, rp)
    while k < rp
      return 0 if na >= 96
      k = ll_scan_typed(ca, na * 8, p, k, rp)
      return 0 if k < 0
      na += 1
      k = ll_skip_spaces(p, k, rp)
      if k < rp
        return 0 if ll_load_u8_raw(p, k) != 44
        k = ll_skip_spaces(p, k + 1, rp)
        return 0 if k >= rp
    out[7] = na
    return 2

  if opc == 2
    # %x = load <ty>, <ty> <ptr>[, align N]
    return 0 if has_dst == 0
    t = ll_ty_run_end(p, r, e)
    tag = ll_simple_ty_tag(p, r, t - r)
    return 0 if tag == -1000
    out[6] = tag
    k = ll_after_comma(p, t, e)
    return 0 if k < 0
    k = ll_scan_typed(out, 8, p, k, e)
    return 0 if k < 0 || (k < e && ll_load_u8_raw(p, k) != 44)
    return 3

  if opc == 3
    # store <ty> <value>, <ty> <ptr>[, align N]
    return 0 if has_dst == 1
    k = ll_scan_typed(out, 8, p, r, e)
    k = ll_after_comma(p, k, e)
    return 0 if k < 0
    k = ll_scan_typed(out, 16, p, k, e)
    return 0 if k < 0 || (k < e && ll_load_u8_raw(p, k) != 44)
    return 4

  if opc == 4
    # %x = getelementptr [inbounds] [nuw] [nsw] <ty> | [N x <ty>], <ty> <base>, <ty> <index>
    return 0 if has_dst == 0
    if r + 9 < e && ll_pack5(p, r, 5) == 504379895401 && ll_pack5(p, r + 5, 4) == 544433262    # `inbounds `
      r = ll_skip_spaces(p, r + 9, e)
    if r + 4 < e && ll_pack5(p, r, 4) == 544699758     # `nuw `
      r = ll_skip_spaces(p, r + 4, e)
    if r + 4 < e && ll_pack5(p, r, 4) == 544699246     # `nsw `
      r = ll_skip_spaces(p, r + 4, e)
    stride = 0
    t = r
    if r < e && ll_load_u8_raw(p, r) == 91
      # [N x <ty>]
      t = r + 1
      cnt = 0
      while t < e
        c = ll_load_u8_raw(p, t)
        break if c < 48 || c > 57
        return 0 if cnt > 1000000000
        cnt = cnt * 10 + (c - 48)
        t += 1
      return 0 if t == r + 1 || t + 3 >= e
      return 0 if ll_load_u8_raw(p, t) != 32 || ll_load_u8_raw(p, t + 1) != 120 || ll_load_u8_raw(p, t + 2) != 32
      u = ll_ty_run_end(p, t + 3, e)
      return 0 if u >= e || ll_load_u8_raw(p, u) != 93
      tag = ll_simple_ty_tag(p, t + 3, u - t - 3)
      return 0 if tag == -1000
      stride = cnt * ll_simple_ty_size(tag)
      t = u + 1
    else
      t = ll_ty_run_end(p, r, e)
      tag = ll_simple_ty_tag(p, r, t - r)
      return 0 if tag == -1000
      stride = ll_simple_ty_size(tag)
    out[6] = stride
    k = ll_after_comma(p, t, e)
    return 0 if k < 0
    k = ll_scan_typed(out, 8, p, k, e)
    k = ll_after_comma(p, k, e)
    return 0 if k < 0
    k = ll_scan_typed(out, 16, p, k, e)
    return 0 if k != e
    return 5

  if opc == 5
    return 0 if has_dst == 1
    if r + 7 < e && ll_pack5(p, r, 5) == 465557414252 && ll_load_u8_raw(p, r + 5) == 32
      # br label %name
      return 0 if ll_load_u8_raw(p, r + 6) != 37
      k = ll_ident_end(p, r + 7, e)
      return 0 if k != e || k == r + 7
      out[32] = r + 7
      out[33] = k - r - 7
      return 6
    # br <ty> <cond>, label %t, label %f
    k = ll_scan_typed(out, 8, p, r, e)
    return 0 if k < 0
    k = ll_scan_label_ref(out, 32, p, k, e)
    return 0 if k < 0
    k = ll_scan_label_ref(out, 34, p, k, e)
    return 0 if k != e
    return 7

  if opc == 6
    # %x = icmp [samesign] <pred> <ty> <a>, <b>
    return 0 if has_dst == 0
    if r + 9 < e && ll_pack5(p, r, 5) == 495622906227 && ll_pack5(p, r + 5, 4) == 544106345     # `samesign `
      r = ll_skip_spaces(p, r + 9, e)
    j = ll_lower_end(p, r, e)
    return 0 if j >= e || ll_load_u8_raw(p, j) != 32
    pc = ll_icmp_pred_code(p, r, j - r)
    return 0 if pc < 0
    out[6] = pc
    k = ll_skip_spaces(p, j, e)
    k = ll_scan_typed(out, 8, p, k, e)
    k = ll_after_comma(p, k, e)
    return 0 if k < 0
    k = ll_scan_value(out, 16, p, k, e)
    return 0 if k != e
    return 8

  if opc >= 20 && opc < 40
    # %x = <op> [nsw] [nuw] [exact] [disjoint] <ty> <a>, <b>
    return 0 if has_dst == 0
    more = 1
    while more == 1
      more = 0
      j = ll_lower_end(p, r, e)
      n = j - r
      if j < e && ll_load_u8_raw(p, j) == 32
        c = ll_pack5(p, r, n)
        if n == 3 && (c == 7828334 || c == 7828846)                               # nsw, nuw
          more = 1
        elsif n == 5 && c == 499883538533                                        # exact
          more = 1
        elsif n == 8 && c == 478527318372 && ll_pack5(p, r + 5, 3) == 7630441    # disjoint
          more = 1
      r = ll_skip_spaces(p, j, e) if more == 1
    k = ll_scan_typed(out, 8, p, r, e)
    k = ll_after_comma(p, k, e)
    return 0 if k < 0
    k = ll_scan_value(out, 16, p, k, e)
    return 0 if k != e
    out[6] = opc - 20
    return 9

  if opc >= 40
    # %x = <cast> <ty> <value> to <ty>
    return 0 if has_dst == 0
    k = ll_scan_typed(out, 8, p, r, e)
    return 0 if k < 0 || k + 4 >= e
    return 0 if ll_pack5(p, k, 4) != 544175136      # ` to `
    t = ll_ty_run_end(p, k + 4, e)
    return 0 if t != e
    tag = ll_simple_ty_tag(p, k + 4, t - k - 4)
    return 0 if tag == -1000
    out[6] = opc - 40
    out[7] = tag
    return 10

  if opc == 7
    # %x = alloca <ty>[, align N]
    return 0 if has_dst == 0
    t = ll_ty_run_end(p, r, e)
    tag = ll_simple_ty_tag(p, r, t - r)
    return 0 if tag == -1000
    al = ll_simple_ty_size(tag)
    if t < e
      return 0 if t + 8 >= e || ll_load_u8_raw(p, t) != 44 || ll_load_u8_raw(p, t + 1) != 32
      return 0 if ll_pack5(p, t + 2, 5) != 474181364833 || ll_load_u8_raw(p, t + 7) != 32    # `align `
      k = t + 8
      al = 0
      while k < e
        c = ll_load_u8_raw(p, k)
        return 0 if c < 48 || c > 57
        al = al * 10 + c - 48
        k += 1
    tot = ((ll_simple_ty_size(tag) + 7) / 8) * 8
    out[6] = tot
    out[7] = al
    return 11

  if opc == 8
    return 0 if has_dst == 1
    return 12 if e - r == 4 && ll_pack5(p, r, 4) == 1684631414     # ret void
    k = ll_scan_typed(out, 8, p, r, e)
    return 0 if k != e
    return 13

  if opc == 9
    # %x = select <ty> <cond>, <ty> <a>, <ty> <b>
    return 0 if has_dst == 0
    k = ll_scan_typed(out, 8, p, r, e)
    k = ll_after_comma(p, k, e)
    return 0 if k < 0
    k = ll_scan_typed(out, 16, p, k, e)
    k = ll_after_comma(p, k, e)
    return 0 if k < 0
    k = ll_scan_typed(out, 24, p, k, e)
    return 0 if k != e
    return 14

  if opc == 10
    return 0 if has_dst == 1 || r < e
    return 15
  0

# The line starting at `pos`: returns the position of its newline (or `limit`), with the content bounds in
# out[0], out[1] and the line's class in out[5] (0: empty, quoted, or not a form `ll_scan_inst` knows).
-> ll_scan_line(out, ca, p, pos, limit) (i64[] i64[] i64 i64 i64) i64
  i = pos
  while i < limit
    b = ll_load_u8_raw(p, i)
    break if b == 10 || (b != 32 && (b < 9 || b > 13))
    i += 1
  s = i
  cut = -1
  quoted = 0
  while i < limit
    b = ll_load_u8_raw(p, i)
    break if b == 10
    if b == 34
      quoted = 1
    elsif cut < 0
      if b == 59
        cut = i
      elsif b == 44 && i + 2 < limit && ll_load_u8_raw(p, i + 1) == 32 && ll_load_u8_raw(p, i + 2) == 33
        cut = i
    i += 1
  e = cut >= 0 ? cut : i
  while e > s
    b = ll_load_u8_raw(p, e - 1)
    break if b != 32 && (b < 9 || b > 13)
    e -= 1
  out[0] = s
  out[1] = e
  out[5] = 0
  return i if quoted == 1 || e == s
  b = ll_load_u8_raw(p, s)
  return i if b == 59 || b == 35 || b == 125 || b == 91
  out[5] = ll_scan_inst(out, ca, p, s, e)
  i

# Value of a scanned operand of kind `k` spelled by the `n` bytes at `at`, as `ll_parse_operand` computes it
# for type `ty` (`icf`: the scanner saw a symbol named `.ic` / `.ic.m...`).
-> ll_scanned_val(fn_ir, mod_info, src, src_ptr, k, at, n, icf, ty)
  return fn_ir.get_val(src.slice(at, n), ty) if k == LLOP_VAL
  if k == LLOP_SYM
    sid = mod_info.intern_sym(src.slice(at, n))
    if icf == 1 && !fn_ir.uses_ic
      fn_ir.uses_ic = true
      fn_ir.ic_sym_id = sid
    return sid
  if ty == LLTY_F64 || ty == LLTY_F32 || ty == LLTY_F16 || ty == LLTY_I128
    return ll_parse_operand(fn_ir, mod_info, src.slice(at, n), ty)[1]
  ll_parse_i64_raw(src_ptr, at, n)

# The instruction `ll_scan_line` just classified as `cls` (its operands are in LL_SC / LL_CA), built the way the
# general code in `ll_parse_function_text` builds it: the same values, blocks and symbols are looked up or
# created in the same order, so both paths number them alike.
-> ll_build_scanned_inst(fn_ir, mod_info, src, src_ptr, cls)
  dst_id = -1
  dst_id = fn_ir.get_val(src.slice(LL_SC[3], LL_SC[4]), 64) if LL_SC[4] > 0

  if cls == LLSC_CALL
    c_ret_ty = LL_SC[6]
    cal_k = LL_SC[9]
    is_intr = LL_SC[36] == 1
    cnm = nil
    va_fixed = -1
    if cal_k == LLOP_SYM && !is_intr
      cnm = src.slice(LL_SC[10], LL_SC[11])
      vf_decl = mod_info.vararg_fixed[cnm]
      va_fixed = vf_decl if vf_decl != nil
    fn_ir.val_tys[dst_id] = c_ret_ty if dst_id >= 0
    na = LL_SC[7]
    c_args = []
    if na > 0
      c_args = Array.new(na, nil)
      ai = 0
      while ai < na
        o = ai * 8
        aty = LL_CA[o]
        ak = LL_CA[o + 1]
        c_args[ai] = [aty, ak, ll_scanned_val(fn_ir, mod_info, src, src_ptr, ak, LL_CA[o + 2], LL_CA[o + 3], LL_CA[o + 4], aty)]
        ai += 1
    if is_intr
      return ll_intrinsic_inst(dst_id, c_ret_ty, src.slice(LL_SC[10] + 5, LL_SC[11] - 5), c_args)
    cv = 0
    if cal_k == LLOP_SYM
      if LL_SC[37] == 1 && (cnm == "setjmp" || cnm == "_setjmp" || cnm == "sigsetjmp" || cnm == "_sigsetjmp")
        fn_ir.has_returns_twice = true
      cv = mod_info.intern_sym(cnm)
      if LL_SC[12] == 1 && !fn_ir.uses_ic
        fn_ir.uses_ic = true
        fn_ir.ic_sym_id = cv
    else
      cv = fn_ir.get_val(src.slice(LL_SC[10], LL_SC[11]), LLTY_PTR)
    ins = LLInst.new(:call, dst_id, c_ret_ty)
    ins.ty2 = va_fixed
    ins.k0 = cal_k; ins.v0 = cv
    ins.extra = c_args
    return ins

  if cls == LLSC_LOAD
    pv = ll_scanned_val(fn_ir, mod_info, src, src_ptr, LL_SC[9], LL_SC[10], LL_SC[11], LL_SC[12], LL_SC[8])
    l_ty = LL_SC[6]
    fn_ir.val_tys[dst_id] = l_ty
    ins = LLInst.new(:load, dst_id, l_ty)
    ins.k0 = LL_SC[9]; ins.v0 = pv
    return ins

  if cls == LLSC_STORE
    # The pointer first, then the value.
    pv = ll_scanned_val(fn_ir, mod_info, src, src_ptr, LL_SC[17], LL_SC[18], LL_SC[19], LL_SC[20], LL_SC[16])
    vv = ll_scanned_val(fn_ir, mod_info, src, src_ptr, LL_SC[9], LL_SC[10], LL_SC[11], LL_SC[12], LL_SC[8])
    ins = LLInst.new(:store, -1, LL_SC[8])
    ins.k0 = LL_SC[9]; ins.v0 = vv
    ins.k1 = LL_SC[17]; ins.v1 = pv
    return ins

  if cls == LLSC_GEP
    bv = ll_scanned_val(fn_ir, mod_info, src, src_ptr, LL_SC[9], LL_SC[10], LL_SC[11], LL_SC[12], LL_SC[8])
    iv = ll_scanned_val(fn_ir, mod_info, src, src_ptr, LL_SC[17], LL_SC[18], LL_SC[19], LL_SC[20], LL_SC[16])
    stride = LL_SC[6]
    fn_ir.val_tys[dst_id] = LLTY_PTR
    ins = LLInst.new(:gep, dst_id, LLTY_PTR)
    ins.k0 = LL_SC[9]; ins.v0 = bv
    if LL_SC[17] == LLOP_IMM
      ins.v1 = iv * stride
    else
      ins.extra = [[LL_SC[17], iv, stride]]
    return ins

  if cls == LLSC_BR
    ins = LLInst.new(:br, -1, LLTY_VOID)
    ins.v0 = fn_ir.get_block(src.slice(LL_SC[32], LL_SC[33]))
    return ins

  if cls == LLSC_COND_BR
    cv = ll_scanned_val(fn_ir, mod_info, src, src_ptr, LL_SC[9], LL_SC[10], LL_SC[11], LL_SC[12], LL_SC[8])
    ins = LLInst.new(:cond_br, -1, LLTY_I1)
    ins.k0 = LL_SC[9]; ins.v0 = cv
    ins.v1 = fn_ir.get_block(src.slice(LL_SC[32], LL_SC[33]))
    ins.v2 = fn_ir.get_block(src.slice(LL_SC[34], LL_SC[35]))
    return ins

  if cls == LLSC_ICMP || cls == LLSC_BINOP
    aty = LL_SC[8]
    av = ll_scanned_val(fn_ir, mod_info, src, src_ptr, LL_SC[9], LL_SC[10], LL_SC[11], LL_SC[12], aty)
    bv = ll_scanned_val(fn_ir, mod_info, src, src_ptr, LL_SC[17], LL_SC[18], LL_SC[19], LL_SC[20], aty)
    ins = nil
    if cls == LLSC_ICMP
      fn_ir.val_tys[dst_id] = LLTY_I1
      ins = LLInst.new(:icmp, dst_id, aty)
      ins.pred = LL_ICMP_PRED_SYMS[LL_SC[6]]
    else
      fn_ir.val_tys[dst_id] = aty
      ins = LLInst.new(LL_BINOP_SYMS[LL_SC[6]], dst_id, aty)
    ins.k0 = LL_SC[9]; ins.v0 = av
    ins.k1 = LL_SC[17]; ins.v1 = bv
    return ins

  if cls == LLSC_CAST
    dst_ty = LL_SC[7]
    sv = ll_scanned_val(fn_ir, mod_info, src, src_ptr, LL_SC[9], LL_SC[10], LL_SC[11], LL_SC[12], LL_SC[8])
    fn_ir.val_tys[dst_id] = dst_ty
    ins = LLInst.new(LL_CAST_SYMS[LL_SC[6]], dst_id, dst_ty)
    ins.ty2 = LL_SC[8]
    ins.k0 = LL_SC[9]; ins.v0 = sv
    return ins

  if cls == LLSC_ALLOCA
    off = fn_ir.reserve_alloca(LL_SC[6], LL_SC[7])
    fn_ir.val_tys[dst_id] = LLTY_PTR
    ins = LLInst.new(:alloca, dst_id, LLTY_PTR)
    ins.v0 = off
    return ins

  if cls == LLSC_RET
    rv = ll_scanned_val(fn_ir, mod_info, src, src_ptr, LL_SC[9], LL_SC[10], LL_SC[11], LL_SC[12], LL_SC[8])
    ins = LLInst.new(:ret, -1, LL_SC[8])
    ins.k0 = LL_SC[9]; ins.v0 = rv
    return ins

  if cls == LLSC_SELECT
    cv = ll_scanned_val(fn_ir, mod_info, src, src_ptr, LL_SC[9], LL_SC[10], LL_SC[11], LL_SC[12], LL_SC[8])
    tty = LL_SC[16]
    tv = ll_scanned_val(fn_ir, mod_info, src, src_ptr, LL_SC[17], LL_SC[18], LL_SC[19], LL_SC[20], tty)
    fv = ll_scanned_val(fn_ir, mod_info, src, src_ptr, LL_SC[25], LL_SC[26], LL_SC[27], LL_SC[28], LL_SC[24])
    fn_ir.val_tys[dst_id] = tty
    ins = LLInst.new(:select, dst_id, tty)
    ins.k0 = LL_SC[9]; ins.v0 = cv
    ins.k1 = LL_SC[17]; ins.v1 = tv
    ins.k2 = LL_SC[25]; ins.v2 = fv
    return ins

  return LLInst.new(:ret_void, -1, LLTY_VOID) if cls == LLSC_RET_VOID
  LLInst.new(:unreachable, -1, LLTY_VOID)

# Read-only analyses borrow the pristine parse. Its owner is the current
# module, so span offsets cannot alias another compilation or configuration.
-> ll_inspect_parsed(src, ptr, info, span)
  key = span[1]
  pre = info.parsed_stash[key]
  if pre == :compiled
    saved = info.callee_stash[key]
    return saved if saved != nil
    return ll_parse_function_text(src, ptr, info, span, false)
  if pre == nil
    pre = ll_parse_function_text(src, ptr, info, span, false)
    info.parsed_stash[key] = pre
  pre

# The parse of a function for its own compile (the backends' per-function loop calls this once per function).
# When the inliner has parsed the function before as a callee, that parse left a pristine copy here
# (`ll_parse_callee`), and the text is not parsed a second time.
-> ll_parse_function(src, src_ptr, mod_info, span, assign_slots = true)
  st = mod_info.parsed_stash
  pre = st[span[1]]
  st[span[1]] = :compiled
  fn_ir = (pre != nil && pre != :compiled) ? pre : ll_parse_function_text(src, src_ptr, mod_info, span, false)
  if assign_slots
    ll_assign_stack_slots(fn_ir)
  else
    fn_ir.pristine = true
  fn_ir

# The parse of a function the inliner wants as a callee (the caller simplifies and caches the result). Unless
# the function has been compiled already, a deep copy of the parse is kept for `ll_parse_function`: a parse is
# a pure function of the text once the function's symbols are interned, which the first parse does.
-> ll_parse_callee(src, src_ptr, mod_info, span)
  st = mod_info.parsed_stash
  pre = st[span[1]]
  if pre == :compiled
    # Compiled first: its compile may have left a copy of its parse.
    kept = mod_info.callee_stash[span[1]]
    return ll_parse_function_text(src, src_ptr, mod_info, span, false) if kept == nil
    mod_info.callee_stash.delete(span[1])
    return kept
  return pre.clone_parsed() if pre != nil
  cal = ll_parse_function_text(src, src_ptr, mod_info, span, false)
  st[span[1]] = cal.clone_parsed()
  cal

# Parse a single function from its byte span `[hdr_line, body_start, body_end]` into `LLFunc`,
# and optionally compute compact linear-scan stack slot assignments (`assign_slots = true`).
# With `whole = false` a function that computes with vectors is split into lanes even if the target could keep
# them whole.
-> ll_parse_function_text(src, src_ptr, mod_info, span, assign_slots = true, whole = true)
  hdr = span[0]
  b_start = span[1]
  b_end = span[2]

  # Parse header: `define [internal|private] [preserve_mostcc] <ret_ty> @<name>(<params>) [attrs] {`
  at = ll_index_outside_quotes(hdr, 64, 0)
  pre_at = hdr.slice(0, at).strip()
  is_int = pre_at.index(" internal") != nil || pre_at.index(" private") != nil
  is_pm  = pre_at.index(" preserve_mostcc") != nil
  lp = ll_index_outside_quotes(hdr, 40, at)
  rp = ll_matching_rparen(hdr, lp)
  fn_name = ll_clean_sym(hdr.slice(at, lp - at))
  post_rp = hdr.slice(rp + 1, cinder_blen(hdr) - rp - 1)
  ih = :default
  if post_rp.index("alwaysinline") != nil || pre_at.index("alwaysinline") != nil
    ih = :always
  elsif post_rp.index("noinline") != nil || pre_at.index("noinline") != nil
    ih = :never
  else
    hi = post_rp.index("#")
    while hi != nil
      hend = hi + 1
      while hend < post_rp.size() && post_rp.byte_at(hend) >= 48 && post_rp.byte_at(hend) <= 57
        hend += 1
      if hend > hi + 1
        ag = mod_info.attr_groups[post_rp.slice(hi, hend - hi)]
        ih = ag if ag != nil
      hi = post_rp.index("#", hend)
  if ih == :default
    ih = :hot if post_rp.index(" hot ") != nil
    ih = :cold if post_rp.index(" cold ") != nil
  # Return type is the token immediately preceding `@` (after stripping any parenthesized attrs like `range(...)`)
  clean_pre = pre_at
  while clean_pre.index("(") != nil
    lp_r = clean_pre.index("(")
    rp_r = ll_matching_rparen(clean_pre, lp_r)
    if rp_r > lp_r
      clean_pre = (clean_pre.slice(0, lp_r) + " " + clean_pre.slice(rp_r + 1, clean_pre.size() - rp_r - 1)).strip()
    else
      break
  pre_parts = clean_pre.split(" ")
  r_idx = pre_parts.size() - 1
  while r_idx > 0 && (pre_parts[r_idx] == "" || pre_parts[r_idx] == "noundef" || pre_parts[r_idx] == "nonnull" || pre_parts[r_idx] == "zeroext" || pre_parts[r_idx] == "signext" || pre_parts[r_idx] == "noalias" || pre_parts[r_idx] == "inreg")
    r_idx -= 1
  raise "Cinder: unsupported vector return type in " + fn_name if pre_parts[r_idx].ends_with?(">")
  ret_ty = ll_type_tag(pre_parts[r_idx])

  p_str = hdr.slice(lp + 1, rp - lp - 1).strip()
  param_tys = []
  param_names = []
  if p_str != ""
    p_items = ll_split_top_commas(p_str)
    pi = 0
    while pi < p_items.size()
      it = p_items[pi]
      raise "Cinder: unsupported vector parameter in " + fn_name if it.starts_with?("<")
      pc_i = ll_index_outside_quotes(it, 37, 0)
      it_parts = it.split(" ")
      pty = ll_type_tag(it_parts[0])
      pnm = pc_i >= 0 ? ll_clean_sym(it.slice(pc_i, cinder_blen(it) - pc_i)) : pi.to_s()
      param_tys.push(pty)
      param_names.push(pnm)
      pi += 1

  fn_ir = LLFunc.new(fn_name, is_int, is_pm, ret_ty, param_tys)
  fn_ir.inline_hint = ih
  pi = 0
  while pi < param_names.size()
    fn_ir.get_val(param_names[pi], param_tys[pi])
    pi += 1

  cur_blk_id = fn_ir.get_block("__entry")
  # Register implicit unnamed LLVM entry block IDs (`%0` and `%<n_params>`) for Clang-emitted `.ll` PHIs!
  fn_ir.blk_map["0"] = 0
  fn_ir.blk_map[param_names.size().to_s()] = 0
  cur_blk = fn_ir.blocks[cur_blk_id]
  has_explicit_first_label = false
  # Most definitions contain no vector type. Check the source span
  # before making a separate string for the vector classifier.
  scalarize_vecs = false
  whole_vecs = false
  if ll_find_any3(src_ptr, b_start, b_end, 60, 60, 60) < b_end
    body_text = src.slice(b_start, b_end - b_start)
    scalarize_vecs = ll_needs_vec_scalarize?(body_text)
    # Bitwise pairs also have a legacy stack representation. Prefer vector
    # liveness and register reuse even when no other op needs vector parsing.
    whole_vecs = whole && mod_info.whole_vectors && (scalarize_vecs || body_text.index("<2 x i64>") != nil)
  if whole_vecs
    scalarize_vecs = false
    fn_ir.vec128 = LLVec128.new()
  if scalarize_vecs
    fn_ir.vec_lanes = {}
    fn_ir.vec_forward = {}

  pos = b_start
  fast = LL_FAST_PARSE && !scalarize_vecs
  while pos < b_end
    if fast
      # The common plain forms, straight from the bytes (see `ll_scan_line`); every other line falls through.
      nl = ll_scan_line(LL_SC, LL_CA, src_ptr, pos, b_end)
      cls = LL_SC[5]
      if cls != 0
        pos = nl + 1
        if cls == LLSC_LABEL
          lbl_nm = src.slice(LL_SC[3], LL_SC[4])
          if !has_explicit_first_label && cur_blk.insts.size() == 0 && cur_blk.phis.size() == 0
            has_explicit_first_label = true
            fn_ir.blk_map[lbl_nm] = 0
            cur_blk.name = lbl_nm
          else
            has_explicit_first_label = true
            cur_blk_id = fn_ir.get_block(lbl_nm)
            cur_blk = fn_ir.blocks[cur_blk_id]
          next
        has_explicit_first_label = true
        ins = ll_build_scanned_inst(fn_ir, mod_info, src, src_ptr, cls)
        if (cls == LLSC_LOAD || cls == LLSC_STORE) && mod_info.array_tbaa
          ins.pred = ll_array_tbaa(src, LL_SC[1], nl)
        elsif cls == LLSC_CALL && nl - LL_SC[1] > 20
          ins.at = ll_call_site(fn_name, src.slice(LL_SC[1], nl - LL_SC[1]))
        cur_blk.insts.push(ins)
        next
    nl = ll_find_nl(src_ptr, pos, b_end)
    llen = nl - pos
    llen -= 1 if llen > 0 && src.byte_at(pos + llen - 1) == 13
    pos_next = nl + 1
    if llen == 0
      pos = pos_next
      next
    s = src.slice(pos, llen).strip()
    pos = pos_next
    if s == "; tungsten:alwaysinline"
      fn_ir.inline_hint = :always
      next
    if s == "; tungsten:noinline"
      fn_ir.inline_hint = :never
      next
    if s == "" || s.starts_with?(";") || s.starts_with?("#") || s == "}"
      next
    # Strip trailing `; comment` and `, !metadata` (`!llvm.loop`, `!prof`, `!range`, `!tbaa`, etc.) outside quotes
    full_line = s
    s = ll_strip_line_tail(s)
    if s == ""
      next

    # Block label line: `name:`
    if s.ends_with?(":") && !s.starts_with?("\[")
      lbl_nm = ll_clean_sym(s.slice(0, cinder_blen(s) - 1).strip())
      if !has_explicit_first_label && cur_blk.insts.size() == 0 && cur_blk.phis.size() == 0
        has_explicit_first_label = true
        fn_ir.blk_map[lbl_nm] = 0
        cur_blk.name = lbl_nm
      else
        has_explicit_first_label = true
        cur_blk_id = fn_ir.get_block(lbl_nm)
        cur_blk = fn_ir.blocks[cur_blk_id]
      next
    has_explicit_first_label = true

    dst_id = -1
    rhs = s
    if s.starts_with?("%")
      eq = ll_index_outside_quotes(s, 61, 0)
      if eq > 0 && s.byte_at(eq - 1) == 32
        dst_nm = ll_clean_sym(s.slice(0, eq).strip())
        dst_id = fn_ir.get_val(dst_nm, 64)
        rhs = s.slice(eq + 1, cinder_blen(s) - eq - 1).strip()

    # Strip `tail ` / `notail ` / `musttail `
    if rhs.starts_with?("tail ")
      rhs = rhs.slice(5, rhs.size() - 5).strip()
    elsif rhs.starts_with?("notail ")
      rhs = rhs.slice(7, rhs.size() - 7).strip()
    elsif rhs.starts_with?("musttail ")
      rhs = rhs.slice(9, rhs.size() - 9).strip()

    sp0 = rhs.index(" ")
    op_str = sp0 == nil ? rhs : rhs.slice(0, sp0)
    rest = sp0 == nil ? "" : rhs.slice(sp0 + 1, rhs.size() - sp0 - 1).strip()

    if whole_vecs
      done = ll_parse_vec128(fn_ir, mod_info, cur_blk, dst_id, op_str, rest)
      return ll_parse_function_text(src, src_ptr, mod_info, span, assign_slots, false) if done < 0
      next if done > 0

    if op_str == "alloca"
      # Forms: `alloca i64, align 8`, `alloca [3 x i64], align 8`, `alloca %struct.Foo, align 8`
      parts = ll_split_top_commas(rest)
      sa = ll_type_size_align(mod_info.resolve_ty(parts[0]))
      elem_sz = sa[0]
      count = 1
      if parts.size() >= 2 && !parts[1].starts_with?("align ")
        p1_sp = parts[1].index(" ")
        count = p1_sp != nil ? parts[1].slice(p1_sp + 1, parts[1].size() - p1_sp - 1).to_i() : 1
      al = sa[1] > 16 ? 16 : sa[1]
      if parts[parts.size() - 1].starts_with?("align ")
        al_s = parts[parts.size() - 1]
        al = al_s.slice(6, al_s.size() - 6).to_i()
      tot = ((elem_sz * count + 7) / 8) * 8
      tot = 8 if tot < 8
      off = fn_ir.reserve_alloca(tot, al)
      fn_ir.val_tys[dst_id] = LLTY_PTR
      ins = LLInst.new(:alloca, dst_id, LLTY_PTR)
      ins.v0 = off
      cur_blk.insts.push(ins)
    elsif op_str == "load"
      atomic_load = rest.starts_with?("atomic ")
      rest = rest.slice(7, rest.size() - 7).strip() if atomic_load
      # The emitter marks locals that survive a longjmp. Keep the qualifier
      # on the access so inlining and scalar replacement see it too.
      volatile_load = rest.starts_with?("volatile ")
      rest = rest.slice(9, rest.size() - 9).strip() if volatile_load
      parts = ll_split_top_commas(rest)
      p1_s = ll_strip_mem_ordering(parts[1])
      pop = ll_parse_typed_operand(fn_ir, mod_info, p1_s)
      raise "Cinder: unsupported atomic vector load" if atomic_load && parts[0].strip().starts_with?("<")
      vinfo_ld = scalarize_vecs ? ll_parse_vec_type(parts[0]) : nil
      if vinfo_ld != nil
        cnt = vinfo_ld[0]; ety = vinfo_ld[1]; esz = vinfo_ld[2]
        # In memory a lane of `<N x i1>` is one bit.
        ll_vec_unsupported(fn_ir, "load of " + parts[0]) if ety == LLTY_I1
        lanes_ld = []
        k = 0
        while k < cnt
          pk = [pop[1], pop[2]]
          if k > 0
            gp_id = fn_ir.alloc_anon_val(LLTY_PTR)
            gi = LLInst.new(:gep, gp_id, LLTY_PTR)
            gi.k0 = pop[1]; gi.v0 = pop[2]; gi.v1 = k * esz
            cur_blk.insts.push(gi)
            pk = [LLOP_VAL, gp_id]
          ld_id = fn_ir.alloc_anon_val(ety)
          li = LLInst.new(:load, ld_id, ety)
          li.pred = "volatile" if volatile_load
          li.k0 = pk[0]; li.v0 = pk[1]
          cur_blk.insts.push(li)
          lanes_ld.push([LLOP_VAL, ld_id])
          k += 1
        fn_ir.vec_lanes[dst_id] = lanes_ld
      else
        l_ty = ll_type_tag(parts[0])
        fn_ir.val_tys[dst_id] = l_ty
        ins = LLInst.new(:load, dst_id, l_ty)
        ins.pred = "volatile" if volatile_load
        if atomic_load
          ll_atomic_bits(ins.ty)
          ins.ordering = ll_access_ordering(parts[1], true)
        if mod_info.array_tbaa && !ins.guarded_access?()
          ins.pred = ll_array_tbaa(full_line, cinder_blen(s), cinder_blen(full_line))
        ins.k0 = pop[1]; ins.v0 = pop[2]
        cur_blk.insts.push(ins)
    elsif op_str == "store"
      atomic_store = rest.starts_with?("atomic ")
      rest = rest.slice(7, rest.size() - 7).strip() if atomic_store
      volatile_store = rest.starts_with?("volatile ")
      rest = rest.slice(9, rest.size() - 9).strip() if volatile_store
      parts = ll_split_top_commas(rest)
      p0_s = parts[0].strip()
      p1_s = ll_strip_mem_ordering(parts[1])
      pop = ll_parse_typed_operand(fn_ir, mod_info, p1_s)
      raise "Cinder: unsupported atomic vector store" if atomic_store && p0_s.starts_with?("<")
      va_st = scalarize_vecs ? ll_split_vec_typed_arg(p0_s) : nil
      zi_idx = (p0_s.starts_with?("\[") || p0_s.starts_with?("{") || p0_s.starts_with?("%")) ? p0_s.index(" zeroinitializer") : nil
      if va_st != nil
        cnt = va_st[0][0]; ety = va_st[0][1]; esz = va_st[0][2]
        ll_vec_unsupported(fn_ir, "store of " + p0_s) if ety == LLTY_I1
        lanes_st = ll_resolve_vec_val(fn_ir, mod_info, va_st[0], va_st[1])
        k = 0
        while k < cnt
          pk = [pop[1], pop[2]]
          if k > 0
            gp_id = fn_ir.alloc_anon_val(LLTY_PTR)
            gi = LLInst.new(:gep, gp_id, LLTY_PTR)
            gi.k0 = pop[1]; gi.v0 = pop[2]; gi.v1 = k * esz
            cur_blk.insts.push(gi)
            pk = [LLOP_VAL, gp_id]
          si = LLInst.new(:store, -1, ety)
          si.pred = "volatile" if volatile_store
          si.k0 = lanes_st[k][0]; si.v0 = lanes_st[k][1]
          si.k1 = pk[0]; si.v1 = pk[1]
          cur_blk.insts.push(si)
          k += 1
      elsif zi_idx != nil
        agg_ty = mod_info.resolve_ty(p0_s.slice(0, zi_idx).strip())
        sa_z = ll_type_size_align(agg_ty)
        ins = LLInst.new(:intrinsic, -1, LLTY_VOID)
        ins.pred = "memset.p0.i64"
        ins.extra = [[LLTY_PTR, pop[1], pop[2]], [LLTY_I8, LLOP_IMM, 0], [LLTY_I64, LLOP_IMM, sa_z[0]], [LLTY_I1, LLOP_IMM, volatile_store ? 1 : 0]]
        cur_blk.insts.push(ins)
      else
        vop = ll_parse_typed_operand(fn_ir, mod_info, p0_s)
        ins = LLInst.new(:store, -1, vop[0])
        ins.pred = "volatile" if volatile_store
        if atomic_store
          ll_atomic_bits(ins.ty)
          ins.ordering = ll_access_ordering(parts[1], false)
        if mod_info.array_tbaa && !ins.guarded_access?()
          ins.pred = ll_array_tbaa(full_line, cinder_blen(s), cinder_blen(full_line))
        ins.k0 = vop[1]; ins.v0 = vop[2]
        ins.k1 = pop[1]; ins.v1 = pop[2]
        cur_blk.insts.push(ins)
    elsif op_str == "atomicrmw"
      rest = rest.slice(9, rest.size() - 9).strip() if rest.starts_with?("volatile ")
      sp_a = rest.index(" ")
      rmw_op = rest.slice(0, sp_a).strip()
      if !(rmw_op in ("xchg" "add" "sub" "and" "or" "xor"))
        raise "Cinder: unsupported atomicrmw " + rmw_op
      rem_a = rest.slice(sp_a + 1, rest.size() - sp_a - 1).strip()
      parts = ll_split_top_commas(rem_a)
      pop = ll_parse_typed_operand(fn_ir, mod_info, parts[0])
      vop = ll_parse_typed_operand(fn_ir, mod_info, ll_strip_mem_ordering(parts[1]))
      aty = vop[0]
      ll_atomic_bits(aty)
      raise "Cinder: unsupported floating-point atomicrmw" if aty < 0
      fn_ir.val_tys[dst_id] = aty if dst_id >= 0
      ins = LLInst.new(:atomicrmw, dst_id, aty)
      ins.pred = rmw_op
      ins.k0 = pop[1]; ins.v0 = pop[2]
      ins.k1 = vop[1]; ins.v1 = vop[2]
      cur_blk.insts.push(ins)
    elsif op_str == "cmpxchg"
      rest = rest.slice(5, rest.size() - 5).strip() if rest.starts_with?("weak ")
      rest = rest.slice(9, rest.size() - 9).strip() if rest.starts_with?("volatile ")
      parts = ll_split_top_commas(rest)
      pop = ll_parse_typed_operand(fn_ir, mod_info, parts[0])
      eop = ll_parse_typed_operand(fn_ir, mod_info, parts[1])
      nop = ll_parse_typed_operand(fn_ir, mod_info, ll_strip_mem_ordering(parts[2]))
      aty = eop[0]
      ll_atomic_bits(aty)
      fn_ir.val_tys[dst_id] = LLTY_OV64 if dst_id >= 0
      ins = LLInst.new(:cmpxchg, dst_id, LLTY_OV64)
      ins.ty2 = aty
      ins.k0 = pop[1]; ins.v0 = pop[2]
      ins.k1 = eop[1]; ins.v1 = eop[2]
      ins.k2 = nop[1]; ins.v2 = nop[2]
      cur_blk.insts.push(ins)
    elsif op_str == "fence"
      cur_blk.insts.push(LLInst.new(:fence, -1, LLTY_VOID))
    elsif op_str == "getelementptr"
      rest = rest.slice(9, rest.size() - 9).strip() if rest.starts_with?("inbounds ")
      rest = rest.slice(4, rest.size() - 4).strip() if rest.starts_with?("nuw ")
      rest = rest.slice(4, rest.size() - 4).strip() if rest.starts_with?("nsw ")
      parts = ll_split_top_commas(rest)
      cur_ty = mod_info.resolve_ty(parts[0])
      base_op = ll_parse_typed_operand(fn_ir, mod_info, parts[1])
      # Build GEP offset steps: const_addend (i64) + dynamic `[[op_kind, op_val, byte_stride], ...]`
      const_off = 0
      dyn_steps = []
      ki = 2
      while ki < parts.size()
        iop = ll_parse_typed_operand(fn_ir, mod_info, parts[ki])
        if ki == 2
          sa0 = ll_type_size_align(cur_ty)
          stride0 = sa0[0]
          if iop[1] == LLOP_IMM
            const_off += iop[2] * stride0
          else
            dyn_steps.push([iop[1], iop[2], stride0])
        else
          cur_ty = mod_info.resolve_ty(cur_ty)
          if cur_ty.starts_with?("{")
            f_info = ll_struct_field_offset(cur_ty, iop[2])
            const_off += f_info[0]
            cur_ty = mod_info.resolve_ty(f_info[1])
          elsif cur_ty.starts_with?("\[") || ll_parse_vec_type(cur_ty) != nil
            ll_vec_unsupported(fn_ir, "address in " + cur_ty) if cur_ty.starts_with?("<") && cur_ty.ends_with?(" x i1>")
            inner = cur_ty.slice(1, cur_ty.size() - 2).strip()
            xi = inner.index(" x ")
            ety = mod_info.resolve_ty(inner.slice(xi + 3, inner.size() - xi - 3).strip())
            esa = ll_type_size_align(ety)
            if iop[1] == LLOP_IMM
              const_off += iop[2] * esa[0]
            else
              dyn_steps.push([iop[1], iop[2], esa[0]])
            cur_ty = ety
        ki += 1
      fn_ir.val_tys[dst_id] = LLTY_PTR
      ins = LLInst.new(:gep, dst_id, LLTY_PTR)
      ins.k0 = base_op[1]; ins.v0 = base_op[2]
      ins.v1 = const_off
      ins.extra = dyn_steps.size() > 0 ? dyn_steps : nil
      cur_blk.insts.push(ins)
    elsif op_str == "br"
      if rest.starts_with?("label ")
        lbl_nm = ll_clean_sym(rest.slice(6, cinder_blen(rest) - 6).strip())
        ins = LLInst.new(:br, -1, LLTY_VOID)
        ins.v0 = fn_ir.get_block(lbl_nm)
        cur_blk.insts.push(ins)
      else
        parts = ll_split_top_commas(rest)
        cop = ll_parse_typed_operand(fn_ir, mod_info, parts[0])
        tl = parts[1].strip(); tl = ll_clean_sym(tl.slice(6, cinder_blen(tl) - 6).strip())
        fl = parts[2].strip(); fl = ll_clean_sym(fl.slice(6, cinder_blen(fl) - 6).strip())
        ins = LLInst.new(:cond_br, -1, LLTY_I1)
        ins.k0 = cop[1]; ins.v0 = cop[2]
        ins.v1 = fn_ir.get_block(tl)
        ins.v2 = fn_ir.get_block(fl)
        cur_blk.insts.push(ins)
    elsif op_str == "switch"
      # `switch i64 %val, label %def [` followed by `i64 CONST, label %TGT` lines until `]`
      lb = ll_index_outside_quotes(rest, 91, 0)
      head = rest.slice(0, lb).strip()
      hparts = ll_split_top_commas(head)
      vop = ll_parse_typed_operand(fn_ir, mod_info, hparts[0])
      dl = hparts[1].strip(); dl = ll_clean_sym(dl.slice(6, cinder_blen(dl) - 6).strip())
      def_bid = fn_ir.get_block(dl)
      # The case list may be laid out any way the .ll grammar allows: cases after `[` on the switch line, several
      # to a line, and `]` closing any line (`switch i64 %v, label %d [ i64 1, label %a` / `i64 2, label %b ]`, or all
      # on one line). Before 2026-12-01 only the Tungsten compiler's own layout (one case per line, `]` alone) parsed:
      # a first case on the switch line was dropped, and a `]` after a case read on into the next block ("undefined
      # method 'strip' for nil", from the hand-written IR in ~/studio's flac.w).
      tail = rest.slice(lb + 1, cinder_blen(rest) - lb - 1)
      rb0 = ll_index_outside_quotes(tail, 93, 0)
      in_sw = rb0 < 0
      cases = ll_parse_switch_cases(rb0 >= 0 ? tail.slice(0, rb0) : tail, fn_ir, mod_info)
      while pos < b_end && in_sw
        nl2 = ll_find_nl(src_ptr, pos, b_end)
        cl = src.slice(pos, nl2 - pos).strip()
        pos = nl2 + 1
        sc = ll_index_outside_quotes(cl, 59, 0)
        cl = cl.slice(0, sc) if sc >= 0
        rb = ll_index_outside_quotes(cl, 93, 0)
        if rb >= 0
          cl = cl.slice(0, rb)
          in_sw = false
        more = ll_parse_switch_cases(cl, fn_ir, mod_info)
        mi = 0
        while mi < more.size()
          cases.push(more[mi])
          mi += 1
      ins = LLInst.new(:switch, -1, vop[0])
      ins.k0 = vop[1]; ins.v0 = vop[2]
      ins.v1 = def_bid
      ins.extra = cases
      cur_blk.insts.push(ins)
    elsif op_str == "ret"
      if rest == "void"
        cur_blk.insts.push(LLInst.new(:ret_void, -1, LLTY_VOID))
      else
        rop = ll_parse_typed_operand(fn_ir, mod_info, rest)
        ins = LLInst.new(:ret, -1, rop[0])
        ins.k0 = rop[1]; ins.v0 = rop[2]
        cur_blk.insts.push(ins)
    elsif op_str == "unreachable"
      cur_blk.insts.push(LLInst.new(:unreachable, -1, LLTY_VOID))
    elsif op_str == "phi"
      # `phi <ty> [ v0, %b0 ], [ v1, %b1 ], ...`
      rest = ll_strip_fast_math(rest)
      lb = ll_index_outside_quotes(rest, 91, 0)
      pty_s = rest.slice(0, lb).strip()
      vinfo_phi = scalarize_vecs ? ll_parse_vec_type(pty_s) : nil
      if vinfo_phi != nil
        # One PHI per lane. Name them before reading the inputs, which may include this very value.
        pty = vinfo_phi[1]
        lane_phis = []
        lanes_phi = []
        k = 0
        while k < vinfo_phi[0]
          did = fn_ir.alloc_anon_val(pty)
          ins = LLInst.new(:phi, did, pty)
          ins.extra = []
          cur_blk.phis.push(ins)
          lane_phis.push(ins)
          lanes_phi.push([LLOP_VAL, did])
          k += 1
        fn_ir.vec_lanes[dst_id] = lanes_phi
      else
        pty = ll_type_tag(pty_s)
        fn_ir.val_tys[dst_id] = pty
      pairs = []
      p_cursor = lb
      rn = cinder_blen(rest)
      while p_cursor >= 0 && p_cursor < rn
        rb = ll_index_outside_quotes(rest, 93, p_cursor + 1)
        if rb < 0
          p_cursor = -1
        else
          inside = rest.slice(p_cursor + 1, rb - p_cursor - 1)
          # The block name follows the last comma: a vector constant has commas of its own.
          cm = ll_index_outside_quotes(inside, 44, 0)
          nx = ll_index_outside_quotes(inside, 44, cm + 1)
          while nx >= 0
            cm = nx
            nx = ll_index_outside_quotes(inside, 44, cm + 1)
          v_tok = inside.slice(0, cm).strip()
          b_tok = inside.slice(cm + 1, cinder_blen(inside) - cm - 1).strip()
          b_nm = ll_clean_sym(b_tok)
          if vinfo_phi != nil
            in_lanes = ll_resolve_vec_val(fn_ir, mod_info, vinfo_phi, v_tok)
            in_bid = fn_ir.get_block(b_nm)
            k = 0
            while k < in_lanes.size()
              lane_phis[k].extra.push([in_bid, in_lanes[k][0], in_lanes[k][1]])
              k += 1
          else
            v_op = ll_parse_operand(fn_ir, mod_info, v_tok, pty)
            pairs.push([fn_ir.get_block(b_nm), v_op[0], v_op[1]])
          p_cursor = ll_index_outside_quotes(rest, 91, rb + 1)
      if vinfo_phi == nil
        ins = LLInst.new(:phi, dst_id, pty)
        ins.extra = pairs
        cur_blk.phis.push(ins)
    elsif op_str == "select"
      parts = ll_split_top_commas(ll_strip_fast_math(rest))
      va_t = scalarize_vecs ? ll_split_vec_typed_arg(parts[1]) : nil
      if va_t != nil
        va_f = ll_split_vec_typed_arg(parts[2])
        t_lanes = ll_resolve_vec_val(fn_ir, mod_info, va_t[0], va_t[1])
        f_lanes = ll_resolve_vec_val(fn_ir, mod_info, va_f[0], va_f[1])
        cnt = va_t[0][0]; ety = va_t[0][1]
        va_c = ll_split_vec_typed_arg(parts[0])
        c_lanes = nil
        if va_c != nil
          c_lanes = ll_resolve_vec_val(fn_ir, mod_info, va_c[0], va_c[1])
        else
          cop_s = ll_parse_typed_operand(fn_ir, mod_info, parts[0])
          c_lanes = Array.new(cnt, [cop_s[1], cop_s[2]])
        out_lanes = []
        k = 0
        while k < cnt
          out_lanes.push(ll_emit_select_val(fn_ir, cur_blk, ety, c_lanes[k], t_lanes[k], f_lanes[k]))
          k += 1
        fn_ir.vec_lanes[dst_id] = out_lanes
      else
        cop = ll_parse_typed_operand(fn_ir, mod_info, parts[0])
        top = ll_parse_typed_operand(fn_ir, mod_info, parts[1])
        fop = ll_parse_typed_operand(fn_ir, mod_info, parts[2])
        fn_ir.val_tys[dst_id] = top[0]
        ins = LLInst.new(:select, dst_id, top[0])
        ins.k0 = cop[1]; ins.v0 = cop[2]
        ins.k1 = top[1]; ins.v1 = top[2]
        ins.k2 = fop[1]; ins.v2 = fop[2]
        cur_blk.insts.push(ins)
    elsif op_str == "icmp" || op_str == "fcmp"
      rest = rest.slice(9, rest.size() - 9).strip() if rest.starts_with?("samesign ")
      rest = ll_strip_fast_math(rest)
      sp1 = rest.index(" ")
      pred_s = rest.slice(0, sp1).strip().to_sym()
      rem_s = rest.slice(sp1 + 1, rest.size() - sp1 - 1).strip()
      parts = ll_split_top_commas(rem_s)
      va_cmp = scalarize_vecs ? ll_split_vec_typed_arg(parts[0]) : nil
      if va_cmp != nil
        a_lanes = ll_resolve_vec_val(fn_ir, mod_info, va_cmp[0], va_cmp[1])
        b_lanes = ll_resolve_vec_val(fn_ir, mod_info, va_cmp[0], parts[1])
        cnt = va_cmp[0][0]; ety = va_cmp[0][1]
        cmp_op = op_str == "icmp" ? :icmp : :fcmp
        out_lanes = []
        k = 0
        while k < cnt
          did = fn_ir.alloc_anon_val(LLTY_I1)
          ins = LLInst.new(cmp_op, did, ety)
          ins.pred = pred_s
          ins.k0 = a_lanes[k][0]; ins.v0 = a_lanes[k][1]
          ins.k1 = b_lanes[k][0]; ins.v1 = b_lanes[k][1]
          cur_blk.insts.push(ins)
          out_lanes.push([LLOP_VAL, did])
          k += 1
        fn_ir.vec_lanes[dst_id] = out_lanes
      else
        aop = ll_parse_typed_operand(fn_ir, mod_info, parts[0])
        bop = ll_parse_narrow_rhs(fn_ir, mod_info, op_str + " " + pred_s.to_s(), parts, aop[0])
        fn_ir.val_tys[dst_id] = LLTY_I1
        ins = LLInst.new(op_str == "icmp" ? :icmp : :fcmp, dst_id, aop[0])
        ins.pred = pred_s
        ins.k0 = aop[1]; ins.v0 = aop[2]
        ins.k1 = bop[0]; ins.v1 = bop[1]
        cur_blk.insts.push(ins)
    elsif op_str == "sext" || op_str == "zext" || op_str == "trunc" || op_str == "inttoptr" || op_str == "ptrtoint" || op_str == "bitcast" || op_str == "sitofp" || op_str == "uitofp" || op_str == "fptosi" || op_str == "fptoui" || op_str == "fptrunc" || op_str == "fpext"
      # Find ` to ` outside quotes (in case operand is `@"w:... to ..."`)
      to_idx = -1
      sp_scan = 0
      while sp_scan >= 0
        si = ll_index_outside_quotes(rest, 32, sp_scan)
        if si < 0
          sp_scan = -1
        else
          if cinder_blen(rest) >= si + 4 && rest.slice(si, 4) == " to "
            to_idx = si
          sp_scan = si + 1
      src_part = rest.slice(0, to_idx).strip()
      dst_ty_s = rest.slice(to_idx + 4, cinder_blen(rest) - to_idx - 4).strip()
      va_cast = scalarize_vecs ? ll_split_vec_typed_arg(src_part) : nil
      d_vinfo = scalarize_vecs ? ll_parse_vec_type(dst_ty_s) : nil
      if op_str == "bitcast" && (va_cast != nil || d_vinfo != nil)
        s_ety = va_cast != nil ? va_cast[0][1] : 0
        dst_ty = d_vinfo != nil ? 0 : ll_type_tag(dst_ty_s)
        cnt = va_cast != nil ? va_cast[0][0] : 1
        step_bits = s_ety == LLTY_I1 ? 1 : (va_cast != nil ? va_cast[0][2] * 8 : 0)
        if d_vinfo == nil && s_ety > 0 && s_ety <= LLTY_PTR && dst_ty_s == "i" + (cnt * step_bits).to_s() && cnt * step_bits <= 64
          # Integer lanes to an integer of up to 64 bits (`bitcast <8 x i1> %v to i8`): shift them together.
          s_lanes = ll_resolve_vec_val(fn_ir, mod_info, va_cast[0], va_cast[1])
          fn_ir.val_tys[dst_id] = dst_ty
          acc = nil
          k = 0
          while k < cnt
            zk = s_ety == LLTY_I1 ? ll_emit_bin_val(fn_ir, cur_blk, :and, LLTY_I64, s_lanes[k], [LLOP_IMM, 1]) : ll_emit_cast_val(fn_ir, cur_blk, :zext, LLTY_I64, s_ety, s_lanes[k])
            sk = k == 0 ? zk : ll_emit_bin_val(fn_ir, cur_blk, :shl, LLTY_I64, zk, [LLOP_IMM, k * step_bits])
            acc = acc == nil ? sk : ll_emit_bin_val(fn_ir, cur_blk, :or, LLTY_I64, acc, sk)
            k += 1
          ins = LLInst.new(dst_ty == LLTY_I64 ? :copy : :trunc, dst_id, dst_ty)
          ins.ty2 = LLTY_I64
          ins.k0 = acc[0]; ins.v0 = acc[1]
          cur_blk.insts.push(ins)
        else
          # A scalar is a vector of one lane.
          if va_cast == nil
            va_cast = ll_split_vec_typed_arg("<1 x " + src_part.slice(0, src_part.index(" ")) + "> undef")
            sop = ll_parse_typed_operand(fn_ir, mod_info, src_part)
            s_lanes = [[sop[1], sop[2]]]
          else
            s_lanes = ll_resolve_vec_val(fn_ir, mod_info, va_cast[0], va_cast[1])
          d_info = d_vinfo != nil ? d_vinfo : ll_parse_vec_type("<1 x " + dst_ty_s + ">")
          out_lanes = ll_emit_bitcast_lanes(fn_ir, cur_blk, s_lanes, va_cast[0][1], va_cast[0][2], d_info[0], d_info[1], d_info[2])
          if d_vinfo != nil
            fn_ir.vec_lanes[dst_id] = out_lanes
          else
            ll_emit_copy(fn_ir, cur_blk, dst_id, dst_ty, out_lanes[0])
      elsif va_cast != nil || d_vinfo != nil
        ll_vec_unsupported(fn_ir, op_str) if va_cast == nil || d_vinfo == nil || va_cast[0][0] != d_vinfo[0]
        s_lanes = ll_resolve_vec_val(fn_ir, mod_info, va_cast[0], va_cast[1])
        cnt = d_vinfo[0]; s_ety = va_cast[0][1]; d_ety = d_vinfo[1]
        c_sym = op_str.to_sym()
        out_lanes = []
        k = 0
        while k < cnt
          out_lanes.push(ll_emit_cast_val(fn_ir, cur_blk, c_sym, d_ety, s_ety, s_lanes[k]))
          k += 1
        fn_ir.vec_lanes[dst_id] = out_lanes
      else
        dst_ty = ll_type_tag(dst_ty_s)
        if (op_str == "trunc" && ll_narrow_bits(dst_ty_s) > 0) || ((op_str == "sext" || op_str == "sitofp") && ll_narrow_bits(src_part.slice(0, 2)) > 0)
          raise "Cinder: unsupported " + op_str + " " + rest + " in " + fn_name
        sop = ll_parse_typed_operand(fn_ir, mod_info, src_part)
        fn_ir.val_tys[dst_id] = dst_ty
        ins = LLInst.new(op_str.to_sym(), dst_id, dst_ty)
        ins.ty2 = sop[0]
        ins.k0 = sop[1]; ins.v0 = sop[2]
        cur_blk.insts.push(ins)
    elsif op_str == "extractvalue"
      parts = ll_split_top_commas(rest)
      sop = ll_parse_typed_operand(fn_ir, mod_info, parts[0])
      idx = parts[1].to_i()
      p0_ev = parts[0].strip()
      out_ty = idx == 1 ? LLTY_I1 : LLTY_I64
      if p0_ev.starts_with?("{")
        rc_ev = p0_ev.index("}")
        if rc_ev != nil
          f_ev = ll_struct_field_offset(p0_ev.slice(0, rc_ev + 1), idx)
          out_ty = ll_type_tag(f_ev[1])
      fn_ir.val_tys[dst_id] = out_ty
      ins = LLInst.new(:extractvalue, dst_id, out_ty)
      ins.k0 = sop[1]; ins.v0 = sop[2]
      ins.v1 = idx
      cur_blk.insts.push(ins)
    elsif op_str == "extractelement"
      parts = ll_split_top_commas(rest)
      va_ex = scalarize_vecs ? ll_split_vec_typed_arg(parts[0]) : nil
      if va_ex != nil
        lanes_ex = ll_resolve_vec_val(fn_ir, mod_info, va_ex[0], va_ex[1])
        iop = ll_parse_typed_operand(fn_ir, mod_info, parts[1])
        cnt = va_ex[0][0]; ety = va_ex[0][1]
        fn_ir.val_tys[dst_id] = ety
        if iop[1] == LLOP_IMM
          idx = iop[2]
          idx = 0 if idx < 0 || idx >= cnt
          ln = lanes_ex[idx]
          ins = LLInst.new(:copy, dst_id, ety)
          ins.k0 = ln[0]; ins.v0 = ln[1]
          cur_blk.insts.push(ins)
        else
          acc = lanes_ex[0]
          k = 1
          while k < cnt
            eq_k = ll_emit_icmp_val(fn_ir, cur_blk, :eq, iop[0], [iop[1], iop[2]], [LLOP_IMM, k])
            acc = ll_emit_select_val(fn_ir, cur_blk, ety, eq_k, lanes_ex[k], acc)
            k += 1
          ins = LLInst.new(:copy, dst_id, ety)
          ins.k0 = acc[0]; ins.v0 = acc[1]
          cur_blk.insts.push(ins)
      else
        sop = ll_parse_typed_operand(fn_ir, mod_info, parts[0])
        iop = ll_parse_typed_operand(fn_ir, mod_info, parts[1])
        fn_ir.val_tys[dst_id] = LLTY_I64
        ins = LLInst.new(:extractelement, dst_id, LLTY_I64)
        ins.k0 = sop[1]; ins.v0 = sop[2]
        ins.v1 = iop[2]
        cur_blk.insts.push(ins)
    elsif op_str == "insertelement"
      parts = ll_split_top_commas(rest)
      va_in = ll_split_vec_typed_arg(parts[0])
      lanes_in = ll_resolve_vec_val(fn_ir, mod_info, va_in[0], va_in[1])
      eop = ll_parse_typed_operand(fn_ir, mod_info, parts[1])
      iop = ll_parse_typed_operand(fn_ir, mod_info, parts[2])
      cnt = va_in[0][0]; ety = va_in[0][1]
      out_lanes = []
      if iop[1] == LLOP_IMM
        idx = iop[2]
        k = 0
        while k < cnt
          out_lanes.push(k == idx ? [eop[1], eop[2]] : [lanes_in[k][0], lanes_in[k][1]])
          k += 1
      else
        k = 0
        while k < cnt
          eq_k = ll_emit_icmp_val(fn_ir, cur_blk, :eq, iop[0], [iop[1], iop[2]], [LLOP_IMM, k])
          out_lanes.push(ll_emit_select_val(fn_ir, cur_blk, ety, eq_k, [eop[1], eop[2]], lanes_in[k]))
          k += 1
      fn_ir.vec_lanes[dst_id] = out_lanes
    elsif op_str == "shufflevector"
      parts = ll_split_top_commas(rest)
      va1 = ll_split_vec_typed_arg(parts[0])
      va2 = ll_split_vec_typed_arg(parts[1])
      vam = ll_split_vec_typed_arg(parts[2])
      lanes1 = ll_resolve_vec_val(fn_ir, mod_info, va1[0], va1[1])
      lanes2 = ll_resolve_vec_val(fn_ir, mod_info, va2[0], va2[1])
      cnt1 = va1[0][0]
      m_cnt = vam[0][0]
      mask = ll_resolve_vec_val(fn_ir, mod_info, vam[0], vam[1])
      out_lanes = []
      k = 0
      while k < m_cnt
        ll_vec_unsupported(fn_ir, "shuffle mask " + vam[1]) if mask[k][0] != LLOP_IMM
        mi = mask[k][1]
        mi = 0 if mi < 0 || mi >= 2 * cnt1
        out_lanes.push(mi < cnt1 ? lanes1[mi] : lanes2[mi - cnt1])
        k += 1
      fn_ir.vec_lanes[dst_id] = out_lanes
    elsif op_str == "call"
      # Check inline asm BEFORE quotes: `call i64 asm [sideeffect] "TEMPLATE", "CONSTRAINTS"(args)`
      q1_chk = rest.index("\"")
      pre_q = q1_chk != nil ? rest.slice(0, q1_chk) : rest
      if pre_q.index(" asm ") != nil || pre_q.starts_with?("i64 asm")
        ll_vec_unsupported(fn_ir, "result of inline assembly") if pre_q.starts_with?("<")
        q1 = q1_chk
        q2 = rest.index("\"", q1 + 1)
        tmpl = rest.slice(q1 + 1, q2 - q1 - 1)
        q3 = rest.index("\"", q2 + 1)
        q4 = rest.index("\"", q3 + 1)
        lp_a = ll_index_outside_quotes(rest, 40, q4 + 1)
        rp_a = ll_matching_rparen(rest, lp_a)
        arg_s = rest.slice(lp_a + 1, rp_a - lp_a - 1).strip()
        asm_args = []
        if arg_s != ""
          aitems = ll_split_top_commas(arg_s)
          ai = 0
          while ai < aitems.size()
            asm_args.push(ll_parse_typed_operand(fn_ir, mod_info, aitems[ai]))
            ai += 1
        fn_ir.val_tys[dst_id] = LLTY_I64 if dst_id >= 0
        ins = LLInst.new(:call_asm, dst_id, LLTY_I64)
        ins.pred = rest.slice(q3 + 1, q4 - q3 - 1)
        ins.extra = [tmpl, asm_args]
        cur_blk.insts.push(ins)
      else
        # Normal or indirect call: `[preserve_mostcc] <ret_ty> [@callee | %fptr](<args>) [attrs]`
        if rest.starts_with?("preserve_mostcc ")
          rest = rest.slice(16, cinder_blen(rest) - 16).strip()
        cal_pos = ll_index_outside_quotes(rest, 64, 0)
        pc_pos  = ll_index_outside_quotes(rest, 37, 0)
        if cal_pos < 0 || (pc_pos >= 0 && pc_pos < cal_pos)
          cal_pos = pc_pos
        lp_c = ll_index_outside_quotes(rest, 40, cal_pos)
        rp_c = ll_matching_rparen(rest, lp_c)
        c_ret_s = rest.slice(0, cal_pos).strip()
        cal_tok = rest.slice(cal_pos, lp_c - cal_pos).strip()
        arg_s = rest.slice(lp_c + 1, rp_c - lp_c - 1).strip()
        aitems = arg_s != "" ? ll_split_top_commas(arg_s) : []
        c_ret_s = ll_strip_fast_math(c_ret_s) if scalarize_vecs

        if scalarize_vecs && cal_tok.starts_with?("@llvm.") && (c_ret_s.starts_with?("<") || arg_s.starts_with?("<"))
          intr_v = cal_tok.slice(6, cal_tok.size() - 6)
          ll_lower_vec_intrinsic(fn_ir, mod_info, cur_blk, dst_id, c_ret_s, intr_v, aitems)
        else
          # Extract explicit variadic prototype `ret_ty (t0, t1, ...)` or declared vararg fixed count
          va_fixed = -1
          ret_type_s = c_ret_s
          f_lp = ll_index_outside_quotes(c_ret_s, 40, 0)
          if f_lp >= 0
            f_rp = ll_matching_rparen(c_ret_s, f_lp)
            if f_rp > f_lp && f_rp == cinder_blen(c_ret_s) - 1
              ret_type_s = c_ret_s.slice(0, f_lp).strip()
              sig_s = c_ret_s.slice(f_lp + 1, f_rp - f_lp - 1).strip()
              if sig_s.index("...") != nil
                sig_items = ll_split_top_commas(sig_s)
                si = 0
                while si < sig_items.size()
                  if sig_items[si].strip() == "..."
                    va_fixed = si
                    break
                  si += 1
          if !ret_type_s.starts_with?("{") && !ret_type_s.starts_with?("<") && ret_type_s.index(" ") != nil
            rparts = ret_type_s.split(" ")
            ri = rparts.size() - 1
            while ri > 0 && (rparts[ri] == "" || rparts[ri] == "noundef" || rparts[ri] == "nonnull" || rparts[ri] == "zeroext" || rparts[ri] == "signext" || rparts[ri] == "noalias" || rparts[ri] == "inreg")
              ri -= 1
            ret_type_s = rparts[ri]
          if va_fixed < 0 && cal_tok.starts_with?("@")
            vf_decl = mod_info.vararg_fixed[ll_clean_sym(cal_tok)]
            va_fixed = vf_decl if vf_decl != nil
          ll_vec_unsupported(fn_ir, "result of a call to " + cal_tok) if ret_type_s.ends_with?(">")
          c_ret_ty = ll_type_tag(ret_type_s)
          fn_ir.val_tys[dst_id] = c_ret_ty if dst_id >= 0
          c_args = []
          ai = 0
          while ai < aitems.size()
            c_args.push(ll_parse_typed_operand(fn_ir, mod_info, aitems[ai]))
            ai += 1
          if cal_tok.starts_with?("@llvm.")
            intr = cal_tok.slice(6, cal_tok.size() - 6)
            cur_blk.insts.push(ll_intrinsic_inst(dst_id, c_ret_ty, intr, c_args))
          else
            if cal_tok.starts_with?("@")
              cnm_rt = ll_clean_sym(cal_tok)
              if cnm_rt == "setjmp" || cnm_rt == "_setjmp" || cnm_rt == "sigsetjmp" || cnm_rt == "_sigsetjmp"
                fn_ir.has_returns_twice = true
            cop = ll_parse_operand(fn_ir, mod_info, cal_tok, LLTY_PTR)
            ins = LLInst.new(:call, dst_id, c_ret_ty)
            ins.ty2 = va_fixed
            ins.k0 = cop[0]; ins.v0 = cop[1]
            ins.extra = c_args
            ins.at = ll_call_site(fn_name, full_line)
            cur_blk.insts.push(ins)
    elsif op_str == "freeze"
      va_fz = scalarize_vecs ? ll_split_vec_typed_arg(rest) : nil
      if va_fz != nil
        fn_ir.vec_lanes[dst_id] = ll_resolve_vec_val(fn_ir, mod_info, va_fz[0], va_fz[1])
      else
        sop = ll_parse_typed_operand(fn_ir, mod_info, rest)
        fn_ir.val_tys[dst_id] = sop[0] if dst_id >= 0
        ins = LLInst.new(:copy, dst_id, sop[0])
        ins.k0 = sop[1]; ins.v0 = sop[2]
        cur_blk.insts.push(ins)
    elsif op_str == "fneg"
      rest = ll_strip_fast_math(rest)
      va_fn = scalarize_vecs ? ll_split_vec_typed_arg(rest) : nil
      if va_fn != nil
        lanes_fn = ll_resolve_vec_val(fn_ir, mod_info, va_fn[0], va_fn[1])
        cnt = va_fn[0][0]; ety = va_fn[0][1]
        out_lanes = []
        k = 0
        while k < cnt
          out_lanes.push(ll_emit_bin_val(fn_ir, cur_blk, :fsub, ety, [LLOP_IMM, -9223372036854775808], lanes_fn[k]))
          k += 1
        fn_ir.vec_lanes[dst_id] = out_lanes
      else
        sop = ll_parse_typed_operand(fn_ir, mod_info, rest)
        fn_ir.val_tys[dst_id] = sop[0] if dst_id >= 0
        ins = LLInst.new(:fsub, dst_id, sop[0])
        ins.k0 = LLOP_IMM; ins.v0 = -9223372036854775808
        ins.k1 = sop[1]; ins.v1 = sop[2]
        cur_blk.insts.push(ins)
    else
      # Binary ALU / FP op: `<op> [nsw|nuw|exact|disjoint|fast-math-flags] <ty> <a_val>, <b_val>`
      stripping_flags = true
      while stripping_flags
        if rest.starts_with?("nsw ") || rest.starts_with?("nuw ") || rest.starts_with?("nsz ") || rest.starts_with?("afn ")
          rest = rest.slice(4, rest.size() - 4).strip()
        elsif rest.starts_with?("fast ") || rest.starts_with?("nnan ") || rest.starts_with?("ninf ") || rest.starts_with?("arcp ")
          rest = rest.slice(5, rest.size() - 5).strip()
        elsif rest.starts_with?("exact ")
          rest = rest.slice(6, rest.size() - 6).strip()
        elsif rest.starts_with?("reassoc ")
          rest = rest.slice(8, rest.size() - 8).strip()
        elsif rest.starts_with?("disjoint ") || rest.starts_with?("contract ")
          rest = rest.slice(9, rest.size() - 9).strip()
        else
          stripping_flags = false
      parts = ll_split_top_commas(rest)
      va_bin = scalarize_vecs ? ll_split_vec_typed_arg(parts[0]) : nil
      if va_bin != nil
        a_lanes = ll_resolve_vec_val(fn_ir, mod_info, va_bin[0], va_bin[1])
        b_lanes = ll_resolve_vec_val(fn_ir, mod_info, va_bin[0], parts[1])
        cnt = va_bin[0][0]; ety = va_bin[0][1]
        if !(op_str in ("add" "sub" "mul" "udiv" "sdiv" "urem" "srem" "shl" "lshr" "ashr" "and" "or" "xor" "fadd" "fsub" "fmul" "fdiv" "frem"))
          ll_vec_unsupported(fn_ir, "instruction " + op_str)
        b_sym = op_str.to_sym()
        out_lanes = []
        k = 0
        while k < cnt
          out_lanes.push(ll_emit_bin_val(fn_ir, cur_blk, b_sym, ety, a_lanes[k], b_lanes[k]))
          k += 1
        fn_ir.vec_lanes[dst_id] = out_lanes
      else
        aop = ll_parse_typed_operand(fn_ir, mod_info, parts[0])
        bop = ll_parse_narrow_rhs(fn_ir, mod_info, op_str, parts, aop[0])
        fn_ir.val_tys[dst_id] = aop[0] if dst_id >= 0
        ins = LLInst.new(op_str.to_sym(), dst_id, aop[0])
        ins.k0 = aop[1]; ins.v0 = aop[2]
        ins.k1 = bop[0]; ins.v1 = bop[1]
        cur_blk.insts.push(ins)
    ll_define_forward_lanes(fn_ir, cur_blk, dst_id) if scalarize_vecs && dst_id >= 0

  if whole_vecs && !ll_finish_vec128?(fn_ir)
    return ll_parse_function_text(src, src_ptr, mod_info, span, assign_slots, false)
  if scalarize_vecs
    fn_ir.vec_forward.each -> (vid, lanes)
      ll_vec_unsupported(fn_ir, "operand (value " + vid.to_s() + " is not defined as a vector)") if lanes != nil
  ll_assign_stack_slots(fn_ir) if assign_slots
  fn_ir

# Successor `i` of the block ending in `term` (nil for an empty block), or -1 past the last one.
-> ll_term_succ(term, i)
  return -1 if term == nil
  term.succ_at(i)

# Dominator tree of the CFG rooted at block 0 (Cooper, Harvey & Kennedy, "A Simple, Fast Dominance
# Algorithm"). Return the immediate dominator of each block and the
# reachable blocks in postorder. Unreachable blocks have idom -1.
-> ll_immediate_dominators(fn_ir, preds, loops_only = false)
  blocks = fn_ir.blocks
  nb = blocks.size()
  terms = Array.new(nb, nil)
  bi = 0
  while bi < nb
    bis = blocks[bi].insts
    terms[bi] = bis.size() > 0 ? bis[bis.size() - 1] : nil
    bi += 1
  po = Array.new(nb, -1)
  order = []
  # Use -1 for unseen, -2 for the active DFS path. A numbered
  # backward edge need not form a cycle after inlining.
  cyclic = false
  st_b = [0]
  st_i = [0]
  po[0] = -2
  while st_b.size() > 0
    top = st_b.size() - 1
    b = st_b[top]
    i = st_i[top]
    s = ll_term_succ(terms[b], i)
    if s >= 0
      st_i[top] = i + 1
      if po[s] == -1
        po[s] = -2
        st_b.push(s)
        st_i.push(0)
      elsif po[s] == -2
        cyclic = true
    else
      st_b.pop()
      st_i.pop()
      po[b] = order.size()
      order.push(b)
  return nil if loops_only && !cyclic
  idom = Array.new(nb, -1)
  idom[0] = 0
  changed = true
  while changed
    changed = false
    oi = order.size() - 1
    while oi >= 0
      b = order[oi]
      if b != 0
        ps = preds[b]
        if ps.size() == 1
          # The unique incoming edge is a tree edge for a reachable
          # non-entry block. Its immediate dominator never changes.
          idom[b] = ps[0]
          oi -= 1
          next
        nd = -1
        pi = 0
        while pi < ps.size()
          p = ps[pi]
          if idom[p] >= 0
            if nd < 0
              nd = p
            else
              x = p
              y = nd
              while x != y
                while po[x] < po[y]
                  x = idom[x]
                while po[y] < po[x]
                  y = idom[y]
              nd = x
          pi += 1
        if nd != idom[b]
          idom[b] = nd
          changed = true
      oi -= 1
    # On a DAG the first reverse postorder visit sees every predecessor.
    break if !cyclic
  [idom, order]

# DFS intervals give constant-time dominance tests. For reachable
# blocks, a dominates b iff tin[a] <= tin[b] and tout[b] <= tout[a].
-> ll_dom_tree_intervals(fn_ir, preds, loops_only = false)
  tree = ll_immediate_dominators(fn_ir, preds, loops_only)
  return nil if tree == nil
  idom = tree[0]
  order = tree[1]
  nb = idom.size()
  first_kid = Array.new(nb, -1)
  next_sib = Array.new(nb, -1)
  oi = 0
  while oi < order.size()
    b = order[oi]
    if b != 0
      d = idom[b]
      next_sib[b] = first_kid[d]
      first_kid[d] = b
    oi += 1
  tin = Array.new(nb, -1)
  tout = Array.new(nb, -1)
  clk = 1
  tin[0] = 0
  st_b = [0]
  st_c = [first_kid[0]]
  while st_b.size() > 0
    top = st_b.size() - 1
    c = st_c[top]
    if c >= 0
      st_c[top] = next_sib[c]
      tin[c] = clk
      clk += 1
      st_b.push(c)
      st_c.push(first_kid[c])
    else
      tout[st_b[top]] = clk
      clk += 1
      st_b.pop()
      st_c.pop()
  [tin, tout]

# Let the update at the end of a loop write directly into its header PHI.
# Pinned slots have block-level live ranges. Both values must already be live
# in the latch, and only the PHI edge may use the result outside that block.
-> ll_coalesce_latch(fn_ir, tail, hdr, blk_weight, w_uses, buf)
  insts = fn_ir.blocks[tail].insts
  phis = fn_ir.blocks[hdr].phis
  n = insts.size()
  return nil if tail == hdr || n < 2 || n > 48 || insts[n - 1].op != :br
  slots = fn_ir.val_slot
  in_memory = 0
  phis.each ->(ph)
    in_memory += 1 if slots[ph.dst] < LL_REG_SLOT
  return nil if in_memory == 0 || in_memory > 4
  incoming = {}
  on_edge = {}
  phis.each ->(ph)
    ph.extra.each ->(pr)
      if pr[0] == tail && pr[1] == LLOP_VAL
        incoming[ph.dst] = pr[2]
        on_edge[pr[2]] = true

  pi = 0
  while pi < phis.size()
    ph = phis[pi]
    pi += 1
    old = ph.dst
    id = incoming[old]
    # An old value used as another PHI input must survive the parallel copy.
    next if id == nil || on_edge[old] || slots[id] == slots[old] || slots[id] >= LL_REG_SLOT || slots[old] >= LL_REG_SLOT
    next if ph.ty != LLTY_I64 && ph.ty != LLTY_F64 && ph.ty != LLTY_F32
    next if fn_ir.val_tys[id] != ph.ty
    last = -1
    def_at = -1
    local_reads = 0
    ii = 0
    while ii < n - 1
      ins = insts[ii]
      if ins.dst == id
        op = ins.op
        # A scalar call returns after all of its arguments have been read.
        if op == :call || op == :add || op == :sub || op == :mul || op == :shl || op == :lshr || op == :ashr || op == :and || op == :or || op == :xor || op == :select || op == :fadd || op == :fsub || op == :fmul || op == :fdiv || (op == :intrinsic && (ins.pred == "fmuladd.f64" || ins.pred == "fma.f64"))
          def_at = ii
      count = ins.collect_val_uses(buf, -1)
      j = 0
      while j < count
        last = ii if buf[j] == old
        local_reads += 1 if buf[j] == id
        j += 1
      ii += 1
    next if last < 0 || last > def_at || local_reads + 1 != fn_ir.val_uses[id]
    score = blk_weight + w_uses[id]
    weights = fn_ir.slot_uses
    weights[slots[id]] -= score
    weights[slots[old]] += score
    slots[id] = slots[old]
  nil

# Recognize a load tested for zero immediately before the branch.
# The comparison has no other consumer. Callers check where the
# loaded word itself remains live beyond the branch.
-> ll_checked_load?(insts, jump, id, uses)
  return false if jump < 2
  br = insts[jump]
  cmp = insts[jump - 1]
  load = insts[jump - 2]
  return false if br.op != :cond_br || br.k0 != LLOP_VAL || br.v0 != cmp.dst
  return false if cmp.op != :icmp || cmp.k0 != LLOP_VAL || cmp.v0 != id || uses[cmp.dst] != 1
  return false if cmp.k1 != LLOP_IMM || cmp.v1 != 0 || (cmp.pred != :eq && cmp.pred != :ne)
  load.op == :load && load.dst == id && load.ty == LLTY_I64

# A PHI reads its input at the predecessor's jump. In a group of
# parallel copies, several producers can be local to that edge. Keep
# each live through the jump, including the other producers' writes.
-> ll_local_phi_inputs(blocks, uses, pinned, last_use, scan_limit)
  direct = []
  blocks.each ->(block)
    block.phis.each ->(ph)
      next if ph.ty != LLTY_I64 && ph.ty != LLTY_F32 && ph.ty != LLTY_F64
      ph.extra.each ->(edge)
        next if edge[1] != LLOP_VAL
        id = edge[2]
        next if uses[id] != 1 && (uses[id] != 2 || ph.ty != LLTY_I64 || block.phis.size() != 1)
        insts = blocks[edge[0]].insts
        jump = insts.size() - 1
        if uses[id] == 2
          if ll_checked_load?(insts, jump, id, uses)
            pinned[id] = false
            last_use[id] = jump
          next
        next if jump < 1 || insts[jump].op != :br
        # Bound the search per input and leave values spanning a
        # clobber in their original, pinned slots.
        at = jump - 1
        while at >= 0
          producer = insts[at]
          if producer.dst == edge[2] && producer.ty == ph.ty
            pinned[producer.dst] = false
            last_use[producer.dst] = jump
            # A final scalar instruction reads its operands before it
            # writes the result. A sole PHI has no parallel copies that
            # could still need the old contents of its destination.
            if ph.ty == LLTY_I64 && block.phis.size() == 1 && at == jump - 1 && insts[jump].v0 == block.id
              op = producer.op
              if op == :call || op == :add || op == :sub || op == :and || op == :or || op == :xor
                direct.push([producer.dst, ph.dst])
            break
          break if block.phis.size() == 1 || jump - at >= scan_limit || producer.clobbers_scratch_regs?()
          at -= 1
  direct

# A conditional loop arm can reuse a common-path load's register
# once that load dies. The zero test and the direct call are the
# only uses. A single predecessor limits the lifetime to two blocks.
# The caller has ruled out clobbers before either use.
-> ll_checked_call_slot(blocks, preds, uses, id, db, target, fast_live, pool)
  return -1 if preds[target].size() != 1 || preds[target][0] != db
  arm = blocks[target].insts
  return -1 if arm.size() == 0 || arm[0].op != :call
  insts = blocks[db].insts
  return -1 if !ll_checked_load?(insts, insts.size() - 1, id, uses)
  dw = db >> 5
  tw = target >> 5
  def_bit = 1 << (db & 31)
  use_bit = 1 << (target & 31)
  i = 0
  while i < fast_live.size()
    live = fast_live[i]
    if (live[dw] & def_bit) == 0 && (live[tw] & use_bit) == 0
      live[dw] = live[dw] | def_bit
      live[tw] = live[tw] | use_bit
      return pool[i]
    i += 1
  -1

# In a large CFG transpose the live sets. Each block records the homes
# occupied there, separately for integers and floats. One predecessor walk
# gives all conflicts, even when only a few blocks out of thousands are live.
# Give the nested loop core (1024 * 16) first choice, then ordinary
# loop values, then cold paths. A truncated walk, an
# unknown incoming edge or a full bank always leaves a private slot.
-> ll_large_colors(preds, pinned, slots, val_tys, def_blk, use_blks, w_uses)
  nb = preds.size()
  nv = pinned.size()
  colors = Array.new(nv, -1)
  seen = Array.new(nb, -1)
  g = Array.new(nb, 0)
  f = Array.new(nb, 0)
  budget = (nb + nv) * 32
  phase = 0
  while phase < 3
    id = -1
    while id + 1 < nv
      id += 1
      next if !pinned[id] || slots[id] >= 0
      score = w_uses[id]
      next if (score >= 16384 ? 0 : (score >= 32 ? 1 : 2)) != phase
      db = def_blk[id]
      next if db < 0
      vt = val_tys[id]
      next if vt == LLTY_HFA4D || vt == LLTY_I128 || vt == LLTY_V2I64 || vt == LLTY_OV64 || vt == LLTY_HFA2D
      fp = vt == LLTY_F64 || vt == LLTY_F32 || vt == LLTY_F16
      bank = fp ? f : g
      mask = bank[db]
      next if mask == 0xffffffff
      seen[db] = id
      live = [db]
      ub = use_blks[id]
      if ub != nil
        ui = 0
        while ui < ub.size()
          b = ub[ui]
          if seen[b] != id
            seen[b] = id
            live.push(b)
          ui += 1
      i = 1
      while i < live.size()
        b = live[i]
        mask = mask | bank[b]
        ps = preds[b]
        if ps.size() == 0 || mask == 0xffffffff
          mask = 0xffffffff
          break
        budget -= ps.size()
        return colors if budget < 0
        j = 0
        while j < ps.size()
          p = ps[j]
          if seen[p] != id
            seen[p] = id
            live.push(p)
          j += 1
        i += 1
      next if mask == 0xffffffff
      color = 0
      while (mask & (1 << color)) != 0
        color += 1
      bit = 1 << color
      colors[id] = fp ? color + 32 : color
      i = 0
      while i < live.size()
        b = live[i]
        bank[b] = bank[b] | bit
        i += 1
    phase += 1
  colors

# Compact linear-scan stack & virtual-slot allocator:
#   - Allocates static `alloca` buffers at `[0 .. alloca_bytes)`.
#   - Separates 64-bit integer/ptr vs 64-bit floating-point intra-block pool slots (`pool_slots_g` / `pool_slots_f`),
#     tracking exact per-slot dynamic/static use counts so backends can promote the hottest scalar slots
#     directly into hardware registers (`R_X19..R_X26` / `R_D8..R_D15` on ARM64, `RBX, R12..R14` on x86_64)!
# `homes`, if given, has the slot number (from LL_REG_SLOT on) of each value that lives in a register the caller
# chose, and -1 for the others.
-> ll_assign_stack_slots(fn_ir, coalesce_latches = false, fixed_values = nil, homes = nil)
  nv = fn_ir.n_vals
  blocks = fn_ir.blocks
  val_tys = fn_ir.val_tys
  nb = blocks.size()
  def_blk = Array.new(nv, -1)
  last_use = Array.new(nv, -1)
  pinned = Array.new(nv, false)
  uses = Array.new(nv, 0)
  w_uses = Array.new(nv, 0)

  # Build CFG predecessors and natural-loop depth via reverse-BFS from back-edges!
  preds = []
  bi = 0
  while bi < nb
    preds.push([])
    bi += 1
  back_edges = []
  bi = 0
  while bi < nb
    bis = blocks[bi].insts
    if bis.size() > 0
      term = bis[bis.size() - 1]
      t_op = term.op
      if t_op == :br
        t0 = term.v0
        preds[t0].push(bi)
        back_edges.push([bi, t0]) if t0 > 0 && t0 <= bi
      elsif t_op == :cond_br
        t1 = term.v1
        t2 = term.v2
        preds[t1].push(bi)
        back_edges.push([bi, t1]) if t1 > 0 && t1 <= bi
        if t2 != t1
          preds[t2].push(bi)
          back_edges.push([bi, t2]) if t2 > 0 && t2 <= bi
      elsif t_op == :switch
        t1 = term.v1
        preds[t1].push(bi)
        back_edges.push([bi, t1]) if t1 > 0 && t1 <= bi
        cases = term.extra
        ci = 0
        while ci < cases.size()
          sb = cases[ci][1]
          preds[sb].push(bi)
          back_edges.push([bi, sb]) if sb > 0 && sb <= bi
          ci += 1
    bi += 1

  # A loop may have several backedges (e.g. either side of a release
  # guard). Count distinct headers, not latches, when ranking spills.
  # Headers are positive block IDs. Zero means outside a loop, -1
  # means nested. The cost model saturates at two levels.
  loop_header = Array.new(nb, 0)
  fn_ir.loop_headers = nil
  fn_ir.has_loop_call = false
  loop_core = nil
  dom_tin = nil
  dom_tout = nil
  seen_at = Array.new(nb, -1)   # seen_at[b] == bei: `b` visited by the walk for back edge `bei`
  bei = 0
  while bei < back_edges.size()
    tail = back_edges[bei][0]
    hdr = back_edges[bei][1]
    # A "back edge" here is any edge to a lower-numbered block; inlining makes many that are not loops
    # (a continuation block jumping back to its caller's successors). When the entry reaches `tail` without
    # passing `hdr` (a reachable `tail` that `hdr` does not dominate), the walk below would cross most of the
    # function before reaching the entry and then discard the result; the dominator tree answers that directly.
    if tail != hdr
      if dom_tin == nil
        # An inlined continuation may jump to an earlier block in
        # an acyclic graph. No reachable loop needs a weight there.
        dom_iv = ll_dom_tree_intervals(fn_ir, preds, true)
        break if dom_iv == nil
        dom_tin = dom_iv[0]
        dom_tout = dom_iv[1]
      if dom_tin[tail] >= 0 && !(dom_tin[hdr] >= 0 && dom_tin[hdr] <= dom_tin[tail] && dom_tout[tail] <= dom_tout[hdr])
        bei += 1
        next
    seen_at[hdr] = bei
    wl = []
    if tail != hdr
      seen_at[tail] = bei
      wl.push(tail)
    hit_entry = false
    wi = 0
    while wi < wl.size() && !hit_entry
      cur = wl[wi]
      wi += 1
      ps = preds[cur]
      pi = 0
      while pi < ps.size()
        p = ps[pi]
        if p == 0
          hit_entry = true
          break
        if seen_at[p] != bei
          seen_at[p] = bei
          wl.push(p)
        pi += 1
    if !hit_entry
      # Keep the actual heads for layout. A numerically backward edge
      # may just be the continuation of an inlined function.
      fn_ir.loop_headers = {} if fn_ir.loop_headers == nil
      fn_ir.loop_headers[hdr] = true
      old = loop_header[hdr]
      loop_header[hdr] = old == 0 || old == hdr ? hdr : -1
      # In larger loops, mutually exclusive inlined arms can share a
      # spill slot whose summed uses outweigh an induction variable.
      # Dominators of this latch run on every trip through it.
      rank_core = coalesce_latches && wl.size() >= 8 && dom_tin != nil && dom_tin[tail] >= 0
      if rank_core
        loop_core = Array.new(nb, false) if loop_core == nil
        loop_core[hdr] = true
      wi = 0
      while wi < wl.size()
        member = wl[wi]
        if rank_core && dom_tin[member] <= dom_tin[tail] && dom_tout[tail] <= dom_tout[member]
          loop_core[member] = true
        old = loop_header[member]
        loop_header[member] = old == 0 || old == hdr ? hdr : -1
        wi += 1
    bei += 1

  # Identify cold/slow blocks so overflow/raise arms inside loops never steal registers from hot paths!
  blk_is_cold = Array.new(nb, false)
  bi = 0
  while bi < nb
    # Only loop arms consult the call flags of either successor.
    # Outside a cycle only the terminal unreachable affects weight.
    insts = blocks[bi].insts
    if insts.size() > 0 && insts[insts.size() - 1].op == :unreachable
      blk_is_cold[bi] = true
    bi += 1

  blk_w = Array.new(nb, 1)
  bi = 0
  while bi < nb
    if blk_is_cold[bi]
      blk_w[bi] = 0
    elsif loop_header[bi] != 0
      # A conditional call still reserves the loop loan area even if
      # its execution weight is the same as an out-of-loop exit.
      fn_ir.has_loop_call = true if !fn_ir.has_loop_call && blocks[bi].has_call?()
      is_cold_arm = false
      if preds[bi].size() == 1
        p = preds[bi][0]
        pblk = blocks[p]
        if pblk.insts.size() > 0
          pt = pblk.insts[pblk.insts.size() - 1]
          if pt.op == :cond_br
            other = pt.v1 == bi ? pt.v2 : pt.v1
            if other != bi && blocks[bi].has_call?()
              is_cold_arm = !blocks[other].has_call?()
      blk_w[bi] = is_cold_arm ? 1 : (loop_header[bi] > 0 ? 32 : 1024)
      if loop_core != nil && loop_core[bi] && !is_cold_arm
        # Keep the bonus below the 32x step for a nested loop.
        blk_w[bi] *= 16
    else
      blk_w[bi] = 1
    bi += 1

  fn_ir.block_weights = back_edges.size() > 0 ? blk_w : nil
  i = 0
  while i < fn_ir.n_params
    def_blk[i] = 0
    pinned[i] = true
    i += 1

  # Never coalesce stack slots across implicit `setjmp`/`longjmp` exception edges:
  # error blocks ending in `w_raise` -> `unreachable` have no explicit CFG edge back to
  # the `setjmp`/`rescue` block, so backward-walk liveness would reuse slots live after rescue!
  large = nb > 400 || nv > 2000
  do_coal = !fn_ir.has_returns_twice && (!large || coalesce_latches)
  sparse = large && do_coal
  use_blks = do_coal ? Array.new(nv, nil) : nil
  # A load on the loop's common path can feed several inlined arms
  # without surviving a call. Track clobbers only where we already
  # compute exact live sets and know which blocks dominate the latch.
  track_loads = loop_core != nil && !large && do_coal
  clobbers = track_loads ? Array.new(nb, false) : nil
  no_fast = track_loads ? Array.new(nv, false) : nil
  base_uses = track_loads ? Array.new(fn_ir.n_params, 0) : nil
  prefer = nil
  ic_sid = fn_ir.ic_sym_id
  ic_live = false
  max_phis_in_blk = 0
  ubuf = [0, 0, 0, 0]   # the values one instruction uses (`LLInst#collect_val_uses`)
  bi = 0
  while bi < nb
    blk = blocks[bi]
    uw = blk_w[bi]
    phis = blk.phis
    np = phis.size()
    max_phis_in_blk = np if np > max_phis_in_blk
    pi = 0
    while pi < np
      ph = phis[pi]
      pd = ph.dst
      no_fast[pd] = true if track_loads
      pinned[pd] = true
      def_blk[pd] = bi
      w_uses[pd] = w_uses[pd] + uw
      prs = ph.extra
      k = 0
      while k < prs.size()
        pr = prs[k]
        if pr[1] == LLOP_VAL
          u = pr[2]
          pinned[u] = true
          no_fast[u] = true if track_loads
          uses[u] = uses[u] + 1
          w_uses[u] = w_uses[u] + blk_w[pr[0]]
          # A spilled incoming value needs its own reload on every
          # PHI edge, even if the predecessor is a short cold exit.
          w_uses[u] += 16 if sparse && fn_ir.block_weights != nil
          if do_coal
            ub = use_blks[u]
            if ub == nil
              ub = []; use_blks[u] = ub
            ub.push(pr[0])
            # A conditional edge needs a separate copy block if any
            # PHI changes homes. Try its existing slot before first fit.
            if coalesce_latches && !large && u < pd && val_tys[u] == ph.ty
              pred = blocks[pr[0]].insts
              if pred.size() > 0 && pred[pred.size() - 1].op == :cond_br
                prefer = Array.new(nv, -1) if prefer == nil
                prefer[pd] = u
        elsif pr[1] == LLOP_SYM && pr[2] == ic_sid
          ic_live = true
        k += 1
      pi += 1

    insts = blk.insts
    n_in = insts.size()
    ii = 0
    last_call = -1
    while ii < n_in
      ins = insts[ii]
      kills = track_loads && ins.clobbers_scratch_regs?()
      if track_loads
        # A direct call reads x13/x14 before overwriting them. Other
        # clobbers and all later reads need a stable home.
        if kills && (ins.op != :call || ins.clobbers_operand_regs?())
          clobbers[bi] = true
        if ins.op == :gep && ins.k0 == LLOP_VAL && ins.v0 < fn_ir.n_params && loop_core[bi]
          base_uses[ins.v0] += uw
      d = ins.dst
      if d >= 0
        is_alloca = ins.op == :alloca
        no_fast[d] = true if track_loads && ins.op != :load
        def_blk[d] = bi
        # Seed the interval at its definition. Even a value first read
        # after a call can share a saved home with a disjoint CFG arm.
        last_use[d] = ii if sparse
        w_uses[d] = w_uses[d] + uw if uw >= 32 && !is_alloca
        vt = val_tys[d]
        if vt == LLTY_I128 || vt == LLTY_V2I64 || vt == LLTY_OV64 || vt == LLTY_HFA2D || vt == LLTY_HFA4D || is_alloca
          pinned[d] = true
      # Every value operand counts as a use; one defined in another block pins the value to its own slot.
      nu = ins.collect_val_uses(ubuf, ic_sid)
      if nu < 0
        ic_live = true
        nu = -1 - nu
      ui = 0
      while ui < nu
        u = ubuf[ui]
        uses[u] = uses[u] + 1
        w_uses[u] = w_uses[u] + uw
        no_fast[u] = true if track_loads && clobbers[bi]
        if def_blk[u] != bi
          pinned[u] = true
          if do_coal
            ub = use_blks[u]
            if ub == nil
              ub = []; use_blks[u] = ub
            ub.push(bi)
        else
          # A call consumes its arguments before the clobber and
          # produces its result afterwards. Only pin crossing values.
          if last_call >= 0 && last_use[u] >= 0 && last_use[u] <= last_call && insts[last_call].dst != u
            if val_tys[u] == LLTY_I64 || (sparse && val_tys[u] == LLTY_PTR)
              pinned[u] = true
          last_use[u] = ii
        ui += 1
      last_call = ii if ins.op == :call && coalesce_latches && do_coal && (sparse || uw >= 32)
      clobbers[bi] = true if kills
      ii += 1
    bi += 1

  direct_inputs = nil
  if coalesce_latches && !fn_ir.has_returns_twice && max_phis_in_blk > 0
    # A fixed register takes one callee-save away from the loop. Look
    # further back for scratch candidates only under that pressure.
    direct_inputs = ll_local_phi_inputs(blocks, uses, pinned, last_use, fixed_values == nil ? 1 : 32)
  fn_ir.uses_ic = (ic_sid >= 0 && ic_live)
  fn_ir.val_uses = uses
  slots = Array.new(nv, -1)
  cur_off = ((fn_ir.alloca_bytes + 15) / 16) * 16
  slot_is_fp = {}     # byte_offset -> bool (`true` = f64/f32 scalar, `false` = 64-bit GPR scalar; nil = 16-byte wide)
  slot_uses = {}      # byte_offset -> loop-weighted score (1 + w_uses)
  fast_slots = {}     # byte_offset -> caller-saved temporary index on ARM64

  # All these SSA IDs denote the same address in a dedicated register.
  # Give them a single home outside the coalescing and promotion pools.
  fixed_slot = -1
  if fixed_values != nil
    fixed_slot = cur_off
    fixed_values.each ->(id)
      pinned[id] = true
      slots[id] = cur_off
    slot_is_fp[cur_off] = false
    slot_uses[cur_off] = 0
    cur_off += 8
  if homes != nil
    vi = 0
    while vi < nv
      if homes[vi] >= 0
        pinned[vi] = true
        slots[vi] = homes[vi]
      vi += 1

  # 1. Assign pinned slots with exact SSA live-block disjointness coalescing (sequential loops share x19..x28!)
  # Live-block sets are bitsets, 32 blocks per word.
  coal_g_slots = []   # [slot_off, live_blks_bits]
  coal_f_slots = []   # [slot_off, live_blks_bits]
  candidate = prefer == nil ? nil : Array.new(nv, -1)
  # A slot's live set only grows. Values defined in the same block
  # can skip every leading slot already live in that block, even
  # when their other uses differ. Keep the two register banks apart.
  busy_g = do_coal ? Array.new(nb, 0) : nil
  busy_f = do_coal ? Array.new(nb, 0) : nil
  n_lw = (nb + 31) >> 5
  colors = sparse ? ll_large_colors(preds, pinned, slots, val_tys, def_blk, use_blks, w_uses) : nil
  homes = colors == nil ? nil : Array.new(64, -1)
  # Once interference is settled, balance loop frequency against the
  # static loads and stores saved by promoting a shared home. In large
  # inlined functions a single nested loop can otherwise displace
  # hundreds of uses on separate paths. Count one definition plus its
  # reads at half an ordinary loop weight. Keep this cost on the SSA value
  # so a later latch coalesce transfers the entire score.
  if sparse && fn_ir.block_weights != nil
    vi = 0
    while vi < nv
      w_uses[vi] += (uses[vi] + 1) * 16 if uses[vi] > 0
      vi += 1
  # Reserve at most x13 and x14, leaving x15 and x8 for local temps
  # even in blocks where both loads are live.
  fast_pool_g = []
  fast_live = track_loads ? [] : nil
  vi = 0
  while vi < nv
    if pinned[vi] && slots[vi] < 0
      vt = val_tys[vi]
      sz = vt == LLTY_HFA4D ? 32 : ((vt == LLTY_I128 || vt == LLTY_V2I64 || vt == LLTY_OV64 || vt == LLTY_HFA2D) ? 16 : 8)
      if sz >= 16
        cur_off = ((cur_off + 15) / 16) * 16
        slots[vi] = cur_off
        cur_off += sz
      else
        is_fp_v = (vt == LLTY_F64 || vt == LLTY_F32 || vt == LLTY_F16)
        reused = -1
        db = def_blk[vi]
        if colors != nil
          color = colors[vi]
          if color >= 0
            reused = homes[color]
            homes[color] = cur_off if reused < 0
        elsif do_coal && db >= 0
          # Compute exact set of blocks where `vi` is live by backward walk from uses to `def_blk[vi]`.
          lbits = Array.new(n_lw, 0)
          # Touch only the live part of this bitset when comparing a
          # slot. Try the defining word first to reject conflicts early.
          def_word = db >> 5
          first_word = def_word
          last_word = def_word
          def_bit = 1 << (db & 31)
          lbits[def_word] = def_bit
          ub = use_blks[vi]
          fast = track_loads && fast_live.size() < 2 && db > 0 && loop_core[db] && ub != nil && !is_fp_v && !no_fast[vi]
          ok_walk = true
          if ub != nil
            wl_l = []
            ui = 0
            while ui < ub.size()
              b0 = ub[ui]
              if ((lbits[b0 >> 5] >> (b0 & 31)) & 1) == 0
                wk = b0 >> 5
                first_word = wk if wk < first_word
                last_word = wk if wk > last_word
                lbits[wk] = lbits[wk] | (1 << (b0 & 31))
                wl_l.push(b0)
              ui += 1
            wi_l = 0
            while wi_l < wl_l.size() && ok_walk
              cb = wl_l[wi_l]
              wi_l += 1
              ps = preds[cb]
              if ps.size() == 0 && cb != db
                ok_walk = false
                break
              pk = 0
              while pk < ps.size()
                pb = ps[pk]
                # Check every live-out edge, including predecessors
                # already visited as uses on a different path.
                fast = false if fast && clobbers[pb]
                if ((lbits[pb >> 5] >> (pb & 31)) & 1) == 0
                  wk = pb >> 5
                  first_word = wk if wk < first_word
                  last_word = wk if wk > last_word
                  lbits[wk] = lbits[wk] | (1 << (pb & 31))
                  wl_l.push(pb) if pb != db
                pk += 1
          if ok_walk && fast
            reused = cur_off
            cur_off += 8
            slot_is_fp[reused] = false
            slot_uses[reused] = 0
            fast_slots[reused] = fast_pool_g.size()
            fast_pool_g.push(reused)
            fast_live.push(lbits)
          elsif ok_walk && track_loads && fast_live.size() > 0 && loop_header[db] != 0 && !no_fast[vi] && !clobbers[db]
            if uses[vi] == 2 && ub != nil && ub.size() == 1
              reused = ll_checked_call_slot(blocks, preds, uses, vi, db, ub[0], fast_live, fast_pool_g)
          if ok_walk && reused < 0
            clist = is_fp_v ? coal_f_slots : coal_g_slots
            busy = is_fp_v ? busy_f : busy_g
            first = busy[db]
            hint = prefer != nil && prefer[vi] >= 0 ? candidate[prefer[vi]] : -1
            cursor = first
            ci = first
            while cursor < clist.size()
              if hint > cursor
                ci = hint
                hint = -1
              else
                ci = cursor
                cursor += 1
              cs_bits = clist[ci][1]
              if (cs_bits[def_word] & lbits[def_word]) != 0
                first += 1 if ci == first && (cs_bits[def_word] & def_bit) != 0
                next
              conflict = false
              wk = first_word
              while wk <= last_word
                if (cs_bits[wk] & lbits[wk]) != 0
                  conflict = true
                  break
                wk += 1
              if !conflict
                reused = clist[ci][0]
                wk = first_word
                while wk <= last_word
                  cs_bits[wk] = cs_bits[wk] | lbits[wk]
                  wk += 1
                break
            if reused < 0
              reused = cur_off
              cur_off += 8
              slot_is_fp[reused] = is_fp_v
              slot_uses[reused] = 0
              ci = clist.size()
              clist.push([reused, lbits])
            candidate[vi] = ci if candidate != nil
            busy[db] = first == ci ? first + 1 : first
        if reused >= 0
          slots[vi] = reused
          slot_uses[reused] = slot_uses[reused] + (uses[vi] > 0 ? (blk_w[db >= 0 ? db : 0] + w_uses[vi]) : 0)
        else
          slots[vi] = cur_off
          slot_is_fp[cur_off] = is_fp_v
          slot_uses[cur_off] = (uses[vi] > 0 ? (blk_w[db >= 0 ? db : 0] + w_uses[vi]) : 0)
          cur_off += 8
    vi += 1

  # The PHI now has a stable slot. Write straight to it instead of
  # allocating a scratch slot and charging a copy to the edge.
  if direct_inputs != nil
    direct_inputs.each ->(pair)
      src = pair[0]
      dest = slots[pair[1]]
      if !pinned[src] && dest >= 0
        slots[src] = dest
        pinned[src] = true

  # 2. Intra-block linear-scan reuse:
  #    - Call-free 8-byte GPR temps get x13..x15 and x8, then unused argument registers.
  #    - Temps crossing calls/i128/asm use callee-saved candidate `pool_slots_g` / `pool_slots_f`.
  arg_pool = []
  pool_slots_g = []
  pool_slots_f = []
  # A value live over a call must not disqualify an unrelated hot
  # temporary that happens to reuse the same stack offset.
  across_calls = []
  fp_pref = nil
  fast_fp = nil
  # One release per instruction is common. Reuse the schedule across
  # blocks, allocating an overflow list only for coincident last uses.
  release_pool = []
  release_slot = []
  overflow = []
  c_pref = [0]   # reused across blocks; entries past this block's `n_in` are never read
  bi = 0
  while bi < nb
    blk = blocks[bi]
    insts = blk.insts
    n_in = insts.size()
    # Pure control blocks and blocks defining only pinned values
    # have no local live intervals to allocate.
    first = 0
    while first < n_in
      dst = insts[first].dst
      break if dst >= 0 && !pinned[dst]
      first += 1
    if first == n_in
      bi += 1
      next
    # Prefix count of instructions in `blk` that clobber caller-saved `R_X13..R_X15`
    while c_pref.size() < n_in + 1
      c_pref.push(0)
      release_pool.push(nil)
      release_slot.push(0)
      overflow.push(nil)
    c_pref[first] = 0
    ii = first
    while ii < n_in
      ins = insts[ii]
      clobber = ins.clobbers_scratch_regs?()
      # The prologue resolved this TLS address into a fixed register.
      # Only a real resolver call interrupts a local live interval.
      if clobber && fixed_slot >= 0 && ins.dst >= 0 && slots[ins.dst] == fixed_slot && ins.op == :intrinsic && ins.pred == "threadlocal.address.p0"
        clobber = false
      c_pref[ii + 1] = c_pref[ii] + (clobber ? 1 : 0)
      ii += 1

    free_arg = nil
    arg_base = 0
    free_fg = []
    pi = fast_pool_g.size() - 1
    while pi >= 0
      if fast_live == nil || pi >= fast_live.size() || (fast_live[pi][bi >> 5] & (1 << (bi & 31))) == 0
        free_fg.push(fast_pool_g[pi])
      pi -= 1
    # The free lists of the (large) pools start as the whole pool, reversed, so that pops yield pool[0],
    # pool[1], ... once the slots released in this block are used up. Kept lazily: `free_g` holds only
    # the released slots, and `g_base` walks the pool slots not handed out yet in this block.
    free_g = []
    g_base = 0
    g_lim = pool_slots_g.size()
    free_f = []
    f_base = 0
    f_lim = pool_slots_f.size()
    slow_f = nil
    slow_base = 0
    slow_lim = across_calls.size()
    fp_ready = false
    ii = first
    while ii < n_in
      d = insts[ii].dst
      if d >= 0 && !pinned[d]
        vt = val_tys[d]
        is_f = (vt == LLTY_F64 || vt == LLTY_F32 || vt == LLTY_F16)
        lu = last_use[d]
        if is_f
          crosses = false
          # The call consumes all arguments before overwriting the FP pool.
          end_pos = lu > ii && insts[lu].op == :call ? lu : lu + 1
          if lu > ii && c_pref[end_pos] != c_pref[ii + 1]
            # Build this prefix only for blocks where the general
            # clobber set would force a floating value out of a register.
            if !fp_ready
              fp_pref = [0] if fp_pref == nil
              while fp_pref.size() <= n_in
                fp_pref.push(0)
              pi = 0
              while pi < n_in
                fp_pref[pi + 1] = fp_pref[pi] + (insts[pi].clobbers_fp_scratch?() ? 1 : 0)
                pi += 1
              fp_ready = true
            crosses = fp_pref[end_pos] != fp_pref[ii + 1]
          if crosses
            slow_f = [] if slow_f == nil
          free_pool = crosses ? slow_f : free_f
          sl = 0
          if free_pool.size() > 0
            sl = free_pool.pop()
          elsif crosses && slow_base < slow_lim
            sl = across_calls[slow_base]
            slow_base += 1
          elsif !crosses && f_base < f_lim
            sl = pool_slots_f[f_base]
            f_base += 1
          else
            sl = cur_off
            cur_off += 8
            if crosses
              across_calls.push(sl)
            else
              pool_slots_f.push(sl)
              fast_fp = {} if fast_fp == nil
              fast_fp[sl] = true
            slot_is_fp[sl] = true
            slot_uses[sl] = 0
        else
          # Can `d` live in a zero-cost caller-saved `fast_pool_g` register (`R_X13..R_X15, R_X8`)?
          # A call writes its result after it has clobbered scratch registers.
          # Only an intervening call can invalidate the returned value.
          def_clob = c_pref[ii + 1] > c_pref[ii] && insts[ii].op != :call
          mid_clob = (lu > ii + 1) ? (c_pref[lu] > c_pref[ii + 1]) : false
          end_clob = (lu > ii && lu < n_in) ? insts[lu].clobbers_operand_regs?() : false
          call_free = !def_clob && !mid_clob && !end_clob
          if call_free && (free_fg.size() > 0 || fast_pool_g.size() < 4)
            sl = 0
            if free_fg.size() > 0
              sl = free_fg.pop()
            else
              sl = cur_off
              cur_off += 8
              fidx = fast_pool_g.size()
              fast_pool_g.push(sl)
              fast_slots[sl] = fidx
              slot_is_fp[sl] = false
              slot_uses[sl] = 0
            free_pool = free_fg
          elsif call_free && lu > ii && c_pref[lu + 1] == c_pref[lu] && (arg_base < 4 || free_arg.size() > 0)
            # Calls stage arguments in x0..x7 before consuming every source.
            # Use x4..x7 only when even the final use is free of clobbers.
            free_arg = [] if free_arg == nil
            if free_arg.size() > 0
              sl = free_arg.pop()
            else
              if arg_base == arg_pool.size()
                arg_pool.push(cur_off)
                fast_slots[cur_off] = 4 + arg_base
                slot_is_fp[cur_off] = false
                slot_uses[cur_off] = 0
                cur_off += 8
              sl = arg_pool[arg_base]
              arg_base += 1
            free_pool = free_arg
          else
            sl = 0
            if free_g.size() > 0
              sl = free_g.pop()
            elsif g_base < g_lim
              sl = pool_slots_g[g_base]
              g_base += 1
            else
              sl = cur_off
              cur_off += 8
              pool_slots_g.push(sl)
              slot_is_fp[sl] = false
              slot_uses[sl] = 0
            free_pool = free_g
        slot_uses[sl] = slot_uses[sl] + blk_w[bi] + w_uses[d]
        slots[d] = sl
        if lu <= ii
          free_pool.push(sl)
        elsif release_pool[lu] == nil
          release_pool[lu] = free_pool
          release_slot[lu] = sl
        else
          extra = overflow[lu]
          if extra == nil
            extra = []
            overflow[lu] = extra
          extra.push(free_pool)
          extra.push(sl)
      # Release in definition order, after allocating the result.
      # Each entry names its own integer or floating-point pool.
      pool = release_pool[ii]
      if pool != nil
        pool.push(release_slot[ii])
        release_pool[ii] = nil
        extra = overflow[ii]
        if extra != nil
          ri = 0
          while ri < extra.size()
            extra[ri].push(extra[ri + 1])
            ri += 2
          overflow[ii] = nil
      ii += 1
    bi += 1

  # 3. Reserve PHI parallel-copy staging area (16 bytes per PHI in largest PHI block)
  cur_off = ((cur_off + 15) / 16) * 16
  fn_ir.phi_stage_off = cur_off
  cur_off += max_phis_in_blk * 16
  fn_ir.val_slot = slots
  fn_ir.slot_is_fp = slot_is_fp
  fn_ir.slot_uses = slot_uses
  # Favor loop-invariant bases once scratch registers relieve pressure.
  # Spilling one adds a dependent reload before every indexed load.
  if fast_live != nil && fast_live.size() > 0
    i = 0
    while i < fn_ir.n_params
      if base_uses[i] > 0
        slot_uses[slots[i]] += 2 * base_uses[i]
      i += 1
  if coalesce_latches && !fn_ir.has_returns_twice
    back_edges.each ->(edge)
      ll_coalesce_latch(fn_ir, edge[0], edge[1], blk_w[edge[0]], w_uses, ubuf)
  fn_ir.fast_slots = fast_slots
  fn_ir.fast_fp_slots = fast_fp
  fn_ir.n_scalar_slots = slot_uses.size()
  fn_ir.frame_slots_bytes = ((cur_off + 15) / 16) * 16
  nil

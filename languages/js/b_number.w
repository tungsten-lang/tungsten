# runtime/b_number — Number, Math and BigInt. (Ported from blade/js/b_number.w.)

in JS

-> js_this_num(v, what)
  return v if js_number?(v)
  return v.internal if js_special?(v, "Number") && js_number?(v.internal)
  js_throw_type("thisNumberValue called on incompatible " + js_typeof(v))

fn js_make_f64_bits(neg, bexp, fhi, flo) (i64 i64 i64 i64) i64
  ll <<~IR
    %s = shl i64 %neg, 63
    %e = shl i64 %bexp, 52
    %h = shl i64 %fhi, 30
    %t1 = or i64 %s, %e
    %t2 = or i64 %h, %flo
    %bits = or i64 %t1, %t2
    %r = add i64 %bits, 281474976710656
    ret i64 %r
  IR

JS_BI_POW1024 = (2 ## int) ** 1024

-> js_bigint_to_number(b)
  return ~0.0 if b == 0
  neg = b < 0
  a = neg ? 0 - b : b
  if a <= 1073741823
    f = a.to_f
    return neg ? ~0.0 - f : f
  if a <= 9007199254740991
    hi = (a / 1073741824).to_i
    lo = (a % 1073741824).to_i
    f = hi.to_f * ~1073741824.0 + lo.to_f
    return neg ? ~0.0 - f : f
  return neg ? NEG_INF : INF if a >= JS_BI_POW1024
  lo = 54
  hi = 1024
  while lo < hi
    mid = (lo + hi) / 2
    if a >= ((2 ## int) ** mid)
      lo = mid + 1
    else
      hi = mid
  bl = lo
  shift = bl - 53
  div = (2 ## int) ** shift
  m = a / div
  rem = a - m * div
  half = div / 2
  if rem > half || (rem == half && (m % 2) == 1)
    m = m + 1
  if m == 9007199254740992
    m = 4503599627370496
    shift += 1
  return neg ? NEG_INF : INF if shift > 971
  bexp = shift + 52 + 1023
  fhi = ((m / 1073741824).to_i) & 4194303
  flo = (m % 1073741824).to_i
  wvalue_from_bits(js_make_f64_bits(neg ? 1 : 0, bexp, fhi, flo))

-> js_number_ctor(args, nt)
  n = ~0.0
  if args.size > 0
    p = js_numeric_value(args[0])
    n = p.is_a?(JS:BigIntValue) ? js_bigint_to_number(p.v) : p
  return n if nt == nil
  o = js_new_special(js_realm().proto_from(nt, "Number"), "Number")
  o.internal = n
  o

JS_DIGITS36 = "0123456789abcdefghijklmnopqrstuvwxyz"

-> js_num_to_radix(x, radix)
  return js_number_to_s(x) if radix == 10
  return "NaN" if x != x
  return "Infinity" if x == INF
  return "-Infinity" if x == NEG_INF
  neg = x < ~0.0
  a = neg ? ~0.0 - x : x
  ip = Math.floor(a)
  fp = a - ip
  ds = ""
  if ip == ~0.0
    ds = "0"
  elsif ip < ~9007199254740992.0
    i = ip.to_i
    while i > 0
      ds = JS_DIGITS36.slice(i % radix, 1) + ds
      i = i / radix
  else
    # large, as V8's DoubleToRadixCString: digits below the double's precision print as
    # 0 while ip / radix >= 2^53, then digit = fmod(ip, radix) (exact), ip = (ip - digit) /
    # radix in double arithmetic (which rounds above 2^53, as V8's does)
    t = ip
    zs = ""
    while t / radix >= ~9007199254740992.0
      t = t / radix
      zs = zs + "0"
    while t > ~0.0
      rm = t % radix
      ds = JS_DIGITS36.slice(rm.to_i, 1) + ds
      t = (t - rm) / radix
    ds = ds + zs
  # shortest fraction digits that round-trip (V8/JSC DoubleToRadixCString): stop once the
  # remainder is below half the distance to the next double, rounding the last digit
  if fp > ~0.0
    delta = ~0.5 * (js_next_up(a) - a)
    tiny = ~5.0e-324
    delta = tiny if delta < tiny
    if fp >= delta
      fd = []
      carry = false
      done = false
      while !done
        fp = fp * radix
        delta = delta * radix
        d = Math.floor(fp).to_i
        fd.push(d)
        fp = fp - d
        if fp > ~0.5 || (fp == ~0.5 && (d & 1) == 1)
          if fp + delta > ~1.0
            # round up, propagating the carry through the digits (and into the integer part)
            j = fd.size - 1
            while j >= 0 && fd[j] + 1 >= radix
              fd.pop
              j -= 1
            if j < 0
              carry = true
            else
              fd[j] = fd[j] + 1
            done = true
        done = true if fp < delta
      if carry
        return js_num_to_radix(neg ? ~0.0 - (ip + ~1.0) : ip + ~1.0, radix)
      if fd.size > 0
        ds = ds + "."
        q = 0
        while q < fd.size
          ds = ds + JS_DIGITS36.slice(fd[q], 1)
          q += 1
  neg ? "-" + ds : ds

-> js_num_to_string(this, rv)
  x = js_this_num(this, "toString")
  rr = rv == nil ? ~10.0 : js_to_integer(rv)
  js_throw_range("toString() radix argument must be between 2 and 36") if rr < ~2.0 || rr > ~36.0
  js_num_to_radix(x, rr.to_i)

# Decimal digits of |x| * 10^f rounded half-up, as an Integer (exact via BigInt for big values).
-> js_scaled_digits(a, f)
  v = a * (~10.0 ** f)
  if v < ~9.0e15
    r = v.round
    # correct the half-way cases the scaled float can't represent
    return r.to_i
  js_decimal_digits_of(a, f)

# Exact decimal expansion of a finite double, rounded at f fraction digits (half-up).
-> js_decimal_digits_of(a, f)
  m = a
  e = 0
  while m != Math.floor(m) && e < 1100
    m = m * ~2.0
    e += 1
  mi = js_float_to_bigint(m) ## int
  # value = mi / 2^e ; want round(value * 10^f) (f may be negative)
  num = mi
  den = (2 ## int) ** e
  if f >= 0
    num = mi * ((10 ## int) ** f)
  else
    den = den * ((10 ## int) ** (0 - f))
  q = num / den
  rem = num - q * den
  q += 1 if rem * 2 >= den
  q

-> js_float_to_bigint(x)
  # x is a non-negative integer-valued double; above 2^53 halving is exact
  k = 0
  t = x
  while t >= ~9007199254740992.0
    t = t / ~2.0
    k += 1
  # below 2^53 the two 32-bit halves convert exactly
  hi = Math.floor(t / ~4294967296.0)
  lo = t - hi * ~4294967296.0
  ((hi.to_i ## int) * (4294967296 ## int) + (lo.to_i ## int)) * ((2 ## int) ** k)

-> js_num_to_fixed(this, fd)
  x = js_this_num(this, "toFixed")
  f = js_to_integer(fd)
  js_throw_range("toFixed() argument must be between 0 and 100") if f < ~0.0 || f > ~100.0
  return js_number_to_s(x) if x != x || x.abs >= ~1.0e21
  fi = f.to_i
  neg = x < ~0.0
  a = neg ? ~0.0 - x : x
  n = js_decimal_digits_of(a, fi)
  s = n.to_s
  if fi > 0
    while s.size <= fi
      s = "0" + s
    s = s.slice(0, s.size - fi) + "." + s.slice(s.size - fi, fi)
  neg ? "-" + s : s

-> js_num_to_precision(this, pv)
  x = js_this_num(this, "toPrecision")
  return js_number_to_s(x) if pv == nil
  p = js_to_integer(pv)
  return js_number_to_s(x) if x != x || x == INF || x == NEG_INF
  js_throw_range("toPrecision() argument must be between 1 and 100") if p < ~1.0 || p > ~100.0
  pi = p.to_i
  neg = x < ~0.0
  a = neg ? ~0.0 - x : x
  if a == ~0.0
    s = "0"
    s = s + "." + "0" * (pi - 1) if pi > 1
    return s
  e = Math.floor(Math.log10(a)).to_i
  n = js_round_sig(a, pi, e)
  ds = n[0]
  e = n[1]
  if e < -6 || e >= pi
    m = ds.slice(0, 1)
    m = m + "." + ds.slice(1, ds.size - 1) if pi > 1
    out = m + "e" + (e < 0 ? "-" : "+") + e.abs.to_s
    return neg ? "-" + out : out
  if e >= 0
    out = ds.slice(0, e + 1)
    out = out + "." + ds.slice(e + 1, pi - e - 1) if pi > e + 1
  else
    out = "0." + "0" * (0 - e - 1) + ds
  neg ? "-" + out : out

# p significant digits of a (> 0) whose decimal exponent is about e: [digit string, exponent].
-> js_round_sig(a, p, e)
  # Refine decimal exponent e exactly using BigInt so boundary values like 1e-21 (< 10^-21) get exact e=-22.
  m = a
  eb = 0
  while m != Math.floor(m) && eb < 1100
    m = m * ~2.0
    eb += 1
  mi = js_float_to_bigint(m) ## int
  den = (2 ## int) ** eb
  # Adjust e so 10^e <= mi / den < 10^(e + 1)
  while true
    if e >= 0
      lo_ok = mi >= den * ((10 ## int) ** e)
      hi_ok = mi < den * ((10 ## int) ** (e + 1))
    else
      lo_ok = mi * ((10 ## int) ** (0 - e)) >= den
      hi_ok = e == -1 ? (mi < den) : (mi * ((10 ## int) ** (0 - e - 1)) < den)
    if !lo_ok
      e -= 1
    elsif !hi_ok
      e += 1
    else
      break
  fdig = p - 1 - e
  n = js_decimal_digits_of(a, fdig)
  s = n.to_s
  if s.size > p
    e += 1
    fdig = p - 1 - e
    n = js_decimal_digits_of(a, fdig)
    s = n.to_s
  if s.size < p
    e -= 1
    fdig = p - 1 - e
    n = js_decimal_digits_of(a, fdig)
    s = n.to_s
  [s, e]

-> js_num_to_exponential(this, fv)
  x = js_this_num(this, "toExponential")
  f = js_to_integer(fv)
  return js_number_to_s(x) if x != x || x == INF || x == NEG_INF
  js_throw_range("toExponential() argument must be between 0 and 100") if f < ~0.0 || f > ~100.0
  neg = x < ~0.0
  a = neg ? ~0.0 - x : x
  if fv == nil
    return (neg ? "-" : "") + "0e+0" if a == ~0.0
    s = js_number_to_s(a)
    # shortest digits, exponent form
    e = a == ~0.0 ? 0 : Math.floor(Math.log10(a)).to_i
    ds = js_shortest_digits(a)
    m = ds.slice(0, 1)
    m = m + "." + ds.slice(1, ds.size - 1) if ds.size > 1
    e = js_exp_of(a, ds)
    out = m + "e" + (e < 0 ? "-" : "+") + e.abs.to_s
    return neg ? "-" + out : out
  fi = f.to_i
  if a == ~0.0
    m = "0"
    m = m + "." + "0" * fi if fi > 0
    return (neg ? "-" : "") + m + "e+0"
  e = Math.floor(Math.log10(a)).to_i
  n = js_round_sig(a, fi + 1, e)
  ds = n[0]
  e = n[1]
  m = ds.slice(0, 1)
  m = m + "." + ds.slice(1, ds.size - 1) if fi > 0
  out = m + "e" + (e < 0 ? "-" : "+") + e.abs.to_s
  neg ? "-" + out : out

-> js_shortest_digits(a)
  s = js_number_to_s(a)
  e = s.index("e")
  s = s.slice(0, e) if e != nil
  s = s.sub(".", "")
  while s.size > 1 && s.byte_at(0) == 48
    s = s.slice(1, s.size - 1)
  while s.size > 1 && s.ends_with?("0")
    s = s.slice(0, s.size - 1)
  s

# Decimal exponent of the shortest digits of a > 0, read off Number::toString(a).
-> js_exp_of(a, ds)
  s = js_number_to_s(a)
  ep = s.index("e")
  if ep != nil
    ev = s.slice(ep + 2, s.size - ep - 2).to_i
    return s.byte_at(ep + 1) == 45 ? 0 - ev : ev
  if s.byte_at(0) == 48
    z = 2
    while s.byte_at(z) == 48
      z += 1
    return 1 - z
  dot = s.index(".")
  (dot == nil ? s.size : dot) - 1

-> js_num_to_locale(this, args)
  x = js_this_num(this, "toLocaleString")
  js_format_grouped(x, 0, 3)

# Grouped decimal with between min and max fraction digits (en-US).
-> js_format_grouped(x, minf, maxf)
  return "NaN" if x != x
  return "∞" if x == INF
  return "-∞" if x == NEG_INF
  neg = x < ~0.0
  a = neg ? ~0.0 - x : x
  n = js_decimal_digits_of(a, maxf)
  s = n.to_s
  while s.size <= maxf
    s = "0" + s
  ip = s.slice(0, s.size - maxf)
  fp = s.slice(s.size - maxf, maxf)
  while fp.size > minf && fp.ends_with?("0")
    fp = fp.slice(0, fp.size - 1)
  g = ""
  while ip.size > 3
    g = "," + ip.slice(ip.size - 3, 3) + g
    ip = ip.slice(0, ip.size - 3)
  g = ip + g
  out = fp.size > 0 ? g + "." + fp : g
  (neg && n != 0) ? "-" + out : out

-> js_is_integer?(v)
  js_number?(v) && v == v && v != INF && v != NEG_INF && v == Math.floor(v)

# ---- Math ----

# The Math functions both tiers implement the same way, by index. JS_MATH_FN holds the libm
# entry a function calls (0 for those done in instructions): tier 0 calls it through
# jsr_math_d1/d2 and the JIT branches to the same address, so the tiers agree bit for bit.
# JS_MATH_OK[i] is 1 while no realm's Math.<name> was overwritten, redefined or deleted
# (js_watched_write clears it): the JIT compiles a call inline only while it is.
JS_MATH_NAMES = ["abs", "acos", "acosh", "asin", "asinh", "atan", "atanh", "atan2", "cbrt", "ceil", "clz32", "cos", "cosh", "exp", "expm1", "floor", "fround", "hypot", "imul", "log", "log1p", "log10", "log2", "max", "min", "pow", "round", "sign", "sin", "sinh", "sqrt", "tan", "tanh", "trunc"]
JM_ABS = 0
JM_ACOS = 1
JM_ACOSH = 2
JM_ASIN = 3
JM_ASINH = 4
JM_ATAN = 5
JM_ATANH = 6
JM_ATAN2 = 7
JM_CBRT = 8
JM_CEIL = 9
JM_CLZ32 = 10
JM_COS = 11
JM_COSH = 12
JM_EXP = 13
JM_EXPM1 = 14
JM_FLOOR = 15
JM_FROUND = 16
JM_HYPOT = 17
JM_IMUL = 18
JM_LOG = 19
JM_LOG1P = 20
JM_LOG10 = 21
JM_LOG2 = 22
JM_MAX = 23
JM_MIN = 24
JM_POW = 25
JM_ROUND = 26
JM_SIGN = 27
JM_SIN = 28
JM_SINH = 29
JM_SQRT = 30
JM_TAN = 31
JM_TANH = 32
JM_TRUNC = 33
JS_MATH_OK = i64[34]
JS_MATH_FN = i64[34]
JS_MATH_IDX = {}

# The libm entries, at the indices above.
fn jsr_libm_fill(t) (i64) i64
  ll <<~IR
    %p = inttoptr i64 %t to ptr
    %e1 = getelementptr i64, ptr %p, i64 1
    %v1 = ptrtoint ptr @acos to i64
    store i64 %v1, ptr %e1, align 8
    %e2 = getelementptr i64, ptr %p, i64 2
    %v2 = ptrtoint ptr @acosh to i64
    store i64 %v2, ptr %e2, align 8
    %e3 = getelementptr i64, ptr %p, i64 3
    %v3 = ptrtoint ptr @asin to i64
    store i64 %v3, ptr %e3, align 8
    %e4 = getelementptr i64, ptr %p, i64 4
    %v4 = ptrtoint ptr @asinh to i64
    store i64 %v4, ptr %e4, align 8
    %e5 = getelementptr i64, ptr %p, i64 5
    %v5 = ptrtoint ptr @atan to i64
    store i64 %v5, ptr %e5, align 8
    %e6 = getelementptr i64, ptr %p, i64 6
    %v6 = ptrtoint ptr @atanh to i64
    store i64 %v6, ptr %e6, align 8
    %e7 = getelementptr i64, ptr %p, i64 7
    %v7 = ptrtoint ptr @atan2 to i64
    store i64 %v7, ptr %e7, align 8
    %e8 = getelementptr i64, ptr %p, i64 8
    %v8 = ptrtoint ptr @cbrt to i64
    store i64 %v8, ptr %e8, align 8
    %e11 = getelementptr i64, ptr %p, i64 11
    %v11 = ptrtoint ptr @cos to i64
    store i64 %v11, ptr %e11, align 8
    %e12 = getelementptr i64, ptr %p, i64 12
    %v12 = ptrtoint ptr @cosh to i64
    store i64 %v12, ptr %e12, align 8
    %e13 = getelementptr i64, ptr %p, i64 13
    %v13 = ptrtoint ptr @exp to i64
    store i64 %v13, ptr %e13, align 8
    %e14 = getelementptr i64, ptr %p, i64 14
    %v14 = ptrtoint ptr @expm1 to i64
    store i64 %v14, ptr %e14, align 8
    %e19 = getelementptr i64, ptr %p, i64 19
    %v19 = ptrtoint ptr @log to i64
    store i64 %v19, ptr %e19, align 8
    %e20 = getelementptr i64, ptr %p, i64 20
    %v20 = ptrtoint ptr @log1p to i64
    store i64 %v20, ptr %e20, align 8
    %e21 = getelementptr i64, ptr %p, i64 21
    %v21 = ptrtoint ptr @log10 to i64
    store i64 %v21, ptr %e21, align 8
    %e22 = getelementptr i64, ptr %p, i64 22
    %v22 = ptrtoint ptr @log2 to i64
    store i64 %v22, ptr %e22, align 8
    %e25 = getelementptr i64, ptr %p, i64 25
    %v25 = ptrtoint ptr @pow to i64
    store i64 %v25, ptr %e25, align 8
    %e28 = getelementptr i64, ptr %p, i64 28
    %v28 = ptrtoint ptr @sin to i64
    store i64 %v28, ptr %e28, align 8
    %e29 = getelementptr i64, ptr %p, i64 29
    %v29 = ptrtoint ptr @sinh to i64
    store i64 %v29, ptr %e29, align 8
    %e31 = getelementptr i64, ptr %p, i64 31
    %v31 = ptrtoint ptr @tan to i64
    store i64 %v31, ptr %e31, align 8
    %e32 = getelementptr i64, ptr %p, i64 32
    %v32 = ptrtoint ptr @tanh to i64
    store i64 %v32, ptr %e32, align 8
    ret i64 0
  IR

# fp(x) / fp(x, y) for a libm entry, on and to a number's WValue bits (NaN made canonical).
fn jsr_math_d1(fp, a) (i64 i64) i64
  ll <<~IR
    %x = sub i64 %a, 281474976710656
    %dx = bitcast i64 %x to double
    %f = inttoptr i64 %fp to ptr
    %s = call double %f(double %dx)
    %n = fcmp uno double %s, %s
    %s2 = select i1 %n, double 0x7FF8000000000000, double %s
    %r = bitcast double %s2 to i64
    %o = add i64 %r, 281474976710656
    ret i64 %o
  IR

fn jsr_math_d2(fp, a, b) (i64 i64 i64) i64
  ll <<~IR
    %x = sub i64 %a, 281474976710656
    %y = sub i64 %b, 281474976710656
    %dx = bitcast i64 %x to double
    %dy = bitcast i64 %y to double
    %f = inttoptr i64 %fp to ptr
    %s = call double %f(double %dx, double %dy)
    %n = fcmp uno double %s, %s
    %s2 = select i1 %n, double 0x7FF8000000000000, double %s
    %r = bitcast double %s2 to i64
    %o = add i64 %r, 281474976710656
    ret i64 %o
  IR

# floor / ceil / trunc and JS round (V8's: c = ceil(x), c - 0.5 <= x ? c : c - 1) on a number's
# WValue bits: exact for -0, NaN, ±Infinity and integers past 2^53 (the JIT's frintm/frintp/frintz).
fn jsr_mfloor(a) (i64) i64
  ll <<~IR
    %x = sub i64 %a, 281474976710656
    %d = bitcast i64 %x to double
    %s = call double @llvm.floor.f64(double %d)
    %n = fcmp uno double %s, %s
    %s2 = select i1 %n, double 0x7FF8000000000000, double %s
    %r = bitcast double %s2 to i64
    %o = add i64 %r, 281474976710656
    ret i64 %o
  IR

fn jsr_mceil(a) (i64) i64
  ll <<~IR
    %x = sub i64 %a, 281474976710656
    %d = bitcast i64 %x to double
    %s = call double @llvm.ceil.f64(double %d)
    %n = fcmp uno double %s, %s
    %s2 = select i1 %n, double 0x7FF8000000000000, double %s
    %r = bitcast double %s2 to i64
    %o = add i64 %r, 281474976710656
    ret i64 %o
  IR

fn jsr_mtrunc(a) (i64) i64
  ll <<~IR
    %x = sub i64 %a, 281474976710656
    %d = bitcast i64 %x to double
    %s = call double @llvm.trunc.f64(double %d)
    %n = fcmp uno double %s, %s
    %s2 = select i1 %n, double 0x7FF8000000000000, double %s
    %r = bitcast double %s2 to i64
    %o = add i64 %r, 281474976710656
    ret i64 %o
  IR

fn jsr_mround(a) (i64) i64
  ll <<~IR
    %x = sub i64 %a, 281474976710656
    %d = bitcast i64 %x to double
    %c = call double @llvm.ceil.f64(double %d)
    %h = fsub double %c, 0x3FE0000000000000
    %le = fcmp ole double %h, %d
    %c1 = fsub double %c, 0x3FF0000000000000
    %s = select i1 %le, double %c, double %c1
    %n = fcmp uno double %s, %s
    %s2 = select i1 %n, double 0x7FF8000000000000, double %s
    %r = bitcast double %s2 to i64
    %o = add i64 %r, 281474976710656
    ret i64 %o
  IR

# Math.imul / Math.clz32 on int32 values (any i64 whose low 32 bits are the operand).
fn jsr_imul32(a, b) (i64 i64) i64
  ll <<~IR
    %x = trunc i64 %a to i32
    %y = trunc i64 %b to i32
    %m = mul i32 %x, %y
    %r = sext i32 %m to i64
    ret i64 %r
  IR

fn jsr_clz32(a) (i64) i64
  ll <<~IR
    %w = trunc i64 %a to i32
    %c = call i32 @llvm.ctlz.i32(i32 %w, i1 false)
    %r = zext i32 %c to i64
    ret i64 %r
  IR

-> js_math_init
  return nil if JS_MATH_IDX.size > 0
  jsr_libm_fill(jit_i64_ptr(JS_MATH_FN))
  i = 0
  while i < JS_MATH_NAMES.size
    JS_MATH_IDX[JS_MATH_NAMES[i]] = i
    JS_MATH_OK[i] = 1
    i += 1
  nil

# A builtin of a Math object (marked by js_math_watch) was written, redefined or deleted:
# compiled code stops inlining it (and calls whatever Math.<key> holds).
-> js_watched_write(o, key)
  i = JS_MATH_IDX[key]
  JS_MATH_OK[i] = 0 if i != nil
  nil

-> js_m1(i, x)
  wvalue_from_bits(jsr_math_d1(JS_MATH_FN[i], wvalue_bits(x) ## i64))

-> js_m2(i, x, y)
  wvalue_from_bits(jsr_math_d2(JS_MATH_FN[i], wvalue_bits(x) ## i64, wvalue_bits(y) ## i64))

# TODO(js-aot): per thread once workers run JS.
JS_RNG = [0, 0]

# Two xorshift32 generators (every intermediate stays below 2^45: Tungsten integers past
# 47 bits become BigInts, and the old 64-bit xorshift128+ here grew its state by 23 bits
# per call — a page calling Math.random in a loop ran out of memory).
-> js_math_random
  s = JS_RNG
  if s[0] == 0 || s[1] == 0
    b = Random.bytes(8)
    s[0] = ((b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3]) | 1
    s[1] = ((b[4] << 24) | (b[5] << 16) | (b[6] << 8) | b[7]) | 2
  s[0] = js_xorshift32(s[0])
  s[1] = js_xorshift32(s[1])
  # 26 + 27 bits → a double in [0, 1)
  ((s[0] >> 6).to_f * ~134217728.0 + (s[1] >> 5).to_f) / ~9007199254740992.0

-> js_xorshift32(x)
  x = x ^ ((x << 13) & 4294967295)
  x = x ^ (x >> 17)
  x ^ ((x << 5) & 4294967295)

-> js_math_round(x)
  return x if x != x
  wvalue_from_bits(jsr_mround(wvalue_bits(x) ## i64))

-> js_math_trunc(x)
  return x if x != x || x == INF || x == NEG_INF || x == ~0.0
  x < ~0.0 ? js_ceil(x) : Math.floor(x)

# Math.trunc / Math.floor / Math.ceil of a number, as a number (js_math_trunc above is the
# integer the date and Temporal code wants).
-> js_math_trunc_n(x)
  return x if x != x
  wvalue_from_bits(jsr_mtrunc(wvalue_bits(x) ## i64))

-> js_math_ceil_n(x)
  return x if x != x
  wvalue_from_bits(jsr_mceil(wvalue_bits(x) ## i64))

-> js_math_floor_n(x)
  return x if x != x
  wvalue_from_bits(jsr_mfloor(wvalue_bits(x) ## i64))

-> js_math_sign(x)
  return x if x != x || x == ~0.0
  x > ~0.0 ? ~1.0 : ~-1.0

-> js_math_minmax(args, is_max)
  r = is_max ? NEG_INF : INF
  nan = false
  i = 0
  while i < args.size
    v = args[i]
    v = js_to_number(v) if !js_number?(v)
    if v != v
      nan = true
    elsif is_max
      r = v if v > r || (v == ~0.0 && r == ~0.0 && (~1.0 / r) < ~0.0)
    else
      r = v if v < r || (v == ~0.0 && r == ~0.0 && (~1.0 / v) < ~0.0)
    i += 1
  nan ? js_nan() : r

# V8's algorithm (node's results bit for bit): the magnitudes scaled by the largest, squared
# and Kahan-summed, so no square overflows or underflows; Infinity wins over NaN.
-> js_math_hypot(args)
  vals = []
  i = 0
  while i < args.size
    vals.push(js_to_number(args[i]))
    i += 1
  js_math_hypot_n(vals)

-> js_math_hypot_n(vals)
  nan = false
  mx = ~0.0
  i = 0
  while i < vals.size
    v = vals[i]
    if v != v
      nan = true
    else
      a = js_math_abs(v)
      mx = a if a > mx
    i += 1
  return INF if mx == INF
  return js_nan() if nan
  return ~0.0 if mx == ~0.0
  sum = ~0.0
  comp = ~0.0
  i = 0
  while i < vals.size
    n = js_math_abs(vals[i]) / mx
    s = n * n - comp
    p = sum + s
    comp = (p - sum) - s
    sum = p
    i += 1
  Math.sqrt(sum) * mx

-> js_math_clz32(x)
  jsr_clz32(js_to_uint32(x)) + ~0.0

-> js_math_imul(a, b)
  x = js_i32(a)
  y = js_i32(b)
  jsr_imul32(x, y) + ~0.0

-> js_fround(x) (f64) f64
  y = x ## f32
  y ## f64

-> js_math_f16round(x)
  js_f16_from_bits(js_f16_bits(x))

# Exact Math.sumPrecise(items) via exact arbitrary-precision dyadic integer sum + IEEE-754 RNE.
-> js_math_sum_precise(items)
  js_throw_type("Math.sumPrecise requires an object iterable") if !js_object?(items)
  rec = js_get_iterator(items)
  state = :mzero
  acc = 0 ## int
  min_sh = 0
  has_acc = false
  begin
    while true
      v = js_iter_step(rec)
      break if v == JS_ITER_DONE
      js_throw_type("Math.sumPrecise element is not a Number") if !js_number?(v)
      if v != v
        state = :nan
      elsif v == INF
        state = (state == :ninf || state == :nan) ? :nan : :pinf
      elsif v == NEG_INF
        state = (state == :pinf || state == :nan) ? :nan : :ninf
      elsif v == ~0.0
        state = :finite if state == :mzero && (~1.0 / v) > ~0.0
      else
        state = :finite if state == :mzero
        if state == :finite
          lo = js_f64_lo(v)
          hi = js_f64_hi(v)
          neg = ((hi >> 31) & 1) != 0
          exp = (hi >> 20) & 2047
          fhi = hi & 1048575
          if exp == 0
            mant = (fhi ## int) * (4294967296 ## int) + (lo ## int)
            sh = -1074
          else
            mant = ((1048576 + fhi) ## int) * (4294967296 ## int) + (lo ## int)
            sh = exp - 1075
          mant = 0 - mant if neg
          if !has_acc
            acc = mant
            min_sh = sh
            has_acc = true
          elsif sh == min_sh
            acc = acc + mant
          elsif sh > min_sh
            acc = acc + mant * ((2 ## int) ** (sh - min_sh))
          else
            acc = acc * ((2 ## int) ** (min_sh - sh)) + mant
            min_sh = sh
  rescue ex
    js_iter_close_quiet(rec) if !rec.done
    raise ex
  return ~-0.0 if state == :mzero
  return js_nan() if state == :nan
  return INF if state == :pinf
  return NEG_INF if state == :ninf
  return ~0.0 if !has_acc || acc == 0
  js_dyadic_to_number(acc, min_sh)

# Exact IEEE-754 double rounding (round-to-nearest-even) of non-zero dyadic integer a * 2^sh.
-> js_dyadic_to_number(a, sh)
  neg = a < 0
  mag = neg ? (0 - a) : a
  # Find bit length bl such that 2^(bl-1) <= mag < 2^bl
  bl = 1
  hi_b = 64
  while mag >= ((2 ## int) ** hi_b)
    hi_b = hi_b * 2
  lo_b = 1
  while lo_b < hi_b
    mid = (lo_b + hi_b) / 2
    if mag >= ((2 ## int) ** mid)
      lo_b = mid + 1
    else
      hi_b = mid
  bl = lo_b
  # Value is in [2^(bl-1+sh), 2^(bl+sh)); unbiased exponent e = bl - 1 + sh.
  e = bl - 1 + sh
  return neg ? NEG_INF : INF if e > 1023
  if e >= -1022
    # Normal: want 53 significant bits -> shift right by rsh = bl - 53
    rsh = bl - 53
    if rsh <= 0
      m = mag * ((2 ## int) ** (0 - rsh))
    else
      div = (2 ## int) ** rsh
      m = mag / div
      rem = mag - m * div
      half = div / 2
      m = m + 1 if rem > half || (rem == half && (m % 2) == 1)
      if m == 9007199254740992
        m = 4503599627370496
        e += 1
        return neg ? NEG_INF : INF if e > 1023
    bexp = e + 1023
    fhi = ((m / 1073741824).to_i) & 4194303
    flo = (m % 1073741824).to_i
    return wvalue_from_bits(js_make_f64_bits(neg ? 1 : 0, bexp, fhi, flo))
  # Subnormal or underflow: scale to units of 2^-1074 -> shift = sh + 1074
  # Value = mag * 2^(sh + 1074) * 2^-1074
  rsh = -1074 - sh
  if rsh <= 0
    m = mag * ((2 ## int) ** (0 - rsh))
  elsif rsh > bl + 1
    return neg ? ~-0.0 : ~0.0
  else
    div = (2 ## int) ** rsh
    m = mag / div
    rem = mag - m * div
    half = div / 2
    m = m + 1 if rem > half || (rem == half && (m % 2) == 1)
  return neg ? ~-0.0 : ~0.0 if m == 0
  if m >= 4503599627370496
    # Rounded up to smallest normal 2^-1022
    return wvalue_from_bits(js_make_f64_bits(neg ? 1 : 0, 1, 0, 0))
  fhi = ((m / 1073741824).to_i) & 4194303
  flo = (m % 1073741824).to_i
  wvalue_from_bits(js_make_f64_bits(neg ? 1 : 0, 0, fhi, flo))

-> js_math_atan2(y, x)
  js_m2(JM_ATAN2, y, x)

# (Tungsten's Math.floor / Math.ceil return +0.0 for a zero result; JavaScript keeps -0.)
-> js_ceil(x)
  return x if x == ~0.0
  c = Math.ceil(x)
  return ~-0.0 if c == ~0.0 && x < ~0.0
  c

# ---- BigInt ----

-> js_bigint_ctor(args, nt)
  js_throw_type("BigInt is not a constructor") if nt != nil
  js_to_bigint_from(js_arg(args, 0), true)

-> js_to_bigint_from(v, from_number)
  p = js_to_primitive(v, "number")
  if js_number?(p)
    js_throw_type("Invalid argument type in ToBigInt operation") if !from_number
    js_throw_range("Not an integer") if !js_is_integer?(p)
    return JS:BigIntValue.new(js_float_to_bigint(p.abs) * (p < ~0.0 ? -1 : 1))
  return p if p.is_a?(JS:BigIntValue)
  return JS:BigIntValue.new(p ? 1 : 0) if p == true || p == false
  if js_string?(p)
    v2 = js_string_to_bigint(p)
    js_throw_syntax("Failed to parse String to BigInt") if v2 == nil
    return JS:BigIntValue.new(v2)
  js_throw_type("Invalid argument type in ToBigInt operation")

-> js_this_bigint(v)
  return v if v.is_a?(JS:BigIntValue)
  return v.internal if js_internal(v).is_a?(JS:BigIntValue)
  js_throw_type("BigInt.prototype.valueOf requires that 'this' be a BigInt")

-> js_bigint_to_string(v, rv)
  b = js_this_bigint(v)
  rr = rv == nil ? ~10.0 : js_to_integer(rv)
  js_throw_range("toString() radix argument must be between 2 and 36") if rr < ~2.0 || rr > ~36.0
  radix = rr.to_i
  return b.v.to_s if radix == 10
  n = b.v
  neg = n < 0
  n = 0 - n if neg
  return "0" if n == 0
  s = ""
  while n > 0
    s = JS_DIGITS36.slice((n % radix).to_i, 1) + s
    n = n / radix
  neg ? "-" + s : s

-> js_bigint_as(bits_v, bv, signed)
  bits = js_to_index(bits_v)
  b = js_to_bigint_from(bv, false).v
  return JS:BigIntValue.new(0) if bits == 0
  if bits > 4096
    if b >= 0 && b.to_s.size * 4 < bits - 1
      return JS:BigIntValue.new(b)
    if b < 0 && signed && (0 - b).to_s.size * 4 < bits - 1
      return JS:BigIntValue.new(b)
    js_throw_range("Maximum BigInt size exceeded") if bits > 1000000
  m = (2 ## int) ** bits
  r = b % m
  r = r + m if r < 0
  if signed && r >= (2 ## int) ** (bits - 1)
    r = r - m
  JS:BigIntValue.new(r)

-> js_to_index(v)
  return 0 if v == nil
  n = js_to_integer(v)
  js_throw_range("Invalid index") if n < ~0.0 || n > ~9007199254740991.0
  n.to_i

js_install(->(r) js_install_number(r))

-> js_install_number(r)
  np = js_new_special(r.object_proto, "Number")
  np.internal = ~0.0
  nc = r.constructor("Number", 1, ->(this, args, nt) js_number_ctor(args, nt), np)
  r.constant(nc, "MAX_SAFE_INTEGER", ~9007199254740991.0)
  r.constant(nc, "MIN_SAFE_INTEGER", ~-9007199254740991.0)
  r.constant(nc, "EPSILON", ~2.220446049250313e-16)
  r.constant(nc, "MAX_VALUE", ~1.7976931348623157e308)
  r.constant(nc, "MIN_VALUE", ~5.0e-324)
  r.constant(nc, "NaN", js_nan())
  r.constant(nc, "POSITIVE_INFINITY", INF)
  r.constant(nc, "NEGATIVE_INFINITY", NEG_INF)
  r.method(nc, "isInteger", 1, ->(this, args, nt) js_is_integer?(js_arg(args, 0)))
  r.method(nc, "isSafeInteger", 1, ->(this, args, nt) js_is_integer?(js_arg(args, 0)) && js_arg(args, 0).abs <= ~9007199254740991.0)
  r.method(nc, "isFinite", 1, ->(this, args, nt) js_number?(js_arg(args, 0)) && js_finite?(js_arg(args, 0)))
  r.method(nc, "isNaN", 1, ->(this, args, nt) js_is_nan?(js_arg(args, 0)))
  g = r.global
  nc.define("parseFloat", g.get_own("parseFloat"), BUILTIN_ATTRS)
  nc.define("parseInt", g.get_own("parseInt"), BUILTIN_ATTRS)
  r.method(np, "toString", 1, ->(this, args, nt) js_num_to_string(this, js_arg(args, 0)))
  r.method(np, "toFixed", 1, ->(this, args, nt) js_num_to_fixed(this, js_arg(args, 0)))
  r.method(np, "toPrecision", 1, ->(this, args, nt) js_num_to_precision(this, js_arg(args, 0)))
  r.method(np, "toExponential", 1, ->(this, args, nt) js_num_to_exponential(this, js_arg(args, 0)))
  r.method(np, "toLocaleString", 0, ->(this, args, nt) js_num_to_locale(this, args))
  r.method(np, "valueOf", 0, ->(this, args, nt) js_this_num(this, "valueOf"))
  # Math
  m = js_new_object(r.object_proto)
  g.define("Math", m, BUILTIN_ATTRS)
  m.define(SYM_TO_STRING_TAG, "Math", ATTR_C)
  r.constant(m, "E", ~2.718281828459045)
  r.constant(m, "LN10", ~2.302585092994046)
  r.constant(m, "LN2", ~0.6931471805599453)
  r.constant(m, "LOG10E", ~0.4342944819032518)
  r.constant(m, "LOG2E", ~1.4426950408889634)
  r.constant(m, "PI", ~3.141592653589793)
  r.constant(m, "SQRT1_2", ~0.7071067811865476)
  r.constant(m, "SQRT2", ~1.4142135623730951)
  js_math_init()
  # (each its own closure: no dispatch on the name; the libm ones through JS_MATH_FN like the JIT)
  r.method(m, "acos", 1, ->(this, args, nt) js_m1(JM_ACOS, js_num_arg(args)))
  r.method(m, "acosh", 1, ->(this, args, nt) js_m1(JM_ACOSH, js_num_arg(args)))
  r.method(m, "asin", 1, ->(this, args, nt) js_m1(JM_ASIN, js_num_arg(args)))
  r.method(m, "asinh", 1, ->(this, args, nt) js_m1(JM_ASINH, js_num_arg(args)))
  r.method(m, "atan", 1, ->(this, args, nt) js_m1(JM_ATAN, js_num_arg(args)))
  r.method(m, "atanh", 1, ->(this, args, nt) js_m1(JM_ATANH, js_num_arg(args)))
  r.method(m, "cbrt", 1, ->(this, args, nt) js_m1(JM_CBRT, js_num_arg(args)))
  r.method(m, "cos", 1, ->(this, args, nt) js_m1(JM_COS, js_num_arg(args)))
  r.method(m, "cosh", 1, ->(this, args, nt) js_m1(JM_COSH, js_num_arg(args)))
  r.method(m, "exp", 1, ->(this, args, nt) js_m1(JM_EXP, js_num_arg(args)))
  r.method(m, "expm1", 1, ->(this, args, nt) js_m1(JM_EXPM1, js_num_arg(args)))
  r.method(m, "fround", 1, ->(this, args, nt) js_fround(js_num_arg(args)))
  r.method(m, "log", 1, ->(this, args, nt) js_m1(JM_LOG, js_num_arg(args)))
  r.method(m, "log1p", 1, ->(this, args, nt) js_m1(JM_LOG1P, js_num_arg(args)))
  r.method(m, "log10", 1, ->(this, args, nt) js_m1(JM_LOG10, js_num_arg(args)))
  r.method(m, "log2", 1, ->(this, args, nt) js_m1(JM_LOG2, js_num_arg(args)))
  r.method(m, "sign", 1, ->(this, args, nt) js_math_sign(js_num_arg(args)))
  r.method(m, "sin", 1, ->(this, args, nt) js_m1(JM_SIN, js_num_arg(args)))
  r.method(m, "sinh", 1, ->(this, args, nt) js_m1(JM_SINH, js_num_arg(args)))
  r.method(m, "tan", 1, ->(this, args, nt) js_m1(JM_TAN, js_num_arg(args)))
  r.method(m, "tanh", 1, ->(this, args, nt) js_m1(JM_TANH, js_num_arg(args)))
  r.method(m, "abs", 1, ->(this, args, nt) js_math_abs(js_num_arg(args)))
  r.method(m, "ceil", 1, ->(this, args, nt) js_math_ceil_n(js_num_arg(args)))
  r.method(m, "floor", 1, ->(this, args, nt) js_math_floor_n(js_num_arg(args)))
  r.method(m, "round", 1, ->(this, args, nt) js_math_round(js_num_arg(args)))
  r.method(m, "sqrt", 1, ->(this, args, nt) js_math_sqrt(js_num_arg(args)))
  r.method(m, "trunc", 1, ->(this, args, nt) js_math_trunc_n(js_num_arg(args)))
  r.method(m, "atan2", 2, ->(this, args, nt) js_math_atan2(js_to_number(js_arg(args, 0)), js_to_number(js_arg(args, 1))))
  r.method(m, "pow", 2, ->(this, args, nt) js_pow(js_to_number(js_arg(args, 0)), js_to_number(js_arg(args, 1))))
  r.method(m, "max", 2, ->(this, args, nt) js_math_minmax(args, true))
  r.method(m, "min", 2, ->(this, args, nt) js_math_minmax(args, false))
  r.method(m, "hypot", 2, ->(this, args, nt) js_math_hypot(args))
  r.method(m, "random", 0, ->(this, args, nt) js_math_random())
  r.method(m, "clz32", 1, ->(this, args, nt) js_math_clz32(js_to_number(js_arg(args, 0))))
  r.method(m, "imul", 2, ->(this, args, nt) js_math_imul(js_to_number(js_arg(args, 0)), js_to_number(js_arg(args, 1))))
  r.method(m, "f16round", 1, ->(this, args, nt) js_math_f16round(js_to_number(js_arg(args, 0))))
  r.method(m, "sumPrecise", 1, ->(this, args, nt) js_math_sum_precise(js_arg(args, 0)))
  js_math_watch(m)
  # BigInt
  bp = js_new_object(r.object_proto)
  bc = r.constructor("BigInt", 1, ->(this, args, nt) js_bigint_ctor(args, nt), bp)
  r.method(bc, "asUintN", 2, ->(this, args, nt) js_bigint_as(js_arg(args, 0), js_arg(args, 1), false))
  r.method(bc, "asIntN", 2, ->(this, args, nt) js_bigint_as(js_arg(args, 0), js_arg(args, 1), true))
  r.method(bp, "toString", 0, ->(this, args, nt) js_bigint_to_string(this, js_arg(args, 0)))
  r.method(bp, "toLocaleString", 0, ->(this, args, nt) js_bigint_to_string(this, nil))
  r.method(bp, "valueOf", 0, ->(this, args, nt) js_this_bigint(this))
  bp.define(SYM_TO_STRING_TAG, "BigInt", ATTR_C)
  nil

# The first argument as a number (a native's fast path when it already is one).
-> js_num_arg(args)
  x = args.size > 0 ? args[0] : nil
  return x if js_number?(x)
  js_to_number(x)

-> js_math_abs(x)
  x < ~0.0 ? ~0.0 - x : (x == ~0.0 ? ~0.0 : x)

-> js_math_sqrt(x)
  x < ~0.0 ? js_nan() : Math.sqrt(x)

# The next double above a positive finite number.
fn jsr_fnext_up(a) (i64) i64
  ll <<~IR
    %r = add i64 %a, 1
    ret i64 %r
  IR

-> js_next_up(a)
  wvalue_from_bits(jsr_fnext_up(wvalue_bits(a) ## i64))

-> js_string_to_bigint(s)
  t = js_trim(s)
  return 0 if t.size == 0
  neg = false
  signed = false
  if t.byte_at(0) == 45 || t.byte_at(0) == 43
    neg = t.byte_at(0) == 45
    signed = true
    t = t.slice(1, t.size - 1)
  return nil if t.size == 0
  radix = 10
  if t.size > 2 && t.byte_at(0) == 48 && (t.byte_at(1) | 32) == 120
    radix = 16
    t = t.slice(2, t.size - 2)
  elsif t.size > 2 && t.byte_at(0) == 48 && (t.byte_at(1) | 32) == 111
    radix = 8
    t = t.slice(2, t.size - 2)
  elsif t.size > 2 && t.byte_at(0) == 48 && (t.byte_at(1) | 32) == 98
    radix = 2
    t = t.slice(2, t.size - 2)
  return nil if signed && radix != 10
  v = 0 ## int
  i = 0
  while i < t.size
    d = js_digit(t.byte_at(i))
    return nil if d < 0 || d >= radix
    v = v * radix + d
    i += 1
  neg ? 0 - v : v

# Candidate search for ∃ x < n, P(x) % p = r. Only the kernel can
# discharge the original guard and equation at the proposed witness.
use core/metal

# Evaluate the syntax directly in (Z/pZ)[x]. Array length tracks the
# syntactic degree bound even if the leading coefficient becomes zero.
# Each recursive result is private, so addition can reuse the longer one.
-> residue_coefficients(t, p, fuel)
  fuel[0] -= 1
  if fuel[0] < 0
    return nil
  if t.tag == :bnd && t.idx == 0
    x = i64[2]
    x[1] = 1
    return x
  if t.tag == :lit && t.val <= 2147483647
    c = i64[1]
    c[0] = t.val % p
    return c
  if t.tag != :app || t.a.tag != :app || t.a.a.tag != :const
    return nil
  op = t.a.a.op
  if op != OP_ADD && op != OP_MUL && op != OP_POW
    return nil
  left = residue_coefficients(t.a.b, p, fuel)
  if left == nil
    return nil
  if op == OP_POW
    if left.size == 1 || t.b.tag != :lit || t.b.val < 1 || t.b.val > 8 || (left.size - 1) * t.b.val > 8
      return nil
    power = left
    e = 1
    while e < t.b.val
      power = residue_product(power, left, p)
      e += 1
    return power
  right = residue_coefficients(t.b, p, fuel)
  if right == nil
    return nil
  if op == OP_MUL
    if left.size + right.size > 10
      return nil
    return residue_product(left, right, p)
  if left.size < right.size
    left, right = right, left
  i = 0
  while i < right.size
    left[i] = (left[i] + right[i]) % p
    i += 1
  left

# Reduce each product before accumulating the next. With p < 2^31
# the product plus one residue fits in 62 bits, including for powers.
-> residue_product(a, b, p) (i64[] i64[] i64) i64[]
  out = i64[a.size + b.size - 1]
  i = 0
  while i < a.size
    j = 0
    while j < b.size
      out[i+j] = (out[i+j] + a[i]*b[j]) % p
      j += 1
    i += 1
  out

-> residue_witness(lam)
  if lam.tag != :lam || lam.ty != TY_NAT_SINGLETON
    return nil
  parts = dest_binop_op(lam.b, OP_AND)
  if parts == nil
    return nil
  bound = dest_cmp_rel(parts[0])
  if bound == nil || bound[0] == "=" || bound[1].tag != :bnd || bound[1].idx != 0 || bound[2].tag != :lit
    return nil
  limit = bound[2].val
  if bound[0] == "≤"
    limit = zadd(limit, 1)
  if limit < 1024
    return nil
  eq = dest_binop_op(parts[1], OP_EQ)
  if eq == nil
    return nil
  side = eq[0].tag == :lit ? 1 : 0
  mod = dest_binop_op(eq[side], OP_MOD)
  rhs = eq[1-side]
  if mod == nil || mod[1].tag != :lit || rhs.tag != :lit
    return nil
  p = mod[1].val
  if p < 1024 || p > 2147483647 || rhs.val >= p
    return nil
  if limit > p
    limit = p
  a = residue_coefficients(mod[0], p, [48])
  if a == nil || a.size == 1
    return nil
  deg = a.size - 1
  while deg > 0 && a[deg] == 0
    deg -= 1
  a[0] = int_fmod(zsub(a[0], rhs.val), p)
  if a[0] == 0
    return mk_nat(0)
  if deg == 0
    return nil
  if deg == 1
    # Divide out gcd(a₁,p) before inverting, including composite moduli.
    g = int_gcd(a[1], p)
    if a[0] % g != 0
      return nil
    modulus = p / g
    inverse = (a[1] / g).invmod(modulus)
    x = int_fmod(zmul((p - a[0]) / g, inverse), modulus)
    return x < limit ? mk_nat(x) : nil
  if deg == 2
    x = residue_quadratic(a, p)
    if x != nil && x < limit
      return mk_nat(x)
  x = residue_search(a, p, limit)
  x >= 0 && x < limit ? mk_nat(x) : nil

# A bounded Tonelli-Shanks search for odd moduli. For primes, p-1 =
# q*2^s with q odd and a nonresidue generates the needed 2-power group.
# For composites neither property is assumed. Bound the generator search,
# strictly decrease s and let the caller verify the square in every case.
-> residue_sqrt(y, p)
  if y == 0 || y == 1
    return y
  if p % 4 == 3
    return y.modpow((p + 1) / 4, p)
  q = p - 1
  s = 0
  while q % 2 == 0
    q = q / 2
    s += 1
  z = 2
  while z <= 32 && z.modpow((p - 1) / 2, p) != p - 1
    z += 1
  if z > 32
    return nil
  c = z.modpow(q, p)
  t = y.modpow(q, p)
  root = y.modpow((q + 1) / 2, p)
  while t != 1
    power = t
    i = 0
    while power != 1 && i < s
      power = int_fmod(zmul(power, power), p)
      i += 1
    if i >= s
      return nil
    b = c.modpow(1 << (s - i - 1), p)
    root = int_fmod(zmul(root, b), p)
    c = int_fmod(zmul(b, b), p)
    t = int_fmod(zmul(t, c), p)
    s = i
  root

# Complete the square: (x - h)^2 = h^2 - c/a with h = -b/(2a).
# Never assume primality. Check the square and fall back to the scan
# on a miss, including when a composite has more than two roots.
-> residue_quadratic(a, p)
  if p % 2 == 0 || int_gcd(a[2], p) != 1
    return nil
  inverse = (2 * a[2]).invmod(p)
  h = int_fmod(zmul(p - a[1], inverse), p)
  square = int_fmod(zsub(zmul(h, h), zmul(2 * a[0], inverse)), p)
  root = residue_sqrt(square, p)
  if root == nil || int_fmod(zmul(root, root), p) != square
    return nil
  left = int_fmod(h - root, p)
  right = (h + root) % p
  left < right ? left : right

# The Metal bridge caches pipelines per process. On M3 Max the first
# dispatch pays for itself at about 2^27 quadratic candidates. Subsequent
# calls need only a few million. Probe the prefix cheaply in either case.
RESIDUE_METAL_STATE = [nil]

-> residue_search(a, p, limit)
  threshold = RESIDUE_METAL_STATE[0] == true ? 8388608 : 268435456
  if (a.size - 1) * limit < threshold || RESIDUE_METAL_STATE[0] == false || Env.get("SATORI_METAL") == "0"
    return residue_cpu(a, p, 0, limit)
  lo = 262144
  x = residue_cpu(a, p, 0, lo)
  if x < lo
    return x
  while lo < limit
    hi = lo + 67108864
    if hi > limit
      hi = limit
    begin
      x = residue_metal(a, p, lo, hi)
      RESIDUE_METAL_STATE[0] = true
    rescue unavailable
      RESIDUE_METAL_STATE[0] = false
      return residue_cpu(a, p, lo, limit)
    if x < hi
      return x
    lo = hi
  limit

RESIDUE_SHADER = <<~MSL
#include <metal_stdlib>
using namespace metal;

kernel void residue_root(constant uint *a [[buffer(0)]],
                         device atomic_uint &best [[buffer(1)]],
                         constant uint &degree [[buffer(2)]],
                         constant uint &modulus [[buffer(3)]],
                         constant uint &start [[buffer(4)]],
                         constant ulong &recip [[buffer(5)]],
                         uint id [[thread_position_in_grid]]) {
  uint x = start + id;
  ulong y = a[degree];
  for (uint j = degree; j > 0; --j) {
    ulong z = y * x + a[j-1];
    uint rem = uint(z) - uint(mulhi(z, recip)) * modulus;
    y = min(rem, rem - modulus);
  }
  if (y == 0)
    atomic_fetch_min_explicit(&best, x, memory_order_relaxed);
}
MSL

-> residue_metal(coeffs, p, lo, hi)
  deg = coeffs.size - 1
  a = i32[deg + 1]
  i = 0
  while i <= deg
    a[i] = coeffs[i]
    i += 1
  # z < 2^62. Rounding 2^64/p down to a multiple of four makes
  # mulhi(z, reciprocal) at most one below the true quotient. Hence
  # rem < 2p fits uint, and one unsigned subtraction suffices.
  reciprocal = i64[1]
  reciprocal[0] = (4611686018427387904 / p) * 4
  best = metal_buffer(metal_device(), 4)
  result = hi
  begin
    metal_buffer_write_i32(best, 0, hi)
    metal_compute(RESIDUE_SHADER, "residue_root", [a, best, deg, p, lo, reciprocal], hi - lo)
    result = metal_buffer_read_i32(best, 0)
  ensure
    metal_buffer_release(best)
  result

# One lane per residue class modulo 128. Row k holds the kth forward
# difference with step 128. After seeding with Horner, advancing a block
# needs only modular additions. Update low rows first to read old values.
-> residue_cpu(a, p, lo, hi) (i64[] i64 i64 i64) i64
  deg = a.size - 1
  table = i64[(deg+1) * 128]
  i = 0
  while i < (deg+1)*128
    x = lo + i
    y = a[deg]
    j = deg
    while j > 0
      j -= 1
      y = (y*x + a[j]) % p
    table[i] = y
    i += 1
  k = 1
  while k <= deg
    i = (deg+1)*128 - 1
    while i >= k*128
      z = table[i] - table[i-128] ## i64
      table[i] = z < 0 ? z + p : z
      i -= 1
    k += 1
  base = lo
  while base < hi
    if residue_zero_mask(table) < 0
      i = 0
      while i < 128 && base + i < hi
        if table[i] == 0
          return base+i
        i += 1
    residue_advance(table, p, deg * 128)
    base += 128
  hi

# Each sum is in [0, 2p). After subtracting p, the sign mask adds
# it back exactly when needed. Read ahead so rows can update in place.
-> residue_advance(table, p, count) (i64[] i64 i64) i64
  i = 0
  while i < count
    z = table[i] + table[i + 128] - p ## i64
    table[i] = z + ((z >> 63) & p)
    i += 1
  i

# Only a zero residue sets the sign bit after subtracting one.
-> residue_zero_mask(table) (i64[]) i64
  mask = 0 ## i64
  i = 0
  while i < 128
    mask = mask | (table[i] - 1) ## i64
    i += 1
  mask

# Rational isotropy of the three-dimensional trace form. Diagonalize
# over Q and use Legendre descent on x² = a y² + b z². The work depends
# on the coefficients, never on a guess for the height of a generator.
+ Sl2Conic
  -> new()
    nil

  # Split n into its signed square-free part, a scale and the primes
  # in the square-free part. Use the existing integer value API.
  -> parts(n)
    m = n.abs
    root = m.isqrt
    sign = n < 0 ? -1 : 1
    if zmul(root,root) == m
      return [sign,root,[]]
    s = 1
    primes = []
    m.factor.each -> (p)
      s = zmul(s,int_pow(p.prime,p.exponent / 2))
      if p.exponent % 2 == 1
        primes.push(p.prime)
    [n / zmul(s,s),s,primes]

  # If p divides square-free b, a primitive solution has y nonzero
  # modulo p. Otherwise p divides x, then z, too. Combine x/y by CRT.
  -> root(a,primes)
    r = 0
    m = 1
    primes.each -> (p)
      y = int_fmod(a,p)
      u = residue_sqrt(y,p)
      if u == nil
        # The fast candidate routine can run out of trial nonresidues.
        # Exclude nonsquares before using the exact finite fallback.
        if y.modpow((p-1)/2,p) != 1
          return nil
        u = 0
        while u <= p / 2 && int_fmod(zmul(u,u),p) != y
          u = zadd(u,1)
      if int_fmod(zmul(u,u),p) != y
        return nil
      k = int_fmod(zmul(zsub(u,r),int_fmod(m,p).invmod(p)),p)
      r = zadd(r,zmul(k,m))
      m = zmul(m,p)
    r > m / 2 ? zsub(r,m) : r

  -> primitive(x,y,z)
    s = int_gcd(x,int_gcd(y,z))
    [x / s,y / s,z / s]

  # With |a| <= |b| and |r| <= |b|/2, |(r²-a)/b| <= |b|/4+1.
  # For |b| >= 2 this decreases the sum of absolute coefficients.
  # Multiply the two binary norms on the way back up.
  -> descend(a,b)
    if a < 0 && b < 0
      return nil
    if a == 1
      return [1,1,0]
    if b == 1
      return [1,0,1]
    if a == zsub(0,b)
      return [0,1,1]
    if a.abs > b.abs
      v = descend(b,a)
      return v == nil ? nil : [v[0],v[2],v[1]]
    factors = parts(b)
    if factors[1] != 1
      v = descend(a,factors[0])
      if v == nil
        return nil
      return primitive(zmul(v[0],factors[1]),zmul(v[1],factors[1]),v[2])
    r = root(a,factors[2])
    if r == nil
      return nil
    next_b = zsub(zmul(r,r),a) / b
    if next_b == 0
      return [r,1,0]
    v = descend(a,next_b)
    if v == nil
      return nil
    primitive(zadd(zmul(r,v[0]),zmul(a,v[1])),zadd(v[0],zmul(r,v[1])),zmul(next_b,v[2]))

  # Clearing a diagonal ratio n/d naively yields n*d. The determinant
  # often contributes an entire squared minor to one or both ratios.
  # Cancel any such visible squares before asking for prime powers.
  # The returned pair satisfies q * scale² = coefficient.
  -> coefficient(q,other)
    value = zmul(q[0],q[1])
    scale = 1
    [q[0],q[1],other[0],other[1]].each -> (factor)
      shared = int_gcd(value,factor)
      r = shared.isqrt
      if shared > 1 && zmul(r,r) == shared
        value = value / shared
        scale = zmul(scale,r)
    [value,q_make(q[1],scale)]

  -> point(trace)
    axes = [{0 => Q_ONE},{1 => Q_ONE},{2 => Q_ONE}]
    norms = []
    axes.each_with_index -> (v,i)
      d = trace.value(v)
      if q_zero?(d)
        return v
      norms.push(d)
      j = i+1
      while j < 3
        poly_add_scaled!(axes[j],v,q_neg(q_div(trace.pair(v,axes[j]),d)))
        j += 1
    a = q_neg(q_div(norms[1],norms[0]))
    b = q_neg(q_div(norms[2],norms[0]))
    ca = coefficient(a,b)
    cb = coefficient(b,a)
    v = descend(ca[0],cb[0])
    if v == nil
      return nil
    out = {}
    scales = [Q_ONE,ca[1],cb[1]]
    axes.each_with_index -> (axis,i) poly_add_scaled!(out,axis,q_mul([v[i],1],scales[i]))
    out = reduce_point(trace,integral(out))
    if out.empty?() || !q_zero?(trace.value(out))
      raise "invalid sl2 trace witness"
    out

  -> integral(out)
    if out.empty?()
      return out
    den = 1
    out.each -> (_,q) den = zmul(den / int_gcd(den,q[1]),q[1])
    divisor = 0
    out.each -> (_,q) divisor = int_gcd(divisor,zmul(q[0],den / q[1]))
    poly_scale(out,q_make(den,divisor))

  -> dot(a,b)
    zadd(zadd(zmul(a[0],b[0]),zmul(a[1],b[1])),zmul(a[2],b[2]))

  -> subtract(a,q,b)
    [zsub(a[0],zmul(q,b[0])),zsub(a[1],zmul(q,b[1])),zsub(a[2],zmul(q,b[2]))]

  # Reduce the size of a rational point before taking powers of the
  # raising operator. Reflection in w sends a null vector v to
  # Q(w)v - 2 B(v,w)w up to scale. This expression depends only on w
  # modulo v, so choose lifts with small perpendicular component.
  -> reduce_point(trace,point)
    while !point.empty?()
      v = [0,0,0]
      point.each -> (i,q) v[i] = q[0]
      size = dot(v,v)
      if size == 1
        break
      # Integer row operations give t.v = ±1 and a basis of v-perp.
      rows = [[1,0,0],[0,1,0],[0,0,1]]
      [1,2].each -> (i)
        while dot(v,rows[i]) != 0
          q = dot(v,rows[0]) / dot(v,rows[i])
          next_row = subtract(rows[0],q,rows[i])
          rows[0] = rows[i]
          rows[i] = next_row
      a = rows[1]
      b = rows[2]
      while true
        if dot(a,a) > dot(b,b)
          tmp = a
          a = b
          b = tmp
        norm = dot(a,a)
        q = int_fdiv(zadd(dot(a,b),norm / 2),norm)
        shorter = subtract(b,q,a)
        if dot(shorter,shorter) >= dot(b,b)
          break
        b = shorter
      t = rows[0]
      best = point
      [a,b,subtract(a,1,b),subtract(a,-1,b)].each -> (u)
        w = {}
        3.times -> (i)
          j = (i+1)%3
          k = (i+2)%3
          c = zsub(zmul(u[j],t[k]),zmul(u[k],t[j]))
          if c != 0
            w[i] = [c,1]
        p = poly_scale(point,trace.value(w)).dup()
        poly_add_scaled!(p,w,q_mul([-2,1],trace.pair(point,w)))
        if p.empty?()
          next
        p = integral(p)
        length = 0
        p.each -> (_,q) length = zadd(length,zmul(q[0],q[0]))
        if length < size
          best = p
          size = length
      if size == dot(v,v)
        break
      point = best
    point

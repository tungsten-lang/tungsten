# Exact count on four cyclic coordinates modulo the line
# (1,a,c,-1-a-c). See CYCLIC_SECTIONS.md for the interval convention.
+ CyclicSections
  ro :modulus
  ro :forbidden
  ro :colors

  -> new(m,b,a,c)
    if !m.is_a?(Integer) || m < 2 || m > 256 then raise "modulus outside 2..256"
    [a,c,b].each -> (u)
      if !u.is_a?(Integer) || u < 0 || u >= m then raise "expected a residue"
    if b == 0 then raise "forbidden sum must be nonzero"
    @modulus = m
    @forbidden = b
    @a = a
    @c = c
    @colors = 0
    @left = m*m
    @seen = i64[m*m]

  # Return the least r with -r*d = b, or -1 if none exists.
  -> multiplier(d)
    if !d.is_a?(Integer) || d < 1 then raise "positive denominator required"
    m = @modulus
    i = 1
    while i < m
      if (i*(d%m)+@forbidden)%m == 0 then return i
      i += 1
    -1

  # Add all m translates with lower triple (t,a*t+u,c*t+v).
  # Return the number of newly covered zero tuples.
  -> add(lengths,u,v)
    m = @modulus
    if !lengths.is_a?(Array) || lengths.size != 4 then raise "four lengths required"
    [u,v].each -> (x)
      if !x.is_a?(Integer) || x < 0 || x >= m then raise "shift outside grid"
    total = 0
    lengths.each -> (x)
      if !x.is_a?(Integer) || x < 1 || x > m then raise "invalid length"
      total += x
    if total > m+2 then raise "intervals can hit forbidden sum"
    hit = CyclicSections.mark(m,m-1-@forbidden,@a,@c,u,v,lengths[0],lengths[1],lengths[2],lengths[3],@seen)
    @left -= hit
    @colors += m
    m*hit

  -> missed()
    @modulus*@left

  -> .mark(m,s,a,c,u,v,i,j,k,l,seen) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64[]) i64
    hits = 0
    x = 0
    while x < i
      y = 0
      while y < j
        z = s-x-y-l+1
        if z < 0 then z = 0
        while z < k && z <= s-x-y
          key = (m*m+y+u-a*x)%m*m+(m*m+z+v-c*x)%m
          if seen[key] == 0
            seen[key] = 1
            hits += 1
          z += 1
        y += 1
      x += 1
    hits

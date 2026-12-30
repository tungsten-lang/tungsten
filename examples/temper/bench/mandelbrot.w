# Benchmarks Game mandelbrot, one thread, PBM on stdout. The same algorithm as
# blood-benchmarks clbg-kernels/mandelbrot with analytic interior rejection.
-> plot(n, buf) (i64 u8[]) i64
  size = n ## f64
  inv = ~2.0 / size ## f64
  tail = 8 - (n & 7) ## i64
  pos = 0 ## i64
  y = 0 ## i64
  while y < n
    fy = y ## f64
    ci = fy * inv - ~1.0 ## f64
    acc = 0 ## i64
    bit = 0 ## i64
    x = 0 ## i64
    while x < n
      fx = x ## f64
      cr = fx * inv - ~1.5 ## f64
      zr = ~0.0 ## f64
      zi = ~0.0 ## f64
      tr = ~0.0 ## f64
      ti = ~0.0 ## f64
      i = 0 ## i64
      xq = cr - ~0.25 ## f64
      yq = ci * ci ## f64
      q = xq * xq + yq ## f64
      if q * (q + xq) < ~0.25 * yq - ~1e-13 || (cr + ~1.0) * (cr + ~1.0) + yq < ~0.0624999999999
        i = 50
      while i < 50 && tr + ti <= ~4.0
        zi = ~2.0 * zr * zi + ci
        zr = tr - ti + cr
        tr = zr * zr
        ti = zi * zi
        i += 1
      acc = acc << 1
      acc = acc + 1 if tr + ti <= ~4.0
      bit += 1
      if bit == 8
        buf[pos] = acc
        pos += 1
        acc = 0
        bit = 0
      elsif x == n - 1
        buf[pos] = acc << tail
        pos += 1
        acc = 0
        bit = 0
      x += 1
    y += 1
  pos

n = (ARGV.size > 0 ? ARGV[0].to_i : 4000) ## i64
bytes = ((n + 7) >> 3) * n ## i64
buf = u8[bytes]
plot(n, buf)
header = "P4\n[n] [n]\n"
out = u8[header.size + bytes]
i = 0 ## i64
header.bytes.each -> (b)
  out[i] = b
  i += 1
j = 0 ## i64
while j < bytes
  out[i + j] = buf[j]
  j += 1
File.write_bytes("/dev/stdout", out)

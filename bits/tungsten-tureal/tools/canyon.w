use ../lib/page_cook
GC.enable

# A ridged alpine basin crossed by a river. Every page samples the same
# continuous terrain, so parent and child vertices coincide exactly.
+ Basin
  -> new
    @noise = []
    seed = 42017
    65536.times ->(i)
      seed = (seed*48271)%2147483647
      @noise.push(seed / ~1073741824.0-1)

  -> noise(u,v)
    a = u.floor
    b = v.floor
    x = u-a
    z = v-b
    x *= x*(3-2*x)
    z *= z*(3-2*z)
    i = a&255
    j = (a+1)&255
    m = (b&255)*256
    n = ((b+1)&255)*256
    (@noise[m+i]*(1-x)+@noise[m+j]*x)*(1-z)+(@noise[n+i]*(1-x)+@noise[n+j]*x)*z

  -> elevation(x,z)
    river = (x-~0.13*Math.sin(6*z)-~0.065*Math.sin(12*z)).abs
    t = river*~2.1+~0.13*noise(7*x+4,6*z)
    t = ~0.0 if t < 0
    t = ~1.0 if t > 1
    valley = t*t*(3-2*t)
    u = x*~3.7+~0.42*noise(5*x,5*z)
    v = z*~3.7+~0.42*noise(5*x+23,5*z)
    amp = ~0.41
    height = ~0.0
    8.times ->(k)
      r = 1-noise(u,v).abs
      height += amp*r*r
      a = u*~1.72+v*~1.1
      v = v*~1.72-u*~1.1
      u = a
      amp *= ~0.48
    h = ~0.043+~0.081*noise(x*4,z*3)+~0.12*height+valley*(~0.11+~0.81*height)
    h -= ~0.11*Math.exp(-river*river*215)
    [[h,~0.0].max,~1.0].min

depth = 6
canyon = Basin.new
n = 32 << depth
pixels = u8[(n+1)*(n+1)*2]
(n+1).times ->(j)
  z = j*~2.0 / n-1
  (n+1).times ->(i)
    v = (65535*canyon.elevation(i*~2.0 / n-1,z)).round
    k = (j*(n+1)+i)*2
    pixels[k] = v%256
    pixels[k+1] = v / 256
  << "Basin row [j] of [n]" if j%512 == 0
Tureal:PageCook.new(depth,pixels).write(argv()[0])
<< "Cooked [2*n*n] source triangles"

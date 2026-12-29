# Unnormalized section of [0,a] x [0,b] x [0,c] x [0,d].
# six() returns six times the measure in the first three coordinates.
+ BoxSlice
  -> .part(x) (i64) i64
    if x <= 0 then return 0
    x*x*x

  -> .six(a,b,c,d,t) (i64 i64 i64 i64 i64) i64
    if a < 0 || b < 0 || c < 0 || d < 0 then raise "negative width"
    if a > 1000000 || b > 1000000 || c > 1000000 || d > 1000000 then raise "width above one million"
    s = a+b+c+d
    if t <= 0 || t >= s || a*b == 0 || c*d == 0 then return 0
    if s-t < t then t = s-t
    if t > 1000000 then raise "reflected depth above one million"
    v = t*t*t
    v -= BoxSlice.part(t-a)+BoxSlice.part(t-b)+BoxSlice.part(t-c)+BoxSlice.part(t-d)
    v += BoxSlice.part(t-a-b)+BoxSlice.part(t-a-c)+BoxSlice.part(t-a-d)
    v += BoxSlice.part(t-b-c)+BoxSlice.part(t-b-d)+BoxSlice.part(t-c-d)
    v -= BoxSlice.part(t-s+a)+BoxSlice.part(t-s+b)+BoxSlice.part(t-s+c)+BoxSlice.part(t-s+d)
    v

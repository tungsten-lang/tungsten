# A bare reopening supplies methods to specializations of the named template.
+ Vec3
  -> half
    self / 2

+ Vec3
  -> twice
    self * 2

v = Vec3<f64>.new([~6.0, ~8.0, ~10.0] ## f64[3])
w = Vec3<f32>.new([~4.0, ~6.0, ~8.0] ## f32[3])
raise "Vec3 extension" if v.half.x != ~3.0 || w.half.z != ~4.0
raise "second reopen" if v.twice.y != ~16.0 || w.twice.z != ~16.0
raise "Vector ancestry" if !v.is_a?("Vector")
raise "original overloads" if (v / v).z != ~1.0 || (v ⊙ v).y != ~64.0

+ OpenSample<T>
  -> new(@value)
  -> scale(x)
    @value + x
  -> extra(x)
    @value - x

+ OpenSample
  -> scale(x)
    @value * x

s = OpenSample<i64>.new(9)
raise "override" if s.scale(4) != 36 || s.extra(2) != 7
<< "generic reopen OK"

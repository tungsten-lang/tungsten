# spec: compiled -- exercise the fused CPU worker with nonzero view offsets
use core/env

# Disable Metal in this spec process before the first dispatch. The size
# must still take the outlined worker path rather than the inline loop.
Env.set("TUNGSTEN_FUSED_GPU", "0")

-> combine_views(left, right) (f32[] f32[])
  (left .* ~2.0) .+ right

# The second fused loop can consume its own output buffer. This is the
# exact-alias case that Metal leaves to the CPU.
-> check_in_place(left, right) (f32[] f32[])
  y = (left .* ~2.0) .+ right
  y = (y .- right) .+ left
  i = 0 ## i64
  while i < left.size()
    raise "in-place slice at [i]" if y[i] != ~3.0 * i + ~12.0
    i += 1

n = 2097152
raise "CPU worker threshold not reached" if ccall_nobox("w_fused_should_mt", n ## i64, 0 ## i64) == 0
parent = f32[n + 8]
i = 0 ## i64
while i < n + 8
  parent[i] = i + ~1.0
  i += 1
a = parent[2..n + 2]
a.shift()
b = parent[4...n + 6]
b.shift()
b.shift()
out = combine_views(a, b)
reversed = combine_views(b, a)
check_in_place(a, b)
raise "wrong length" if out.size() != n || reversed.size() != n
i = 0 ## i64
while i < n
  raise "fused slice at [i]" if out[i] != ~3.0 * i + ~15.0
  raise "reversed slice at [i]" if reversed[i] != ~3.0 * i + ~18.0
  i += 1
i = 0 ## i64
while i < parent.size()
  raise "input changed at [i]" if parent[i] != i + ~1.0
  i += 1
<< "PASS fused CPU slice fallback"

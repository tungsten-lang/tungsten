# spec: compiled -- exercise the fused CPU worker with nonzero view offsets
# Run with TUNGSTEN_FUSED_GPU=0 to force the same fallback on a Metal host.
-> combine_views(left, right) (f32[] f32[])
  (left .* ~2.0) .+ right

n = 2097152
parent = f32[n + 8]
i = 0 ## i64
while i < n + 8
  parent[i] = i + ~1.0
  i += 1
a = parent[2..n + 2]
a.shift()
b = parent[6...n + 6]
out = combine_views(a, b)
raise "wrong length" if out.size() != n
i = 0 ## i64
while i < n
  raise "fused slice at [i]" if out[i] != ~3.0 * i + ~15.0
  raise "input changed at [i]" if parent[i + 3] != i + ~4.0
  i += 1
<< "PASS fused CPU slice fallback"

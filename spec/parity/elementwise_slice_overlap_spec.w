# A fused result may read overlapping views, but must not overwrite them.
-> check(got, want)
  raise "got [got], expected [want]" if got != want

# Re-enter the same output slot with two views of its previous result.
# Keep the allocation above 128 bytes so it is eligible for reuse.
-> combine(left, right) (f32[] f32[])
  result = (left .* ~2.0) .+ right ## reuse
  result

x = f32[66]
i = 0
while i < 66
  x[i] = i + ~1.0
  i += 1

parent = combine(x[1..65], x[0...65])
low = parent[0...64]
high = parent[1..]
out = combine(low, high)
check(out.size(), 64)
check(parent.size(), 65)
i = 0
while i < 64
  # parent[i] = 2*(i+2) + (i+1). Compute from i, independent of any writes.
  original = ~3.0 * i + ~5.0
  check(low[i], original)
  check(high[i], original + ~3.0)
  check(out[i], ~3.0 * original + ~3.0)
  i += 1
out[1] = ~99.0
check(high[0], ~8.0)
high[0] = ~77.0
check(low[1], ~77.0)
check(out[1], ~99.0)

# Ordinary reassignment must also preserve views of the previous destination.
-> automatic_overlap(n) (i64)
  x = i64[n]
  i = 0
  while i < n
    x[i] = i
    i += 1
  y = (x .* 2) .+ 1
  left = y[1..]
  right = y[0...n - 1]
  y = (left .* 3) .- right
  i = 0
  while i < n - 1
    check(y[i], 4 * i + 8)
    check(left[i], 2 * i + 3)
    check(right[i], 2 * i + 1)
    i += 1

automatic_overlap(65)
<< "PASS elementwise overlapping slices"

# spec: metal
# Call the fused dispatcher directly so a CPU fallback cannot hide a failed
# Metal dispatch. Its argument block holds the output followed by the inputs.
use core/metal

-> dispatch(dst, a, b, n) (f32[] f32[] f32[] i64) i64
  src = "#include <metal_stdlib>\nusing namespace metal;\n"
  src += "kernel void fuse(device const float* a \[\[buffer(0)]], device const float* b \[\[buffer(1)]], "
  src += "device float* dst \[\[buffer(2)]], constant float* s \[\[buffer(3)]], constant uint& n \[\[buffer(4)]], "
  src += "uint i \[\[thread_position_in_grid]]) { if (i < n) dst\[i] = a\[i] * 2.0f + b\[i]; }\n"
  blk = stack_alloc(24)
  raw_store_u64(blk, 0, wvalue_bits(dst))
  raw_store_u64(blk, 8, wvalue_bits(a))
  raw_store_u64(blk, 16, wvalue_bits(b))
  ccall_nobox("w_fused_gpu_run", 0 ## i64, wvalue_bits(src), blk, 2 ## i64, 0 ## i64, n)

# Use the default GPU threshold and page-aligned f32 views. Each output
# element lies ahead of one input and behind the other.
n = 2097152
gap = 4096
parent = metal_array(-32, n + 2 * gap) ## f32[]
i = 0 ## i64
while i < n + 2 * gap
  parent[i] = i + ~1.0
  i += 1
a = parent[0...n]
b = parent[2 * gap..]
dst = parent[gap...gap + n]
prefix = parent[gap - 1]
suffix = parent[gap + n]
raise "Metal declined shifted output" if dispatch(dst, a, b, n) != 1
i = 0 ## i64
while i < n
  expected = ~3.0 * (i + 1) + 2 * gap
  raise "overlap at [i]" if dst[i] != expected
  i += 1
raise "prefix changed" if parent[gap - 1] != prefix
raise "suffix changed" if parent[gap + n] != suffix

# Reuse the same kernel with unaligned views and nonzero header starts.
# The two inputs overlap, while the destination has its own guard elements.
left = parent[2..n + 2]
right = parent[5..n + 5]
left.shift()
right.shift()
guarded = f32[n + 4]
window = guarded[1..n + 1]
window.shift()
raise "Metal declined offset inputs" if dispatch(window, left, right, n) != 1
i = 0 ## i64
while i < n
  expected = (parent[i + 3] * ~2.0 + parent[i + 6]) ## f32
  raise "offset at [i]" if guarded[i + 2] != expected
  i += 1
raise "copy back escaped the view" if guarded[1] != ~0.0 || guarded[n + 2] != ~0.0

# A different header can denote exactly the same logical interval.
same = parent[3...n + 3]
before = parent[3]
raise "in-place update must fall back" if dispatch(same, left, window, n) != 0
raise "fallback modified the input" if parent[3] != before

# The output matches right exactly but writes three elements ahead of left.
# Its shifted overlap requires staging regardless of which input comes first.
dest = parent[6...n + 6]
raise "mixed overlap declined" if dispatch(dest, left, right, n) != 1
i = 0 ## i64
while i < n
  raise "mixed overlap at [i]" if dest[i] != window[i]
  i += 1

# Reuse the same destination with the input order reversed. Save a reference
# before any writes can reach the shared storage.
i = 0 ## i64
while i < n
  window[i] = right[i] * ~2.0 + left[i]
  i += 1
raise "reversed overlap declined" if dispatch(dest, right, left, n) != 1
i = 0 ## i64
while i < n
  raise "reversed overlap at [i]" if dest[i] != window[i]
  i += 1
<< "PASS fused Metal slice dispatch"

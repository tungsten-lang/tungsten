# Metal parity checks for the optimized Qwen 4 path. No weights needed.
use core/metal

device = metal_device()
queue = metal_queue(device)
kd = __DIR__ + "/../lib/kernels/"

-> library(file)
  metal_compile_source(device, read_file(kd + file + ".metal"))

-> buf(size)
  metal_buffer(device, size * 4)

-> check(label, expected, actual, size)
  i = 0
  while i < size
    if metal_buffer_read_i32(expected, i) != metal_buffer_read_i32(actual, i)
      raise "Qwen 4 [label] mismatch at index [i]"
    i += 1

fused = library("qwen4_fused")
route = metal_pipeline(fused, "q4_route")
ref_route = metal_pipeline(library("qwen3_6/router_softmax_topk8"), "router_softmax_topk8")
logits = buf(256)
ids = buf(8)
scores = buf(8)
expected_ids = buf(8)
expected_scores = buf(8)

# All equal, repeated maxima, and distinct logits. Compare the order as
# well as the normalized weights of the eight selected experts.
[1, 7, 256].each ->(period)
  i = 0
  while i < 256
    metal_buffer_write_f32(logits, i, Math.sin(~0.73 * (i % period)))
    i += 1
  metal_batch_begin(queue)
  metal_dispatch_groups(queue, ref_route, [logits, expected_ids, expected_scores], 1, 256)
  metal_dispatch_groups(queue, route, [logits, ids, scores], 1, 32)
  metal_batch_commit(queue)
  check("routing indices [period]", expected_ids, ids, 8)
  check("routing weights [period]", expected_scores, scores, 8)

attention = metal_pipeline(fused, "q4_attention")
ref_attention = metal_pipeline(library("qwen3_6/sdpa_decode_hd256"), "sdpa_decode_hd256")
q = buf(4096)
k = buf(2048 * 512)
v = buf(2048 * 512)
expected = buf(4096)
out = buf(4096)
i = 0
while i < 2048 * 512
  if i < 4096 then metal_buffer_write_f32(q, i, Math.cos(~0.13 * i))
  metal_buffer_write_f32(k, i, Math.sin(~0.14 * i))
  metal_buffer_write_f32(v, i, Math.cos(~0.31 * i))
  i += 1
[1, 7, 8, 9, 255, 256, 257, 2047, 2048].each ->(length)
  metal_batch_begin(queue)
  metal_dispatch_groups(queue, ref_attention, [q, k, v, expected, 8, length, 256, 512, ~0.0625], 16, 256)
  metal_dispatch_groups(queue, attention, [q, k, v, out, length], 16, 256)
  metal_batch_commit(queue)
  check("attention [length]", expected, out, 4096)

# Simulate the 256 + 4 MXFP8 projection with bounded packed weights.
# Use separate buffers for the two matrices and their scales.
x = buf(8192)
i = 0
while i < 8192
  metal_buffer_write_f32(x, i, Math.sin(~0.37 * i))
  i += 1

-> packed(rows, seed)
  weights = buf(8192 * rows / 4)
  scales = buf(8192 * rows / 128)
  i = 0
  while i < 8192 * rows / 4
    metal_buffer_write_i32(weights, i, 0x32ab40be ^ ((i + seed) * 17 & 0x0f0f0f0f))
    if i % 32 == 0 then metal_buffer_write_i32(scales, i / 32, 0x797a7c7b)
    i += 1
  [weights, scales]

down = packed(256, 1)
inj = packed(4, 7)
ref_mx = metal_pipeline(library("qwen4"), "mx_mv")
silu = metal_pipeline(library("qwen4_fn/hc_ops"), "silu_div")
combined = metal_pipeline(fused, "q4_hc_down")
second = buf(512)
expected_second = buf(512)
metal_batch_begin(queue)
metal_dispatch_groups(queue, ref_mx, [down[0], down[1], x, expected, 8192], 256, 32)
metal_dispatch_groups(queue, ref_mx, [inj[0], inj[1], x, expected_second, 8192], 4, 32)
metal_dispatch_n(queue, silu, [expected, expected, ~4.0, 256], 256)
metal_dispatch_groups(queue, combined, [down[0], down[1], inj[0], inj[1], x, out, second], 130, 32)
metal_batch_commit(queue)
check("bottleneck", expected, out, 256)
check("injection", expected_second, second, 4)

ref_bf = metal_pipeline(library("shared/bf16_matvec"), "bf16_matvec")
pair = metal_pipeline(fused, "q4_bf_pair")
a = buf(512 * 2048 / 2)
b = buf(512 * 2048 / 2)
i = 0
while i < 512 * 2048
  metal_buffer_write_bf16(a, i, Math.sin(~0.61 * i))
  metal_buffer_write_bf16(b, i, Math.cos(~0.24 * i))
  i += 1
[[32, 32], [256, 1], [512, 512]].each ->(shape)
  n = shape[0]
  m = shape[1]
  metal_batch_begin(queue)
  metal_dispatch_groups(queue, ref_bf, [a, x, expected, 2048], n, 32)
  metal_dispatch_groups(queue, ref_bf, [b, x, expected_second, 2048], m, 32)
  metal_dispatch_groups(queue, pair, [a, b, x, out, second, n], n + m, 32)
  metal_batch_commit(queue)
  check("first BF16 [n]", expected, out, n)
  check("second BF16 [m]", expected_second, second, m)

# FP32 matrix instructions add in hardware order. The default rectangular
# tiles must agree bit for bit. Exercise complete and partial token tiles.
-> check_close(label, expected, actual, size)
  i = 0
  while i < size
    x = metal_buffer_read_f32(expected, i)
    y = metal_buffer_read_f32(actual, i)
    delta = x - y
    # Finite bounded inputs. The inequality also rejects NaNs.
    if !(delta * delta <= ~0.000001 + x * x * ~0.00000001)
      raise "Qwen 4 [label] mismatch at index [i], [x] vs [y]"
    i += 1

mm = library("qwen4_mm")
prompt = library("qwen4_prefill")
mx_rows = metal_pipeline(prompt, "q4_mx_prompt")
bf_rows = metal_pipeline(prompt, "q4_bf_prompt")
mx_tile = metal_pipeline(mm, "q4_mx_mm")
bf_tile = metal_pipeline(mm, "q4_bf_mm")
mx_mma = metal_pipeline(mm, "q4_mx_mma")
bf_mma = metal_pipeline(mm, "q4_bf_mma")
input = buf(8192 * 33)
i = 0
while i < 8192 * 33
  metal_buffer_write_f32(input, i, Math.cos(~0.017 * i))
  i += 1

gold = buf(33 * 512)
tile = buf(33 * 512)
mma = buf(33 * 512)
[2, 8, 17, 32, 33].each ->(count)
  groups16 = ((count + 15) / 16).to_i
  groups8 = ((count + 7) / 8).to_i
  groups32 = ((count + 31) / 32).to_i
  metal_batch_begin(queue)
  metal_dispatch_groups(queue, mx_rows, [down[0], down[1], input, gold, 8192, 256, count], 128 * groups16, 64)
  metal_dispatch_groups(queue, mx_tile, [down[0], down[1], input, tile, 8192, 256, count], 32 * groups8, 64)
  metal_dispatch_groups(queue, mx_mma, [down[0], down[1], input, mma, 8192, 256, count], 8 * groups32, 128)
  metal_batch_commit(queue)
  check("MXFP8 tile [count]", gold, tile, count * 256)
  check_close("MXFP8 MMA [count]", gold, mma, count * 256)

  metal_batch_begin(queue)
  metal_dispatch_groups(queue, mx_rows, [inj[0], inj[1], input, gold, 8192, 4, count], 2 * groups16, 64)
  metal_dispatch_groups(queue, mx_tile, [inj[0], inj[1], input, tile, 8192, 4, count], groups8, 32)
  metal_batch_commit(queue)
  check("injection tile [count]", gold, tile, count * 4)

  metal_batch_begin(queue)
  metal_dispatch_groups(queue, bf_rows, [a, input, gold, 512, count], 512 * groups16, 32)
  metal_dispatch_groups(queue, bf_tile, [a, input, tile, 512, count], 64 * groups8, 64)
  metal_dispatch_groups(queue, bf_mma, [a, input, mma, 512, count], 16 * groups32, 128)
  metal_batch_commit(queue)
  check("BF16 tile [count]", gold, tile, count * 512)
  check_close("BF16 MMA [count]", gold, mma, count * 512)

<< "Qwen 4 fused, tiled and hardware matrix checks passed"

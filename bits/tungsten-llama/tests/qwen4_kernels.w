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

# Exercise every pair of FP4 codes, including negative zero. Rebuild
# the scalar sign and magnitude fields independently in each lane.
probe = "\nkernel void check_nibbles(device float2 *out \[\[buffer(0)]], " +
  "uint i \[\[thread_position_in_grid]]) { out\[i] = nv_pair(uchar(i)); }\n"
packed_ref = buf(512)
packed_pair = buf(512)
levels = [~0.0, ~0.5, ~1.0, ~1.5, ~2.0, ~3.0, ~4.0, ~6.0]
i = 0
while i < 512
  byte = (i / 2).to_i
  code = i % 2 == 0 ? byte % 16 : (byte / 16).to_i
  sign = code >= 8 ? -~1.0 : ~1.0
  metal_buffer_write_f32(packed_ref, i, sign * levels[code % 8] / ~16384.0)
  i += 1
["qwen4_decode", "qwen4_mv"].each ->(file)
  lib = metal_compile_source(device, read_file(kd + file + ".metal") + probe)
  pipeline = metal_pipeline(lib, "check_nibbles")
  metal_batch_begin(queue)
  metal_dispatch_n(queue, pipeline, [packed_pair], 256)
  metal_batch_commit(queue)
  check("packed FP4 [file]", packed_ref, packed_pair, 512)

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

# Real two-row verifier layout, including independent token offsets.
matvec = library("qwen4_mv")
mx_two = metal_pipeline_with_int_constants(matvec, "mx_two", [8192, 2, 256])
bf_two = metal_pipeline(mm, "q4_bf_two")
metal_batch_begin(queue)
metal_dispatch_groups(queue, mx_rows, [down[0], down[1], input, gold, 8192, 256, 2], 128, 64)
metal_dispatch_groups(queue, mx_two, [down[0], down[1], input, tile], 128, 32)
metal_batch_commit(queue)
check("paired MXFP8", gold, tile, 512)
metal_batch_begin(queue)
metal_dispatch_groups(queue, bf_rows, [a, input, gold, 512, 2], 512, 32)
metal_dispatch_groups(queue, bf_two, [a, input, tile, 512, 2], 512, 32)
metal_batch_commit(queue)
check("paired BF16", gold, tile, 1024)

# Predictor inputs, including a partial final panel and the four-stream
# hidden projection, must match the previous variable-length reduction.
draft = metal_pipeline(mm, "q4_draft_bf")
multi = metal_pipeline(library("qwen4_fn/fn_multi"), "bf16_matvec_multi_p")
[[2048, 512, 2], [2048, 512, 8], [2048, 512, 17], [8192, 4, 2], [8192, 4, 33], [256, 512, 3]].each ->(shape)
  width = shape[0]
  channels = shape[1]
  count = shape[2]
  work = channels * ((count + 7) / 8).to_i
  metal_batch_begin(queue)
  metal_dispatch_groups(queue, multi, [a, input, gold, width, channels, count], work, 32)
  metal_dispatch_groups(queue, draft, [a, input, tile, width, channels, count], work, 32)
  metal_batch_commit(queue)
  check("draft BF16 [width] x [channels] for [count] rows", gold, tile, count * channels)

# Test both BF16 predictor gathers at reduced output width. Eight
# different experts in reverse order fit in the existing weight buffer.
gather = metal_pipeline(library("qwen4_fn/mtp_ops"), "bf16_moe_gather_multi")
i = 0
while i < 8
  metal_buffer_write_i32(ids, i, 7 - i)
  i += 1
[2048, 512].each ->(width)
  one = metal_pipeline_with_int_constants(matvec, "draft_moe", [width, 1, 64])
  per_slot = width == 512 ? 1 : 0
  threads = width == 512 ? 128 : 64
  metal_batch_begin(queue)
  metal_dispatch_groups(queue, gather, [a, ids, input, gold, width, 64, width * 64, 0, 8, per_slot], 64, 64)
  metal_dispatch_groups(queue, one, [a, ids, input, tile], 512 * 32 / threads, threads)
  metal_batch_commit(queue)
  check("draft experts [width]", gold, tile, 512)

# The largest prompt has 1,024 assignments. Cover slot 1,023 and
# lengths on both sides of a four-token expert tile boundary.
order_pipe = metal_pipeline(prompt, "q4_order")
jobs = buf(1024)
permutation = buf(1024)
[1, 2, 3, 4, 5, 7, 8, 9, 128].each ->(count)
  i = 0
  while i < count * 8
    metal_buffer_write_i32(jobs, i, 7 - (i % 8))
    i += 1
  metal_batch_begin(queue)
  metal_dispatch_n(queue, order_pipe, [jobs, permutation, count * 8], count * 8)
  metal_batch_commit(queue)
  i = 0
  while i < count * 8
    rank = i % count
    slot = 8 * rank + 7 - (i / count).to_i
    size = count - rank
    if size > 4 then size = 4
    if rank % 4 != 0 then size = 0
    if metal_buffer_read_i32(permutation, i) != slot + size * 1024
      raise "Unexpected routed tile for [count] tokens at [i]"
    i += 1

pair_two = metal_pipeline(fused, "q4_bf_pair_two")
hc_two = metal_pipeline(fused, "q4_hc_down_two")
metal_batch_begin(queue)
metal_dispatch_groups(queue, mx_rows, [down[0], down[1], input, gold, 8192, 256, 2], 256, 32)
metal_dispatch_groups(queue, mx_rows, [inj[0], inj[1], input, expected_second, 8192, 4, 2], 4, 32)
metal_dispatch_n(queue, silu, [gold, gold, ~4.0, 512], 512)
metal_dispatch_groups(queue, hc_two, [down[0], down[1], inj[0], inj[1], input, tile, second], 260, 32)
metal_batch_commit(queue)
check("paired bottleneck", gold, tile, 512)
check("paired injection", expected_second, second, 8)
metal_batch_begin(queue)
metal_dispatch_groups(queue, bf_rows, [a, input, gold, 256, 2], 256, 32)
metal_dispatch_groups(queue, bf_rows, [b, input, expected_second, 1, 2], 1, 32)
metal_dispatch_groups(queue, pair_two, [a, b, input, tile, second, 256, 1], 257, 32)
metal_batch_commit(queue)
check("paired router", gold, tile, 512)
check("paired shared gate", expected_second, second, 2)

short_mx = metal_pipeline(mm, "q4_mx_short")
short_bf = metal_pipeline(mm, "q4_bf_short")
[3, 4].each ->(count)
  metal_batch_begin(queue)
  metal_dispatch_groups(queue, mx_rows, [down[0], down[1], input, gold, 8192, 256, count], 256, 32)
  metal_dispatch_groups(queue, short_mx, [down[0], down[1], input, tile, 8192, 256, count], 64, 32)
  metal_batch_commit(queue)
  check("short MXFP8 [count]", gold, tile, 256 * count)
  metal_batch_begin(queue)
  metal_dispatch_groups(queue, bf_rows, [a, input, gold, 512, count], 512, 32)
  metal_dispatch_groups(queue, short_bf, [a, input, tile, 512, count], 128, 32)
  metal_batch_commit(queue)
  check("short BF16 [count]", gold, tile, 512 * count)

# Check all four residual streams in a verifier pair against separate
# update and normalization passes, including the stored unscaled state.
residual = buf(16384)
reference = buf(16384)
norm_ref = buf(16384)
norm_out = buf(16384)
coeff = buf(8)
i = 0
while i < 16384
  a0 = Math.cos(~0.05 * i)
  metal_buffer_write_f32(residual, i, a0)
  metal_buffer_write_f32(reference, i, a0)
  if i < 8 then metal_buffer_write_f32(coeff, i, ~1.1 * i - ~3.5)
  i += 1
prefill_lib = library("qwen4_prefill")
apply = metal_pipeline(prefill_lib, "q4_inject")
normalize = metal_pipeline(prefill_lib, "q4_norm")
inject_norm = metal_pipeline(fused, "q4_inject_norm")
metal_batch_begin(queue)
metal_dispatch_n(queue, apply, [reference, x, coeff], 16384)
metal_dispatch_groups(queue, normalize, [reference, x, norm_ref, ~0.000001], 8, 256)
metal_dispatch_groups(queue, inject_norm, [residual, x, coeff, x, norm_out, ~0.000001], 8, 256)
metal_batch_commit(queue)
check("updated residuals", reference, residual, 16384)
check("normalized residuals", norm_ref, norm_out, 16384)

# Compare partial RoPE, normalized queries and direct KV writes. The draft
# can have different rotary and cache positions, including a keys-only pass.
prepare = metal_pipeline(fused, "q4_prepare_attention")
norm_head = metal_pipeline(library("shared/per_head_norm"), "per_head_norm")
split_query = metal_pipeline(library("qwen3_6/split_q_gate"), "split_q_gate")
rotate = metal_pipeline(library("qwen4_prefill"), "q4_rope")
packed_q = buf(8192 * 3)
keys = buf(512 * 3)
values = buf(512 * 3)
saved_k = buf(512 * 3)
weights = buf(256)
cosine = buf(32 * 3)
sine = buf(32 * 3)
query = buf(4096 * 3)
gate = buf(4096 * 3)
query_ref = buf(4096 * 3)
gate_ref = buf(4096 * 3)
i = 0
while i < 8192 * 3
  metal_buffer_write_f32(packed_q, i, Math.sin(i * ~0.73))
  if i < 512 * 3
    metal_buffer_write_f32(keys, i, Math.cos(i * ~0.13))
    metal_buffer_write_f32(saved_k, i, Math.cos(i * ~0.13))
    metal_buffer_write_f32(values, i, Math.sin(i * ~0.87))
  if i < 256 then metal_buffer_write_f32(weights, i, ~1.0 + Math.sin(~0.24 * i))
  if i < 96
    metal_buffer_write_f32(cosine, i, Math.cos(i * ~0.07))
    metal_buffer_write_f32(sine, i, Math.sin(i * ~0.07))
  i += 1
metal_batch_begin(queue)
metal_dispatch_n(queue, split_query, [packed_q, query_ref, gate_ref, 48, 256], 12288)
metal_dispatch_groups(queue, norm_head, [query_ref, weights, 256, ~1.0 / 256, ~0.000001], 48, 32)
metal_dispatch_groups(queue, norm_head, [saved_k, weights, 256, ~1.0 / 256, ~0.000001], 6, 32)
metal_dispatch_n(queue, rotate, [query_ref, cosine, sine, 16, 1536], 1536)
metal_dispatch_n(queue, rotate, [saved_k, cosine, sine, 2, 192], 192)
metal_dispatch_groups(queue, prepare, [packed_q, keys, values, weights, weights, cosine, sine,
  query, gate, k, v, 0, 0, ~0.000001, 18], 54, 32)
metal_batch_commit(queue)
check("query rotary", query_ref, query, 12288)
check("query gate", gate_ref, gate, 12288)
check("key rotary", saved_k, k, 1536)
check("value cache", values, v, 1536)
metal_batch_begin(queue)
metal_dispatch_groups(queue, prepare, [packed_q, keys, values, weights, weights, cosine, sine,
  query, gate, k, v, 9, 0, ~0.000001, 2], 6, 32)
metal_batch_commit(queue)
i = 0
while i < 1536
  if metal_buffer_read_i32(k, 4608 + i) != metal_buffer_read_i32(saved_k, i) ||
      metal_buffer_read_i32(v, 4608 + i) != metal_buffer_read_i32(values, i)
    raise "Bad primed KV at [i]"
  i += 1

# Check candidate compression directly. Include tied tail winners, the
# end of the contiguous prefix and both special rows after the blocks.
draft_lib = library("qwen4_decode")
tail = metal_pipeline(draft_lib, "q4_draft_tail")
remap = metal_pipeline(draft_lib, "q4_draft_id")
prior = buf(74)
tail_ids = buf(4)
choice = buf(1)
mapped = buf(1)
i = 0
while i < 74
  metal_buffer_write_f32(prior, i, i == 14 || i == 17 || i == 71 ? ~1.0 : ~0.0)
  i += 1
metal_batch_begin(queue)
metal_dispatch_groups(queue, tail, [down[0], down[1], x, prior, tile, tail_ids, 8, 2], 4, 32)
metal_batch_commit(queue)
candidates = [7, 14, 71, 72, 73]
i = 0
while i < 5
  metal_buffer_write_i32(choice, 0, 7 + i)
  metal_batch_begin(queue)
  metal_dispatch_n(queue, remap, [choice, tail_ids, mapped, 8], 1)
  metal_batch_commit(queue)
  if metal_buffer_read_i32(mapped, 0) != candidates[i] then raise "Bad draft ID mapping"
  i += 1

<< "Qwen 4 fused, tiled, paired and hardware matrix checks passed"

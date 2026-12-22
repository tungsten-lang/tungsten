# Qwen 4: tune dense, BF16 and selected-expert matrix-vector products.
# Rotate real layers across the batch. Reject candidates unless every
# output float on the first layer matches the scalar kernel bit for bit.
use core/metal
use core/json
use tungsten-llama/sharded_safetensors

dir = ccall("__w_env", "QWEN4_DIR")
if dir == nil || dir == ""
  dir = ccall("__w_env", "HOME") + "/.cache/tungsten/qwen4-35b-a3b-nvfp4"

device = metal_device()
queue = metal_queue(device)
st = Tungsten:Llama:ShardedSafetensors.new(dir + "/model.safetensors.index.json")
kd = __DIR__ + "/../../bits/tungsten-llama/lib/kernels/"
original = metal_compile_source(device, read_file(kd + "qwen4.metal"))
bf = metal_compile_source(device, read_file(kd + "shared/bf16_matvec.metal"))
tuned = metal_compile_source(device, read_file(kd + "qwen4_mv.metal"))
refs = {
  "mx": metal_pipeline(original, "mx_mv"),
  "nv": metal_pipeline(original, "nv_expert"),
  "bf": metal_pipeline(bf, "bf16_matvec")
}
x = metal_buffer(device, 8192 * 4)
out = metal_buffer(device, 248320 * 4)
gold = metal_buffer(device, 248320 * 4)
ids = metal_buffer(device, 8 * 4)
i = 0
while i < 8192
  metal_buffer_write_f32(x, i, Math.sin(~0.73 * i))
  if i < 8 then metal_buffer_write_i32(ids, i, (17 + i * 71) % 256)
  i += 1

-> tensor(name)
  d = st.tensor(name)
  metal_buffer_for_mmap(device, st.mmap_for(name), d[:byte_offset], d[:byte_length])

-> args_for(spec, layer, dst, reference)
  kind = spec[0]
  key = spec[1] + ".weight"
  if layer >= 0
    key = "model.language_model.layers." + layer.to_s + "." + key
  k = spec[2]
  n = spec[3]
  w = tensor(key)
  if kind == "bf"
    args = [w, x, dst]
  elsif kind == "mx"
    args = [w, tensor(key + ".scale"), x, dst]
  else
    args = [w, tensor(key + ".scale"), tensor(key + ".global_scale"), ids, x, dst]
  if reference
    args.push(k)
    if kind == "nv"
      args.push(n)
      args.push(k == 512 ? k : 0)
  args

-> issue(arm, args)
  metal_dispatch_groups(queue, arm[0], args, arm[1], arm[2])

-> validate(arm, args, rows)
  # A skipped write must not inherit a correct result from a previous arm.
  i = 0
  while i < rows
    metal_buffer_write_i32(out, i, metal_buffer_read_i32(gold, i) ^ 1)
    i += 1
  metal_batch_begin(queue)
  issue(arm, args)
  metal_batch_commit(queue)
  i = 0
  while i < rows
    if metal_buffer_read_i32(out, i) != metal_buffer_read_i32(gold, i)
      return false
    i += 1
  true

-> measure(arm, bindings, repeats)
  metal_batch_begin(queue)
  i = 0
  while i < repeats
    issue(arm, bindings[i % bindings.size])
    i += 1
  metal_batch_commit_ms(queue, 0) * ~1000.0 / repeats

-> tune(spec)
  kind = spec[0]
  k = spec[2]
  n = spec[3]
  rows = kind == "nv" ? n * 8 : n
  repeats = (134217728 / (rows * k)).to_i
  if repeats < 3 then repeats = 3
  if repeats > 192 then repeats = 192
  bindings = []
  orig = []
  spec[4].each ->(i)
    bindings.push(args_for(spec, i, out, false))
    orig.push(args_for(spec, i, gold, true))
  baseline = [refs[kind], rows, 32, "ref", []]
  metal_batch_begin(queue)
  issue(baseline, orig[0])
  metal_batch_commit(queue)
  arms = [baseline]
  rejected = []
  [1, 2, 4].each ->(r)
    constants = kind == "nv" ? [k, r, n] : [k, r]
    pipe = metal_pipeline_with_int_constants(tuned, kind + "_rows", constants)
    [32, 64, 128, 256].each ->(threads)
      per_group = r * threads / 32
      if rows % per_group == 0
        tag = r.to_s + "x" + threads.to_s
        arm = [pipe, rows / per_group, threads, tag, []]
        if validate(arm, bindings[0], rows)
          arms.push(arm)
        else
          rejected.push(tag)
  # Pre-fault each mapped weight and interleave the candidate order.
  measure(baseline, orig, orig.size)
  pass = 0
  while pass < 7
    j = 0
    while j < arms.size
      idx = (j + pass * 5) % arms.size
      arm = arms[idx]
      arm[4].push(measure(arm, idx == 0 ? orig : bindings, repeats))
      j += 1
    pass += 1
  best = ""
  best_us = ~10000000.0
  values = {}
  arms.each ->(arm)
    us = arm[4].sort()[3]
    values[arm[3]] = us
    if us > ~0.0 && us < best_us
      best_us = us
      best = arm[3]
  if best == "" then raise "No valid GPU timings"
  << JSON.encode({"kind": kind, "width": k, "rows": n, "best": best, "us": values, "rejected": rejected})
  flush

linear = [0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14, 16, 17, 18, 20, 21, 22, 24, 25, 26, 28, 29, 30]
full = [3, 7, 11, 15, 19, 23, 27, 31, 35, 39]
shapes = [
  ["mx", "linear_attn.in_proj_qkv", 2048, 8192, linear],
  ["mx", "linear_attn.in_proj_z", 2048, 4096, linear],
  ["mx", "linear_attn.out_proj", 4096, 2048, linear],
  ["mx", "attn_hyper_connection.input_mix_weight_down", 8192, 256, linear],
  ["mx", "attn_hyper_connection.input_mix_weight_up", 256, 8192, linear],
  ["mx", "attn_hyper_connection.block_inject_weight", 8192, 4, linear],
  ["mx", "mlp.shared_expert.gate_proj", 2048, 512, linear],
  ["mx", "mlp.shared_expert.down_proj", 512, 2048, linear],
  ["mx", "ple.value_proj", 2048, 2048, [1]],
  ["mx", "lm_head", 2048, 248320, [-1]],
  ["nv", "mlp.experts.gate_up_proj", 2048, 1024, linear],
  ["nv", "mlp.experts.down_proj", 512, 2048, linear],
  ["bf", "self_attn.q_proj", 2048, 8192, full],
  ["bf", "self_attn.k_proj", 2048, 512, full],
  ["bf", "mlp.gate", 2048, 256, linear],
  ["bf", "linear_attn.in_proj_a", 2048, 32, linear],
  ["bf", "mlp.shared_expert_gate", 2048, 1, linear]
]
shapes.each ->(spec)
  tune(spec)

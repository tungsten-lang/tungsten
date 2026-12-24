# Profile and tune the two-row Qwen 4 verifier on real packed weights.
# Usage from the checkout: see bits/tungsten-llama/lib/models/qwen4/README.md.
# This is a microbenchmark. It never installs a schedule. Compare with
# end-to-end runs before changing a production kernel or dispatch.
use core/metal
use core/json
use tungsten-llama/models/qwen4/model

in Tungsten:Llama

+ VerifierTuner < Qwen4
  -> issue(arm, args)
    metal_dispatch_groups(@queue, arm[1], args, arm[2], arm[3])

  -> elapsed(arm, bindings, repeats)
    metal_batch_begin(@queue)
    i = 0
    while i < repeats
      issue(arm, bindings[i % bindings.size])
      i += 1
    us = metal_batch_commit_ms(@queue, 0) * ~1000.0 / repeats
    if !(us > ~0.0) then raise "Missing Metal timestamps"
    us

  # Flip one bit of every expected word before each comparison so a
  # missing write cannot inherit an earlier result.
  # Each output slice is [buffer, start, words]. Only the first binding is
  # used for parity. The timed batches rotate through all the bindings.
  -> matches(arm, args, outputs)
    offset = 0
    outputs.each ->(part)
      i = 0
      while i < part[2]
        metal_buffer_write_i32(part[0], part[1] + i, metal_buffer_read_i32(@gold, offset + i) ^ 1)
        i += 1
      offset += part[2]
    metal_batch_begin(@queue)
    issue(arm, args)
    metal_batch_commit(@queue)
    offset = 0
    ok = true
    outputs.each ->(part)
      i = 0
      while i < part[2] && ok
        if metal_buffer_read_i32(part[0], part[1] + i) != metal_buffer_read_i32(@gold, offset + i)
          ok = false
        i += 1
      offset += part[2]
    ok

  -> bench(label, calls, bindings, arms, outputs, repeats)
    control = arms[0]
    metal_batch_begin(@queue)
    issue(control, bindings[0])
    offset = 0
    outputs.each ->(part)
      dispatch("copy_f32_at", [part[0], @gold, part[1], offset, part[2]], part[2])
      offset += part[2]
    metal_batch_commit(@queue)
    if !matches(control, bindings[0], outputs) then raise "Unstable control [label]"
    valid = [control]
    rejected = []
    i = 1
    while i < arms.size
      arm = arms[i]
      if matches(arm, bindings[0], outputs)
        valid.push(arm)
      else
        rejected.push(arm[0])
      i += 1
    samples = {}
    valid.each ->(arm)
      samples[arm[0]] = []
      elapsed(arm, bindings, repeats)
    # Let the GPU ramp up after CPU-side parity and cache initialization.
    # A single dispatch is too short for the smaller attention cases.
    i = 0
    while i < 3
      elapsed(control, bindings, repeats)
      i += 1
    pass = 0
    while pass < 7
      j = 0
      while j < valid.size
        arm = valid[(j + pass) % valid.size]
        samples[arm[0]].push(elapsed(arm, bindings, repeats))
        j += 1
      pass += 1
    # Keep the raw samples for spotting clock changes and outliers.
    << JSON.encode({"kernel": label, "calls": calls, "control": control[0],
      "bindings": bindings.size, "repeats": repeats, "rejected": rejected, "us": samples})
    flush

  # A kernel indexed by thread_position_in_grid can keep its total grid
  # while changing the number of SIMD groups that share one threadgroup.
  -> grid(name, simds, production)
    arms = []
    [production, 32, 64, 128, 256, 512].each ->(tg)
      if (arms.size == 0 || tg != production) && simds * 32 % tg == 0
        arms.push([tg.to_s, @pipes[name], simds * 32 / tg, tg])
    arms

  -> dense(label, weights, calls, input, output, repeats, draft)
    w = weights[0]
    k = w[2]
    n = draft ? Q4_PREFIX : w[3]
    plan = draft ? w[4] : w[4][3]
    bindings = []
    weights.each ->(a)
      bindings.push([a[0], a[1], input, output])
    groups = plan[1] * n / w[3]
    current = (n * 32 / (groups * plan[2])).to_i.to_s + "x" + plan[2].to_s
    arms = [[current, plan[0], groups, plan[2]]]
    [1, 2, 4].each ->(r)
      if draft
        pipe = metal_pipeline_with_int_constants(@mv, "mx_rows", [k, r])
      else
        pipe = metal_pipeline_with_int_constants(@mv, "mx_two", [k, r, n])
      [32, 64, 128, 256].each ->(tg)
        tag = r.to_s + "x" + tg.to_s
        if tag != current && n * 32 % (tg * r) == 0
          arms.push([tag, pipe, n * 32 / (tg * r), tg])
    bench(label, calls, bindings, arms, [[output, 0, draft ? n : 2 * n]], repeats)

  -> fill_wave(buffer, n)
    i = 0
    while i < n
      metal_buffer_write_f32(buffer, i, Math.sin(~0.073 * i) * ~0.125)
      i += 1

  -> experts(overlap)
    gates = []
    downs = []
    i = 0
    while i < 16
      index = i < 8 ? i : i - overlap
      metal_buffer_write_i32(@indices, i, (17 + 71 * index) % 256)
      metal_buffer_write_f32(@scores, i, ~0.125)
      i += 1
    @layers.each ->(l)
      gu = l[:gate_up]
      down = l[:down]
      sg = l[:sg]
      su = l[:su]
      sd = l[:sd]
      gates.push([gu[0], gu[1], gu[2], @indices, @x, @mid, sg[0], sg[1], su[0], su[1], @hidden, 1])
      downs.push([down[0], down[1], down[2], @indices, @mid, sd[0], sd[1], @hidden, @scores, @sg, @y])
    bench("gate_up_[overlap]", 40, gates, grid("q4_gate_up", 9216, 32),
      [[@mid, 0, 8192], [@hidden, 0, 1024]], 40)
    # This reduction requires precisely nine SIMD groups.
    bench("down_pair_[overlap]", 40, downs, [["288", @pipes["q4_down_pair"], 2048, 288]],
      [[@y, 0, 4096]], 40)

  -> recurrent_probe
    # Clear the first row's decay so the register state is reproducible
    # even when verification replaces the live slot with the first prefix.
    reset()
    fill_wave(@q, 4096)
    fill_wave(@k, 4096)
    fill_wave(@v, 8192)
    i = 0
    while i < 64
      metal_buffer_write_f32(@g, i, i < 32 ? ~0.0 : ~0.91)
      metal_buffer_write_f32(@beta, i, ~0.5)
      i += 1
    args = []
    @layers.each ->(l)
      ss = l[:ss]
      if ss != nil
        args.push([@q, @k, @v, @g, @beta, ss[0], @delta, ss[1], 2,
          @replay ? 2 : 1, @replay ? l[:update] : ss[2], ss[3]])
    ss = @layers[0][:ss]
    prefix = @replay ? [@layers[0][:update], 0, 6176] : [ss[0], 0, 524288]
    bench(@replay ? "delta_compact" : "delta", 30, args, grid("q4_delta", 4096, 128),
      [[@delta, 0, 8192], prefix, [ss[1], 0, 524288]], 60)

  -> run
    if !@short_head || @depth != 1 || !@fused || @matrix != "tile" ||
        !@pair_sum || @controller != nil
      raise "Set QWEN4_MTP=1 and QWEN4_DRAFT_HEAD=short with fused tile and pair sum"
    @gold = buf(2 * 524288 + 8192)
    @mv = metal_compile_source(@device, read_file(__DIR__ + "/../../bits/tungsten-llama/lib/kernels/qwen4_mv.metal"))
    fill_wave(@x, 4096)
    fill_wave(@values, 8192)
    fill_wave(@normalized, 16384)
    fill_wave(@sg, 2)
    qkv = []
    z = []
    out = []
    q = []
    up = []
    down = []
    @layers.each ->(l)
      if l[:ss] != nil
        qkv.push(l[:qkv])
        z.push(l[:z])
      else
        q.push([l[:q], @x, @qkv, 8192, 2])
      out.push(l[:out])
      [l[:attn], l[:mlp]].each ->(hc)
        d = hc[:down]
        inj = hc[:inj]
        u = hc[:up]
        down.push([d[0], d[1], inj[0], inj[1], @normalized, @low, @inj])
        up.push([u[0], u[1], @low, @normalized, @x])
    dense("qkv", qkv, 30, @x, @qkv, 30, false)
    dense("z", z, 30, @x, @z, 30, false)
    dense("out", out, 40, @values, @y, 40, false)
    dense("target_head", [@head], 1, @x, @logits, 3, false)
    dense("draft_prefix", [@head], 1, @x, @draft_logits, 6, true)
    count = @tail_blocks + Q4_SPECIAL
    tail = [@head[0], @head[1], @x, @logits, @draft_logits, @tail_ids, Q4_PREFIX, @tail_blocks]
    bench("draft_tail", 1, [tail], grid("q4_draft_tail", count, 32),
      [[@draft_logits, Q4_PREFIX, count], [@tail_ids, 0, count]], 32)
    bench("query_bf16", 10, q, grid("q4_bf_two", 8192, 32), [[@qkv, 0, 16384]], 20)
    bench("hc_down", 80, down, [["32", @pipes["q4_hc_down_two"], 260, 32]],
      [[@low, 0, 512], [@inj, 0, 8]], 80)
    bench("hc_up", 80, up, grid("q4_hc_up_two", 2048, 64), [[@x, 0, 4096]], 80)
    fill_wave(@x, 4096)
    [0, 2, 3, 4, 8].each ->(same)
      experts(same)
    recurrent_probe()
    # Compare increasing context lengths using the same cache and query.
    fill_wave(@q, 8192)
    kc = @layers[3][:kc]
    vc = @layers[3][:vc]
    fill_wave(kc, Q4_CONTEXT * 512)
    fill_wave(vc, Q4_CONTEXT * 512)
    [128, 512, 2048].each ->(n)
      bench("attention_[n]", 10, [[@q, kc, vc, @values, n - 1]],
        [["256", @pipes["q4_attention"], 32, 256]], [[@values, 0, 8192]], n < 256 ? 128 : 32)

dir = ccall("__w_env", "QWEN4_DIR")
if dir == nil || dir == ""
  dir = ccall("__w_env", "HOME") + "/.cache/tungsten/qwen4-35b-a3b-nvfp4"
Tungsten:Llama:VerifierTuner.new(dir).run()

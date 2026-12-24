# Native text decode for Ollama's Qwen4-35B-A3B NVFP4 checkpoint.
# The short-context attention kernel covers the entire QSA selection
# budget. Reject longer requests before touching the recurrent state.
use core/metal
use core/blas
use core/json
use tungsten-llama/sharded_safetensors
use tungsten-llama/tokenizer

in Tungsten:Llama

Q4_CONTEXT = 2048
Q4_VOCAB = 248320
# Every ID after the last middle block is always included by the draft.
Q4_PREFIX = 32768
Q4_SPECIAL = 512
Q4_GROUP_ROWS = 8
Q4_EPS = ~0.000001

# Keep costs across requests and update each acceptance probability
# only when the preceding draft tokens were actually accepted.
+ Qwen4Depth
  -> new(maximum)
    @maximum = maximum
    @cost = [~0.0, ~0.0, ~0.0, ~0.0]
    @hits = [~1.0, ~0.8, ~0.7, ~0.6]
    @samples = [0, 0, 0, 0]
    @window = [[], [], [], []]
    @round = 0
    @probe = 0

  -> choose(available)
    cap = available < @maximum ? available : @maximum
    if cap == 0 then return 0
    # The first use of a shape can include page faults and compilation.
    # Seed five timings so two slow starts cannot dominate the median.
    if @samples[1] < 5 then return 1
    if @samples[0] < 5 then return 0
    if cap >= 2 && @samples[2] < 5 then return 2
    if cap >= 3 && @samples[3] < 5 then return 3
    if @round % 32 == 0
      @probe = (@probe + 1) % (cap + 1)
      return @probe
    best = 0
    fastest = ~1.0 / @cost[0]
    expected = ~1.0
    probability = ~1.0
    i = 1
    while i <= cap
      probability *= @hits[i]
      expected += probability
      speed = expected / @cost[i]
      if speed > fastest
        best = i
        fastest = speed
      i += 1
    # Plain decoding supplies no acceptance observations. Try a
    # single draft regularly so a more predictable suffix can benefit.
    if best == 0 && @round % 8 == 0 then return 1
    best

  -> observe(depth, accepted, elapsed)
    if elapsed < 1 then return
    recent = @window[depth]
    if recent.size < 5
      recent.push(elapsed)
    else
      recent[@samples[depth] % 5] = elapsed
    if recent.size == 5 then @cost[depth] = recent.sort()[2] * ~1.0
    @samples[depth] += 1
    @round += 1
    i = 1
    while i <= depth && i <= accepted + 1
      outcome = i <= accepted ? ~1.0 : ~0.0
      @hits[i] += ~0.08 * (outcome - @hits[i])
      i += 1

+ Qwen4
  ro :cached_tokens
  ro :accepted
  ro :proposed
  ro :depth_counts

  -> new(dir)
    index = dir + "/model.safetensors.index.json"
    packed = dir + "/tokenizer.json.bin"
    if !File.exist?(index) || !File.exist?(packed)
      raise "Qwen 4 needs a prepared model in [dir]. Run bits/tungsten-llama/scripts/prepare_qwen4.sh"
    cfg = JSON.parse(read_file(dir + "/config.json"))["text_config"]
    if cfg == nil || cfg["model_type"] != "qwen4_moe_text" ||
        cfg["hidden_size"] != 2048 || cfg["num_hidden_layers"] != 40 ||
        cfg["num_experts"] != 256 || cfg["num_experts_per_tok"] != 8 ||
        cfg["full_attention_interval"] != 4 || cfg["vocab_size"] != Q4_VOCAB
      raise "Expected the Qwen4-35B-A3B text architecture"
    @tok = Tungsten:Llama:Tokenizer.from_packed_tokenizer(packed)
    if @tok.token_id["<|im_start|>"] != 248045 || @tok.token_id["<|im_end|>"] != 248046 ||
        @tok.token_id["<think>"] != 248068 || @tok.token_id["</think>"] != 248069
      raise "Unexpected Qwen 4 chat token IDs"
    @st = Tungsten:Llama:ShardedSafetensors.new(index)
    @device = metal_device()
    @queue = metal_queue(@device)
    @pipes = {}
    @optimized = ccall("__w_env", "QWEN4_SCALAR") != "1"
    decode = ccall("__w_env", "QWEN4_DECODE")
    if decode != nil && decode != "" && decode != "split" && decode != "fused"
      raise "QWEN4_DECODE must be split or fused"
    @fused = @optimized && decode != "split"
    @capacity = @optimized ? 64 : 1
    override = ccall("__w_env", "QWEN4_PREFILL")
    if @optimized && override != nil && override != ""
      @capacity = override.to_i
      if @capacity < 1 || @capacity > 128 then raise "QWEN4_PREFILL must be between 1 and 128"
    @matrix = ccall("__w_env", "QWEN4_GEMM")
    if @matrix == nil || @matrix == "" then @matrix = "tile"
    if @matrix != "tile" && @matrix != "rows" && @matrix != "mma"
      raise "QWEN4_GEMM must be tile, rows or mma"
    mode = ccall("__w_env", "QWEN4_MTP")
    if mode == nil || mode == "" then mode = "0"
    if mode != "0" && mode != "1" && mode != "2" && mode != "3" && mode != "auto"
      raise "QWEN4_MTP must be 0, 1, 2, 3 or auto"
    @mtp = mode != "0"
    @depth = mode == "auto" ? 3 : mode.to_i
    if mode == "auto" && @depth >= @capacity then @depth = @capacity - 1
    if mode != "auto" && @depth >= @capacity then raise "QWEN4_PREFILL must exceed the requested draft depth"
    @controller = mode == "auto" ? Qwen4Depth.new(@depth) : nil
    @depth_counts = [0, 0, 0, 0]
    @draft_fence = nil
    @prepare_next = false
    @replay = @mtp && ccall("__w_env", "QWEN4_REPLAY") != "0"
    @repair_fence = nil
    @ahead = @fused && mode == "1" && ccall("__w_env", "QWEN4_AHEAD") != "0"
    head = ccall("__w_env", "QWEN4_DRAFT_HEAD")
    if head != nil && head != "" && head != "full" && head != "short"
      raise "QWEN4_DRAFT_HEAD must be full or short"
    @short_head = head == "short"
    @pair_sum = ccall("__w_env", "QWEN4_PAIR_SUM") != "0"
    if @mtp && (@capacity < 2 || @matrix == "mma")
      raise "QWEN4_MTP requires batched prefill and bit-exact kernels"
    @verify = 0
    @proposed = 0
    @accepted = 0
    @prefixes = []
    @clock = 0
    @cached_tokens = 0
    @cache_enabled = @capacity > 1 && ccall("__w_env", "QWEN4_CACHE") != "0"
    kernels()
    plans()
    scratch()
    base = "model.language_model."
    @embed = view(base + "embed_tokens.weight", "BF16", Q4_VOCAB * 2048 * 2)
    @head = mx("lm_head", 2048, Q4_VOCAB)
    metal_batch_begin(@queue)
    @mixer = hyper(base + "hyper_connection_mixer.", false)
    @ple = load_ple(base + "layers.1.ple.")
    @layers = []
    i = 0
    while i < 40
      @layers.push(layer(base + "layers." + i.to_s + ".", i % 4 == 3))
      i += 1
    if @mtp then load_draft()
    metal_batch_commit(@queue)

  -> library(file, functions)
    src = read_file(__DIR__ + "/../../kernels/" + file + ".metal")
    lib = metal_compile_source(@device, src)
    functions.each ->(name)
      @pipes[name] = metal_pipeline(lib, name)

  -> kernels
    if @optimized
      library("qwen4_decode", ["q4_gate_up", "q4_down", "q4_hc_up", "q4_hc_up_two", "q4_controls", "q4_append_id",
        "q4_select_ahead", "q4_draft_tail", "q4_draft_id", "q4_down_pair"])
      library("qwen4_fused", ["q4_hc_down", "q4_hc_down_two", "q4_bf_pair", "q4_bf_pair_two",
        "q4_attention", "q4_route", "q4_prepare_attention", "q4_inject_norm"])
    if @mtp
      library("qwen3_6/decode_multi", ["bf16_embedding_lookup_multi"])
      library("qwen4_fn/mtp_ops", ["mtp_fuse_add"])
      library("shared/rms_norm_batch", ["rms_norm_batch"])
    if @capacity > 1
      library("qwen4_mm", ["q4_draft_bf", "q4_bf_two", "q4_mx_short", "q4_bf_short",
        "q4_mx_mm", "q4_bf_mm", "q4_mx_mma", "q4_bf_mma"])
      library("qwen4_prefill", ["q4_embed", "q4_mx_prompt", "q4_bf_prompt", "q4_norm", "q4_mix", "q4_inject",
        "q4_ple_gate", "q4_ple_conv", "q4_gdn_conv", "q4_gates", "q4_delta", "q4_replay_delta", "q4_order", "q4_rope", "q4_combine"])
    library("qwen4", ["mx_mv", "nv_expert", "nv_swiglu", "nv_ngram", "expand_bf16"])
    ["bf16_embedding_lookup", "bf16_matvec", "copy_f32_at", "per_head_norm", "kv_write", "silu_mul"].each ->(name)
      library("shared/" + name, [name])
    library("shared/argmax_two_stage", ["argmax_stage1", "argmax_stage2"])
    ["split_q_gate", "partial_rope_neox", "gated_delta_step", "sdpa_decode_hd256", "attn_output_gate", "router_softmax_topk8"].each ->(name)
      library("qwen3_6/" + name, [name])
    ["grouped_rms_norm", "rms_norm_gated_sig", "fill_zero"].each ->(name)
      library("qwen4_fn/" + name, [name])
    library("qwen4_fn/hc_ops", ["silu_div", "hc_mix_reduce", "hc_combine"])
    library("qwen4_fn/gdn_fused", ["gdn_conv_split", "gdn_g_beta", "moe_output"])
    library("qwen4_fn/ple_ops", ["ple_gate", "ple_conv_dilated_step"])

  # Rows per SIMD group and threads per threadgroup, measured on M3 Max.
  # The dimensions below are (input width, output rows), including the
  # language head and the two projections for the eight routed experts.
  -> plans
    @plans = {}
    if !@optimized then return
    lib = metal_compile_source(@device, read_file(__DIR__ + "/../../kernels/qwen4_mv.metal"))
    if @mtp
      @pipes["draft_gate"] = metal_pipeline_with_int_constants(lib, "draft_moe", [2048, 1, 1024])
      @pipes["draft_down"] = metal_pipeline_with_int_constants(lib, "draft_moe", [512, 1, 2048])
    choices = [
      # Optional last two fields specialize the paired grid independently.
      ["mx", 2048, 8192, 4, 32, 2, 64], ["mx", 2048, 4096, 2, 128, 2, 32],
      ["mx", 4096, 2048, 2, 64], ["mx", 8192, 256, 2, 32],
      ["mx", 256, 8192, 4, 64], ["mx", 8192, 4, 2, 32],
      ["mx", 2048, 512, 2, 64], ["mx", 512, 2048, 4, 64],
      ["mx", 2048, 2048, 2, 64], ["mx", 2048, 248320, 4, 64],
      ["nv", 2048, 1024, 2, 64], ["nv", 512, 2048, 4, 128]
    ]
    choices.each ->(c)
      k = c[1]
      n = c[2]
      r = c[3]
      tg = c[4]
      factors = c[0] == "nv" ? [k, r, n] : [k, r]
      work = c[0] == "nv" ? 8 * n : n
      pipe = metal_pipeline_with_int_constants(lib, c[0] + "_rows", factors)
      plan = [pipe, work * 32 / (tg * r), tg]
      if c[0] == "mx" && @capacity >= 2
        rows = c.size > 5 ? c[5] : r
        threads = c.size > 5 ? c[6] : tg
        paired = metal_pipeline_with_int_constants(lib, "mx_two", [k, rows, n])
        plan.push([paired, n * 32 / (threads * rows), threads])
      if c[0] == "nv" && @capacity >= Q4_GROUP_ROWS
        plan.push(metal_pipeline_with_int_constants(lib, "nv_ordered", factors))
      @plans[c[0] + k.to_s + "/" + n.to_s] = plan

  -> dispatch(name, args, n)
    metal_dispatch_n(@queue, @pipes[name], args, n)

  -> groups(name, args, n, threads)
    metal_dispatch_groups(@queue, @pipes[name], args, n, threads)

  -> buf(n)
    metal_buffer(@device, 4 * n)

  -> pair(n)
    [buf(n), buf(n)]

  # Slot 0 or 1 holds the ordinary state, the other holds the final
  # row. Intermediate states need storage only for wider verification.
  -> recurrent_slots(n)
    slots = pair(n)
    slots.push(@depth >= 2 ? buf(n) : @unused)
    slots.push(@depth >= 3 ? buf(n) : @unused)
    slots

  -> view(name, dtype, bytes)
    d = @st.tensor(name)
    if d[:dtype] != dtype || d[:byte_length] != bytes
      raise "Unexpected Qwen 4 tensor layout for [name]"
    metal_buffer_for_mmap(@device, @st.mmap_for(name), d[:byte_offset], bytes)

  # Zero-centered norms need +1. GatedDeltaNet's output norm is plain.
  -> vector(name, n, bias)
    dst = buf(n)
    dispatch("expand_bf16", [view(name, "BF16", n * 2), dst, bias, n], n)
    dst

  -> norm(name, n)
    vector(name + ".weight", n, ~1.0)

  -> bf(name, width, rows)
    view(name + ".weight", "BF16", width * rows * 2)

  -> mx(name, width, rows)
    key = name + ".weight"
    n = width * rows
    [view(key, "U32", n), view(key + ".scale", "U8", n / 32), width, rows, @plans["mx" + width.to_s + "/" + rows.to_s]]

  -> experts(name, width, rows, stride)
    key = name + ".weight"
    n = 256 * width * rows
    [view(key, "U32", n / 2), view(key + ".scale", "U8", n / 16),
     view(key + ".global_scale", "F32", 256 * 4), width, rows, stride, @plans["nv" + width.to_s + "/" + rows.to_s]]

  -> hyper(p, inject)
    hc = {
      norm: norm(p + "hc_norm", 8192),
      down: mx(p + "input_mix_weight_down", 8192, 256),
      up: mx(p + "input_mix_weight_up", 256, 8192)
    }
    if inject
      hc[:inj] = mx(p + "block_inject_weight", 8192, 4)
    hc

  -> layer(p, full)
    mlp = p + "mlp."
    sh = mlp + "shared_expert."
    l = {
      attn: hyper(p + "attn_hyper_connection.", true),
      mlp: hyper(p + "mlp_hyper_connection.", true),
      router: bf(mlp + "gate", 2048, 256),
      gate_up: experts(mlp + "experts.gate_up_proj", 2048, 1024, 0),
      down: experts(mlp + "experts.down_proj", 512, 2048, 512),
      sg: mx(sh + "gate_proj", 2048, 512),
      su: mx(sh + "up_proj", 2048, 512),
      sd: mx(sh + "down_proj", 512, 2048),
      seg: bf(mlp + "shared_expert_gate", 2048, 1)
    }
    if full
      a = p + "self_attn."
      l[:q] = bf(a + "q_proj", 2048, 8192)
      l[:k] = bf(a + "k_proj", 2048, 512)
      l[:v] = bf(a + "v_proj", 2048, 512)
      l[:qn] = norm(a + "q_norm", 256)
      l[:kn] = norm(a + "k_norm", 256)
      l[:kc] = buf(Q4_CONTEXT * 512)
      l[:vc] = buf(Q4_CONTEXT * 512)
      l[:out] = mx(a + "o_proj", 4096, 2048)
    else
      a = p + "linear_attn."
      l[:qkv] = mx(a + "in_proj_qkv", 2048, 8192)
      l[:z] = mx(a + "in_proj_z", 2048, 4096)
      l[:a] = bf(a + "in_proj_a", 2048, 32)
      l[:b] = bf(a + "in_proj_b", 2048, 32)
      l[:conv] = vector(a + "conv1d.weight", 8192 * 4, ~0.0)
      l[:alog] = vector(a + "A_log", 32, ~0.0)
      l[:dt] = vector(a + "dt_bias", 32, ~0.0)
      l[:norm] = vector(a + "norm.weight", 128, ~0.0)
      l[:cs] = recurrent_slots(3 * 8192)
      l[:ss] = recurrent_slots(32 * 128 * 128)
      # One key vector, the per-channel deltas and the per-head decays.
      if @replay then l[:update] = buf(2048 + 4096 + 32)
      l[:out] = mx(a + "out_proj", 4096, 2048)
    l

  -> read_ids(name, n)
    d = @st.tensor(name)
    if d[:dtype] != "I64" || d[:byte_length] != n * 8
      raise "Unexpected n-gram metadata for [name]"
    m = @st.mmap_for(name)
    values = []
    i = 0
    while i < n
      v = 0
      j = 7
      while j >= 0
        v = (v << 8) | m.byte_at(d[:byte_offset] + 8 * i + j)
        j -= 1
      values.push(v)
      i += 1
    values

  -> load_ple(p)
    emb = p + "ple_embedding."
    @multipliers = read_ids(emb + "layer_multipliers", 3)
    @sizes = read_ids(emb + "ngram_heads_vocab_sizes", 16)
    @offsets = read_ids(emb + "ngram_heads_offsets", 16)
    @tables = []
    i = 0
    while i < 128
      w = emb + "ngram_embedding.shard_" + i.to_s + ".weight"
      rows = @st.tensor(w)[:shape][0]
      if i == 0 then @shard_rows = rows
      if rows != @shard_rows || rows <= 0 || @st.tensor(w)[:byte_length] != rows * 64 ||
          @st.tensor(w + ".scale")[:byte_length] != rows * 8 ||
          @st.tensor(w + ".global_scale")[:byte_length] != 4
        raise "Unexpected n-gram shard layout for [w]"
      # Keep the mmaps alive via @st. Transfer opaque words so the
      # bit patterns of both scales and packed nibbles survive intact.
      packed = @st.mmap_for(w).view_at(@st.byte_offset(w), 32, rows * 16)
      scales = @st.mmap_for(w + ".scale").view_at(@st.byte_offset(w + ".scale"), 32, rows * 2)
      global = @st.mmap_for(w + ".global_scale").view_at(@st.byte_offset(w + ".global_scale"), 32, 1)
      @tables.push([packed, scales, global[0]])
      i += 1
    i = 0
    while i < 16
      if @sizes[i] <= 0 || @offsets[i] < 0 || @offsets[i] + @sizes[i] > 128 * @shard_rows
        raise "Invalid Qwen 4 n-gram head range"
      i += 1
    {
      key: mx(p + "key_proj", 2048, 8192),
      value: mx(p + "value_proj", 2048, 2048),
      kn: norm(p + "norm_key", 8192),
      qn: norm(p + "norm_query", 8192),
      cn: norm(p + "norm_conv", 8192),
      conv: vector(p + "conv1d.weight", 8192 * 4, ~0.0),
      cs: pair(9 * 8192)
    }

  # One set of temporaries shared by all layers. Keep the recurrent state
  # per layer. Switch state buffers once per forward pass, regardless of
  # how many consecutive prompt tokens the pass consumes.
  -> scratch
    @tokens = buf(@capacity)
    @last = buf(8192)
    @h = buf(@capacity * 8192)
    @x = buf(@capacity * 2048)
    @y = buf(@capacity * 2048)
    @normalized = buf(@capacity * 8192)
    @low = buf(@capacity * 256)
    @mix = buf(@capacity * 8192)
    @inj = buf(@capacity * 4)
    @packed_rows = buf(@capacity * 16 * 19)
    @staging = metal_buffer_view(@packed_rows, 32, @capacity * 16 * 19)
    @ngram = buf(@capacity * 2048)
    @ple_k = buf(@capacity * 8192)
    @ple_v = buf(@capacity * 2048)
    @gated = buf(@capacity * 8192)
    @qkv = buf(@capacity * 8192)
    @q = buf(@capacity * 4096)
    @k = buf(@capacity * 2048)
    @v = buf(@capacity * 4096)
    @z = buf(@capacity * 4096)
    @a = buf(@capacity * 32)
    @b = buf(@capacity * 32)
    @g = buf(@capacity * 32)
    @beta = buf(@capacity * 32)
    @delta = buf(@capacity * 4096)
    @values = buf(@capacity * 4096)
    if @fused then rotary_tables()
    @cos = buf(@capacity * 32)
    @sin = buf(@capacity * 32)
    @qs = buf(128)
    @ks = buf(128)
    i = 0
    while i < 128
      metal_buffer_write_f32(@qs, i, ~1.0 / 128)
      metal_buffer_write_f32(@ks, i, ~1.0 / Math.sqrt(~128.0))
      i += 1
    @router = buf(@capacity * 256)
    @order = buf(@capacity * 8)
    @indices = buf(@capacity * 8)
    @scores = buf(@capacity * 8)
    @gu = buf(@capacity * 8 * 1024)
    @mid = buf(@capacity * 8 * 512)
    @routed = buf(@capacity * 8 * 2048)
    @gate = buf(@capacity * 512)
    @up = buf(@capacity * 512)
    @hidden = buf(@capacity * 512)
    @shared = buf(@capacity * 2048)
    @sg = buf(@capacity)
    batch = @depth + 1
    @unused = buf(1)
    @ple_tail = []
    i = 0
    while i < 3
      @ple_tail.push(i < @depth ? buf(9 * 8192) : @unused)
      i += 1
    @logits = buf(batch * Q4_VOCAB)
    @best_values = buf(batch * 243)
    @best_ids = buf(batch * 243)
    @id = buf(batch)

  -> reset
    @slot = 0
    @prev = 248044
    @prev2 = 248044
    # The first pass reads only slot 0 and fully overwrites slot 1.
    # Each attention query reads only the populated cache prefix.
    metal_batch_begin(@queue)
    dispatch("fill_zero", [@ple[:cs][0], 9 * 8192], 9 * 8192)
    i = 0
    while i < 40
      l = @layers[i]
      if l[:ss] != nil
        dispatch("fill_zero", [l[:ss][0], 32 * 128 * 128], 32 * 128 * 128)
        dispatch("fill_zero", [l[:cs][0], 3 * 8192], 3 * 8192)
      i += 1
    metal_batch_commit(@queue)

  -> project(w, x, y)
    # The draft layer stores BF16 weights without a scale tensor.
    if w[1] == nil
      draft_bf(w[0], x, y, w[2], w[3], @rows)
      return
    plan = w[4]
    if @rows == 2 && @matrix == "tile" && plan != nil
      paired = plan[3]
      metal_dispatch_groups(@queue, paired[0], [w[0], w[1], x, y], paired[1], paired[2])
      return
    if @rows > 1
      args = [w[0], w[1], x, y, w[2], w[3], @rows]
      if @matrix == "rows"
        groups("q4_mx_prompt", args, w[3] * @tiles / 2, 64)
      elsif @rows <= 4 && @matrix == "tile"
        threads = w[3] == 4 ? 32 : 64
        groups("q4_mx_short", args, w[3] * 8 / threads, threads)
      elsif @matrix == "mma" && w[3] >= 32
        groups("q4_mx_mma", args, w[3] * @blocks / 32, 128)
      else
        # The four-row injection matrix needs just one SIMD group per tile.
        threads = w[3] == 4 ? 32 : 64
        groups("q4_mx_mm", args, w[3] * @panels * 8 / threads, threads)
      return
    if plan == nil
      groups("mx_mv", [w[0], w[1], x, y, w[2]], w[3], 32)
    else
      metal_dispatch_groups(@queue, plan[0], [w[0], w[1], x, y], plan[1], plan[2])

  -> grouped(x, w, y)
    if @rows > 1
      groups("q4_norm", [x, w, y, Q4_EPS], 4 * @rows, 256)
    else
      groups("grouped_rms_norm", [x, w, y, 2048, Q4_EPS], 4, 256)

  -> collapse(hc, streams)
    grouped(streams, hc[:norm], @normalized)
    mix_streams(hc)

  -> collapse_after_inject(hc)
    if @fused
      groups("q4_inject_norm", [@h, @y, @inj, hc[:norm], @normalized, Q4_EPS], 4 * @rows, 256)
      mix_streams(hc)
    else
      inject()
      collapse(hc, @h)

  -> mix_streams(hc)
    if @optimized && hc[:down][1] != nil && hc[:inj] != nil &&
        (@rows == 1 || @matrix == "rows" || (@rows == 2 && @fused))
      down = hc[:down]
      inj = hc[:inj]
      # Both shapes do two dot products per group across the 256 + 4 channels.
      kernel = @rows == 2 ? "q4_hc_down_two" : "q4_hc_down"
      groups(kernel, [down[0], down[1], inj[0], inj[1], @normalized, @low, @inj], 130 * @rows, 32)
    else
      project(hc[:down], @normalized, @low)
      if hc[:inj] != nil then project(hc[:inj], @normalized, @inj)
      dispatch("silu_div", [@low, @low, ~4.0, 256 * @rows], 256 * @rows)
    if @rows <= 2 && @fused && hc[:up][1] != nil
      up = hc[:up]
      kernel = @rows == 2 ? "q4_hc_up_two" : "q4_hc_up"
      groups(kernel, [up[0], up[1], @low, @normalized, @x], 1024, 64)
      return
    project(hc[:up], @low, @mix)
    if @rows > 1
      dispatch("q4_mix", [@mix, @normalized, @x], 2048 * @rows)
    else
      dispatch("hc_mix_reduce", [@mix, @normalized, @x, 4, 2048], 2048)

  -> inject
    if @rows > 1
      dispatch("q4_inject", [@h, @y, @inj], 8192 * @rows)
    else
      dispatch("hc_combine", [@h, @y, @inj, 4, 2048], 8192)

  # Gather 16 NVFP4 rows (one per hash head) from the 128 mmaps.
  # Keep products and XOR in i64. A float loses the low hash bits.
  -> gather(token, row_index)
    bigram = ((token ## i64) * (@multipliers[0] ## i64)) ^ ((@prev ## i64) * (@multipliers[1] ## i64))
    trigram = bigram ^ ((@prev2 ## i64) * (@multipliers[2] ## i64))
    i = 0
    while i < 16
      hash = i < 8 ? bigram : trigram
      row = (hash % (@sizes[i] ## i64)) + (@offsets[i] ## i64)
      shard = (row / (@shard_rows ## i64)).to_i
      offset = (row % (@shard_rows ## i64)).to_i
      t = @tables[shard]
      target = (row_index * 16 + i) * 19
      packed = t[0]
      j = 0
      while j < 16
        @staging[target + j] = packed[offset * 16 + j]
        j += 1
      @staging[target + 16] = t[1][offset * 2]
      @staging[target + 17] = t[1][offset * 2 + 1]
      @staging[target + 18] = t[2]
      i += 1
    @prev2 = token == 248044 ? 248044 : @prev
    @prev = token

  -> engram(p)
    dispatch("nv_ngram", [@packed_rows, @ngram], 2048 * @rows)
    project(@ple[:key], @ngram, @ple_k)
    project(@ple[:value], @ngram, @ple_v)
    grouped(@h, @ple[:qn], @normalized)
    grouped(@ple_k, @ple[:kn], @mix)
    if @rows > 1
      groups("q4_ple_gate", [@mix, @normalized, @ple_v, @gated], 4 * @rows, 256)
    else
      groups("ple_gate", [@mix, @normalized, @ple_v, @gated, 2048], 4, 256)
    grouped(@gated, @ple[:cn], @normalized)
    cs = @ple[:cs]
    if @rows > 1
      dispatch("q4_ple_conv", [@ple[:conv], cs[p], @normalized, @gated, @h, cs[1 - p], @rows, @ple_tail[0], @verify, @ple_tail[1], @ple_tail[2]], 8192 * @rows)
    else
      dispatch("ple_conv_dilated_step", [@ple[:conv], cs[p], @normalized, @gated, @h, cs[1 - p], 8192], 8192)

  -> prompt_bf(w, y, rows)
    args = [w, @x, y, rows, @rows]
    if rows == 1 || @matrix == "rows"
      groups("q4_bf_prompt", args, rows * @tiles, 32)
    elsif @rows == 2 && @matrix == "tile"
      groups("q4_bf_two", args, rows, 32)
    elsif @rows <= 4 && @matrix == "tile"
      groups("q4_bf_short", args, rows / 4, 32)
    elsif @matrix == "mma"
      groups("q4_bf_mma", args, rows * @blocks / 32, 128)
    else
      groups("q4_bf_mm", args, rows * @panels / 8, 64)

  # Independent BF16 matrices with a common 2048-wide input.
  -> bf_pair(a, b, ya, yb, rows_a, rows_b)
    if @rows == 2 && @fused
      groups("q4_bf_pair_two", [a, b, @x, ya, yb, rows_a, rows_b], rows_a + rows_b, 32)
    elsif @rows > 1
      prompt_bf(a, ya, rows_a)
      prompt_bf(b, yb, rows_b)
    elsif @optimized
      groups("q4_bf_pair", [a, b, @x, ya, yb, rows_a], rows_a + rows_b, 32)
    else
      groups("bf16_matvec", [a, @x, ya, 2048], rows_a, 32)
      groups("bf16_matvec", [b, @x, yb, 2048], rows_b, 32)

  -> recurrent(l, p)
    project(l[:qkv], @x, @qkv)
    project(l[:z], @x, @z)
    bf_pair(l[:a], l[:b], @a, @b, 32, 32)
    cs = l[:cs]
    ss = l[:ss]
    if @rows > 1
      dispatch("q4_gdn_conv", [l[:conv], cs[p], @qkv, @q, @k, @v, cs[1 - p], @rows, @verify, cs[2], cs[3]], 8192)
    else
      dispatch("gdn_conv_split", [l[:conv], cs[p], @qkv, @q, @k, @v, cs[1 - p], 8192, 2048, 2048], 8192)
    if @fused
      groups("q4_controls", [@q, @k, @a, @b, l[:alog], l[:dt], @g, @beta, Q4_EPS / 128, @qs, @ks, ~1.0 / 128], 33 * @rows, 32)
    else
      groups("per_head_norm", [@q, @qs, 128, ~1.0 / 128, Q4_EPS / 128], 16 * @rows, 32)
      groups("per_head_norm", [@k, @ks, 128, ~1.0 / 128, Q4_EPS / 128], 16 * @rows, 32)
    if @rows > 1
      if !@fused then dispatch("q4_gates", [@a, @b, l[:alog], l[:dt], @g, @beta, @rows * 32], @rows * 32)
      compact = @replay && @verify == 1 && @rows == 2
      groups("q4_delta", [@q, @k, @v, @g, @beta, ss[p], @delta, ss[1 - p],
        @rows, compact ? 2 : @verify, compact ? l[:update] : ss[2], ss[3]], 1024, 128)
    else
      if !@fused then dispatch("gdn_g_beta", [@a, @b, l[:alog], l[:dt], @g, @beta, 32], 32)
      metal_dispatch_3d(@queue, @pipes["gated_delta_step"], [@q, @k, @v, @g, @beta, ss[p], @delta, ss[1 - p], 16, 32, 128, 128], 1, 32, 32, 32, 4, 1)
    groups("rms_norm_gated_sig", [@delta, @z, l[:norm], @values, 128, Q4_EPS], 32 * @rows, 32)
    project(l[:out], @values, @y)

  -> prepare_attention(l, pos, rotary, heads)
    groups("q4_prepare_attention", [@qkv, @k, @v, l[:qn], l[:kn], @rotary_cos, @rotary_sin,
      @q, @z, l[:kc], l[:vc], pos, rotary, Q4_EPS, heads], heads * @rows, 32)

  -> attention(l, pos, rotary)
    if @rows > 1
      prompt_bf(l[:q], @qkv, 8192)
    else
      groups("bf16_matvec", [l[:q], @x, @qkv, 2048], 8192, 32)
    bf_pair(l[:k], l[:v], @k, @v, 512, 512)
    if @fused
      prepare_attention(l, pos, rotary, 18)
    else
      dispatch("split_q_gate", [@qkv, @q, @z, 16 * @rows, 256], 4096 * @rows)
      groups("per_head_norm", [@q, l[:qn], 256, ~1.0 / 256, Q4_EPS], 16 * @rows, 32)
      groups("per_head_norm", [@k, l[:kn], 256, ~1.0 / 256, Q4_EPS], 2 * @rows, 32)
      if @rows > 1
        dispatch("q4_rope", [@q, @cos, @sin, 16, @rows * 512], @rows * 512)
        dispatch("q4_rope", [@k, @cos, @sin, 2, @rows * 64], @rows * 64)
        dispatch("copy_f32_at", [@k, l[:kc], 0, pos * 512, @rows * 512], @rows * 512)
        dispatch("copy_f32_at", [@v, l[:vc], 0, pos * 512, @rows * 512], @rows * 512)
      else
        dispatch("partial_rope_neox", [@q, @cos, @sin, 256, 32, 16], 512)
        dispatch("partial_rope_neox", [@k, @cos, @sin, 256, 32, 2], 64)
        dispatch("kv_write", [@k, l[:kc], pos, 512], 512)
        dispatch("kv_write", [@v, l[:vc], pos, 512], 512)
    if @optimized
      groups("q4_attention", [@q, l[:kc], l[:vc], @values, pos + 1], 16 * @rows, 256)
    else
      groups("sdpa_decode_hd256", [@q, l[:kc], l[:vc], @values, 8, pos + 1, 256, 512, ~0.0625], 16, 256)
    dispatch("attn_output_gate", [@values, @z, @rows * 4096], @rows * 4096)
    project(l[:out], @values, @y)

  -> routed(w, x, y)
    plan = w[6]
    if @rows >= Q4_GROUP_ROWS
      metal_dispatch_groups(@queue, plan[3], [w[0], w[1], w[2], @indices, x, y, @order], plan[1] * @rows, plan[2])
    elsif plan == nil
      groups("nv_expert", [w[0], w[1], w[2], @indices, x, y, w[3], w[4], w[5]], 8 * w[4], 32)
    else
      metal_dispatch_groups(@queue, plan[0], [w[0], w[1], w[2], @indices, x, y], plan[1] * @rows, plan[2])

  -> moe(l)
    bf_pair(l[:router], l[:seg], @router, @sg, 256, 1)
    if @optimized
      groups("q4_route", [@router, @indices, @scores], @rows, 32)
    else
      groups("router_softmax_topk8", [@router, @indices, @scores], 1, 256)
    if @rows <= 4 && @fused
      gu = l[:gate_up]
      down = l[:down]
      sg = l[:sg]
      su = l[:su]
      sd = l[:sd]
      # A repeated expert in the two verifier rows reads its packed
      # weights once. Each result still lands in its original slot.
      paired = @rows == 2 ? 1 : 0
      threads = paired == 1 ? 32 : 64
      groups("q4_gate_up", [gu[0], gu[1], gu[2], @indices, @x, @mid,
        sg[0], sg[1], su[0], su[1], @hidden, paired], 4608 * @rows * 32 / threads, threads)
      if paired == 1 && @pair_sum
        groups("q4_down_pair", [down[0], down[1], down[2], @indices, @mid, sd[0], sd[1],
          @hidden, @scores, @sg, @y], 2048, 288)
        return
      groups("q4_down", [down[0], down[1], down[2], @indices, @mid, @routed, sd[0], sd[1], @hidden, @shared, paired], 2304 * @rows, 128)
      combine_experts()
      return
    # Visit assignments to the same expert in groups of up to four,
    # keeping the output slots and summation order unchanged.
    if @rows >= Q4_GROUP_ROWS
      dispatch("q4_order", [@indices, @order, @rows * 8], @rows * 8)
    routed(l[:gate_up], @x, @gu)
    dispatch("nv_swiglu", [@gu, @mid], 4096 * @rows)
    routed(l[:down], @mid, @routed)
    shared_expert(l)

  -> shared_expert(l)
    project(l[:sg], @x, @gate)
    project(l[:su], @x, @up)
    dispatch("silu_mul", [@gate, @up, @hidden, @rows * 512], @rows * 512)
    project(l[:sd], @hidden, @shared)
    combine_experts()

  -> combine_experts
    if @rows > 1
      dispatch("q4_combine", [@routed, @scores, @shared, @sg, @y], @rows * 2048)
    else
      dispatch("moe_output", [@routed, @scores, @shared, @sg, @y, 8, 2048], 2048)

  # Build one immutable table for target and draft. Keep angles in
  # double precision through sin/cos, then round once in shared storage.
  -> rotary_tables
    positions = f64_array(Q4_CONTEXT)
    frequency = f64_array(32)
    phase = f64_array(Q4_CONTEXT * 32)
    i = 0
    while i < Q4_CONTEXT
      positions[i] = i * ~1.0
      if i < 32 then frequency[i] = Math.exp(~0.0 - Math.log(~10000000.0) * i / 32)
      i += 1
    dgemm(positions, frequency, phase, Q4_CONTEXT, 32, 1)
    @rotary_cos = buf(Q4_CONTEXT * 32)
    @rotary_sin = buf(Q4_CONTEXT * 32)
    i = 0
    while i < Q4_CONTEXT * 32
      metal_buffer_write_f32(@rotary_cos, i, Math.cos(phase[i]))
      metal_buffer_write_f32(@rotary_sin, i, Math.sin(phase[i]))
      i += 1

  -> angles(pos, row)
    if @fused then return
    i = 0
    while i < 32
      angle = pos * Math.exp(~0.0 - Math.log(~10000000.0) * i / 32)
      metal_buffer_write_f32(@cos, row * 32 + i, Math.cos(angle))
      metal_buffer_write_f32(@sin, row * 32 + i, Math.sin(angle))
      i += 1

  -> step(token, pos, predict)
    angles(pos, 0)
    forward(token, pos, 1, predict)

  # Every entry belongs to this model instance. Match actual token IDs,
  # including the template. A partial match can teach us where to take a
  # new snapshot, but only a complete saved prefix can be restored.
  -> match_prefix(ids)
    best = nil
    longest = 0
    common = 0
    @prefixes.each ->(entry)
      key = entry[:ids]
      i = 0
      while i < ids.size && i < key.size && key[i] == ids[i]
        i += 1
      if i > common then common = i
      if i > longest && i == key.size
        best = entry
        longest = i
    [best, longest, common]

  # Pack just the live state slot, populated KV rows, and the final
  # residual. Decode can overwrite either state slot and any KV row
  # without touching saved data. A full hit still executes the head.
  -> copy_prefix(storage, length, last_row, saving)
    parts = [[@h, 8192, last_row * 8192], [@ple[:cs][@slot], 9 * 8192, 0]]
    @layers.each ->(l)
      if l[:ss] != nil
        parts.push([l[:cs][@slot], 3 * 8192, 0])
        parts.push([l[:ss][@slot], 32 * 128 * 128, 0])
      else
        parts.push([l[:kc], length * 512, 0])
        parts.push([l[:vc], length * 512, 0])
    if @mtp && length > 1
      parts.push([@draft[:kc], (length - 1) * 512, 0])
      parts.push([@draft[:vc], (length - 1) * 512, 0])
    offset = 0
    metal_batch_begin(@queue)
    parts.each ->(part)
      size = part[1]
      if saving
        dispatch("copy_f32_at", [part[0], storage, part[2], offset, size], size)
      else
        dispatch("copy_f32_at", [storage, part[0], offset, part[2], size], size)
      offset += size
    metal_batch_commit(@queue)

  -> save_prefix(ids, length, last_row)
    # Reuse a bounded set of GPU buffers, even across unrelated requests.
    if @prefixes.size < 4
      words = 8192 + 9 * 8192 + 30 * (3 * 8192 + 32 * 128 * 128) + 10 * 2 * Q4_CONTEXT * 512
      if @mtp then words += 2 * Q4_CONTEXT * 512
      entry = {data: buf(words), ids: [], used: 0}
      @prefixes.push(entry)
    else
      entry = @prefixes[0]
      i = 1
      while i < @prefixes.size
        if @prefixes[i][:used] < entry[:used] then entry = @prefixes[i]
        i += 1
    # Do not publish a key until all copies have succeeded.
    entry[:ids] = []
    copy_prefix(entry[:data], length, last_row, true)
    key = []
    i = 0
    while i < length
      key.push(ids[i])
      i += 1
    @clock += 1
    entry[:used] = @clock
    entry[:prev] = @prev
    entry[:prev2] = @prev2
    entry[:ids] = key

  -> restore_prefix(entry, length)
    @slot = 0
    @prev = entry[:prev]
    @prev2 = entry[:prev2]
    copy_prefix(entry[:data], length, 0, false)
    @clock += 1
    entry[:used] = @clock
    @cached_tokens = length

  # Only the last row of the final chunk needs the vocabulary projection.
  -> prefill(ids)
    if ids.size < 1 || ids.size > Q4_CONTEXT then raise "Invalid Qwen 4 prompt length"
    @cached_tokens = 0
    pos = 0
    common = 0
    if @cache_enabled && @prefixes.size > 0
      match = match_prefix(ids)
      pos = match[1]
      common = match[2]
      if pos > 0 then restore_prefix(match[0], pos)
    if pos == 0 then reset()
    if pos == ids.size
      @rows = 1
      metal_batch_begin(@queue)
      predict_head(@h)
      metal_batch_commit(@queue)
      return metal_buffer_read_i32(@id, 0)
    # A restored key for n tokens covers only n-1 draft pairs. Prime
    # the missing boundary pair with the first token of the new suffix.
    if @mtp && pos > 0 then draft_keys(ids, pos, 1)
    # Split at an observed branch only when enough work can be reused.
    if common - pos < 16 then common = 0
    result = -1
    while pos < ids.size
      count = ids.size - pos
      # Align to absolute token positions, even after an unaligned hit.
      # Otherwise a partial hit shifts every subsequent checkpoint.
      if count > @capacity then count = @capacity - pos % @capacity
      if pos < common && pos + count > common then count = common - pos
      i = 0
      while i < count
        token = ids[pos + i]
        metal_buffer_write_i32(@tokens, i, token)
        angles(pos + i, i)
        i += 1
      result = forward(ids[pos], pos, count, pos + count == ids.size)
      if @mtp
        n = pos + count == ids.size ? count - 1 : count
        draft_keys(ids, pos + 1, n)
      pos += count
      # Keep early and late checkpoints without copying the growing
      # attention cache after every chunk of a long document.
      if @cache_enabled && (pos == common || pos == @capacity || pos + @capacity >= ids.size)
        save_prefix(ids, pos, count - 1)
      if @mtp && pos == ids.size && count > 1
        # The first draft consumes only the last prompt residual.
        metal_batch_begin(@queue)
        dispatch("copy_f32_at", [@last, @h, 0, 0, 8192], 8192)
        metal_batch_commit(@queue)
    result

  -> predict_head(streams)
    collapse(@mixer, streams)
    vocabulary(@id)

  -> argmax(logits, output, size, chunks)
    groups("argmax_stage1", [logits, @best_values, @best_ids, size, chunks, @rows], chunks * @rows, 256)
    groups("argmax_stage2", [@best_values, @best_ids, output, chunks, @rows], @rows, 256)

  -> vocabulary(output)
    project(@head, @x, @logits)
    argmax(@logits, output, Q4_VOCAB, 243)

  # Keep the target logits intact across proposals. The contiguous
  # prefix uses the regular MXFP8 pipeline with a shorter grid. One
  # extra SIMD group scores each retained tail row without copying it.
  -> draft_vocabulary(output)
    if !@short_head
      vocabulary(output)
      return
    plan = @head[4]
    groups_prefix = plan[1] * Q4_PREFIX / Q4_VOCAB
    metal_dispatch_groups(@queue, plan[0], [@head[0], @head[1], @x, @draft_logits], groups_prefix, plan[2])
    groups("q4_draft_tail", [@head[0], @head[1], @x, @logits, @draft_logits, @tail_ids,
      Q4_PREFIX, @tail_blocks], @tail_blocks + Q4_SPECIAL, 32)
    argmax(@draft_logits, @choice, @short_size, (@short_size + 1023) / 1024)
    dispatch("q4_draft_id", [@choice, @tail_ids, output, Q4_PREFIX], 1)

  -> row_count(count)
    @rows = count
    # The prompt kernels consume 16, 32 or 8 rows per tile. Tiny
    # verification blocks have their own two- and four-row kernels.
    if count > 1
      @tiles = ((count + 15) / 16).to_i
      @blocks = ((count + 31) / 32).to_i
      @panels = ((count + 7) / 8).to_i

  -> forward(token, pos, count, predict)
    row_count(count)
    pending = []
    if @repair_fence != nil
      pending.push(@repair_fence)
      @repair_fence = nil
    if count == 1 && @fused && @capacity > 1 then metal_buffer_write_i32(@tokens, 0, token)
    metal_batch_begin(@queue)
    if count > 1 || (@fused && @capacity > 1)
      dispatch("q4_embed", [@embed, @tokens, @h], count * 8192)
    else
      dispatch("bf16_embedding_lookup", [@embed, @x, token, 2048], 2048)
      i = 0
      while i < 4
        dispatch("copy_f32_at", [@x, @h, 0, i * 2048, 2048], 2048)
        i += 1
    i = 0
    while i < 40
      l = @layers[i]
      if i == 1
        # No layer before the second one consumes the n-gram table.
        # Submit the embedding and first layer before touching the mmaps.
        if @optimized
          pending.push(metal_batch_commit_async(@queue))
          metal_batch_begin(@queue)
        gather(token, 0)
        engram(@slot)
      if i <= 1
        collapse(l[:attn], @h)
      else
        collapse_after_inject(l[:attn])
      if l[:q] != nil
        attention(l, pos, pos)
      else
        recurrent(l, @slot)
      collapse_after_inject(l[:mlp])
      moe(l)
      # The n-gram layer and final mixer consume the raw residual.
      # All other blocks can apply this update with the next RMSNorm.
      if i == 0 || i == 39 then inject()
      i += 1
      # Finish encoding before waiting for the proposal. The staged
      # rows are shared and the first buffer that reads them is still
      # uncommitted. No GPU access can race the remaining CPU writes.
      if i == 5
        if @draft_fence != nil
          metal_command_buffer_wait(@draft_fence)
          @draft_fence = nil
        row = 1
        while row < count
          gather(metal_buffer_read_i32(@tokens, row), row)
          row += 1
      # Submit five layers at a time so Metal can start while the host
      # encodes the next block. One serial queue orders all state writes.
      if @optimized && i < 40 && i % 5 == 0
        pending.push(metal_batch_commit_async(@queue))
        metal_batch_begin(@queue)
    if predict
      streams = @h
      if count > 1 && @verify == 0
        dispatch("copy_f32_at", [@h, @last, (count - 1) * 8192, 0, 8192], 8192)
        streams = @last
        @rows = 1
      predict_head(streams)
    if @prepare_next
      # Enqueue the next proposal before waiting for the target. The
      # CPU can inspect @id and @tokens without racing the new writes.
      pending.push(metal_batch_commit_async(@queue))
      metal_batch_begin(@queue)
      draft_input(@id, 2)
      draft_token(pos + 2, 2, true)
      dispatch("q4_append_id", [@next_id, @next_tokens, 1], 1)
      @draft_fence = metal_batch_commit_async(@queue)
    else
      metal_batch_commit(@queue)
    # Collect the earlier command buffers and surface any GPU errors.
    pending.each ->(handle)
      metal_command_buffer_wait(handle)
    @slot = 1 - @slot
    predict ? metal_buffer_read_i32(@id, 0) : -1

  # The optional one-layer predictor uses the checkpoint's BF16 weights
  # and shares only the token table and vocabulary projection with the
  # target. It has separate KV storage. Position zero has no draft key.
  -> draft_matrix(name, width, rows)
    [bf(name, width, rows), nil, width, rows]

  -> draft_hyper(p, inject)
    hc = {
      norm: norm(p + "hc_norm", 8192),
      down: draft_matrix(p + "input_mix_weight_down", 8192, 256),
      up: draft_matrix(p + "input_mix_weight_up", 256, 8192)
    }
    if inject then hc[:inj] = draft_matrix(p + "block_inject_weight", 8192, 4)
    hc

  -> load_draft
    p = "mtp.layers.0."
    a = p + "self_attn."
    m = p + "mlp."
    sh = m + "shared_expert."
    @draft = {
      hn: norm("mtp.pre_fc_norm_hidden", 8192),
      en: norm("mtp.pre_fc_norm_embedding", 2048),
      hf: bf("mtp.fc_hidden", 2048, 2048),
      ef: bf("mtp.fc_embedding", 2048, 2048),
      attn: draft_hyper(p + "attn_hyper_connection.", true),
      mlp: draft_hyper(p + "mlp_hyper_connection.", true),
      mixer: draft_hyper("mtp.hyper_connection_mixer.", false),
      q: bf(a + "q_proj", 2048, 8192),
      k: bf(a + "k_proj", 2048, 512),
      v: bf(a + "v_proj", 2048, 512),
      qn: norm(a + "q_norm", 256),
      kn: norm(a + "k_norm", 256),
      kc: buf(Q4_CONTEXT * 512),
      vc: buf(Q4_CONTEXT * 512),
      out: draft_matrix(a + "o_proj", 4096, 2048),
      router: bf(m + "gate", 2048, 256),
      seg: bf(m + "shared_expert_gate", 2048, 1),
      sg: draft_matrix(sh + "gate_proj", 2048, 512),
      su: draft_matrix(sh + "up_proj", 2048, 512),
      sd: draft_matrix(sh + "down_proj", 512, 2048),
      gu: view(m + "experts.gate_up_proj", "BF16", 256 * 1024 * 2048 * 2),
      down: view(m + "experts.down_proj", "BF16", 256 * 2048 * 512 * 2)
    }
    if @ahead
      @next_tokens = buf(@capacity)
      @next_id = buf(1)
      @live_length = buf(1)
    if @short_head
      @tail_blocks = (Q4_VOCAB - Q4_SPECIAL - Q4_PREFIX) / 32
      @short_size = Q4_PREFIX + @tail_blocks + Q4_SPECIAL
      @draft_logits = buf(@short_size)
      @tail_ids = buf(@tail_blocks + Q4_SPECIAL)
      @choice = buf(1)
    @draft_h = buf(@capacity * 8192)
    @draft_input = buf(@capacity)
    @draft_angles = []
    i = 0
    while i < @depth
      @draft_angles.push(pair(i == 0 ? @capacity * 32 : 32))
      i += 1

  -> draft_bf(w, x, y, k, n, count)
    if count == 1
      groups("bf16_matvec", [w, x, y, k], n, 32)
    else
      groups("q4_draft_bf", [w, x, y, k, n, count], n * ((count + 7) / 8).to_i, 32)

  # Pair each pre-mixer target state with the following input token.
  # Embedding lookup consumes either teacher-forced IDs or the preceding
  # draft argmax directly on the same serial Metal queue.
  -> draft_input(input, count)
    row_count(count)
    dispatch("bf16_embedding_lookup_multi", [@embed, @qkv, input, 2048, count], 2048 * count)
    groups("rms_norm_batch", [@h, @draft[:hn], @normalized, 8192, count, ~1.0 / 8192, Q4_EPS], count, 256)
    groups("rms_norm_batch", [@qkv, @draft[:en], @mix, 2048, count, ~1.0 / 2048, Q4_EPS], count, 256)
    draft_bf(@draft[:hf], @normalized, @ple_k, 2048, 2048, count * 4)
    draft_bf(@draft[:ef], @mix, @gated, 2048, 2048, count)
    dispatch("mtp_fuse_add", [@ple_k, @gated, @draft_h, 4, 2048, count], count * 8192)
    collapse(@draft[:attn], @draft_h)

  -> prime_draft(pos, count)
    bf_pair(@draft[:k], @draft[:v], @k, @v, 512, 512)
    if @fused
      prepare_attention(@draft, pos - 1, pos, 2)
      return
    groups("per_head_norm", [@k, @draft[:kn], 256, ~1.0 / 256, Q4_EPS], 2 * count, 32)
    dispatch("q4_rope", [@k, @cos, @sin, 2, count * 64], count * 64)
    dispatch("copy_f32_at", [@k, @draft[:kc], 0, (pos - 1) * 512, count * 512], count * 512)
    dispatch("copy_f32_at", [@v, @draft[:vc], 0, (pos - 1) * 512, count * 512], count * 512)

  -> draft_keys(ids, pos, count)
    if count == 0 then return
    i = 0
    while i < count
      metal_buffer_write_i32(@draft_input, i, ids[pos + i])
      angles(pos + i, i)
      i += 1
    metal_batch_begin(@queue)
    draft_input(@draft_input, count)
    prime_draft(pos, count)
    metal_batch_commit(@queue)

  # The second cache row survives on a hit and is overwritten on a
  # miss. Select the residual, injection and projection input together.
  # @ple_v and @low are free until the next collapse.
  -> ahead_attention(first)
    prime_draft(first, 2)
    dispatch("q4_select_ahead", [@id, @tokens, @draft_h, @h, @next_tokens,
      @x, @ple_v, @inj, @low, @live_length, first], 8192)
    @rows = 1
    groups("bf16_matvec", [@draft[:q], @ple_v, @qkv, 2048], 8192, 32)
    prepare_attention(@draft, first - 1, @live_length, 16)
    groups("q4_attention", [@q, @draft[:kc], @draft[:vc], @values, @live_length], 16, 256)
    dispatch("attn_output_gate", [@values, @z, 4096], 4096)
    project(@draft[:out], @values, @y)
    dispatch("q4_inject", [@h, @y, @low], 8192)

  -> draft_token(pos, count, ahead)
    if ahead
      ahead_attention(pos - 1)
    else
      attention(@draft, pos - count, pos - count + 1)
      dispatch("q4_inject", [@draft_h, @y, @inj], 8192 * count)
      dispatch("copy_f32_at", [@draft_h, @h, (count - 1) * 8192, 0, 8192], 8192)
    @rows = 1
    collapse(@draft[:mlp], @h)
    bf_pair(@draft[:router], @draft[:seg], @router, @sg, 256, 1)
    groups("q4_route", [@router, @indices, @scores], 1, 32)
    groups("draft_gate", [@draft[:gu], @indices, @x, @gu], 4096, 64)
    dispatch("nv_swiglu", [@gu, @mid], 4096)
    groups("draft_down", [@draft[:down], @indices, @mid, @routed], 4096, 128)
    shared_expert(@draft)
    collapse_after_inject(@draft[:mixer])
    draft_vocabulary(ahead ? @next_id : @id)

  # Rebuild draft KV for accepted proposals from the real target
  # residuals. Deeper guesses use the draft layer's own last residual
  # only until the next round. Separate rotary tables keep CPU writes
  # disjoint from all queued GPU reads.
  -> launch_draft(previous, token, pos, depth)
    count = previous.size + 1
    i = 0
    while i < previous.size
      metal_buffer_write_i32(@draft_input, i, previous[i])
      i += 1
    metal_buffer_write_i32(@draft_input, i, token)
    metal_buffer_write_i32(@tokens, 0, token)
    cosines = @cos
    sines = @sin
    metal_batch_begin(@queue)
    j = 0
    begin
      while j == 0 || j < depth
        @cos = @draft_angles[j][0]
        @sin = @draft_angles[j][1]
        i = 0
        while i < count
          angles(pos + j + 1 - count + i, i)
          i += 1
        input = j == 0 ? @draft_input : @id
        draft_input(input, count)
        if depth == 0
          # Even a plain round must leave the draft cache resumable.
          prime_draft(pos + 1 - count, count)
        else
          draft_token(pos + j, count, false)
          dispatch("q4_append_id", [@id, @tokens, j + 1], 1)
        count = 1
        j += 1
    ensure
      @cos = cosines
      @sin = sines
    @draft_fence = metal_batch_commit_async(@queue)

  -> exchange(slots, index)
    saved = slots[@slot]
    slots[@slot] = slots[index]
    slots[index] = saved

  # A missed pair still has its original state. Reapply the saved
  # first-row update on the same serial queue before the next layer
  # can read it. With drafting in flight, defer only the host wait.
  -> replay_first
    metal_batch_begin(@queue)
    @layers.each ->(l)
      if l[:ss] != nil
        groups("q4_replay_delta", [l[:ss][@slot], l[:update]], 1024, 128)
    if @draft_fence != nil
      @repair_fence = metal_batch_commit_async(@queue)
    else
      metal_batch_commit(@queue)

  # The first prefix occupies the original state slot. Middle prefixes
  # have their own slots. The final state is already selected on a hit.
  # Attention KV rows beyond the live prefix are overwritten on reuse.
  -> rollback(accepted)
    if accepted == 0
      @slot = 1 - @slot
    else
      @layers.each ->(l)
        if l[:ss] != nil
          exchange(l[:ss], accepted + 1)
          exchange(l[:cs], accepted + 1)
    spare = @ple[:cs][@slot]
    @ple[:cs][@slot] = @ple_tail[accepted]
    @ple_tail[accepted] = spare

  # The first target disagreement ends the accepted prefix. Keep a
  # final authoritative prediction for the next call in every case.
  -> verify_block(token, pos, depth)
    if !@mtp || depth < 1 || depth > @depth || pos < 1 || pos + depth + 1 > Q4_CONTEXT
      raise "Invalid Qwen 4 verification step"
    prior = @prev
    i = 0
    while i <= depth
      angles(pos + i, i)
      i += 1
    @verify = 1
    begin
      forward(token, pos, depth + 1, true)
    ensure
      @verify = 0
    @proposed += depth
    result = []
    i = 0
    while i <= depth
      actual = metal_buffer_read_i32(@id, i)
      result.push(actual)
      if i == depth then break
      if actual != metal_buffer_read_i32(@tokens, i + 1)
        rollback(i)
        if @replay && depth == 1 then replay_first()
        @prev = i == 0 ? token : result[i - 1]
        @prev2 = i == 0 ? prior : (i == 1 ? token : result[i - 2])
        break
      @accepted += 1
      i += 1
    result

  -> generate(token, pos, limit)
    if limit < 1 || pos < 1 || pos + limit > Q4_CONTEXT then raise "Invalid Qwen 4 generation budget"
    begin
      return generate_tokens(token, pos, limit)
    ensure
      @prepare_next = false
      # An end marker can arrive while the next draft is still in flight.
      if @draft_fence != nil
        metal_command_buffer_wait(@draft_fence)
        @draft_fence = nil
      if @repair_fence != nil
        metal_command_buffer_wait(@repair_fence)
        @repair_fence = nil

  -> generate_tokens(token, pos, limit)
    @accepted = 0
    @proposed = 0
    @depth_counts = [0, 0, 0, 0]
    output = []
    previous = []
    while output.size < limit && token != 248046 && token != 248044
      output.push(token)
      left = limit - output.size
      if left == 0 then break
      if !@mtp || left == 1
        token = step(token, pos, true)
        @depth_counts[0] += 1
        pos += 1
      else
        depth = @depth < left ? @depth : left - 1
        if @controller != nil then depth = @controller.choose(left - 1)
        @depth_counts[depth] += 1
        start = ccall("__w_clock_ms")
        if @draft_fence != nil
          spare = @tokens
          @tokens = @next_tokens
          @next_tokens = spare
        else
          launch_draft(previous, token, pos, depth)
        previous = []
        if depth == 0
          token = step(token, pos, true)
        else
          # Allow for both an accepted token and the bonus prediction.
          @prepare_next = @ahead && left >= 4
          verified = verify_block(token, pos, depth)
          @prepare_next = false
          i = 0
          while i + 1 < verified.size
            id = verified[i]
            if id == 248046 || id == 248044 then return output
            previous.push(id)
            output.push(id)
            i += 1
          token = verified[i]
        pos += previous.size + 1
        if @controller != nil
          @controller.observe(depth, previous.size, ccall("__w_clock_ms") - start)
    output

  # One independent turn, with reasoning disabled. Insert special IDs
  # between BPE segments so prompt text cannot add template markers.
  -> chat_ids(prompt)
    ids = [248045] + @tok.encode("system\nReasoning effort is set to off.")
    ids = ids + [248046] + @tok.encode("\n") + [248045] + @tok.encode("user\n" + prompt)
    ids + [248046] + @tok.encode("\n") + [248045] + @tok.encode("assistant\n") + [248068, 248069]

  -> answer(prompt, limit)
    ids = chat_ids(prompt)
    if limit < 1 || ids.size + limit > Q4_CONTEXT
      raise "Qwen 4 needs a positive output limit and at most 2048 tokens including the prompt and chat template"
    token = prefill(ids)
    @tok.decode(generate(token, ids.size, limit))

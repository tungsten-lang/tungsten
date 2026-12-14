# Native text decode for Ollama's Qwen4-35B-A3B NVFP4 checkpoint.
# The short-context attention kernel covers the entire QSA selection
# budget. Reject longer requests before touching the recurrent state.
use core/metal
use core/json
use tungsten-llama/sharded_safetensors
use tungsten-llama/tokenizer

in Tungsten:Llama

Q4_CONTEXT = 2048
Q4_VOCAB = 248320
Q4_EPS = ~0.000001

+ Qwen4
  ro :cached_tokens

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
    @capacity = @optimized ? 64 : 1
    override = ccall("__w_env", "QWEN4_PREFILL")
    if @optimized && override != nil && override != ""
      @capacity = override.to_i
      if @capacity < 1 || @capacity > 128 then raise "QWEN4_PREFILL must be between 1 and 128"
    @matrix = ccall("__w_env", "QWEN4_GEMM")
    if @matrix == nil || @matrix == "" then @matrix = "tile"
    if @matrix != "tile" && @matrix != "rows" && @matrix != "mma"
      raise "QWEN4_GEMM must be tile, rows or mma"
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
    metal_batch_commit(@queue)

  -> library(file, functions)
    src = read_file(__DIR__ + "/../../kernels/" + file + ".metal")
    lib = metal_compile_source(@device, src)
    functions.each ->(name)
      @pipes[name] = metal_pipeline(lib, name)

  -> kernels
    if @optimized
      library("qwen4_fused", ["q4_hc_down", "q4_bf_pair", "q4_attention", "q4_route"])
    if @capacity > 1
      library("qwen4_mm", ["q4_mx_mm", "q4_bf_mm", "q4_mx_mma", "q4_bf_mma"])
      library("qwen4_prefill", ["q4_embed", "q4_mx_prompt", "q4_bf_prompt", "q4_norm", "q4_mix", "q4_inject",
        "q4_ple_gate", "q4_ple_conv", "q4_gdn_conv", "q4_gates", "q4_delta", "q4_order", "q4_rope", "q4_combine"])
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
    choices = [
      ["mx", 2048, 8192, 4, 32], ["mx", 2048, 4096, 2, 128],
      ["mx", 4096, 2048, 2, 64], ["mx", 8192, 256, 2, 32],
      ["mx", 256, 8192, 4, 64], ["mx", 8192, 4, 2, 32],
      ["mx", 2048, 512, 2, 64], ["mx", 512, 2048, 4, 64],
      ["mx", 2048, 248320, 4, 64],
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
      if c[0] == "nv" && @capacity >= 32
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
      l[:cs] = pair(3 * 8192)
      l[:ss] = pair(32 * 128 * 128)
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
      @tables.push([@st.mmap_for(w), @st.byte_offset(w), @st.mmap_for(w + ".scale"), @st.byte_offset(w + ".scale"), @st.mmap_for(w + ".global_scale"), @st.byte_offset(w + ".global_scale")])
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
    @packed_rows = buf(@capacity * 16 * 16)
    @row_scales = buf(@capacity * 16 * 2)
    @globals = buf(@capacity * 16)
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
    @logits = buf(Q4_VOCAB)
    @best_values = buf(243)
    @best_ids = buf(243)
    @id = buf(1)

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
    if @rows > 1
      args = [w[0], w[1], x, y, w[2], w[3], @rows]
      if @matrix == "rows"
        groups("q4_mx_prompt", args, w[3] * @tiles / 2, 64)
      elsif @matrix == "mma" && w[3] >= 32
        groups("q4_mx_mma", args, w[3] * @blocks / 32, 128)
      else
        # The four-row injection matrix needs just one SIMD group per tile.
        threads = w[3] == 4 ? 32 : 64
        groups("q4_mx_mm", args, w[3] * @panels * 8 / threads, threads)
      return
    plan = w[4]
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
    if @optimized && hc[:inj] != nil && (@rows == 1 || @matrix == "rows")
      down = hc[:down]
      inj = hc[:inj]
      # Two output rows per group across 256 bottleneck and 4 injection rows.
      groups("q4_hc_down", [down[0], down[1], inj[0], inj[1], @normalized, @low, @inj], 130 * @rows, 32)
    else
      project(hc[:down], @normalized, @low)
      if hc[:inj] != nil then project(hc[:inj], @normalized, @inj)
      dispatch("silu_div", [@low, @low, ~4.0, 256 * @rows], 256 * @rows)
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
      target = row_index * 16 + i
      metal_buffer_write_from_mmap(@packed_rows, target * 64, t[0], t[1] + offset * 64, 64)
      metal_buffer_write_from_mmap(@row_scales, target * 8, t[2], t[3] + offset * 8, 8)
      metal_buffer_write_from_mmap(@globals, target * 4, t[4], t[5], 4)
      i += 1
    @prev2 = token == 248044 ? 248044 : @prev
    @prev = token

  -> engram(p)
    dispatch("nv_ngram", [@packed_rows, @row_scales, @globals, @ngram], 2048 * @rows)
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
      dispatch("q4_ple_conv", [@ple[:conv], cs[p], @normalized, @gated, @h, cs[1 - p], @rows], 8192 * @rows)
    else
      dispatch("ple_conv_dilated_step", [@ple[:conv], cs[p], @normalized, @gated, @h, cs[1 - p], 8192], 8192)

  -> prompt_bf(w, y, rows)
    args = [w, @x, y, rows, @rows]
    if rows == 1 || @matrix == "rows"
      groups("q4_bf_prompt", args, rows * @tiles, 32)
    elsif @matrix == "mma"
      groups("q4_bf_mma", args, rows * @blocks / 32, 128)
    else
      groups("q4_bf_mm", args, rows * @panels / 8, 64)

  # Independent BF16 matrices with a common 2048-wide input.
  -> bf_pair(a, b, ya, yb, rows_a, rows_b)
    if @rows > 1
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
      dispatch("q4_gdn_conv", [l[:conv], cs[p], @qkv, @q, @k, @v, cs[1 - p], @rows], 8192)
    else
      dispatch("gdn_conv_split", [l[:conv], cs[p], @qkv, @q, @k, @v, cs[1 - p], 8192, 2048, 2048], 8192)
    groups("per_head_norm", [@q, @qs, 128, ~1.0 / 128, Q4_EPS / 128], 16 * @rows, 32)
    groups("per_head_norm", [@k, @ks, 128, ~1.0 / 128, Q4_EPS / 128], 16 * @rows, 32)
    if @rows > 1
      dispatch("q4_gates", [@a, @b, l[:alog], l[:dt], @g, @beta, @rows * 32], @rows * 32)
      groups("q4_delta", [@q, @k, @v, @g, @beta, ss[p], @delta, ss[1 - p], @rows], 1024, 128)
    else
      dispatch("gdn_g_beta", [@a, @b, l[:alog], l[:dt], @g, @beta, 32], 32)
      metal_dispatch_3d(@queue, @pipes["gated_delta_step"], [@q, @k, @v, @g, @beta, ss[p], @delta, ss[1 - p], 16, 32, 128, 128], 1, 32, 32, 32, 4, 1)
    groups("rms_norm_gated_sig", [@delta, @z, l[:norm], @values, 128, Q4_EPS], 32 * @rows, 32)
    project(l[:out], @values, @y)

  -> attention(l, pos)
    if @rows > 1
      prompt_bf(l[:q], @qkv, 8192)
    else
      groups("bf16_matvec", [l[:q], @x, @qkv, 2048], 8192, 32)
    bf_pair(l[:k], l[:v], @k, @v, 512, 512)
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
    if @rows >= 32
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
    # At least 256 assignments for 256 experts. Visit repeated weights
    # together, keeping the output slots and summation order unchanged.
    if @rows >= 32
      dispatch("q4_order", [@indices, @order, @rows * 8], @rows * 8)
    routed(l[:gate_up], @x, @gu)
    dispatch("nv_swiglu", [@gu, @mid], 4096 * @rows)
    routed(l[:down], @mid, @routed)
    project(l[:sg], @x, @gate)
    project(l[:su], @x, @up)
    dispatch("silu_mul", [@gate, @up, @hidden, @rows * 512], @rows * 512)
    project(l[:sd], @hidden, @shared)
    if @rows > 1
      dispatch("q4_combine", [@routed, @scores, @shared, @sg, @y], @rows * 2048)
    else
      dispatch("moe_output", [@routed, @scores, @shared, @sg, @y, 8, 2048], 2048)

  -> prepare(token, pos, row)
    gather(token, row)
    i = 0
    while i < 32
      angle = pos * Math.exp(~0.0 - Math.log(~10000000.0) * i / 32)
      metal_buffer_write_f32(@cos, row * 32 + i, Math.cos(angle))
      metal_buffer_write_f32(@sin, row * 32 + i, Math.sin(angle))
      i += 1

  -> step(token, pos, predict)
    prepare(token, pos, 0)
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
        prepare(token, pos + i, i)
        i += 1
      result = forward(ids[pos], pos, count, pos + count == ids.size)
      pos += count
      # Keep early and late checkpoints without copying the growing
      # attention cache after every chunk of a long document.
      if @cache_enabled && (pos == common || pos == @capacity || pos + @capacity >= ids.size)
        save_prefix(ids, pos, count - 1)
    result

  -> predict_head(streams)
    collapse(@mixer, streams)
    project(@head, @x, @logits)
    groups("argmax_stage1", [@logits, @best_values, @best_ids, Q4_VOCAB, 243, 1], 243, 256)
    groups("argmax_stage2", [@best_values, @best_ids, @id, 243, 1], 1, 256)

  -> forward(token, pos, count, predict)
    @rows = count
    # The row, matrix-unit and exact outer-product kernels consume
    # 16, 32 and 8 token rows per tile, respectively.
    if count > 1
      @tiles = ((count + 15) / 16).to_i
      @blocks = ((count + 31) / 32).to_i
      @panels = ((count + 7) / 8).to_i
    pending = []
    metal_batch_begin(@queue)
    if count > 1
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
      if i == 1 then engram(@slot)
      collapse(l[:attn], @h)
      if l[:q] != nil
        attention(l, pos)
      else
        recurrent(l, @slot)
      inject()
      collapse(l[:mlp], @h)
      moe(l)
      inject()
      i += 1
      # Submit five layers at a time so Metal can start while the host
      # encodes the next block. One serial queue orders all state writes.
      if @optimized && i < 40 && i % 5 == 0
        pending.push(metal_batch_commit_async(@queue))
        metal_batch_begin(@queue)
    if predict
      streams = @h
      if count > 1
        dispatch("copy_f32_at", [@h, @last, (count - 1) * 8192, 0, 8192], 8192)
        streams = @last
        @rows = 1
      predict_head(streams)
    metal_batch_commit(@queue)
    # Collect the earlier command buffers and surface any GPU errors.
    pending.each ->(handle)
      metal_command_buffer_wait(handle)
    @slot = 1 - @slot
    predict ? metal_buffer_read_i32(@id, 0) : -1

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
    pos = ids.size
    output = []
    while output.size < limit && token != 248046 && token != 248044
      output.push(token)
      if output.size == limit then break
      token = step(token, pos, true)
      pos += 1
    @tok.decode(output)

# Compare prompt chunks with individual tuned steps in one loaded model.
# Inspect every populated KV entry, recurrent buffer and vocabulary score.
# The copy is necessary because the second run reuses both state slots.
use tungsten-llama/models/qwen4/model
use core/metal

in Tungsten:Llama

+ PromptCheck < Qwen4
  -> state(count)
    parts = [["ple", @ple[:cs][@slot], 9 * 8192]]
    i = 0
    while i < 40
      l = @layers[i]
      if l[:ss] != nil
        parts.push(["conv [i]", l[:cs][@slot], 3 * 8192])
        parts.push(["gdn [i]", l[:ss][@slot], 32 * 128 * 128])
      else
        parts.push(["key [i]", l[:kc], count * 512])
        parts.push(["value [i]", l[:vc], count * 512])
      i += 1
    parts.push(["logits", @logits, 248320])
    parts

  -> check_tables
    if !@fused then return
    @fused = false
    pos = 0
    while pos < Q4_CONTEXT
      angles(pos, 0)
      i = 0
      while i < 32
        if metal_buffer_read_i32(@cos, i) != metal_buffer_read_i32(@rotary_cos, pos * 32 + i) ||
            metal_buffer_read_i32(@sin, i) != metal_buffer_read_i32(@rotary_sin, pos * 32 + i)
          raise "Rotary table mismatch at position [pos], pair [i]"
        i += 1
      pos += 1
    @fused = true
    << "All rotary table entries match scalar angles"

  -> compare(count)
    @cache_enabled = false
    fused = @fused
    @fused = false
    if @capacity <= 1 then raise "Enable batch prefill to run this check"
    ids = []
    i = 0
    while i < count
      ids.push((i * 52711 + 421) % 248000)
      i += 1
    reset()
    i = 0
    while i < count
      step(ids[i], i, i + 1 == count)
      i += 1
    parts = snapshot(count)
    @fused = fused
    t0 = ccall("__w_clock_ms")
    prefill(ids)
    elapsed = ccall("__w_clock_ms") - t0
    verify(parts, count)
    << "Exact state and logits for [count] tokens ([elapsed] ms)"
    flush

  -> snapshot(count)
    parts = state(count)
    metal_batch_begin(@queue)
    parts.each ->(part)
      saved = buf(part[2])
      dispatch("copy_f32_at", [part[1], saved, 0, 0, part[2]], part[2])
      part[1] = saved
    metal_batch_commit(@queue)
    parts

  -> verify(parts, count)
    actual = state(count)
    i = 0
    while i < parts.size
      part = parts[i]
      ref = part[1]
      got = actual[i][1]
      j = 0
      while j < part[2]
        if metal_buffer_read_i32(ref, j) != metal_buffer_read_i32(got, j)
          label = part[0]
          x = metal_buffer_read_f32(ref, j)
          y = metal_buffer_read_f32(got, j)
          raise "Mismatch for [count] tokens in [label] at [j], [x] vs [y]"
        j += 1
      i += 1

  -> check_cache
    # Use the production chunk size. Test a longer passage with two
    # continuations that diverge inside the third chunk.
    if @capacity != 64 then raise "Run this check with QWEN4_PREFILL=64"
    a = []
    b = []
    short = []
    i = 0
    while i < 157
      id = (i * 1433 + 915) % 248000
      a.push(id)
      b.push(i < 139 ? id : id + 1)
      if i < 128 then short.push(id)
      i += 1
    @cache_enabled = false
    short_first = prefill(short)
    b_first = prefill(b)
    b_next = step(b_first, b.size, true)
    a_first = prefill(a)
    parts = snapshot(a.size)
    a_next = step(a_first, a.size, true)

    @cache_enabled = true
    prefill(a)
    if @cached_tokens != 0 then raise "Unexpected initial hit"
    step(a_first, a.size, true)
    if prefill(b) != b_first || @cached_tokens != 128 then raise "Wrong shared prefix"
    if step(b_first, b.size, true) != b_next then raise "Wrong continuation from shared prefix"
    if prefill(short) != short_first || @cached_tokens != 128 then raise "Cannot end at an intermediate checkpoint"
    if prefill(a) != a_first || @cached_tokens != a.size then raise "Wrong exact hit"
    verify(parts, a.size)
    if step(a_first, a.size, true) != a_next then raise "Wrong continuation from exact hit"

    # No partial key can authorize a restore. Changing the first ID must
    # miss. Evict all four slots and check a fresh replay of the original.
    i = 0
    while i < 5
      prefill([42 + i, 550, 11, 23])
      if @cached_tokens != 0 then raise "False prefix hit"
      i += 1
    if @prefixes.size != 4 then raise "Unbounded prefix cache"
    if prefill(a) != a_first || @cached_tokens != 0 then raise "Bad replay after eviction"
    << "Prefix, branch, truncation, continuation and eviction checks passed"

  # Equal rows force complete expert overlap. Different rows also
  # exercise distinct routing orders and token-relative offsets.
  -> check_experts
    fused = @fused
    row_count(2)
    saved = buf(4096)
    [0, 17].each ->(shift)
      i = 0
      while i < 2048
        metal_buffer_write_f32(@x, i, Math.sin(~0.41 * i))
        metal_buffer_write_f32(@x, i + 2048, Math.sin(~0.41 * (i + shift)))
        i += 1
      metal_batch_begin(@queue)
      @fused = false
      moe(@layers[0])
      dispatch("copy_f32_at", [@y, saved, 0, 0, 4096], 4096)
      @fused = true
      moe(@layers[0])
      metal_batch_commit(@queue)
      i = 0
      while i < 4096
        if metal_buffer_read_i32(@y, i) != metal_buffer_read_i32(saved, i)
          raise "Expert output mismatch at [i], shift [shift]"
        i += 1
    @fused = fused
    << "Fused expert outputs match for identical and distinct inputs"

  # Compare the early GPU selection against producing both draft
  # outputs, including the miss case where row two must be invisible.
  -> check_ahead
    if !@ahead then return
    input = buf(16384)
    expected = buf(16384)
    i = 0
    while i < 16384
      metal_buffer_write_f32(input, i, Math.cos(~0.013 * i))
      i += 1
    metal_buffer_write_i32(@id, 0, 41)
    metal_buffer_write_i32(@id, 1, 73)
    metal_batch_begin(@queue)
    dispatch("copy_f32_at", [input, @h, 0, 0, 16384], 16384)
    draft_input(@id, 2)
    attention(@draft, 0, 1)
    dispatch("q4_inject", [@draft_h, @y, @inj], 16384)
    dispatch("copy_f32_at", [@draft_h, expected, 0, 0, 16384], 16384)
    metal_batch_commit(@queue)
    [0, 1].each ->(hit)
      metal_buffer_write_i32(@tokens, 1, 40 + hit)
      metal_batch_begin(@queue)
      dispatch("fill_zero", [@draft[:kc], 1024], 1024)
      dispatch("fill_zero", [@draft[:vc], 1024], 1024)
      dispatch("copy_f32_at", [input, @h, 0, 0, 16384], 16384)
      draft_input(@id, 2)
      ahead_attention(1)
      metal_batch_commit(@queue)
      if metal_buffer_read_i32(@live_length, 0) != 1 + hit ||
          metal_buffer_read_i32(@next_tokens, 0) != metal_buffer_read_i32(@id, hit)
        raise "Bad live draft metadata on branch [hit]"
      i = 0
      while i < 8192
        if metal_buffer_read_i32(expected, hit * 8192 + i) != metal_buffer_read_i32(@h, i)
          raise "Live draft residual mismatch on branch [hit] at [i]"
        i += 1
    << "Both live draft branches match two-row attention"

  # Force every rejection point and full acceptance at each width.
  # The target must retain exactly the corresponding serial state.
  -> check_drafts
    if !@mtp then return
    ids = chat_ids("Write a proof by induction that the sum of consecutive odd numbers is a square.")
    @cache_enabled = true
    pos = ids.size
    token = prefill(ids)
    fused = @fused
    @fused = false
    tokens = [token]
    states = []
    i = 0
    while i <= @depth
      tokens.push(step(tokens[i], pos + i, true))
      states.push(snapshot(pos + i + 1))
      i += 1
    tokens.push(step(tokens[i], pos + i, true))
    @fused = fused
    depth = 1
    while depth <= @depth
      hits = 0
      while hits <= depth
        if prefill(ids) != token || @cached_tokens != pos then raise "Missing prompt replay"
        i = 0
        while i <= depth
          candidate = tokens[i]
          if i == hits + 1 then candidate = (candidate + 1) % Q4_VOCAB
          metal_buffer_write_i32(@tokens, i, candidate)
          i += 1
        @accepted = 0
        @proposed = 0
        result = verify_block(token, pos, depth)
        if result.size != hits + 1 || @accepted != hits || @proposed != depth
          raise "Wrong accepted prefix for [hits] of [depth]"
        i = 0
        while i <= hits
          if result[i] != tokens[i + 1] then raise "Incorrect prediction at [i]"
          i += 1
        if hits > 0
          metal_batch_begin(@queue)
          dispatch("copy_f32_at", [@logits, @logits, hits * Q4_VOCAB, 0, Q4_VOCAB], Q4_VOCAB)
          metal_batch_commit(@queue)
        verify(states[hits], pos + hits + 1)
        if step(tokens[hits + 1], pos + hits + 1, true) != tokens[hits + 2]
          raise "Wrong continuation after [hits] of [depth]"
        hits += 1
      depth += 1
    limit = 1
    while limit <= tokens.size
      first = prefill(ids)
      output = generate(first, pos, limit)
      if output.size != limit then raise "Wrong output length"
      i = 0
      while i < limit
        if output[i] != tokens[i] then raise "Wrong token [i] of [limit]"
        i += 1
      if limit <= 2 && @proposed != 0 then raise "Unnecessary draft"
      limit += 1
    if generate(248046, pos, 3).size != 0 || generate(248044, pos, 3).size != 0
      raise "End marker reached the draft head"
    if @ahead
      # Exercise repeated buffer swaps and both target decisions. The
      # same single-draft policy must produce exactly the same proposals.
      @ahead = false
      ref = generate(prefill(ids), pos, 48)
      hits = @accepted
      tries = @proposed
      @ahead = true
      live = generate(prefill(ids), pos, 48)
      if @draft_fence != nil || @repair_fence != nil || @accepted != hits || @proposed != tries || live.size != ref.size
        raise "Different pipeline outcome"
      i = 0
      while i < live.size
        if live[i] != ref[i] then raise "Pipeline mismatch at token [i]"
        i += 1
      << "Pipelined and serial proposals both accepted [hits] of [tries]"
    << "All verification prefixes through depth [@depth] match serial state, logits and continuation"

# Control timing is synthetic. Test exploration, a change in the best
# depth, and the cap imposed by the remaining generation budget.
chooser = Tungsten:Llama:Qwen4Depth.new(3)
if chooser.choose(0) != 0 then raise "Draft beyond budget"
round = 0
while round < 26
  d = chooser.choose(3)
  chooser.observe(d, d, 20 + 2 * d)
  round += 1
if chooser.choose(3) != 3 || chooser.choose(1) != 1 then raise "Wrong learned or capped depth"
round = 0
while round < 115
  d = chooser.choose(3)
  chooser.observe(d, 0, 20 + 15 * d)
  round += 1
if chooser.choose(3) != 0 then raise "Drafting should stop when acceptance falls"

# A cold start on the first two requests cannot make a useful depth
# look permanently slower than ordinary decoding.
cold = Tungsten:Llama:Qwen4Depth.new(1)
round = 0
while round < 13
  d = cold.choose(1)
  elapsed = d == 0 ? 18 : 30
  if round < 2 then elapsed = 1800
  cold.observe(d, d, elapsed)
  round += 1
if cold.choose(1) != 1 then raise "Cold start dominated the controller"

dir = ccall("__w_env", "QWEN4_DIR")
if dir == nil || dir == ""
  dir = ccall("__w_env", "HOME") + "/.cache/tungsten/qwen4-35b-a3b-nvfp4"
runner = Tungsten:Llama:PromptCheck.new(dir)
runner.check_tables()
# Include a one-row tail, a partial tile and multiple chunk transitions.
[2, 3, 65, 79, 137].each ->(n)
  runner.compare(n)
runner.check_experts()
runner.check_cache()
runner.check_drafts()
runner.check_ahead()

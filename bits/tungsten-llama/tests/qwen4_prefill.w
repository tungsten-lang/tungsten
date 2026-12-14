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

  -> compare(count)
    @cache_enabled = false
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

dir = ccall("__w_env", "QWEN4_DIR")
if dir == nil || dir == ""
  dir = ccall("__w_env", "HOME") + "/.cache/tungsten/qwen4-35b-a3b-nvfp4"
runner = Tungsten:Llama:PromptCheck.new(dir)
# Include a one-row tail, a partial tile and multiple chunk transitions.
[3, 65, 79, 137].each ->(n)
  runner.compare(n)
runner.check_cache()

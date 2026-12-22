# Diagnostic for depth one. Deliberately synchronize the draft to
# expose the cost of the target alone. Use qwen4_bench.w for throughput.
use tungsten-llama/models/qwen4/model
use core/metal
use core/json

in Tungsten:Llama

+ Qwen4Phases < Qwen4
  -> measure(trial)
    ids = chat_ids(trial["prompt"])
    limit = trial["limit"]
    if @depth != 1 || ids.size + limit > Q4_CONTEXT then raise "Use QWEN4_MTP=1 and a valid length"
    token = prefill(ids)
    result = [token]
    pos = ids.size
    previous = []
    @accepted = 0
    @proposed = 0
    draft_ms = 0
    target_ms = 0
    while result.size + 1 < limit && token != 248046 && token != 248044
      start = ccall("__w_clock_ms")
      launch_draft(previous, token, pos, 1)
      metal_command_buffer_wait(@draft_fence)
      @draft_fence = nil
      ready = ccall("__w_clock_ms")
      verified = verify_block(token, pos, 1)
      done = ccall("__w_clock_ms")
      draft_ms += ready - start
      target_ms += done - ready
      previous = []
      if verified.size == 2 then previous.push(verified[0])
      pos += verified.size
      token = verified[verified.size - 1]
      result = result + verified
    if result.size < limit && token != 248046 && token != 248044
      result.push(step(token, pos, true))
    << JSON.encode({"ids": result, "prompt_tokens": ids.size, "rounds": @proposed, "accepted": @accepted,
      "draft_ms": draft_ms, "target_ms": target_ms})
    flush

dir = ccall("__w_env", "QWEN4_DIR")
if dir == nil || dir == ""
  dir = ccall("__w_env", "HOME") + "/.cache/tungsten/qwen4-35b-a3b-nvfp4"
model = Tungsten:Llama:Qwen4Phases.new(dir)
JSON.parse(read_file(argv()[0])).each ->(trial)
  model.measure(trial)

# Release-only timing driver. Time the first-token pass separately, then
# measure N-1 steps. The caller controls prefix reuse with QWEN4_CACHE.
use tungsten-llama/models/qwen4/model
use core/json

args = argv()
dir = ccall("__w_env", "QWEN4_DIR")
if dir == nil || dir == ""
  dir = ccall("__w_env", "HOME") + "/.cache/tungsten/qwen4-35b-a3b-nvfp4"
model = Tungsten:Llama:Qwen4.new(dir)
trials = JSON.parse(read_file(args[0]))
trials.each ->(trial)
  limit = trial["limit"]
  t0 = ccall("__w_clock_ms")
  ids = model.chat_ids(trial["prompt"])
  if limit < 2 || ids.size + limit > 2048 then raise "invalid token budget"
  if trial["serial"]
    model.reset()
    pos = 0
    token = -1
    while pos < ids.size
      token = model.step(ids[pos], pos, pos + 1 == ids.size)
      pos += 1
  else
    token = model.prefill(ids)
    pos = ids.size
  t1 = ccall("__w_clock_ms")
  emitted = []
  while emitted.size < limit && token != 248046 && token != 248044
    emitted.push(token)
    if emitted.size == limit then break
    token = model.step(token, pos, true)
    pos += 1
  t2 = ccall("__w_clock_ms")
  << JSON.encode({"prompt_tokens": ids.size, "reused": model.cached_tokens, "first_ms": t1 - t0, "decode_ms": t2 - t1, "ids": emitted})
  flush

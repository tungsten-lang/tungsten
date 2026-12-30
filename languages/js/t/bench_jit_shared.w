# Compile with --release --native. Times in microseconds, excluding
# parsing, analysis, global lookup, realm setup and collection.
# Set LITERALS=1 for numeric expression folding and unused arguments.
GC.enable
use ../js

JS_GC_ON[0] = true
LITERALS = Env.get("LITERALS", "") == "1"
if !jit_mem_ready?() || !JS_NATIVE_HEAP || !JIT_ENABLED[0]
  << "SKIP shared native code unavailable"
  exit(0)

-> measure(src, mode, partition)
  r = js_new_realm(nil)
  r.jit_cache_partition = partition
  js_run_script(src)
  fns = []
  i = 0
  while i < 64
    fns.push(js_gget(js_gcell("add" + i.to_s)))
    i += 1
  hits = JIT_SHARED_STATS[1]
  bytes = JIT_MEM[1]
  args = [~1.0]
  start = clock()
  i = 0
  while i < fns.size
    raise "compile failed" if !jit_compile_and_install(fns[i].code, args)
    i += 1
  compile_us = ((clock() - start) * ~1000000.0).round
  reused = JIT_SHARED_STATS[1] - hits
  raise "unexpected hits" if reused != (mode == "warm" ? 64 : 0)
  f = fns[0]
  raise "wrong result" if js_call(f, nil, 1, ~1.0, nil, nil, nil, nil) != ~2.0
  v = ~0.0
  i = 0
  start = clock()
  while i < 100000
    v = js_call(f, nil, 1, v, nil, nil, nil, nil)
    i += 1
  call_us = ((clock() - start) * ~1000000.0).round
  raise "wrong sum" if v != (LITERALS ? ~2.0 : ~100000.0)
  << "[mode] compile_us=[compile_us] hits=[reused] bytes=[JIT_MEM[1] - bytes] call_us=[call_us]"
  js_gc_remove_realm(r)
  js_gc_force()
  GC.collect
  GC.wait_sweep
  nil

src = "var delta = 1;"
expr = LITERALS ? "1+1" : "v+delta"
i = 0
while i < 64
  src += "function add[i](v){return [expr]}"
  i += 1
i = 0
while i < 10
  part = "profile/" + i.to_s
  measure(src, "private", nil) if i % 2 == 0
  measure(src, "cold", part)
  measure(src, "warm", part)
  measure(src, "private", nil) if i % 2 == 1
  i += 1

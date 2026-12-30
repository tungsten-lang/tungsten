# Build --release --native. Run the same binary twice with
# BLADE_JS_SCRIPT_CACHE=0 and the default. Supply a local classic script as
# SCRIPT, optional setup JS as SETUP and a JS expression as CHECK.
# All visits read the source anew outside the timed region.
GC.enable
use ../js

JS_GC_ON[0] = true
GC.keep_all
GC.young_threshold = 384 * 1024 * 1024
GC.old_threshold = 256 * 1024 * 1024
SCRIPT = Env.get("SCRIPT", "")
SETUP = Env.get("SETUP", "")
CHECK = Env.get("CHECK", "true")
raise "Set SCRIPT to a local classic script" if SCRIPT == ""

-> visit(i)
  r = js_new_realm(nil)
  r.jit_cache_partition = "offline/benchmark"
  src = File.read(SCRIPT)
  js_run_script(File.read(SETUP), "setup") if SETUP != ""
  timing = [0, 0, 0, 0]
  r.script_timing_hook = ->(parse, analysis)
    timing[0] = (parse * ~1000000.0).round
    timing[1] = (analysis * ~1000000.0).round
    prepared = GC.stats
    timing[2] = prepared[:live_bytes]
    timing[3] = prepared[:live_objects]
  before = GC.stats
  start = clock()
  js_run_script(src, "player")
  r.run_jobs
  us = ((clock() - start) * ~1000000.0).round
  after = GC.stats
  r.script_timing_hook = nil
  result = js_to_string(js_run_script(CHECK, "check"))
  cache = WK_SCRIPT_SLOT[0]
  hits = cache == nil ? 0 : cache.hits
  publications = cache == nil ? 0 : cache.published
  # Live deltas measure allocations when no native collection intervened.
  minor = after[:minor_count] - before[:minor_count]
  major = after[:major_count] - before[:major_count]
  << "visit=[i] parse_us=[timing[0]] analysis_us=[timing[1]] total_us=[us] result=[result] hits=[hits] published=[publications] prep_bytes=[timing[2]-before[:live_bytes]] prep_objects=[timing[3]-before[:live_objects]] live_delta=[after[:live_bytes]-before[:live_bytes]] minor=[minor] major=[major]"
  js_gc_remove_realm(r)
  r.jit_keep.clear
  nil

-> collected_bytes
  js_gc_force()
  GC.collect
  GC.wait_sweep
  GC.stats[:live_bytes]

i = 0
while i < Env.get("VISITS", "5").to_i
  visit(i)
  << "post_gc_bytes=[collected_bytes()]"
  i += 1
# The last large execution can remain reachable even in the control.
# Turn over the current realm before measuring an idle cache and again
# after eviction. No benchmark script, closures or jobs belong to it.
-> blank_page
  r = js_new_realm(nil)
  js_run_script("function answer(){return 42}answer()", "blank")
  js_gc_remove_realm(r)
  nil

blank_page()
<< "after_blank_bytes=[collected_bytes()]"
wk_clear_script_cache()
blank_page()
<< "after_clear_bytes=[collected_bytes()]"

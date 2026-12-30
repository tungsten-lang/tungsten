# spec: compiled large -- run with the environment unset and with BLADE_JS_SCRIPT_CACHE=0
GC.enable
use ../js
JS_GC_ON[0] = true

-> verify_cache(ok, msg)
  raise "FAIL " + msg if !ok
  nil

-> next_document(partition, seed)
  r = js_new_realm(nil)
  r.jit_cache_partition = partition
  js_run_script("var seed=" + seed.to_s)
  r

-> close_document(r)
  js_gc_remove_realm(r)
  js_gc_force()
  GC.collect
  GC.wait_sweep
  nil

URL = "https://static.example/player.js"
PARTITION = "profile/site/frame"
padding = " "
while padding.size < WK_SCRIPT_MIN
  padding += padding
src = "/*" + padding + "*/let amount=seed;function nextValue(){return ++amount}nextValue()"
enabled = Env.get("BLADE_JS_SCRIPT_CACHE", "1") == "1"
verify_cache(src.size > WK_SCRIPT_MIN && src.size < WK_SCRIPT_MAX, "automatic size")
verify_cache(wk_can_prepare_classic?(), "worker available")
verify_cache(!wk_auto_image?(padding + padding + " "), "size cap")
verify_cache(!wk_auto_image?("let x=1"), "small script")
verify_cache(JsScriptCache.new(PARTITION).accepts_partition?(PARTITION, src) == enabled, "explicit handle honors disable")
verify_cache(!JsScriptCache.new("").accepts_partition?("", src), "empty partition")
verify_cache(!JsScriptCache.new(12).accepts_partition?(12, src), "non-string partition")
verify_cache(!JsScriptCache.new(padding).accepts_partition?(padding, src), "oversize partition")
r0 = next_document(nil, 2)
verify_cache(js_run_script(src, URL) == ~3.0 && r0.script_link == nil && WK_SCRIPT_SLOT[0] == nil, "unpartitioned first document")
close_document(r0)

workers = 0
i = 0
while i < 2
  # A streaming scanner has no realm. Once installed, the realm must
  # agree. Neither probe may claim a plan or mutate the hit count.
  expected = enabled && i == 1
  verify_cache(wk_cached_classic_partition?(PARTITION, src, URL) == expected, "pre-realm lookup")
  verify_cache(!wk_cached_classic_partition?("other", src, URL) && !wk_cached_classic_partition?(nil, src, URL), "pre-realm isolation")
  verify_cache(!wk_cached_classic_partition?(PARTITION, src, URL + "?v=2"), "pre-realm URL")
  verify_cache(!wk_cached_classic_partition?(PARTITION, src.replace("seed", "Seed"), URL), "pre-realm byte comparison")
  r = next_document(PARTITION, 10 * i)
  verify_cache(wk_cached_classic?(r, src, URL) == expected && r.script_link == nil, "owner preflight")
  plan = nil
  if !wk_cached_classic?(r, src, URL)
    workers += 1
    replies = Channel.new(1)
    worker = Thread.new -> replies.try_send(wk_prepare_classic(src))
    worker.join
    plan = replies.try_receive.value
    verify_cache(plan != nil, "worker result")
  verify_cache(js_run_script(src, URL, plan) == (10 * i + 1).to_f, "fresh bindings")
  verify_cache((r.script_link != nil) == enabled, "default link")
  if enabled
    verify_cache(WK_SCRIPT_SLOT[0].hits == i && WK_SCRIPT_SLOT[0].published == 1, "one publication")
  else
    verify_cache(WK_SCRIPT_SLOT[0] == nil, "diagnostic disable")
  close_document(r)
  i += 1
verify_cache(workers == (enabled ? 1 : 2), "worker submissions")

# The lookup is a hint. A partition switch or eviction between preflight
# and execution must still give the correct result by ordinary parsing.
other = next_document("profile/other/frame", 30)
verify_cache(!wk_cached_classic?(other, src, URL), "cross-partition miss")
if enabled
  verify_cache(WK_SCRIPT_SLOT[0].link(other, src, URL) == nil && other.script_link == nil, "link rejects mismatched partition")
verify_cache(js_run_script(src, URL) == ~31.0, "other document")
verify_cache(!wk_cached_classic_partition?(PARTITION, src, URL), "automatic slot replacement")
close_document(other)
r = next_document("profile/other/frame", 45)
verify_cache(wk_cached_classic?(r, src, URL) == enabled, "before eviction")
wk_clear_script_cache()
verify_cache(!wk_cached_classic?(r, src, URL), "after eviction")
verify_cache(js_run_script(src, URL) == ~46.0, "recheck on execution")
wk_clear_script_cache()
verify_cache(js_run_script("nextValue()") == ~47.0, "live link after eviction")
close_document(r)
<< "PASS default cache enabled=[enabled] worker submissions=[workers]"

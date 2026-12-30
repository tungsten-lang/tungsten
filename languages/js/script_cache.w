# Explicit handles are preferred when the host manages page-cache lifetime.
# The automatic path has one slot on the serialized JS execution thread.
# Workers can prepare a candidate, but never inspect this slot or a realm.
WK_SCRIPT_CACHE_ON = Env.get("BLADE_JS_SCRIPT_CACHE", "1") == "1"
WK_SCRIPT_SLOT = [nil]
WK_SCRIPT_MIN = 2097152
WK_SCRIPT_MAX = 4194304
# A small source can still expand into a very large retained graph.
# Bound the two dominant groups independently, also for explicit handles.
WK_SCRIPT_MAX_NODES = 1250000
WK_SCRIPT_MAX_RECORDS = 524288

-> wk_auto_image?(src)
  WK_SCRIPT_CACHE_ON && JS_NATIVE_HEAP && src.size >= WK_SCRIPT_MIN && src.size <= WK_SCRIPT_MAX

-> wk_script_cache(realm, src, create)
  return nil if !WK_SCRIPT_CACHE_ON || realm == nil || realm.script_link != nil
  cache = realm.script_cache
  if cache == nil
    return nil if !wk_auto_image?(src)
    partition = realm.jit_cache_partition
    cache = WK_SCRIPT_SLOT[0]
    if cache == nil || cache.partition != partition
      return nil if !create
      cache = JsScriptCache.new(partition)
      return nil if !cache.accepts?(realm, src)
      WK_SCRIPT_SLOT[0] = cache
      return cache
  cache.accepts?(realm, src) ? cache : nil

# One renderer-owned classic script per cache. The owner keeps this handle
# across navigations, never the realm's link. Dropping the handle or clear()
# releases the cache root without invalidating executing scripts.
+ JsScriptCache
  ro :partition, :hits, :published

  -> new(@partition, @min_bytes = WK_SCRIPT_MIN)
    @hits = 0
    @published = 0
    clear()

  -> clear
    @analysis = nil
    nil

  -> accepts?(realm, src)
    realm.script_link == nil && accepts_partition?(realm.jit_cache_partition, src)

  -> accepts_partition?(partition, src)
    return false if !WK_SCRIPT_CACHE_ON || src.size < @min_bytes || src.size > WK_SCRIPT_MAX
    return false if !@partition.is_a?(String) || @partition.size == 0 || @partition.size > 1024 || partition != @partition
    return false if !JS_NATIVE_HEAP || !JS_GC_ON[0] || JS_TRACE_ON[0] || JSU_ON[0] || WK_LAZY_BODIES[0]
    WK_PARSE_CACHE_HOOK[0] == nil && WK_PARSE_CACHE_HOOK[1] == nil

  # Compare all bytes. This in-process cache cannot outlive its parser,
  # layout ABI or executable. Source locations belong to stack traces.
  -> matches?(src, url)
    a = @analysis
    a != nil && @features == JS_NON_SAFARI_FEATURES[0] && @proposals == JS_UNSHIPPED_PROPOSALS[0] && a.url == url && a.line0 == JS_SCRIPT_AT[0] && a.col0 == JS_SCRIPT_AT[1] && a.src == src

  -> link(realm, src, url)
    return nil if !accepts?(realm, src) || !matches?(src, url)
    realm.script_link = JsScriptLink.new(@analysis)
    @hits += 1
    @analysis

  -> publish(realm, an, refs)
    return nil if refs == nil || an.needs_realm || !accepts?(realm, an.src)
    return nil if refs.size + an.bind_count + an.scope_count + an.funcs.size > WK_SCRIPT_MAX_RECORDS
    # Direct eval can extend surrounding scopes. A failed early error
    # check must run in its usual order, with no partial publication.
    an.funcs.each ->(f)
      return nil if f.dynamic || f.unsupported0 != nil
    # Complete the layout-only access plans once, then seal the entire
    # graph in one operation. No walk or clone of the syntax tree.
    i = 0
    while i < refs.size
      ref = refs[i] ## JaRef
      wk_ref_fill(ref, ref.scope.func)
      i += 1
    # The analyser also synthesizes class constructors and field bodies.
    an.funcs.each ->(f) f.node.image_entry = an.program.image_entry
    an.image = an.program.image_entry
    an.image.seal()
    realm.script_link = JsScriptLink.new(an)
    @features = JS_NON_SAFARI_FEATURES[0]
    @proposals = JS_UNSHIPPED_PROPOSALS[0]
    @analysis = an
    @published += 1
    nil

# All parser nodes in the same candidate share this single token. It
# never stores a realm, including when a candidate proves ineligible.
+ JsScriptSeal
  ro :sealed

  -> new
    @sealed = false

  -> seal
    @sealed = true

  -> link
    link = JS_REALM[0].script_link
    raise "Wrong realm for script image" if link == nil || link.analysis.image != self
    link

+ JsScriptLink
  ro :analysis, :codes, :vms, :calls, :sites, :loops, :memos

  -> new(@analysis)
    n = @analysis.funcs.size
    @codes = Array.new(n, nil)
    @vms = Array.new(n, nil)
    @calls = Array.new(n, 0)
    @sites = {}
    @loops = {}
    @memos = {}

# Owner-thread preflight before scheduling speculative worker parsing.
# wk_run always rechecks the key, even if the worker was skipped.
-> wk_cached_classic?(realm, src, url)
  cache = wk_script_cache(realm, src, false)
  cache != nil && cache.matches?(src, url)

# The document scanner can run before a realm exists. Only the automatic
# slot can be queried then, with the verified document partition. A hit
# can suppress speculation but never authorizes execution or installs a link.
-> wk_cached_classic_partition?(partition, src, url)
  cache = WK_SCRIPT_SLOT[0]
  cache != nil && cache.accepts_partition?(partition, src) && cache.matches?(src, url)

# Called by the owner on memory pressure. Already linked realms keep
# their own references until their last live closures are gone.
-> wk_clear_script_cache
  WK_SCRIPT_SLOT[0] = nil
  nil

# Source positions of calls, for uncaught errors.
#
# Lowering records a line and column on every call that can raise
# (`:src_line`, `:src_col`; stamp_call_sites in lowering/pass_registry.w). The
# emitter writes them after the call as `!w.at !{i32 LINE, i32 COLUMN}`
# (call_site_suffix in emitter/analysis.w). Cinder turns those into a table of
# return addresses (bits/tungsten-cinder/lib/ll_sites.w), which the runtime
# reads when nothing caught an error (core/runtime/exceptions_io.w). The
# program itself does nothing for it.
#
# Only the program's own functions carry them, so an error raised inside core
# is reported at the program's call into core. Release builds have none.

-> call_sites_first(func)
  blocks = func[:blocks]
  bi = 0
  while bi < blocks.size()
    instrs = blocks[bi][:instructions]
    ii = 0
    while ii < instrs.size()
      if wire_kind(instrs[ii]) in (:call_direct_i64 :call_direct_void :call_method_i64) && wire_get(instrs[ii], :src_line) != nil
        return instrs[ii]
      ii += 1
    bi += 1
  nil

# Choose the functions that carry positions. Two functions with the same body
# are compiled once, and one table row cannot say which of them ran: a marker
# with the first position keeps them apart in content_hash_pass, and
# call_sites_hashed takes it out again.
-> call_sites_prepare(mod)
  marked = []
  functions = mod[:functions]
  i = 0
  while i < functions.size()
    func = functions[i]
    i += 1
    next if func[:embedded_ll] != nil || func[:embedded_asm] != nil || func[:source_path] == nil || core_source_path?(func[:source_path])
    func[:call_sites] = true
    first = call_sites_first(func)
    next if first == nil
    blocks = func[:blocks]
    instrs = blocks[blocks.size() - 1][:instructions]
    instrs.push(wire_make_call_loc_set_col(wire_get(first, :src_col), 0, func[:source_path], wire_get(first, :src_line), nil))
    marked.push(instrs)
  marked

-> call_sites_hashed(marked)
  i = 0
  while i < marked.size()
    marked[i].pop()
    i += 1
  nil

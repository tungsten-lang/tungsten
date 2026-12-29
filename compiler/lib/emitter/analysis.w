# Emitter analysis — declarations, metadata, call contracts, and cache policy.

emitter_direct_export_state = {map: nil, worker_tls: false}

-> resolve_direct_export_callee(name, args, arg_types, ret_llvm_type = nil)
  m = emitter_direct_export_state[:map]
  if m == nil || name == nil || ret_llvm_type != nil
    return name
  entry = m[name]
  if entry == nil || args == nil || wire_sequence_size(args) != entry[:arity]
    return name
  if arg_types != nil
    ti = 0
    nt = wire_sequence_size(arg_types)
    while ti < nt
      aty = wire_sequence_get(arg_types, ti)
      if aty != nil && aty != "" && aty != "i64"
        return name
      ti += 1
  entry[:fn_name]

-> small_inlinehint_body?(f)
  if f[:blocks] == nil || f[:embedded_ll] != nil || f[:embedded_asm] != nil || f[:is_toplevel] == true || f[:name] == "main"
    return false
  total = 0
  bi = 0
  while bi < f[:blocks].size()
    total += f[:blocks][bi][:instructions].size()
    if total > 32
      return false
    bi += 1
  true

-> custom_function_attr_suffix(f, attr_text = "")
  has_noinline = attr_text != nil && attr_text.index(" noinline") != nil
  if f[:cold] == true
    return has_noinline ? " cold" : " cold noinline"
  if f[:noinline] == true
    return has_noinline ? "" : " noinline"
  if f[:alwaysinline] == true
    return " alwaysinline"
  if f[:inlinehint] == true
    return " inlinehint"
  if (f[:export_symbol] != nil || f[:raw_view_method] == true) && small_inlinehint_body?(f)
    return " inlinehint"
  if f[:is_toplevel] == true && f[:blocks] != nil && f[:blocks].size() > 2000
    return has_noinline ? " optnone" : " noinline optnone"
  ""

-> filter_runtime_decls(decls, used_fns, embedded_ir, exported_syms = nil)
  lines = decls.split("\n")
  nlines = lines.size()
  out = StringBuffer(decls.size())
  i = 0
  while i < nlines
    line = lines[i]
    if line != ""
      name = runtime_decl_name(line)
      if name != nil && (exported_syms == nil || exported_syms[name] != true) && (used_fns[name] == true || embedded_ir_calls?(embedded_ir, name))
        out << line
        out << "\n"
    i += 1
  out.to_s()

# An `ll <<~IR` body is opaque to the WIRE-instruction scan that builds
# used_fns, so the externs it calls survived only when ordinary code happened
# to reference them too: core/numeric/big_int.w's __bigint_isqrt_u128 calls
# `@sqrt` and rode on the Math.sqrt fast path's declaration until that path
# started emitting `@llvm.sqrt.f64` instead. A declaration the embedded text
# actually calls is kept on its own evidence.
-> embedded_ir_calls?(embedded_ir, name)
  if embedded_ir == nil || embedded_ir == ""
    return false
  embedded_ir.index("@" + name + "(") != nil

-> function_attr_text(frame_pointers, host_fn_attrs, preserve_debug_frames = false)
  out = StringBuffer(160)
  out << "nounwind"
  if host_fn_attrs != nil && host_fn_attrs != ""
    out << " "
    out << host_fn_attrs
  if frame_pointers
    # `nounwind` lets LLVM drop unwind tables, so emitted fns get no
    # .eh_frame CFI — fine on macOS (backtrace() walks frame pointers) but
    # fatal on Linux, where glibc's backtrace()/_Unwind_Backtrace can only
    # step through frames that carry CFI. Without it the unwind dies at the
    # first Tungsten frame and outer fn-meta frames never show. `uwtable`
    # forces async unwind tables (matching clang's Linux default) so
    # --frame-pointers yields a full backtrace on both platforms.
    out << " uwtable \"frame-pointer\"=\"all\""
  if preserve_debug_frames
    out << " noinline \"disable-tail-calls\"=\"true\""
  out.to_s()

-> function_attr_group_id(attr_groups, attr_text)
  ids = attr_groups[:ids]
  existing = ids[attr_text]
  if existing != nil
    return existing
  texts = attr_groups[:texts]
  id = texts.size()
  ids[attr_text] = id
  texts.push(attr_text)
  id

-> emit_function_attr_groups(attr_groups)
  texts = attr_groups[:texts]
  if texts == nil
    return ""
  ntexts = texts.size()
  if ntexts == 0
    return ""
  out = StringBuffer(ntexts * 180 + 16)
  out << "\n"
  i = 0
  while i < ntexts
    out << "attributes #"
    out << i.to_s()
    out << " = { "
    out << texts[i]
    out << " }\n"
    i += 1
  out.to_s()

-> call_prefix(inst)
  prefix = "call"
  if wire_get(inst, :src_line) != nil
    prefix = "notail call"
  cc = wire_get(inst, :call_conv)
  if cc != nil && cc != ""
    prefix = prefix + " " + cc
  prefix

# The source position of a call in one of the program's own functions, for
# uncaught errors (see compiler/lib/call_sites.w): emit_function passes :rows
# as `sites` for those.
-> call_site_suffix(inst, sites)
  if sites != :rows
    return ""
  line = wire_get(inst, :src_line)
  if line == nil || line <= 0
    return ""
  col = wire_get(inst, :src_col)
  if col == nil
    return ", !w.at !{i32 " + line.to_s() + ", i32 0}"
  path = call_site_other_file(col)
  if path == nil
    return ", !w.at !{i32 " + line.to_s() + ", i32 " + (col & 0xFFFF).to_s() + "}"
  path = path.replace("\\", "\\5C").replace("\"", "\\22")
  ", !w.at !{i32 " + line.to_s() + ", i32 " + (col & 0xFFFF).to_s() + ", !\"" + path + "\"}"

-> range_metadata_suffix(inst, llvm_type)
  low = wire_get(inst, :range_low)
  high = wire_get(inst, :range_high)
  if low == nil || high == nil
    return ""
  ", !range !{" + llvm_type + " " + low.to_s() + ", " + llvm_type + " " + high.to_s() + "}"

# TBAA (type-based alias analysis) tags for typed-array access. The WArray
# header (start/size/slots-ptr) and the element data occupy disjoint memory —
# no byte is ever accessed as both — so tagging header loads and element
# loads/stores with distinct sibling TBAA types lets LLVM's LICM hoist the
# invariant header derefs (slots ptr @+16, start @+4) out of a hot loop that
# only reads/writes elements. This is sound even when the array is grown
# inside the loop: `push`/`unshift`/`clear` realloc via a runtime CALL, which
# is a memory barrier LICM will not hoist across, and any inline header store
# is untagged (may-alias-all), so the header load stays pinned exactly where a
# realloc could move slots/start. Node definitions are emitted once per module
# in emit_artifact (tbaa_metadata_defs()). IDs are high to avoid colliding with
# LLVM's auto-numbering of inline (!range) metadata.
-> tbaa_header_suffix()
  ", !tbaa !31416"
-> tbaa_elem_suffix()
  ", !tbaa !31417"
# Object instance-variable slots (WObject payload @ +8 + offset*8) are a distinct
# memory kind from array headers and array element data — an object and an array
# are always separate allocations, so an ivar load never aliases an array store.
# A dedicated TBAA type lets LICM/GVN hoist a `self.field` read across an array
# element store in the same loop (e.g. `arr[i] = self.base + i`). Field-vs-field
# is left may-alias (one scalar tag), which is all we need. `- data` view-field
# access stays UNTAGGED (may-alias-all) so a field reinterpreted through a view is
# never split into two disjoint types.
-> tbaa_ivar_suffix()
  ", !tbaa !31421"
# ebits (element type/width, header byte @+1) is fixed at allocation and never
# changes for an array's lifetime — unlike start/size/slots which realloc moves.
# So an ebits load is genuinely invariant: !invariant.load lets LLVM hoist the
# poly-array kind check out of a hot loop (and even across calls), collapsing
# per-access dispatch on an untyped receiver to a single check.
-> invariant_load_suffix()
  ", !invariant.load !31419"
-> tbaa_metadata_defs()
  o = StringBuffer(256)
  o << "\n!31414 = !{!\"tungsten_tbaa_root\"}\n"
  o << "!31415 = !{!\"warray_data\", !31414}\n"
  o << "!31418 = !{!\"warray_header\", !31414}\n"
  o << "!31416 = !{!31418, !31418, i64 0}\n"
  o << "!31417 = !{!31415, !31415, i64 0}\n"
  o << "!31419 = !{}\n"
  o << "!31420 = !{!\"object_field\", !31414}\n"
  o << "!31421 = !{!31420, !31420, i64 0}\n"
  # Guarded-i48 branch weights: the runtime/bigint arm is the exception.
  # LLVM uses these for block layout (cold code sinks out of the loop
  # body) and register allocation (spills move into the cold block); the
  # CPU's dynamic predictor is unaffected, so a bigint-phase accumulator
  # that takes the "unlikely" arm every pass pays nothing extra.
  o << "!31411 = !{!\"branch_weights\", i32 2000, i32 1}\n"
  o << "!31412 = !{!\"branch_weights\", i32 1, i32 2000}\n"
  o.to_s()

# Per-loop latch metadata (lowering stamps the latch :br):
#   novec:true   — loop-vectorizer opt-out for masked-index while loops
#                  (lowering/analysis.w loop_masked_array_index?)
#   unroll_count — `llvm.loop.unroll.count N` for carry-intrinsic loops
#                  (lowering/analysis.w loop_has_carry_intrinsic?); the
#                  carry flag spills across the back-edge (llvm.org
#                  #74493) and LLVM won't unroll these on its own —
#                  unrolling amortizes the spill (+25% for multi-limb add,
#                  +8% for multiply-accumulate on Apple M5). Vectorization stays
#                  ENABLED for these: novec measured neutral-to-harmful.
# Each marked latch gets its OWN distinct self-referential !llvm.loop node:
# LLVM uses the node as the loop's identity, and sharing one node across loops
# measurably degrades the unroller's output (6.7B vs 8.5B ops/s on the masked
# reduce). IDs run upward from 31423, above the fixed TBAA block; allocation
# follows render order, which is deterministic, so stage identity holds. The
# state is a top-level container mutated in place (rebinding a top-level name
# from a function shadows instead of writing through — see detect_target_memo).
novec_md_state = {kinds: [], refs: {}}

-> latch_loop_md_ref(kind, unroll_count = 0)
  ks = novec_md_state[:kinds]
  k = ks.size()
  ks.push([kind, unroll_count])
  (31423 + k * 2).to_s()

-> latch_loop_md_ref_for(inst, kind, unroll_count = 0)
  cached = novec_md_state[:refs][inst]
  if cached != nil
    return cached
  latch_loop_md_ref(kind, unroll_count)

# One shared novec tuple plus a distinct loop node and, when applicable, an
# unroll-count tuple per marked latch. Per-loop tuples allow different tuning
# counts in one emitter process without sharing loop identity. Rendered AFTER
# all functions (emit_artifact's final concat), so the list is final. Emits
# nothing when no loop was marked.
-> novec_loop_md_defs()
  ks = novec_md_state[:kinds]
  n = ks.size()
  if n == 0
    return ""
  o = StringBuffer(64)
  any_novec = false
  i = 0
  while i < n
    kind = ks[i][0]
    if kind == :novec || kind == :both
      any_novec = true
    i += 1
  if any_novec
    o << "!31422 = !{!\"llvm.loop.vectorize.enable\", i1 false}\n"
  i = 0
  while i < n
    entry = ks[i]
    kind = entry[0]
    unroll_count = entry[1]
    id = (31423 + i * 2).to_s()
    unroll_id = (31424 + i * 2).to_s()
    if kind == :both
      o << "!" + unroll_id + " = !{!\"llvm.loop.unroll.count\", i32 " + unroll_count.to_s() + "}\n"
      o << "!" + id + " = distinct !{!" + id + ", !31422, !" + unroll_id + "}\n"
    elsif kind == :unroll
      o << "!" + unroll_id + " = !{!\"llvm.loop.unroll.count\", i32 " + unroll_count.to_s() + "}\n"
      o << "!" + id + " = distinct !{!" + id + ", !" + unroll_id + "}\n"
    else
      o << "!" + id + " = distinct !{!" + id + ", !31422}\n"
    i += 1
  o.to_s()

# Scoped no-alias metadata for fused elementwise workers (lowering stamps the
# loop's source loads / output store with per-function ewscope:<0, 1, ...> —
# see fuse_ew_emit_range_loop). The output is the site's fresh malloc, provably
# disjoint from every source, but TBAA can't express it (all elements are
# warray_data), so without this -O3 versions the loop behind per-source
# runtime overlap checks. Scope IDs are FIXED per intra-function index k (just
# like alias_scope_md_defs below): scoped-noalias is intra-function and LLVM's
# inliner clones callee scopes, so functions share !299999 / !(300000+2k) /
# !(300001+2k) and stay cache-safe, parallel-render-safe, and stage-identical.
-> ewscope_store_suffix(inst)
  sid = wire_get(inst, :ewscope)
  if sid == nil
    return ""
  ", !alias.scope !" + (300001 + sid * 2).to_s()

-> ewscope_load_suffix(inst)
  sid = wire_get(inst, :ewscope)
  if sid == nil
    return ""
  ", !noalias !" + (300001 + sid * 2).to_s()

-> ewscope_md_defs(nsites = 0)
  if nsites == nil || nsites <= 0
    return ""
  o = StringBuffer(96)
  o << "!299999 = distinct !{!299999, !\"tungsten.fusedew\"}\n"
  i = 0
  while i < nsites
    scope_id = (300000 + i * 2).to_s()
    list_id = (300001 + i * 2).to_s()
    o << "!" + scope_id + " = distinct !{!" + scope_id + ", !299999}\n"
    o << "!" + list_id + " = !{!" + scope_id + "}\n"
    i += 1
  o.to_s()

# Per-array alias scopes (lowering stamps subscript gets/sets and the
# array_load/store_u64 intrinsics on a typed-signature fn's array params with
# ascope:<slot> — see alias_scope_slots / stamp_alias_scope). The scope ids
# are FIXED, not per function: scoped-noalias reasoning is intra-function
# (the inliner clones a callee's scopes into fresh ones), so slot k of every
# function can share one scope node. That keeps the text independent of
# function order — cache-safe, parallel-render-safe, stage-identical. Domain
# !3000000; scope k !3000001+k; its list !3000041+k (the access is INSIDE
# scope k) and the noalias list !3000081+k (every other slot's scope).
alias_scope_max_slots = 32

-> alias_scope_suffix(inst)
  slot = wire_get(inst, :ascope)
  if slot == nil
    return ""
  ", !alias.scope !" + (3000041 + slot).to_s() + ", !noalias !" + (3000081 + slot).to_s()

-> alias_scope_md_defs(nslots = alias_scope_max_slots)
  if nslots == nil || nslots <= 0
    return ""
  if nslots < 2
    nslots = 2
  if nslots > alias_scope_max_slots
    nslots = alias_scope_max_slots
  o = StringBuffer(256)
  o << "!3000000 = distinct !{!3000000, !\"tungsten.params\"}\n"
  k = 0
  while k < nslots
    sk = (3000001 + k).to_s()
    o << "!" + sk + " = distinct !{!" + sk + ", !3000000}\n"
    k += 1
  k = 0
  while k < nslots
    o << "!" + (3000041 + k).to_s() + " = !{!" + (3000001 + k).to_s() + "}\n"
    o << "!" + (3000081 + k).to_s() + " = !{"
    j = 0
    first = true
    while j < nslots
      if j != k
        if !first
          o << ", "
        o << "!" + (3000001 + j).to_s()
        first = false
      j += 1
    o << "}\n"
    k += 1
  o.to_s()

# Process-local rendered-function cache. Lowered Core functions attached from
# the incremental cache are immutable, but release `compile-batch` used to
# render the same bodies into LLVM text for every entry program. Keep the
# complete module monolithic for FullLTO and reuse only the per-function text.
#
# Functions that allocate render-order metadata ids deliberately bypass this
# cache: their text depends on the functions emitted before them. Debug builds
# also bypass it so source backtrace/call-site emission stays on the simplest
# possible path. Raw string-pointer dependencies are captured on a miss and
# replayed on a hit before emit_string_constants runs.
function_emit_cache_state = {
  entries: {},
  persistent_dir: nil,
  persistent_identity: nil,
  hits: 0,
  misses: 0,
  bypasses: 0
}

-> function_emit_cache_configure_persistent(dir, identity)
  function_emit_cache_state[:persistent_dir] = dir
  function_emit_cache_state[:persistent_identity] = identity
  nil

-> function_emit_disk_cache_enabled?
  function_emit_cache_state[:persistent_dir] != nil && function_emit_cache_state[:persistent_identity] != nil && env("TUNGSTEN_FUNCTION_EMIT_DISK_CACHE") != "0" && runtime_identity() == "compiled-runtime"

-> function_emit_cache_persistent_path(key)
  if !function_emit_disk_cache_enabled?
    return nil
  function_emit_cache_state[:persistent_dir] + "/core-render-v1-" + function_emit_cache_state[:persistent_identity] + "-" + wyhash64_hex_string(key) + ".twc"

-> function_emit_cache_persistent_valid?(entry, key)
  if type(entry) != "Hash" || entry[:version] != "core-render-v1" || entry[:key] != key || type(entry[:functions]) != "Hash"
    return false
  fns = entry[:functions]
  names = fns.keys()
  nnames = names.size()
  i = 0
  while i < nnames
    name = names[i]
    item = fns[name]
    if type(name) != "String" || type(item) != "Hash"
      return false
    ptr_ids = item[:ptr_ids]
    if item[:name] != name || type(item[:text]) != "String" || type(ptr_ids) != "Array"
      return false
    npids = ptr_ids.size()
    j = 0
    while j < npids
      pid = ptr_ids[j]
      if type(pid) != "Int" || pid < 0
        return false
      j += 1
    i += 1
  true

-> function_emit_cache_load_persistent(key)
  path = function_emit_cache_persistent_path(key)
  if path == nil
    return nil
  entry = ccall("w_core_cache_read", path)
  if function_emit_cache_persistent_valid?(entry, key)
    return entry
  nil

-> function_emit_cache_publish(bucket)
  if bucket == nil || bucket[:dirty] != true || !function_emit_disk_cache_enabled?
    return nil
  entry = {
    version: "core-render-v1",
    key: bucket[:key],
    functions: bucket[:functions]
  }
  if ccall("w_core_cache_write", function_emit_cache_persistent_path(bucket[:key]), entry) == true
    bucket[:persistent_status] = :stored
    bucket[:dirty] = false
  else
    bucket[:persistent_status] = :store_failed
  nil

-> function_emit_cache_field(value)
  text = value == nil ? "" : value.to_s()
  text.size().to_s() + ":" + text

-> function_emit_cache_module_key(mod, frame_pointers, host_fn_attrs, arm64_target, windows_target, preserve_debug_frames, fp_flags, emit_blockaddress_sites = false)
  out = StringBuffer(256)
  out << "rendered-core-function-v7"
  out << "-worker-tls" if emitter_direct_export_state[:worker_tls]
  fields = [
    mod[:incremental_core_cache_key],
    mod[:llvm_datalayout],
    mod[:llvm_triple],
    host_fn_attrs,
    frame_pointers,
    arm64_target,
    windows_target,
    preserve_debug_frames,
    mod[:no_static_slab] == true,
    fp_flags,
    emit_blockaddress_sites,
    mod[:enhanced_stacktraces] != false,
    env("TUNGSTEN_CONST_ARRAY_LIT_POOL") != "0"
  ]
  nfields = fields.size()
  i = 0
  while i < nfields
    out << function_emit_cache_field(fields[i])
    i += 1
  out.to_s()

-> function_emit_cache_bucket(mod, frame_pointers, host_fn_attrs, arm64_target, windows_target, preserve_debug_frames, fp_flags, emit_blockaddress_sites = false)
  key = function_emit_cache_module_key(mod, frame_pointers, host_fn_attrs, arm64_target, windows_target, preserve_debug_frames, fp_flags, emit_blockaddress_sites)
  function_emit_cache_bucket_for_key(key, :core, nil)

-> function_emit_cache_bucket_for_key(key, scope, library_paths)
  bucket = function_emit_cache_state[:entries][key]
  if bucket == nil || bucket[:key] != key
    functions = {}
    persistent_status = :disabled
    if function_emit_disk_cache_enabled?
      persistent = function_emit_cache_load_persistent(key)
      if persistent != nil
        functions = persistent[:functions]
        persistent_status = :hit
      else
        persistent_status = :miss
    bucket = {key: key, scope: scope, library_paths: library_paths, functions: functions, dirty: false, persistent_status: persistent_status}
    function_emit_cache_state[:entries][key] = bucket
  elsif bucket[:persistent_status] != :stored
    bucket[:persistent_status] = :memory
  bucket[:scope] = scope
  bucket[:library_paths] = library_paths
  bucket

-> function_emit_cache_strings_digest(mod, count)
  if count == nil || count < 0 || count > mod[:strings].size()
    return nil
  out = StringBuffer(count * 12)
  i = 0
  while i < count
    out << function_emit_cache_field(mod[:strings][i][:text])
    i += 1
  wyhash64_hex_string(out.to_s())

# Lowering's library boundary precedes optimization. Inlining and later
# transformations can introduce references beyond that prefix into a cached
# library body. Its emitted slab offsets depend on every preceding string,
# including those between the old boundary and the last referenced id.
-> function_emit_library_string_count(mod, paths, count)
  return nil if count == nil || count < 0 || count > mod[:strings].size()
  fi = 0
  while fi < mod[:functions].size()
    func = mod[:functions][fi]
    if paths[func[:source_path]] == true && func[:is_toplevel] != true && func[:name] != "main"
      bi = 0
      while bi < func[:blocks].size()
        instrs = func[:blocks][bi][:instructions]
        ii = 0
        while ii < instrs.size()
          inst = instrs[ii]
          op = wire_kind(inst)
          field = nil
          if op in (:string_i64 :symbol_i64 :bigint_literal_i64 :const_uuid :const_ipv6)
            field = :string_id
          elsif op in (:ivar_get :ivar_set :register_unit)
            field = :str_id
          elsif op in (:class_new :builtin_class_init)
            field = :name_str_id
          elsif op in (:class_add_method :class_add_static_method)
            field = :method_str_id
          elsif op == :class_add_ivar
            field = :ivar_str_id
          elsif op == :call_loc_set_col
            field = :file_str_id
          if field != nil
            sid = wire_get(inst, field)
            count = sid + 1 if sid != nil && sid >= count
          elsif op == :switch_i64
            cases = wire_get(inst, :cases)
            ci = 0
            while cases != nil && ci < wire_sequence_size(cases)
              sid = wire_sequence_get(cases, ci)[:string_id]
              count = sid + 1 if sid != nil && sid >= count
              ci += 1
          ii += 1
        bi += 1
    fi += 1
  count

-> function_emit_library_cache_bucket(mod, frame_pointers, host_fn_attrs, arm64_target, windows_target, preserve_debug_frames, fp_flags, emit_blockaddress_sites = false)
  paths = mod[:library_reachability_paths]
  if paths == nil || paths.size() == 0 || env("TUNGSTEN_LIBRARY_FUNCTION_EMIT_CACHE") == "0"
    return nil
  string_count = mod[:incremental_library_cache_compact_string_count]
  if string_count == nil
    string_count = mod[:incremental_library_cache_string_count]
  string_count = function_emit_library_string_count(mod, paths, string_count)
  strings_digest = function_emit_cache_strings_digest(mod, string_count)
  if string_count == nil || string_count == 0 || strings_digest == nil
    return nil
  out = StringBuffer(320)
  out << "rendered-library-function-v7"
  out << function_emit_cache_field(function_emit_cache_module_key(mod, frame_pointers, host_fn_attrs, arm64_target, windows_target, preserve_debug_frames, fp_flags, emit_blockaddress_sites))
  out << function_emit_cache_field(mod[:incremental_library_cache_key])
  out << function_emit_cache_field(string_count)
  out << function_emit_cache_field(strings_digest)
  function_emit_cache_bucket_for_key(out.to_s(), :library, paths)

-> function_emit_cache_candidate?(f, bucket)
  # Custom inline/cold/export bodies carry their own attribute group, whose
  # numeric id is interned at emit time; also bypass when direct export
  # call-rewriting is active in this module.
  if f[:noinline] == true || f[:inlinehint] == true || f[:alwaysinline] == true || f[:cold] == true || f[:export_symbol] != nil || f[:raw_view_method] == true
    return false
  if emitter_direct_export_state[:map] != nil && emitter_direct_export_state[:map].size() > 0
    return false
  if bucket[:scope] == :core
    return (f[:incremental_core_frozen] == true || f[:incremental_core_candidate] == true) && f[:name] != "main"
  if bucket[:scope] == :library
    paths = bucket[:library_paths]
    return paths != nil && paths[f[:source_path]] == true && f[:is_toplevel] != true && f[:name] != "main"
  false

-> function_emit_cache_select_bucket(f, core_bucket, library_bucket)
  if core_bucket != nil && function_emit_cache_candidate?(f, core_bucket)
    return core_bucket
  if library_bucket != nil && function_emit_cache_candidate?(f, library_bucket)
    return library_bucket
  nil

# A caller in a recursive group can retain its content hash while a
# callee's compact symbol changes. Compare the final bindings in order,
# alongside the module-local dispatch slots embedded in rendered LLVM.
# Both the module prescan and single-function emitter use this encoding.
-> function_emit_cache_record(layout, inst, kid)
  case kid
  when WIRE_KIND_CALL_METHOD_I64
    layout = StringBuffer(64) if layout == nil
    layout << "i" << wire_get(inst, :ic_id).to_s() << ","
    devirt = wire_get(inst, :devirt_fn)
    ctor = wire_get(inst, :construct_fn)
    layout << "d" << function_emit_cache_field(devirt) if devirt != nil
    layout << "c" << function_emit_cache_field(ctor) if ctor != nil
  when WIRE_KIND_CALL_DIRECT_I64, WIRE_KIND_CALL_DIRECT_VOID, WIRE_KIND_CALL_DIRECT_PTR, WIRE_KIND_CALL_DIRECT_I128, WIRE_KIND_CALL_DIRECT_I64_PTR1, WIRE_KIND_CALL_DIRECT_VOID_PTR1
    layout = StringBuffer(64) if layout == nil
    layout << "f" << function_emit_cache_field(wire_get(inst, :name))
    cc = wire_get(inst, :call_conv)
    layout << "a" << function_emit_cache_field(cc) if cc != nil
  when WIRE_KIND_FN_ADDR_I64
    layout = StringBuffer(64) if layout == nil
    layout << "p" << function_emit_cache_field(wire_get(inst, :name))
  when WIRE_KIND_CLOSURE_NEW, WIRE_KIND_MEMO_CALL0_I64, WIRE_KIND_MEMO_CALL1_I64, WIRE_KIND_MEMO_CALL2_I64, WIRE_KIND_CLASS_ADD_METHOD, WIRE_KIND_CLASS_ADD_STATIC_METHOD
    layout = StringBuffer(64) if layout == nil
    layout << "r" << function_emit_cache_field(wire_get(inst, :fn_name))
  when WIRE_KIND_LOAD_MEMO_PTR, WIRE_KIND_STORE_MEMO_PTR
    layout = StringBuffer(64) if layout == nil
    layout << "g" << function_emit_cache_field(wire_get(inst, :global))
  layout

-> function_emit_cache_layout(f)
  layout = nil
  blocks = f[:blocks]
  bi = 0
  while bi < blocks.size()
    instructions = blocks[bi][:instructions]
    ii = 0
    while ii < instructions.size()
      inst = instructions[ii]
      kid = ccall_nobox("w_wire_kind_extern", inst) ## i64
      layout = function_emit_cache_record(layout, inst, kid)
      ii += 1
    bi += 1
  layout != nil ? layout.to_s() : ""

-> function_emit_cache_safe?(f)
  blocks = f[:blocks]
  nblocks = blocks.size()
  bi = 0
  while bi < nblocks
    instrs = blocks[bi][:instructions]
    ninstrs = instrs.size()
    ii = 0
    while ii < ninstrs
      inst = instrs[ii]
      if wire_kind(inst) == :br
        unroll_count = wire_get(inst, :unroll_count)
        if wire_get(inst, :novec) == true || (unroll_count != nil && unroll_count > 0)
          return false
      ii += 1
    bi += 1
  true

-> function_emit_cache_merge_ptr_ids(used_ptr_ids, ptr_ids)
  n = ptr_ids.size()
  i = 0
  while i < n
    used_ptr_ids[ptr_ids[i]] = true
    i += 1
  nil
-> emit_function_with_cache(f, string_wvs, slab_info, used_ptr_ids, frame_pointers, host_fn_attrs, attr_groups, arm64_target, windows_target, preserve_debug_frames, cache_bucket, emit_blockaddress_sites = false)
  if cache_bucket == nil || !function_emit_cache_candidate?(f, cache_bucket)
    function_emit_cache_state[:bypasses] = function_emit_cache_state[:bypasses] + 1
    return emit_function(f, string_wvs, slab_info, used_ptr_ids, frame_pointers, host_fn_attrs, attr_groups, arm64_target, windows_target, preserve_debug_frames, emit_blockaddress_sites)

  # All ordinary functions in one module use the same attribute text. On a
  # cache hit emit_function does not get a chance to intern it, so do that
  # before lookup; the resulting numeric id is identical to an uncached emit.
  if f[:embedded_ll] == nil && f[:embedded_asm] == nil && attr_groups != nil
    function_attr_group_id(attr_groups, function_attr_text(frame_pointers, host_fn_attrs, preserve_debug_frames))

  layout = function_emit_cache_layout(f)
  entry = cache_bucket[:functions][f[:name]]
  if entry != nil && entry[:name] == f[:name] && entry[:layout] == layout
    function_emit_cache_merge_ptr_ids(used_ptr_ids, entry[:ptr_ids])
    function_emit_cache_state[:hits] = function_emit_cache_state[:hits] + 1
    return entry[:text]

  if !function_emit_cache_safe?(f)
    function_emit_cache_state[:bypasses] = function_emit_cache_state[:bypasses] + 1
    return emit_function(f, string_wvs, slab_info, used_ptr_ids, frame_pointers, host_fn_attrs, attr_groups, arm64_target, windows_target, preserve_debug_frames, emit_blockaddress_sites)

  local_ptr_ids = {}
  rendered = emit_function(f, string_wvs, slab_info, local_ptr_ids, frame_pointers, host_fn_attrs, attr_groups, arm64_target, windows_target, preserve_debug_frames, emit_blockaddress_sites)
  ptr_ids = local_ptr_ids.keys()
  function_emit_cache_merge_ptr_ids(used_ptr_ids, ptr_ids)
  cache_bucket[:functions][f[:name]] = {name: f[:name], text: rendered, ptr_ids: ptr_ids, layout: layout}
  cache_bucket[:dirty] = true
  function_emit_cache_state[:misses] = function_emit_cache_state[:misses] + 1
  rendered

-> direct_range_metadata_suffix(llvm_type, low, high)
  ", !range !{" + llvm_type + " " + low.to_s() + ", " + llvm_type + " " + high.to_s() + "}"

-> wvalue_int_range_metadata_suffix(low, high)
  low_bits = (w_tag_int + low) ## i64
  high_bits = (w_tag_int + high) ## i64
  direct_range_metadata_suffix("i64", machine_i64_box(low_bits), machine_i64_box(high_bits))

-> wvalue_bool_range_metadata_suffix()
  direct_range_metadata_suffix("i64", w_false, w_true + 1)

-> wvalue_char_range_metadata_suffix()
  # Char WValues are the 0xFFFC tag with subtype 11 (bits 47..46).
  subtype_span = 70368744177664
  low_bits = (w_tag_char + subtype_span * 3) ## i64
  high_bits = (w_tag_char + subtype_span * 4) ## i64
  direct_range_metadata_suffix("i64", machine_i64_box(low_bits), machine_i64_box(high_bits))

-> wvalue_bool_call?(name)
  name in ("w_bool" "w_eq" "w_neq" "w_eq_lit" "w_neq_lit" "w_lt" "w_gt" "w_lte" "w_gte" "__w_eq_fast" "__w_neq_fast" "__w_eq_lit_fast" "__w_neq_lit_fast" "__w_lt_fast" "__w_gt_fast" "__w_lte_fast" "__w_gte_fast" "__w_eq0_big_fast" "__w_lt0_big_fast" "__w_gt0_big_fast" "__w_lte0_big_fast" "__w_gte0_big_fast" "__w_streq_fast" "__w_streq2_fast" "w_hash_has_key" "__w_file_exists" "__w_write_file" "w_ipv4_in_cidr")

-> known_call_range_metadata_suffix(inst, llvm_type)
  suffix = range_metadata_suffix(inst, llvm_type)
  if suffix != ""
    return suffix
  if llvm_type == "i64"
    name = wire_get(inst, :name)
    if name == "w_truthy"
      return direct_range_metadata_suffix("i64", 0, 2)
    if name == "w_box_char"
      return wvalue_char_range_metadata_suffix()
    if wvalue_bool_call?(name)
      return wvalue_bool_range_metadata_suffix()
  ""

-> w_int_call_with_range(temp, raw, low, high)
  temp + " = call i64 @w_int(i64 " + raw + ")" + wvalue_int_range_metadata_suffix(low, high)

# Lowering sets this bit only for an exact source-class receiver whose own
# method table contains the one-argument target. Native and unknown receivers
# retain the established pointer-plus-count dispatch ABI.
-> scalar_source_one_call?(inst)
  wire_kind(inst) == :call_method_i64 && wire_get(inst, :args) != nil && wire_sequence_size(wire_get(inst, :args)) == 1 && wire_get(inst, :scalar_source_argc1) == true

-> scalar_source_two_call?(inst)
  wire_kind(inst) == :call_method_i64 && wire_get(inst, :args) != nil && wire_sequence_size(wire_get(inst, :args)) == 2 && wire_get(inst, :scalar_source_argc2) == true

-> scalar_source_call?(inst)
  scalar_source_one_call?(inst) || scalar_source_two_call?(inst)

-> sym_idx_get_call?(inst)
  wire_kind(inst) == :call_method_i64 && wire_get(inst, :args) != nil && wire_sequence_size(wire_get(inst, :args)) == 1 && wire_get(inst, :sym_idx_get) == true

-> sym_idx_set_call?(inst)
  wire_kind(inst) == :call_method_i64 && wire_get(inst, :args) != nil && wire_sequence_size(wire_get(inst, :args)) == 2 && wire_get(inst, :sym_idx_set) == true

-> sym_idx_call?(inst)
  sym_idx_get_call?(inst) || sym_idx_set_call?(inst)

fast_builtin_fn_table_0 = {size: "w_fast_size", to_s: "w_fast_to_s", to_i: "__w_fast_to_i", keys: "w_fast_keys", empty: "w_fast_empty", strip: "w_fast_strip", abs: "w_fast_abs"}
fast_builtin_fn_table_1 = {idx_get: "w_fast_idx_get", push: "w_fast_push", has_key: "w_fast_has_key", starts_with: "w_fast_starts_with", ends_with: "w_fast_ends_with", byte_at: "w_fast_byte_at", index: "w_fast_index"}
fast_builtin_fn_table_2 = {idx_set: "w_fast_idx_set", slice2: "w_fast_slice2"}

-> fast_builtin_runtime_fn(inst, argc)
  fb = wire_get(inst, :fast_builtin)
  if fb == nil
    return nil
  if argc == 0
    return fast_builtin_fn_table_0[fb]
  if argc == 1
    return fast_builtin_fn_table_1[fb]
  if argc == 2
    return fast_builtin_fn_table_2[fb]
  nil

-> fast_builtin_call?(inst)
  if wire_kind(inst) != :call_method_i64 || wire_get(inst, :fast_builtin) == nil
    return false
  args = wire_get(inst, :args)
  argc = args != nil ? wire_sequence_size(args) : 0
  fast_builtin_runtime_fn(inst, argc) != nil

# Return the runtime function names that an instruction will reference when rendered.
-> runtime_fns_for_inst(inst, string_wvs = nil)
  op = wire_kind(inst)
  if op == :load_i64 || op == :store_i64 || op == :br || op == :cond_br || op == :ret_i64 || op == :ret_void || op == :alloca_i64 || op == :icmp_i64 || op == :add_i64 || op == :sub_i64 || op == :truthy_inline || op == :nanbox_int || op == :nanunbox_int || op == :nanbox_bool || op == :phi_ssa || op == :scope_push || op == :scope_pop
    return nil
  case op
  when :call_direct_i64, :call_direct_i128, :call_direct_void, :call_direct_ptr
    # w_node_field_store renders as inline slab IR when the offset is a
    # literal, and that IR calls the array-freeze helper directly — the
    # helper never appears as an instruction, so declare it alongside.
    if wire_get(inst, :name) == "w_node_field_store"
      return ["w_node_field_store", "w_ast_freeze_if_array"]
    [wire_get(inst, :name)]
  when :slab_alloc_init
    # The intrinsic's emitted IR calls w_node_alloc (cap-exhausted slow
    # path) and w_ast_freeze_if_array (field freeze pre-pass) as raw
    # strings — neither appears as a :call_direct instruction.
    ["w_node_alloc", "w_ast_freeze_if_array"]
  when :call_direct_i64_ptr1, :call_direct_void_ptr1
    [wire_get(inst, :name)]
  when :bigint_literal_i64
    ["w_bigint_literal_cached"]
  when :call_libm_f64
    # Must name the symbol render_instruction actually emits, or the
    # declaration filter drops the intrinsic's declare.
    [libm_intrinsic_symbol(wire_get(inst, :name))]
  when :call_num_to_f64
    ["w_num_to_f64"]
  when :fptosi_f64_i64
    ["llvm.fptosi.sat.i64.f64"]
  when :fptoui_f64_i64
    ["llvm.fptoui.sat.i64.f64"]
  when :call_loc_set_col
    ["__w_loc_set_col"]
  when :call_reuse_or_new_array
    ["w_array_reuse_or_new_empty"]
  when :call_reuse_or_new_hash
    ["w_hash_reuse_or_new"]
  when :call_reuse_or_new_typed
    ["w_array_reuse_or_new"]
  when :call_fused_out_reuse
    ["w_fused_out_reuse_or_new"]
  when :call_reuse_or_new_strbuf
    ["w_strbuf_reuse_or_new"]
  when :call_reuse_and_drain_or_new_hash
    ["w_hash_reuse_and_drain_or_new"]
  when :call_recycle_or_new_array
    ["w_array_recycle_or_new_empty"]
  when :call_recycle_or_new_hash
    ["w_hash_recycle_or_new"]
  when :call_recycle_or_new_typed
    ["w_array_recycle_or_new"]
  when :call_recycle_or_new_strbuf
    ["w_strbuf_recycle_or_new"]
  when :call_recycle_array
    ["w_array_recycle_public"]
  when :call_recycle_hash
    ["w_hash_recycle"]
  when :call_recycle_typed
    ["w_array_recycle"]
  when :call_recycle_strbuf
    ["w_strbuf_recycle"]
  when :cleanup_push_array
    ["w_cleanup_push", "w_array_recycle_public"]
  when :cleanup_push_hash
    ["w_cleanup_push", "w_hash_recycle"]
  when :cleanup_push_typed
    ["w_cleanup_push", "w_array_recycle"]
  when :cleanup_push_strbuf
    ["w_cleanup_push", "w_strbuf_recycle"]
  when :cleanup_pop
    ["w_cleanup_pop"]

  when :puts_i64
    ["w_puts"]
  when :print_i64
    ["w_print"]
  when :argv_init
    ["w_argv_init"]

  when :string_i64
    ["w_string"]
  when :symbol_i64
    ["w_string", "w_str_to_sym"]
  when :view_load_byte, :view_load_bit
    # Dynamic byte/bit views still produce language Integers directly.
    ["w_int"]
  when :view_load_field, :view_store_field, :view_load_inline_byte, :view_load_inline_elem, :view_store_inline_elem
    # Named fields stay in their declared machine representation; lowering
    # inserts boxing only when the value crosses a WValue boundary.
    []
  when :register_unit
    if string_wvs != nil && string_wvs[wire_get(inst, :str_id)] != nil
      ["w_register_unit_wv"]
    else
      ["w_string", "w_register_unit_wv"]

  when :class_new, :builtin_class_init
    if string_wvs != nil && string_wvs[wire_get(inst, :name_str_id)] != nil
      ["w_class_new_wv"]
    else
      ["w_string", "w_class_new_wv"]
  when :class_add_method
    splat_method = wire_get(inst, :splat_index) != nil && wire_get(inst, :splat_index) >= 0
    range_method = wire_get(inst, :min_arity) != nil && wire_get(inst, :min_arity) < wire_get(inst, :arity)
    add_name = splat_method ? "w_class_add_method_splat_wv" : (range_method ? "w_class_add_method_range_wv" : "w_class_add_method_wv")
    if string_wvs != nil && string_wvs[wire_get(inst, :method_str_id)] != nil
      [add_name]
    else
      ["w_string", add_name]
  when :class_add_static_method
    splat_method = wire_get(inst, :splat_index) != nil && wire_get(inst, :splat_index) >= 0
    range_method = wire_get(inst, :min_arity) != nil && wire_get(inst, :min_arity) < wire_get(inst, :arity)
    add_name = splat_method ? "w_class_add_static_method_splat_wv" : (range_method ? "w_class_add_static_method_range_wv" : "w_class_add_static_method_wv")
    if string_wvs != nil && string_wvs[wire_get(inst, :method_str_id)] != nil
      [add_name]
    else
      ["w_string", add_name]
  when :class_add_ivar
    if string_wvs != nil && string_wvs[wire_get(inst, :ivar_str_id)] != nil
      ["w_class_add_ivar_wv"]
    else
      ["w_string", "w_class_add_ivar_wv"]

  when :ivar_get
    if string_wvs != nil && string_wvs[wire_get(inst, :str_id)] != nil
      ["w_ivar_get_wv"]
    else
      ["w_string", "w_ivar_get_wv"]
  when :ivar_set
    if string_wvs != nil && string_wvs[wire_get(inst, :str_id)] != nil
      ["w_ivar_set_wv"]
    else
      ["w_string", "w_ivar_set_wv"]

  when :call_method_i64
    runtime_fns = []
    argc = 0
    if wire_get(inst, :args) != nil
      argc = wire_sequence_size(wire_get(inst, :args))
    fb_fn = fast_builtin_runtime_fn(inst, argc)
    if fb_fn != nil
      runtime_fns.push(fb_fn)
    elsif argc == 0
      runtime_fns.push("w_method_call_pic_0")
    elsif sym_idx_get_call?(inst)
      runtime_fns.push("w_fast_sym_get")
    elsif sym_idx_set_call?(inst)
      runtime_fns.push("w_fast_sym_set")
    elsif scalar_source_one_call?(inst)
      runtime_fns.push("w_method_call_pic_1")
    elsif scalar_source_two_call?(inst)
      runtime_fns.push("w_method_call_pic_2")
    elsif argc == 1
      runtime_fns.push("w_method_call_pic_1_any")
    elsif argc == 2
      runtime_fns.push("w_method_call_pic_2_any")
    elsif argc == 3
      runtime_fns.push("w_method_call_pic_3_any")
    else
      runtime_fns.push("w_method_call_cached")
    if wire_get(inst, :devirt_fn) != nil
      runtime_fns.push("__w_guard_class")
    if wire_get(inst, :construct_fn) != nil
      if wire_get(inst, :construct_recycle) == true
        runtime_fns.push("w_object_recycle_or_new")
      else
        runtime_fns.push("w_object_new")
    runtime_fns
  when :closure_new
    ["w_closure_new_a"]
  when :free_value
    ["w_value_free"]
  when :recycle_object
    ["w_object_recycle"]

  when :memo_init
    ["w_memo_init"]
  when :memo_call0_i64
    ["__w_memo_call0_i64"]
  when :memo_call1_i64
    ["__w_memo_call1_i64"]
  when :memo_call2_i64
    ["__w_memo_call2_i64"]

  when :setjmp
    # POSIX uses _setjmp (matching the runtime's _longjmp) while Windows uses
    # setjmp. Keep both declarations through filtering; render_instruction
    # selects the target-correct symbol.
    ["setjmp", "_setjmp"]

  when :const_decimal
    ["w_decimal"]
  when :const_currency
    ["w_currency"]
  when :const_quantity
    ["w_quantity"]
  when :const_duration_ns
    ["w_duration_ns"]
  when :const_duration_months_ms
    ["w_duration_months_ms"]
  when :const_uuid
    ["w_uuid_from_hex"]
  when :const_date
    ["w_date"]
  when :const_ipv4
    ["w_ipv4"]
  when :const_ipv6
    ["w_ipv6_from_string"]
  when :const_rational
    ["w_rational"]
  when :const_char
    ["w_box_char"]
  when :const_color
    ["w_color"]
  when :type_class_register
    ["w_type_class_register_wv"]
  when :node_kind_class_register
    ["w_node_kind_class_register_wv"]

  when :add_i48_checked, :sub_i48_checked, :mul_i48_checked
    [wire_get(inst, :rt_fallback)]
  when :add_i48_guarded, :sub_i48_guarded, :mul_i48_guarded
    [wire_get(inst, :rt_fallback)]
  else
    nil

# -- Emit a complete LLVM IR artifact --

# -- Call-site metadata table for runtime column-level error reporting --
#
# Companion to the fn-meta table: records (file, line, col) for every
# method-dispatch site that carries source-loc info. The lowering splits
# each such call into its own basic block labelled `cs.<ic_id>.ret`; we
# emit `blockaddress(@fn, %cs.N.ret)` as the lookup key. At error time,
# the innermost PC captured by `backtrace()` should land on (or right
# after) that block's first instruction, so the runtime can resolve
# the exact dispatch that failed.

-> record_call_site_for_inst(inst, fn_name, fn_path, sites, files, file_list, emit_blockaddress_sites = true, paired = false)
  op = wire_kind(inst)
  if op != :call_method_i64 && (!emit_blockaddress_sites || (op != :call_direct_i64 && op != :call_direct_void))
    return nil
  src_line = wire_get(inst, :src_line)
  if src_line == nil
    return nil
  ret_label = nil
  site_ic_id = nil
  if op == :call_method_i64
    site_ic_id = wire_get(inst, :ic_id)
    if emit_blockaddress_sites
      ret_label = "cs." + site_ic_id.to_s() + ".ret"
  elsif emit_blockaddress_sites && wire_get(inst, :loc_site_id) != nil
    ret_label = "csd." + wire_get(inst, :loc_site_id).to_s() + ".ret"
  if ret_label == nil && site_ic_id == nil
    return nil
  col_val = wire_get(inst, :src_col)
  if col_val == nil
    col_val = 0
  other = call_site_other_file(col_val)
  if other != nil
    fn_path = other
  col_val = col_val & 0xFFFF
  file_id = files[fn_path]
  if file_id == nil
    file_id = file_list.size()
    files[fn_path] = file_id
    file_list.push(fn_path)
  sites.push({
    fn_name: fn_name,
    ret_label: ret_label,
    ic_id: site_ic_id,
    paired: paired,
    file_id: file_id,
    line: src_line,
    col: col_val
  })
  nil

-> collect_call_sites(mod, emit_blockaddress_sites = true)
  sites = []
  files = {}
  file_list = []
  fns = mod[:functions]
  nfns = fns.size()
  fi = 0
  while fi < nfns
    f = fns[fi]
    fn_path = f[:source_path]
    if fn_path == nil
      fn_path = "<unknown>"
    blocks = f[:blocks]
    nblocks = blocks.size()
    bi = 0
    while bi < nblocks
      blk = blocks[bi]
      instrs = blk[:instructions]
      ninstrs = instrs.size()
      ii = 0
      while ii < ninstrs
        record_call_site_for_inst(instrs[ii], f[:name], fn_path, sites, files, file_list, emit_blockaddress_sites)
        ii += 1
      bi += 1
    fi += 1
  {sites: sites, files: files, file_list: file_list}

-> emit_call_site_table(mod, precollected = nil, emit_blockaddress_sites = true)
  info = precollected != nil ? precollected : collect_call_sites(mod, emit_blockaddress_sites)
  sites = info[:sites]
  nsites = sites.size()
  file_list = info[:file_list]
  if file_list == nil
    file_list = info[:files].keys()
  out = StringBuffer(nsites * 80 + 512)
  lbr = "\["
  rbr = "]"

  # One private constant per unique source file path in first-seen order.
  nfkeys = file_list.size()
  fi = 0
  while fi < nfkeys
    k = file_list[fi]
    bl = utf8_byte_length(k) + 1
    out << "@.wcs.file."
    out << fi.to_s()
    out << " = private unnamed_addr constant "
    out << lbr
    out << bl.to_s()
    out << " x i8"
    out << rbr
    out << " c\""
    out << escape_llvm_string(k)
    out << "\\00\", align 1\n"
    fi += 1
  if nfkeys > 0
    out << "\n"

  # The call-site array (populated only when blockaddress sites are enabled).
  cs_count = emit_blockaddress_sites ? nsites : 0
  out << "@__w_call_site = constant "
  out << lbr
  out << cs_count.to_s()
  out << " x { ptr, ptr, i32, i32 }"
  out << rbr
  if cs_count == 0
    out << " zeroinitializer\n"
  else
    out << " "
    out << lbr
    out << "\n"
    si = 0
    while si < nsites
      s = sites[si]
      out << "  { ptr, ptr, i32, i32 } { ptr blockaddress(@"
      out << s[:fn_name]
      out << ", %"
      out << s[:ret_label]
      out << "), ptr @.wcs.file."
      out << s[:file_id].to_s()
      out << ", i32 "
      out << s[:line].to_s()
      out << ", i32 "
      out << s[:col].to_s()
      out << " }"
      if si < nsites - 1
        out << ","
      out << "\n"
      si += 1
    out << rbr
    out << "\n"
  out << "@__w_call_site_count = constant i32 "
  out << cs_count.to_s()
  out << "\n\n"

  # IC-site companion table, indexed by IC slot id. The blockaddress keys
  # above are only reliable at -O0 (LLVM may fold a blockaddress no
  # indirectbr consumes, collapsing it to the function entry); slot ids
  # survive every optimization level. w_method_call_slow records the
  # missing slot, and the no-method error path maps it back to
  # (file, line, col) through this table via __w_ic_base().
  max_ic = -1
  si = 0
  while si < nsites
    s_ic = sites[si][:ic_id]
    if s_ic != nil && s_ic > max_ic
      max_ic = sites[si][:paired] ? s_ic + 1 : s_ic
    si += 1
  if max_ic >= 0
    rows = Array.new(max_ic + 1)
    si = 0
    while si < nsites
      s = sites[si]
      s_ic = s[:ic_id]
      if s_ic != nil
        rows[s_ic] = s
        # A failed lookup may have selected either physical way. The two
        # sparse locations share one return address in the table above.
        if s[:paired]
          rows[s_ic + 1] = {ic_id: s_ic + 1, file_id: s[:file_id], line: s[:line], col: s[:col]}
      si += 1
    sparse_rows = []
    ri = 0
    while ri <= max_ic
      if rows[ri] != nil
        sparse_rows.push(rows[ri])
      ri += 1
    nsparse = sparse_rows.size()
    if nsparse > 0
      out << "@__w_ic_site_files = constant "
      out << lbr
      out << nfkeys.to_s()
      out << " x ptr"
      out << rbr
      if nfkeys == 0
        out << " zeroinitializer\n"
      else
        out << " "
        out << lbr
        fi2 = 0
        while fi2 < nfkeys
          if fi2 > 0
            out << ", "
          out << "ptr @.wcs.file."
          out << fi2.to_s()
          fi2 += 1
        out << rbr
        out << "\n"
      out << "@__w_ic_site_sparse = constant "
      out << lbr
      out << nsparse.to_s()
      out << " x { i32, i32, i32, i32 }"
      out << rbr
      out << " "
      out << lbr
      out << "\n"
      ri = 0
      while ri < nsparse
        r = sparse_rows[ri]
        out << "  { i32, i32, i32, i32 } { i32 "
        out << r[:ic_id].to_s()
        out << ", i32 "
        out << r[:file_id].to_s()
        out << ", i32 "
        out << r[:line].to_s()
        out << ", i32 "
        out << r[:col].to_s()
        out << " }"
        if ri < nsparse - 1
          out << ","
        out << "\n"
        ri += 1
      out << rbr
      out << "\n"
      out << "@__w_ic_site_sparse_count = constant i32 "
      out << nsparse.to_s()
      out << "\n\n"
      out << "define ptr @__w_ic_base() nounwind {\nentry:\n  ret ptr @.ic\n}\n\n"

  out.to_s()

# -- Function metadata table for runtime backtrace formatting --
#
# Emits a sorted-at-init `__w_fn_meta` array of {ptr fn, ptr file, ptr name,
# i32 line, i32 kind} rows — one per lowered function. Runtime walks the C
# backtrace, binary-searches by PC, and prints e.g. `Foo#bar (game.w:54)`
# instead of the mangled `__wy_…` symbol. All metadata is sourced from
# fields the lowering already attaches to each fn dict (:source_method,
# :source_class, :source_path, :source_line, :source_kind), so this pass
# is a read-only consumer.

-> fn_meta_kind_to_int(kind)
  if kind == :method
    1
  elsif kind == :static_method
    2
  elsif kind == :fn_def
    3
  elsif kind == :block
    4
  elsif kind == :entry
    5
  elsif kind == :static_wrapper
    6
  else
    0

-> fn_meta_display_name(f)
  name = f[:source_method]
  if name == nil
    name = f[:original_name]
  if name == nil
    name = f[:name]
  klass = f[:source_class]
  kind = f[:source_kind]
  if klass != nil && klass != ""
    if kind in (:static_method :static_wrapper)
      klass + "." + name
    else
      klass + "#" + name
  elsif kind == :block
    "block in " + name
  else
    name

-> emit_fn_meta_table(mod, emit_blockaddress_sites = true)
  fns = mod[:functions]
  nfns = fns.size()
  out = StringBuffer(nfns * 160 + 512)
  lbr = "\["
  rbr = "]"

  # Deduplicate source file path constants across all functions in first-seen order.
  fn_files = {}
  fn_file_list = []
  fn_file_ids = Array.new(nfns)
  i = 0
  while i < nfns
    f = fns[i]
    file_str = f[:source_path]
    if file_str == nil
      file_str = "<unknown>"
    fid = fn_files[file_str]
    if fid == nil
      fid = fn_file_list.size()
      fn_files[file_str] = fid
      fn_file_list.push(file_str)
    fn_file_ids[i] = fid
    i += 1

  fi = 0
  while fi < fn_file_list.size()
    file_str = fn_file_list[fi]
    file_bl = utf8_byte_length(file_str) + 1
    out << "@.wfm.file."
    out << fi.to_s()
    out << " = private unnamed_addr constant "
    out << lbr
    out << file_bl.to_s()
    out << " x i8"
    out << rbr
    out << " c\""
    out << escape_llvm_string(file_str)
    out << "\\00\", align 1\n"
    fi += 1

  if emit_blockaddress_sites
    # Per-fn private string constants for display name when pinned in @__w_fn_meta.
    i = 0
    while i < nfns
      f = fns[i]
      istr = i.to_s()
      display = fn_meta_display_name(f)
      name_bl = utf8_byte_length(display) + 1
      out << "@.wfm."
      out << istr
      out << ".n = private unnamed_addr constant "
      out << lbr
      out << name_bl.to_s()
      out << " x i8"
      out << rbr
      out << " c\""
      out << escape_llvm_string(display)
      out << "\\00\", align 1\n"
      i += 1
    if nfns > 0
      out << "\n"

    out << "@__w_fn_meta = constant "
    out << lbr
    out << nfns.to_s()
    out << " x { ptr, ptr, ptr, i32, i32 }"
    out << rbr
    if nfns == 0
      out << " zeroinitializer\n"
    else
      out << " "
      out << lbr
      out << "\n"
      i = 0
      while i < nfns
        f = fns[i]
        istr = i.to_s()
        skind = f[:source_kind]
        line = f[:source_line]
        if line == nil
          line = skind == :entry ? 1 : 0
        kind_int = fn_meta_kind_to_int(skind)
        out << "  { ptr, ptr, ptr, i32, i32 } { ptr @"
        out << f[:name]
        out << ", ptr @.wfm.file."
        out << fn_file_ids[i].to_s()
        out << ", ptr @.wfm."
        out << istr
        out << ".n, i32 "
        out << line.to_s()
        out << ", i32 "
        out << kind_int.to_s()
        out << " }"
        if i < nfns - 1
          out << ","
        out << "\n"
        i += 1
      out << rbr
      out << "\n"
    out << "@__w_fn_meta_count = constant i32 "
    out << nfns.to_s()
    out << "\n\n"
  else
    if fn_file_list.size() > 0
      out << "\n"
    strtab_escaped = StringBuffer(nfns * 28 + 16)
    strtab_escaped << "\\00"
    strtab_bytes = 1
    strtab_offsets = {"" => 0}
    sym_offs = Array.new(nfns)
    name_offs = Array.new(nfns)
    i = 0
    while i < nfns
      f = fns[i]
      sym_str = f[:name]
      soff = strtab_offsets[sym_str]
      if soff == nil
        soff = strtab_bytes
        strtab_offsets[sym_str] = soff
        strtab_escaped << escape_llvm_string(sym_str)
        strtab_escaped << "\\00"
        strtab_bytes = strtab_bytes + utf8_byte_length(sym_str) + 1
      sym_offs[i] = soff
      display = fn_meta_display_name(f)
      noff = strtab_offsets[display]
      if noff == nil
        noff = strtab_bytes
        strtab_offsets[display] = noff
        strtab_escaped << escape_llvm_string(display)
        strtab_escaped << "\\00"
        strtab_bytes = strtab_bytes + utf8_byte_length(display) + 1
      name_offs[i] = noff
      i += 1

    out << "@__w_fn_meta = constant \[0 x { ptr, ptr, ptr, i32, i32 }] zeroinitializer\n"
    out << "@__w_fn_meta_count = constant i32 0\n\n"
    out << "@__w_fn_sym_strtab = constant "
    out << lbr
    out << strtab_bytes.to_s()
    out << " x i8"
    out << rbr
    out << " c\""
    out << strtab_escaped.to_s()
    out << "\", align 1\n"
    nfiles = fn_file_list.size()
    out << "@__w_fn_sym_files = constant "
    out << lbr
    out << nfiles.to_s()
    out << " x ptr"
    out << rbr
    if nfiles == 0
      out << " zeroinitializer\n"
    else
      out << " "
      out << lbr
      fi2 = 0
      while fi2 < nfiles
        if fi2 > 0
          out << ", "
        out << "ptr @.wfm.file."
        out << fi2.to_s()
        fi2 += 1
      out << rbr
      out << "\n"
    out << "@__w_fn_sym_compact = constant "
    out << lbr
    out << nfns.to_s()
    out << " x { i32, i32, i32, i32, i32 }"
    out << rbr
    if nfns == 0
      out << " zeroinitializer\n"
    else
      out << " "
      out << lbr
      out << "\n"
      i = 0
      while i < nfns
        f = fns[i]
        skind = f[:source_kind]
        line = f[:source_line]
        if line == nil
          line = skind == :entry ? 1 : 0
        kind_int = fn_meta_kind_to_int(skind)
        out << "  { i32, i32, i32, i32, i32 } { i32 "
        out << sym_offs[i].to_s()
        out << ", i32 "
        out << name_offs[i].to_s()
        out << ", i32 "
        out << fn_file_ids[i].to_s()
        out << ", i32 "
        out << line.to_s()
        out << ", i32 "
        out << kind_int.to_s()
        out << " }"
        if i < nfns - 1
          out << ","
        out << "\n"
        i += 1
      out << rbr
      out << "\n"
    out << "@__w_fn_sym_compact_count = constant i32 "
    out << nfns.to_s()
    out << "\n\n"

  out.to_s()

# The addresses of the tables above, registered at startup by main for the
# uncaught-error printer (w_trace_tables in core/runtime/exceptions_io.w). The
# last is the table of return addresses, which only Cinder can fill in: it
# replaces the empty definition here (bits/tungsten-cinder/lib/ll_sites.w).
-> emit_trace_tables(has_ic_site)
  fns = "ptr @__w_fn_sym_compact, ptr @__w_fn_sym_compact_count, ptr @__w_fn_sym_strtab, ptr @__w_fn_sym_files"
  sites = "ptr null, ptr null, ptr null, ptr null"
  if has_ic_site
    sites = "ptr @__w_ic_site_sparse, ptr @__w_ic_site_sparse_count, ptr @__w_ic_site_files, ptr @__w_ic_base"
  pcs = "@__w_pc_table = weak constant \[3 x i64] zeroinitializer\n"
  pcs + "@__w_trace_tables = constant \[9 x ptr] \[" + fns + ", " + sites + ", ptr @__w_pc_table]\n\n"

-> emit_stacktrace_llvm_used(has_ic_site = false, has_sym_meta = false)
  if has_sym_meta
    if has_ic_site
      return "@llvm.used = appending global \[11 x ptr] \[ptr @__w_fn_meta, ptr @__w_fn_meta_count, ptr @__w_fn_sym_strtab, ptr @__w_fn_sym_files, ptr @__w_fn_sym_compact, ptr @__w_fn_sym_compact_count, ptr @__w_call_site, ptr @__w_call_site_count, ptr @__w_ic_site_files, ptr @__w_ic_site_sparse, ptr @__w_ic_site_sparse_count], section \"llvm.metadata\"\n\n"
    return "@llvm.used = appending global \[8 x ptr] \[ptr @__w_fn_meta, ptr @__w_fn_meta_count, ptr @__w_fn_sym_strtab, ptr @__w_fn_sym_files, ptr @__w_fn_sym_compact, ptr @__w_fn_sym_compact_count, ptr @__w_call_site, ptr @__w_call_site_count], section \"llvm.metadata\"\n\n"
  if has_ic_site
    return "@llvm.used = appending global \[7 x ptr] \[ptr @__w_fn_meta, ptr @__w_fn_meta_count, ptr @__w_call_site, ptr @__w_call_site_count, ptr @__w_ic_site_files, ptr @__w_ic_site_sparse, ptr @__w_ic_site_sparse_count], section \"llvm.metadata\"\n\n"
  "@llvm.used = appending global \[4 x ptr] \[ptr @__w_fn_meta, ptr @__w_fn_meta_count, ptr @__w_call_site, ptr @__w_call_site_count], section \"llvm.metadata\"\n\n"

-> address_taken_function_for_inst(inst)
  op = wire_kind(inst)
  return wire_get(inst, :name) if op == :fn_addr_i64
  if op in (:class_add_method :class_add_static_method :closure_new)
    return wire_get(inst, :fn_name)
  if op in (:memo_call0_i64 :memo_call1_i64 :memo_call2_i64)
    return wire_get(inst, :fn_name)
  nil

-> collect_address_taken_functions(mod)
  taken = {}
  fns = mod[:functions]
  nfns = fns.size()
  fi = 0
  while fi < nfns
    func = fns[fi]
    blocks = func[:blocks]
    nblocks = blocks.size()
    bi = 0
    while bi < nblocks
      instrs = blocks[bi][:instructions]
      ninstrs = instrs.size()
      ii = 0
      while ii < ninstrs
        inst = instrs[ii]
        fname = address_taken_function_for_inst(inst)
        if fname != nil
          taken[fname] = true
        # The guarded direct arms of an IC dispatch site are rendered without
        # a calling convention, so their targets keep the C one too. (A
        # method wider than method_spread_max is registered through its argv
        # entry, which leaves these arms as its only other callers.)
        if wire_kind(inst) == :call_method_i64
          if wire_get(inst, :devirt_fn) != nil
            taken[wire_get(inst, :devirt_fn)] = true
          if wire_get(inst, :construct_fn) != nil
            taken[wire_get(inst, :construct_fn)] = true
        ii += 1
      bi += 1
    fi += 1
  taken

-> internal_fastcc_candidate?(func, address_taken)
  if func[:incremental_core_candidate] == true || func[:incremental_core_frozen] == true
    return false
  if func[:export_symbol] != nil || func[:llvm_param_types] != nil
    return false
  if func[:llvm_internal] != true
    return false
  if func[:is_toplevel] == true
    return false
  if func[:return_type] != "i64"
    return false
  if address_taken[func[:name]] == true
    return false
  true

-> fastcc_direct_call_op?(op)
  op in (:call_direct_i64 :call_direct_i128 :call_direct_void :call_direct_ptr :call_direct_i64_ptr1 :call_direct_void_ptr1)

-> apply_fastcc_plan(mod)
  if env("TUNGSTEN_LLVM_FASTCC") != "1"
    mod[:fastcc_count] = 0
    return nil

  address_taken = collect_address_taken_functions(mod)
  fastcc_names = {}
  count = 0
  fns = mod[:functions]
  nfns = fns.size()
  fi = 0
  while fi < nfns
    func = fns[fi]
    if internal_fastcc_candidate?(func, address_taken)
      func[:call_conv] = "fastcc"
      fastcc_names[func[:name]] = true
      count += 1
    fi += 1

  fi = 0
  while fi < nfns
    func = fns[fi]
    blocks = func[:blocks]
    nblocks = blocks.size()
    bi = 0
    while bi < nblocks
      instrs = blocks[bi][:instructions]
      ninstrs = instrs.size()
      ii = 0
      while ii < ninstrs
        inst = instrs[ii]
        if fastcc_direct_call_op?(wire_kind(inst)) && fastcc_names[wire_get(inst, :name)] == true
          wire_set(inst, :call_conv, "fastcc")
        ii += 1
      bi += 1
    fi += 1

  mod[:fastcc_count] = count
  nil

# A direct external call has one physical LLVM contract per symbol. Before
# declarations are rendered, reject WIRE that asks the same symbol to return a
# different type or accept a different physical argument list. This catches
# the historical "first call wins" behavior in ccall_needed, where a later
# mismatch survived lowering and failed only in LLVM (or linked with a wrong C
# ABI when the declaration lived in another translation unit).
wire_i64_call_contracts = ["i64()", "i64(i64)", "i64(i64,i64)", "i64(i64,i64,i64)", "i64(i64,i64,i64,i64)", "i64(i64,i64,i64,i64,i64)", "i64(i64,i64,i64,i64,i64,i64)", "i64(i64,i64,i64,i64,i64,i64,i64)", "i64(i64,i64,i64,i64,i64,i64,i64,i64)"]
wire_void_call_contracts = ["void()", "void(i64)", "void(i64,i64)", "void(i64,i64,i64)", "void(i64,i64,i64,i64)", "void(i64,i64,i64,i64,i64)", "void(i64,i64,i64,i64,i64,i64)", "void(i64,i64,i64,i64,i64,i64,i64)", "void(i64,i64,i64,i64,i64,i64,i64,i64)"]

-> wire_direct_call_contract(inst)
  op = wire_kind(inst)
  return_type = nil
  if op == :call_direct_i64
    ret_lty = wire_get(inst, :ret_llvm_type)
    return_type = (ret_lty != nil && ret_lty != "") ? ret_lty : "i64"
  elsif op == :call_direct_void
    return_type = "void"
  elsif op == :call_direct_i128
    return_type = "i128"
  elsif op == :call_direct_ptr
    return_type = "ptr"
  elsif op == :call_direct_i64_ptr1
    return "i64(ptr)"
  elsif op == :call_direct_void_ptr1
    return "void(ptr)"
  else
    return nil

  args = wire_get(inst, :args)
  nargs = wire_sequence_size(args)
  declared_types = wire_get(inst, :arg_types)
  if declared_types == nil && nargs <= 8
    if op == :call_direct_i64 && return_type == "i64"
      return wire_i64_call_contracts[nargs]
    if op == :call_direct_void
      return wire_void_call_contracts[nargs]
  arg_types = []
  i = 0
  while i < nargs
    arg_type = nil
    if declared_types != nil && i < wire_sequence_size(declared_types)
      arg_type = wire_sequence_get(declared_types, i)
    if arg_type == nil || arg_type == ""
      arg_type = "i64"
    arg_types.push(arg_type)
    i += 1
  return_type + "(" + arg_types.join(",") + ")"

-> wire_fn_hash_get(fn_hashes, source)
  entry = fn_hashes[source]
  if entry == nil || entry[:source] == nil || entry[:source].size() != source.size() || entry[:source] != source
    return nil
  entry[:hash]

-> wire_hash_symbol_get(hash_symbols, hash)
  entry = hash_symbols[hash]
  if entry == nil || entry[:hash] == nil || entry[:hash].size() != hash.size() || entry[:hash] != hash
    return nil
  entry[:symbol]

-> wire_symbol_origins(mod, symbol)
  out = []
  hashes = mod[:fn_hashes]
  symbols = mod[:fn_hash_symbols]
  if hashes == nil || symbols == nil
    return out
  names = hashes.keys()
  nnames = names.size()
  i = 0
  while i < nnames
    nm = names[i]
    hash = wire_fn_hash_get(hashes, nm)
    if wire_hash_symbol_get(symbols, hash) == symbol
      out.push(nm + "=" + hash)
    i += 1
  out

-> check_wire_inst_call_contract(mod, contracts, current_name, inst)
  contract = wire_direct_call_contract(inst)
  if contract == nil
    return nil
  iname = wire_get(inst, :name)
  if iname == nil
    return nil
  prior = contracts[iname]
  if prior != nil
    prior_contract = prior[:contract]
    if prior_contract != contract
      fns = mod[:functions]
      nfns = fns.size()
      target_details = {}
      tfi = 0
      while tfi < nfns
        target_func = fns[tfi]
        tf_name = target_func[:name]
        target_name = target_func[:original_name]
        if target_name == nil
          target_name = tf_name
        target_arity = 0
        tf_params = target_func[:params]
        if tf_params != nil
          target_arity = tf_params.size()
        target_details[tf_name] = target_name + "/" + target_arity.to_s()
        tfi += 1
      prior_name = prior[:function]
      target_detail = target_details[iname]
      if target_detail == nil
        target_detail = "external"
      origins = wire_symbol_origins(mod, iname)
      origin_detail = ""
      if origins.size() > 0
        origin_detail = "; origins " + origins.join(", ")
      return "WIRE call contract mismatch for @" + iname + " (" + target_detail + origin_detail + "): " + prior_contract + " in @" + prior_name + " vs " + contract + " in @" + current_name
  else
    # Even a single call can have the wrong signature. Check the first
    # use against the runtime, then compare later uses with that one.
    spec = runtime_call_contract(iname)
    if spec != nil
      expected = wire_i64_call_contracts[spec[:arity]]
      if contract != expected
        return "WIRE call contract mismatch for @" + iname + " in @" + current_name + " expected " + expected + ", got " + contract
    contracts[iname] = {contract: contract, function: current_name}
  nil

-> verify_wire_call_contracts(mod)
  contracts = {}
  fns = mod[:functions]
  nfns = fns.size()
  fi = 0
  while fi < nfns
    func = fns[fi]
    current_name = func[:original_name]
    if current_name == nil
      current_name = func[:name]
    blocks = func[:blocks]
    nblocks = blocks.size()
    bi = 0
    while bi < nblocks
      instructions = blocks[bi][:instructions]
      ninstrs = instructions.size()
      ii = 0
      while ii < ninstrs
        err = check_wire_inst_call_contract(mod, contracts, current_name, instructions[ii])
        if err != nil
          return err
        ii += 1
      bi += 1
    fi += 1
  nil

emitter_last_artifact_state = {
  link_features: nil,
  shard_plan: nil
}

-> mark_symbol_link_features(sym, feat)
  if sym == "w_compiler_image_lean_profile"
    feat[:compiler_image_runtime_profile] = true
  elsif sym == "w_jit_load_object"
    feat[:dynamic_exports_needed] = true
  elsif sym == "w_slab_init_static_zstd" || sym == "w_zstd_compress_llvm_escaped" || sym == "w_zstd_decompress" || sym == "w_zstd_compress"
    feat[:needs_zstd] = true
  if sym.starts_with?("w_metal_") || sym.starts_with?("w_gfx_") || sym.starts_with?("w_hid_") || sym.starts_with?("w_fused_gpu_run") || sym.starts_with?("w_gpu_")
    feat[:bridges_needed] = true
  if sym.starts_with?("w_blas_") || sym.starts_with?("w_array_cos_") || sym.starts_with?("w_array_sin_") || sym.starts_with?("w_array_sqrt_") || sym.starts_with?("w_array_exp_") || sym.starts_with?("w_array_log_") || sym.starts_with?("w_array_tan_")
    feat[:blas_needed] = true
  if sym.starts_with?("w_sparse_")
    feat[:sparse_needed] = true
  if sym.starts_with?("w_cg_")
    feat[:quartz_needed] = true
  if sym.starts_with?("w_media_")
    feat[:media_needed] = true
  if sym.starts_with?("w_cred_")
    feat[:credentials_needed] = true
  if sym.starts_with?("w_sci_")
    feat[:sci_io_needed] = true
  if sym.starts_with?("w_tensor_")
    feat[:wtensor_needed] = true
  if sym.starts_with?("w_cuda_")
    feat[:cuda_needed] = true
  if sym.starts_with?("w_mlx_") || sym.starts_with?("w_f32_to_")
    feat[:mlx_needed] = true
  if sym.starts_with?("w_prime_") || sym.starts_with?("w_primes_") || sym.starts_with?("w_bigint_prime")
    feat[:prime_needed] = true
  if sym.starts_with?("w_string_normalize") || sym.starts_with?("w_string_grapheme_next") || sym.starts_with?("w_approx_eq")
    feat[:unicode_needed] = true
  if sym.index("lchs") != nil || sym.index("lexchars") != nil
    feat[:lexchars_needed] = true
  if sym == "w_gc_enable"
    feat[:needs_gc] = true
  nil

-> compute_module_link_features(declared_names, known_fns, strings, saw_lchs_mcall, embedded_ir_str, exported_runtime_syms = nil, called_export_syms = nil)
  feat = {
    compiler_image_runtime_profile: false,
    dynamic_exports_needed: false,
    bridges_needed: false,
    blas_needed: false,
    sparse_needed: false,
    quartz_needed: false,
    media_needed: false,
    credentials_needed: false,
    sci_io_needed: false,
    wtensor_needed: false,
    cuda_needed: false,
    mlx_needed: false,
    prime_needed: false,
    lexchars_needed: saw_lchs_mcall == true,
    unicode_needed: false,
    needs_zstd: false,
    needs_gc: false
  }
  dkeys = declared_names.keys()
  i = 0
  while i < dkeys.size()
    mark_symbol_link_features(dkeys[i], feat)
    i += 1
  kkeys = known_fns.keys()
  i = 0
  while i < kkeys.size()
    ksym = kkeys[i]
    if exported_runtime_syms == nil || exported_runtime_syms[ksym] != true || (called_export_syms != nil && called_export_syms[ksym] == true)
      mark_symbol_link_features(ksym, feat)
    i += 1
  if embedded_ir_str != nil && embedded_ir_str != ""
    if embedded_ir_str.index("@w_compiler_image_lean_profile(") != nil
      feat[:compiler_image_runtime_profile] = true
    if embedded_ir_str.index("@w_jit_load_object(") != nil
      feat[:dynamic_exports_needed] = true
    if embedded_ir_str.index("@w_slab_init_static_zstd(") != nil || embedded_ir_str.index("@w_zstd_compress_llvm_escaped(") != nil || embedded_ir_str.index("@w_zstd_decompress(") != nil || embedded_ir_str.index("@w_zstd_compress(") != nil
      feat[:needs_zstd] = true
    if embedded_ir_str.index("@w_gc_enable(") != nil
      feat[:needs_gc] = true
    if embedded_ir_str.index("@w_metal_") != nil || embedded_ir_str.index("@w_gfx_") != nil || embedded_ir_str.index("@w_hid_") != nil || embedded_ir_str.index("@w_fused_gpu_run") != nil || embedded_ir_str.index("@w_gpu_") != nil
      feat[:bridges_needed] = true
    if embedded_ir_str.index("@w_blas_") != nil || embedded_ir_str.index("@w_array_cos_") != nil || embedded_ir_str.index("@w_array_sin_") != nil || embedded_ir_str.index("@w_array_sqrt_") != nil || embedded_ir_str.index("@w_array_exp_") != nil || embedded_ir_str.index("@w_array_log_") != nil || embedded_ir_str.index("@w_array_tan_") != nil
      feat[:blas_needed] = true
    if embedded_ir_str.index("@w_sparse_") != nil
      feat[:sparse_needed] = true
    if embedded_ir_str.index("@w_cg_") != nil
      feat[:quartz_needed] = true
    if embedded_ir_str.index("@w_media_") != nil
      feat[:media_needed] = true
    if embedded_ir_str.index("@w_cred_") != nil
      feat[:credentials_needed] = true
    if embedded_ir_str.index("@w_sci_") != nil
      feat[:sci_io_needed] = true
    if embedded_ir_str.index("@w_tensor_") != nil
      feat[:wtensor_needed] = true
    if embedded_ir_str.index("@w_cuda_") != nil
      feat[:cuda_needed] = true
    if embedded_ir_str.index("@w_mlx_") != nil || embedded_ir_str.index("@w_f32_to_") != nil
      feat[:mlx_needed] = true
    if embedded_ir_str.index("@w_prime_") != nil || embedded_ir_str.index("@w_primes_") != nil || embedded_ir_str.index("@w_bigint_prime") != nil
      feat[:prime_needed] = true
    if embedded_ir_str.index("@w_string_normalize") != nil || embedded_ir_str.index("@w_string_grapheme_next") != nil || embedded_ir_str.index("@w_approx_eq") != nil
      feat[:unicode_needed] = true
    if embedded_ir_str.index("lchs") != nil || embedded_ir_str.index("lexchars") != nil
      feat[:lexchars_needed] = true
  if !feat[:lexchars_needed] && strings != nil
    i = 0
    while i < strings.size()
      txt = strings[i][:text]
      if txt != nil && (txt.index("lchs") != nil || txt.index("lexchars") != nil)
        feat[:lexchars_needed] = true
        break
      i += 1
  feat

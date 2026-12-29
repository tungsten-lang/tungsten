# CFG — Control Flow Graph construction, dominator tree, and SSA conversion
# Operates on WIRE functions post-lowering.

use runtime_types
use wire

# Skip SSA conversion for functions that contain overflow-checked instructions.
# These instructions expand into multiple LLVM blocks during emission,
# making the WIRE CFG not match the LLVM CFG. SSA phi nodes would reference
# wrong predecessor labels.

-> has_overflow_checked(func)
  bi = 0
  while bi < func[:blocks].size()
    instrs = func[:blocks][bi][:instructions]
    ii = 0
    while ii < instrs.size()
      kid = ccall_nobox("w_wire_kind_extern", instrs[ii]) ## i64
      if kid == WIRE_KIND_ADD_I48_CHECKED || kid == WIRE_KIND_SUB_I48_CHECKED || kid == WIRE_KIND_MUL_I48_CHECKED
        return true
      ii += 1
    bi += 1
  false

# Skip SSA conversion for functions that can be re-entered by a longjmp.
# A begin/rescue landing pad (and a block's non-local-return trampoline) is
# reached from ANY point of the guarded region, but the WIRE CFG shows it
# reachable only from the setjmp site. Promoting a slot written inside that
# region therefore drops those writes on the resume path — exactly why C
# requires such locals to be `volatile`. Leave every slot of such a function
# in memory; the emitter additionally marks their traffic volatile so LLVM's
# own mem2reg/SROA makes the same concession.

-> has_setjmp(func)
  bi = 0
  while bi < func[:blocks].size()
    instrs = func[:blocks][bi][:instructions]
    ii = 0
    while ii < instrs.size()
      kid = ccall_nobox("w_wire_kind_extern", instrs[ii]) ## i64
      if kid == WIRE_KIND_SETJMP
        return true
      ii += 1
    bi += 1
  false

# Compute per-slot setjmp/longjmp clobber hazards for `func` (read-only).
# A `%vs.*` slot must remain `volatile` in memory iff it is written along the
# guarded region of some `:setjmp` AND has an upward-exposed load reachable from
# that `:setjmp`'s non-zero unwind target without first being overwritten there.
# Slots outside `volatile` are immune to longjmp register rollback (`_setjmp` /
# `setjmp` carry `returns_twice`). Also returns `guarded_writes` (slots written
# inside any guarded region) so ownership freeing avoids double-free on unwind.

-> setjmp_slot_hazards(func)
  slots = func[:var_slots]
  if slots == nil || slots.size() == 0
    return {volatile: {}, guarded_writes: {}}
  all_slots = {}
  snames = slots.keys()
  si = 0
  while si < snames.size()
    ptr = slots[snames[si]]
    if ptr != nil && ptr.starts_with?("%vs.")
      all_slots[ptr] = true
    si += 1
  if all_slots.size() == 0
    return {volatile: {}, guarded_writes: {}}

  blocks = func[:blocks]
  n = blocks.size()
  setjmp_sites = []
  escaped_slots = {}
  bi = 0
  while bi < n
    instrs = blocks[bi][:instructions]
    ii = 0
    while ii < instrs.size()
      inst = instrs[ii]
      kid = ccall_nobox("w_wire_kind_extern", inst) ## i64
      if kid == WIRE_KIND_SETJMP
        setjmp_sites.push([bi, ii])
      elsif kid == WIRE_KIND_PTR_TO_I64
        v = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_PTR_TO_I64_VALUE)
        if all_slots[v] == true
          escaped_slots[v] = true
      elsif kid == WIRE_KIND_STORE_PTR
        d = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_PTR_DEST)
        if all_slots[d] == true
          escaped_slots[d] = true
      elsif kid == WIRE_KIND_LOAD_PTR
        p = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_PTR_PTR)
        if all_slots[p] == true
          escaped_slots[p] = true
      elsif kid == WIRE_KIND_CALL_DIRECT_I64_PTR1 || kid == WIRE_KIND_CALL_DIRECT_VOID_PTR1
        a = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_I64_PTR1_ARG)
        if all_slots[a] == true
          escaped_slots[a] = true
      elsif kid == WIRE_KIND_CALL_DIRECT_I64 || kid == WIRE_KIND_CALL_DIRECT_VOID || kid == WIRE_KIND_CALL_DIRECT_PTR || kid == WIRE_KIND_CALL_METHOD_I64 || kid == WIRE_KIND_CALL_DIRECT_I128 || kid == WIRE_KIND_MEMO_CALL1_I64 || kid == WIRE_KIND_MEMO_CALL2_I64
        args = wire_get(inst, :args)
        if args != nil
          ai = 0
          while ai < wire_sequence_size(args)
            arg = wire_sequence_get(args, ai)
            if type(arg) == "String" && all_slots[arg] == true
              escaped_slots[arg] = true
            ai += 1
      ii += 1
    bi += 1

  if setjmp_sites.size() == 0
    return {volatile: {}, guarded_writes: {}}

  cfg = build_cfg(func)
  vol_map = {}
  all_guarded_writes = {}
  esc_keys = escaped_slots.keys()
  has_esc = esc_keys.size() > 0

  sji = 0
  while sji < setjmp_sites.size()
    sj_bi = setjmp_sites[sji][0]
    sj_ii = setjmp_sites[sji][1]
    sji += 1
    sj_instrs = blocks[sj_bi][:instructions]
    if sj_ii + 2 >= sj_instrs.size()
      return {volatile: all_slots, guarded_writes: all_slots}
    sj_inst = sj_instrs[sj_ii]
    sj_temp = wire_get(sj_inst, :temp)
    sj_buf = wire_get(sj_inst, :buf)
    cmp_inst = sj_instrs[sj_instrs.size() - 2]
    br_inst = sj_instrs[sj_instrs.size() - 1]
    if wire_kind(cmp_inst) != :icmp_eq_i32 || wire_get(cmp_inst, :lhs) != sj_temp || wire_get(cmp_inst, :rhs) != "0"
      return {volatile: all_slots, guarded_writes: all_slots}
    if wire_kind(br_inst) != :cond_br || wire_get(br_inst, :cond) != wire_get(cmp_inst, :temp)
      return {volatile: all_slots, guarded_writes: all_slots}
    then_idx = cfg[:label_map][wire_get(br_inst, :then_label)]
    else_idx = cfg[:label_map][wire_get(br_inst, :else_label)]
    if then_idx == nil || else_idx == nil
      return {volatile: all_slots, guarded_writes: all_slots}

    is_block_ret = false
    is_exc_push = false
    pi = 0
    while pi < sj_ii
      pinst = sj_instrs[pi]
      if wire_kind(pinst) == :call_direct_ptr && wire_get(pinst, :temp) == sj_buf
        pname = wire_get(pinst, :name)
        if pname == "w_block_return_push"
          is_block_ret = true
        elsif pname in ("w_exception_push" "w_exception_push_discard" "w_exception_push_ensure")
          is_exc_push = true
      pi += 1
    if !is_block_ret && !is_exc_push
      return {volatile: all_slots, guarded_writes: all_slots}

    this_guarded_writes = {}
    if is_block_ret
      wl = [then_idx]
      vis = {then_idx => true}
      wi = 0
      while wi < wl.size()
        b = wl[wi]
        wi += 1
        popped = false
        binstrs = blocks[b][:instructions]
        bii = 0
        while bii < binstrs.size()
          binst = binstrs[bii]
          bii += 1
          op = wire_kind(binst)
          if op == :call_direct_void_ptr1 && wire_get(binst, :name) == "w_block_return_pop" && wire_get(binst, :arg) == sj_buf
            popped = true
            break
          if op in (:store_i64 :store_double :store_float :store_i128)
            sp = wire_get(binst, :ptr)
            if all_slots[sp] == true
              this_guarded_writes[sp] = true
              all_guarded_writes[sp] = true
          elsif op == :store_ptr
            sp = wire_get(binst, :dest)
            if all_slots[sp] == true
              this_guarded_writes[sp] = true
              all_guarded_writes[sp] = true
          if has_esc && wire_is_call_op?(op)
            ei = 0
            while ei < esc_keys.size()
              this_guarded_writes[esc_keys[ei]] = true
              all_guarded_writes[esc_keys[ei]] = true
              ei += 1
        if !popped
          bsuccs = cfg[:succs][b]
          bsi = 0
          while bsi < bsuccs.size()
            succ = bsuccs[bsi]
            if vis[succ] != true
              vis[succ] = true
              wl.push(succ)
            bsi += 1
    else
      wl = [[then_idx, 1]]
      vis = {(then_idx << 8) + 1 => true}
      wi = 0
      while wi < wl.size()
        entry = wl[wi]
        wi += 1
        b = entry[0]
        cur_d = entry[1]
        binstrs = blocks[b][:instructions]
        bii = 0
        while bii < binstrs.size()
          binst = binstrs[bii]
          bii += 1
          op = wire_kind(binst)
          if op in (:store_i64 :store_double :store_float :store_i128)
            sp = wire_get(binst, :ptr)
            if all_slots[sp] == true
              this_guarded_writes[sp] = true
              all_guarded_writes[sp] = true
          elsif op == :store_ptr
            sp = wire_get(binst, :dest)
            if all_slots[sp] == true
              this_guarded_writes[sp] = true
              all_guarded_writes[sp] = true
          if has_esc && wire_is_call_op?(op)
            ei = 0
            while ei < esc_keys.size()
              this_guarded_writes[esc_keys[ei]] = true
              all_guarded_writes[esc_keys[ei]] = true
              ei += 1
          if op == :call_direct_ptr
            cname = wire_get(binst, :name)
            if cname in ("w_exception_push" "w_exception_push_discard" "w_exception_push_ensure")
              cur_d += 1
              if cur_d > 64
                return {volatile: all_slots, guarded_writes: all_slots}
          elsif op == :call_direct_void && wire_get(binst, :name) == "w_exception_pop"
            cur_d -= 1
            if cur_d == 0
              break
        if cur_d >= 1
          bsuccs = cfg[:succs][b]
          bsi = 0
          while bsi < bsuccs.size()
            succ = bsuccs[bsi]
            skey = (succ << 8) + cur_d
            if vis[skey] != true
              vis[skey] = true
              wl.push([succ, cur_d])
            bsi += 1

    gw_keys = this_guarded_writes.keys()
    gwi = 0
    while gwi < gw_keys.size()
      ptr = gw_keys[gwi]
      gwi += 1
      if vol_map[ptr] != true
        uwl = [else_idx]
        uvis = {else_idx => true}
        uwi = 0
        is_esc = escaped_slots[ptr] == true
        while uwi < uwl.size() && vol_map[ptr] != true
          ub = uwl[uwi]
          uwi += 1
          killed = false
          uinstrs = blocks[ub][:instructions]
          uii = 0
          while uii < uinstrs.size()
            uinst = uinstrs[uii]
            uii += 1
            uop = wire_kind(uinst)
            if (uop in (:load_i64 :load_double :load_float :load_i128 :load_ptr)) && wire_get(uinst, :ptr) == ptr
              vol_map[ptr] = true
              break
            if (uop in (:store_i64 :store_double :store_float :store_i128)) && wire_get(uinst, :ptr) == ptr
              killed = true
              break
            if uop == :store_ptr && wire_get(uinst, :dest) == ptr
              killed = true
              break
            if is_esc && wire_is_call_op?(uop)
              vol_map[ptr] = true
              break
          if !killed && vol_map[ptr] != true
            usuccs = cfg[:succs][ub]
            usi = 0
            while usi < usuccs.size()
              usucc = usuccs[usi]
              if uvis[usucc] != true
                uvis[usucc] = true
                uwl.push(usucc)
              usi += 1

  {volatile: vol_map, guarded_writes: all_guarded_writes}

# Build CFG for a single function: label→index map, successor/predecessor lists.

-> build_cfg(func)
  blocks = func[:blocks]
  n = blocks.size()

  # Pass 1: label → block index
  label_map = {}
  i = 0
  while i < n
    label_map[blocks[i][:label]] = i
    i += 1

  # Pass 2: edges from terminators
  succs = []
  preds = []
  i = 0
  while i < n
    succs.push([])
    preds.push([])
    i += 1

  i = 0
  while i < n
    instrs = blocks[i][:instructions]
    if instrs.size() > 0
      last = instrs[instrs.size() - 1]
      kid = ccall_nobox("w_wire_kind_extern", last) ## i64
      if kid == WIRE_KIND_BR
        target = label_map[ccall_rawargs("w_wire_slot_load", last, WIRE_SLOT_BR_LABEL)]
        if target != nil
          succs[i].push(target)
          preds[target].push(i)
      elsif kid == WIRE_KIND_COND_BR
        then_idx = label_map[ccall_rawargs("w_wire_slot_load", last, WIRE_SLOT_COND_BR_THEN_LABEL)]
        else_idx = label_map[ccall_rawargs("w_wire_slot_load", last, WIRE_SLOT_COND_BR_ELSE_LABEL)]
        if then_idx != nil
          succs[i].push(then_idx)
          preds[then_idx].push(i)
        if else_idx != nil
          succs[i].push(else_idx)
          preds[else_idx].push(i)
      elsif kid == WIRE_KIND_SWITCH_I64
        default_idx = label_map[ccall_rawargs("w_wire_slot_load", last, WIRE_SLOT_SWITCH_I64_DEFAULT_LABEL)]
        if default_idx != nil
          succs[i].push(default_idx)
          preds[default_idx].push(i)
        cases = ccall_rawargs("w_wire_slot_load", last, WIRE_SLOT_SWITCH_I64_CASES)
        ci = 0
        while ci < wire_sequence_size(cases)
          target_idx = label_map[wire_sequence_get(cases, ci)[:label]]
          if target_idx != nil && !succs[i].include?(target_idx)
            succs[i].push(target_idx)
            preds[target_idx].push(i)
          ci += 1
    i += 1

  {label_map: label_map, succs: succs, preds: preds, num_blocks: n}

# Iterative DFS postorder, then reverse for RPO.

-> compute_rpo(cfg)
  n = cfg[:num_blocks]
  visited = []
  i = 0
  while i < n
    visited.push(false)
    i += 1
  postorder = []

  # Iterative DFS using explicit stack
  # Stack entries: [block_index, child_cursor]
  stack = [[0, 0]]
  visited[0] = true

  while stack.size() > 0
    top = stack[stack.size() - 1]
    node = top[0]
    cursor = top[1]
    children = cfg[:succs][node]

    if cursor < children.size()
      # Advance cursor
      top[1] = cursor + 1
      child = children[cursor]
      if visited[child] != true
        visited[child] = true
        stack.push([child, 0])
    else
      # All children visited, emit postorder
      stack.pop()
      postorder.push(node)

  # Reverse for RPO
  rpo = []
  i = postorder.size() - 1
  while i >= 0
    rpo.push(postorder[i])
    i -= 1

  # Block → RPO index
  rpo_index = []
  i = 0
  while i < n
    rpo_index.push(0)
    i += 1
  i = 0
  while i < rpo.size()
    rpo_index[rpo[i]] = i
    i += 1

  {order: rpo, index: rpo_index}

# Walk dominator tree up from a and b until they meet.

-> dom_intersect(idom, rpo_idx, a, b)
  fa = a
  fb = b
  while fa != fb
    while rpo_idx[fa] > rpo_idx[fb]
      fa = idom[fa]
    while rpo_idx[fb] > rpo_idx[fa]
      fb = idom[fb]
  fa

# Immediate dominators (Cooper-Harvey-Kennedy iterative algorithm).

-> compute_dominators(cfg)
  n = cfg[:num_blocks]
  rpo_data = compute_rpo(cfg)
  rpo = rpo_data[:order]
  rpo_idx = rpo_data[:index]

  # idom[entry] = entry, rest = -1
  idom = []
  i = 0
  while i < n
    idom.push(-1)
    i += 1
  idom[0] = 0

  changed = true
  while changed
    changed = false
    ri = 1
    while ri < rpo.size()
      b = rpo[ri]
      p = cfg[:preds][b]
      # First processed predecessor
      new_idom = -1
      pi = 0
      while pi < p.size()
        if idom[p[pi]] != -1
          new_idom = p[pi]
          break
        pi += 1
      # Intersect with other processed predecessors
      pi = 0
      while pi < p.size()
        if p[pi] != new_idom && idom[p[pi]] != -1
          new_idom = dom_intersect(idom, rpo_idx, new_idom, p[pi])
        pi += 1
      if new_idom != -1 && idom[b] != new_idom
        idom[b] = new_idom
        changed = true
      ri += 1

  idom

# Dominance frontiers from idom array.

-> compute_dominance_frontiers(cfg, idom)
  n = cfg[:num_blocks]
  df = []
  i = 0
  while i < n
    df.push([])
    i += 1

  i = 0
  while i < n
    p = cfg[:preds][i]
    if p.size() >= 2
      pi = 0
      while pi < p.size()
        runner = p[pi]
        while runner != idom[i] && runner != -1
          r_df = df[runner]
          if r_df.size() == 0 || r_df[r_df.size() - 1] != i
            r_df.push(i)
          runner = idom[runner]
        pi += 1
    i += 1

  df

# Loop back-edges: (a → b) where b dominates a.

-> find_loop_back_edges(cfg, idom)
  edges = []
  n = cfg[:num_blocks]
  i = 0
  while i < n
    s = cfg[:succs][i]
    si = 0
    while si < s.size()
      target = s[si]
      runner = i
      while runner != 0 && runner != target
        runner = idom[runner]
      if runner == target
        edges.push({header: target, tail: i})
      si += 1
    i += 1
  edges

# Full analysis for one function.

-> analyze_function(func)
  if func[:blocks].size() == 1
    return {
      cfg: {label_map: {func[:blocks][0][:label] => 0}, succs: [[]], preds: [[]], num_blocks: 1},
      idom: [0],
      dominance_frontiers: [[]],
      loops: []
    }
  cfg = build_cfg(func)
  idom = compute_dominators(cfg)
  df = compute_dominance_frontiers(cfg, idom)
  # Loop back-edges had no consumer; keep the analysis shape stable without
  # walking every CFG edge and dominator chain solely to fill an unused key.
  {cfg: cfg, idom: idom, dominance_frontiers: df, loops: []}

# CFG construction and promotability discovery only read a function. Compute
# those summaries concurrently, then let the compiler's parent thread perform
# SSA mutation in deterministic function order. This deliberately keeps WIRE
# arena allocation single-threaded.
-> cfg_parallel_job_count(mod)
  if env("TUNGSTEN_PARALLEL_MIDEND") == "0" || env("TUNGSTEN_PARALLEL_CFG") == "0" || env("TUNGSTEN_BATCH_WORKER_PROCESS") == "1" || runtime_identity() != "compiled-runtime" || mod[:functions].size() < 512
    return 1
  requested = 0
  configured = env("TUNGSTEN_MIDEND_JOBS")
  if configured != nil && configured != "" && configured != "auto"
    requested = configured.to_i()
  if requested < 1
    requested = ccall("w_cpu_count")
    if requested > 8
      requested = 8
  if requested < 1
    requested = 1
  if requested > mod[:functions].size()
    requested = mod[:functions].size()
  if requested > 32
    requested = 32
  requested

-> ssa_prune_promotables(func, promotable, cfg_analysis)
  if func[:blocks].size() <= 1 || promotable.size() == 0
    return promotable
  scan_info = find_var_defs_and_ue_loads(func, promotable)
  if !scan_info[:has_non_entry_def]
    return promotable
  phi_placements = place_phi_nodes(func, promotable, scan_info[:defs], cfg_analysis[:dominance_frontiers], scan_info[:ue_loads], cfg_analysis[:cfg])
  if phi_placements.size() == 0
    return promotable
  phi_ptrs = {}
  phi_blocks = phi_placements.keys()
  pbi = 0
  while pbi < phi_blocks.size()
    pptrs = phi_placements[phi_blocks[pbi]]
    ppi = 0
    while ppi < pptrs.size()
      phi_ptrs[pptrs[ppi]] = true
      ppi += 1
    pbi += 1
  pruned = {}
  pkeys = promotable.keys()
  pi = 0
  while pi < pkeys.size()
    ptr = pkeys[pi]
    if phi_ptrs[ptr] != true
      pruned[ptr] = promotable[ptr]
    pi += 1
  pruned

-> cfg_parallel_prepare_worker(state)
  functions = state[:functions]
  index = ccall("w_atomic_add", state[:cursor], u0xFFFA000000000001)
  while index < functions.size()
    func = functions[index]
    if func[:blocks].size() > 0 && func[:incremental_core_frozen] != true
      hazards = nil
      if has_setjmp(func)
        hazards = setjmp_slot_hazards(func)
        state[:setjmp_hazards][index] = hazards
      promotable = find_promotable_vars(func, hazards, false)
      if promotable.size() > 0
        analysis = analyze_function(func)
        state[:promotables][index] = promotable
        state[:analyses][index] = analysis
        state[:pruned_promotables][index] = ssa_prune_promotables(func, promotable, analysis)
    index = ccall("w_atomic_add", state[:cursor], u0xFFFA000000000001)
  true

-> cfg_parallel_prepare(mod, jobs)
  state = {
    functions: mod[:functions],
    analyses: Array.new(mod[:functions].size()),
    promotables: Array.new(mod[:functions].size()),
    pruned_promotables: Array.new(mod[:functions].size()),
    setjmp_hazards: Array.new(mod[:functions].size()),
    cursor: ccall("w_atomic_new", u0xFFFA000000000000)
  }
  workers = []
  worker = 1
  while worker < jobs
    workers.push(Thread.new ->
      cfg_parallel_prepare_worker(state))
    worker += 1
  cfg_parallel_prepare_worker(state)
  worker = 0
  while worker < workers.size()
    ccall("w_thread_join_release", workers[worker])
    worker += 1
  hi = 0
  while hi < mod[:functions].size()
    haz = state[:setjmp_hazards][hi]
    if haz != nil
      fn_item = mod[:functions][hi]
      fn_item[:volatile_slot_map] = haz[:volatile]
      fn_item[:setjmp_guarded_slot_writes] = haz[:guarded_writes]
    hi += 1
  {analyses: state[:analyses], promotables: state[:promotables], pruned_promotables: state[:pruned_promotables]}

# ── SSA Conversion (mem2reg) ──────────────────────────────────────────

-> ssa_default_val_for_ptr(func, promotable, ptr)
  slot_types = func[:var_slot_types]
  if slot_types != nil && promotable[ptr] != nil
    st = slot_types[promotable[ptr]]
    if st == "double" || st == "float"
      return "0.0"
    if st == "i128"
      return "0"
  w_nil.to_s()

# Identify var_slots that can be promoted to SSA registers.
# A slot is promotable if it's only accessed via typed scalar store/load
# matching its slot type (not via pointer operations like store_ptr, load_ptr,
# gep_array, or calls). Also checks for setjmp and overflow-checked ops in the
# same instruction walk.

-> find_promotable_vars(func, precomputed_hazards = nil, store_hazards = true)
  slots = func[:var_slots]
  if slots == nil || slots.size() == 0
    if store_hazards && has_setjmp(func)
      func[:volatile_slot_map] = {}
      func[:setjmp_guarded_slot_writes] = {}
    return {}
  # Don't promote vars in the top-level function (they have global stores)
  if func[:is_toplevel] == true
    if store_hazards && has_setjmp(func)
      haz = setjmp_slot_hazards(func)
      func[:volatile_slot_map] = haz[:volatile]
      func[:setjmp_guarded_slot_writes] = haz[:guarded_writes]
    return {}
  # Start assuming eligible scalar slots are promotable
  promotable = {}
  has_cand = false
  slot_names = slots.keys()
  si = 0
  while si < slot_names.size()
    name = slot_names[si]
    ptr = slots[name]
    slot_type = "i64"
    if func[:var_slot_types] != nil && func[:var_slot_types][name] != nil
      slot_type = func[:var_slot_types][name]
    if name.starts_with?("__sc_result.")
      promotable[ptr] = false
    elsif ptr.starts_with?("%v") && (slot_type == "i64" || slot_type == "double" || slot_type == "float" || slot_type == "i128")
      promotable[ptr] = true
      has_cand = true
    si += 1
  if !has_cand
    if store_hazards && has_setjmp(func)
      haz = setjmp_slot_hazards(func)
      func[:volatile_slot_map] = haz[:volatile]
      func[:setjmp_guarded_slot_writes] = haz[:guarded_writes]
    return {}

  # Scan all instructions for setjmp and non-load/store uses
  saw_setjmp = false
  bi = 0
  while bi < func[:blocks].size()
    instrs = func[:blocks][bi][:instructions]
    ii = 0
    while ii < instrs.size()
      inst = instrs[ii]
      kid = ccall_nobox("w_wire_kind_extern", inst) ## i64
      case kid
      when WIRE_KIND_STORE_I64, WIRE_KIND_LOAD_I64, WIRE_KIND_STORE_DOUBLE, WIRE_KIND_LOAD_DOUBLE, WIRE_KIND_STORE_FLOAT, WIRE_KIND_LOAD_FLOAT, WIRE_KIND_STORE_I128, WIRE_KIND_LOAD_I128, WIRE_KIND_BR, WIRE_KIND_COND_BR, WIRE_KIND_SWITCH_I64, WIRE_KIND_RET_I64, WIRE_KIND_RET_VOID, WIRE_KIND_STRING_I64, WIRE_KIND_SYMBOL_I64, WIRE_KIND_CALL_LOC_SET_COL
        ii += 1
        next
      when WIRE_KIND_CALL_DIRECT_I64
        args = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_I64_ARGS)
        if args != nil
          ai = 0
          while ai < wire_sequence_size(args)
            arg = wire_sequence_get(args, ai)
            if type(arg) == "String" && arg.byte_at(1) == 118 && promotable[arg] == true
              promotable[arg] = false
            ai += 1
      when WIRE_KIND_CALL_DIRECT_VOID, WIRE_KIND_CALL_DIRECT_PTR, WIRE_KIND_CALL_METHOD_I64
        args = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_VOID_ARGS)
        if args != nil
          ai = 0
          while ai < wire_sequence_size(args)
            arg = wire_sequence_get(args, ai)
            if type(arg) == "String" && arg.byte_at(1) == 118 && promotable[arg] == true
              promotable[arg] = false
            ai += 1
      when WIRE_KIND_CALL_DIRECT_I128, WIRE_KIND_MEMO_CALL1_I64, WIRE_KIND_MEMO_CALL2_I64
        args = wire_get(inst, :args)
        if args != nil
          ai = 0
          while ai < wire_sequence_size(args)
            arg = wire_sequence_get(args, ai)
            if type(arg) == "String" && arg.byte_at(1) == 118 && promotable[arg] == true
              promotable[arg] = false
            ai += 1
      when WIRE_KIND_SETJMP
        saw_setjmp = true
      when WIRE_KIND_PTR_TO_I64
        val = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_PTR_TO_I64_VALUE)
        if promotable[val] == true
          promotable[val] = false
      when WIRE_KIND_STORE_PTR
        dest = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_PTR_DEST)
        if promotable[dest] == true
          promotable[dest] = false
      when WIRE_KIND_LOAD_PTR
        ptr = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_PTR_PTR)
        if promotable[ptr] == true
          promotable[ptr] = false
      when WIRE_KIND_CALL_DIRECT_I64_PTR1, WIRE_KIND_CALL_DIRECT_VOID_PTR1
        arg = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_CALL_DIRECT_I64_PTR1_ARG)
        if promotable[arg] == true
          promotable[arg] = false
      ii += 1
    bi += 1

  if saw_setjmp
    haz = precomputed_hazards
    if haz == nil
      haz = setjmp_slot_hazards(func)
    if store_hazards
      func[:volatile_slot_map] = haz[:volatile]
      func[:setjmp_guarded_slot_writes] = haz[:guarded_writes]
    vkeys = haz[:volatile].keys()
    vi = 0
    while vi < vkeys.size()
      vptr = vkeys[vi]
      if promotable[vptr] == true
        promotable[vptr] = false
      vi += 1

  # Return set of promotable pointer names
  result = {}
  si = 0
  while si < slot_names.size()
    ptr = slots[slot_names[si]]
    if promotable[ptr] == true
      result[ptr] = slot_names[si]
    si += 1
  result

# Find which blocks define (store to) each promotable variable.

-> find_var_defs(func, promotable)
  defs = {}  # ptr → [block_index, ...]
  last_def = {}
  bi = 0
  while bi < func[:blocks].size()
    instrs = func[:blocks][bi][:instructions]
    ii = 0
    while ii < instrs.size()
      inst = instrs[ii]
      kid = ccall_nobox("w_wire_kind_extern", inst) ## i64
      if kid == WIRE_KIND_STORE_I64 || kid == WIRE_KIND_STORE_DOUBLE || kid == WIRE_KIND_STORE_FLOAT || kid == WIRE_KIND_STORE_I128
        ptr = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_I64_PTR)
        if promotable[ptr] != nil && last_def[ptr] != bi
          last_def[ptr] = bi
          if defs[ptr] == nil
            defs[ptr] = []
          defs[ptr].push(bi)
      ii += 1
    bi += 1
  defs

# Scan blocks once to collect deduplicated definition blocks (`var_defs`) and
# upward-exposed load blocks (`ue_loads`) for promotable variables.
-> find_var_defs_and_ue_loads(func, promotable)
  defs = {}
  ue_loads = {}
  last_def = {}
  last_ue = {}
  has_non_entry_def = false
  bi = 0
  while bi < func[:blocks].size()
    instrs = func[:blocks][bi][:instructions]
    ii = 0
    while ii < instrs.size()
      inst = instrs[ii]
      kid = ccall_nobox("w_wire_kind_extern", inst) ## i64
      if kid == WIRE_KIND_STORE_I64 || kid == WIRE_KIND_STORE_DOUBLE || kid == WIRE_KIND_STORE_FLOAT || kid == WIRE_KIND_STORE_I128
        ptr = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_I64_PTR)
        if promotable[ptr] != nil && last_def[ptr] != bi
          last_def[ptr] = bi
          if defs[ptr] == nil
            defs[ptr] = []
          defs[ptr].push(bi)
          if bi > 0
            has_non_entry_def = true
      elsif kid == WIRE_KIND_LOAD_I64 || kid == WIRE_KIND_LOAD_DOUBLE || kid == WIRE_KIND_LOAD_FLOAT || kid == WIRE_KIND_LOAD_I128
        ptr = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_I64_PTR)
        if promotable[ptr] != nil && last_def[ptr] != bi && last_ue[ptr] != bi
          last_ue[ptr] = bi
          if ue_loads[ptr] == nil
            ue_loads[ptr] = []
          ue_loads[ptr].push(bi)
      ii += 1
    bi += 1
  {defs: defs, ue_loads: ue_loads, has_non_entry_def: has_non_entry_def}

# Place phi nodes at dominance frontiers for each variable.
# Returns phi_placements: block_index → [{ptr, temp}, ...]

-> place_phi_nodes(func, promotable, var_defs, df, ue_loads = nil, cfg = nil)
  placements = {}  # block_index → [ptr, ...]
  ptrs = promotable.keys()
  preds = cfg == nil ? nil : cfg[:preds]
  pi = 0
  while pi < ptrs.size()
    ptr = ptrs[pi]
    vd = var_defs[ptr]
    if vd != nil
      # Fast check: if no definition block has a dominance frontier (e.g.
      # variables defined only in entry block 0), no phi node can ever be placed.
      has_df = false
      di = 0
      while di < vd.size()
        frontiers = df[vd[di]]
        if frontiers != nil && frontiers.size() > 0
          has_df = true
          break
        di += 1
      if has_df
        # Live-in pruning: if upward-exposed load blocks are provided, only
        # place phis at dominance-frontier blocks where `ptr` is live-in.
        live_in = nil
        skip_var = false
        if ue_loads != nil && preds != nil
          ue = ue_loads[ptr]
          if ue == nil
            skip_var = true
          else
            kill_set = {}
            di = 0
            while di < vd.size()
              kill_set[vd[di]] = true
              di += 1
            live_in = {}
            lw = []
            ui = 0
            while ui < ue.size()
              u = ue[ui]
              live_in[u] = true
              lw.push(u)
              ui += 1
            lwi = 0
            while lwi < lw.size()
              curr = lw[lwi]
              lwi += 1
              cpreds = preds[curr]
              cpi = 0
              while cpi < cpreds.size()
                pred = cpreds[cpi]
                if kill_set[pred] != true && live_in[pred] != true
                  live_in[pred] = true
                  lw.push(pred)
                cpi += 1
        if !skip_var
          vd_set = {}
          worklist = []
          di = 0
          while di < vd.size()
            worklist.push(vd[di])
            vd_set[vd[di]] = true
            di += 1
          placed = {}  # blocks where phi already placed
          wi = 0
          while wi < worklist.size()
            block_idx = worklist[wi]
            frontiers = df[block_idx]
            if frontiers != nil
              fi = 0
              while fi < frontiers.size()
                fb = frontiers[fi]
                if placed[fb] != true && (live_in == nil || live_in[fb] == true)
                  placed[fb] = true
                  if placements[fb] == nil
                    placements[fb] = []
                  placements[fb].push(ptr)
                  # If this block didn't already define the var, add to worklist
                  if vd_set[fb] != true
                    worklist.push(fb)
                fi += 1
            wi += 1
    pi += 1
  placements

# Fast single-block mem2reg rename (no CFG, dominator tree, or phi nodes needed).

-> ssa_rename_single_block(func, promotable)
  instrs = func[:blocks][0][:instructions]
  new_instrs = []
  current_val = {}
  subst = {}
  subst_count = 0
  ii = 0
  while ii < instrs.size()
    inst = instrs[ii]
    if subst_count > 0
      inst = apply_subst(inst, subst, subst_count)
    kid = ccall_nobox("w_wire_kind_extern", inst) ## i64
    if kid == WIRE_KIND_STORE_I64 || kid == WIRE_KIND_STORE_DOUBLE || kid == WIRE_KIND_STORE_FLOAT || kid == WIRE_KIND_STORE_I128
      ptr = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_I64_PTR)
      if promotable[ptr] != nil
        current_val[ptr] = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_I64_VALUE)
      else
        new_instrs.push(inst)
    elsif kid == WIRE_KIND_LOAD_I64 || kid == WIRE_KIND_LOAD_DOUBLE || kid == WIRE_KIND_LOAD_FLOAT || kid == WIRE_KIND_LOAD_I128
      ptr = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_I64_PTR)
      if promotable[ptr] != nil
        val = current_val[ptr]
        if val == nil
          val = ssa_default_val_for_ptr(func, promotable, ptr)
        subst[ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_I64_TEMP)] = val
        subst_count += 1
      else
        new_instrs.push(inst)
    else
      new_instrs.push(inst)
    ii += 1
  func[:blocks][0][:instructions] = new_instrs
  func[:promoted_vars] = promotable

# Rename variables: walk dominator tree, replace store/load with SSA values.
# Inserts phi_ssa instructions at block starts and fills in incoming values.

-> ssa_rename(func, cfg_analysis, promotable, phi_placements)
  cfg = cfg_analysis[:cfg]
  idom = cfg_analysis[:idom]
  blocks = func[:blocks]
  n = blocks.size()
  has_phis = phi_placements.size() > 0
  rename_profile = nil
  if cfg_analysis[:ssa_rename_profile] != nil
    rename_profile = cfg_analysis[:ssa_rename_profile]

  # Build dominator tree children (for DFS traversal)
  setup_started_at = nil
  if rename_profile != nil
    setup_started_at = clock()
  dom_children = []
  i = 0
  while i < n
    dom_children.push([])
    i += 1
  i = 1
  while i < n
    if idom[i] != -1 && idom[i] != i
      dom_children[idom[i]].push(i)
    i += 1

  # current_def[ptr] = stack of current SSA values
  current_def = {}
  ptrs = promotable.keys()
  pi = 0
  while pi < ptrs.size()
    current_def[ptrs[pi]] = []
    pi += 1

  # phi_temps[block_index] = {ptr → temp_name}
  phi_temps = {}

  # Pre-assign temps for all phi nodes
  if has_phis
    bi = 0
    while bi < n
      if phi_placements[bi] != nil
        phi_temps[bi] = {}
        pphi = phi_placements[bi]
        ppi = 0
        while ppi < pphi.size()
          ptr = pphi[ppi]
          temp = next_temp(func)
          phi_temps[bi][ptr] = temp
          ppi += 1
      bi += 1
  if rename_profile != nil
    rename_profile[:setup_secs] = rename_profile[:setup_secs] + (clock() - setup_started_at)

  # phi_incoming[block_index] = {ptr → [value, label, value, label, ...]}
  phi_incoming = {}

  # Function-wide load-elimination subst (temp → replacement value).
  subst = {}
  subst_count = 0

  # DFS walk of dominator tree (iterative)
  # Stack entries: [block_index, phase, trail_mark]
  # phase 0: process block, push children
  # phase 1: pop definitions from def_trail back to trail_mark
  stack = [[0, 0, 0]]
  def_trail = []
  visited = []
  i = 0
  while i < n
    visited.push(false)
    i += 1

  while stack.size() > 0
    top = stack[stack.size() - 1]
    block_idx = top[0]
    phase = top[1]

    if phase == 1
      # Restore definition stacks
      restore_started_at = nil
      if rename_profile != nil
        restore_started_at = clock()
      trail_mark = top[2]
      stack.pop()
      while def_trail.size() > trail_mark
        dp = def_trail.pop()
        current_def[dp].pop()
      if rename_profile != nil
        rename_profile[:restore_secs] = rename_profile[:restore_secs] + (clock() - restore_started_at)
      next

    # phase 0: process this block
    if visited[block_idx] == true
      stack.pop()
      next
    top[1] = 1  # mark for phase 1 on return
    top[2] = def_trail.size()
    visited[block_idx] = true

    # Push phi definitions
    if has_phis && phi_temps[block_idx] != nil
      pphi = phi_placements[block_idx]
      ppi = 0
      while ppi < pphi.size()
        ptr = pphi[ppi]
        temp = phi_temps[block_idx][ptr]
        current_def[ptr].push(temp)
        def_trail.push(ptr)
        ppi += 1

    # Process instructions: replace stores and loads with direct substitution.
    instrs = blocks[block_idx][:instructions]
    new_instrs = []
    instrs_started_at = nil
    if rename_profile != nil
      instrs_started_at = clock()
    ii = 0
    while ii < instrs.size()
      inst = instrs[ii]
      # Apply pending substitutions to this instruction
      if subst_count > 0
        inst = wire_try_fold_box_call(func, apply_subst(inst, subst, subst_count))
      kid = ccall_nobox("w_wire_kind_extern", inst) ## i64

      if kid == WIRE_KIND_STORE_I64 || kid == WIRE_KIND_STORE_DOUBLE || kid == WIRE_KIND_STORE_FLOAT || kid == WIRE_KIND_STORE_I128
        ptr = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_I64_PTR)
        if promotable[ptr] != nil
          # Store to promotable var: push new definition, skip instruction
          current_def[ptr].push(ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_I64_VALUE))
          def_trail.push(ptr)
        else
          new_instrs.push(inst)
      elsif kid == WIRE_KIND_LOAD_I64 || kid == WIRE_KIND_LOAD_DOUBLE || kid == WIRE_KIND_LOAD_FLOAT || kid == WIRE_KIND_LOAD_I128
        ptr = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_I64_PTR)
        if promotable[ptr] != nil
          # Load from promotable var: substitute directly, skip instruction
          def_stack = current_def[ptr]
          lt = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_I64_TEMP)
          if def_stack.size() > 0
            subst[lt] = def_stack[def_stack.size() - 1]
          else
            subst[lt] = ssa_default_val_for_ptr(func, promotable, ptr)
          subst_count += 1
        else
          new_instrs.push(inst)
      else
        new_instrs.push(inst)
      ii += 1
    if rename_profile != nil
      rename_profile[:instr_secs] = rename_profile[:instr_secs] + (clock() - instrs_started_at)

    blocks[block_idx][:instructions] = new_instrs

    # Fill in phi incoming values for successor blocks
    if has_phis
      successors = cfg[:succs][block_idx]
      incoming_started_at = nil
      if rename_profile != nil
        incoming_started_at = clock()
      si = 0
      while si < successors.size()
        succ = successors[si]
        if phi_temps[succ] != nil
          if phi_incoming[succ] == nil
            phi_incoming[succ] = {}
          pphi = phi_placements[succ]
          ppi = 0
          while ppi < pphi.size()
            ptr = pphi[ppi]
            def_stack = current_def[ptr]
            val = nil
            if def_stack.size() > 0
              val = def_stack[def_stack.size() - 1]
            else
              val = ssa_default_val_for_ptr(func, promotable, ptr)
            if phi_incoming[succ][ptr] == nil
              phi_incoming[succ][ptr] = []
            phi_incoming[succ][ptr].push(val)
            phi_incoming[succ][ptr].push(blocks[block_idx][:label])
            ppi += 1
        si += 1
      if rename_profile != nil
        rename_profile[:incoming_secs] = rename_profile[:incoming_secs] + (clock() - incoming_started_at)

    # Push children in reverse order (so leftmost child is processed first)
    children = dom_children[block_idx]
    ci = children.size() - 1
    while ci >= 0
      child = children[ci]
      if visited[child] != true
        stack.push([child, 0, 0])
      ci -= 1

  # Conservatively rewrite any unreachable blocks too.
  bi = 0
  while bi < n
    if visited[bi] != true
      instrs = blocks[bi][:instructions]
      new_instrs = []
      u_subst = {}
      u_subst_count = 0
      local_defs = {}
      ii = 0
      while ii < instrs.size()
        inst = instrs[ii]
        if u_subst_count > 0
          inst = wire_try_fold_box_call(func, apply_subst(inst, u_subst, u_subst_count))
        kid = ccall_nobox("w_wire_kind_extern", inst) ## i64
        if kid == WIRE_KIND_STORE_I64 || kid == WIRE_KIND_STORE_DOUBLE || kid == WIRE_KIND_STORE_FLOAT || kid == WIRE_KIND_STORE_I128
          ptr = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_I64_PTR)
          if promotable[ptr] != nil
            local_defs[ptr] = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_STORE_I64_VALUE)
          else
            new_instrs.push(inst)
        elsif kid == WIRE_KIND_LOAD_I64 || kid == WIRE_KIND_LOAD_DOUBLE || kid == WIRE_KIND_LOAD_FLOAT || kid == WIRE_KIND_LOAD_I128
          ptr = ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_I64_PTR)
          if promotable[ptr] != nil
            val = local_defs[ptr]
            if val == nil
              val = ssa_default_val_for_ptr(func, promotable, ptr)
            u_subst[ccall_rawargs("w_wire_slot_load", inst, WIRE_SLOT_LOAD_I64_TEMP)] = val
            u_subst_count += 1
          else
            new_instrs.push(inst)
        else
          new_instrs.push(inst)
        ii += 1
      blocks[bi][:instructions] = new_instrs
    bi += 1

  # Insert phi_ssa instructions at block starts (validate incoming count)
  if has_phis
    emit_phi_started_at = nil
    if rename_profile != nil
      emit_phi_started_at = clock()
    bi = 0
    while bi < n
      if phi_temps[bi] != nil
        pphi = phi_placements[bi]
        phi_instrs = []
        ppi = 0
        while ppi < pphi.size()
          ptr = pphi[ppi]
          temp = phi_temps[bi][ptr]
          incoming = []
          if phi_incoming[bi] != nil && phi_incoming[bi][ptr] != nil
            incoming = phi_incoming[bi][ptr]
          # Always emit phi if there are incoming values
          if incoming.size() > 0
            phi_instrs.push(wire_make_phi_ssa(incoming, temp))
          ppi += 1
        # Prepend phi instructions before existing block instructions
        old_instrs = blocks[bi][:instructions]
        new_block_instrs = []
        pii = 0
        while pii < phi_instrs.size()
          new_block_instrs.push(phi_instrs[pii])
          pii += 1
        oii = 0
        while oii < old_instrs.size()
          new_block_instrs.push(old_instrs[oii])
          oii += 1
        blocks[bi][:instructions] = new_block_instrs
      bi += 1
    if rename_profile != nil
      rename_profile[:emit_phi_secs] = rename_profile[:emit_phi_secs] + (clock() - emit_phi_started_at)

  # Mark promoted vars so emitter skips their allocas
  func[:promoted_vars] = promotable

# Top-level SSA conversion entry point.

-> ssa_convert(func, cfg_analysis, profile = nil, precomputed_promotable = nil, pre_pruned_promotable = nil)
  promotable = precomputed_promotable
  if promotable == nil
    promotable_started_at = nil
    if profile != nil
      promotable_started_at = clock()
    promotable = find_promotable_vars(func)
    if profile != nil
      profile[:promotable_secs] = profile[:promotable_secs] + (clock() - promotable_started_at)
  if promotable.size() == 0
    return nil
  if profile != nil
    profile[:ssa_functions] = profile[:ssa_functions] + 1
    profile[:promotable_var_count] = profile[:promotable_var_count] + promotable.size()
  if func[:blocks].size() == 1
    rename_started_at = nil
    if profile != nil
      rename_started_at = clock()
    ssa_rename_single_block(func, promotable)
    if profile != nil
      profile[:rename_secs] = profile[:rename_secs] + (clock() - rename_started_at)
    return nil
  phi_placements = {}
  if pre_pruned_promotable != nil
    promotable = pre_pruned_promotable
    if promotable.size() == 0
      return nil
  else
    var_defs_started_at = nil
    if profile != nil
      var_defs_started_at = clock()
    scan_info = find_var_defs_and_ue_loads(func, promotable)
    var_defs = scan_info[:defs]
    ue_loads = scan_info[:ue_loads]
    if profile != nil
      profile[:var_defs_secs] = profile[:var_defs_secs] + (clock() - var_defs_started_at)
    df = cfg_analysis[:dominance_frontiers]
    phi_started_at = nil
    if profile != nil
      phi_started_at = clock()
    if scan_info[:has_non_entry_def]
      phi_placements = place_phi_nodes(func, promotable, var_defs, df, ue_loads, cfg_analysis[:cfg])

    # This mem2reg pass substitutes dominating load/store traffic directly and
    # uses live-in pruned phi placement to detect variables that genuinely merge
    # across control-flow joins. Variables that require a live merge phi stay in
    # memory (allowing loop_carried_releases / owned_slot_releases to manage heap
    # lifetimes and LLVM's mem2reg to construct typed phis), while branch-local
    # or loop-body-local variables that are dead at joins are promoted.
    if phi_placements.size() > 0
      phi_ptrs = {}
      phi_blocks = phi_placements.keys()
      pbi = 0
      while pbi < phi_blocks.size()
        pptrs = phi_placements[phi_blocks[pbi]]
        ppi = 0
        while ppi < pptrs.size()
          phi_ptrs[pptrs[ppi]] = true
          ppi += 1
        pbi += 1

      pruned = {}
      pkeys = promotable.keys()
      pi = 0
      while pi < pkeys.size()
        ptr = pkeys[pi]
        if phi_ptrs[ptr] != true
          pruned[ptr] = promotable[ptr]
        pi += 1

      promotable = pruned
      if promotable.size() == 0
        return nil

      # Phi placement is independent per variable. Every variable with a phi
      # was just removed, so the retained set cannot acquire a new placement;
      # rescanning definitions/frontiers only rediscovers the empty set.
      phi_placements = {}

    if profile != nil
      profile[:phi_secs] = profile[:phi_secs] + (clock() - phi_started_at)
      phi_blocks = phi_placements.keys()
      profile[:phi_block_count] = profile[:phi_block_count] + phi_blocks.size()
      pbi = 0
      while pbi < phi_blocks.size()
        profile[:phi_count] = profile[:phi_count] + phi_placements[phi_blocks[pbi]].size()
        pbi += 1
  # Debug: log phi placements for functions with promotable vars
  rename_started_at = nil
  if profile != nil
    if profile[:rename_profile] == nil
      profile[:rename_profile] = {
        setup_secs: 0,
        restore_secs: 0,
        instr_secs: 0,
        incoming_secs: 0,
        emit_phi_secs: 0
      }
    cfg_analysis[:ssa_rename_profile] = profile[:rename_profile]
    rename_started_at = clock()
  ssa_rename(func, cfg_analysis, promotable, phi_placements)
  if profile != nil
    profile[:rename_secs] = profile[:rename_secs] + (clock() - rename_started_at)
    cfg_analysis[:ssa_rename_profile] = nil
  nil

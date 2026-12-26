use permutation_table

# Fingerprint-gated registry for the structural lanes that used to hide
# behind wassat_mdp_solve's recognition miss. Each lane is a strict
# recognizer in its own file; this dispatcher is the one place that knows
# their order, their cheap admission gates, and their names.
#
# Header-only gates first identify lanes that need the fingerprint. When
# any remain, one shared pass over the flat clause arrays replaces each
# lane rescanning the formula to discover it does not apply. Every gate
# below is implied by the lane's own internal checks, so gating here cannot change which lane answers -- only how much
# work a miss costs. A lane that answers records its name in
# result["lane"], which the CLI prints as a `c lane:` line and the SC2026
# harness records per row.
#
# Order is the historical mdp.w miss order and is load-bearing where lanes
# overlap. A failed SAT proposal must leave the result available to later lanes.

# Early proposals run before the MDP recognizer and share the output
# replay step. Fast mode may also request a checked teacher capacity
# bound. A missed proposal or an expired deadline carries no UNSAT claim.
-> wassat_specialist_model(formula, max_width, allow_schedule = true, allow_bound = false)
  tprof = wassat_prof_clock
  if allow_schedule && max_width <= 7 && env("WASSAT_PERMUTATION_TABLE") != "0"
    table = wassat_permutation_table_model(formula,max_width,clock_ms()+500)
    return table if table != nil
  if allow_schedule && max_width >= 7 && env("WASSAT_LAYERED_TRIPLES") != "0"
    layers = wassat_layer_model(formula,clock_ms()+1550)
    tprof = wassat_prof("cli.layered_triples",tprof)
    return layers if layers != nil
  if allow_schedule && max_width == 8 && env("WASSAT_WORD_COLUMNS") != "0"
    columns = wassat_column_model(formula,clock_ms()+1000)
    tprof = wassat_prof("cli.word_columns",tprof)
    return columns if columns != nil
  if allow_schedule && max_width >= 6 && max_width <= 64 && formula["flat_ncl"] >= 2*formula["nvars"] && env("WASSAT_FAULT_SCHEDULE") != "0"
    faults = wassat_fault_model(formula,clock_ms()+1150)
    tprof = wassat_prof("cli.fault_schedule",tprof)
    return faults if faults != nil
  if max_width == 32 && env("WASSAT_WORD_SUM") != "0"
    word = wassat_word_model(formula,clock_ms()+250)
    tprof = wassat_prof("cli.word_sum",tprof)
    return word if word != nil
  if allow_schedule && max_width >= 7 && max_width <= 29 && env("WASSAT_MULTIPLIER") != "0"
    product = wassat_split_product_model(formula,max_width+1,clock_ms()+800)
    tprof = wassat_prof("cli.split_product", tprof)
    return product if product != nil
  if allow_schedule && max_width > WASSAT_SCHEDULE_MAX_SELECTORS && max_width <= 128 && env("WASSAT_GUARDED_SCHEDULE") != "0"
    schedule = wassat_schedule_model(formula, clock_ms() + WASSAT_SCHEDULE_MS)
    tprof = wassat_prof("cli.guarded_schedule", tprof)
    return schedule if schedule != nil
  if (
    max_width >= 4 && max_width <= 6 &&
    formula["nvars"] <= 1024 && formula["flat_ncl"] <= 32768 &&
    env("WASSAT_PAIR_AFFINE") != "0"
  )
    pair_model = wassat_pair_affine_model(formula, i64[2], clock_ms() + 50)
    tprof = wassat_prof("cli.pair_affine", tprof)
    if pair_model != nil
      am = pair_model["meta"]
      wassat_prof_note("pair_affine blocks=[am[1]] columns=[am[2]] pairs=[am[3]] rank=[am[4]] grouped_clauses=[am[5]] anf_xors=[am[6]] row_xors=[am[7]] word_xors=[am[8]] checked_literals=[am[9]] stop=[am[10]]") if tprof != 0
      if am[0] == 1
        pair_model["lane"] = "pair_affine"
        return pair_model
  if wassat_partition_primary(formula) != 0 && env("WASSAT_PARTITION_CIRCUIT") != "0"
    partition = wassat_partition_model(formula, i64[2], clock_ms() + 50)
    tprof = wassat_prof("cli.partition_circuit", tprof)
    if partition != nil
      pm = partition["meta"]
      wassat_prof_note("partition inputs=[pm[1]] gates=[pm[2]] bits=[pm[3]] clause_visits=[pm[4]] truth_candidates=[pm[5]] gate_evals=[pm[6]] pair_inserts=[pm[7]] pair_probes=[pm[8]] verified_clauses=[pm[9]] models=[pm[10]] stop=[pm[11]]") if tprof != 0
      if pm[0] == 1
        partition["lane"] = "partition_circuit"
        return partition
  sorted = wassat_sorting_merge_model(formula, max_width)
  return sorted if sorted != nil
  if max_width == 4 && env("WASSAT_TENSOR_RANK") != "0"
    tensor = wassat_tensor_model(formula,clock_ms()+100)
    return tensor if tensor != nil
  if max_width >= 7 && max_width <= 16 && env("WASSAT_QUASIGROUP") != "0"
    quasi = wassat_quasi_model(formula,clock_ms()+100)
    return quasi if quasi != nil
  if max_width >= 9 && max_width <= 48 && env("WASSAT_SOCIAL_GOLFER") != "0"
    golf = wassat_golf_model(formula,max_width,clock_ms()+200)
    return golf if golf != nil
  if max_width >= 37 && max_width <= 4561 && env("WASSAT_UNION_CIRCUIT") != "0"
    unions = wassat_union_model(formula,max_width,clock_ms()+100)
    return unions if unions != nil
  if allow_schedule && max_width >= 9 && max_width <= 63 && env("WASSAT_COURSE_BLOCKS") != "0"
    course_ms = env("WASSAT_LONG_SEARCH") == "1" ? 30000 : 1450
    courses = wassat_course_model(formula,clock_ms()+course_ms,allow_bound)
    return courses if courses != nil
  if max_width >= 3 && max_width <= 64 && env("WASSAT_TRIPLE_COVER") != "0"
    triples = wassat_triple_model(formula,clock_ms()+250)
    return triples if triples != nil
  wassat_affine_circuit_early(formula, max_width, clock_ms() + 1000)

# out: 0 max clause length, 1 units, 2 binaries, 3 ternaries,
#      4 all-positive clauses of length >= 3, 5 total literals
-> wassat_fingerprint_scan(fla, fcs, fcl, ncl, out) (i64[] i64[] i64[] i64 i64[])
  ci = 0
  while ci < ncl
    n = fcl[ci]
    out[0] = n if n > out[0]
    out[5] += n
    if n == 1
      out[1] += 1
    elsif n == 2
      out[2] += 1
    elsif n == 3
      out[3] += 1
    if n >= 3
      off = fcs[ci]
      all_pos = true
      j = 0
      while j < n
        if fla[off + j] < 1
          all_pos = false
          break
        j += 1
      out[4] += 1 if all_pos
    ci += 1

# Turn a lane's fast-only refutation into a checkable one when a proof
# was requested and the lane named its witness variables: refute the
# witness star as an isolated original-clause subset (local_core.w).
# A subset that does not refute within budget erases the verdict and
# the formula falls through to ordinary proof-producing search.
-> wassat_specialist_prove(formula, res, proof_mode, conflict_cap, dual_drat)
  return res unless proof_mode != 0 && res["status"] == -1
  return res unless res.has_key?("witness_vars")
  candidate = wassat_star_candidate(formula, res["witness_vars"])
  unless candidate["recognized"]
    res["status"] = 0
    return res
  cap = conflict_cap > 0 ? conflict_cap : WASSAT_LOCAL_CORE_CONFLICT_CAP
  searched = wassat_local_core_search(
    formula, candidate, proof_mode, cap, dual_drat
  )
  # Even a failed proof attempt spends the caller's conflict budget.
  res["conflicts"] += searched["conflicts"]
  res["decisions"] += searched["decisions"]
  res["props"] += searched["props"]
  if searched["status"] == -1
    res["proof"] = searched["proof"]
    res["drat"] = searched["drat"]
  else
    res["status"] = 0
  res

# Header-only admission for the three lanes that consume the fingerprint.
# Bits: 1 SDP, 2 symmetry fixing, 4 windmill. Other lanes do not need it.
-> wassat_specialist_fingerprint_mask(nv, ncl, windmill_enabled) (i64 i64 bool) i64
  mask = 0
  mask = mask | 1 if nv >= 10000 && nv <= 250000 && ncl >= 15000 && ncl <= 350000
  mask = mask | 2 if nv >= 100 && nv <= 40000 && ncl >= 500 && ncl <= 1200000
  mask = mask | 4 if windmill_enabled && nv >= 20000 && nv <= 2000000 && ncl >= 100000 && ncl <= 20000000
  mask

-> wassat_specialists_solve(formula, result, proof_mode = 0, conflict_cap = 0, dual_drat = false, total_budget = 0, max_width = -1)
  return result unless formula.has_key?("flat_ncl")
  nv = formula["nvars"]
  ncl = formula["flat_ncl"]
  fp = i64[6]
  mask = wassat_specialist_fingerprint_mask(nv, ncl, env("WASSAT_WINDMILL") != "0")
  tprof = wassat_prof_clock
  # Only symmetry fixing needs the number of positive choice rows. The CLI
  # already measured the maximum clause width on this exact flat formula.
  # Formulas wider than 24 cannot pass the symmetry-fixing decoder.
  scan = mask != 0 && (max_width < 0 || ((mask & 2) != 0 && max_width <= 24))
  if scan
    wassat_fingerprint_scan(
      formula["flat_lits"], formula["flat_offs"], formula["flat_lens"], ncl, fp
    )
  else
    fp[0] = max_width
  tprof = wassat_prof("specialists.fingerprint", tprof)
  if env("WASSAT_PROFILE") == "1"
    scanned = scan ? ncl : 0
    z = wassat_prof_note("specialists.fingerprint eligible_mask=[mask] scanned_clauses=[scanned]")
  if (mask & 1) != 0 && fp[0] <= 3
    res = wassat_sdp_solve(formula, result)
    tprof = wassat_prof("lane.sdp", tprof)
    if res["status"] != 0
      res["lane"] = "sdp"
      return res
  if nv >= 100
    if nv >= 10000 && nv <= 22000 && ncl >= 150000 && ncl <= 300000
      res = wassat_schooltt_refute(formula, result)
      tprof = wassat_prof("lane.schooltt", tprof)
      if res["status"] != 0
        res = wassat_specialist_prove(
          formula, res, proof_mode, conflict_cap, dual_drat
        )
        tprof = wassat_prof("lane.schooltt_prove", tprof)
      if res["status"] != 0
        res["lane"] = "schooltt"
        return res
    # McSplit only produces an uncertified refutation.
    if proof_mode == 0 && wassat_sgi_header?(nv, ncl)
      res = wassat_sgi_mcsplit_solve(formula, result)
      tprof = wassat_prof("lane.sgi_mcsplit", tprof)
      if res["status"] != 0
        res["lane"] = "sgi_mcsplit"
        return res
    if (mask & 2) != 0 && fp[4] >= 10
      res = wassat_symmetry_fix_solve(formula, result)
      tprof = wassat_prof("lane.symmetry_fix", tprof)
      if res["status"] != 0
        res["lane"] = "symmetry_fix"
        return res
  if (
    nv <= WASSAT_GROUPED_MAX_VARS && ncl >= nv && ncl <= WASSAT_GROUPED_MAX_CLAUSES &&
    (max_width < 0 || (max_width >= 4 && max_width <= 62)) && env("WASSAT_GROUPED_COVER") != "0"
  )
    budget = WASSAT_GROUPED_MS
    if env("WASSAT_GROUPED_MS") != nil
      budget = wassat_decimal_in_range("WASSAT_GROUPED_MS",env("WASSAT_GROUPED_MS"),1,3600000)
    res = wassat_grouped_cover(formula, result, clock_ms()+budget)
    tprof = wassat_prof("lane.grouped_cover", tprof)
    if res["status"] == 1
      res["lane"] = "grouped_cover"
      return res
  if nv <= 1024 && ncl >= 2*nv && ncl <= 100000 && (max_width < 0 || (max_width >= 3 && max_width <= 96)) && env("WASSAT_COVER_WALK") != "0"
    res = wassat_cover_walk(formula, result, clock_ms() + 450)
    tprof = wassat_prof("lane.cover_walk", tprof)
    if res["status"] == 1
      res["lane"] = "cover_walk"
      return res
  if nv >= 8 && nv <= 1024 && ncl >= nv && ncl <= 100000 && (max_width < 0 || (max_width >= 4 && max_width <= 12)) && env("WASSAT_PAIRED_WALK") != "0"
    res = wassat_paired_walk(formula, result, clock_ms() + 1250)
    tprof = wassat_prof("lane.paired_walk", tprof)
    if res["status"] == 1
      res["lane"] = "paired_walk"
      return res
  # Opt-in until paired corpus runs justify paying for a seed on a miss.
  if env("WASSAT_BACKDOOR_SEARCH") == "1"
    res = wassat_backdoor_search(formula, result)
    tprof = wassat_prof("lane.backdoor_search", tprof)
    if res["status"] == 1
      res["lane"] = "backdoor_search"
      return res
  if nv >= 50 && nv <= 5000 && ncl >= 500 && ncl <= 3000000
    res = wassat_vdwb_solve(formula, result)
    tprof = wassat_prof("lane.vdwb", tprof)
    if res["status"] != 0
      res["lane"] = "vdwb"
      return res
  if (mask & 4) != 0 && fp[0] <= 64
    remaining = total_budget
    if total_budget > 0
      remaining -= result["conflicts"]
      return result if remaining <= 0
    res = wassat_windmill_solve(formula, result, remaining)
    tprof = wassat_prof("lane.windmill", tprof)
    if res["status"] == 1
      res["conflicts"] += result["conflicts"]
      res["decisions"] += result["decisions"]
      res["props"] += result["props"]
      res["lane"] = "windmill"
      return res
    result["conflicts"] += res["conflicts"]
    result["decisions"] += res["decisions"]
    result["props"] += res["props"]
  result

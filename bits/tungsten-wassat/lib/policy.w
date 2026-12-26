# Automatic formula inspection and search policy.
#
# Wassat deliberately has one supported solver mode per certificate contract,
# not a collection of undocumented experiment switches. The policy below is
# deterministic from the parsed task shape, so benchmark results are
# reproducible and library callers get the same decisions as the CLI.

use cnf
use atomic_stop

# Clause-shape histogram over the parser's flat lengths:
#   [0] total literals  [1] longest clause  [2] units  [3] binary  [4] ternary
#   [5] empty input clauses
-> wassat_shape_counts(lens, ncl, out) (i64[] i64 i64[])
  i = 0
  while i < ncl
    n = lens[i]
    out[0] = out[0] + n
    out[1] = n if n > out[1]
    out[2] = out[2] + 1 if n == 1
    out[3] = out[3] + 1 if n == 2
    out[4] = out[4] + 1 if n == 3
    out[5] = out[5] + 1 if n == 0
    i += 1
  0

# Fresh histograms can use local reductions and write the output once.
# Keep wassat_shape_counts for callers accumulating into an existing buffer.
-> wassat_shape_counts_new(lens, ncl) (i64[] i64) i64[]
  total = 0
  longest = 0
  units = 0
  binary = 0
  ternary = 0
  empty = 0
  i = 0
  while i < ncl
    n = lens[i]
    total += n
    longest = n if n > longest
    units += n == 1 ? 1 : 0
    binary += n == 2 ? 1 : 0
    ternary += n == 3 ? 1 : 0
    empty += n == 0 ? 1 : 0
    i += 1
  out = i64[8]
  out[0] = total
  out[1] = longest
  out[2] = units
  out[3] = binary
  out[4] = ternary
  out[5] = empty
  out

-> wassat_shape_counts_new_32(lens, ncl) (i32[] i64) i64[]
  total = 0 ## i64
  longest = 0 ## i64
  units = 0 ## i64
  binary = 0 ## i64
  ternary = 0 ## i64
  empty = 0 ## i64
  i = 0 ## i64
  while i < ncl
    n = lens[i] ## i64
    total += n
    longest = n if n > longest
    units += n == 1 ? 1 : 0
    binary += n == 2 ? 1 : 0
    ternary += n == 3 ? 1 : 0
    empty += n == 0 ? 1 : 0
    i += 1
  out = i64[8]
  out[0] = total
  out[1] = longest
  out[2] = units
  out[3] = binary
  out[4] = ternary
  out[5] = empty
  out

-> wassat_shape_counts_offs_32(offs, ncl) (i32[] i64) i64[]
  total = 0 ## i64
  longest = 0 ## i64
  units = 0 ## i64
  binary = 0 ## i64
  ternary = 0 ## i64
  empty = 0 ## i64
  i = 0 ## i64
  while i < ncl
    n = (offs[i + 1] - offs[i]) ## i64
    total += n
    longest = n if n > longest
    units += n == 1 ? 1 : 0
    binary += n == 2 ? 1 : 0
    ternary += n == 3 ? 1 : 0
    empty += n == 0 ? 1 : 0
    i += 1
  out = i64[8]
  out[0] = total
  out[1] = longest
  out[2] = units
  out[3] = binary
  out[4] = ternary
  out[5] = empty
  out

# Called only when the shape pass counted an empty clause. Return its
# one-based original clause id for a one-step hinted refutation.
-> wassat_first_empty_clause(lens, ncl) (i64[] i64) i64
  i = 0
  while i < ncl
    return i + 1 if lens[i] == 0
    i += 1
  0

-> wassat_first_empty_clause_32(lens, ncl) (i32[] i64) i64
  i = 0 ## i64
  while i < ncl
    return i + 1 if lens[i] == 0
    i += 1
  0

-> wassat_first_empty_clause_offs_32(offs, ncl) (i32[] i64) i64
  i = 0 ## i64
  while i < ncl
    return i + 1 if offs[i + 1] == offs[i]
    i += 1
  0

-> wassat_decimal_in_range(flag, token, minimum, maximum)
  raise "[flag] requires a non-negative decimal integer, got '[token]'" unless wassat_unsigned_decimal?(token)
  value = 0
  n = token.size
  i = 0
  while i < n
    digit = token.byte_at(i) - 48
    if value > (maximum - digit) / 10
      raise "[flag] needs [minimum]..[maximum], got '[token]'"
    value = value * 10 + digit
    i += 1
  unless value >= minimum && value <= maximum
    raise "[flag] needs [minimum]..[maximum], got [value]"
  value

# Whether a solver that has been ASKED to simplify (Wassat#simplify_raw)
# runs each of the two techniques. Which solvers are asked is a separate
# decision and belongs to the coordinator — see wassat_raw_race.
WASSAT_SUBST_DEFAULT = true
WASSAT_CONGRUENCE_DEFAULT = true

# Rollout branching (lookahead_candidates) is admitted for "one long choice
# plus many binary exclusions" only while a variable occurs in at most this
# many long clauses on average. The admitted SC2025/SC2026 members sit at 1-4,
# the covering formulas it must not take at 120+; see lookahead_candidates.
WASSAT_LOOKAHEAD_CHOICE_DENSITY = 8

# ---- adaptive race allocation (DORMANT: measured null) ------------------------
#
# The raw-kernel race allocates its arms from a hard-coded diversity matrix
# (see wassat_race_build). These numbers turn that one-shot allocation into a
# ROUND-BASED one: arms run a slice, stop at a barrier, get scored on progress
# telemetry they produced WITHOUT finishing, and the worst is respawned on a
# different configuration chosen by an integer UCB over the diversity axes.
#
# It is off by default because it was measured to be worth nothing — the
# evidence is under wassat_race_round1_conflicts, and the short version is that
# the raw arms are statistically exchangeable, so uniform allocation over them
# is already optimal. What survives is the instrumentation: the barrier is the
# only place a coordinator can look at an arm that has not finished, and every
# future question about this race ("should preprocessing get a third core?",
# "is this arm duplicating that one?") is asked there.

# Conflicts each arm gets in round 1. 0 turns the mechanism off entirely and
# restores the single unbounded round the race has always run.
#
# DORMANT (2026-07-26), and the measurement is the reason. Rounds exist ONLY to
# make reallocation possible, and reallocation over these axes was measured to
# be worth nothing.
#
# 1. No progress signal predicts the winner. Over 37 finished races the raw
#    arms were ranked at the first barrier by each candidate metric and the
#    position of the arm that went on to WIN was recorded; 0.5 is chance at 8
#    arms, and the interval is 95%:
#
#      conflicts/sec 0.459+-0.119   fast LBD EMA  0.479+-0.101
#      slow LBD EMA  0.456+-0.096   trail depth   0.425+-0.090
#      props/conflict 0.483+-0.119  cps over LBD  0.417+-0.100
#
#    Every interval contains chance. Only the live learned-clause count
#    (0.320+-0.097) clears it, and that is one hit out of ten metrics tried on
#    one sample — the multiple-comparison result you would expect from noise,
#    not a finding. An earlier n=17 pass ranked propagations-per-conflict the
#    OPPOSITE way round with the same confidence, which is what settled it.
#
# 2. Acting on any of them changes nothing. Forced to replace the worst arm
#    every 4th round (WASSAT_REALLOC=2) against no reallocation at all, 8 raw
#    arms, 3000-conflict rounds, medians of 5 interleaved:
#
#                  no-realloc  cps/LBD  fast-LBD  share-credit  learnt
#      minand064      5.704s    5.722    5.751      5.675       5.698
#      g125.18        2.029     1.998    1.971      1.991       2.012
#      g250.15        1.615     1.623    1.629      1.599       1.607
#      bmc-ibm-12     1.062     1.196    1.154      1.093       1.073
#      3bitadd_31     0.784     0.639    0.871      1.036       0.993
#
#    Four different reward signals, none separated from doing nothing by more
#    than the noise floor, on the one instance (bmc-ibm-12) where they separate
#    at all it is the wrong way.
#
# The explanation is not that the allocator is bad. It is that the arms are
# EXCHANGEABLE: at any barrier the raw arms sit within ~1.3x on conflicts and
# ~1.5x on LBD, and which one reaches the answer is decided by which basin
# happens to contain it. Uniform allocation over exchangeable arms is optimal
# by definition, so no bandit can beat the fixed matrix here — the fixed matrix
# is already the right answer.
#
# Retained, not deleted, because the telemetry underneath it (export_telemetry,
# the per-author sharing credit) is what made that measurable, and because the
# axis where the arms are NOT exchangeable — raw arms against preprocessed
# renderings — is a live question this machinery is the way to answer. Set
# WASSAT_ROUND1 to re-arm it.
-> wassat_race_round1_conflicts
  return wassat_decimal_in_range("WASSAT_ROUND1", env("WASSAT_ROUND1"), 0, 2000000000) if env("WASSAT_ROUND1") != nil
  0

# Wall-clock target for rounds 2..n, in milliseconds. Rounds after the first
# are sized PER ARM from the arm's own measured conflict rate, not by a shared
# conflict count: arms in a diversified race differ by up to 3x in conflicts
# per second, and a shared conflict slice would make the barrier wait on the
# slowest arm every round. Same reason metaflip's pool sizes its next round
# from measured elapsed time (ffcp_adapt_round_steps) rather than from a fixed
# step count.
# Sequential mode runs the race's arms one after another, each for the same
# number of ticks (wassat_propagate's work measure: a dequeued literal, eight
# scanned watch or binary entries, an opened long clause). Not conflicts:
# arms differ by two orders of magnitude in what a conflict costs (veer_axi:
# 2,048 conflicts are 60 ms on the raw formula and 11 s on its light
# rendering), and a conflict slice hands the round to the slowest arm. Not
# propagated literals, which the first version used: one costs 3 ticks on
# b21 and 50 on clique_n2_k10. Not milliseconds either, so the schedule does
# not depend on machine load. The first slice is short, so an input any arm
# answers quickly is answered before the others are paid for; each later
# slice doubles up to the cap, so switching stays rare on a long search.
-> wassat_seq_round1_ticks
  return wassat_decimal_in_range("WASSAT_SEQ_ROUND1_TICKS", env("WASSAT_SEQ_ROUND1_TICKS"), 1, 2000000000) if env("WASSAT_SEQ_ROUND1_TICKS") != nil
  16000000

-> wassat_seq_ticks_cap
  return wassat_decimal_in_range("WASSAT_SEQ_TICKS_CAP", env("WASSAT_SEQ_TICKS_CAP"), 1, 2000000000) if env("WASSAT_SEQ_TICKS_CAP") != nil
  512000000

# How many turns' worth of ticks the heavily preprocessed arm gets
# per sequential round. 1 is the plain rotation.
-> wassat_seq_heavy_weight
  return wassat_decimal_in_range("WASSAT_SEQ_HEAVY_WEIGHT", env("WASSAT_SEQ_HEAVY_WEIGHT"), 1, 64) if env("WASSAT_SEQ_HEAVY_WEIGHT") != nil
  3

# Floor, in milliseconds, of the turn a scout-stage side worker gets in
# sequential mode. Its turn is otherwise as long as the scout itself took,
# which is the time it would have had beside the scout.
-> wassat_seq_scout_floor_ms
  return wassat_decimal_in_range("WASSAT_SEQ_SCOUT_FLOOR_MS", env("WASSAT_SEQ_SCOUT_FLOOR_MS"), 1, 3600000) if env("WASSAT_SEQ_SCOUT_FLOOR_MS") != nil
  200

-> wassat_race_round_ms
  return wassat_decimal_in_range("WASSAT_ROUND_MS", env("WASSAT_ROUND_MS"), 10, 3600000) if env("WASSAT_ROUND_MS") != nil
  400

# Whether a scored arm may be killed and respawned on a different
# configuration. Only consulted when WASSAT_ROUND1 has re-armed the rounds. 0
# keeps the rounds and their telemetry but leaves every arm on the
# configuration the diversity matrix gave it — the ablation that separates the
# cost of the barrier from the value of reallocating, and the one that showed
# the barrier costs 4-6% on a single-arm race and nothing on a multi-arm one.
-> wassat_race_reallocate
  return wassat_decimal_in_range("WASSAT_REALLOC", env("WASSAT_REALLOC"), 0, 2) if env("WASSAT_REALLOC") != nil
  1

# How eagerly a losing arm is replaced.
#   1  RATIO. Only an arm scoring below half the median of the live raw arms
#      is replaced. On a race whose arms are all within 25% of each other —
#      which is what every measured instance looks like — this never fires and
#      the allocator degenerates to the fixed matrix.
#   2  RANK. The worst live arm is replaced every wassat_race_realloc_every
#      rounds whatever the spread. The aggressive bracket: it exists to put an
#      upper bound on what reallocation can be worth, because a mechanism that
#      does not help when it fires constantly cannot help when it fires rarely.
-> wassat_race_realloc_every
  return wassat_decimal_in_range("WASSAT_REALLOC_EVERY", env("WASSAT_REALLOC_EVERY"), 1, 1000000) if env("WASSAT_REALLOC_EVERY") != nil
  4

# Which progress signal scores an arm. The first five were measured over 37 finished
# races by ranking each raw arm at the first barrier and recording where the
# EVENTUAL WINNER sat in that ranking; all five came back at chance. The table
# is under wassat_race_round1_conflicts and the per-metric reasoning is at
# wassat_race_arm_score. The default is arbitrary among equals.
#   0  tight-rate: conflicts per second divided by the fast LBD EMA
#   1  learning quality alone: the fast LBD EMA, lower is better
#   2  propagations per conflict, higher is better
#   3  sharing credit: clauses this arm authored that OTHER arms installed
#   4  live learned-clause count
#   5  propagations per tick of watch-list work (experimental)
-> wassat_race_reward_metric
  return wassat_decimal_in_range("WASSAT_REWARD", env("WASSAT_REWARD"), 0, 5) if env("WASSAT_REWARD") != nil
  1

# Per-round arm telemetry to stderr, for the reward-signal study.
-> wassat_race_trace?
  env("WASSAT_RACE_TRACE") == "1"

# How many PREPROCESSED renderings of the formula join the raw-kernel race,
# in pipeline order: 1 adds the light one (probing plus equivalent-literal
# substitution), 2 adds the heavy one (subsumption plus bounded variable
# elimination) beside it. They are ADDITIONAL arms, so the raw side keeps
# every basin it sampled before and the preprocessing decision costs a thread
# instead of a gamble. 0 is the ablation switch: no preprocessing pass at
# all, and a raw kernel goes to CDCL exactly as it did before.
#
# Both renderings are worth their arm, and the reason they are separate arms
# rather than one pipeline is that they are separately best: the md5
# cryptography kernel is solved by the light rendering in 5k conflicts and
# the heavy one needs 255k, while the bitvector kernel smulo016 is untouched
# by the light rendering (33.8s) and solved by the heavy one in 4.9s.
# Flip budget for the raw race's SLS arm; 0 removes the arm entirely.
#
# Unbounded in effect rather than tuned: the arm polls the shared stop cell
# inside its flip loop, so a budget it never reaches costs nothing — whichever
# arm answers first stops it within a flip. The number is therefore a ceiling
# against a pathological walk, not a schedule. Measured flips-to-model on the
# rows this arm exists for: DivS_568_11 288, DivS_862_11 413, n320p5q2_n 6,610,
# n384p5q2_vh 105,627, ntil-90d-33 1,216,191 — the old serial burst's 60,000
# would have caught three of those five.
-> wassat_sls_arm_flips
  return wassat_decimal_in_range("WASSAT_SLS_FLIPS", env("WASSAT_SLS_FLIPS"), 0, 2000000000) if env("WASSAT_SLS_FLIPS") != nil
  200000000

# Conservative resident-size estimates shared by every race resource gate.
# Counts are ARENAS, not live threads: this runtime has no collector, so the
# scout's completed lucky/SLS allocations remain resident while the raw race
# runs. A continuation is still one arena and must not be counted twice.
-> wassat_cdcl_walk_arena_bytes(nv, ncl, nlits)
  return 0 if env("WASSAT_WALK") == "0"
  # 1.25x irredundant walker buffers after i8/i32 narrowing:
  # fla(i32) + ocv(u32) = 10*nlits; fcs/fcl/cstate/wght/ulist/upos = 36*ncl;
  # och/stamp + var tables = 64*nv.
  bytes = 1048576 + 10 * nlits + 36 * ncl + 64 * (nv + 4)
  cap_mb = wassat_sls_max_arena_mb
  return 0 if cap_mb > 0 && (bytes / 1048576) > cap_mb
  bytes

-> wassat_walk_memory_allowed_counts?(nv, ncl, nlits)
  return false if env("WASSAT_WALK") == "0"
  cap_mb = wassat_sls_max_arena_mb
  return true if cap_mb == 0
  bytes = 1048576 + 10 * nlits + 36 * ncl + 64 * (nv + 4)
  (bytes / 1048576) <= cap_mb

-> wassat_cdcl_arena_bytes_counts(nv, ncl, nlits)
  25165824 + 8 * nlits + 64 * ncl + 256 * nv + wassat_inprocess_scratch_bytes(ncl, nv)

-> wassat_cdcl_arena_bytes(formula)
  wassat_cdcl_arena_bytes_counts(formula["nvars"], formula["flat_ncl"], formula["flat_nlits"])

# Conservative per-solver scratch for the enabled inprocessing passes.
# Clause-slot tables include loader headroom; SCC and subsumption share two
# literal tables. A disabled schedule reserves none of this optional scratch.
-> wassat_inprocess_scratch_bytes(ncl, nv)
  return 0 if env("WASSAT_INPROCESS") == "0"
  return 0 if ncl > 2500000 || nv > 400000
  return 0 if ncl < 500 && env("WASSAT_INPROCESS") == nil
  mask = 15
  mask = wassat_decimal_in_range("WASSAT_INPROCESS_PASSES", env("WASSAT_INPROCESS_PASSES"), 0, 15) if env("WASSAT_INPROCESS_PASSES") != nil
  bytes = 1024 + 8 * (nv + 2)
  bytes += 24 * (nv + 2) if (mask & 1) != 0
  bytes += 8 * (nv + 1) if (mask & 2) != 0
  subst = (mask & 8) != 0 && env("WASSAT_SUBST") != "0"
  if subst
    bytes += 4194304 + 136 * (nv + 2) + 12 * ncl + 1048576
  if (mask & 4) != 0
    bytes += 12 * ncl + 1048576
    bytes += 12 * ncl + 1048576 + 32 * (nv + 2) unless subst
  bytes

-> wassat_preprocess_arena_bytes(formula)
  # A live preprocessor retains narrowed i8/i32 clause, literal and occurrence
  # tables plus 64-bit signatures and variable/probe/SCC scratch while the
  # solver built from its rendering is initialized.
  25165824 + 24 * formula["flat_nlits"] + 36 * formula["flat_ncl"] + 160 * formula["nvars"]

-> wassat_sls_arena_bytes(formula)
  lits = formula["flat_nlits"]
  ncl = formula["flat_ncl"]
  nv = formula["nvars"]
  # Two 4-byte literal-sized arrays (fla i32, ocv u32); narrowed clause-sized
  # arrays (fcs/fcl/wght/ulist/upos i32 + cstate i64 = 28..36 bytes/clause);
  # narrowed variable/occurrence tables plus one MiB floor.
  1048576 + 8 * lits + 36 * ncl + 64 * (nv + 4)

# Tighter envelope for a flat walker: literals (i32), occurrences (u32),
# narrowed clause arrays, variable arrays, and occurrence offsets.
-> wassat_flat_sls_arena_bytes(formula)
  1048576 + 8 * formula["flat_nlits"] + 36 * formula["flat_ncl"] + 64 * (formula["nvars"] + 4)

# Unit clauses among the first `ncl` clause lengths. Here rather than beside
# the loader that also calls it, because the arena estimate below needs it
# and this file has to stand on its own (spec/input_empty_spec.w loads it
# without the solver).
-> wassat_flat_unit_count(lens, ncl) (i64[] i64) i64
  count = 0
  i = 0
  while i < ncl
    count += 1 if lens[i] == 1
    i += 1
  count

# A completed propagation-only lucky arm retains its lean loader, not a CDCL
# learner or inprocessor. Count its actual layout conservatively: 8 bytes per
# arena word, 41 per clause slot, two packed pools, up to 288 bytes per variable
# for the shell and directories, plus 16 MiB for small buffers/boxed overhead.
# Units may repeat, so count clauses rather than bounding them by variables.
# The all-long watch bound avoids another full shape scan and includes the
# relocation floor. Explicit watch headroom remains charged as well.
-> wassat_lucky_arena_bytes(formula)
  nv = formula["nvars"]; nc = formula["flat_ncl"]; nl = formula["flat_nlits"]
  slots = nc + 2
  pool = 2 * slots + 4 * nv + 72
  watches = 2 * nc + nc / 2 + 2 * nv + 4
  watches = pool if watches < pool
  if env("WASSAT_WATCH_EXTRA") != nil
    percent = wassat_decimal_in_range("WASSAT_WATCH_EXTRA", env("WASSAT_WATCH_EXTRA"), 0, 200)
    watches = wassat_watch_reserve_capacity(watches, percent)
  units = wassat_flat_unit_count(formula["flat_lens"], nc)
  16777216 + 288 * (nv + 4) + 8 * (nl + nc + 2) + 41 * slots + 8 * (pool + watches + units)

-> wassat_race_memory_budget_bytes(memory)
  memory > 0 ? memory / 3 : 0

-> wassat_race_memory_bytes(formula, cdcl_arenas, sls_arenas, preprocess_arenas, extra_bytes)
  estimated = wassat_cdcl_arena_bytes(formula) * cdcl_arenas
  estimated += wassat_sls_arena_bytes(formula) * sls_arenas
  estimated += wassat_preprocess_arena_bytes(formula) * preprocess_arenas
  estimated + extra_bytes

-> wassat_race_memory_fits_for_memory?(formula, cdcl_arenas, sls_arenas, preprocess_arenas, extra_bytes, memory)
  # These gates add optional resident arenas. Unknown capacity fails closed;
  # the baseline serial/raw solver remains available without them.
  return false if memory <= 0
  budget = wassat_race_memory_budget_bytes(memory)
  wassat_race_memory_bytes(formula, cdcl_arenas, sls_arenas, preprocess_arenas, extra_bytes) <= budget

-> wassat_race_memory_fits?(formula, cdcl_arenas, sls_arenas,
                            preprocess_arenas = 0, extra_bytes = 0)
  wassat_race_memory_fits_for_memory?(formula, cdcl_arenas, sls_arenas,
    preprocess_arenas, extra_bytes, System.physical_memory_bytes)

# Metaflip-style frozen-core / exact-fringe repair.  These are internal
# resource limits, not tuning options: the arm inspects the walk it actually
# obtained and changes technique only for a small, demonstrated near miss.
#
# The 200k prefix is above every cheap SLS hit except the longer structured
# rows (n384 finishes at 105,627 flips), while the official ntil33, 41-119494
# and st_540 screens are already within 1/1/4 clauses at 100k.  A failed
# repair resumes the bit-identical weighted walk from this boundary.
WASSAT_SLS_REPAIR_PREFIX_FLIPS = 200000
WASSAT_SLS_REPAIR_MAX_UNSAT = 8
WASSAT_SLS_REPAIR_MAX_VARS = 50000
WASSAT_SLS_REPAIR_MAX_CLAUSES = 750000
WASSAT_SLS_REPAIR_MAX_FRINGE = 4096
WASSAT_SLS_REPAIR_MAX_MB = 256
WASSAT_SLS_REPAIR_ROUNDS = 4
# Total internal repair allowance: the geometric sum of
# wassat_sls_repair_round_conflicts over WASSAT_SLS_REPAIR_ROUNDS
# (256+512+1024+2048 = 3840). Derived from the round count so a changed
# schedule can never silently desync the budget check in portfolio.w.
WASSAT_SLS_REPAIR_MAX_CONFLICTS = 256 * ((1 << WASSAT_SLS_REPAIR_ROUNDS) - 1)

-> wassat_sls_repair_round_conflicts(round)
  # Four persistent-solver queries cost at most 256+512+1024+2048 = 3840
  # conflicts.  The geometric allowance is for the growing fringe, not a
  # restart policy: learned blocking clauses survive every query.
  256 << round

-> wassat_sls_repair_eligible?(formula)
  return false unless formula.has_key?("flat_ncl")
  nv = formula["nvars"]
  ncl = formula["flat_ncl"]
  return false if nv < 1 || nv > WASSAT_SLS_REPAIR_MAX_VARS
  return false if ncl < 1 || ncl > WASSAT_SLS_REPAIR_MAX_CLAUSES
  # Same deliberately conservative resident-size estimate as the additive
  # CDCL specialist gate.  The repair solver overlaps the existing SLS arena,
  # so it gets its own hard 256 MiB ceiling rather than relying on host RAM.
  bytes = wassat_cdcl_arena_bytes(formula)
  bytes <= WASSAT_SLS_REPAIR_MAX_MB * 1048576

# SLS plateau retirement: improvement window in flips, and how many
# consecutive windows without progress retire the arm. 0 disables.
# OFF (0), and the reason is a lesson worth keeping. On a hand-picked set of
# mostly-UNSAT rows a 100,000-flip window looked excellent -- shuffling-1
# 10.84 -> 8.30s, smulo016 6.11 -> 4.82, qg3-09 0.87 -> 0.67, qg5-13
# 0.93 -> 0.76, with every row the walker WINS bit-identical. On the full
# reference breadth set it is a NULL: geomean 1.0037 over 36 rows (12 faster
# >5%, 3 slower >5%), and total wall gets WORSE, 76.9s -> 86.0s.
#
# One row explains it: em_7_3_6_fbc, 4.82x. It is SATISFIABLE and its walker
# needs a long flat stretch before breaking through, so a plateau test cannot
# tell "stuck forever" from "about to succeed" -- and retiring early throws
# away the arm that would have won. That asymmetry (a false retirement costs
# the whole instance; a correct one saves a core) is why the window has to be
# far more conservative than the UNSAT rows suggest, and at that point the
# gain is gone.
# Memory ceiling for an SLS arm's arena, in MB. 0 = no limit.
#
# The walker allocates ~3 arrays sized by total literals, ~5 by clause count
# and ~8 by variable count, ALL INSIDE THE WORKER THREAD -- exactly what
# sls.w's own alloc_arena comment forbids ("a walk that runs inside a
# portfolio worker thread must not allocate ... every buffer a thread touches
# is built on the main thread before the spawn"). Measured footprint:
# Large-result_b23 1119MB, sembuster_4200 441MB, qg5-13 13MB, shuffling-1 6MB.
#
# A gigabyte of fresh allocation in a worker is not only that worker's
# problem: it costs kernel page-zeroing (mm locks), the macOS xzone allocator
# refill lock, and enough LLC and memory bandwidth to evict every other arm's
# working set. That is the mechanism behind arms interfering despite nominally
# owning separate cores.
# 256MB measured against no limit, median-of-5. FIVE rows move together by
# the same ~0.70x, which is the signal to trust rather than one row moving a
# lot: Large_b23 0.678 -> 0.474s, Large_b24 1.745 -> 1.306, sembuster_4200
# 0.274 -> 0.190, sembuster_7500 0.430 -> 0.296, scc_9630 0.438 -> 0.301.
# DivS_568_11 sits below the ceiling and is unchanged at 0.97x, so the rows
# the walker actually wins keep their arm. DivS_862_11 is the boundary case:
# its 261.6MiB arena missed this blanket limit by 2%, silently deleting the
# arm that solves it in ~4s. `wassat_sls_arm_memory_allowed?` below admits
# that narrow dense/few-variable shape up to 288MiB without reviving the
# 441MiB-1.1GiB walkers responsible for the contention result above.
-> wassat_sls_max_arena_mb
  return wassat_decimal_in_range("WASSAT_SLS_MAX_MB", env("WASSAT_SLS_MAX_MB"), 0, 1000000) if env("WASSAT_SLS_MAX_MB") != nil
  256

# Estimated SLS arena for a parsed formula, in MB. Mirrors the array sizing in
# WassatSls#new; approximate by design, it only has to rank instances.
-> wassat_sls_arena_mb(formula)
  wassat_sls_arena_bytes(formula) / 1048576

# Formula-directed exception to the generic SLS arena ceiling. Dense formulas
# over a very small reusable variable set are exactly where the CCAnr arm pays:
# DivS_568/862 carry roughly one thousand clauses per variable and both solve
# after only hundreds of flips. Keep the exception narrow and bounded so large
# application formulas do not regain the memory-bandwidth interference the
# generic 256MiB ceiling removed. An explicit developer override remains exact.
-> wassat_sls_arm_memory_allowed?(formula)
  cap = wassat_sls_max_arena_mb
  used = wassat_sls_arena_mb(formula)
  return true if cap == 0 || used <= cap
  return false if env("WASSAT_SLS_MAX_MB") != nil
  nv = formula["nvars"]
  ncl = formula["flat_ncl"]
  nv > 0 && nv <= 2048 && ncl >= 500000 && ncl >= nv * 512 && used <= 288

-> wassat_sls_plateau_window
  return wassat_decimal_in_range("WASSAT_SLS_PLATEAU", env("WASSAT_SLS_PLATEAU"), 0, 2000000000) if env("WASSAT_SLS_PLATEAU") != nil
  0

-> wassat_sls_plateau_windows
  return wassat_decimal_in_range("WASSAT_SLS_PLATEAU_N", env("WASSAT_SLS_PLATEAU_N"), 1, 1000000) if env("WASSAT_SLS_PLATEAU_N") != nil
  8

-> wassat_pre_arm_count
  return wassat_decimal_in_range("WASSAT_PRE_ARMS", env("WASSAT_PRE_ARMS"), 0, 2) if env("WASSAT_PRE_ARMS") != nil
  2


# Effort allowance for the LIGHT rendering (probing and equivalent-literal
# substitution), in preprocessor ticks.
#
# ABSOLUTE, not size-derived. The rendering runs in its own thread, so its
# cost is not on anyone's critical path — but the coordinator still has to
# JOIN it, so a rendering that runs for minutes holds the whole answer even
# after another arm has won. What the budget bounds is that hostage window,
# and the window is the same length whatever the formula's size, so scaling
# the budget by size only makes it longest exactly where it is worst.
#
# The preprocessor's own size-derived budget (init_budget) is what this
# replaces, and it is worth being concrete about why: on the planning kernel
# blocks-4-ipc5-h21 (906k clauses, 2.4M literals) it works out to 499M ticks,
# and substitution's boxed implication walk retires roughly 20M ticks a
# second, so the "budget" authorised four minutes of preprocessing on an
# instance the race answers in 22 seconds.
#
# 16M is 5.8x the largest healthy consumption measured (medians, ticks):
#
#   smulo016 286k · crypto 566k · mrpp6x6 586k · agile1614 1.79M
#   minand064 2.06M · g125.18 2.14M · hwbmc 2.15M · 4pipe 2.26M
#   g250.15 2.47M · bmc-ibm-12 2.74M · ibm-2004-03-k70 2.76M
#
# Every one of those completes the pass well inside the cap; the instances
# the cap stops are the ones whose implication graph makes the pass
# superlinear, and stopping them early costs only the substitutions it had
# not found yet.
-> wassat_pre_light_ticks
  return wassat_decimal_in_range("WASSAT_PRE_TICKS", env("WASSAT_PRE_TICKS"), 1, 2000000000) if env("WASSAT_PRE_TICKS") != nil
  16000000

# Further allowance for the HEAVY rendering (subsumption and bounded variable
# elimination) on top of whatever the light one spent. A separate number
# because these rounds are native and retire ticks two orders of magnitude
# faster, so they can afford far more of them.
#
# 64M is 2.6x the largest USEFUL consumption measured — minand064 24.4M,
# crypto 21.5M, 3bitadd_31 14.9M, agile1614 13.2M, g250.15 11.9M, hwbmc
# 7.6M, smulo016 6.6M, g125.18 5.4M, mrpp6x6 4.4M. The one instance that
# wanted more is 4pipe at 567M ticks and 812ms, and it eliminated zero
# variables for them, which is the case a cap exists for.
#
# This used to bound ROUNDS and not the work inside one: a subsumption chunk
# ended only when the clause range or the survivor-output budget did, so
# 4pipe retired 567M ticks against a 66M allowance in a single pass and
# blocks-4-ipc5-h21 ran 95 seconds inside one call. The scan now takes a tick
# cap (WASSAT_PRE_SUB_CHUNK_TICKS) and resumes through the pm[6] token it
# already reported, so the allowance binds to within one chunk: 4pipe's pass
# went 1947ms -> 147ms and now stops at the budget instead of overrunning it
# 8x. This number is therefore a real allowance again, not an aspiration.
-> wassat_pre_heavy_ticks
  return wassat_decimal_in_range("WASSAT_PRE_HEAVY_TICKS", env("WASSAT_PRE_HEAVY_TICKS"), 1, 2000000000) if env("WASSAT_PRE_HEAVY_TICKS") != nil
  64000000

# Resolvent growth allowed per eliminated variable on inputs above 20,000
# clauses in the heavy rendering (WassatPreprocess#heavy_rounds). Smaller
# inputs step 0, 4, .. 16 over their passes as before.
-> wassat_pre_big_margin
  return wassat_decimal_in_range("WASSAT_PRE_BIG_MARGIN", env("WASSAT_PRE_BIG_MARGIN"), 0, 64) if env("WASSAT_PRE_BIG_MARGIN") != nil
  8

# Wall-clock stop for each rendering, in milliseconds. A backstop for the
# tick budgets above, not a replacement: ticks are the reproducible currency
# and bound the pass on every formula whose cost per tick is normal, but they
# do not bound TIME, and one measured formula makes that gap enormous — see
# WassatPreprocess#set_deadline_ms.
#
# 1500ms is ~11x the slowest healthy light pass (bmc-ibm-2004-03-k70, 137ms)
# and ~1.8x the slowest healthy heavy pass (4pipe, 812ms), so it never fires
# on an instance the tick budget already handles. It fires only where the
# alternative is minutes. Deliberately in the same range as the whole race it
# is a prefix to: a preprocessing pass that costs more than the search it is
# meant to accelerate has already lost, whatever it would have found.
-> wassat_pre_stage_ms
  return wassat_decimal_in_range("WASSAT_PRE_STAGE_MS", env("WASSAT_PRE_STAGE_MS"), 0, 3600000) if env("WASSAT_PRE_STAGE_MS") != nil
  1500

# Clauses above which no preprocessed rendering is built at all.
#
# A RESOURCE gate, not a yield prediction — the distinction the rest of this
# file insists on, and the one CryptoMiniSat draws in OccSimplifier::setup(),
# where >40M clauses or >100M literals skips occurrence-based simplification
# outright because the structure cannot be afforded. kissat by contrast has
# no size gate on preprocessing at all, and CaDiCaL's one clause-count term
# only postpones. So this is the minority position and it is held for a
# specific, documented reason rather than a general belief about big
# formulas.
#
# It used to be 400,000, and it was that low because two passes had stopping
# points too coarse to bound: forward subsumption spent up to 95 SECONDS and
# 139 billion ticks inside ONE native chunk where no budget, deadline or
# signal could reach it, and the substitution rewrite only checked its budget
# between SCC classes, so one big class ran for minutes. Both are now
# interruptible — the native scan takes a tick cap and resumes through pm[6]
# (WASSAT_PRE_SUB_CHUNK_TICKS), and the rewrite tests the deadline every
# WASSAT_PRE_SUBST_CHECK_EVERY clauses instead of once per class — so the
# reason for holding the gate down is gone. Measured, medians, interleaved,
# with the gate as the only variable:
#
#   4pipe            subsumption pass 1947ms -> 147ms  (one chunk -> chunked)
#   blocks-4-ipc5    22.42s gated off vs 22.55s gated on, medians of 3 — the
#   (906k clauses)   cliff is gone. Before the fix the same comparison was
#                    19.3s -> 32.4s, a 68% penalty for offering the arm.
#   spg_200_301      116.5s gated off vs 97.6s gated on, medians of 4 — about
#   (1.55M clauses)  1.2x, so preprocessing now earns its arm here where the
#                    old gate refused it outright.
#
# Both instances are UNSAT and both were run on a contended machine; spg
# spans 93-188s run to run, so treat 1.2x as "no longer harmful and probably
# positive", not as a measured speedup. The claim this change rests on is the
# blocks-4-ipc5 pair — the cliff the gate existed to avoid is gone — not on
# spg being faster.
#
# So the gate is raised 5x rather than removed. Removed is still wrong: this
# is a RESOURCE gate — the distinction the rest of this file insists on, and
# the one CryptoMiniSat draws in OccSimplifier::setup(), where >40M clauses
# or >100M literals skips occurrence-based simplification outright because
# the structure cannot be afforded. The occurrence lists and boxed clause
# objects the preprocessor builds are proportional to LITERALS, and the
# competition set contains formulas (Large-result_b24, 25M clauses) an order
# of magnitude past anything measured here. 2,000,000 is 1.3x the largest
# instance shown to preprocess profitably and keeps those outliers out.
#
# kissat by contrast has no size gate on preprocessing at all, and CaDiCaL's
# one clause-count term only postpones, so even at 2M this remains the
# minority position — held now for a memory bound, not a scaling defect.
-> wassat_pre_max_clauses
  return wassat_decimal_in_range("WASSAT_PRE_MAX_CLAUSES", env("WASSAT_PRE_MAX_CLAUSES"), 0, 2000000000) if env("WASSAT_PRE_MAX_CLAUSES") != nil
  2000000

# Large, moderately dense watch databases repeatedly repack while their
# per-literal blocks migrate. Very dense databases already receive initial
# proportional block slack; small and binary-heavy formulas keep their sizing.
# This only increases the initial watch pool, below the existing table-growth
# pool bound. The conservative CDCL memory envelope therefore remains valid.
-> wassat_watch_reserve_percent(nv, ncl, nlong) (i64 i64 i64) i64
  return 0 if ncl < 4000000 || ncl >= 40000000 || nlong < 4000000
  return 0 if nlong < 8 * nv || nlong >= 64 * nv
  25

-> wassat_watch_reserve_capacity(capacity, percent) (i64 i64) i64
  capacity + capacity * percent / 100

+ WassatConfig
  ro :nvars, :nclauses, :nliterals, :units, :binary, :ternary, :width4, :width5, :has_width_census, :max_clause, :empty_clause_count

  -> large
    @nclauses - @units - @binary - @ternary - @empty_clause_count
  -> new(@nvars, clauses)
    @nclauses = clauses.size
    @nliterals = 0
    @binary = 0
    @ternary = 0
    @width4 = 0
    @width5 = 0
    @has_width_census = true
    @units = 0
    @max_clause = 0
    @empty_clause_count = 0
    clauses.each -> (clause)
      n = clause.size
      @nliterals += n
      @max_clause = n if n > @max_clause
      @units += 1 if n == 1
      @binary += 1 if n == 2
      @ternary += 1 if n == 3
      @width4 += 1 if n == 4
      @width5 += 1 if n == 5
      @empty_clause_count += 1 if n == 0

  # Shape counters straight from the parser's flat length array, for the
  # raw path that never materializes boxed clauses (see
  # wassat_raw_artifact). Same numbers the boxed constructor computes.
  -> .from_lens(nvars, lens, ncl, lens_bits = 64)
    c = WassatConfig.new(nvars, [])
    counts = lens_bits == 32 ? wassat_shape_counts_new_32(lens, ncl) : wassat_shape_counts_new(lens, ncl)
    c.adopt_counts(ncl, counts)
    c

  -> .from_formula(formula)
    nv = formula["nvars"]
    ncl = formula["flat_ncl"]
    if formula.has_key?("shape_hdr")
      sh = formula["shape_hdr"]
      if sh != nil && sh.size >= 14 && sh[2] == ncl
        c = WassatConfig.new(nv, [])
        c.adopt_shape_hdr(ncl, sh)
        return c
    lbits = formula.has_key?("flat_lits_bits") && formula["flat_lits_bits"] == 32 ? 32 : 64
    if lbits == 32 && formula["flat_lens"].size < ncl
      c = WassatConfig.new(nv, [])
      c.adopt_counts(ncl, wassat_shape_counts_offs_32(formula["flat_offs"], ncl))
      return c
    WassatConfig.from_lens(nv, formula["flat_lens"], ncl, lbits)

  -> adopt_counts(ncl, counts)
    @nclauses = ncl
    @nliterals = counts[0]
    @max_clause = counts[1]
    @units = counts[2]
    @binary = counts[3]
    @ternary = counts[4]
    @empty_clause_count = counts[5]
    @width4 = 0
    @width5 = 0
    @has_width_census = false
    0

  -> adopt_shape_hdr(ncl, hdr)
    @nclauses = ncl
    @nliterals = hdr[3]
    @max_clause = hdr[6]
    @empty_clause_count = hdr[7]
    @units = hdr[8]
    @binary = hdr[9]
    @ternary = hdr[10]
    @width4 = hdr[11]
    @width5 = hdr[12]
    @has_width_census = true
    0

  # Reuse the already computed shape counts; no extra formula scan or buffer.
  -> watch_extra_percent
    if env("WASSAT_WATCH_EXTRA") != nil
      return wassat_decimal_in_range("WASSAT_WATCH_EXTRA", env("WASSAT_WATCH_EXTRA"), 0, 200)
    nlong = @nclauses - @units - @binary - @empty_clause_count
    wassat_watch_reserve_percent(@nvars, @nclauses, nlong)

  # Large per-literal lists relocate in large chunks. Give these databases
  # the regular table-growth watch capacity at intake, so a few moves do not
  # repeatedly force a count/fill pass over every clause. Count only clauses
  # that use moving watches; binaries have a separate implication pool.
  -> dense_watch_database?
    # An explicit reserve percentage replaces automatic sizing for A/B runs.
    return false if env("WASSAT_WATCH_EXTRA") != nil
    nlong = @nclauses - @units - @binary - @empty_clause_count
    nlong >= 131072 && nlong >= 64 * @nvars

  -> raw_heuristics?
    # This is the historical raw-kernel classifier used by preprocessing
    # technique gates. Trusted routing is deliberately a separate question
    # (race_route?): a raw race still gets its established VMTF/target search
    # matrix, regardless of whether this classifier would have selected a
    # serial raw kernel.
    #
    # Swept 2026-07-26, medians of 3, ratio against the value below. Every
    # column from 0 to 100,000 is identical on every instance; the ratios
    # appear only where an instance CROSSES the threshold onto the serial
    # preprocessed route, and every crossing is a loss:
    #
    #                   clauses   raced   serial-preprocessed
    #   3bitadd_31       31,310   0.93s   2.59s  (2.8x worse)
    #   g125.18          70,163   1.26s   3.45s  (2.8x worse)
    #   bmc-ibm-12      194,778   0.70s   1.17s  (1.7x worse)
    #   bmc-ibm-6       368,352   0.076s  0.272s (3.6x worse)
    #   ak128 miter     968,713   0.18s   0.57s  (3.1x worse)
    #
    # The one instance that prefers the serial route is the md5 kernel
    # (131,279 clauses, 0.53s raced against 0.20s serial) and it is not a
    # preprocessing gap — the race finds the same reduced formula, it just
    # pays a slice of racing and two thread-spawn rounds to get there.
    #
    return true if @nclauses > 50000
    # Once routing is separated, small random-3-SAT no longer inherits the
    # serial-preprocessed EVSIDS bundle by accident. In the raw race the
    # focused VMTF/target scout is the SAT specialist (uf250-0100: 0.020s
    # versus 0.268s), while diversified EVSIDS and preprocessed arms still
    # cover the UNSAT side.
    return true if @nclauses >= 80 && @ternary * 4 >= @nclauses * 3
    # Size alone is the wrong rule for the middle band. Measured, verdicts
    # identical: bmc-ibm-2 (11,683 clauses, structured) runs 17.5ms through
    # the pipeline against 6.3ms raw, while uuf250-01 (1,065 clauses,
    # random 3-SAT) runs 1.60s through the pipeline against 2.89s raw —
    # dense ternary formulas genuinely want probing and elimination, and
    # structured ones do not. The ternary-dominance test that separates
    # them for lookahead and shrinking separates them here too.
    @nclauses > 5000 && !(@ternary * 4 >= @nclauses * 3)

  # Proof/preprocessor compatibility name: preprocessing technique gates keep
  # the historical classifier. The trusted CLI uses race_route? instead.
  -> raw_kernel?
    self.raw_heuristics?

  -> race_route?
    # Raw and preprocessed renderings now race, so trusted routing no longer
    # has to predict which representation will win. This is especially
    # important for small SAT random-3-SAT: uf250-0100 is 0.268s through the
    # serial preprocessing route and 0.020s through the raw race, while the
    # preprocessed arms remain present to catch UNSAT cases that prefer
    # elimination. The only formula that cannot benefit is the empty one.
    #
    # Measurement hook retained for controlled route A/Bs. Unlike the old
    # switch, it changes ROUTING ONLY; a raw race retains its established
    # VMTF/target matrix.
    return @nclauses > env("WASSAT_RAW_AT").to_i if env("WASSAT_RAW_AT") != nil
    # Compact pigeonhole rows finish inside the prepared scout with the exact
    # same 416-conflict trajectory, while raw intake adds ~15ms. Larger rows
    # (hole9 and up) cross into the race and benefit from scout continuation.
    return false if @nvars <= 64 && @nclauses >= 100 && @binary * 2 >= @nclauses && @max_clause >= 4
    @nclauses > 0

  # Wide truth tables interleaved with short implications. Keep two
  # independent learned databases small enough to run side by side.
  -> long_table_search?
    return false if @nvars == 0 || @nvars > 65536 || @nclauses > 500000
    return false if @binary < @nvars || @units == 0 || @max_clause > 10
    @nliterals >= 5 * @nclauses && self.large * 2 >= @nclauses

  # A long R-Novelty walk is useful on mixed-width coloring constraints.
  # Exclude encodings with a short implication backbone.
  -> long_coloring_walk?
    return false if @units + @binary + @ternary > 0
    @max_clause > 4 && @max_clause <= 8 && @nliterals < @max_clause * @nclauses

  # Choose a sequential search from the original clause histogram, before
  # simplification changes it. Only the CLI installs the returned defaults,
  # once per process, before constructing any of the workers.
  -> adaptive_search
    plan = {}
    return plan if @empty_clause_count > 0 || @nclauses == 0 || @nvars == 0
    short = @max_clause == 3
    compact = @nvars <= 4096 && @nclauses <= 100000
    # When the bulk of the database consists of small gates with pinned
    # wires, spend the memory on probing, then retain short learned clauses
    # across reductions. Allow larger sweeps on mixed-width networks.
    gates = compact && short && @units * 32 >= @nvars && @binary > 0 && @ternary * 2 >= @nclauses
    implications = compact && @units * 4 >= @nvars && @binary * 4 >= @nclauses * 3
    network = @nclauses >= 1000000 && @units * 128 >= @nvars && @binary * 3 >= @nclauses * 2 && @max_clause > 3 && @max_clause <= 64
    if gates || implications || network
      plan["STAGE_PRE"] = "1"
      plan["KSEARCH"] = "1"
      plan["KCHRONO"] = "1"
      plan["STABLE_ONLY"] = network ? "0" : "1"
      plan["REPHASE_FREE"] = "1"
      plan["INPROCESS"] = "0"
      plan["PACK_SEARCH"] = "1"
      plan["GATE_PROBE"] = "1"
      plan["BVE_MARGIN"] = network ? "24" : "16"
      plan["BVE_RAMP"] = "1"
      plan["GATE_CORE"] = "1"
      plan["WATCH_EXTRA"] = gates ? "100" : "200"
      plan["LEARNED_WINDOW"] = implications ? "16384" : "32768"
      plan["LEARNED_KEEP_SIZE"] = "3"
      plan["KVIVIFY"] = "0"
      plan["RECYCLE_SUFFIX"] = "1" unless gates
      if network
        plan["SHIFT_CLAUSES"] = "1"
        plan["GATE_SWEEP"] = "1"
    elsif compact && @units > 0 && @max_clause > 3 && self.large * 2 >= @nclauses
      # A dense truth table can produce many long reasons. Bound the
      # learned working set and avoid repeatedly scanning the same table.
      plan["KSEARCH"] = "1"
      plan["KCHRONO"] = "1"
      plan["LEARNED_WINDOW"] = "8192"
      plan["INPROCESS"] = "0"
    elsif short && @units == 1 && @binary * 2 >= @nclauses
      plan["TRACE_UNITS"] = "1"
      plan["KVIVIFY"] = "0"
      plan["STAGE_PRE"] = "1"
      plan["KSEARCH"] = "1"
      plan["KCHRONO"] = "1"
    elsif short && @nclauses >= 1000000 && @ternary * 2 > @nclauses
      # Give elimination most of the turns on large ternary circuits.
      plan["SEQ_HEAVY_WEIGHT"] = "12"
    elsif @nclauses >= 1000000 && @max_clause >= 128 && @binary * 2 < @nclauses && @ternary * 3 > @nclauses
      plan["STAGE_PRE"] = "1"
      plan["KSEARCH"] = "1"
      plan["KCHRONO"] = "1"
    elsif @nclauses >= 1000000 && @nclauses >= 16 * @nvars && @binary * 4 >= 3 * @nclauses && @units <= 1
      plan["ARMS"] = "8"
    elsif compact && @units <= 1 && @binary * 4 >= 3 * @nclauses && @max_clause > 3
      # Leave more turns for local search on binary exclusions.
      plan["PRE_ARMS"] = "0"
      plan["SEQ_ROUND1_TICKS"] = "100000"
      plan["SLS_FLIPS"] = "2000000000"
    plan

  # Try a second walk on small exclusion systems and dense triple systems.
  # Return a flip budget and a seed. A miss always falls through to CDCL.
  -> adaptive_walk
    return nil if @units > 0 || @empty_clause_count > 0 || @nvars < 128 || @nvars > 2048
    return nil if @nclauses > 100000 || @max_clause <= 3
    if @binary * 4 >= 3 * @nclauses && @max_clause <= 8 && @nclauses >= 4 * @nvars
      return [1100000000, 2]
    if @ternary * 4 >= 3 * @nclauses && @max_clause >= 16 && @nclauses >= 32 * @nvars
      return [6000000, 11]
    nil

  -> stage_pre_after_scout?
    # Training/ablation hook for the formula router. Keep this override out of
    # the public CLI: it exists so one binary can collect exact counterfactual
    # labels for Koala without compiler drift between policy columns.
    if env("WASSAT_STAGE_PRE") != nil
      return env("WASSAT_STAGE_PRE") == "1"
    # A staged exception for the dense random-3-SAT band: take the focused
    # raw SAT shot first, then—only after that shot misses—avoid paying for
    # six concurrent long searches on the upper end of the family. This is a
    # work observation, not a guessed verdict: uf250-0100 answers inside the
    # 2k-conflict scout, while uuf250 reaches the miss and is faster through
    # the serial prepared kernel. Smaller uuf200 still benefits from the wide
    # race, so both variable and clause floors are intentional.
    @nvars >= 225 && @nvars <= 260 && @nclauses >= 900 && @nclauses <= 1200 && @ternary * 4 >= @nclauses * 3

  -> use_vmtf(raw)
    raw

  # Kissat's search schedule (Wassat#enable_kissat_search) in place of the
  # Glucose-derived one. WASSAT_KSEARCH=0/1 pins it for measurement.
  -> use_kissat_search
    return env("WASSAT_KSEARCH") == "1" if env("WASSAT_KSEARCH") != nil
    false

  # Raw race arms on the Kissat schedule, as a bitmask over the arm index:
  # arms 1 and 5, two of the three that alternate modes. The focused-only
  # and stable-only arms (focused_only_mask, stable_only_mask) keep the
  # older schedule: put on this one, arms 4 and 7 stopped being the first
  # to a model on 544707209399nc and intel047.
  -> kissat_search_mask
    return 0 if env("WASSAT_KSEARCH") == "0"
    return 65535 if env("WASSAT_KSEARCH") == "1"
    return wassat_decimal_in_range("WASSAT_KSEARCH_ARMS", env("WASSAT_KSEARCH_ARMS"), 0, 65535) if env("WASSAT_KSEARCH_ARMS") != nil
    34

  # The preprocessing arms: 1 = light, 2 = heavy, as a bitmask.
  -> kissat_search_pre_mask
    return 0 if env("WASSAT_KSEARCH") == "0"
    return 3 if env("WASSAT_KSEARCH") == "1"
    return wassat_decimal_in_range("WASSAT_KSEARCH_PRE", env("WASSAT_KSEARCH_PRE"), 0, 3) if env("WASSAT_KSEARCH_PRE") != nil
    2

  # The certificate (DRAT) solver, which the Main-track entry point runs:
  # Kissat's search schedule, target phases and chronological backtracking
  # together. It is built from clause lists and takes none of the three from
  # the flat-load policies above. Over 55 SC2025/SC2026 inputs Kissat solves
  # within a minute, at 1M conflicts each, the three solved 34 against 25
  # for the old configuration, in 2,983 CPU-s against 3,730, and more under
  # every CPU cap from 30 s up (lost: Wallace_Bits_Fast_8, ntil-90d-37,
  # clique_n2_k10; gained 12). The schedule without chronological
  # backtracking solved 32. WASSAT_PROOF_KSEARCH, WASSAT_PROOF_TARGET and
  # WASSAT_PROOF_CHRONO pin them; WASSAT_KSEARCH=0 turns the schedule off
  # here too.
  -> use_proof_kissat_search
    return false if env("WASSAT_KSEARCH") == "0"
    return env("WASSAT_PROOF_KSEARCH") == "1" if env("WASSAT_PROOF_KSEARCH") != nil
    true

  -> use_proof_target_phases
    return env("WASSAT_PROOF_TARGET") == "1" if env("WASSAT_PROOF_TARGET") != nil
    true

  -> use_proof_chrono
    return env("WASSAT_PROOF_CHRONO") == "1" if env("WASSAT_PROOF_CHRONO") != nil
    true

  -> use_target_phases(raw)
    # ON everywhere since 2026-07-28. The light path used to run without
    # target phases at all -- the assignment sat under `if art["raw"]` in
    # load_flat, so every preprocessed serial solve decided on churn-prone
    # saved phases only. That was the whole f1000-class failure: our conflict
    # rate on it BEATS CaDiCaL's (58.6k/s vs 43.3k/s) and the row still
    # timed out at 40x CaDiCaL's conflict count. With target phases the same
    # serial solver matches CaDiCaL (5.5s vs 5.18s), uf250-0100 drops 0.23s
    # -> 0.02s and f600 1.0s -> 0.35s. The cost is a ~1.3x slowdown on
    # uuf-class refutations (uuf250-01 1.42s -> 1.89s serial), which the
    # parity gate absorbs: we stay 1.4x ahead of CaDiCaL there.
    return env("WASSAT_TARGET") == "1" if env("WASSAT_TARGET") != nil
    true

  -> use_substitution(raw)
    # Equivalent-literal substitution: Tarjan SCCs of the binary implication
    # graph, collapsing each component to one representative literal. On the
    # preprocessed path this is WassatPreprocess#run_substitution; on the raw
    # path it runs against the solver's own arena
    # (Wassat#substitute_equivalences).
    #
    # An explicit switch, not a shape guess, because the technique's value
    # splits by instance family rather than by any counter this class holds:
    # WASSAT_SUBST=1 forces it on, WASSAT_SUBST=0 off, on both paths.
    return env("WASSAT_SUBST") == "1" if env("WASSAT_SUBST") != nil
    WASSAT_SUBST_DEFAULT

  -> short_dense_ternary_scout?
    # The SC2026 ntil family is a tiny-variable, enormous, almost-all-ternary
    # encoding. Flame profiles on ntil33/34/35 attribute 1.4--2.6 seconds to
    # the decision-free lucky arena before the productive raw arms can run.
    # The gate is deliberately structural: across the 400 official instances
    # it selects exactly the nine ntil siblings, without consulting names.
    @nvars <= 512 && @nclauses >= 100000 && @ternary * 4 >= @nclauses * 3

  -> use_lucky
    # kissat's lucky phases (lucky.c): four decision-free greedy dives run
    # once, before the first branching decision. The default remains enabled:
    # the SC2026 miter ak128modbtbg2msisc is answered by the forward-true dive
    # with zero conflicts, where an 8-arm CDCL race needs 14.4s to rediscover
    # the same assignment. The one measured exception is the strict dense
    # low-variable ternary shape above. On ntil33, bypassing lucky preserves
    # the exact 14,354-conflict raw-arm winner and cuts 3.40s to 2.06s; ntil34
    # and ntil35 save 2.5s and 2.1s of otherwise discarded scout work.
    return env("WASSAT_LUCKY") != "0" if env("WASSAT_LUCKY") != nil
    !self.short_dense_ternary_scout? && @nclauses < 5000000

  # Ternary count, for sizing the congruence pass's scratch tables.
  -> ternary_count
    @ternary

  # Longest input clause, exposed so exact structural lanes can reject an
  # impossible family before allocating their incidence tables. The value is
  # computed once from the parser's flat length array in `.from_lens`.
  -> max_clause_size
    @max_clause

  # Unit-rich, mostly binary encodings can hide signed aliases of choice rows.
  -> use_signed_hall
    @max_clause >= 3 && @max_clause <= 32 && @units * 16 >= @nvars && @binary * 2 >= @nclauses

  -> use_congruence(raw)
    # Congruence closure: ternary strengthening (extract_binaries) plus AND
    # and XOR gate extraction, merging gates that share a right-hand side.
    # It never rewrites the CNF itself — every merge is emitted as the two
    # equivalence binaries and consumed by use_substitution's SCC pass,
    # which is why the two switches are only worth anything together.
    # WASSAT_CONGRUENCE=1 forces it on, =0 off.
    return env("WASSAT_CONGRUENCE") == "1" if env("WASSAT_CONGRUENCE") != nil
    WASSAT_CONGRUENCE_DEFAULT

  # Rounds of (extract gates -> substitute equivalences) before the closure
  # gives up. See Wassat#congruence_rounds for why re-extraction is the
  # rehash that walks an equivalence up a circuit layer, and why 1 is
  # bit-identical to the single pass this replaced.
  #
  # DEFAULT 1 — the fixpoint is implemented, correct and measurably deeper,
  # and it is still off, because nothing measured got FASTER for it.
  #
  # Where it merges at all it compounds exactly as the theory says, and the
  # later rounds are the productive ones (agile-sat bench_1614 XOR merges by
  # round: 165, 336, 314, 288, 261 — the second round beats the first):
  #
  #   instance                  substituted vars, round 1 -> 8 rounds
  #   agile-sat bench_1614      988 -> 2818   (2.9x)
  #   agile-sat bench_2778      935 -> 3455   (3.7x)
  #   agile-sat bench_1794      919 -> 2782   (3.0x)
  #   cryptography md5 r24      695 ->  701   (1.01x, fixpoint at round 3)
  #
  # Note the agile rows are still CLIMBING at the round cap, so 8 is not the
  # fixpoint there — it is the budget. Only md5 actually converges.
  #
  # But that is a count of equivalences, not of solved instances. On the md5
  # kernel — the only one of these whose wall time is stable enough to read
  # under load — the extra rounds cost a consistent 8% (0.40s -> 0.43s,
  # medians of 5, interleaved) and win nothing, because the arm that
  # actually answers it is the PREPROCESSED one, not a raw arm carrying
  # congruence. The agile instances swing 5.6s-137s run to run on a
  # contended machine, which is far too wide to resolve the difference.
  #
  # So: measured, deeper, not yet shown to pay, and therefore not on. Raise
  # it to re-open the question on a quiet machine; the numbers above are the
  # baseline to beat. Congruence merges anything at all on only 7 of the 115
  # instances in the competition set, so the whole question is narrow.
  # Rounds of extract-then-substitute. `Wassat#congruence_rounds` explains why
  # re-extraction is this architecture's spelling of kissat's rehash; this is
  # the evidence for the default being 1, which that comment promised and which
  # was missing until 2026-07-28.
  #
  # The deeper closure WORKS, and dramatically. On SAT_dat.k10 (46,169 vars),
  # variables substituted by round count:
  #
  #     rounds     1        4        16       64      CaDiCaL 3.0.1
  #     subst    4,159   16,466   29,042   34,937      36,121
  #     % vars     9%      36%      63%     75.7%       78.2%
  #
  # One round leaves seven eighths of the closure unfound; 64 rounds reach
  # parity with the rival for ~1.8s of raw.simplify. Two findings kill it
  # anyway:
  #
  # 1. **It does not solve the row it was built for.** SAT_dat.k10 still times
  #    out at 300s with 75.7% substituted, against CaDiCaL's 6.6s. Substitution
  #    parity is NOT what wins that instance, so the standing doc's frontier
  #    entry for it is answered in the negative -- look elsewhere.
  # 2. **It regresses the parity gate.** Interleaved A/B, one binary, 33 rows,
  #    medians of 3, judged on rows with a measured noise floor:
  #      bmc-ibm-12 (floor 1.10x)  0.615s -> 0.729 (r4) -> 0.981 (r16)  REAL
  #      minand064  (floor 1.02x)  3.937s -> 3.763 -> 3.847             real, tiny
  #      qg5-13, qg3-09, bmc-ibm-6, shuffling-1                         inside floor
  #    Geomean is worse both ways (r4 1.0172, r16 1.0363), and bmc-ibm-12 is
  #    the instance already sitting on the 1.5x parity tolerance.
  #
  # Hyper-binary resolution is not the missing input either: substitution on
  # SAT_dat.k10 is byte-identical at WASSAT_HBR 0, 64 and 1000.
  -> congruence_max_rounds
    return wassat_decimal_in_range("WASSAT_CONGRUENCE_ROUNDS", env("WASSAT_CONGRUENCE_ROUNDS"), 1, 64) if env("WASSAT_CONGRUENCE_ROUNDS") != nil
    1

  # Ceiling on the gate arena, in gates. The arena starts at min(clauses,
  # 131072) and doubles whenever extraction reports it filled one (see
  # Wassat#extract_and_gates), so this is a memory bound, not a work bound:
  # a gate costs 2+arity words of arena, 8 words of hash table and 2 words
  # of merge output, so a 1M-gate ceiling is ~150MB transient, freed the
  # moment the pass returns. Formulas that want more are exactly the ones
  # whose arena already dwarfs it.
  -> congruence_gate_ceiling
    return wassat_decimal_in_range("WASSAT_CONGRUENCE_GATES", env("WASSAT_CONGRUENCE_GATES"), 1024, 2000000000) if env("WASSAT_CONGRUENCE_GATES") != nil
    1048576

  -> force_simplify?
    # Measurement hook. The race turns the simplification axis on for four
    # of its arms and the serial probe never uses it, so an end-to-end
    # ablation of the technique needs a way to say "every raw solver".
    env("WASSAT_SIMPLIFY") == "1"

  -> use_chronological_backtracking(raw)
    # v2 (analysis AT the conflict level, one combined jump) wins on long
    # raw searches (ibm-12: 12.2k -> 8.3k conflicts) and loses on the
    # fast target-phase dives that decide inside the probe (ibm-6:
    # 272 -> 2k). The coordinator therefore enables it per-solver on the
    # post-probe-miss main solve only (enable_chrono); solvers default
    # plain.
    false

  -> escalate_conflicts
    # Conflicts of fruitless search before the solver reconfigures itself
    # to the aggressive frontier stack (see solve_loop). Set above every
    # gate instance's conflict need — uuf250-01 decides in ~135k — so the
    # escalation only ever fires on searches that are genuinely stuck; the
    # Lonely Runner class needs ~1.2M and escalates at 4% of that cost.
    250000

  -> use_shrinking
    # All-UIP learned-clause shrinking (Feng & Bacchus; CaDiCaL's shrink)
    # pays where learned clauses carry multi-literal decision-level blocks
    # — counting/cardinality encodings and structured kernels. On
    # random-3-SAT-like formulas the blocks are near-singletons: measured
    # on uuf250-01 the pass removed ~1% of learned literals while costing
    # ~5% conflict throughput and perturbing the trajectory (+4.6%
    # conflicts) — a strict loss, so the ternary-dominated shape keeps it
    # off, the same measured-policy treatment as lookahead and VMTF.
    #
    # DORMANT (2026-07-24): shape-gating is not enough — interleaved A/B on
    # the whole gate found php87 0.03s -> 0.11s (3.7x: heavy shrinking,
    # 29% of literals removed, on a row already decided in 416 conflicts by
    # lookahead) and bmc-ibm-12 0.88 -> 0.94s, against ibm-10 0.18 -> 0.16s
    # and uuf250 unchanged. Net negative, so the pass stays off everywhere.
    # It is retained (certified: 38+12 specs, php87 WRAT verified WITH the
    # pass active, 200-case differential) because the technique is
    # trajectory-dependent: wassat's lr5 clauses carry only ~20% of their
    # literals in multi-literal level blocks (1% removed, ~15% ceiling)
    # versus CaDiCaL's 37%, and the restart/branching cadence work that
    # reshapes that trajectory is the phase that could make this pay.
    return env("WASSAT_SHRINK") == "1" if env("WASSAT_SHRINK") != nil
    return false if true
    !(@ternary * 4 >= @nclauses * 3)

  # Conflicts between mid-search substitution passes; 0 disables it.
  # Measurement hook -- the technique is unproven here, and the shipped
  # default stays 0 until it wins on breadth.
  # Conflicts between learned-clause subsumption passes; 0 disables.
  -> subsume_every
    return wassat_decimal_in_range("WASSAT_SUBSUME", env("WASSAT_SUBSUME"), 0, 2000000000) if env("WASSAT_SUBSUME") != nil
    0

  # Fixed mid-search inprocessing interval, in conflicts. Set only by
  # WASSAT_INPROCESS, which is an ablation/measurement hook: a positive value
  # pins a fixed cadence, and 0 disables inprocessing entirely (including the
  # automatic schedule below).
  -> inprocess_every
    return wassat_decimal_in_range("WASSAT_INPROCESS", env("WASSAT_INPROCESS"), 0, 2000000000) if env("WASSAT_INPROCESS") != nil
    0

  # The automatic schedule for compounding mid-search inprocessing
  # (Wassat#inprocess_round: root cleaning, failed-literal probing,
  # vivification, all-clause subsumption, equivalent-literal substitution).
  #
  # Why the old pass (v1) was off, and why this one is on:
  #   * v1 only re-ran SCC substitution, which consumes binary clauses that CDCL
  #     rarely learns, so it had almost nothing to work on.
  #   * v1 vivification fired at the first reduction (2-4k conflicts), which
  #     perturbed searches that finish in a few thousand conflicts (ibm-12,
  #     uuf250) for no gain.
  # This schedule waits until a search has proved it is not easy. The first
  # round runs at 25k conflicts, and the interval grows geometrically from
  # there (see Wassat#inprocess_round). Anything that finishes earlier runs
  # exactly the same search as before.
  #
  # Shape gate: dense random 3-SAT (ternary-dominated, few variables) has no
  # binary implication structure for probing or substitution, and its learned
  # clauses do not subsume one another, so it is left alone. The clause-count
  # bounds keep the per-arm scratch (about 2 words per clause slot plus 10 per
  # literal) inside the race's memory model.
  -> auto_inprocess_first
    return 0 if env("WASSAT_INPROCESS") != nil
    return 0 if @nclauses < 500 || @nclauses > 2500000 || @nvars > 400000
    return 0 if @nvars <= 600 && @ternary * 4 >= @nclauses * 3
    25000

  # Which inprocessing passes run, as a bitmask: 1 probing, 2 vivification,
  # 4 subsumption, 8 substitution. Ablation hook; the default runs all four.
  -> inprocess_passes
    return wassat_decimal_in_range("WASSAT_INPROCESS_PASSES", env("WASSAT_INPROCESS_PASSES"), 0, 15) if env("WASSAT_INPROCESS_PASSES") != nil
    15

  # Which raw race arms run mid-search inprocessing, as a bitmask over matrix
  # arm index: bit a set means arm a runs it. An arm left out searches without
  # it (it still imports clauses from arms that do), so the race can hedge a
  # trajectory change instead of imposing it on every arm.
  # WASSAT_INPROCESS_ARMS is the measurement hook.
  # Optional separation of first rounds by raw arm index; default unchanged.
  -> inprocess_stagger
    return 0 if env("WASSAT_INPROCESS_STAGGER") == nil
    wassat_decimal_in_range("WASSAT_INPROCESS_STAGGER", env("WASSAT_INPROCESS_STAGGER"), 0, 1000000)

  -> inprocess_arm_mask
    return wassat_decimal_in_range("WASSAT_INPROCESS_ARMS", env("WASSAT_INPROCESS_ARMS"), 0, 65535) if env("WASSAT_INPROCESS_ARMS") != nil
    65535

  # Trail reuse on restart. A restart discards a trail the heuristic would
  # largely rebuild; keeping the prefix whose decisions still outrank the best
  # unassigned variable saves the re-propagation. The lever it aims at is
  # measured: SCPC-500-19 burns 1,611 propagations per conflict against
  # CaDiCaL's 69 at the same per-operation speed.
  # -1 forces it off on every arm, 1 forces it on, 0 lets the race axis decide
  # (cfgs slot 7: arms 1 and 2). Three-way rather than a boolean so a single
  # binary can A/B the axis against all-off without a second compile — two
  # binaries built minutes apart have confounded a measurement here before.
  # Which arms carry trail reuse, as a bitmask over arm index: bit a set means
  # arm a reuses. 6 = arms 1 and 2, 9 = arms 0 and 3, 15 = all, 0 = none.
  #
  # DEFAULT 0 -- BANKED NEGATIVE. Every assignment was measured in one
  # interleaved 4-column run (33 rows, medians of 3), and judged only on the
  # rows with a measured noise floor, because those are the only ones a 3-rep
  # median can resolve:
  #
  #   qg5-13     (floor 1.14x)  0.851s -> 1.25 / 1.19 / 1.39   REAL regression,
  #                                                            all three masks
  #   bmc-ibm-12 (floor 1.10x)  0.589s -> 0.62 / 0.70 / 0.62   REAL under 9
  #   bmc-ibm-6  (floor 1.03x)  0.044s -> 0.042/0.042/0.041    real, but 3ms
  #   minand064, qg3-09, shuffling-1                           inside floor
  #
  # The geomeans looked good (0.968 / 1.000 / 0.936) and are misleading: total
  # wall time got WORSE for every assignment (39.9s -> 40.1 / 42.5 / 41.0), so
  # the gains sit on cheap rows and the losses on expensive ones. On the full
  # suite the axis scored 35 wins against 33, but that is two credible gains
  # (ibm-2004-03-k70, schooltt) against one credible loss (4pipe), with the
  # other three changes on rows whose floors are 22.24x, 7.48x and 1.62x.
  # +1 net, inside the +/-2 churn band, against a bar set at more than +2.
  #
  # Kept behind the mask rather than deleted, like shrinking above: the
  # machinery is sound (verdicts agree everywhere, f1000 unaffected at any
  # mask) and a future restart/branching change could make it pay.
  # See docs/trail-reuse.md.
  # kissat's --stable=2: never alternate out of stable mode. Distinct from the
  # rejected stable-FIRST experiment, which still alternates.
  #
  # As a GLOBAL setting it is bad — geomean 1.0558, total wall 32.5s -> 47.5s —
  # but the spread is the point: 2bitadd_10 0.32x, ContextModel 0.29x and
  # Break_triple 0.34x FOR it against dspam 20.21x, f600 3.70x and smulo016
  # 3.20x AGAINST. A factor of 60 between best and worst row, with no static
  # predictor, is exactly portfolio.w's criterion for a race axis. Note
  # 2bitadd_10 needs only 1.10x to cross TIE_BAND and this is 3x.
  #
  # (The hypothesis that brought it in — kissat reports ibm-12 7,027 -> 2,291
  # conflicts under --stable=2 — is REFUTED for our solver: bmc-ibm-12 at 7
  # reps is 0.836s off against 0.968s on, i.e. 1.16x worse.)
  -> use_stable_only
    env("WASSAT_STABLE_ONLY") == "1"

  -> use_focused_only
    env("WASSAT_FOCUSED_ONLY") == "1"

  # Which arms run stable-only (reluctant restarts, floor 16384) vs
  # focused-only (fast EMA restarts, floor 64 + target phases, kissat --sat
  # style), as bitmasks over arm index. In a 4-arm raw race:
  #   arms 0, 1: standard focused/stable alternation
  #   arm 2 (bit 2 = 4): fast-restart focused-only + target phases
  #   arm 3 (bit 3 = 8): reluctant-restart stable-only + target phases
  -> stable_only_mask
    return wassat_decimal_in_range("WASSAT_STABLE_ARMS", env("WASSAT_STABLE_ARMS"), 0, 65535) if env("WASSAT_STABLE_ARMS") != nil
    136

  -> focused_only_mask
    return wassat_decimal_in_range("WASSAT_FOCUSED_ARMS", env("WASSAT_FOCUSED_ARMS"), 0, 65535) if env("WASSAT_FOCUSED_ARMS") != nil
    84

  -> trail_reuse_mask
    return wassat_decimal_in_range("WASSAT_REUSE_ARMS", env("WASSAT_REUSE_ARMS"), 0, 255) if env("WASSAT_REUSE_ARMS") != nil
    0

  -> trail_reuse_force
    return 1 if env("WASSAT_REUSE_TRAIL") == "1"
    return -1 if env("WASSAT_REUSE_TRAIL") == "0"
    0

  -> use_vivification
    # The current prefix-conflict pass is a measured net loss: on uuf250 it
    # perturbs a roughly 95k-conflict trajectory into a multi-million-conflict
    # search, and prior BMC measurements also regressed. Keep the technique
    # out of the automatic policy until a stronger form wins the reference
    # gate.
    #
    # Measurement hook (2026-07-28): that verdict rests on uuf250 and BMC --
    # rows wassat already WINS. The same "disabled on evidence from rows we
    # win" pattern hid the SLS burst (97ed3d1) and target phases (7f24dd2),
    # both of which turned out to be large wins once measured on the rows we
    # LOSE. CaDiCaL vivifies on every one of those rows (0.02-0.81% of
    # clauses). This pins the axis so that can be tested without a rebuild.
    return env("WASSAT_VIVIFY") == "1" if env("WASSAT_VIVIFY") != nil
    false

  # Multi-agent path-planning encodings with this narrow width mix are
  # unusually trajectory-sensitive. Across the tracked breadth corpus the
  # gate matches exactly the two MRPP rows; across all 178 locally available
  # 2026 instances it matches only mrpp_8x8. On that row, twelve raw arms plus
  # the two representation arms cut the median roughly in half, while four
  # arms leave most of the available phase basins unsampled.
  -> use_planning_diversity
    return false if @nvars < 1000 || @nclauses < 20000
    return false if @units < 128 || @max_clause != 5
    wide = @nclauses - @units - @binary - @ternary
    return false if wide * 6 < @nclauses || wide * 3 > @nclauses
    return false if @binary * 3 < @nclauses || @binary * 2 > @nclauses
    @ternary * 4 >= @nclauses

  -> raw_race_arms
    # Re-enabled 2026-07-25 after the fault was isolated and fixed: the
    # SIGBUS was an inline-cache publication tear (key stored before
    # fn_ptr/arity with no ordering, so a second arm could dispatch
    # through a stale pointer or a zero arity). runtime.h now invalidates,
    # fills, then release-publishes, and readers re-check the key.
    #
    # Diversity is the point, not raw parallelism: this session measured
    # the same instances swinging 2-15x on trajectory alone (lr5 solved in
    # 4s once the configuration changed; bmc-ibm-10 moved 20% on watch
    # order; bmc-ibm-12 spans 4.9k-17k conflicts across configurations).
    # Racing configurations takes the min instead of gambling on one.
    # Measurement hook: racing diversified arms makes a raw-kernel run
    # non-deterministic by construction, so any A/B on a technique that
    # changes the trajectory has to be able to pin the arm count — and to pin
    # it at ONE to get a deterministic reading at all. Same spirit as
    # WASSAT_RAW_AT.
    #
    # NO STATIC PREDICTOR EXISTS FOR THIS, so the rule stopped trying to be one.
    # It used to be a clause-count ladder (1 below 50k, 4 below 150k, 8 above)
    # and that ladder was wrong in BOTH directions inside a single size band:
    # 3bitadd_31 at 31k wanted more arms and paid 3-8x for getting one, while
    # smulo016 at 8.7k and minand064 at 43k gain nothing from a second arm.
    # Clause count carries no signal about how much trajectory diversity an
    # instance needs — the same shape as the preprocessing-yield question the
    # race already answered by racing instead of predicting.
    #
    # FOUR, measured 2026-07-26 against reference.py's own parity and survey
    # rows (29 rows scored, 11 excluded for exceeding the 25s budget on every
    # column rather than being counted as ties), three reps, min-of-3, one
    # binary driven by WASSAT_ARMS so the columns cannot differ by anything but
    # width, every `s` line checked against the published answer and across
    # columns. Geomean of per-row (width / ladder):
    #
    #   width 2   1.006      width 4   0.983      width 6   0.967
    #
    # 4 and 6 are the same number here: 6 moved 0.948 -> 0.967 between two and
    # three reps while 4 held 0.981 -> 0.983, and the gap between them is
    # smaller than that movement. 4 is the one that ships because four raw arms
    # plus the two preprocessing arms is six threads, which is exactly this
    # machine's performance-core count; six raw arms is eight threads and
    # oversubscribes them. That reasoning is about core supply, not about this
    # corpus, so it is the safer constant on the smaller machines this
    # self-hosts on too.
    #
    # What the change actually buys is the removal of a catastrophic row, not a
    # big average: the ladder is 3.1x slower than width 4 on 3bitadd_31, and
    # width 4's own worst row against the ladder is 1.85x (mrpp_6x6#14_10).
    # Total wall across the scored rows is a wash (30.5s -> 31.9s); the geomean
    # is the honest breadth statistic and the one the scoreboard already uses.
    #
    # TWO BANKED NEGATIVES from the same campaign, so neither gets re-derived:
    #
    # 1. Width 2 looked like the answer on a 9-instance sweep (geomean 1.05
    #    against a per-row oracle, where the ladder scored 1.38) and was then
    #    falsified by the breadth set above, where it is a wash. Nine rows
    #    chosen because they were interesting is a tuning set, not evidence.
    #
    # 2. Making arm 0 the serial post-probe configuration at every width —
    #    on the theory that a race should contain the configuration you would
    #    have run if you were not racing — is a 3.3% NET LOSS (geomean 1.033,
    #    isolated at fixed width 4). It does exactly what it was meant to on
    #    mrpp_6x6#14_10 (1.85x -> 0.54x) and loses more than that back on
    #    ContextModel 1.98x, bench_1614 1.97x and ibm-2004-03-k70 1.72x. The
    #    reseed on arm 0 is load-bearing: its diversity is worth more than
    #    retaining the serial trajectory, exactly as the matrix comment in
    #    portfolio.w already claimed.
    #
    # STILL OPEN. The measurement ran with ~2.3 foreign cores busy; contention
    # can only understate a wide race, never overstate it, so the width-6 row
    # is a lower bound on what a quiet machine would show. Two instances show
    # contention-immune trajectory wins that only appear above width 4 —
    # smulo016 234,312 -> 122,873 conflicts and minand064 94,504 -> 40,420 at
    # width 16 — so the ceiling is a function of free performance cores, and
    # the principled rule is total race width (raw + preprocessing arms)
    # against that number.
    return env("WASSAT_ARMS").to_i if env("WASSAT_ARMS") != nil
    # One core: one raw search. Diversity across raw configurations is bought
    # with cores this mode does not have; the preprocessed renderings stay,
    # because they solve a different formula.
    return 1 if wassat_sequential?
    # Fill no more than the cores left after the two representation arms,
    # capped at the breadth-set winner (four). This preserves four raw + two
    # preprocessed arms on the development host, but does not oversubscribe a
    # 2- or 4-core machine.
    cores = System.cpu_count ## i64
    arms = cores - 2
    arms = 1 if arms < 1
    if self.use_planning_diversity
      arms = 12 if arms > 12
    elsif cores >= 10
      arms = 8 if arms > 8
    else
      arms = 4 if arms > 4

    # A clause-count ladder could not predict useful diversity, but formula
    # size DOES predict resident memory. Estimate the fixed flat solver
    # structures conservatively and keep all raw arms below one third of
    # physical RAM, leaving room for the parsed formula and preprocessing
    # renderings. Unknown memory (zero) leaves the CPU-only decision intact.
    memory = System.physical_memory_bytes ## i64
    if memory > 0
      per_arm = wassat_cdcl_arena_bytes_counts(@nvars, @nclauses, @nliterals)
      budget = wassat_race_memory_budget_bytes(memory)
      while arms > 1 && per_arm * arms > budget
        arms -= 1
    arms

  -> lookahead_candidates
    # Trial propagation is a strong win for compact random 3-SAT and
    # pigeonhole-like "one long choice plus many binary exclusions" tasks,
    # but it multiplies decision work and destroys the tuned CDCL trajectory
    # on uuf100/uuf250-scale random kernels. Keep rollout to the small random
    # class where it wins; select it from shape rather than exposing a knob.
    #
    # "One long choice" is part of the shape, not a figure of speech. In the
    # pigeonhole-like members each variable sits in one or two long clauses
    # (php, clique, mexam, homer, os_fwalk: 1.0 long-clause occurrences per
    # variable; count_p2 2.0; Break 3.1; the x9 Hamiltonian rows 4.0). A
    # covering formula has the same clause-length histogram but every variable
    # sits in ~120 rows (SCPC-500-*: 3,000 positive rows over 500 variables).
    # There the rollout is the whole loss: it replaces VSIDS/VMTF on EVERY arm
    # built from the formula by 32 trial propagations per decision over the
    # first 16 unassigned variables in index order. SCPC-500-19 measured 1,611
    # propagations per conflict and no verdict in 120s with it, 72 per conflict
    # and a refutation in 306k conflicts without it (CaDiCaL: 69 and 566k).
    # WASSAT_LOOKAHEAD pins the candidate count for A/B measurement.
    return wassat_decimal_in_range("WASSAT_LOOKAHEAD", env("WASSAT_LOOKAHEAD"), 0, 64) if env("WASSAT_LOOKAHEAD") != nil
    random3 = @nvars >= 20 && @nvars <= 64 && @nclauses >= 80 && @ternary * 4 >= @nclauses * 3
    choice_binary = @nvars >= 20 && @nvars <= 512 && @nclauses >= 100 && @nclauses <= 25000 && @binary * 2 >= @nclauses && @max_clause >= 4 && @max_clause <= 48
    choice_binary = false if choice_binary && self.long_occurrences > WASSAT_LOOKAHEAD_CHOICE_DENSITY * @nvars
    return 16 if random3 || choice_binary
    0

  # Literal occurrences in clauses of width three and up.
  -> long_occurrences
    @nliterals - 2 * @binary - @units

  -> continue_scout?
    # Continuation earns an extra runnable arm only on the compact random-3
    # and choice/binary families where the bounded scout is itself a useful
    # specialist. On general structured SAT it merely contends with the four
    # established matrix arms (mrpp6 median regressed 31%).
    self.lookahead_candidates > 0

  -> probe_ms(raw)
    raw ? 150 : 120

  -> probe_conflicts(raw)
    if env("WASSAT_PROBE_CONFLICTS") != nil
      return wassat_decimal_in_range(
        "WASSAT_PROBE_CONFLICTS", env("WASSAT_PROBE_CONFLICTS"),
        1, 2000000000
      )
    # Once the expensive lucky arena is absent on the strict dense ternary
    # shape, 128 conflicts are enough to hand off to its productive raw race.
    # Paired ntil33 runs improve 2.06s -> 2.00s with the same verified arm-3
    # model; siblings reduce the scout from 66/84ms to 11/12ms. Keep this
    # behind the same shape gate: globally forcing 128 cancels the fast exact
    # XOR arm on mod2 instances.
    return 128 if raw && self.short_dense_ternary_scout?
    return 256 if raw && @nvars >= 50 && @nvars <= 150 && @nclauses >= 200 && @nclauses <= 750 && @ternary * 4 >= @nclauses * 3
    # Hand off large kernels sooner when diversified raw arms will replace
    # the scout. Goldcrest spends seconds on the discarded 128..512 prefix.
    # Keep 512 when memory or CPU limits leave one raw arm: the serial
    # fallback reuses the scout and enables chronological backtracking after
    # the handoff, so a smaller cap also changes its search trajectory.
    # In particular, cabp-X-can__715 regresses at an unconditional cap of 128.
    # Smaller kernels retain the 1-2k-conflict bmc-ibm scout wins.
    if raw && @nclauses >= 1000000
      return self.raw_race_arms > 1 ? 128 : 512
    raw ? 2000 : 4000

  -> reduce_limit
    @nclauses < 20000 ? 2000 : 4000

  -> reduce_step
    @nclauses < 20000 ? 300 : 1000

  -> summary(raw)
    avg100 = @nclauses == 0 ? 0 : 100 * @nliterals / @nclauses
    "raw=[raw] vars=[@nvars] clauses=[@nclauses] literals=[@nliterals] avg_clause_x100=[avg100] binary=[@binary] ternary=[@ternary] lookahead=[self.lookahead_candidates]"

# Bound the serial lucky shot before the retained CDCL scout. This budget is
# shared across its four dives and checked between complete propagations.
# Successful large-input controls used at most 3.2 assignment sweeps; the
# allowable-sequence miss consumed 247 sweeps before ordinary search started.
# Other lucky arms remain independent; zero restores the unbounded control.
-> wassat_scout_lucky_prop_budget(nv)
  return wassat_decimal_in_range("WASSAT_SCOUT_LUCKY_PROPS", env("WASSAT_SCOUT_LUCKY_PROPS"), 0, 4000000000) if env("WASSAT_SCOUT_LUCKY_PROPS") != nil
  8 * nv

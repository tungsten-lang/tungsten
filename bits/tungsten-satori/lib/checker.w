# Satori checker — the proof-checking, tactics, caching and lookup core.
#
# Trusted base: term.w (data), kernel.w, eval.w, checkers.w.
# Everything else (elaboration, tactics, automation) builds theorems only
# through the kernel's rules. Discovery commands live in lib/discovery/
# and the sibling `satori-discover` binary so edits to discovery heuristics
# do not rebuild the checker or invalidate .satc module caches.

use term
use printer
use checkers
use eval
use kernel
use derived
use lexer
use parser
use elab
use shape
use simp
use solvers/arith
use solvers/linear_constraints
use solvers/rational_roots
use solvers/integer_intervals
use solvers/finite_choices
use solvers/omega_guards
use solvers/omega_partitions
use solvers/omega_sums
use solvers/integer_differences
use solvers/integer_exclusions
use solvers/distinct_interval
use solvers/congruence
use solvers/proposition_table
use solvers/proposition_parity
use solvers/proposition_clauses
use solvers/proposition_implications
use solvers/predicate_logic
use solvers/relation_paths
use solvers/counted_paths
use solvers/ranking_run
use solvers/normalization_search
use solvers/descent_search
use solvers/ranking_search
use satbridge
use transfer
use solvers/polynomial
use solvers/polynomial_ideal
use solvers/polynomial_sign
use solvers/semidefinite
use solvers/square_certificate
use solvers/residue_search
use solvers/auto_composition
use solvers/sequence_models
use solvers/algebra_laws
use solvers/map_transport
use solvers/identity_closure
use solvers/invariant_predicate
use solvers/structural_induction
use solvers/finite_reindex
use solvers/list_predicates
use solvers/tail_search
use solvers/analytic_search
use tactics
use pattern
use incremental
use session
use satc_workers
use find

SATORI_VERSION = "0.1.0"
SATORI_SPLIT_PROTOCOL = "⋯ satori split protocol 8"
SATORI_DISCOVER_COMMANDS = [
  "prove",
  "discover-highest",
  "discover-exchange",
  "discover-structure",
  "discover-invariant",
  "discover-algebra",
  "discover-roots",
  "discover-jordan",
  "discover-cubic",
  "discover-exceptional",
  "discover-extension"
]

-> satori_usage
  << "Satori [SATORI_VERSION] — a concise proof language with a small kernel"
  << ""
  << "USAGE"
  << "    satori check FILE.sat ...     check proofs (default command)"
  << "    satori warm \[-j N\] FILE.sat ... prewarm .satc caches across the import DAG"
  << "    satori prove FILE.sat         find and print checked proofs for bare statements"
  << "    satori discover-highest --tensor \[--max-dimension N] TYPE LEFT RIGHT    construct embeddings and projections for two label vectors"
  << "    satori discover-highest --prove-impossible \[--max-dimension N] \[--dimension N] TYPE    exclude dimensions by the Weyl formula"
  << "    satori discover-highest \[--weyl|--casimir|--realize] \[--max-dimension N] \[--dimension N] \[--form symmetric|alternating|none] TYPE \[LABELS]    synthesize or check highest weights"
  << "    satori discover-exchange FILE.sat  infer bracket laws from scalar polynomials"
  << "    satori discover-structure FILE.sat  learn composition laws from polynomial updates"
  << "    satori discover-invariant FILE.sat  construct norm representations from scalar invariants"
  << "    satori discover-algebra FILE.sat  infer products, obstructions and derivations"
  << "    satori discover-extension \[--simple \[--mixed] | --mixed \[--unrestricted]] \[--dimension N] \[--height N | --unbounded] \[--max-copies N] FILE.sat    search for Lie brackets from forms"
  << "    satori discover-extension --prove-total \[--mixed] FILE.sat    recover a simple extension and certify total dimension for its local response"
  << "    satori discover-extension --prove-input FILE.sat    minimize simple extensions for the independent input embeddings"
  << "    satori discover-extension --prove-input --bounds FILE.sat    stop at dimension intervals for binary forms"
  << "    satori discover-extension --prove-input --classified FILE.sat    include alternate classification arguments and fundamental modules"
  << "    satori discover-extension \[--prove-minimal] --mixed (--equivariant | --free-complement) \[--max-copies K] FILE.sat    allow arbitrary auxiliary dimension"
  << "    satori discover-extension --prove-impossible --mixed --equivariant \[--max-copies 1] FILE.sat    exclude an output on all or one copy"
  << "    satori discover-extension --prove-impossible --mixed --free-complement FILE.sat    prove the infinitesimal stabilizer is zero"
  << "    satori discover-extension --prove-impossible \[--max-copies 1 | --copies N \[--mixed]] FILE.sat    prove a split or exact copy obstruction"
  << "    satori discover-extension --prove-impossible --dimension N --max-copies K FILE.sat    prove a dimension bound"
  << "    satori discover-extension --prove-minimal \[--simple \[--mixed] | --mixed \[--unrestricted]] \[--dimension N] \[--height N] \[--max-copies K] FILE.sat    certify the minimum copy count"
  << "    satori discover-exceptional FILE.sat  search for invariants, their symmetries and graded Lie algebras"
  << "    satori discover-cubic FILE.sat  infer Jordan invariants and the cubic stabilizer"
  << "    satori discover-jordan FILE.sat  construct Hermitian Jordan products and their derivations"
  << "    satori discover-roots FILE.sat  derive split and Hermitian root systems from norms"
  << "    satori find 'CONCLUSION'      find library declarations by statement"
  << "    satori stats FILE.sat ...     check and print line/theorem counts"
  << "    satori check-transfer ORIGINAL.cnf TRANSFER.cnf PROOF.lrat"
  << "    satori emit-transfer ORIGINAL.cnf TRANSFER.cnf OUTPUT.cnf"
  << "    satori version"
  << "    satori check -j N FILE.sat    split mode: each theorem in its own process, N at a time"
  << "                                  (fresh memory per theorem; same verdict and trust tags)"
  << ""
  << "OPTIONS"
  << "    --incremental                 reuse verified declarations in edited files (serial)"
  << "    --no-cache                    bypass module and declaration caches"
  << "    --audit                       include foundational dependencies in #axioms (serial, uncached)"
  << ""
  << "ENVIRONMENT"
  << "    SATORI_ROOT         Tungsten checkout (prelude + SAT solver); default: cwd"
  << "    SATORI_SOLVER       external SAT solver emitting LRAT (default: wassat)"
  << "    SATORI_CACHE_DIR    .satc/split/LRAT cache directory (default: ~/.tungsten/cache/satori)"
  << "    SATORI_SATC_JOBS    worker count for parallel .satc DAG prewarming (default: auto)"
  << "    SATORI_DISCOVER_BIN override path to the satori-discover executable"
  << "    SATORI_NO_CACHE     set to 1 to bypass .satc verified module cache"
  << "    SATORI_METAL        set to 0 to use CPU-only modular witness search"

-> satori_digits?(s)
  if s.size == 0
    return false
  i = 0
  while i < s.size
    if !"0123456789".include?(s.slice(i, 1))
      return false
    i += 1
  true

-> satori_root
  root = Env.get("SATORI_ROOT")
  if root == nil || root == ""
    root = Dir.pwd
    if !File.exist?(root + "/bits/tungsten-satori/prelude/prelude.sat")
      root = Env.get("HOME") + "/tungsten"
  root

-> satori_discover_argv(args)
  env_bin = Env.get("SATORI_DISCOVER_BIN")
  if env_bin != nil && env_bin != ""
    return [env_bin] + args
  exe_dir = System.executable_dir
  if exe_dir != nil && exe_dir != ""
    sibling = exe_dir + "/satori-discover"
    if File.exist?(sibling) && !Dir.directory?(sibling)
      return [sibling] + args
  root = satori_root
  installed = root + "/bits/tungsten-satori/bin/satori-discover"
  if File.exist?(installed) && !Dir.directory?(installed)
    return [installed] + args
  tbin = root + "/bin/tungsten"
  script = root + "/bits/tungsten-satori/bin/satori-discover.w"
  if File.exist?(tbin) && File.exist?(script)
    return [tbin, script, "--"] + args
  nil

-> satori_exec_discover(args)
  argv_list = satori_discover_argv(args)
  if argv_list == nil
    << "error: cannot locate satori-discover executable (set SATORI_DISCOVER_BIN or build tungsten-satori)"
    return 1
  Process.spawn(argv_list).wait

-> satori_checker_main(args)
  if args.size == 0 || args[0] == "help" || args[0] == "--help"
    satori_usage
    return 0
  if args[0] == "version"
    << "satori " + SATORI_VERSION
    return 0
  if args[0] == "check-transfer" || args[0] == "emit-transfer"
    return satori_transfer_main(args)
  if args[0] == "--satc-worker" && args.size == 3
    return satc_worker(args[1], args[2])
  if args[0] == "--build-satc"
    if args.size != 4
      return 1
    begin
      return satc_build_one(satori_root, args[1], args[2], args[3]) ? 0 : 1
    rescue _e
      return 1
  if SATORI_DISCOVER_COMMANDS.include?(args[0])
    return satori_exec_discover(args)
  if args[0] == "find"
    return satori_find(satori_root, args)
  if args[0] == "warm"
    return satori_warm(satori_root, args)
  stats = false
  only = nil
  jobs = 0
  no_cache = false
  audit = false
  incremental = false
  files = []
  i = 0
  while i < args.size
    a = args[i]
    if a == "check" || a == "stats"
      stats = a == "stats"
    elsif a == "--incremental"
      incremental = true
    elsif a == "--no-cache"
      no_cache = true
    elsif a == "--audit"
      audit = true
    elsif a == "--only" && i + 1 < args.size
      if !satori_digits?(args[i + 1])
        << "error: --only requires a nonnegative theorem index"
        return 1
      only = args[i + 1].to_i
      i += 1
    elsif a == "-j" && i + 1 < args.size
      jobs = args[i + 1].to_i
      if !satori_digits?(args[i + 1]) || jobs <= 0
        << "error: -j requires a positive job count"
        return 1
      i += 1
    elsif a == "-j" || a == "--only"
      << "error: " + a + " requires an argument"
      return 1
    else
      files.push(a)
    i += 1
  if files.size == 0
    << "error: no input files"
    return 1
  if audit && (jobs > 0 || only != nil)
    << "error: --audit requires serial proof replay without -j or --only"
    return 1
  if only == 0
    << SATORI_SPLIT_PROTOCOL
  root = satori_root
  failures = 0
  if jobs > 0
    files.each -> (f)
      failures += split_check(root, f, jobs, no_cache)
    if failures > 0
      return 1
    return 0
  files.each -> (f)
    s = Session.new(root)
    s.k.audit = audit
    if no_cache
      s.no_cache = true
    s.only = only
    if only != nil && only > 0
      path = Env.get("SATORI_SPLIT_PREMISES")
      if path != nil && path != ""
        split_lines(path).each -> (tag) s.split_premises[tag] = true
    s.load_prelude
    t0 = ccall("__w_clock")
    s.run_file(f, incremental)
    if only != nil && only > 0 && s.premise_retry.size > 0
      << "⋯ select " + s.premise_retry.keys.join(" ")
    dt = ccall("__w_clock") - t0
    failures += s.failures
    st = s.stats
    status = "OK"
    if only != nil && only > s.thm_index
      << "✗ " + f + ": there is no theorem " + only.to_s
      failures += 1
      status = "FAILED (1)"
    if s.failures > 0
      status = "FAILED (" + s.failures.to_s + ")"
    << "── " + f + ": " + status + " — " + s.stats_line + ", " + (st["lines"]).to_s + " lines, " + ((dt * ~1000.0).round / ~1000.0).to_s + " s"
  if failures > 0
    return 1
  0

# ---- parallel .satc cache prewarming ---------------------------------------------------

-> satori_prewarm_files(root, files, jobs = 0)
  s = Session.new(root)
  s.quiet = true
  s.suppress_stdout = true
  if jobs > 0
    s.satc_jobs = jobs
  s.load_prelude
  if s.failures > 0 || s.no_cache || satc_toolchain_sig(root) == nil
    return [0, 1, 1, 0]
  entries = []
  prel_real = File.expand_path(s.prelude_dir)
  prel_prefix = prel_real + "/"
  files.each -> (f)
    if File.exist?(f)
      abs = File.expand_path(f)
      if abs.starts_with?(prel_prefix) && abs.ends_with?(".sat")
        mod = abs.slice(prel_prefix.size, abs.size - prel_prefix.size - 4).gsub("/", ".")
        entries.push([mod, path_dirname(abs), true, true])
      else
        dir = path_dirname(f)
        s.scan_import_names(File.read(f)).each -> (imp)
          entries.push([imp, dir, false, false])
    else
      entries.push([f, Dir.pwd, false, false])
  result = s.prewarm_imports_list(entries)
  s.missing_imports.each -> (missing) << "✗ cannot resolve import " + missing
  result

-> satori_warm(root, args)
  jobs = 0
  files = []
  i = 1
  while i < args.size
    a = args[i]
    if a == "-j" && i + 1 < args.size
      if !satori_digits?(args[i + 1]) || args[i + 1].to_i <= 0
        << "error: -j requires a positive job count"
        return 1
      jobs = args[i + 1].to_i
      i += 1
    elsif a == "-j"
      << "error: -j requires an argument"
      return 1
    else
      files.push(a)
    i += 1
  if files.size == 0
    << "usage: satori warm \[-j N\] FILE.sat ..."
    return 1
  t0 = ccall("__w_clock")
  res = satori_prewarm_files(root, files, jobs)
  dt = ccall("__w_clock") - t0
  << "── warm: " + res[0].to_s + " built, " + res[1].to_s + " failed, " + ((dt * ~1000.0).round / ~1000.0).to_s + " s wall, " + res[2].to_s + " workers, " + res[3].to_s + " processes"
  res[1] > 0 ? 1 : 0

# ---- split mode ------------------------------------------------------------------------

-> split_lines(path)
  if !File.exist?(path)
    return []
  File.read(path).split("\n")

# What a worker printed about theorem k. Empty unless its closing marker is
# there: a worker killed while writing can cut a tag list short, and a cut
# list reads as no tags. The marker names the sources the worker read, which
# must be those the skeleton read.
-> split_block(lines, k, mark)
  out = []
  inside = false
  open_m = "⟦" + k.to_s + "⟧"
  close_m = "⟦/" + k.to_s + " " + mark + "⟧"
  lines.each -> (l)
    if inside && l == close_m
      return out
    if inside
      out.push(l)
    if l == open_m
      inside = true
  []

-> split_source_changed?(lines, k, mark)
  prefix = "⟦/" + k.to_s + " "
  lines.any?(-> (l) l.starts_with?(prefix) && l != prefix + mark + "⟧")

# [base text, own tags, split dependencies] of a "✓ name : stmt   [tags]" line
-> split_tags(line)
  parts = line.split("   \[")
  if parts.size < 2 || !line.ends_with?("]")
    return [line, [], []]
  base = arr_sub(parts, 0, parts.size - 1).join("   \[")
  last = parts[parts.size - 1]
  body = last.slice(0, last.size - 1)
  own = []
  deps = []
  body.split(", ").each -> (t)
    if t.starts_with?("split:")
      deps.push(t.slice(6, t.size - 6))
    elsif t != ""
      own.push(t)
  [base, own, deps]

-> split_resolve(name, own, deps, memo, failed, stack)
  if memo.has_key?(name)
    return memo[name]
  out = []
  if own.has_key?(name)
    own[name].each -> (t)
      if !out.include?(t)
        out.push(t)
  if deps.has_key?(name) && !stack.include?(name)
    stack.push(name)
    deps[name].each -> (d)
      if failed.has_key?(d)
        if !out.include?("uses-failed:" + failed[d])
          out.push("uses-failed:" + failed[d])
      split_resolve(d, own, deps, memo, failed, stack).each -> (t)
        if !out.include?(t)
          out.push(t)
    stack.pop
  memo[name] = out
  out

-> split_partial_note(line, own, deps, memo, failed)
  st = split_tags(line)
  parts = st[0].split("\t")
  if parts.size < 2 || parts.size > 4 || st[2].size == 0
    return nil
  st[2].each -> (id)
    if failed.has_key?(id) || !own.has_key?(id)
      return nil
    tags = split_resolve(id, own, deps, memo, failed, [])
    if tags.any?(-> (tag) tag == "sorry" || tag.starts_with?("uses-failed:"))
      return nil
  partial_proof_note(parts[1], parts.size >= 3 ? parts[2] : nil, parts.size == 4 ? parts[3] : nil)

-> split_check(root, f, jobs, no_cache = false)
  t0 = ccall("__w_clock")
  bin = Env.get("SATORI_BIN")
  if bin == nil || bin == ""
    bin = System.executable_path
    if bin == ""
      bin = root + "/bits/tungsten-satori/bin/satori"
  mem = Env.get("SATORI_JOB_MEM_MB")
  if mem == nil || mem == ""
    mem = "6144"
  secs = Env.get("SATORI_JOB_SECONDS")
  if secs == nil || secs == ""
    secs = "3600"
  nc_flag = no_cache ? "--no-cache" : ""
  cache = satori_cache_dir() + "/split"
  File.mkdir_p(cache)
  dir = ccall("__w_mkdtemp_in", cache, "split")
  if dir == nil
    << "✗ " + f + ": could not create a split checking directory"
    return 1
  nfail = 0
  begin
    if !no_cache
      satori_prewarm_files(root, [f], jobs)
    if no_cache
      p = Process.spawn(["/bin/sh", "-c", "SATORI_ROOT=\"$3\" \"$0\" --no-cache --only 0 \"$1\" > \"$2\" 2> \"$2.err\"; if test -s \"$2.err\"; then echo >> \"$2\"; cat \"$2.err\" >> \"$2\"; fi", bin, f, dir + "/out.0", root])
      p.wait
    else
      p = Process.spawn(["/bin/sh", "-c", "SATORI_ROOT=\"$3\" \"$0\" --only 0 \"$1\" > \"$2\" 2> \"$2.err\"; if test -s \"$2.err\"; then echo >> \"$2\"; cat \"$2.err\" >> \"$2\"; fi", bin, f, dir + "/out.0", root])
      p.wait
    skel = split_lines(dir + "/out.0")
    if !skel.include?(SATORI_SPLIT_PROTOCOL)
      << "✗ " + f + ": split worker is incompatible or failed to start; use a matching Satori binary (SATORI_BIN)"
      return 1
    names = []
    indices = []
    marks = []
    registrations = {}
    skel.each -> (l)
      if l.starts_with?("⋯ split ")
        parts = l.split("⋯ split ")[1].split(" ")
        indices.push(parts[0])
        names.push(parts[1])
        marks.push(parts[2])
        if parts.size == 4 && parts[3] == "auto"
          registrations[parts[0]] = parts[1]
    if names.size > 0
      File.write(dir + "/indices", indices.join("\n") + "\n")
      # Fast-exit loop checks child completion every 10 ms for the first 50 ms before entering 250 ms RSS watchdog.
      job = "export SATORI_SPLIT_PREMISES=\"$8\"; out=\"$4/out.$3\"; idx=$(sed -n \"${3}p\" \"$4/indices\"); if test -n \"$7\"; then SATORI_ROOT=\"$5\" \"$0\" \"$7\" --only \"$idx\" \"$1\" > \"$out\" 2> \"$out.err\" & else SATORI_ROOT=\"$5\" \"$0\" --only \"$idx\" \"$1\" > \"$out\" 2> \"$out.err\" & fi; pid=$!; "
      job = job + "for _fast in 1 2 3 4 5; do kill -0 $pid 2>/dev/null || break; sleep 0.01; done; t=0; "
      job = job + "while kill -0 $pid 2>/dev/null; do r=$(ps -o rss= -p $pid 2>/dev/null | tr -d ' '); "
      job = job + "if test -n \"$r\" && test \"$r\" -gt $(( $2 * 1024 )); then kill -9 $pid; echo 'satori-split: memory limit' >> \"$out.err\"; break; fi; "
      job = job + "if test $t -gt $(( $6 * 4 )); then kill -9 $pid; echo 'satori-split: time limit' >> \"$out.err\"; break; fi; "
      job = job + "sleep 0.25; t=$((t+1)); done; wait $pid; if test -s \"$out.err\"; then echo >> \"$out\"; cat \"$out.err\" >> \"$out\"; fi"
      if jobs > 1
        drv = "seq 1 \"$1\" | xargs -P \"$2\" -I{} /bin/sh -c \"$3\" \"$4\" \"$5\" \"$6\" {} \"$7\" \"$8\" \"$9\" \"${10}\""
        q = Process.spawn(["/bin/sh", "-c", drv, "sh", names.size.to_s, jobs.to_s, job, bin, f, mem, dir, root, secs, nc_flag])
        q.wait
    blocks = {}
    own = {}
    deps = {}
    failed = {}
    memo = {}
    trusted = {}
    path = dir + "/trusted"
    workers = names.size
    k = 0
    while k < names.size
      nm = names[k]
      id = indices[k]
      out = dir + "/out." + (k + 1).to_s
      worker = ["/bin/sh", "-c", job, bin, f, mem, (k + 1).to_s, dir, root, secs, nc_flag, path]
      if jobs == 1
        # Every prior result is already known. Pass checked premises on the
        # first attempt, before a closed goal falls back to recomputation.
        Process.spawn(worker).wait
      lines = split_lines(out)
      if jobs > 1 && trusted.size > 0
        requests = lines.find(-> (line) line.starts_with?("⋯ select split:"))
        requested = requests != nil && requests.split(" ").any?(-> (tag) trusted.has_key?(tag))
        # The speculative worker can hit its cap before emitting a request.
        capped = lines.any?(-> (line) line.contains?("tungsten: memory limit exceeded:") || line == "satori-split: memory limit")
        if requested || capped
          Process.spawn(worker).wait
          workers += 1
          lines = split_lines(out)
      b = split_block(lines, indices[k].to_i, marks[k])
      if b.size == 0 || !b[0].starts_with?("✓ ")
        failed[id] = nm
        if b.size == 0
          tail = []
          lines.each -> (l)
            if l.starts_with?("satori-split:") || l.starts_with?("✗")
              tail.push(l)
          b = ["✗ theorem " + nm + ": its checking process stopped " + tail.join(" ")]
          if split_source_changed?(lines, indices[k].to_i, marks[k])
            b = ["✗ theorem " + nm + ": a source file changed while it was being checked"]
      else
        st = split_tags(b[0])
        own[id] = st[1]
        deps[id] = st[2]
        error = auto_registration_error(split_resolve(id, own, deps, memo, failed, []))
        if error == nil
          tag = "split:" + id
          trusted[tag] = true
          File.open(path, "a") -> (handle) handle.write(tag + "\n")
        elsif registrations.has_key?(id)
          failed[id] = nm
          b = ["✗ theorem " + nm + ": " + error]
      blocks[id] = b
      k += 1
    skel.each -> (l)
      if l.starts_with?("⋯ split ")
        id = l.split("⋯ split ")[1].split(" ")[0]
        b = blocks[id]
        if failed.has_key?(id)
          nfail += 1
          b.each -> (x)
            if x.starts_with?("⋯ partial-proof\t")
              note = split_partial_note(x, own, deps, memo, failed)
              if note != nil
                << note
            else
              << x
        else
          st = split_tags(b[0])
          tags = split_resolve(id, own, deps, memo, failed, [])
          line = st[0]
          if tags.size > 0
            line = line + "   \[" + tags.join(", ") + "\]"
          << line
          arr_sub(b, 1, b.size - 1).each -> (x)
            << x
      elsif l.starts_with?("⋯ axioms ")
        st = split_tags(l)
        prefix = "⋯ axioms "
        nm = st[0].slice(prefix.size, st[0].size - prefix.size)
        tags = st[1]
        st[2].each -> (d)
          if failed.has_key?(d) && !tags.include?("uses-failed:" + failed[d])
            tags.push("uses-failed:" + failed[d])
          split_resolve(d, own, deps, memo, failed, []).each -> (t)
            if !tags.include?(t)
              tags.push(t)
        if tags.size == 0
          << nm + " depends only on the foundational kernel"
        else
          << nm + " depends on: " + tags.join(", ")
      elsif l.starts_with?("── ")
        0
      elsif l == SATORI_SPLIT_PROTOCOL
        0
      else
        if l.starts_with?("✗")
          nfail += 1
        << l
    dt = ccall("__w_clock") - t0
    info = ""
    finished = false
    skel.each -> (l)
      if l.starts_with?("── ")
        finished = true
    if !finished
      nfail += 1
      << "✗ " + f + ": the elaboration process stopped before the end of the file"
      tail = []
      skel.each -> (l)
        if l.starts_with?("unhandled") || l.starts_with?("satori-split:") || l.starts_with?("error")
          tail.push(l)
      if tail.size > 0
        << "  " + tail.join(" ")
    skel.each -> (l)
      if l.starts_with?("── ")
        parts = l.split(" — ")
        if parts.size > 1
          sp = parts[1].split(", ")
          info = arr_sub(sp, 0, sp.size - 1).join(", ")
    status = "OK"
    if nfail > 0
      status = "FAILED (" + nfail.to_s + ")"
    << "── " + f + ": " + status + " — " + info + ", " + ((dt * ~1000.0).round / ~1000.0).to_s + " s wall, " + workers.to_s + " theorem processes, " + jobs.to_s + " at a time"
  ensure
    Process.spawn(["/bin/rm", "-rf", dir]).wait
  nfail

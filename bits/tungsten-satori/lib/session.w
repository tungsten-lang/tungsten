# Satori session: runs commands, keeps the environment of theorems, simp
# rules, equation lemmas and induction principles, and reports results.

SATC_TOOLCHAIN_CACHE = {}

# Prefixed families moved from prelude root into subdirectories. Legacy
# `import <prefix>_<name>` statements resolve transparently to `<prefix>.<name>`.
PRELUDE_NAMESPACE_PREFIXES = ["dyadic", "finite", "graph47", "simple", "log"]

# Files under lib/ that are never loaded by the proof checker (discovery entry
# point and standalone spec helpers). Everything under lib/discovery/ is also
# excluded so edits to discovery heuristics never invalidate .satc caches.
SATC_NON_CHECKER_FILES = ["satori.w", "eval_ref.w", "packing_bounds.w"]

-> satc_checker_files(lib_dir)
  if lib_dir == nil || lib_dir == "" || !File.exist?(lib_dir + "/kernel.w") || !File.exist?(lib_dir + "/checker.w")
    return nil
  prefix = lib_dir.ends_with?("/") ? lib_dir : lib_dir + "/"
  disc_prefix = prefix + "discovery/"
  files = []
  collect = -> (path)
    if path.ends_with?(".w") && !path.starts_with?(disc_prefix)
      rel = path.slice(prefix.size, path.size - prefix.size)
      if !SATC_NON_CHECKER_FILES.include?(rel)
        files.push(rel)
  File.walk(lib_dir, collect)
  files.size > 0 ? files.sort : nil

-> satori_cache_dir
  env = Env.get("SATORI_CACHE_DIR")
  if env != nil && env != ""
    return env
  cache = Env.get("TUNGSTEN_CACHE_DIR")
  if cache != nil && cache != ""
    return cache + "/satori"
  store = Env.get("TUNGSTEN_BUILD_STORE")
  if store != nil && store != ""
    return store + "/satori"
  tungsten_home = Env.get("TUNGSTEN_HOME")
  if tungsten_home != nil && tungsten_home != ""
    return tungsten_home + "/cache/satori"
  home = Env.get("HOME")
  if home == nil || home == ""
    return "/tmp/.tungsten/cache/satori"
  home + "/.tungsten/cache/satori"

-> satc_interpreter?(exe)
  ["tungsten", "tungsten-compiler", "tungsten-repl"].include?(exe.split("/")[-1])

# An interpreted run, or a binary that `bin/tungsten FILE` keeps in its run
# cache, was made from the sources on disk just before it started. Any other
# binary may be older than those sources.
-> satc_runs_from_source?(exe)
  if satc_interpreter?(exe)
    return true
  parts = exe.split("/")
  n = parts.size
  n >= 2 && parts[n - 2] == "run" && parts[n - 1].size == 19 && parts[n - 1].ends_with?(".wc")

# Names the checker that is running, or nil if that is unknown. Nothing is
# cached without it. A standalone binary is named by its own bytes, along
# with the checker sources (excluding lib/discovery/) when they are on disk.
-> satc_checker_sig(exe, lib_dir)
  if exe == nil || exe == ""
    return nil
  sb = StringBuffer()
  sb.append("satc-v4")
  from_source = satc_runs_from_source?(exe)
  if !from_source
    if !File.exist?(exe)
      return nil
    sb.append(":binary:")
    sb.append(Digest.file64(exe).to_s)
  files = satc_checker_files(lib_dir)
  if files == nil
    return from_source ? nil : Digest.sha256(sb.to_s)
  prefix = lib_dir.ends_with?("/") ? lib_dir : lib_dir + "/"
  files.each -> (rel)
    sb.append(":")
    sb.append(rel)
    sb.append("=")
    sb.append(Digest.file64(prefix + rel).to_s)
  Digest.sha256(sb.to_s)

# The folder this code came from. Interpreted, `__DIR__` is the main
# script's folder, such as spec/ or bin/.
-> satc_lib_dir(root)
  dirs = [__DIR__, __DIR__ + "/../lib", root + "/bits/tungsten-satori/lib"]
  found = dirs.find -> (dir) File.exist?(dir + "/session.w")
  found == nil ? dirs[0] : found

-> satc_toolchain_sig(root)
  if !SATC_TOOLCHAIN_CACHE.has_key?(root)
    SATC_TOOLCHAIN_CACHE[root] = satc_checker_sig(System.executable_path, satc_lib_dir(root))
  SATC_TOOLCHAIN_CACHE[root]

-> satc_esc(s)
  if s == nil
    return ""
  n = s.size
  need = false
  i = 0
  while i < n
    b = s.byte_at(i)
    if b == 92 || b == 10 || b == 9 || b == 13
      need = true
      break
    i += 1
  if !need
    return s
  sb = StringBuffer()
  i = 0
  while i < n
    b = s.byte_at(i)
    if b == 92
      sb.append("\\\\")
    elsif b == 10
      sb.append("\\n")
    elsif b == 9
      sb.append("\\t")
    elsif b == 13
      sb.append("\\r")
    else
      sb.append(s.slice(i, 1))
    i += 1
  sb.to_s

-> satc_unesc(s)
  n = s.size
  bytes = ccall("w_string_bytes_view", s) ## u8[]
  has_bs = false
  i = 0
  while i < n
    if bytes[i] == 92
      has_bs = true
      break
    i += 1
  if !has_bs
    return s
  sb = StringBuffer()
  i = 0
  while i < n
    b = bytes[i]
    if b == 92 && i + 1 < n
      nb = bytes[i + 1]
      if nb == 110
        sb.append("\n")
      elsif nb == 116
        sb.append("\t")
      elsif nb == 114
        sb.append("\r")
      else
        sb.append("\\")
      i += 2
    else
      sb.append(s.slice(i, 1))
      i += 1
  sb.to_s

-> satc_read_fields_bytes(text, bytes, s, e, out)
  out.clear
  tok_s = s
  has_bs = false
  i = s
  while i < e
    b = bytes[i]
    if b == 9
      piece = text.slice(tok_s, i - tok_s)
      out.push(has_bs ? satc_unesc(piece) : piece)
      tok_s = i + 1
      has_bs = false
    elsif b == 92
      has_bs = true
    i += 1
  piece = text.slice(tok_s, e - tok_s)
  out.push(has_bs ? satc_unesc(piece) : piece)
  out

-> satc_read_fields(text, s, e, out)
  bytes = ccall("w_string_bytes_view", text) ## u8[]
  satc_read_fields_bytes(text, bytes, s, e, out)

-> count_lines_fast(src)
  n = src.size
  if n == 0
    return 0
  bytes = ccall("w_string_bytes_view", src) ## u8[]
  cnt = 1
  i = 0
  while i < n
    if bytes[i] == 10
      cnt += 1
    i += 1
  cnt

# Records verified declarations of a single imported module into a DAG-deduped .satc payload.
+ SatcWriter
  ro :ok, :imp_sig_chain
  rw :thm_count, :def_count, :axiom_count, :line_count

  -> new
    @ok = true
    @imp_sb = StringBuffer()
    @imp_sig_chain = ""
    @ty_sb = StringBuffer()
    @tm_sb = StringBuffer()
    @op_sb = StringBuffer()
    @ty_map = {}
    @ty_next = 0
    @tm_buckets = {}
    @tm_next = 0
    @thm_count = 0
    @def_count = 0
    @axiom_count = 0
    @line_count = 0

  -> abort!
    @ok = false

  -> enc_ty(t)
    existing = @ty_map[t.id]
    if existing != nil
      return existing
    if t.tag == :v
      idx = @ty_next
      @ty_next += 1
      @ty_map[t.id] = idx
      @ty_sb.append("TV\t")
      @ty_sb.append(satc_esc(t.name))
      @ty_sb.append("\n")
      return idx
    na = t.args.size
    a_ids = u32[na]
    i = 0
    while i < na
      a_ids[i] = enc_ty(t.args[i])
      i += 1
    idx = @ty_next
    @ty_next += 1
    @ty_map[t.id] = idx
    @ty_sb.append("TC\t")
    @ty_sb.append(satc_esc(t.name))
    @ty_sb.append("\t")
    @ty_sb.append(na.to_s)
    i = 0
    while i < na
      @ty_sb.append("\t")
      @ty_sb.append(a_ids[i].to_s)
      i += 1
    @ty_sb.append("\n")
    idx

  -> enc_tm(t)
    bucket = @tm_buckets[t.h]
    if bucket != nil
      nb = bucket.size
      bi = 0
      while bi < nb
        pr = bucket[bi]
        if tm_eq(pr[0], t)
          return pr[1]
        bi += 1
    else
      bucket = []
      @tm_buckets[t.h] = bucket
    idx = 0
    case t.tag
    when :var
      ti = enc_ty(t.ty)
      idx = @tm_next
      @tm_next += 1
      @tm_sb.append("MV\t")
      @tm_sb.append(satc_esc(t.name))
      @tm_sb.append("\t")
      @tm_sb.append(ti.to_s)
      @tm_sb.append("\n")
    when :const
      ti = enc_ty(t.ty)
      idx = @tm_next
      @tm_next += 1
      @tm_sb.append("MC\t")
      @tm_sb.append(satc_esc(t.name))
      @tm_sb.append("\t")
      @tm_sb.append(ti.to_s)
      @tm_sb.append("\n")
    when :bnd
      ti = enc_ty(t.ty)
      idx = @tm_next
      @tm_next += 1
      @tm_sb.append("MB\t")
      @tm_sb.append(t.idx.to_s)
      @tm_sb.append("\t")
      @tm_sb.append(ti.to_s)
      @tm_sb.append("\n")
    when :lit
      ti = enc_ty(t.ty)
      idx = @tm_next
      @tm_next += 1
      if type(t.val) == "Array"
        @tm_sb.append("MQ\t")
        @tm_sb.append(t.val[0].to_s)
        @tm_sb.append("\t")
        @tm_sb.append(t.val[1].to_s)
        @tm_sb.append("\t")
        @tm_sb.append(ti.to_s)
        @tm_sb.append("\n")
      else
        @tm_sb.append("MI\t")
        @tm_sb.append(t.val.to_s)
        @tm_sb.append("\t")
        @tm_sb.append(ti.to_s)
        @tm_sb.append("\n")
    when :app
      ai = enc_tm(t.a)
      bi = enc_tm(t.b)
      idx = @tm_next
      @tm_next += 1
      @tm_sb.append("MA\t")
      @tm_sb.append(ai.to_s)
      @tm_sb.append("\t")
      @tm_sb.append(bi.to_s)
      @tm_sb.append("\n")
    else
      ti = enc_ty(t.ty)
      bi = enc_tm(t.b)
      idx = @tm_next
      @tm_next += 1
      @tm_sb.append("ML\t")
      @tm_sb.append(satc_esc(t.name))
      @tm_sb.append("\t")
      @tm_sb.append(ti.to_s)
      @tm_sb.append("\t")
      @tm_sb.append(bi.to_s)
      @tm_sb.append("\n")
    bucket.push([t, idx])
    idx

  -> add_import(name, sig)
    if sig == nil || sig == ""
      @ok = false
      return
    @imp_sig_chain = @imp_sig_chain + ";" + name + "=" + sig
    @imp_sb.append("IMP\t")
    @imp_sb.append(satc_esc(name))
    @imp_sb.append("\t")
    @imp_sb.append(sig)
    @imp_sb.append("\n")

  -> add_opaque(name, ty)
    ti = enc_ty(ty)
    @op_sb.append("O_OPAQUE\t")
    @op_sb.append(satc_esc(name))
    @op_sb.append("\t")
    @op_sb.append(ti.to_s)
    @op_sb.append("\n")

  -> add_inductive(name, params, ctors)
    # Encode all ctor arg types before emitting the op line
    ct_ids = Array.new(ctors.size)
    ci = 0
    while ci < ctors.size
      atys = ctors[ci][1]
      aids = u32[atys.size]
      j = 0
      while j < atys.size
        aids[j] = enc_ty(atys[j])
        j += 1
      ct_ids[ci] = aids
      ci += 1
    @op_sb.append("O_IND\t")
    @op_sb.append(satc_esc(name))
    @op_sb.append("\t")
    @op_sb.append(params.size.to_s)
    params.each -> (p)
      @op_sb.append("\t")
      @op_sb.append(satc_esc(p))
    @op_sb.append("\t")
    @op_sb.append(ctors.size.to_s)
    ci = 0
    while ci < ctors.size
      @op_sb.append("\t")
      @op_sb.append(satc_esc(ctors[ci][0]))
      aids = ct_ids[ci]
      @op_sb.append("\t")
      @op_sb.append(aids.size.to_s)
      j = 0
      while j < aids.size
        @op_sb.append("\t")
        @op_sb.append(aids[j].to_s)
        j += 1
      ci += 1
    @op_sb.append("\n")

  -> add_fields(sname, ctor_name, fields)
    @op_sb.append("O_FIELDS\t")
    @op_sb.append(satc_esc(sname))
    @op_sb.append("\t")
    @op_sb.append(satc_esc(ctor_name))
    @op_sb.append("\t")
    @op_sb.append(fields.size.to_s)
    fields.each -> (f)
      @op_sb.append("\t")
      @op_sb.append(satc_esc(f))
    @op_sb.append("\n")

  -> add_laws(sname, laws)
    @op_sb.append("O_LAWS\t")
    @op_sb.append(satc_esc(sname))
    @op_sb.append("\t")
    @op_sb.append(laws.size.to_s)
    laws.each -> (l)
      @op_sb.append("\t")
      @op_sb.append(satc_esc(l))
    @op_sb.append("\n")

  -> add_prop_fields(pname, fields)
    @op_sb.append("O_PFIELDS\t")
    @op_sb.append(satc_esc(pname))
    @op_sb.append("\t")
    @op_sb.append(fields.size.to_s)
    fields.each -> (f)
      @op_sb.append("\t")
      @op_sb.append(satc_esc(f))
    @op_sb.append("\n")

  -> add_export(decl_nm)
    @op_sb.append("O_EXPORT\t")
    @op_sb.append(satc_esc(decl_nm))
    @op_sb.append("\n")

  -> add_class(cname, params, fields)
    @op_sb.append("O_CLASS\t")
    @op_sb.append(satc_esc(cname))
    @op_sb.append("\t")
    @op_sb.append(params.size.to_s)
    params.each -> (p)
      @op_sb.append("\t")
      @op_sb.append(satc_esc(p))
    @op_sb.append("\t")
    @op_sb.append(fields.size.to_s)
    fields.each -> (f)
      @op_sb.append("\t")
      @op_sb.append(satc_esc(f))
    @op_sb.append("\n")

  -> add_instance(inst_name, class_name, target_ty, dep_tys)
    tid = enc_ty(target_ty)
    dids = u32[dep_tys.size]
    i = 0
    while i < dep_tys.size
      dids[i] = enc_ty(dep_tys[i])
      i += 1
    @op_sb.append("O_INST\t")
    @op_sb.append(satc_esc(inst_name))
    @op_sb.append("\t")
    @op_sb.append(satc_esc(class_name))
    @op_sb.append("\t")
    @op_sb.append(tid.to_s)
    @op_sb.append("\t")
    @op_sb.append(dids.size.to_s)
    dids.each -> (did)
      @op_sb.append("\t")
      @op_sb.append(did.to_s)
    @op_sb.append("\n")

  -> add_def(name, rhs)
    ri = enc_tm(rhs)
    @op_sb.append("O_DEF\t")
    @op_sb.append(satc_esc(name))
    @op_sb.append("\t")
    @op_sb.append(ri.to_s)
    @op_sb.append("\n")

  -> add_axiom(name, concl, foundational)
    ci = enc_tm(concl)
    @op_sb.append("O_AXIOM\t")
    @op_sb.append(satc_esc(name))
    @op_sb.append("\t")
    @op_sb.append(ci.to_s)
    @op_sb.append("\t")
    @op_sb.append(foundational ? "1" : "0")
    @op_sb.append("\n")

  -> append_thm_ref(th)
    ci = enc_tm(th.concl)
    @op_sb.append("\t")
    @op_sb.append(ci.to_s)
    @op_sb.append("\t")
    @op_sb.append(th.tags.size.to_s)
    th.tags.each -> (tg)
      @op_sb.append("\t")
      @op_sb.append(satc_esc(tg))

  -> add_thm(name, th)
    ci = enc_tm(th.concl)
    @op_sb.append("O_THM\t")
    @op_sb.append(satc_esc(name))
    @op_sb.append("\t")
    @op_sb.append(ci.to_s)
    @op_sb.append("\t")
    @op_sb.append(th.tags.size.to_s)
    th.tags.each -> (tg)
      @op_sb.append("\t")
      @op_sb.append(satc_esc(tg))
    @op_sb.append("\n")

  -> add_eqns(name, eqs)
    ids = u32[eqs.size]
    i = 0
    while i < eqs.size
      ids[i] = enc_tm(eqs[i].concl)
      i += 1
    @op_sb.append("O_EQNS\t")
    @op_sb.append(satc_esc(name))
    @op_sb.append("\t")
    @op_sb.append(eqs.size.to_s)
    i = 0
    while i < eqs.size
      @op_sb.append("\t")
      @op_sb.append(ids[i].to_s)
      tgs = eqs[i].tags
      @op_sb.append("\t")
      @op_sb.append(tgs.size.to_s)
      tgs.each -> (tg)
        @op_sb.append("\t")
        @op_sb.append(satc_esc(tg))
      i += 1
    @op_sb.append("\n")

  -> add_simp(name, th)
    ci = enc_tm(th.concl)
    @op_sb.append("O_SIMP\t")
    @op_sb.append(satc_esc(name))
    @op_sb.append("\t")
    @op_sb.append(ci.to_s)
    @op_sb.append("\t")
    @op_sb.append(th.tags.size.to_s)
    th.tags.each -> (tg)
      @op_sb.append("\t")
      @op_sb.append(satc_esc(tg))
    @op_sb.append("\n")

  -> add_auto(name)
    @op_sb.append("O_AUTO\t")
    @op_sb.append(satc_esc(name))
    @op_sb.append("\n")

  -> add_tactic(name, params, body)
    @op_sb.append("O_TACTIC\t" + satc_esc(name) + "\t" + params.size.to_s)
    params.each -> (p) @op_sb.append("\t" + satc_esc(p))
    body.each -> (t)
      @op_sb.append("\t" + t.kind.to_s + "\t" + satc_esc(t.text) + "\t" + t.col.to_s)
      @op_sb.append(t.sp_before ? "\t1" : "\t0")
      @op_sb.append(t.sp_after ? "\t1" : "\t0")
    @op_sb.append("\n")

  -> add_hyp_names(name, names)
    @op_sb.append("O_HNAMES\t")
    @op_sb.append(satc_esc(name))
    names.each -> (n)
      @op_sb.append("\t")
      @op_sb.append(satc_esc(n))
    @op_sb.append("\n")

  -> add_shape_type(name, params, ty)
    ti = enc_ty(ty)
    @op_sb.append("O_SHAPETY\t")
    @op_sb.append(satc_esc(name))
    @op_sb.append("\t")
    @op_sb.append(ti.to_s)
    params.each -> (p)
      @op_sb.append("\t")
      @op_sb.append(satc_esc(p))
    @op_sb.append("\n")

  # Per parameter its name and its shape as `Type dim dim …` (empty when it
  # has none), then one accepts flag per parameter, the result shape, and the
  # names that stand for dimensions. Dimensions are stored as source text and
  # parsed back on load.
  -> add_shape_sig(cname, sig, tag = "O_SHAPESIG")
    @op_sb.append(tag + "\t")
    @op_sb.append(satc_esc(cname))
    @op_sb.append("\t")
    @op_sb.append(sig.params.size.to_s)
    sig.params.each -> (p)
      @op_sb.append("\t")
      @op_sb.append(satc_esc(p[0]))
      @op_sb.append("\t")
      @op_sb.append(satc_esc(p[1] == nil ? "" : shape_show(p[1])))
    pi = 0
    while pi < sig.params.size
      @op_sb.append("\t")
      @op_sb.append(sig.accepts[pi] ? "1" : "0")
      pi += 1
    @op_sb.append("\t")
    @op_sb.append(satc_esc(sig.result == nil ? "" : shape_show(sig.result)))
    sig.vars.keys.each -> (v)
      @op_sb.append("\t")
      @op_sb.append(satc_esc(v))
    @op_sb.append("\n")

  -> add_shape_op(key, cname, idxs)
    @op_sb.append("O_SHAPEOP\t")
    @op_sb.append(satc_esc(key))
    @op_sb.append("\t")
    @op_sb.append(satc_esc(cname))
    idxs.each -> (i)
      @op_sb.append("\t")
      @op_sb.append(i.to_s)
    @op_sb.append("\n")

  -> add_say(msg)
    @op_sb.append("O_SAY\t")
    @op_sb.append(satc_esc(msg))
    @op_sb.append("\n")

  -> serialize(mod_sig)
    out = StringBuffer()
    out.append("SATC2\t")
    out.append(mod_sig)
    out.append("\t")
    out.append(@ty_next.to_s)
    out.append("\t")
    out.append(@tm_next.to_s)
    out.append("\n")
    out.append(@imp_sb.to_s)
    out.append(@ty_sb.to_s)
    out.append(@tm_sb.to_s)
    out.append(@op_sb.to_s)
    out.append("O_STATS\t")
    out.append(@thm_count.to_s)
    out.append("\t")
    out.append(@def_count.to_s)
    out.append("\t")
    out.append(@axiom_count.to_s)
    out.append("\t")
    out.append(@line_count.to_s)
    out.append("\nEND\n")
    out.to_s


-> auto_registration_error(tags, allow_split = false)
  tags.each -> (tag)
    if !["oracle:arith", "oracle:ring", "oracle:sat"].include?(tag) && !(allow_split && tag.starts_with?("split:"))
      return "auto registration excludes " + tag + "; use an explicit auto hint instead"
  nil

# Logical connectives and generic arithmetic occur in almost every statement.
# Use distinctive constants from the conclusion to retrieve a small shortlist.
-> premise_symbols(term, symbols, fuel)
  if fuel[0] <= 0 || symbols.size >= 12
    return
  fuel[0] -= 1
  if term.tag == :const
    if (term.op == OP_NONE || term.op == OP_MOD) && !symbols.include?(term.name)
      symbols.push(term.name)
  elsif term.tag == :app
    premise_symbols(term.a, symbols, fuel)
    premise_symbols(term.b, symbols, fuel)
  elsif term.tag == :lam
    premise_symbols(term.b, symbols, fuel)

-> premise_conclusion(term, guards = nil)
  while true
    binder = dest_unop(term, "∀")
    if binder != nil && binder.tag == :lam
      term = binder.b
    elsif term.tag == :app && term.a.tag == :app && is_const?(term.a.a, "⇒")
      if guards != nil && guards.size < 8
        guards.push(term.a.b)
      term = term.b
    else
      return term

# Frequent symbols need a second index. A declaration has one key, while a
# lookup also visits the wildcard slots for bound arguments and type variables.
# These are retrieval hints only. Application must still match the entire term.
-> premise_patterns(term, lookup)
  head = term
  while head.tag == :app
    head = head.a
  if head.tag != :const
    return ["*"]
  # Index both trailing operands, e.g. the count and function in a
  # finite sum. Polymorphic domains and pattern variables use wildcards.
  ty = head.ty.has_var ? "*" : head.ty.id.to_s
  keys = [head.name + "/" + ty]
  if lookup && ty != "*"
    keys.push(head.name + "/*")
  i = 0
  while i < 2
    arg = "*"
    if term.tag == :app
      t = spine_head(term.b)
      if t.tag == :const
        arg = "c" + t.name
      elsif t.tag == :lit
        arg = "l" + t.h.to_s
      term = term.a
    concrete = keys.map -> (key) key + "/" + arg
    if lookup && arg != "*"
      concrete = concrete + keys.map(-> (key) key + "/*")
    keys = concrete
    i += 1
  if lookup
    keys.push("*")
  keys

+ Session
  ro :k, :d, :elab, :theorems, :simp_rules, :simp_by_head, :simp_general, :messages, :stats, :root, :failures, :auto_rules, :auto_rule_version
  ro :premise_retry, :split_premises
  ro :certificates, :thm_index
  ro :tactic_aliases, :tactic_stack
  rw :tactic_fuel
  ro :auto_default_names, :hyp_names
  rw :prelude_mode, :quiet, :only, :no_cache, :keep_messages, :auto_rule_index, :auto_default_index, :suppress_stdout, :current_dir, :in_subbuild, :satc_jobs

  -> new(@root)
    @tactic_aliases = {}
    @tactic_stack = []
    @tactic_fuel = 0
    @certificates = nil
    @k = KKernel.new
    kernel_bootstrap(@k)
    @d = Derived.new(@k)
    @elab = Elab.new(@k)
    SATORI_GOAL_ELAB["elab"] = @elab
    @theorems = {}
    # theorem name -> names of its hypothesis binders in order, for `(h := proof)`
    @hyp_names = {}
    @auto_default_names = {}
    @auto_default_index = nil
    @auto_rules = {}
    @auto_rule_index = nil
    @auto_rule_version = 0
    @premise_index = {}
    @arithmetic_shapes = nil
    @premise_patterns = {}
    @pending_premises = []
    @fresh_symbols = nil
    @unknown_symbols = {}
    @split_premises = {}
    @premise_retry = {}
    @order = []
    @simp_rules = []
    @simp_by_head = {}
    @simp_general = []
    @eqns = {}
    @induction = {}
    @loaded = {}
    @mod_sigs = {}
    @module_info = {}
    # True until a declaration or a module other than the prelude is loaded.
    @alone = true
    # Digest of the sources a split worker has read so far.
    @sources = ""
    @rec = nil
    @messages = []
    @keep_messages = false
    @prelude_mode = false
    @loading_prelude = false
    @suppress_stdout = false
    @in_subbuild = Env.get("SATORI_IN_SUBBUILD") == "1"
    @satc_jobs = 0
    @quiet = false
    @no_cache = Env.get("SATORI_NO_CACHE") == "1"
    @stats = {"theorems" => 0, "defs" => 0, "axioms" => 0, "lines" => 0}
    @failures = 0
    @current_dir = "."
    @current_mod = "_main"
    @only = nil
    @thm_index = 0
    bind_theorem("epsilon_spec", @d.epsilon_spec)

  -> solver_path
    @root + "/bits/tungsten-wassat/bin/wassat"

  -> cache_dir
    satori_cache_dir()

  -> satc_mod_dir
    cache_dir + "/mod"

  -> prelude_dir
    @root + "/bits/tungsten-satori/prelude"

  -> say(s)
    if @keep_messages
      @messages.push(s)
    if !@quiet
      if !@suppress_stdout
        << s
      if @rec != nil
        @rec.add_say(s)

  -> add_simp_rule(r)
    @simp_rules.push(r)
    hn = r.head_name
    if hn != nil
      arr = @simp_by_head[hn]
      if arr == nil
        arr = []
        @simp_by_head[hn] = arr
      arr.push(r)
    else
      @simp_general.push(r)

  -> add_simp_thm(name, th)
    add_simp_rule(make_rule(@d, th, name))
    if @rec != nil
      @rec.add_simp(name, th)

  -> define_const(name, rhs)
    th = @k.define(name, rhs)
    if @rec != nil
      @rec.add_def(name, rhs)
    th

  -> set_eqns(name, eqs)
    @eqns[name] = eqs
    if @rec != nil
      @rec.add_eqns(name, eqs)

  -> theorem(name)
    cands = @elab.resolve_candidates(name)
    ci = 0
    while ci < cands.size
      cn = cands[ci]
      t = @theorems[cn]
      if t != nil
        return t
      t = @k.axioms[cn]
      if t != nil
        return t
      t = @k.defs[cn]
      if t != nil
        return t
      ci += 1
    nil

  -> resolve_decl_name(raw_name, is_private)
    pref = @elab.current_ns_prefix + raw_name
    if is_private
      full = "__priv." + @current_mod + "." + pref
      @elab.add_file_alias(raw_name, full)
      if pref != raw_name
        @elab.add_file_alias(pref, full)
      @elab.add_file_local_decl(raw_name)
      @elab.add_file_local_decl(full)
      return full
    @elab.add_file_local_decl(pref)
    @elab.register_mod_export(@current_mod, pref)
    if @rec != nil
      @rec.add_export(pref)
    pref

  # No earlier theorem can mention a newly declared opaque constant.
  # Avoid indexing an entire import tree for the first goal about it.
  -> declare_opaque(name, ty)
    @k.declare_const(name, ty)
    if @fresh_symbols == nil
      @fresh_symbols = {}
    @fresh_symbols[name] = true

  -> bind_theorem(name, th, proved = false)
    @theorems[name] = th
    @order.push(name)
    if proved && th.hyps.size == 0 && th.concl.cl && tm_closed_bound?(th.concl) && !name.ends_with?(".def")
      if auto_registration_error(th.tags, @only != nil) == nil
        @fresh_symbols = nil
        @pending_premises.push([name, th, nil, nil])
    if @auto_default_index != nil && @auto_default_names.has_key?(name)
      @auto_default_index = nil
    th

  -> add_theorem(name, th)
    bind_theorem(name, th, true)
    if @rec != nil
      @rec.add_thm(name, th)

  -> index_pending_premises
    @pending_premises.each -> (entry)
      name = entry[0]
      th = entry[1]
      if @theorems[name] != th
        next
      symbols = []
      premise_symbols(premise_conclusion(th.concl), symbols, [96])
      symbols.push(th.concl.h)
      unknown = th.tags.find(-> (tag) tag.starts_with?("split:") && !@split_premises.has_key?(tag))
      symbols.each -> (key)
        if unknown != nil
          if @unknown_symbols[key] == nil
            @unknown_symbols[key] = {}
          @unknown_symbols[key][unknown] = true
        else
          if @premise_index[key] == nil
            @premise_index[key] = []
          bucket = @premise_index[key]
          bucket.push(entry)
          if @arithmetic_shapes != nil && key.is_a?(Integer)
            index_arithmetic_shape(entry)
          if @premise_patterns[key] != nil
            index_premise_pattern(@premise_patterns[key], entry)
    @pending_premises = []

  -> index_premise_pattern(index, entry)
    guards = []
    conclusion = premise_conclusion(entry[1].concl, guards)
    pattern = premise_patterns(conclusion, false)[0]
    if index[pattern] == nil
      index[pattern] = []
    index[pattern].push(entry)
    if entry[3] == nil
      entry[3] = guards.map -> (guard) premise_patterns(guard, false)[0]

  # Generic arithmetic has no distinctive symbol for premise_symbols.
  # For discovery only, index concrete pairs of operand heads such as
  # (0, ^) in 0 ≤ x^n. Reuse the vetted entries in the exact buckets.
  -> index_arithmetic_shape(entry)
    result = premise_conclusion(entry[1].concl)
    if !cmp_rel?(result)
      return
    key = premise_patterns(result, false)[0]
    if key.include?("/*")
      return
    if @arithmetic_shapes[key] == nil
      @arithmetic_shapes[key] = []
    @arithmetic_shapes[key].push(entry)

  -> arithmetic_premises(term)
    index_pending_premises
    if @arithmetic_shapes == nil
      @arithmetic_shapes = {}
      @premise_index.each -> (key, bucket)
        if key.is_a?(Integer)
          bucket.each -> (entry) index_arithmetic_shape(entry)
    @arithmetic_shapes[premise_patterns(term, false)[0]] || []

  # Exact conclusions share the selection index and its trust and replay policy.
  # Integer term hashes occupy a separate key space from symbol names.
  -> exact_premise(term)
    if !term.cl
      return nil
    if @fresh_symbols != nil && @fresh_symbols.has_key?(rule_head_const_name(term))
      return nil
    if @pending_premises.size > 0
      index_pending_premises
    bucket = @premise_index[term.h]
    if bucket != nil
      bucket.each -> (entry)
        if @theorems[entry[0]] == entry[1] && tm_eq(entry[1].concl, term)
          return entry[1]
    if @unknown_symbols.has_key?(term.h)
      @unknown_symbols[term.h].each -> (id, _) @premise_retry[id] = true
    nil

  -> selected_premises(goal, directed = false, limit = 8, names_only = false)
    keys = []
    premise_symbols(goal.concl, keys, [96])
    if keys.size == 0 || (@fresh_symbols != nil && keys.all?(-> (key) @fresh_symbols.has_key?(key)))
      return []
    index_pending_premises
    context = []
    fuel = [128]
    goal.hyps.each -> (hyp) premise_symbols(hyp[1], context, fuel)
    scores = {}
    patterns = nil
    local_guards = nil
    keys.each -> (key)
      if @unknown_symbols.has_key?(key)
        @unknown_symbols[key].each -> (id, _) @premise_retry[id] = true
      bucket = @premise_index[key]
      if bucket != nil
        weight = 1024 / bucket.size
        if weight < 1
          weight = 1
        # Building argument and guard keys for every popular symbol on
        # the first miss costs more than querying the few relevant ones.
        index = @premise_patterns[key]
        if index == nil && bucket.size > 64
          index = {}
          bucket.each -> (entry) index_premise_pattern(index, entry)
          @premise_patterns[key] = index
        if index != nil
          if patterns == nil
            patterns = premise_patterns(goal.concl, true)
          bucket = []
          patterns.each -> (pattern)
            if index[pattern] != nil
              bucket = bucket + index[pattern]
        bucket.each -> (entry)
          name = entry[0]
          if @theorems[name] == entry[1]
            if !scores.has_key?(name)
              # Small buckets also benefit from guard ranking. Build the
              # signatures lazily, only for declarations we actually visit.
              if entry[3] == nil && bucket.size > 8
                guards = []
                premise_conclusion(entry[1].concl, guards)
                entry[3] = guards.map -> (guard) premise_patterns(guard, false)[0]
              if directed && index == nil
                if patterns == nil
                  patterns = premise_patterns(goal.concl, true)
                pattern = premise_patterns(premise_conclusion(entry[1].concl), false)[0]
                if !patterns.include?(pattern)
                  next
              scores[name] = 0
              if entry[3] != nil && entry[3].size > 0 && goal.hyps.size > 0
                if local_guards == nil
                  local_guards = {}
                  goal.hyps.each -> (hyp)
                    premise_patterns(hyp[1], true).each -> (pattern) local_guards[pattern] = true
                entry[3].each -> (guard)
                  if guard != "*" && local_guards.has_key?(guard)
                    scores[name] += 2
              if context.size > 0
                if entry[2] == nil
                  features = []
                  premise_symbols(entry[1].concl, features, [128])
                  entry[2] = features
                entry[2].each -> (symbol)
                  if context.include?(symbol) && !keys.include?(symbol)
                    scores[name] += 1
            scores[name] = scores[name] + weight
    # Prefer shared rare symbols. Use the name only to break equal scores deterministically.
    candidates = []
    while candidates.size < limit && scores.size > 0
      best = nil
      high = 0
      scores.each -> (name, score)
        if score > high || (score == high && name < best)
          best = name
          high = score
      candidates.push(names_only ? best : @theorems[best])
      scores.delete(best)
    candidates

  -> check_auto_rule(th)
    if th == nil || th.hyps.size != 0 || tm_frees(th.concl).size != 0
      raise "auto registration requires a closed proved theorem"
    error = auto_registration_error(th.tags, @only != nil)
    if error != nil
      raise error

  -> register_auto_rule(name, th)
    check_auto_rule(th)
    @auto_rules[name] = th
    @auto_rule_index = nil
    @auto_rule_version += 1
    if @rec != nil
      @rec.add_auto(name)

  # Monomorphic lemma lookup: "name.int", "name.nat", ... or polymorphic "name".
  -> lemma_at(base, ty)
    nm = base + "." + ty.name
    t = @theorems[nm]
    if t != nil
      return t
    @theorems[base]

  -> induction_thm(ty)
    if ty.tag != :c
      return nil
    t = @induction[ty.name]
    if t != nil
      return t
    if ty == TY_NAT_SINGLETON
      return @k.axiom("nat_induct")
    @k.axioms[ty.name + "_induct"]

  -> eqns_of(name)
    eqs = @eqns[name]
    if eqs != nil
      return eqs
    []

  # ---- files & .satc module caching ---------------------------------------------------

  -> load_prelude
    old = @prelude_mode
    old_lp = @loading_prelude
    @prelude_mode = true
    @loading_prelude = true
    begin
      run_import("prelude")
    ensure
      @loading_prelude = old_lp
      @prelude_mode = old
    if !@no_cache
      prelude_sig
      @loaded.keys.each -> (name)
        found = module_file(name, prelude_dir)
        if found != nil && !@module_info.has_key?("P" + found)
          @no_cache = true

  # The modules named by the import lines of a source.
  -> scan_import_names(src)
    out = []
    parts = src.split("import ")
    i = 1
    while i < parts.size
      before = parts[i - 1]
      starts = before.ends_with?("\n") || (i == 1 && before == "")
      if !starts && (before.ends_with?(" ") || before.ends_with?("\t"))
        lines = before.split("\n")
        starts = lines[lines.size - 1].strip == "" && (i == 1 || lines.size > 1)
      if starts
        tok = parts[i].split("\n")[0].strip.split(" ")[0]
        if tok != nil
          tok = tok.split("\t")[0]
        if tok != nil && tok != "" && !tok.starts_with?("--")
          out.push(tok)
      i += 1
    out

  -> in_prelude?(path)
    path.starts_with?(prelude_dir + "/")

  -> canonical_module_name(name)
    if File.exist?(prelude_dir + "/" + name.gsub(".", "/") + ".sat")
      return name
    if !name.include?(".")
      i = 0
      while i < PRELUDE_NAMESPACE_PREFIXES.size
        prefix = PRELUDE_NAMESPACE_PREFIXES[i]
        lead = prefix + "_"
        if name.starts_with?(lead) && name.size > lead.size
          rest = name.slice(lead.size, name.size - lead.size)
          if File.exist?(prelude_dir + "/" + prefix + "/" + rest + ".sat")
            return prefix + "." + rest
        i += 1
    name

  -> module_file(name, cur_dir)
    canon = canonical_module_name(name)
    path = prelude_dir + "/" + canon.gsub(".", "/") + ".sat"
    if File.exist?(path)
      return path
    path = cur_dir + "/" + name + ".sat"
    File.exist?(path) ? path : nil

  # [digest of the text, digest of the text and of every module below it,
  # imports]. Loading still checks each import that was actually executed.
  -> module_info(found, prel)
    inprel = prel || in_prelude?(found)
    key = (inprel ? "P" : "U") + found
    known = @module_info[key]
    if known != nil
      return known
    src = File.read(found)
    imports = scan_import_names(src)
    info = [Digest.sha256(src), "cycle", imports]
    @module_info[key] = info
    dir = path_dirname(found)
    parts = [inprel ? "P" : "U", info[0]]
    imports.each -> (imp)
      canon = canonical_module_name(imp)
      below = module_file(canon, dir)
      parts.push(canon + "=" + (below == nil ? "missing" : module_info(below, inprel)[1]))
    info[1] = Digest.sha256(parts.join("\n"))
    info

  # The prelude is in scope everywhere without an import line, so every
  # entry depends on it.
  -> prelude_sig
    found = module_file("prelude", prelude_dir)
    found == nil ? "none" : module_info(found, true)[1]

  -> satc_path(found, mode_tag, tree_sig)
    satc_mod_dir + "/mod-" + Digest.sha256([satc_toolchain_sig(@root), prelude_sig, mode_tag, found, tree_sig].join(":")) + ".satc"

  -> resolve_satc_jobs
    if @satc_jobs > 0
      return @satc_jobs
    env = Env.get("SATORI_SATC_JOBS")
    if env != nil && env != ""
      n = env.to_i
      if n > 0
        return n
    exe = System.executable_path
    if exe == nil || exe == "" || satc_runs_from_source?(exe)
      return 1
    cpus = System.cpu_count
    if cpus <= 1
      return 1
    cpus > 8 ? 8 : cpus

  -> collect_uncached_dag_node(name, cur_dir, prel, quiet, nodes, deps, roots_below, in_stack)
    name = canonical_module_name(name)
    found = module_file(name, cur_dir)
    if found == nil
      return []
    inprel = prel || in_prelude?(found)
    q = quiet || inprel
    mode_tag = (inprel ? "P" : "U") + (q ? "Q" : "V")
    node_key = mode_tag + ":" + found
    if roots_below.has_key?(node_key)
      return roots_below[node_key]
    if in_stack.has_key?(node_key)
      return []
    in_stack[node_key] = true
    info = module_info(found, inprel)
    fdir = path_dirname(found)
    child_roots = []
    seen_child = {}
    info[2].each -> (imp)
      cimp = canonical_module_name(imp)
      if !@loaded.has_key?(cimp)
        sub = collect_uncached_dag_node(cimp, fdir, inprel, q, nodes, deps, roots_below, in_stack)
        sub.each -> (ck)
          if !seen_child.has_key?(ck)
            seen_child[ck] = true
            child_roots.push(ck)
    in_stack.delete(node_key)
    path = satc_path(found, mode_tag, info[1])
    if !File.exist?(path)
      nodes[node_key] = [fdir, name, mode_tag, path]
      deps[node_key] = child_roots
      roots_below[node_key] = [node_key]
      return [node_key]
    roots_below[node_key] = child_roots
    child_roots

  # Command line to build one .satc entry in an isolated child process.
  -> satc_builder_argv(cur_dir, mod_name, mode_tag)
    bin = Env.get("SATORI_BIN")
    if bin == nil || bin == ""
      exe = System.executable_path
      if exe != nil && exe != "" && !satc_runs_from_source?(exe)
        bin = exe
    if bin != nil && bin != "" && File.exist?(bin)
      return ["/bin/sh", "-c", "SATORI_IN_SUBBUILD=1 SATORI_ROOT=\"$1\" \"$0\" --build-satc \"$2\" \"$3\" \"$4\" > /dev/null", bin, @root, cur_dir, mod_name, mode_tag]
    roots = [@root, Dir.pwd, satc_lib_dir(@root) + "/../../.."]
    i = 0
    while i < roots.size
      r = roots[i]
      tbin = r + "/bin/tungsten"
      sw = r + "/bits/tungsten-satori/bin/satori.w"
      if File.exist?(tbin) && File.exist?(sw)
        return ["/bin/sh", "-c", "SATORI_IN_SUBBUILD=1 SATORI_ROOT=\"$1\" \"$0\" \"$2\" -- --build-satc \"$3\" \"$4\" \"$5\" > /dev/null", tbin, @root, sw, cur_dir, mod_name, mode_tag]
      i += 1
    nil

  # A module that fails here is checked again by its importer, which reports
  # the errors.
  -> spawn_satc_builder(cur_dir, mod_name, mode_tag)
    argv = satc_builder_argv(cur_dir, mod_name, mode_tag)
    if argv != nil
      Process.spawn(argv).wait

  # Build uncached modules in topological dependency order, running up to
  # `resolve_satc_jobs` independent modules concurrently via a ready queue.
  # Returns [built_count, failed_count, worker_count].
  -> prewarm_dag(nodes, deps)
    if nodes.size == 0
      return [0, 0, 1]
    remaining = {}
    parents = {}
    ready = []
    nodes.keys.sort.each -> (key)
      ds = deps[key] || []
      remaining[key] = ds.size
      if ds.size == 0
        ready.push(key)
      ds.each -> (d)
        if parents[d] == nil
          parents[d] = []
        parents[d].push(key)
    jobs = resolve_satc_jobs
    if jobs > nodes.size
      jobs = nodes.size
    if jobs < 1
      jobs = 1
    built = 0
    failed = 0
    qhead = 0
    if jobs == 1
      while qhead < ready.size
        key = ready[qhead]
        qhead += 1
        item = nodes[key]
        if !File.exist?(item[3])
          spawn_satc_builder(item[0], item[1], item[2])
        if File.exist?(item[3])
          built += 1
          ps = parents[key]
          if ps != nil
            ps.each -> (p)
              remaining[p] = remaining[p] - 1
              if remaining[p] == 0
                ready.push(p)
        else
          failed += 1
      return [built, failed, 1]
    running = []
    begin
      while qhead < ready.size || !running.empty?()
        while running.size < jobs && qhead < ready.size
          key = ready[qhead]
          qhead += 1
          item = nodes[key]
          if File.exist?(item[3])
            ps = parents[key]
            if ps != nil
              ps.each -> (p)
                remaining[p] = remaining[p] - 1
                if remaining[p] == 0
                  ready.push(p)
            next
          argv = satc_builder_argv(item[0], item[1], item[2])
          if argv == nil
            failed += 1
            next
          proc = Process.spawn(argv)
          running.push([proc, key, item])
        progressed = false
        still = []
        running.each -> (entry)
          st = entry[0].poll
          if st == nil
            still.push(entry)
          else
            progressed = true
            if File.exist?(entry[2][3])
              built += 1
              ps = parents[entry[1]]
              if ps != nil
                ps.each -> (p)
                  remaining[p] = remaining[p] - 1
                  if remaining[p] == 0
                    ready.push(p)
            else
              failed += 1
        running = still
        if !progressed && !running.empty?()
          sleep(~0.005)
    ensure
      running.each -> (entry)
        entry[0].kill
        entry[0].wait
    [built, failed, jobs]

  -> prewarm_imports_list(entries)
    nodes = {}
    deps = {}
    roots_below = {}
    in_stack = {}
    entries.each -> (e)
      if !@loaded.has_key?(e[0])
        collect_uncached_dag_node(e[0], e[1], e[2], e[3], nodes, deps, roots_below, in_stack)
    prewarm_dag(nodes, deps)

  -> prewarm_uncached_imports(name, cur_dir, prel, quiet)
    res = prewarm_imports_list([[name, cur_dir, prel, quiet]])
    res[1] == 0

  -> run_file(path, incremental = false)
    src = File.read(path)
    note_source("main", Digest.sha256(src))
    old_dir = @current_dir
    @current_dir = path_dirname(path)
    if !@no_cache && !@k.audit && !@in_subbuild && @only == nil && satc_toolchain_sig(@root) != nil
      entries = scan_import_names(src).map -> (imp) [imp, @current_dir, @prelude_mode, @quiet]
      if entries.size > 0
        prewarm_imports_list(entries)
    cache = nil
    if incremental && !@no_cache && !@k.audit && @only == nil && @failures == 0 && @mod_sigs["prelude"] != nil && satc_toolchain_sig(@root) != nil
      cache = DeclarationCache.new(satc_mod_dir, path, src, satc_toolchain_sig(@root), @mod_sigs["prelude"])
    begin
      run_source(src, cache)
      if cache != nil
        if @failures == 0
          cache.save
        say("⋯ incremental " + cache.hits.to_s + " reused, " + cache.checked.to_s + " checked")
    ensure
      @current_dir = old_dir

  # Split workers report which sources they read, so that the driver can
  # tell when a file changed between two of them.
  -> note_source(name, sig)
    if @only != nil
      @sources = Digest.sha256(@sources + "\n" + name + "=" + sig)

  -> source_mark
    @sources.slice(0, 16)

  -> run_import(name)
    name = canonical_module_name(name)
    if @loaded.has_key?(name)
      return
    @loaded[name] = true
    begin
      load_module(name)
    ensure
      if !@loading_prelude
        @alone = false

  -> load_module(name)
    # A module checked here can use whatever its importer already has in
    # scope, and nothing in the entry would say so. Record it only when
    # that is the prelude alone. Otherwise a separate process records it.
    alone = @loading_prelude || @alone
    found = module_file(name, @current_dir)
    if found == nil
      raise "import: cannot find " + name
    old_prel = @prelude_mode
    old_quiet = @quiet
    old_dir = @current_dir
    old_mod = @current_mod
    if in_prelude?(found)
      @prelude_mode = true
      @quiet = true
    begin
      can_cache = !@k.audit && !@no_cache && (@only == nil || @prelude_mode) && satc_toolchain_sig(@root) != nil
      info = nil
      path = nil
      if can_cache || @only != nil
        info = module_info(found, @prelude_mode)
      if !old_prel && info != nil
        note_source(name, info[1])
      if can_cache
        path = satc_path(found, (@prelude_mode ? "P" : "U") + (@quiet ? "Q" : "V"), info[1])
        if !File.exist?(path) && !@loading_prelude && !@in_subbuild
          prewarm_uncached_imports(name, path_dirname(found), @prelude_mode, @quiet)
        if File.exist?(path)
          @current_dir = path_dirname(found)
          loaded_ok = false
          begin
            loaded_ok = satc_try_load(name, path)
          rescue _e
            loaded_ok = false
          if loaded_ok
            return
      src = File.read(found)
      if info != nil && Digest.sha256(src) != info[0]
        if @only != nil
          raise "import: " + found + " changed while it was being checked"
        alone = false
      @current_dir = path_dirname(found)
      @current_mod = name
      if can_cache
        check_and_record(name, src, path, info, alone)
      else
        run_source(src)
    ensure
      @current_dir = old_dir
      @current_mod = old_mod
      @prelude_mode = old_prel
      @quiet = old_quiet

  # Leaves no signature when the module cannot be recorded, which keeps the
  # modules that import it out of the cache too.
  -> check_and_record(name, src, path, info, alone)
    prev_rec = @rec
    prev_fail = @failures
    rec = nil
    if alone
      rec = SatcWriter.new
      rec.line_count = count_lines_fast(src)
    @rec = rec
    begin
      run_source(src)
    ensure
      @rec = prev_rec
    if rec != nil && rec.ok && @failures == prev_fail
      msig = Digest.sha256((@prelude_mode ? "P:" : "U:") + info[0] + ":" + rec.imp_sig_chain)
      @mod_sigs[name] = msig
      begin
        mdir = satc_mod_dir
        if !File.exist?(mdir)
          File.mkdir_p(mdir)
        File.atomic_write(path, rec.serialize(msig))
      rescue _e
        0

  -> satc_try_load(mod_name, satc_path)
    text = File.read(satc_path)
    n = text.size
    if n < 12 || !text.starts_with?("SATC2\t") || !text.ends_with?("\nEND\n")
      return false
    bytes = ccall("w_string_bytes_view", text) ## u8[]
    flds = []
    pos = 0
    # Parse header: SATC2 \t mod_sig \t n_tys \t n_tms
    hend = 0
    while hend < n && bytes[hend] != 10
      hend += 1
    satc_read_fields_bytes(text, bytes, 0, hend, flds)
    if flds.size < 4
      return false
    mod_sig = flds[1]
    tys = Array.new(flds[2].to_i)
    tms = Array.new(flds[3].to_i)
    ty_i = 0
    tm_i = 0
    pos = hend + 1
    saved_rec = @rec
    @rec = nil
    begin
      while pos < n
        lend = pos
        while lend < n && bytes[lend] != 10
          lend += 1
        if lend > pos
          satc_read_fields_bytes(text, bytes, pos, lend, flds)
          tag = flds[0]
          if tag == "IMP"
            imp_nm = flds[1]
            exp_sig = flds[2]
            @elab.register_mod_dep(mod_name, imp_nm)
            run_import(imp_nm)
            if @mod_sigs[imp_nm] != exp_sig
              @rec = saved_rec
              return false
          elsif tag == "TV"
            tys[ty_i] = ty_var(flds[1])
            ty_i += 1
          elsif tag == "TC"
            na = flds[2].to_i
            if na == 0
              tys[ty_i] = ty_con(flds[1], [])
            elsif na == 2 && flds[1] == "fun"
              tys[ty_i] = ty_fun(tys[flds[3].to_i], tys[flds[4].to_i])
            else
              targs = Array.new(na)
              j = 0
              while j < na
                targs[j] = tys[flds[3 + j].to_i]
                j += 1
              tys[ty_i] = ty_con(flds[1], targs)
            ty_i += 1
          elsif tag == "MA"
            tms[tm_i] = mk_app_raw(tms[flds[1].to_i], tms[flds[2].to_i])
            tm_i += 1
          elsif tag == "MC"
            tms[tm_i] = mk_const_raw(flds[1], tys[flds[2].to_i])
            tm_i += 1
          elsif tag == "MV"
            tms[tm_i] = mk_var(flds[1], tys[flds[2].to_i])
            tm_i += 1
          elsif tag == "MB"
            tms[tm_i] = mk_bnd(flds[1].to_i, tys[flds[2].to_i])
            tm_i += 1
          elsif tag == "ML"
            tms[tm_i] = mk_lam_raw(flds[1], tys[flds[2].to_i], tms[flds[3].to_i])
            tm_i += 1
          elsif tag == "MI"
            tms[tm_i] = mk_lit(flds[1].to_i, tys[flds[2].to_i])
            tm_i += 1
          elsif tag == "MQ"
            tms[tm_i] = mk_lit([flds[1].to_i, flds[2].to_i], tys[flds[3].to_i])
            tm_i += 1
          elsif tag == "O_THM"
            nm = flds[1]
            concl = tms[flds[2].to_i]
            ntg = flds[3].to_i
            tgs = Array.new(ntg)
            j = 0
            while j < ntg
              tgs[j] = flds[4 + j]
              j += 1
            th = @k.restore_thm(concl, tgs)
            bind_theorem(nm, th, true)
          elsif tag == "O_AXIOM"
            nm = flds[1]
            concl = tms[flds[2].to_i]
            fnd = flds[3] == "1"
            th = @k.new_axiom(nm, concl, fnd)
            bind_theorem(nm, th)
          elsif tag == "O_DEF"
            @k.restore_define(flds[1], tms[flds[2].to_i])
          elsif tag == "O_EQNS"
            nm = flds[1]
            neq = flds[2].to_i
            eqs = Array.new(neq)
            cursor = 3
            j = 0
            while j < neq
              concl = tms[flds[cursor].to_i]
              ntg = flds[cursor + 1].to_i
              tgs = Array.new(ntg)
              tk = 0
              while tk < ntg
                tgs[tk] = flds[cursor + 2 + tk]
                tk += 1
              eqs[j] = @k.restore_thm(concl, tgs)
              cursor = cursor + 2 + ntg
              j += 1
            @eqns[nm] = eqs
          elsif tag == "O_TACTIC"
            np = flds[2].to_i
            kinds = [:id, :num, :dec, :rat, :str, :sym, :kw]
            j = 3 + np
            body = []
            while j < flds.size
              kind = kinds.find(-> (k) k.to_s == flds[j])
              if kind == nil
                raise "invalid cached tactic token"
              body.push(Tok.new(kind, flds[j + 1], 0, flds[j + 2].to_i, flds[j + 3] == "1", flds[j + 4] == "1"))
              j += 5
            register_tactic(flds[1], arr_sub(flds, 3, np), body)
          elsif tag == "O_AUTO"
            nm = flds[1]
            register_auto_rule(nm, @theorems[nm])
          elsif tag == "O_SIMP"
            nm = flds[1]
            concl = tms[flds[2].to_i]
            ntg = flds[3].to_i
            tgs = Array.new(ntg)
            j = 0
            while j < ntg
              tgs[j] = flds[4 + j]
              j += 1
            th = @k.restore_thm(concl, tgs)
            add_simp_rule(make_rule(@d, th, nm))
          elsif tag == "O_OPAQUE"
            declare_opaque(flds[1], tys[flds[2].to_i])
          elsif tag == "O_IND"
            nm = flds[1]
            np = flds[2].to_i
            params = Array.new(np)
            j = 0
            while j < np
              params[j] = flds[3 + j]
              j += 1
            cursor = 3 + np
            nct = flds[cursor].to_i
            cursor += 1
            ctors = Array.new(nct)
            ci = 0
            while ci < nct
              cnm = flds[cursor]
              na = flds[cursor + 1].to_i
              atys = Array.new(na)
              aj = 0
              while aj < na
                atys[aj] = tys[flds[cursor + 2 + aj].to_i]
                aj += 1
              ctors[ci] = [cnm, atys]
              cursor = cursor + 2 + na
              ci += 1
            @k.inductive(nm, params, ctors)
          elsif tag == "O_FIELDS"
            snm = flds[1]
            cnm = flds[2]
            nf = flds[3].to_i
            flist = Array.new(nf)
            j = 0
            while j < nf
              flist[j] = flds[4 + j]
              j += 1
            @elab.register_fields(snm, cnm, flist)
          elsif tag == "O_LAWS"
            snm = flds[1]
            nl = flds[2].to_i
            llist = Array.new(nl)
            j = 0
            while j < nl
              llist[j] = flds[3 + j]
              j += 1
            @elab.register_laws(snm, llist)
          elsif tag == "O_PFIELDS"
            pnm = flds[1]
            nf = flds[2].to_i
            flist = Array.new(nf)
            j = 0
            while j < nf
              flist[j] = flds[3 + j]
              j += 1
            @elab.register_prop_fields(pnm, flist)
          elsif tag == "O_EXPORT"
            @elab.register_mod_export(mod_name, flds[1])
          elsif tag == "O_CLASS"
            cnm = flds[1]
            np = flds[2].to_i
            plist = Array.new(np)
            j = 0
            while j < np
              plist[j] = flds[3 + j]
              j += 1
            nf = flds[3 + np].to_i
            flist = Array.new(nf)
            j = 0
            while j < nf
              flist[j] = flds[4 + np + j]
              j += 1
            @elab.register_class(cnm, plist, flist)
          elsif tag == "O_INST"
            inm = flds[1]
            cnm = flds[2]
            tty = tys[flds[3].to_i]
            nd = flds[4].to_i
            dtys = Array.new(nd)
            j = 0
            while j < nd
              dtys[j] = tys[flds[5 + j].to_i]
              j += 1
            @elab.register_instance(inm, cnm, tty, dtys)
          elsif tag == "O_HNAMES"
            hn = []
            j = 2
            while j < flds.size
              hn.push(flds[j])
              j += 1
            @hyp_names[flds[1]] = hn
          elsif tag == "O_SHAPETY"
            sparams = []
            j = 3
            while j < flds.size
              sparams.push(flds[j])
              j += 1
            @elab.declare_shape_type(flds[1], sparams, tys[flds[2].to_i])
          elsif tag == "O_SHAPESIG" || tag == "O_SHAPETHM"
            np = flds[2].to_i
            sparams = []
            j = 0
            while j < np
              sparams.push([flds[3 + 2 * j], shape_from_text(flds[4 + 2 * j])])
              j += 1
            sacc = bool[np]
            j = 0
            while j < np
              sacc[j] = flds[3 + 2 * np + j] == "1"
              j += 1
            svars = []
            j = 4 + 3 * np
            while j < flds.size
              svars.push(flds[j])
              j += 1
            ssig = @elab.make_shape_sig(sparams, shape_from_text(flds[3 + 3 * np]), sacc, svars)
            if tag == "O_SHAPESIG"
              @elab.register_shape_sig(flds[1], ssig)
            else
              @elab.register_shape_thm(flds[1], ssig)
          elsif tag == "O_SHAPEOP"
            sidx = u32[0]
            j = 3
            while j < flds.size
              idx = flds[j].to_i
              if idx < 0 || idx > 2147483647
                raise "invalid cached shape operand index"
              sidx.push(idx)
              j += 1
            @elab.add_shape_op(flds[1], flds[2], sidx)
          elsif tag == "O_SAY"
            say(flds[1])
          elsif tag == "O_STATS"
            @stats["theorems"] = @stats["theorems"] + flds[1].to_i
            @stats["defs"] = @stats["defs"] + flds[2].to_i
            @stats["axioms"] = @stats["axioms"] + flds[3].to_i
            @stats["lines"] = @stats["lines"] + flds[4].to_i
          elsif tag == "END"
            break
        pos = lend + 1
    ensure
      @rec = saved_rec
    @mod_sigs[mod_name] = mod_sig
    true

  -> run_source(src, cache = nil)
    cmds = parse_program(src)
    @stats["lines"] = @stats["lines"] + count_lines_fast(src)
    saved_scope = @elab.get_scope
    @elab.reset_file_scope
    begin
      run_cmds(cmds, cache)
    ensure
      @elab.set_scope(saved_scope)

  -> run_cmds(cmds, cache = nil)
    nc = cmds.size
    ci = 0
    while ci < nc
      c = cmds[ci]
      if cache != nil && !cache.prepare(cmds, ci)
        cache = nil
      cmds[ci] = nil
      @elab.reset_counter
      target = false
      if @only != nil && !@prelude_mode
        if c.kind == :theorem || (c.kind == :attr && c.body != nil && c.body.kind == :theorem)
          # Count declarations before elaboration, which itself may fail.
          @thm_index += 1
          target = @thm_index == @only
      if target
        << "⟦" + @only.to_s + "⟧"
      begin
        exec(c, cache)
        if cache != nil && c.kind != :theorem
          sig = c.kind == :import ? @mod_sigs[canonical_module_name(c.name)] : ""
          if sig == nil || @failures > 0
            cache = nil
          else
            cache.command(sig)
      rescue e
        cache = nil
        @failures += 1
        if @rec != nil
          @rec.abort!
        << ("✗ line " + c.line.to_s + " (" + c.kind.to_s + " " + c.name.to_s + "): " + e.to_s)
      if target
        << "⟦/" + @only.to_s + " " + source_mark + "⟧"
      c.tactics = nil
      c.body = nil
      c.ty = nil
      ci += 1

  # ---- commands ------------------------------------------------------------------------

  -> register_tactic(name, params, body)
    if @tactic_aliases.has_key?(name)
      raise "duplicate tactic " + name
    @tactic_aliases[name] = [params, body]
    if @rec != nil
      @rec.add_tactic(name, params, body)

  -> exec(c, cache = nil)
    if c.kind != :import && !@loading_prelude
      @alone = false
    if c.text == "auto" && c.kind != :theorem
      raise "auto registration requires a proved theorem declaration"
    case c.kind
    when :import
      imp_name = canonical_module_name(c.name)
      if @rec != nil
        cur_rec = @rec
        @rec = nil
        begin
          run_import(imp_name)
        ensure
          @rec = cur_rec
        cur_rec.add_import(imp_name, @mod_sigs[imp_name])
      else
        run_import(imp_name)
      if c.alias_name != nil
        @elab.add_import_alias(c.alias_name, imp_name)
      else
        @elab.register_mod_dep(@current_mod, imp_name)
        @elab.mark_bare_import(imp_name)
    when :tactic
      register_tactic(resolve_decl_name(c.name, c.is_private), c.params, c.body)
    when :mutual
      names = MutualDef.new(self, c).compile
      if names != nil
        names.each -> (nm)
          @stats["defs"] = @stats["defs"] + 1
          if @rec != nil
            @rec.def_count = @rec.def_count + 1
          if !@quiet || @keep_messages
            say("✓ def " + nm + " : " + ty_show(@k.const_type(nm)))
    when :namespace
      @elab.push_ns(c.name)
      begin
        run_cmds(c.sub_cmds)
      ensure
        @elab.pop_ns
    when :ns_begin
      @elab.push_ns(c.name)
    when :ns_end
      @elab.pop_ns
    when :open
      c.params.each -> (nm)
        @elab.add_open_ns(nm)
    when :inductive
      c.name = resolve_decl_name(c.name, c.is_private)
      exec_inductive(c)
    when :structure
      c.name = resolve_decl_name(c.name, c.is_private)
      if c.ctors.size > 0
        c.ctors[0][0] = c.name + ".mk"
      exec_structure(c)
    when :prop_structure
      c.name = resolve_decl_name(c.name, c.is_private)
      exec_prop_structure(c)
    when :class
      c.name = resolve_decl_name(c.name, c.is_private)
      if c.ctors.size > 0
        c.ctors[0][0] = c.name + ".mk"
      exec_class(c)
    when :instance
      c.name = resolve_decl_name(c.name, c.is_private)
      exec_instance(c)
    when :def
      c.name = resolve_decl_name(c.name, c.is_private)
      exec_def(c)
    when :axiom
      c.name = resolve_decl_name(c.name, c.is_private)
      exec_axiom(c)
    when :opaque
      c.name = resolve_decl_name(c.name, c.is_private)
      @elab.reset
      ty = @elab.elab_type(c.ty)
      declare_opaque(c.name, ty)
      if @rec != nil
        @rec.add_opaque(c.name, ty)
      if !@quiet || @keep_messages
        say("✓ opaque " + c.name + " : " + ty_show(ty))
    when :theorem
      c.name = resolve_decl_name(c.name, c.is_private)
      previous = @certificates
      @certificates = ArithmeticCache.new
      begin
        exec_theorem(c, cache)
      ensure
        @certificates = previous
    when :hash
      if @rec != nil && c.name != "axioms"
        @rec.abort!
      exec_hash(c)
    when :shape_type
      exec_shape_type(c)
    when :shape_sig
      exec_shape_sig(c)
    when :attr
      exec(c.body)
    when :parse_error
      if @rec != nil
        @rec.abort!
      raise c.text
    else
      raise "unknown command"

  -> exec_inductive(c)
    @elab.reset
    params = c.params
    @elab.set_pending(c.name, params)
    @elab.set_type_params(params)
    ctors = []
    c.ctors.each -> (ct)
      args = []
      ct[1].each -> (a)
        args.push(@elab.elab_type(a[1]))
      ctors.push([ct[0], args])
    @elab.set_pending(nil, [])
    @elab.set_type_params([])
    @k.inductive(c.name, params, ctors)
    if @rec != nil
      @rec.add_inductive(c.name, params, ctors)
      @rec.def_count = @rec.def_count + 1
    @stats["defs"] = @stats["defs"] + 1
    prefix = c.name + "_distinct_"
    @k.axioms.each -> (nm, axth)
      if nm.starts_with?(prefix)
        add_simp_thm(nm, axth)
    if !@quiet || @keep_messages
      say("✓ inductive " + c.name)

  -> exec_structure(c)
    ct = c.ctors[0]
    data_fields = []
    law_fields = []
    @elab.reset
    @elab.set_pending(c.name, c.params)
    @elab.set_type_params(c.params)
    ct[1].each -> (f)
      if @elab.type_expr?(f[1])
        data_fields.push(f)
      else
        law_fields.push(f)
    @elab.set_pending(nil, [])
    @elab.set_type_params([])
    c_ind = Cmd.new(:inductive)
    c_ind.name = c.name
    c_ind.params = c.params
    c_ind.ctors = [[ct[0], data_fields]]
    c_ind.line = c.line
    exec_inductive(c_ind)
    fields = []
    data_fields.each -> (f)
      fields.push(f[0])
    info = @k.inductives[c.name]
    self_ty = ty_con(c.name, c.params.map ->(p) ty_var(p))
    arg_tys = info.ctors[0][1]
    mk_rules = []
    i = 0
    while i < fields.size
      vs = []
      j = 0
      while j < arg_tys.size
        vs.push(mk_var("f" + j.to_s, arg_tys[j]))
        j += 1
      case_f = mk_lams(vs, vs[i])
      rt = arg_tys[i]
      rec = mk_const_raw(info.rec_name, ty_funs([type_of(case_f), self_ty], rt))
      pv = mk_var("p", self_ty)
      body = mk_lam(pv, mk_apps(rec, [case_f, pv]))
      pname = c.name + "." + fields[i]
      define_const(pname, body)
      xs = []
      j = 0
      while j < arg_tys.size
        xs.push(mk_var(fields[j], arg_tys[j]))
        j += 1
      lhs = mk_app(mk_const_raw(pname, ty_fun(self_ty, rt)), mk_apps(mk_const_raw(ct[0], ty_funs(arg_tys, self_ty)), xs))
      eq = eq_by_compute(lhs, xs[i])
      th = @d.gen_all(xs, eq)
      add_theorem(pname + ".mk", th)
      add_simp_thm(pname, th)
      mk_rules.push(make_rule(@d, th, pname + ".mk"))
      i += 1
    @elab.register_fields(c.name, ct[0], fields)
    if @rec != nil
      @rec.add_fields(c.name, ct[0], fields)
    if law_fields.size > 0
      self_v = mk_var("self", self_ty)
      projs = []
      i = 0
      while i < fields.size
        projs.push([fields[i], mk_app(mk_const_raw(c.name + "." + fields[i], ty_fun(self_ty, arg_tys[i])), self_v)])
        i += 1
      law_names = []
      law_tms = []
      law_fields.each -> (lf)
        law_names.push(lf[0])
        @elab.reset
        @elab.set_type_params(c.params)
        @elab.push_local("self", self_v)
        projs.each -> (pr)
          @elab.push_local(pr[0], pr[1])
        ast_law = lf[1].kind == :either ? lf[1].kids[0] : lf[1]
        raw_p = @elab.elab(ast_law)
        @elab.unify(@elab.tyof(raw_p), ty_bool)
        p_tm = @elab.finalize(raw_p, false)
        @elab.check(p_tm)
        law_tms.push(p_tm)
      conj_tm = law_tms[law_tms.size - 1]
      li = law_tms.size - 2
      while li >= 0
        conj_tm = @k.bin("∧", law_tms[li], conj_tm)
        li -= 1
      valid_name = c.name + ".Valid"
      valid_lam = mk_lam(self_v, conj_tm)
      valid_def_th = define_const(valid_name, valid_lam)
      veq = @k.trans(@d.ap_thm(valid_def_th, self_v), @k.beta(mk_app(valid_lam, self_v)))
      veq_gen = @k.gen(self_v, veq)
      set_eqns(valid_name, [veq_gen])
      add_theorem(valid_name + ".def", veq_gen)
      xs = []
      j = 0
      while j < arg_tys.size
        xs.push(mk_var(fields[j], arg_tys[j]))
        j += 1
      mk_tm = mk_apps(mk_const_raw(ct[0], ty_funs(arg_tys, self_ty)), xs)
      inst_veq = @k.spec(mk_tm, veq_gen)
      simp_mk = Simp.new(@d, mk_rules).simp_conv(dest_binop(inst_veq.concl, "=")[1])
      th_vmk = @d.gen_all(xs, @k.trans(inst_veq, simp_mk))
      add_theorem(valid_name + ".mk", th_vmk)
      add_simp_thm(valid_name + ".mk", th_vmk)
      valid_hyp_tm = mk_app(mk_const_raw(valid_name, ty_fun(self_ty, ty_bool)), self_v)
      cur_conj = @k.eq_mp(veq, @k.assume(valid_hyp_tm))
      li = 0
      while li < law_names.size
        part_th = li + 1 < law_names.size ? @k.conj1(cur_conj) : cur_conj
        if li + 1 < law_names.size
          cur_conj = @k.conj2(cur_conj)
        law_th = @k.gen(self_v, @k.disch(valid_hyp_tm, part_th))
        add_theorem(c.name + "." + law_names[li], law_th)
        li += 1
      @elab.register_laws(c.name, law_names)
      if @rec != nil
        @rec.add_laws(c.name, law_names)

  -> exec_prop_structure(c)
    fields = c.ctors[0][1]
    @elab.reset
    @elab.type_params_from(c)
    vars = []
    c.binders.each -> (b)
      bt = b.ty != nil ? @elab.elab_type(b.ty) : @elab.fresh_meta
      v = mk_var(b.name, bt)
      @elab.push_local(b.name, v)
      vars.push(v)
    fnames = []
    ftms = []
    fields.each -> (f)
      fnames.push(f[0])
      p = @elab.elab(f[1])
      @elab.unify(@elab.tyof(p), ty_bool)
      ftms.push(p)
    conj_tm = nil
    if ftms.size == 0
      conj_tm = @k.true_tm
    else
      conj_tm = ftms[ftms.size - 1]
      fi = ftms.size - 2
      while fi >= 0
        conj_tm = @k.bin("∧", ftms[fi], conj_tm)
        fi -= 1
    raw_body = mk_lams(vars, conj_tm)
    body = @elab.finalize(raw_body, true)
    @elab.check(body)
    def_th = define_const(c.name, body)
    fvars = []
    cur = body
    nm_avoid = [body]
    while cur.tag == :lam
      pr = dest_lam_fresh(cur, nm_avoid)
      fvars.push(pr[0])
      nm_avoid.push(pr[0])
      cur = pr[1]
    if fvars.size > 0
      eq = @d.ap_thm_all(def_th, fvars)
      eq = @k.trans(eq, @d.beta_norm_conv(dest_binop(eq.concl, "=")[1]))
      eqg = @d.gen_all(fvars, eq)
      set_eqns(c.name, [eqg])
      add_theorem(c.name + ".def", eqg)
      app_tm = dest_binop(eq.concl, "=")[0]
      hyp_th = @k.assume(app_tm)
      cur_conj = @k.eq_mp(eq, hyp_th)
      fi = 0
      while fi < fnames.size
        part_th = fi + 1 < fnames.size ? @k.conj1(cur_conj) : cur_conj
        if fi + 1 < fnames.size
          cur_conj = @k.conj2(cur_conj)
        proj_th = @d.gen_all(fvars, @k.disch(app_tm, part_th))
        pname = c.name + "." + fnames[fi]
        add_theorem(pname, proj_th)
        if !c.is_private
          @elab.register_mod_export(@current_mod, pname)
          if @rec != nil
            @rec.add_export(pname)
        fi += 1
    else
      set_eqns(c.name, [def_th])
      app_tm = dest_binop(def_th.concl, "=")[0]
      cur_conj = @k.eq_mp(def_th, @k.assume(app_tm))
      fi = 0
      while fi < fnames.size
        part_th = fi + 1 < fnames.size ? @k.conj1(cur_conj) : cur_conj
        if fi + 1 < fnames.size
          cur_conj = @k.conj2(cur_conj)
        proj_th = @k.disch(app_tm, part_th)
        pname = c.name + "." + fnames[fi]
        add_theorem(pname, proj_th)
        if !c.is_private
          @elab.register_mod_export(@current_mod, pname)
          if @rec != nil
            @rec.add_export(pname)
        fi += 1
    @elab.register_prop_fields(c.name, fnames)
    if @rec != nil
      @rec.add_prop_fields(c.name, fnames)
      @rec.def_count = @rec.def_count + 1
    @stats["defs"] = @stats["defs"] + 1
    if !@quiet || @keep_messages
      say("✓ prop_structure " + c.name)

  -> exec_class(c)
    exec_structure(c)
    info = @k.inductives[c.name]
    fields = []
    c.ctors[0][1].each -> (f)
      if @k.has_const?(c.name + "." + f[0]) && @k.defs.has_key?(c.name + "." + f[0])
        fields.push(f[0])
    @elab.register_class(c.name, c.params, fields)
    if @rec != nil
      @rec.add_class(c.name, c.params, fields)

  -> prove_valid_for_const(const_name, cmd_binders, explicit_tactics, must_succeed)
    ty = @k.const_type(const_name)
    arg_tys = []
    cur = ty
    while cur.fun?
      arg_tys.push(cur.dom)
      cur = cur.cod
    if cur.tag != :c || !@elab.has_laws?(cur.name)
      return
    vars = []
    val_hyps = []
    intro_names = []
    i = 0
    while i < arg_tys.size
      aty = arg_tys[i]
      bname = (cmd_binders != nil && i < cmd_binders.size && cmd_binders[i].name != nil && cmd_binders[i].name != "") ? cmd_binders[i].name : ("a" + i.to_s)
      v = mk_var(bname, aty)
      vars.push(v)
      intro_names.push(bname)
      if aty.tag == :c && @elab.has_laws?(aty.name)
        val_hyps.push([bname + "_valid", mk_app(mk_const_raw(aty.name + ".Valid", ty_fun(aty, ty_bool)), v)])
      i += 1
    app_tm = mk_apps(mk_const_raw(const_name, ty), vars)
    concl = mk_app(mk_const_raw(cur.name + ".Valid", ty_fun(cur, ty_bool)), app_tm)
    stmt = concl
    hi = val_hyps.size - 1
    while hi >= 0
      stmt = @k.bin("⇒", val_hyps[hi][1], stmt)
      hi -= 1
    vi = vars.size - 1
    while vi >= 0
      stmt = @k.quant("∀", vars[vi], stmt)
      vi -= 1
    val_hyps.each -> (vh)
      intro_names.push(vh[0])
    th = nil
    begin
      if explicit_tactics != nil
        th = prove_with_tactics(stmt, intro_names, explicit_tactics)
      else
        p = Prover.new(self)
        root = GoalRef.new(Goal.new([], [], stmt), nil, 0)
        p.goals = [root]
        gcur = root
        intro_names.each -> (nm)
          gcur = p.intro1(gcur, nm)
        p.auto_prove_valid_state(const_name, cur.name)
        if p.goals.size > 0
          raise "unsolved law obligation:\n" + p.goals[0].goal.show(@k)
        th = root.thm
    rescue e
      if must_succeed
        raise "instance " + const_name + " failed law check (" + cur.name + ".Valid): " + e.to_s
      return
    if th != nil && th.hyps.size == 0 && tm_eq(th.concl, stmt)
      add_theorem(const_name + ".valid", th)

  -> exec_instance(c)
    exec_def(c)
    ty = @k.const_type(c.name)
    dep_tys = []
    cur = ty
    while cur.fun? && @elab.is_class_ty?(cur.dom)
      dep_tys.push(cur.dom)
      cur = cur.cod
    if !@elab.is_class_ty?(cur)
      raise "instance " + c.name + " must return a declared typeclass, got " + ty_show(cur)
    if @elab.has_laws?(cur.name)
      prove_valid_for_const(c.name, c.binders, c.tactics, true)
    @elab.register_instance(c.name, cur.name, cur, dep_tys)
    if @rec != nil
      @rec.add_instance(c.name, cur.name, cur, dep_tys)
    # Register checked `@[simp]` reduction lemmas for concrete operator-class instances
    # (e.g. `Add.add complex_add a b = complex.add a b`, `Normed.norm complex_normed z = complex.abs z`)
    # so `simp` and `ring` transparently see through overloaded operators.
    if dep_tys.size == 0 && ["Zero", "One", "Add", "Sub", "Neg", "Mul", "Div", "Pow", "HPow", "Normed"].include?(cur.name)
      cinfo = @elab.classes[cur.name]
      if cinfo != nil && @k.defs.has_key?(c.name)
        inst_tm = mk_const_raw(c.name, cur)
        inst_def_rule = make_rule(@d, @k.defs[c.name], c.name, false)
        cinfo[1].each -> (fname)
          proj_name = cur.name + "." + fname
          mk_th = @theorems[proj_name + ".mk"]
          if @k.has_const?(proj_name) && mk_th != nil
            begin
              pty = @k.const_type(proj_name)
              # Instantiate class type params from `cur`
              m = {}
              if ty_match(pty.dom, cur, m)
                pty_i = ty_subst(pty, m)
                proj_app = mk_app(mk_const_raw(proj_name, pty_i), inst_tm)
                # Reduce ONLY the instance dictionary projection (1-step), keeping
                # target operations like `complex.add` folded!
                mk_rule = make_rule(@d, mk_th, proj_name + ".mk")
                ev0 = Simp.new(@d, [inst_def_rule, mk_rule]).simp_conv(proj_app, 0)
                rhs0 = dest_binop(ev0.concl, "=")[1]
                if !tm_eq(proj_app, rhs0)
                  rty = pty_i.cod
                  pvars = []
                  vi = 0
                  while rty.fun?
                    pvars.push(mk_var("x" + vi.to_s, rty.dom))
                    rty = rty.cod
                    vi += 1
                  ev = pvars.size > 0 ? @d.ap_thm_all(ev0, pvars) : ev0
                  ev = @k.trans(ev, @d.beta_norm_conv(dest_binop(ev.concl, "=")[1]))
                  eq_th = @d.gen_all(pvars, ev)
                  sname = c.name + "." + fname + "_simp"
                  add_theorem(sname, eq_th)
                  add_simp_thm(sname, eq_th)
            rescue _e
              0

  # ⊢ lhs = rhs when both sides evaluate to the same normal form.
  -> eq_by_compute(lhs, rhs)
    a = @k.compute(lhs, true)
    b = @k.compute(rhs, true)
    va = dest_binop(a.concl, "=")[1]
    vb = dest_binop(b.concl, "=")[1]
    if !tm_eq(va, vb)
      raise "equation does not hold by computation: " + tm_show(va) + " vs " + tm_show(vb)
    @k.trans(a, @k.sym(b))

  -> exec_def(c)
    if c.eqns.size > 0
      return exec_pattern_def(c)
    @elab.begin_decl_shapes
    binders = shape_def_binders(c)
    lam = c.body
    if binders.size > 0
      lam = ast(:lam, "", [c.body])
      lam.binders = binders
    @elab.reset
    @elab.type_params_from(c)
    t = @elab.elab(lam)
    if c.ty != nil
      rt = @elab.elab_type(c.ty)
      ft = rt
      i = binders.size - 1
      while i >= 0
        b = binders[i]
        bt = b.ty != nil ? @elab.elab_type(b.ty) : @elab.fresh_meta
        ft = ty_fun(bt, ft)
        i -= 1
      @elab.unify(@elab.tyof(t), ft)
    body = @elab.finalize(t, true)
    @elab.check(body)
    th = define_const(c.name, body)
    shape_register_def(c, binders)
    vars = []
    cur = body
    nm_avoid = [body]
    while cur.tag == :lam
      p = dest_lam_fresh(cur, nm_avoid)
      vars.push(p[0])
      nm_avoid.push(p[0])
      cur = p[1]
    if vars.size > 0
      eq = @d.ap_thm_all(th, vars)
      eq = @k.trans(eq, @d.beta_norm_conv(dest_binop(eq.concl, "=")[1]))
      eqg = @d.gen_all(vars, eq)
      set_eqns(c.name, [eqg])
      add_theorem(c.name + ".def", eqg)
    else
      set_eqns(c.name, [th])
    @stats["defs"] = @stats["defs"] + 1
    if @rec != nil
      @rec.def_count = @rec.def_count + 1
    if !@quiet || @keep_messages
      say("✓ def " + c.name + " : " + ty_show(type_of(body)))
    if c.kind == :def
      prove_valid_for_const(c.name, c.binders, nil, false)

  # ---- dimension-carrying types (see shape.w) -------------------------------------------

  -> shape_from_text(text)
    if text == ""
      return nil
    lines = lex_source(text)
    e = parse_expr_toks(lines[0].toks)
    sh = @elab.shape_of_type_expr(e)
    if sh == nil
      raise "cached shape " + text + " names no shaped type"
    sh

  -> exec_shape_type(c)
    @elab.reset
    params = []
    c.binders.each -> (b)
      if b.ty == nil
        raise "shape " + c.name + ": the dimension " + b.name + " needs a type"
      @elab.elab_type(b.ty)
      params.push(b.name)
    ty = @elab.final_type(@elab.elab_type(c.ty))
    if @k.types.has_key?(c.name) || @elab.shape_type?(c.name)
      raise "type " + c.name + " is already declared"
    @elab.declare_shape_type(c.name, params, ty)
    if @rec != nil
      @rec.add_shape_type(c.name, params, ty)
    if !@quiet || @keep_messages
      say("✓ shape " + c.name + (params.size > 0 ? " " + params.join(" ") : "") + " := " + ty_show(ty))

  # `shape c (binders) : result := notation` states the dimensions of an
  # existing constant. The erased binder types must be the constant's own.
  -> exec_shape_sig(c)
    if !@k.has_const?(c.name)
      raise "shape: unknown constant " + c.name
    @elab.reset
    params = []
    ptys = []
    c.binders.each -> (b)
      if b.ty == nil
        raise "shape " + c.name + ": the parameter " + b.name + " needs a type"
      ptys.push(@elab.elab_type(b.ty))
      params.push([b.name, @elab.shape_of_type(b.ty)])
    res = nil
    ft = @elab.fresh_meta
    if c.ty != nil
      res = @elab.shape_of_type(c.ty)
      ft = @elab.elab_type(c.ty)
    i = ptys.size - 1
    while i >= 0
      ft = ty_fun(ptys[i], ft)
      i -= 1
    begin
      @elab.unify(@elab.tyof(@elab.const_inst(c.name)), ft)
    rescue err
      raise "shape " + c.name + " does not fit its type " + ty_show(@k.const_type(c.name))
    acc = bool[ptys.size]
    ptys.each_with_index -> (pt, i)
      acc[i] = @elab.shape_accepting_type?(pt)
    sig = @elab.make_shape_sig(params, res, acc)
    @elab.register_shape_sig(c.name, sig)
    if @rec != nil
      @rec.add_shape_sig(c.name, sig)
    note = ""
    if c.body != nil
      op = @elab.register_shape_notation(c.name, c.body)
      if @rec != nil
        @rec.add_shape_op(op[0], c.name, op[1])
      note = "  (" + @elab.shape_op_name(op[0]) + ")"
    if !@quiet || @keep_messages
      say("✓ shape " + c.name + shape_sig_show(sig) + note)

  -> shape_sig_show(sig)
    s = ""
    i = 0
    while i < sig.params.size
      p = sig.params[i]
      if sig.dim[i]
        s = s + " {" + p[0] + "}"
      elsif p[1] != nil
        s = s + " (" + p[0] + " : " + shape_show(p[1]) + ")"
      else
        s = s + " " + p[0]
      i += 1
    if sig.result != nil
      s = s + " : " + shape_show(sig.result)
    s

  # The binders of a definition. Dimensions that its shaped binders mention,
  # that it does not bind itself and that its body needs become leading
  # parameters, in order of first mention; dimensions the body never uses are
  # erased with the annotation. A trial elaboration finds which are needed.
  -> shape_def_binders(c)
    declared = {}
    c.binders.each -> (b)
      declared[b.name] = true
    ids = []
    any = false
    c.binders.each -> (b)
      sh = b.ty == nil ? nil : @elab.shape_of_type(b.ty)
      if sh != nil
        any = true
        sh[1].each -> (d)
          shape_ids_into(d, ids)
    rsh = c.ty == nil ? nil : @elab.shape_of_type(c.ty)
    if rsh != nil
      any = true
      rsh[1].each -> (d)
        shape_ids_into(d, ids)
    if !any
      return c.binders
    cand = []
    ids.each -> (n)
      if !declared.has_key?(n) && @elab.named_const(n) == nil
        cand.push(n)
    if cand.size == 0
      return c.binders
    lam = c.body
    if c.binders.size > 0
      lam = ast(:lam, "", [c.body])
      lam.binders = c.binders
    used = {}
    @elab.reset
    @elab.type_params_from(c)
    @elab.set_auto_names(cand)
    @elab.allow_auto = true
    begin
      @elab.elab(lam)
      @elab.autobound.each -> (p)
        used[p[0]] = true
    ensure
      @elab.allow_auto = false
      @elab.clear_auto_names
    out = []
    cand.each -> (n)
      if used.has_key?(n)
        out.push(Binder.new(n, ast(:tid, "ℕ", []), nil, nil))
    @elab.begin_decl_shapes
    out + c.binders

  # Records the names of a declaration's hypothesis binders: they are the
  # statement's premises in order and the kernel term does not keep them.
  -> register_hyp_names(c, r)
    nh = r[2]
    if nh == 0 || c.name == nil || c.name == "_example"
      return
    names = r[1]
    hn = arr_sub(names, names.size - nh, nh)
    # Encode generated range premises in the cached telescope. A user
    # hypothesis with a similar name must remain an explicit argument.
    if @elab.shape_type?("Fin")
      c.binders.each -> (b)
        sh = @elab.shape_of_type(b.ty)
        if sh != nil && sh[0] == "Fin"
          index = hn.index(b.name + "_bound")
          if index != nil && index >= 0
            hn[index] = ":fin:" + hn[index]
    @hyp_names[c.name] = hn
    if @rec != nil
      @rec.add_hyp_names(c.name, hn)

  # A theorem stated over shaped binders takes its arguments like a shaped
  # constant: the dimensions its statement quantifies over are read off the
  # matrices it is applied to. `names` is the statement's telescope.
  -> shape_register_thm(c, names)
    shapes = {}
    any = false
    c.binders.each -> (b)
      sh = b.ty == nil ? nil : @elab.shape_of_type(b.ty)
      if sh != nil
        shapes[b.name] = sh
        any = true
    if !any
      return
    kinds = shape_binder_kinds(c.binders)
    params = []
    acc = bool[names.size]
    names.each_with_index -> (n, i)
      params.push([n, shapes.has_key?(n) ? shapes[n] : nil])
      acc[i] = kinds.has_key?(n) ? kinds[n] : !n.ends_with?("_valid")
    sig = @elab.make_shape_sig(params, nil, acc)
    if sig.first_dim < 0
      return
    @elab.register_shape_thm(c.name, sig)
    if @rec != nil
      begin
        @rec.add_shape_sig(c.name, sig, "O_SHAPETHM")
      rescue err
        @rec.abort!

  # For each binder, whether it could be handed a shaped operand: false for a
  # hypothesis and for a binder whose type is not a function.
  -> shape_binder_kinds(binders)
    kinds = {}
    binders.each -> (b)
      ok = true
      if b.rel == :inst
        ok = false
      elsif b.ty != nil && @elab.shape_of_type(b.ty) == nil
        if b.ty.kind == :either && !@elab.type_expr?(b.ty.kids[0])
          ok = false
        else
          begin
            ok = @elab.shape_accepting_type?(@elab.elab_type(b.ty))
          rescue err
            ok = true
      kinds[b.name] = ok
    kinds

  -> shape_register_def(c, binders)
    params = []
    any = false
    binders.each -> (b)
      sh = b.ty == nil ? nil : @elab.shape_of_type(b.ty)
      if sh != nil
        any = true
      params.push([b.name, sh])
    res = c.ty == nil ? nil : @elab.shape_of_type(c.ty)
    if !any && res == nil
      return
    kinds = shape_binder_kinds(binders)
    acc = bool[binders.size]
    binders.each_with_index -> (b, i)
      acc[i] = kinds[b.name]
    sig = @elab.make_shape_sig(params, res, acc)
    @elab.register_shape_sig(c.name, sig)
    if @rec != nil
      begin
        @rec.add_shape_sig(c.name, sig)
      rescue err
        @rec.abort!

  -> exec_pattern_def(c)
    pd = PatternDef.new(self, c)
    pd.compile
    @stats["defs"] = @stats["defs"] + 1
    if @rec != nil
      @rec.def_count = @rec.def_count + 1
    if !@quiet || @keep_messages
      say("✓ def " + c.name + " : " + ty_show(@k.const_type(c.name)))

  -> exec_axiom(c)
    @elab.begin_decl_shapes
    r = @elab.elab_prop(c.ty, c.binders, true)
    shape_register_thm(c, r[1])
    register_hyp_names(c, r)
    th = @k.new_axiom(c.name, r[0], @prelude_mode)
    bind_theorem(c.name, th)
    if @rec != nil
      @rec.add_axiom(c.name, r[0], @prelude_mode)
      @rec.axiom_count = @rec.axiom_count + 1
    if c.text == "simp"
      add_simp_thm(c.name, th)
    @stats["axioms"] = @stats["axioms"] + 1
    if !@prelude_mode && (!@quiet || @keep_messages)
      say("⚠ axiom " + c.name + " : " + tm_show(r[0]))

  -> exec_theorem(c, cache = nil)
    @elab.begin_decl_shapes
    r = @elab.elab_prop(c.ty, c.binders, true)
    shape_register_thm(c, r[1])
    register_hyp_names(c, r)
    stmt = r[0]
    names = r[1]
    th = nil
    if @only != nil && !@prelude_mode
      if @thm_index != @only
        th = @k.admit_split(stmt, @thm_index.to_s)
        add_theorem(c.name, th)
        if c.text == "simp"
          add_simp_thm(c.name, th)
        if c.text == "auto"
          register_auto_rule(c.name, th)
        @stats["theorems"] = @stats["theorems"] + 1
        say("⋯ split " + @thm_index.to_s + " " + c.name + " " + source_mark + (c.text == "auto" ? " auto" : ""))
        return
    if cache != nil
      th = cache.lookup(@k, c, stmt, names)
    if th == nil
      th = check_proof(c, stmt, names)
    if th.hyps.size > 0
      raise "proof leaves assumptions: " + tm_show(th.hyps[0])
    if !tm_eq(th.concl, stmt)
      raise "proved statement differs from the claim"
    if cache != nil
      cache.record(th)
    if c.text == "auto"
      check_auto_rule(th)
    add_theorem(c.name, th)
    if c.text == "simp"
      add_simp_thm(c.name, th)
    if c.text == "auto"
      register_auto_rule(c.name, th)
    @stats["theorems"] = @stats["theorems"] + 1
    if @rec != nil
      @rec.thm_count = @rec.thm_count + 1
    if !@quiet || @keep_messages
      trust = ""
      if th.tags.size > 0
        trust = "   \[" + th.tags.join(", ") + "\]"
      say("✓ " + c.name + " : " + tm_show(stmt) + trust)

  -> check_proof(c, stmt, names)
    th = nil
    if c.tactics != nil
      th = prove_with_tactics(stmt, names, c.tactics)
    elsif c.body != nil
      th = nil
      err = nil
      if c.body.kind != :lam && names.size > 0
        begin
          p0 = Prover.new(self)
          root = GoalRef.new(Goal.new([], [], stmt), nil, 0)
          p0.goals = [root]
          cur = root
          names.each -> (nm)
            cur = p0.intro1(cur, nm)
          p0.close(cur, p0.fit(cur, p0.proof_ast(cur.goal, c.body, cur.goal.concl)))
          th = root.thm
        rescue e
          err = e
          th = nil
      if th == nil
        begin
          p = Prover.new(self)
          g = Goal.new([], [], stmt)
          th = p.fit(GoalRef.new(g, nil, 0), p.proof_ast(g, c.body, stmt))
        rescue e2
          if err != nil
            raise err
          raise e2
    else
      raise "theorem without proof"
    th

  -> prove_with_tactics(stmt, names, tactics)
    p = Prover.new(self)
    root = GoalRef.new(Goal.new([], [], stmt), nil, 0)
    p.goals = [root]
    cur = root
    names.each -> (nm)
      cur = p.intro1(cur, nm)
    p.run_block(tactics)
    if p.goals.size > 0
      raise "unsolved goals:\n" + p.goals[0].goal.show(@k)
    root.thm

  -> exec_hash(c)
    case c.name
    when "check"
      t = @elab.elab_term(parse_expr_toks(c.body))
      say(tm_show(t) + " : " + ty_show(type_of(t)))
    when "eval"
      t = @elab.elab_term(parse_expr_toks(c.body))
      th = @k.compute(t)
      say(tm_show(dest_binop(th.concl, "=")[1]))
    when "print"
      nm = c.body[0].text
      th = theorem(nm)
      if th == nil
        say(nm + " : " + ty_show(@k.const_type(nm)))
      else
        say(nm + " : " + tm_show(th.concl))
    when "axioms"
      nm = c.body[0].text
      th = theorem(nm)
      if th == nil
        raise "unknown theorem '" + nm + "'"
      if @only == 0 && !@prelude_mode
        # Preserve the tags visible at this point, including split declaration IDs.
        say("⋯ axioms " + nm + "   \[" + th.tags.join(", ") + "\]")
      elsif @k.audit
        say(nm + " depends on: " + (th.dependencies.empty?() ? "no named axioms or checkers" : th.dependencies.join(", ")))
      elsif th.tags.size == 0
        say(nm + " depends only on the foundational kernel")
      else
        say(nm + " depends on: " + th.tags.join(", "))
    when "stats"
      say(stats_line)
    else
      raise "unknown command #" + c.name

  -> stats_line
    @stats["theorems"].to_s + " theorems, " + @stats["defs"].to_s + " definitions, " + @stats["axioms"].to_s + " axioms"

# Derived helper used by definitions.
+ Derived
  -> ap_thm_all(th, xs)
    t = th
    xs.each -> (x)
      t = ap_thm(t, x)
    t

+ Elab
  -> set_pending(name, params)
    @pending = name
    @pending_params = params

  -> type_params_from(c)
    @type_params = []

-> path_dirname(path)
  i = path.size - 1
  while i >= 0 && path.byte_at(i) != 47
    i -= 1
  if i < 0
    return "."
  if i == 0
    return "/"
  path.slice(0, i)

use ../lib/satori
use proof_source

# Every imported solver must participate in the cache key.
root = "bits/tungsten-satori/"
files = ["satori.w"]
File.read(root + "lib/satori.w").split("\n").each -> (line)
  if line.starts_with?("use ")
    files.push(line.split(" ")[1] + ".w")
if SATC_LIB_FILES.size != files.size || !files.all?(-> (f) SATC_LIB_FILES.include?(f))
  raise "Satori module cache does not match the solver sources"

s = Session.new(".")
s.quiet = true
s.no_cache = true
# Keep interpreted runs focused on the default modules used here.
["core", "logic", "set", "nat", "function"].each -> (name) s.run_import(name)
path = root + "spec/set_logic.sat"
s.run_file(path)
if s.failures != 0
  raise "set, function or quantifier proof failed"
modules = ["set", "set_algebra", "set_indexed", "function", "quantifiers", "choice"]
sources = modules.map -> (name) root + "prelude/" + name + ".sat"
sources.push(path)
sources.each -> (source)
  proof_source_blocks(source).each -> (block)
    line = block[1][0]
    if !line.starts_with?("+ ") && !line.starts_with?("@\[")
      next
    name = block[0]
    if source.ends_with?("/function.sat") && name.starts_with?("function.iterate")
      next
    th = s.theorems[name]
    if th == nil || !th.hyps.empty?() || !th.concl.cl
      raise "missing or open proof for " + name
    expected = name == "with_hint" ? ["axiom:includes"] : []
    if name == "choose_hint"
      expected = ["axiom:total_relation"]
    if name == "only_one"
      expected = ["axiom:some_shade"]
    if name == "need_both_branches"
      expected = ["axiom:either_color"]
    if th.tags != expected
      raise "unexpected dependencies for " + name + ": " + th.tags.join(", ")

bad = parse_program(File.read(root + "spec/set_logic_failure.sat"))
bad = bad.select(-> (cmd) cmd.kind != :import)
if bad.size != 32
  raise "missing negative controls"
bad.each -> (cmd)
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[cmd.name] != nil || !msg.include?("auto failed")
    raise "expected rejection of " + cmd.name + ": " + msg
  if ["bad_union", "reverse"].include?(cmd.name)
    if !msg.include?("checked counterexample: A = set.empty, B = set.univ\n")
      raise "wrong set model for " + cmd.name + ": " + msg
  elsif msg.include?("checked counterexample:")
    raise "abstract assignment escaped for " + cmd.name
# Boolean equality has the lower precedence of ↔ when printed.
original = s.theorems["nested_iff"].concl
s.run_source("+ printed_iff : " + tm_show(original) + " := by auto\n")
printed = s.theorems["printed_iff"]
if printed == nil || !tm_eq(printed.concl, original)
  raise "equivalence changed when re-parsed " + tm_show(original)

# Existing sources may provide their own infix operators.
s.run_source("-> union (a b : ℕ) : ℕ := a\n-> inter (a b : ℕ) : ℕ := b\n-> comp (a b : ℕ) : ℕ := a\n")
s.run_source("+ custom_union (a b : ℕ) : a ∪ b = a := by rfl\n+ custom_inter (a b : ℕ) : a ∩ b = b := by rfl\n+ custom_comp (a b : ℕ) : a ∘ b = a := by rfl\n")
if s.failures != 0
  raise "local operator overrides failed"
<< "Set, function and quantifier proofs passed"

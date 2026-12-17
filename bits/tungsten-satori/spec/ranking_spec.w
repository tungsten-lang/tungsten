use ../lib/satori
use proof_source

root = "bits/tungsten-satori/"
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
["core", "logic", "set", "nat", "function"].each -> (name) s.run_import(name)
s.run_file(root + "spec/ranking.sat")
if s.failures != 0
  raise "dependent choice or termination proof failed"

# Strong induction uses the arithmetic checker. The general impossibility
# result and the explicit pair rank must not depend on that checker.
arith = ["relation.terminates_of_rank", "relation.no_descent", "relation.descending_terminates",
         "relation.no_natural_rank", "by_rank", "acyclic", "finite_chain", "lex_pair",
         "lex_nested", "delayed", "needs_more", "increase"]
["prelude/dependent_choice", "prelude/ranking", "spec/ranking"].each -> (source)
  proof_source_blocks(root + source + ".sat").each -> (block)
    line = block[1][0]
    if !line.starts_with?("+ ") && !line.starts_with?("@\[")
      next
    name = block[0]
    th = s.theorems[name]
    if th == nil || !th.hyps.empty?() || !th.concl.cl
      raise "missing or open termination proof " + name
    tags = arith.include?(name) ? ["oracle:arith"] : []
    if th.tags != tags
      raise "unexpected dependencies for " + name + " " + th.tags.join(", ")
    th.dependencies.each -> (tag)
      if !tag.starts_with?("foundation:") && !tags.include?(tag)
        raise "unexpected assumption in " + name + " " + tag

bad = parse_program(File.read(root + "spec/ranking_failure.sat"))
count = 0
bad.each -> (cmd)
  if cmd.kind == :import
    next
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[cmd.name] != nil || !msg.include?("auto failed")
    raise "wrong result for " + cmd.name + " " + msg
  count += 1
if count != 10
  raise "missing negative controls for ranking functions"
<< "Dependent choice, infinite paths and ranking functions passed"
